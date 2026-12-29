#!/bin/sh
# Starts the T3 Code server and command line (`t3`) that build.sh built. Takes the same arguments as `t3`:
#
#   packaging/containers/start-cli.sh [serve | pair | ...]
set -eu
# Stays in the current folder, because `t3` opens it as a project.
cli="$(cd "$(dirname "$0")/../.." && pwd)/apps/server/dist/bin.mjs"

[ -f "$cli" ] || {
  echo "error: Build it first: packaging/containers/build.sh" >&2
  exit 1
}

set -- "$cli" "$@"
# FreeBSD caps the data segment at 1 GB on arm64, and Node would size its heap to fit, at about 560 MB.
[ "$(uname -sm)" != "FreeBSD arm64" ] || set -- --max-old-space-size=4096 "$@"
exec node "$@"
