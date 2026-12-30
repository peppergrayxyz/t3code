#!/bin/sh
# Starts the desktop app that build.sh built and checks that its window shows the web app.
# Needs a display, such as Xvfb.
#
#   packaging/containers/smoke-test-desktop.sh [Electron options]
# shellcheck disable=SC2016 # the node script uses template literals
set -eu
cd "$(dirname "$0")/../.."

port=${PORT:-4796}
# The app writes to the home folder, so it gets an empty one. Downloads still go to the real cache.
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
HOME=$(mktemp -d)
export HOME T3CODE_HOME="$HOME/.t3" T3CODE_TELEMETRY_ENABLED=false
unset XDG_CONFIG_HOME XDG_DATA_HOME
# The test looks for English text.
export LANGUAGE=en
log="$HOME/smoke-test.log"

# basic: does not touch the user's keyring.
packaging/containers/start-desktop.sh --password-store=basic --remote-debugging-port="$port" "$@" > "$log" 2>&1 &
app=$!

cleanup() {
  kill "$app" 2>/dev/null || true
  wait "$app" 2>/dev/null || true
  rm -rf "$HOME"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

node --input-type=module -e '
  import { readFileSync } from "node:fs";
  const [port, pid, log] = process.argv.slice(1);

  // A new user sees one or the other. Any text is not enough, because error pages have some too.
  const headings = ["Set up your agents", "What should we work on?"];

  const readWindow = async () => {
    const signal = AbortSignal.timeout(10_000);
    const targets = await (await fetch(`http://127.0.0.1:${port}/json`, { signal })).json();
    const page = targets.find(({ type, url }) => type === "page" && url.startsWith("t3code://app/"));
    if (!page) throw new Error(`No window among ${JSON.stringify(targets.map(({ type, url }) => [type, url]))}`);
    const socket = new WebSocket(page.webSocketDebuggerUrl);
    try {
      return await new Promise((resolve, reject) => {
        signal.onabort = () => reject(new Error("The window did not answer."));
        socket.onclose = () => reject(new Error("The window closed."));
        socket.onmessage = ({ data }) => {
          const { value } = JSON.parse(data).result?.result ?? {};
          if (!value) reject(new Error(`The window shows no text. Is a font installed? ${data}`));
          else if (headings.some((heading) => value.includes(heading))) resolve(value);
          else reject(new Error(`The window shows something else: ${value}`));
        };
        socket.onopen = () =>
          socket.send(
            JSON.stringify({
              id: 1,
              method: "Runtime.evaluate",
              params: { expression: `document.querySelector("#root")?.innerText.trim()` },
            }),
          );
      });
    } finally {
      socket.close();
    }
  };

  const deadline = Date.now() + 120_000;
  let text;
  let problem;
  while (!text) {
    process.kill(Number(pid), 0); // Throws once the app has exited.
    if (Date.now() > deadline) throw problem;
    await new Promise((resolve) => setTimeout(resolve, 1000));
    try {
      // The window has text before the server that the app starts has answered.
      if (!readFileSync(log, "utf8").includes("backend ready")) throw new Error("The server is not ready.");
      text = await readWindow();
    } catch (error) {
      problem = error;
    }
  }
  console.log(`ok: desktop window ("${text.replace(/\s+/g, " ").slice(0, 80)}")`);
' "$port" "$app" "$log" || {
  echo "error: The desktop app did not start." >&2
  tail -n 60 "$log" >&2
  exit 1
}
