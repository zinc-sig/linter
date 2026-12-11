package main

import (
	"bytes"
	"cmp"
	"os"
	"path/filepath"
	"testing"
)

// TestMain points the SQL Server check at a TSqlSyntax build:
// SQLSYNTAX_MSSQL_DLL names its TSqlSyntax.dll and SQLSYNTAX_DOTNET the
// dotnet launcher, "dotnet" on the PATH when unset.
func TestMain(m *testing.M) {
	if dll := os.Getenv("SQLSYNTAX_MSSQL_DLL"); dll != "" {
		mssqlCommand = []string{cmp.Or(os.Getenv("SQLSYNTAX_DOTNET"), "dotnet"), dll}
	}
	os.Exit(m.Run())
}

// requireMSSQL skips a test that needs TSqlSyntax when no build is
// configured. In CI the job builds it, so a missing build fails there.
func requireMSSQL(t *testing.T) {
	t.Helper()
	if os.Getenv("SQLSYNTAX_MSSQL_DLL") != "" {
		return
	}
	if os.Getenv("CI") != "" {
		t.Fatal("SQLSYNTAX_MSSQL_DLL is not set; the CI job must publish tools/sqlsyntax/mssql and point it at TSqlSyntax.dll")
	}
	t.Skip("SQLSYNTAX_MSSQL_DLL is not set; publish tools/sqlsyntax/mssql and point it at TSqlSyntax.dll")
}

// checkMSSQLCases runs the check once over every case of a fixture, each
// case in a file of its own, and returns the result per case name.
func checkMSSQLCases(t *testing.T, name string) map[string]mssqlResult {
	t.Helper()
	cases := loadCases(t, name)
	dir := t.TempDir()
	var names, paths, texts []string
	for caseName, sql := range cases {
		path := filepath.Join(dir, caseName+".sql")
		if err := os.WriteFile(path, []byte(sql), 0o600); err != nil {
			t.Fatal(err)
		}
		names = append(names, caseName)
		paths = append(paths, path)
		texts = append(texts, sql)
	}
	results, err := checkMSSQL(paths, texts)
	if err != nil {
		t.Fatal(err)
	}
	byName := make(map[string]mssqlResult, len(names))
	for i, n := range names {
		byName[n] = results[i]
	}
	return byName
}

// mssqlUnchecked are the fixtures the check leaves alone, because sqlcmd
// would change their text before the server sees it: a scripting
// variable, and GO lines with more than a count on them.
var mssqlUnchecked = map[string]bool{
	"sqlcmd-setvar": true,
	"go-count-junk": true,
	"go-semicolon":  true,
}

// mssqlMisses are the rejected fixtures the check reports no error for:
// ScriptDom parses the first eight without an error, it reads the ninth
// as one money literal once the check rewrites $.5e2 as $5.e2, and the
// check leaves the last two unchecked.
var mssqlMisses = map[string]bool{
	"create-table-as-select":  true,
	"cte-without-semicolon":   true,
	"except-all":              true,
	"double-pipe-concat":      true,
	"select-for-update":       true,
	"top-ties-without-order":  true,
	"throw-without-semicolon": true,
	"quoted-default":          true,
	"money-exponent":          true,
	"go-count-junk":           true,
	"go-semicolon":            true,
}

// The fixtures hold SQL Server 2022's own verdicts, taken through sqlcmd:
// a text it accepts must draw no error from the check.
func TestMSSQLAcceptedStatementsDrawNoError(t *testing.T) {
	requireMSSQL(t)
	for name, r := range checkMSSQLCases(t, "mssql-accepted.sql") {
		if len(r.problems) > 0 {
			t.Errorf("%s: reported %q for a statement the server accepts", name, r.problems[0].message)
		}
		if (r.unchecked != "") != mssqlUnchecked[name] {
			t.Errorf("%s: unchecked = %q, want unchecked %v", name, r.unchecked, mssqlUnchecked[name])
		}
	}
}

func TestMSSQLRejectedStatementsDrawAnError(t *testing.T) {
	requireMSSQL(t)
	for name, r := range checkMSSQLCases(t, "mssql-rejected.sql") {
		switch {
		case len(r.problems) == 0 && !mssqlMisses[name]:
			t.Errorf("%s: no error for a statement the server rejects", name)
		case len(r.problems) > 0 && mssqlMisses[name]:
			t.Errorf("%s: now reported; drop it from mssqlMisses", name)
		}
		if (r.unchecked != "") != mssqlUnchecked[name] {
			t.Errorf("%s: unchecked = %q, want unchecked %v", name, r.unchecked, mssqlUnchecked[name])
		}
	}
}

// The check reports the first error of each batch; the second error of
// the third batch is not reported.
func TestMSSQLReportsEachBadBatch(t *testing.T) {
	requireMSSQL(t)
	sql := "select id form student;\n" +
		"go\n" +
		"select * from student;\n" +
		"GO\n" +
		"  update student name = 'x' where id = 1;\n" +
		"select * from student order;\n" +
		"GO\n" +
		"select count(* from student;\n"
	expectSpans(t, diagnose(t, "mssql", sql), []span{
		{1, 16, 1, 22, "Incorrect syntax near 'student'."},
		{5, 18, 5, 21, "Incorrect syntax near 'name'."},
		{8, 16, 8, 19, "Incorrect syntax near 'from'."},
	})
}

func TestMSSQLColumnsCountCodePoints(t *testing.T) {
	requireMSSQL(t)
	expectSpans(t, diagnose(t, "mssql", "select N'ü😀' frm student;"), []span{
		{1, 18, 1, 24, "Incorrect syntax near 'student'."},
	})
}

func TestMSSQLUnterminatedStringMarksItsFirstLine(t *testing.T) {
	requireMSSQL(t)
	expectSpans(t, diagnose(t, "mssql", "select 'abc from student;\nselect 2;\n"), []span{
		{1, 8, 1, 25, "Expected but did not find a closing quotation mark after the character string 'abc from student;."},
	})
}

// sqlcmd runs the batch before a GO count line that many times; the
// server never sees the count, so it is not an error.
func TestMSSQLChecksPastAGoCount(t *testing.T) {
	requireMSSQL(t)
	sql := "insert into student (name) values ('x');\n" +
		"GO 3 -- three rows\n" +
		"select id form student;\n"
	expectSpans(t, diagnose(t, "mssql", sql), []span{
		{3, 16, 3, 22, "Incorrect syntax near 'student'."},
	})
}

func TestMSSQLLeavesSqlcmdTextAlone(t *testing.T) {
	requireMSSQL(t)
	for name, sql := range map[string]string{
		"scripting variable":       "select id form $(table);",
		"variable in a comment":    "-- $(note)\nselect id form student;",
		"colon command":            ":setvar t student\nselect id form student;",
		"colon after a comment":    "/* x */ :r other.sql\nselect id form student;",
		"shell command":            "!!ls\nselect id form student;",
		"bare command":             "select id form student;\n  exit\n",
		"GO with a word after":     "select 1;\nGO now\nselect id form student;",
		"GO with a comment before": "select 1;\n/* a */ GO\nselect id form student;",
	} {
		if got := diagnose(t, "mssql", sql); len(got) != 0 {
			t.Errorf("%s: reported %+v", name, got)
		}
	}
}

// A GO inside a string or a comment is not a batch separator.
func TestMSSQLGoInsideAStringOrComment(t *testing.T) {
	requireMSSQL(t)
	sql := "select 'a\nGO\nb';\n" +
		"/*\nGO x\n*/\n" +
		"select id form student;\n"
	expectSpans(t, diagnose(t, "mssql", sql), []span{
		{7, 16, 7, 22, "Incorrect syntax near 'student'."},
	})
}

// The server keeps a SET QUOTED_IDENTIFIER for the batches after it,
// even one in a batch with a syntax error, while ScriptDom starts each
// batch with it on.
func TestMSSQLCarriesQuotedIdentifierAcrossBatches(t *testing.T) {
	requireMSSQL(t)
	sql := "SET QUOTED_IDENTIFIER OFF;\n" +
		"select id form student;\n" +
		"GO\n" +
		"RAISERROR(\"m\", 16, 1);\n" +
		"GO\n" +
		"SET QUOTED_IDENTIFIER ON\n" +
		"GO\n" +
		"RAISERROR(\"m\", 16, 1);\n"
	expectSpans(t, diagnose(t, "mssql", sql), []span{
		{2, 16, 2, 22, "Incorrect syntax near 'student'."},
		{8, 11, 8, 13, `Incorrect syntax near '"m"'.`},
	})
}

// The check leaves a file alone where ScriptDom would read
// QUOTED_IDENTIFIER differently from the server within a batch. The
// server accepts both texts.
func TestMSSQLLeavesQuotedIdentifierItCannotFollow(t *testing.T) {
	requireMSSQL(t)
	for name, sql := range map[string]string{
		"ANSI_DEFAULTS":  "SET ANSI_DEFAULTS OFF;\nRAISERROR(\"m\", 0, 1);\n",
		"procedure body": "SET QUOTED_IDENTIFIER OFF\nGO\nCREATE PROCEDURE p_on AS SET QUOTED_IDENTIFIER ON;\nGO\nRAISERROR(\"m\", 0, 1);\n",
	} {
		path := filepath.Join(t.TempDir(), "answer.sql")
		if err := os.WriteFile(path, []byte(sql), 0o600); err != nil {
			t.Fatal(err)
		}
		results, err := checkMSSQL([]string{path}, []string{sql})
		if err != nil {
			t.Fatal(err)
		}
		if results[0].unchecked == "" {
			t.Errorf("%s: checked, with problems %+v", name, results[0].problems)
		}
	}
}

// The server reads a money literal with no digit before its point, which
// ScriptDom rejects. An error on such a literal quotes it as written, and
// a currency symbol inside a string or a name is left as it is.
func TestMSSQLMoneyWithoutALeadingDigit(t *testing.T) {
	requireMSSQL(t)
	for _, sql := range []string{
		"declare @price money = $.99;\nselect @price;\n",
		"select 'pay $.99' as a, [x$.5] as b;\n",
	} {
		if got := diagnose(t, "mssql", sql); len(got) != 0 {
			t.Errorf("%q: reported %+v", sql, got)
		}
	}
	expectSpans(t, diagnose(t, "mssql", "select $.5 $.75;\n"), []span{
		{1, 8, 1, 10, "Incorrect syntax near '$.5'."},
	})
}

func TestMSSQLEmptyCommentOnlyAndMarkedFilesAreClean(t *testing.T) {
	requireMSSQL(t)
	for _, sql := range []string{"", "\n\n", "-- nothing here\n", "/* nor here */", "\ufeffselect 1;\n"} {
		if got := diagnose(t, "mssql", sql); len(got) != 0 {
			t.Errorf("%q: reported %+v", sql, got)
		}
	}
}

func TestMSSQLVersion(t *testing.T) {
	requireMSSQL(t)
	if got := mssqlVersion(); got != "scriptdom@180.154.0" {
		t.Errorf("mssqlVersion = %q, want scriptdom@180.154.0", got)
	}
}

// A check that cannot run is the command's "could not run", whether or
// not TSqlSyntax is built.
func TestMSSQLCheckThatCannotRun(t *testing.T) {
	saved := mssqlCommand
	t.Cleanup(func() { mssqlCommand = saved })
	mssqlCommand = []string{filepath.Join(t.TempDir(), "absent")}
	path := filepath.Join(t.TempDir(), "answer.sql")
	if err := os.WriteFile(path, []byte("select 1;"), 0o600); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if code := run([]string{"--dialect", "mssql", path}, &stdout, &stderr); code != 2 {
		t.Errorf("exit %d, want 2 (stderr %q)", code, stderr.String())
	}
}
