// Command TSqlSyntax finds the syntax errors in T-SQL files with
// Microsoft's ScriptDom parser, as SQL Server 2022 parses them
// (TSql160Parser). A file starts with QUOTED_IDENTIFIER on, and each
// batch is parsed with the value the batches before it leave, since the
// server keeps it for the session. sqlsyntax runs it for the mssql
// dialect and turns its output into diagnostics.
//
// It prints one JSON document on stdout, with one entry per file in
// argument order:
//
//   {"files":[{"unchecked":"<reason>"},
//             {"errors":[{"start":7,"end":12,"message":"..."}]}]}
//
// start and end are offsets in UTF-16 code units of the file text, end
// exclusive; a leading byte order mark counts as one unit. It exits 0
// when it printed the document and 2 when it could not run. --version
// prints the ScriptDom package release the project pins.
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using System.Text.Json;
using Microsoft.SqlServer.TransactSql.ScriptDom;

static class Program
{
    static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--version")
        {
            string version = "unknown";
            foreach (var m in typeof(Program).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>())
            {
                if (m.Key == "ScriptDomVersion" && m.Value != null) version = m.Value;
            }
            Console.WriteLine("scriptdom@" + version);
            return 0;
        }
        if (args.Length == 0)
        {
            Console.Error.WriteLine("TSqlSyntax: no input files");
            return 2;
        }
        var on = new TSql160Parser(true, SqlEngineType.Standalone);
        var off = new TSql160Parser(false, SqlEngineType.Standalone);
        using var stdout = Console.OpenStandardOutput();
        using var json = new Utf8JsonWriter(stdout);
        json.WriteStartObject();
        json.WriteStartArray("files");
        foreach (var path in args)
        {
            byte[] raw;
            try { raw = File.ReadAllBytes(path); }
            catch (Exception e)
            {
                Console.Error.WriteLine("TSqlSyntax: " + e.Message);
                return 2;
            }
            // GetString keeps a byte order mark as U+FEFF, which ScriptDom
            // does not read as white space; sqlcmd skips it. A space keeps
            // every later offset where it was.
            string sql = Encoding.UTF8.GetString(raw);
            if (sql.Length > 0 && sql[0] == '﻿') sql = " " + sql.Substring(1);

            json.WriteStartObject();
            string? reason = Prepare(on, sql, out string text, out IList<TSqlParserToken> tokens);
            var batches = new List<(int start, int end, bool quotedIdentifier)>();
            reason ??= Batches(tokens, text.Length, batches);
            if (reason != null)
            {
                json.WriteString("unchecked", reason);
            }
            else
            {
                json.WriteStartArray("errors");
                foreach (var e in Errors(on, off, sql, text, batches))
                {
                    json.WriteStartObject();
                    json.WriteNumber("start", e.start);
                    json.WriteNumber("end", e.end);
                    json.WriteString("message", e.message);
                    json.WriteEndObject();
                }
                json.WriteEndArray();
            }
            json.WriteEndObject();
        }
        json.WriteEndArray();
        json.WriteEndObject();
        json.Flush();
        stdout.WriteByte((byte)'\n');
        return 0;
    }

    // Errors parses each batch of the text with the QUOTED_IDENTIFIER
    // value it starts with and returns the first error ScriptDom reports
    // in it. ScriptDom resumes after an error and its next errors in the
    // same batch often repeat the first one a word later; the server does
    // not run a batch with a syntax error either. An error spans the token
    // it sits on, or nothing when no token starts there. Where the token
    // holds text Prepare rewrote, the message quotes the original.
    static List<(int start, int end, string message)> Errors(TSqlParser on, TSqlParser off, string original, string text,
        List<(int start, int end, bool quotedIdentifier)> batches)
    {
        var result = new List<(int, int, string)>();
        foreach (var b in batches)
        {
            var parser = b.quotedIdentifier ? on : off;
            string batch = text.Substring(b.start, b.end - b.start);
            parser.Parse(new StringReader(batch), out IList<ParseError> errors);
            if (errors.Count == 0) continue;
            var e = errors[0];
            int end = e.Offset;
            foreach (var t in parser.GetTokenStream(new StringReader(batch), out IList<ParseError> _))
            {
                if (t.Offset == e.Offset && t.TokenType != TSqlTokenType.EndOfFile)
                {
                    end = t.Offset + (t.Text?.Length ?? 0);
                    break;
                }
            }
            int start = b.start + e.Offset;
            end += b.start;
            string message = e.Message;
            string seen = text.Substring(start, end - start), written = original.Substring(start, end - start);
            if (seen != written) message = message.Replace("'" + seen + "'", "'" + written + "'");
            result.Add((start, end, message));
        }
        return result;
    }

    // Batches cuts the text at its GO tokens and gives each batch the
    // QUOTED_IDENTIFIER value it starts with. The server applies a
    // SET QUOTED_IDENTIFIER when it parses the batch, wherever the
    // statement sits and whether or not it runs or the batch has a syntax
    // error, and keeps the value for the batches after it (ALTER DATABASE
    // ... SET QUOTED_IDENTIFIER changes only the database default); ScriptDom
    // follows the statement within a batch but starts each batch on. The
    // last such statement of a batch therefore sets the value of the next.
    // It returns the reason the whole text is left unchecked where the
    // two read a batch differently:
    //   - a SET ANSI_DEFAULTS that changes the value, which the server
    //     follows and ScriptDom does not;
    //   - a SET QUOTED_IDENTIFIER that changes the value in a batch that
    //     names a procedure, function or trigger, since the server parses
    //     a body with the value the batch starts with and ScriptDom
    //     follows the statement there too.
    static string? Batches(IList<TSqlParserToken> tokens, int length,
        List<(int start, int end, bool quotedIdentifier)> batches)
    {
        bool value = true, current = true, module = false, changed = false;
        int start = 0;
        for (int i = 0; i < tokens.Count; i++)
        {
            var t = tokens[i];
            if (t.TokenType == TSqlTokenType.EndOfFile) break;
            switch (t.TokenType)
            {
                case TSqlTokenType.Go:
                    if (module && changed) return "SET QUOTED_IDENTIFIER in a procedure, function or trigger batch";
                    batches.Add((start, t.Offset, value));
                    value = current;
                    module = changed = false;
                    start = t.Offset + t.Text.Length;
                    break;
                case TSqlTokenType.Proc:
                case TSqlTokenType.Procedure:
                case TSqlTokenType.Function:
                case TSqlTokenType.Trigger:
                    module = true;
                    break;
                case TSqlTokenType.Set:
                    if (AlterDatabase(tokens, i)) break;
                    bool? set = SetOptions(tokens, i, out bool quotedIdentifier, out bool ansiDefaults);
                    if (set == null || set.Value == current) break;
                    if (ansiDefaults) return "SET ANSI_DEFAULTS that changes QUOTED_IDENTIFIER";
                    if (quotedIdentifier)
                    {
                        changed = true;
                        current = set.Value;
                    }
                    break;
            }
        }
        if (module && changed) return "SET QUOTED_IDENTIFIER in a procedure, function or trigger batch";
        batches.Add((start, length, value));
        return null;
    }

    // SetOptions reads the SET statement whose SET token is at tokens[i]:
    // SET, option names separated by commas, then ON or OFF. It returns
    // the value, or null for any other SET, and reports whether the names
    // include QUOTED_IDENTIFIER and ANSI_DEFAULTS.
    static bool? SetOptions(IList<TSqlParserToken> tokens, int i, out bool quotedIdentifier, out bool ansiDefaults)
    {
        quotedIdentifier = ansiDefaults = false;
        int j = Next(tokens, i);
        while (j < tokens.Count && tokens[j].TokenType == TSqlTokenType.Identifier)
        {
            if (string.Equals(tokens[j].Text, "QUOTED_IDENTIFIER", StringComparison.OrdinalIgnoreCase)) quotedIdentifier = true;
            if (string.Equals(tokens[j].Text, "ANSI_DEFAULTS", StringComparison.OrdinalIgnoreCase)) ansiDefaults = true;
            j = Next(tokens, j);
            if (j >= tokens.Count || tokens[j].TokenType != TSqlTokenType.Comma) break;
            j = Next(tokens, j);
        }
        if (j < tokens.Count && tokens[j].TokenType == TSqlTokenType.On) return true;
        if (j < tokens.Count && tokens[j].TokenType == TSqlTokenType.Off) return false;
        return null;
    }

    // AlterDatabase reports whether the SET token at tokens[i] follows
    // ALTER DATABASE and a name, which sets the database's default and
    // leaves the session as it is.
    static bool AlterDatabase(IList<TSqlParserToken> tokens, int i)
    {
        int name = Previous(tokens, i);
        int database = name < 0 ? -1 : Previous(tokens, name);
        return database >= 0 && tokens[database].TokenType == TSqlTokenType.Database;
    }

    // Previous returns the index of the last token before tokens[i] that
    // is not white space or a comment, or -1 when there is none.
    static int Previous(IList<TSqlParserToken> tokens, int i)
    {
        for (i--; i >= 0; i--)
        {
            var type = tokens[i].TokenType;
            if (type != TSqlTokenType.WhiteSpace && type != TSqlTokenType.SingleLineComment && type != TSqlTokenType.MultilineComment) break;
        }
        return i;
    }

    // Next returns the index of the first token after tokens[i] that is
    // not white space or a comment.
    static int Next(IList<TSqlParserToken> tokens, int i)
    {
        for (i++; i < tokens.Count; i++)
        {
            var type = tokens[i].TokenType;
            if (type != TSqlTokenType.WhiteSpace && type != TSqlTokenType.SingleLineComment && type != TSqlTokenType.MultilineComment) break;
        }
        return i;
    }

    // Money rewrites each money literal with no digit before its decimal
    // point, such as $.99 or € .5, which the server accepts and ScriptDom
    // does not: it swaps the point with the digit after it ($9.9, € 5.),
    // which keeps every offset. Only spaces may sit between the symbol and
    // the point, as on the server. A site counts when ScriptDom then reads
    // a money token from the symbol over the swapped digit, so a symbol
    // inside a string, a comment or a name is left as it is.
    static string Money(TSqlParser parser, string sql)
    {
        var sites = new List<(int symbol, int point)>();
        for (int i = 0; i < sql.Length; i++)
        {
            if (char.GetUnicodeCategory(sql[i]) != System.Globalization.UnicodeCategory.CurrencySymbol) continue;
            int p = i + 1;
            while (p < sql.Length && sql[p] == ' ') p++;
            if (p + 1 < sql.Length && sql[p] == '.' && char.IsAsciiDigit(sql[p + 1])) sites.Add((i, p));
        }
        if (sites.Count == 0) return sql;
        while (true)
        {
            char[] buffer = sql.ToCharArray();
            foreach (var s in sites)
            {
                buffer[s.point] = buffer[s.point + 1];
                buffer[s.point + 1] = '.';
            }
            string text = new string(buffer);
            var money = new Dictionary<int, int>();
            foreach (var t in parser.GetTokenStream(new StringReader(text), out IList<ParseError> _))
            {
                if (t.TokenType == TSqlTokenType.Money) money[t.Offset] = t.Offset + t.Text.Length;
            }
            if (sites.RemoveAll(s => !money.TryGetValue(s.symbol, out int end) || end <= s.point + 1) == 0) return text;
            if (sites.Count == 0) return sql;
        }
    }

    // sqlcmd commands that osql-compatible scripts may write without the
    // colon.
    static readonly HashSet<string> BareCommands = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        { "ed", "reset", "quit", "exit" };

    // Prepare reads a text the way sqlcmd treats it before the server sees
    // it. It works on ScriptDom's own tokens, so a GO line inside a string
    // or a comment is not a line. It returns null and the text to parse
    // when the check can judge the text, or the reason the whole text is
    // left unchecked:
    //   - a $( anywhere: sqlcmd substitutes a scripting variable there,
    //     inside strings and comments too;
    //   - a line that opens, after white space or comments, with a sqlcmd
    //     command (":", "!!", or ed, reset, quit, exit);
    //   - a GO token that has anything before it on its line, or anything
    //     after it other than one count and a "--" comment, since sqlcmd
    //     may not cut there while ScriptDom does.
    // Where ScriptDom reads GO as a plain word, as in "select 1; GO", the
    // text is checked like any other.
    // A GO line with a count is a batch separator to sqlcmd and an error
    // to ScriptDom, so the count is overwritten with spaces and every
    // offset stays where it was.
    // Money literals are rewritten first, since ScriptDom stops reading
    // tokens at one it does not accept. tokens are the tokens of the
    // rewritten text.
    static string? Prepare(TSqlParser parser, string sql, out string text, out IList<TSqlParserToken> tokens)
    {
        text = sql;
        tokens = new List<TSqlParserToken>();
        if (sql.Contains("$(")) return "sqlcmd variable reference";
        text = Money(parser, sql);
        tokens = parser.GetTokenStream(new StringReader(text), out IList<ParseError> _);
        char[]? buffer = null;
        bool lineStart = true;          // only white space since the last newline
        bool lineStartOrComment = true; // only white space and comments since it
        for (int i = 0; i < tokens.Count; i++)
        {
            var t = tokens[i];
            if (t.TokenType == TSqlTokenType.EndOfFile) break;
            if (t.TokenType == TSqlTokenType.WhiteSpace)
            {
                if (t.Text.Contains('\n')) lineStart = lineStartOrComment = true;
                continue;
            }
            if (t.TokenType == TSqlTokenType.SingleLineComment || t.TokenType == TSqlTokenType.MultilineComment)
            {
                lineStart = false;
                continue;
            }
            if (lineStartOrComment && t.TokenType != TSqlTokenType.Go)
            {
                if (t.TokenType == TSqlTokenType.Colon) return "sqlcmd command";
                if (t.TokenType == TSqlTokenType.Bang && i + 1 < tokens.Count && tokens[i + 1].TokenType == TSqlTokenType.Bang)
                    return "sqlcmd shell command";
                if (BareCommands.Contains(t.Text ?? "")) return "sqlcmd command";
            }
            if (t.TokenType == TSqlTokenType.Go)
            {
                if (!lineStart) return "GO after other text on its line";
                bool sawCount = false, sawComment = false;
                for (int j = i + 1; j < tokens.Count; j++)
                {
                    var u = tokens[j];
                    if (u.TokenType == TSqlTokenType.EndOfFile) break;
                    if (u.TokenType == TSqlTokenType.WhiteSpace)
                    {
                        if (u.Text.Contains('\n')) break;
                        continue;
                    }
                    if (u.TokenType == TSqlTokenType.Integer && !sawCount && !sawComment)
                    {
                        sawCount = true;
                        buffer ??= text.ToCharArray();
                        for (int k = 0; k < u.Text.Length; k++) buffer[u.Offset + k] = ' ';
                        continue;
                    }
                    if (u.TokenType == TSqlTokenType.SingleLineComment)
                    {
                        sawComment = true;
                        continue;
                    }
                    return "GO line sqlcmd may not read as a separator";
                }
            }
            lineStart = lineStartOrComment = false;
        }
        if (buffer != null) text = new string(buffer);
        return null;
    }
}
