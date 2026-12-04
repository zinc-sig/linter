package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os/exec"
	"regexp"
	"strings"
	"unicode/utf8"
)

// The SQL Server check runs TSqlSyntax (tools/sqlsyntax/mssql), which
// parses T-SQL with Microsoft's ScriptDom on the .NET runtime. ScriptDom
// is the parser of Microsoft's SQL tooling and has no Go port, so the
// check is a process of its own, run once for all the files of a run.
//
// TSqlSyntax reads each file as sqlcmd sends it to the server: GO lines
// cut batches and a GO count is ignored. Each batch is parsed with the
// QUOTED_IDENTIFIER value the batches before it leave, as the server
// keeps it for the session. It leaves a whole file unchecked when sqlcmd
// would change the text before the server sees it: a scripting variable
// reference "$(", a line that opens with a sqlcmd command, or a GO line
// holding more than a count and a comment. It also leaves one unchecked
// where ScriptDom reads QUOTED_IDENTIFIER differently from the server
// within a batch.

// mssqlCommand is the argv that runs TSqlSyntax; the file paths follow.
// The paths are the ones the Dockerfile installs.
var mssqlCommand = []string{"/opt/dotnet/dotnet", "/opt/sqlsyntax/mssql/TSqlSyntax.dll"}

// mssqlOutput is the document TSqlSyntax prints: one entry per file, in
// argument order. Offsets count UTF-16 code units.
type mssqlOutput struct {
	Files []struct {
		Unchecked string `json:"unchecked"`
		Errors    []struct {
			Start   int    `json:"start"`
			End     int    `json:"end"`
			Message string `json:"message"`
		} `json:"errors"`
	} `json:"files"`
}

// mssqlResult is the verdict on one file: the reason it was left
// unchecked, or its syntax errors.
type mssqlResult struct {
	unchecked string
	problems  []problem
}

// checkMSSQL runs TSqlSyntax over the files at paths, whose contents are
// texts, and returns one result per file. An error means the check could
// not run.
func checkMSSQL(paths, texts []string) ([]mssqlResult, error) {
	argv := append(append([]string{}, mssqlCommand...), paths...)
	cmd := exec.Command(argv[0], argv[1:]...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	if err := cmd.Run(); err != nil {
		return nil, fmt.Errorf("T-SQL check: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	var doc mssqlOutput
	if err := json.Unmarshal(stdout.Bytes(), &doc); err != nil {
		return nil, fmt.Errorf("T-SQL check: unreadable output: %v", err)
	}
	if len(doc.Files) != len(paths) {
		return nil, fmt.Errorf("T-SQL check: %d results for %d files", len(doc.Files), len(paths))
	}
	results := make([]mssqlResult, len(paths))
	for i, f := range doc.Files {
		results[i].unchecked = f.Unchecked
		text := texts[i]
		for _, e := range f.Errors {
			start := utf16Offset(text, e.Start)
			end := utf16Offset(text, e.End)
			if end <= start {
				end = tokenEnd(text, start)
			}
			results[i].problems = append(results[i].problems, problem{
				start:   start,
				end:     end,
				message: shortenQuoted(e.Message),
			})
		}
	}
	return results, nil
}

// utf16Offset converts an offset in UTF-16 code units of text into a
// byte offset. .NET decodes each invalid UTF-8 sequence as one U+FFFD and
// this walk counts each invalid byte as one unit, so the two agree on
// valid text and may drift after a malformed sequence.
func utf16Offset(text string, units int) int {
	offset := 0
	for units > 0 && offset < len(text) {
		r, size := utf8.DecodeRuneInString(text[offset:])
		offset += size
		units--
		if r >= 0x10000 {
			units--
		}
	}
	return offset
}

var quotedRestRE = regexp.MustCompile(`(?s)^(Expected but did not find a closing .* after the (?:character string|identifier) )(.*)\.$`)

// shortenQuoted cuts the text that a ScriptDom message about an
// unterminated string or bracketed identifier quotes to the start of its
// first line. ScriptDom quotes everything up to the end of the input.
func shortenQuoted(message string) string {
	m := quotedRestRE.FindStringSubmatch(message)
	if m == nil {
		return message
	}
	return m[1] + nearText(m[2]) + "."
}

var mssqlVersionRE = regexp.MustCompile(`^scriptdom@\S+`)

// mssqlVersion returns the ScriptDom release TSqlSyntax reports, as
// "scriptdom@version", or "" when TSqlSyntax does not run.
func mssqlVersion() string {
	argv := append(append([]string{}, mssqlCommand...), "--version")
	out, err := exec.Command(argv[0], argv[1:]...).Output()
	if err != nil {
		return ""
	}
	return mssqlVersionRE.FindString(strings.TrimSpace(string(out)))
}
