#!/bin/sh
# Starts the server that build.sh built and checks the native parts that differ between systems.
#
#   packaging/containers/smoke-test.sh
# shellcheck disable=SC2016 # the node scripts use template literals
set -eu
cd "$(dirname "$0")/../.."

os=$(uname -s)
port=${PORT:-4795}
T3CODE_HOME=$(mktemp -d)
export T3CODE_HOME T3CODE_TELEMETRY_ENABLED=false
log="$T3CODE_HOME/smoke-test.log"

packaging/containers/start-cli.sh serve --port "$port" > "$log" 2>&1 &
server=$!

cleanup() {
  kill "$server" 2>/dev/null || true
  wait "$server" 2>/dev/null || true
  rm -rf "$T3CODE_HOME"
}
trap cleanup EXIT

fail() {
  echo "error: $*" >&2
  tail -n 40 "$log" >&2
  exit 1
}

# wait_for <seconds> <command...>
wait_for() {
  tries=$1
  shift
  while [ "$tries" -gt 0 ]; do
    if "$@"; then return 0; fi
    kill -0 "$server" 2>/dev/null || return 1
    sleep 1
    tries=$((tries - 1))
  done
  return 1
}

# Another server may already answer on this port, so this one has to report that it is ready first.
serves_web_app() {
  grep -q "T3 Code server is ready" "$log" && node -e '
    fetch(`http://127.0.0.1:${process.argv[1]}/`).then(
      (response) => process.exit(response.status === 200 ? 0 : 1),
      () => process.exit(1),
    );
  ' "$port"
}

# Container images may lack ps, and FreeBSD has no /proc.
runs_resource_monitor() {
  monitor="$(pwd -P)/native/resource-monitor/target/release/t3-resource-monitor"
  if [ "$os" != Linux ]; then
    # shellcheck disable=SC2009 # pgrep would read the path as a pattern.
    ps -axwwo command | grep -qxF "$monitor"
    return
  fi
  # Not the command lines: they would include that of a search for this path.
  for exe in /proc/[0-9]*/exe; do
    [ "$(readlink "$exe" 2>/dev/null)" != "$monitor" ] || return 0
  done
  return 1
}

wait_for 120 serves_web_app || fail "The server did not answer on port $port."
echo "ok: web app"

wait_for 60 runs_resource_monitor || fail "The resource monitor is not running."
echo "ok: resource monitor"

(cd apps/server && node -e '
  let output = "";
  const pty = require("node-pty").spawn("sh", ["-c", "echo pty-$((40 + 2))"], {});
  pty.onData((data) => (output += data));
  pty.onExit(() => process.exit(output.includes("pty-42") ? 0 : 1));
') || fail "node-pty cannot run a shell."
echo "ok: node-pty"

if [ "$os" = Linux ]; then
  # The server opens fff's library on the first search, so a missing one does not show at startup.
  # It runs as a module because fff looks in the wrong place when `node -e` sets __dirname.
  (cd apps/server && node --input-type=module -e '
    import { FileFinder } from "@ff-labs/fff-node";
    const result = FileFinder.create({ basePath: process.argv[1] });
    if (!result.ok) throw new Error(result.error);
    result.value.destroy();
  ' "$T3CODE_HOME") || fail "File search does not load."
  echo "ok: file search"

  (cd apps/marketing && node -e '
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"/>`;
    require("sharp")(Buffer.from(svg)).webp().toBuffer().catch(() => process.exit(1));
  ') || fail "sharp cannot convert an SVG."
  echo "ok: sharp"
fi
