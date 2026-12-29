#!/bin/sh
# Starts the desktop app that build.sh built, on the first Electron that fits the system:
#
#   packaging/containers/start-desktop.sh [Electron options]
#
# 1. $ELECTRON, a command or path.
# 2. The one from npm, which needs glibc.
# 3. The system's package: `electron` or the newest `electron<version>`.
# 4. On musl, Alpine's build with its own copies of the libraries it needs. Nothing is installed.
#
# UPDATE=1 fetches the newest build from Alpine again.
# shellcheck disable=SC2016 # the node script uses template literals
set -eu
cd "$(dirname "$0")/../../apps/desktop"

tools="${XDG_CACHE_HOME:-$HOME/.cache}/t3code-build"

fail() {
  echo "error: $*" >&2
  exit 1
}

# Alpine's build runs on other musl systems, but links about 150 libraries that they have in other versions or
# with other features. It looks for libraries in its own folder first, so copies there affect no other program.
fetch_alpine_electron() {
  arch=$(uname -m)
  # A release image brings apk and the keys that sign the packages. The packages themselves come from edge.
  case "$arch" in
    x86_64) sha256=b1382140c8e6c1b83d2aa7a1e2f1ea96d049110e9e75f79ea64af63ec0fa5a53 ;;
    aarch64) sha256=ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964 ;;
    *) fail "Alpine has no Electron for $arch." ;;
  esac
  mirror=https://dl-cdn.alpinelinux.org/alpine
  image="$mirror/v3.25/releases/$arch/alpine-minirootfs-3.25.1-$arch.tar.gz"

  echo "==> Fetching Alpine's Electron into $tools/electron" >&2
  mkdir -p "$tools"
  work=$(mktemp -d "$tools/electron.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  root="$work/root"
  mkdir "$root"
  node --input-type=module -e '
    import { createHash } from "node:crypto";
    import { writeFileSync } from "node:fs";
    const [url, sha256, file] = process.argv.slice(1);
    const response = await fetch(url);
    if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`);
    const data = Buffer.from(await response.arrayBuffer());
    if (createHash("sha256").update(data).digest("hex") !== sha256) throw new Error(`${url}: wrong checksum`);
    writeFileSync(file, data);
  ' "$image" "$sha256" "$work/image.tar.gz"
  tar -xzf "$work/image.tar.gz" -C "$root"
  printf "$mirror/edge/%s\n" main community testing > "$root/etc/apk/repositories"

  alpine() {
    "$root/lib/ld-musl-$arch.so.1" --library-path "$root/lib:$root/usr/lib:$root/usr/lib/pulseaudio" "$@"
  }
  alpine "$root/sbin/apk" --root "$root" --keys-dir "$root/etc/apk/keys" --usermode --no-scripts --no-cache \
    --no-progress --quiet add electron >&2

  electron_dir="$root/usr/lib/electron"
  # NSS opens these while running. Copies from another version of NSS would not fit.
  for module in softokn3 freebl3 freeblpriv3 nssckbi; do
    cp -L "$root/usr/lib/lib$module.so" "$electron_dir/"
  done
  for binary in "$electron_dir/electron" "$electron_dir"/lib*3.so "$electron_dir/libnssckbi.so"; do
    alpine --list "$binary" || fail "Alpine's Electron lacks a library."
  done > "$work/libraries"
  # The system's own musl has to stay, because it also loads the graphics drivers.
  sed -n 's/^.* => \(.*\) (0x.*$/\1/p' "$work/libraries" | grep -v '/ld-musl-\|/libc\.musl-' | sort -u > "$work/copy"
  # A library found outside would be this system's, which others may not have.
  ! grep -v "^$root/" "$work/copy" >&2 || fail "These libraries are not from Alpine."
  while read -r library; do
    [ -e "$electron_dir/${library##*/}" ] || cp -L "$library" "$electron_dir/"
  done < "$work/copy"

  rm -rf "$tools/electron"
  mv "$electron_dir" "$tools/electron"
  rm -rf "$work"
  trap - EXIT
}

find_electron() {
  if [ -n "${ELECTRON:-}" ]; then
    command -v "$ELECTRON" || fail "Not found: $ELECTRON"
    return
  fi

  glibc=$(node -p 'process.report.getReport().header.glibcVersionRuntime ?? ""')
  if [ -n "$glibc" ]; then
    node scripts/ensure-electron-runtime.mjs | tail -n 1
    return
  fi

  # FreeBSD's packages carry the major version in their name and can be installed side by side.
  newest=$(
    IFS=:
    for dir in $PATH; do
      ls "$dir" 2>/dev/null
    done | sed -n 's/^electron\([0-9][0-9]*\)$/\1/p' | sort -n | tail -n 1
  )
  command -v electron || command -v "electron$newest" && return

  [ "$(uname -s)" = Linux ] || fail "Install your system's Electron package. README.md names it."
  [ -z "${UPDATE:-}" ] && [ -x "$tools/electron/electron" ] || fetch_alpine_electron
  echo "$tools/electron/electron"
}

[ -f dist-electron/main.cjs ] || fail "Build the app first: packaging/containers/build.sh"
electron=$(find_electron)
[ -n "$electron" ] || fail "No Electron found."

# Chromium refuses to start as root with its sandbox. npm cannot install the sandbox helper with the permissions it
# needs, and Ubuntu blocks the alternative, so the repo's own launcher turns it off there as well.
case "$electron" in
  */node_modules/*) [ -u "${electron%/*}/chrome-sandbox" ] || set -- --no-sandbox "$@" ;;
  *) [ "$(id -u)" != 0 ] || set -- --no-sandbox "$@" ;;
esac

unset ELECTRON_RUN_AS_NODE
exec "$electron" "$@" dist-electron/main.cjs
