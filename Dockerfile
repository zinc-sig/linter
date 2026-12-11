# syntax=docker/dockerfile:1

# --- build stage: static cobe-lint CLI (docs/CONTRACT.md) --------------------
FROM golang:1.25 AS build

WORKDIR /src
COPY go.mod go.sum ./
COPY linter/ linter/
COPY languages/ languages/
COPY internal/ internal/
COPY cmd/ cmd/
# Toolchain pins live in languages/manifest.yaml (embedded into the CLI);
# cmd/toolversions exports them for the runtime stage's install steps.
# DL3062 misfires here: ./cmd/toolversions is a local package in this
# module, not a remote `go install` target one could pin.
# hadolint ignore=DL3062
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/cobe-lint ./cmd/cobe-lint \
    && go run ./cmd/toolversions > /out/tool-versions.sh

# --- sqlsyntax stage: the SQL syntax checker (tools/sqlsyntax) ---------------
# A module and a stage of its own: it links PostgreSQL's parser, which is C
# and needs cgo, and its parsers need a newer Go release than the CLI. The
# binary is linked statically, so the runtime stage adds no library for it.
FROM golang:1.27 AS sqlsyntax

WORKDIR /src
COPY tools/sqlsyntax/go.mod tools/sqlsyntax/go.sum ./
RUN go mod download
COPY tools/sqlsyntax/ ./
RUN CGO_ENABLED=1 go build -trimpath -tags netgo,osusergo \
    -ldflags='-s -w -linkmode external -extldflags "-static"' -o /out/sqlsyntax .

# --- mssql stage: the T-SQL check behind the sqlsyntax mssql dialect ---------
# ScriptDom, Microsoft's T-SQL parser, is a .NET library, so the check is a
# small .NET program (tools/sqlsyntax/mssql) that sqlsyntax runs. It is
# published framework-dependent and holds IL only, so it is built once on
# the build platform and runs on the .NET runtime the runtime stage
# installs for the target architecture. Its project file pins ScriptDom.
# The SDK runs on the build platform rather than under emulation, which is
# what DL3029 warns about.
# hadolint ignore=DL3029
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0 AS mssql

ENV DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1

WORKDIR /src
COPY tools/sqlsyntax/mssql/TSqlSyntax.csproj ./
RUN dotnet restore
COPY tools/sqlsyntax/mssql/ ./
RUN dotnet publish --no-restore -c Release -o /out/mssql

# --- jre stage: minimal jlink'ed Java runtime holding the compiler ----------
# eclipse-temurin:21-jdk: a pinned, multi-arch (amd64+arm64) JDK shipping
# javac/jlink; only the worker jar and the jlink'ed runtime below are
# copied onward, so the JDK bulk never reaches the final image. Its javac
# is the Java linter: a JDK bump moves the compiler, and the --release
# versions it supports, with it.
FROM eclipse-temurin:21-jdk AS jre

# The javac worker (docs/CONTRACT.md Appendix A). It uses javac's task pool
# and platform provider, which jdk.compiler does not export: it is
# compiled with --add-exports (which --release does not allow, hence
# -source/-target) and its jar manifest carries the same exports for
# `java -jar`.
COPY internal/javacworker/java/JavacWorker.java /worker-src/JavacWorker.java
RUN javac -source 21 -target 21 -proc:none -Xlint:all,-path,-options -Werror \
    --add-exports jdk.compiler/com.sun.tools.javac.api=ALL-UNNAMED \
    --add-exports jdk.compiler/com.sun.tools.javac.platform=ALL-UNNAMED \
    -d /worker-classes /worker-src/JavacWorker.java \
    && printf 'Main-Class: JavacWorker\nAdd-Exports: jdk.compiler/com.sun.tools.javac.api jdk.compiler/com.sun.tools.javac.platform\n' > /worker.mf \
    && jar --create --file /javac-worker.jar --manifest /worker.mf -C /worker-classes .

# A stripped runtime with the compiler (output kept off /opt/java, where
# this base image parks its own JDK). jdk.compiler carries lib/ct.sym, the
# API signatures of every --release version; jdk.zipfs is the file system
# javac opens ct.sym with, a service that jlink does not add by itself;
# java.management reports the old generation's use after a collection,
# which decides when the worker rebuilds a thread's compiler.
RUN jlink --add-modules java.compiler,jdk.compiler,jdk.zipfs,java.management \
    --strip-debug --no-header-files --no-man-pages --compress=zip-6 \
    --output /jlinked \
    && test -f /jlinked/lib/ct.sym

# --- ruff stage: pinned ruff binary for the python<NN> languages -------------
# Runs in its own stage so uv, its install scratch, and the tool venv never
# reach the final image; only the single ruff binary is copied onward.
FROM debian:13-slim AS ruff

# uv installs the pinned ruff below. Copied from the official image —
# pinned by tag, never `latest`, for reproducibility — whose multi-arch
# manifest covers both amd64 and arm64 builds without a curl|sh bootstrap;
# uv resolves the matching ruff wheel per build platform.
COPY --from=ghcr.io/astral-sh/uv:0.11.28 /uv /usr/local/bin/uv

# ruff itself is a native binary with no Python dependency; the throwaway
# interpreter uv auto-installs only assembles the tool venv and stays in
# this stage. Everything lands under /opt (not uv's /root defaults) so the
# copy below has a stable source; no download cache is kept.
ENV UV_NO_CACHE=1 \
    UV_PYTHON_INSTALL_DIR=/opt/python-scratch \
    UV_TOOL_DIR=/opt/uv-tools \
    UV_TOOL_BIN_DIR=/opt/uv-bin

COPY --from=build /out/tool-versions.sh /opt/tool-versions.sh

# hadolint ignore=SC1091
RUN . /opt/tool-versions.sh \
    && uv tool install "ruff==${RUFF_VERSION}"

# --- runtime stage -----------------------------------------------------------
# Pinned to the Debian 13 (trixie) slim variant rather than the floating
# `stable-slim` tag so a Debian major release can't silently change the
# clang-tidy toolchain. No Python interpreter ships at all — ruff is a
# native binary and each python<NN> package selects its dialect via
# --target-version — and Java doesn't come from Debian either (the jre
# stage jlinks a minimal runtime holding javac).
FROM debian:13-slim

LABEL org.opencontainers.image.source="https://github.com/zinc-sig/linter" \
      org.opencontainers.image.description="Multi-language linter image (ruff, javac, clang-tidy, go vet, sqlsyntax) for COBE sandbox lint runs"

# Fail piped RUNs (curl | tar) on the producer side too, not just the consumer.
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Version pins generated from languages/manifest.yaml (see
# cmd/toolversions) — bump a pin by editing the manifest.
COPY --from=build /out/tool-versions.sh /opt/tool-versions.sh

# Docs, man pages, and locales are dead weight in a headless lint image;
# purge them in the same layer that installs the packages. Two big
# clang-tools byproducts go too: c-index-test (a libclang test harness) and
# libclang's C API library — clang-tidy links only libclang-cpp/libLLVM
# (ldd-verified), neither of these (the *-linux-gnu glob keeps the removal
# multi-arch).
RUN apt-get update && apt-get install -y --no-install-recommends \
    clang-tidy \
    curl \
    ca-certificates \
    coreutils \
    tini \
    && rm -rf /var/lib/apt/lists/* \
    /usr/share/doc /usr/share/man /usr/share/info /usr/share/locale \
    /usr/lib/llvm-19/bin/c-index-test \
    /usr/lib/*-linux-gnu/libclang-19.so*

# Minimal Java runtime and the javac worker from the jre stage.
COPY --from=jre /jlinked /opt/java
COPY --from=jre /javac-worker.jar /opt/javac-worker.jar
COPY internal/javacworker/java/Warmup.java /opt/javac-warmup/Warmup.java

# The pinned ruff binary — a self-contained native executable (the tool
# venv it was installed into stays behind in the ruff stage) — at the
# stable path languages/internal/ruff references.
COPY --from=ruff /opt/uv-tools/ruff/bin/ruff /usr/local/bin/ruff

# The SQL syntax checker behind the mssql, mysql and postgresql languages,
# at the stable path languages/internal/sqlsyntax references, and the T-SQL
# check it runs for mssql, at the path tools/sqlsyntax/mssql.go names.
COPY --from=sqlsyntax /out/sqlsyntax /usr/local/bin/sqlsyntax
COPY --from=mssql /out/mssql /opt/sqlsyntax/mssql

ARG TARGETARCH
# `go vet` rebuilds stdlib export data from source, so src/ and pkg/ must
# stay; the toolchain's own test corpus, api metadata, and docs are dead
# weight here.
# hadolint ignore=SC1091
RUN . /opt/tool-versions.sh \
    && curl -fsSL "https://go.dev/dl/go${GO_VERSION}.linux-${TARGETARCH}.tar.gz" | tar -xz -C /usr/local \
    && rm -rf /usr/local/go/test /usr/local/go/api /usr/local/go/doc

ENV PATH="/usr/local/go/bin:${PATH}"

# The .NET runtime the T-SQL check runs on, Microsoft's build for the
# target architecture, at /opt/dotnet. It starts on the libraries the image
# already has, and the check runs with invariant globalization, so no ICU
# package is needed. The debugger, crash-dump, tracing and alternative
# garbage collector libraries are not used by the check.
# hadolint ignore=SC1091
RUN . /opt/tool-versions.sh \
    && case "${TARGETARCH}" in \
         amd64) arch=x64 ;; \
         arm64) arch=arm64 ;; \
         *) echo "no .NET runtime for ${TARGETARCH}" >&2; exit 1 ;; \
       esac \
    && mkdir -p /opt/dotnet \
    && curl -fsSL "https://builds.dotnet.microsoft.com/dotnet/Runtime/${DOTNET_VERSION}/dotnet-runtime-${DOTNET_VERSION}-linux-${arch}.tar.gz" \
       | tar -xz -C /opt/dotnet \
    && fx="/opt/dotnet/shared/Microsoft.NETCore.App/${DOTNET_VERSION}" \
    && rm -f "$fx/createdump" "$fx/libmscordbi.so" "$fx/libmscordaccore.so" \
       "$fx/libclrgc.so" "$fx/libclrgcexp.so" "$fx/libcoreclrtraceptprovider.so"

# Unified linter CLI (docs/CONTRACT.md): `cobe-lint serve` is the
# container's HTTP lint server and `cobe-lint dial-stdio` bridges an exec
# to its socket; `cobe-lint manifest` and `cobe-lint lint <language>
# <file>...` stay for debugging and the conformance suite.
COPY --from=build /out/cobe-lint /usr/local/bin/cobe-lint

# /workspace holds serve's asset cache by default, so the linter user owns
# it (core mounts a tmpfs over it).
RUN mkdir -p /workspace && useradd -m -s /bin/false linter && chown linter:linter /workspace

# The serve protocol this image implements (docs/CONTRACT.md section 7.4).
LABEL org.zinc-sig.linter.serve-protocol="1"

USER linter

# tini runs as PID 1 and reaps the orphaned children of killed tools, which
# would otherwise count against the container's pid limit.
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["/usr/local/bin/cobe-lint", "serve"]
