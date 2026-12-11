# cobe-linter

Multi-language linter image for COBE's sandboxed lint runs.

```bash
docker pull ghcr.io/zinc-sig/linter:latest
```

## Unified interface

The image ships one static CLI, `/usr/local/bin/cobe-lint`, which implements
the whole contract with [zinc-sig/core](https://github.com/zinc-sig/core).
[`docs/CONTRACT.md`](docs/CONTRACT.md) is the authoritative spec.

- `cobe-lint serve` is the container's main process (the image's default
  command, under `tini`). It is an HTTP/1.1 JSON server on the unix socket
  `/tmp/cobe-lint.sock`, plus an optional TCP listener that requires a
  shared token (`--listen :8080 --token-file <path>`, used on Kubernetes).
  Core sends `POST /v1/lint` with the language, filename and code and gets
  the unified findings report back. The server lints with warm tools: a
  resident javac JVM for Java, a Go build cache warmed at startup,
  and ruff or clang-tidy as one-shot processes in a fresh workspace per
  request. It bounds concurrency with `--workers` and a short queue,
  answers `busy` beyond that, enforces a per-request deadline (`8s`), keeps
  a per-question asset cache (`PUT /v1/assets/...`), and reports
  `/healthz/live` and `/healthz/ready`.
- `cobe-lint dial-stdio` bridges its stdin and stdout to that socket. On
  Docker, core opens each pooled connection as an exec of it, so a lint
  costs no exec.
- `cobe-lint manifest` prints the language manifest (language ids, display
  names, and lint commands), and `cobe-lint lint <language> <file>
  [<file>...]` runs the native tool once and prints unified findings JSON:
  exit `0` means findings are data, non-zero means operational failure.
  Both stay for debugging and the conformance suite.

Workspace filenames are core's deployment config, not the image's.

```bash
# Run the server the way core does on Docker and lint through dial-stdio.
docker run -d --name linter --network none cobe-linter:dev \
  /usr/local/bin/cobe-lint serve --socket /tmp/cobe-lint.sock --workers 4
printf 'GET /healthz/ready HTTP/1.1\r\nHost: linter\r\nConnection: close\r\n\r\n' \
  | docker exec -i linter /usr/local/bin/cobe-lint dial-stdio
```

## Image contents

| Toolchain | Version | Native invocation (run by `cobe-lint`) |
|---|---|---|
| Ruff (python312, python313) | 0.15.21 (one native binary shared by the python languages, installed by a pinned [uv](https://github.com/astral-sh/uv)) | `/usr/local/bin/ruff check --no-cache --output-format=json --target-version py<NN> <files>` |
| javac (java) | the compiler of the `eclipse-temurin:21-jdk` build stage, in a jlink'ed minimal Java 21 runtime | `/opt/java/bin/java -jar /opt/javac-worker.jar --once --release <N> <files>` |
| Clang-Tidy (c, cpp11, cpp14) | Debian 13 (trixie) repositories (LLVM 19) | `clang-tidy <files> -- -std=<pinned standard>` |
| Go | 1.24.0 | `go vet <files>` |
| sqlsyntax (mssql, mysql, postgresql) | built from [`tools/sqlsyntax`](tools/sqlsyntax), whose `go.mod` pins [pg_query_go](https://github.com/pganalyze/pg_query_go) (the PostgreSQL 17 parser) and the [TiDB parser](https://github.com/pingcap/tidb/tree/master/pkg/parser), and whose `mssql/TSqlSyntax.csproj` pins [ScriptDom](https://github.com/microsoft/SqlScriptDOM) 180.154.0, run on the .NET 10.0.15 runtime | `/usr/local/bin/sqlsyntax --dialect <dialect> <files>` |

Each pin lives in the `tools:` section of
[`languages/manifest.yaml`](languages/manifest.yaml) — a one-line diff to
bump — and the Dockerfile build stage bakes them into the install steps
via `cmd/toolversions`.

## Language versions

What language level each linter checks, pinned or probed in the image so a
toolchain bump cannot silently move it:

Every value below is a field of the language's stanza in
[`languages/manifest.yaml`](languages/manifest.yaml):

| Language | Linted as | Determined by |
|---|---|---|
| python312 | Python 3.12 | `with.target: py312` (ruff `--target-version`) |
| python313 | Python 3.13 | `with.target: py313` (ruff `--target-version`) |
| java | Java SE 11 syntax and API | `with.release: "11"` (javac `--release 11`) |
| c | `-std=gnu17` | `with.std: gnu17` (pins clang 19's probed default) |
| cpp11 | `-std=gnu++11` | `with.std: gnu++11` (GNU dialect, matching the gnu17 precedent) |
| cpp14 | `-std=gnu++14` | `with.std: gnu++14` (GNU dialect, matching the gnu17 precedent) |
| go | Go 1.24 | the pinned Go toolchain's typechecker |
| mssql | SQL Server 2022 syntax, `QUOTED_IDENTIFIER` on at the start | `with.dialect: mssql` (ScriptDom's `TSql160Parser`) |
| mysql | MySQL 8 syntax | `with.dialect: mysql` (the TiDB parser) |
| postgresql | PostgreSQL 17 syntax | `with.dialect: postgresql` (PostgreSQL's own parser) |

Python versions stay decoupled from the base image, and more simply than
before: no interpreter ships at all. One pinned ruff binary lints every
Python line, so adding e.g. python314 is a new stanza whose `with:` block
sets `target: py314` — no interpreter or virtualenv install behind it.

Java versions work the same way. The image's one javac checks each Java
stanza against the API signatures of its `with.release`, so adding e.g.
java17 is a stanza with `release: "17"`; JDK 21's javac covers releases 8
to 21. Core's language registry decides which id a question uses.

The SQL languages report syntax errors only. No database is behind the
check, so a misspelled table or column name is not a finding. PostgreSQL
is parsed by that server's own parser, so the verdict is the server's.
MySQL has no such library; the TiDB parser stands in for it, and a
statement is left unchecked where that parser is known to differ from
the server: stored programs and what follows one written without a
`DELIMITER` command, a few statement kinds, `SELECT ... INTO @variable`
and `JSON_TABLE`.

SQL Server is parsed by ScriptDom, the T-SQL parser of Microsoft's SQL
tools, as SQL Server 2022. The file is read the way `sqlcmd -I` sends it
to the server: a `GO` line ends a batch, a count after `GO` is ignored,
and the first error of each batch is reported. `QUOTED_IDENTIFIER` is on
at the start, and a `SET QUOTED_IDENTIFIER` carries into the batches
after it, as the server keeps it for the session. A money literal with no
digit before its point, such as `$.99`, is read as the server reads it.
A file is left unchecked as a whole when sqlcmd would change its text
first: it holds a scripting variable reference `$(`, a line opens with a
sqlcmd command (a `:` command, `!!`, `ed`, `reset`, `quit` or `exit`), or
a `GO` line holds more than a count and a `--` comment. It is also left
unchecked where ScriptDom reads `QUOTED_IDENTIFIER` differently from the
server inside a batch: a `SET ANSI_DEFAULTS` or a
`SET QUOTED_IDENTIFIER` that changes the value, the second only in a
batch that names a procedure, function or trigger.
ScriptDom accepts a few statements the server rejects; `mssqlMisses` in
`tools/sqlsyntax/mssql_test.go` lists the recorded ones. The check is a
.NET program, `tools/sqlsyntax/mssql`, that sqlsyntax runs once per lint;
it starts in about 0.2 seconds.

`tools/sqlsyntax/testdata` holds statements with each server's recorded
verdict; the checker must agree with them.

Oracle has no language here. A SQL language gets a check only when its
parser reports no error on a statement the server accepts, and every
PL/SQL parser tried reported errors on statements Oracle accepts.

## Key paths

- `/usr/local/bin/cobe-lint` — the unified CLI (the only path core hardcodes)
- `/usr/local/bin/ruff` — the shared ruff binary behind the python languages
- `/usr/local/bin/sqlsyntax` — the SQL syntax checker behind the mssql,
  mysql and postgresql languages (source in `tools/sqlsyntax`, a Go module
  of its own)
- `/opt/sqlsyntax/mssql`: the T-SQL check sqlsyntax runs for mssql
  (source in `tools/sqlsyntax/mssql`)
- `/opt/dotnet`: the .NET runtime the T-SQL check runs on
- `/opt/java` — jlink'ed minimal Java runtime holding javac and the API
  signatures of every `--release` version
- `/opt/javac-worker.jar`, `/opt/javac-warmup/Warmup.java` — the javac
  worker, which `cobe-lint serve` keeps running for Java lints and the
  one-shot CLI runs once, and its warm-up sample (source and Go supervisor
  in `internal/javacworker`; protocol in docs/CONTRACT.md Appendix A)
- `/usr/bin/tini` — the entrypoint; it runs as PID 1 and reaps the
  orphaned children of killed tools
- `/tmp/cobe-lint.sock` — the server's unix socket (`--socket`)
- `/tmp/cobe-lint-ws-*` — per-request lint workspaces (`--work-dir`),
  removed after each lint
- `/workspace/lint-cache` — the per-question asset cache (`--cache-dir`),
  emptied at every start
- `/tmp/cobe-gocache` — the Go build cache `go vet` uses, warmed once at
  startup

Source: the server in `internal/serve`, `dial-stdio` in
`internal/dialstdio`, the javac worker in `internal/javacworker`.
The image runs as the non-root `linter` user, and its label
`org.zinc-sig.linter.serve-protocol` names the serve protocol it
implements.

## Adding a language (fork guide)

In short: add a stanza to
[`languages/manifest.yaml`](languages/manifest.yaml) — everything else
(manifest JSON, CLI, conformance tests) derives from that file. When the
language needs a tool the image doesn't have yet, also implement the
`linter.Linter` driver in `languages/internal/<tool>/` (with an
inline-fixture `Parse` unit test), install the tool in the
[`Dockerfile`](Dockerfile), and pin its release in the manifest's `tools:`
section. The workspace filename the language lints under is core's
deployment config, not this repo's. See
[`docs/ADDING_A_LANGUAGE.md`](docs/ADDING_A_LANGUAGE.md) for a complete
worked example (shellcheck).

## Tags

| Tag | Meaning |
|---|---|
| `latest` | most recent build of `main` |
| `X.Y.Z` | minted automatically on every push to `main` (patch bump of the latest `vX.Y.Z` git tag) — pin these in production config |
| `X.Y`, `X` | published alongside manually pushed git tags `vX.Y.Z` |
| `sha-<commit>` | every non-PR build, for traceability |

CI (`.github/workflows/publish.yml`) lints the Dockerfile, runs the unit and
conformance tests against a freshly built image, and publishes multi-arch
(amd64/arm64) images on pushes and tags. Every `main` push also creates the
next `vX.Y.Z` git tag itself, so versions need no manual tagging and are never
re-published.

## Local build & test

```bash
go vet ./... && go test ./...     # unit tests (parsers, CLI, manifest, serve, dial-stdio, worker supervisor)
(cd tools/sqlsyntax && go vet ./... && go test ./...)   # the SQL syntax checker, a module of its own (needs a C compiler)
# The SQL Server tests run against a published TSqlSyntax.dll (needs the .NET 10 SDK);
# without SQLSYNTAX_MSSQL_DLL they are skipped, and under CI they fail.
(cd tools/sqlsyntax && dotnet publish mssql/TSqlSyntax.csproj -c Release -o /tmp/tsqlsyntax \
  && SQLSYNTAX_MSSQL_DLL=/tmp/tsqlsyntax/TSqlSyntax.dll go test ./...)
docker build -t cobe-linter:dev .
go test -tags conformance ./...   # image conformance (IMAGE=<tag> to override)
# Java throughput through dial-stdio against a core-shaped container
COBE_LINT_BENCH=1 go test -tags conformance -run TestServeJavaThroughput -v ./tests/
```
