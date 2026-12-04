// Command TSqlSyntax finds the syntax errors in T-SQL files with
// Microsoft's ScriptDom parser, as SQL Server 2022 parses them
// (TSql160Parser) with QUOTED_IDENTIFIER on. sqlsyntax runs it for the
// mssql dialect and turns its output into diagnostics.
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
        var parser = new TSql160Parser(true, SqlEngineType.Standalone);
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
            string? reason = Prepare(parser, sql, out string text);
            if (reason != null)
            {
                json.WriteString("unchecked", reason);
            }
            else
            {
                json.WriteStartArray("errors");
                foreach (var e in Errors(parser, text))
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

    // Errors parses the text and returns the first error ScriptDom reports
    // in each batch. ScriptDom resumes after an error and its next errors
    // in the same batch often repeat the first one a word later; the
    // server does not run a batch with a syntax error either. An error
    // spans the token it sits on, or nothing when no token starts there.
    static List<(int start, int end, string message)> Errors(TSqlParser parser, string text)
    {
        parser.Parse(new StringReader(text), out IList<ParseError> errors);
        var result = new List<(int, int, string)>();
        if (errors.Count == 0) return result;
        var tokens = parser.GetTokenStream(new StringReader(text), out IList<ParseError> _);
        int lastBatch = -1;
        foreach (var e in errors)
        {
            int batch = 0;
            int end = e.Offset;
            foreach (var t in tokens)
            {
                if (t.Offset < e.Offset && t.TokenType == TSqlTokenType.Go) batch++;
                if (t.Offset == e.Offset && t.TokenType != TSqlTokenType.EndOfFile)
                {
                    end = t.Offset + (t.Text?.Length ?? 0);
                    break;
                }
            }
            if (batch == lastBatch) continue;
            lastBatch = batch;
            result.Add((e.Offset, end, e.Message));
        }
        return result;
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
    static string? Prepare(TSqlParser parser, string sql, out string text)
    {
        text = sql;
        if (sql.Contains("$(")) return "sqlcmd variable reference";
        var tokens = parser.GetTokenStream(new StringReader(sql), out IList<ParseError> _);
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
                        buffer ??= sql.ToCharArray();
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
