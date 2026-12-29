#!/bin/sh
# Builds T3 Code from source with the toolchain the system ships, on Linux (glibc, musl) and FreeBSD.
#
#   packaging/containers/build.sh
#
# Runs on any machine with the packages installed that the Dockerfile for its distro lists, and
# builds in this checkout. build-in-container.sh runs it in a container on a copy instead.
# On FreeBSD, README.md lists them.
# The desktop app compiles everywhere, but needs the Electron of your system where there is no glibc.
set -eu
cd "$(dirname "$0")/../.."

os=$(uname -s)
tools="${XDG_CACHE_HOME:-$HOME/.cache}/t3code-build"

fail() {
  echo "error: $*" >&2
  exit 1
}

step() {
  echo "==> $*"
}

npm_install() {
  npm install --no-fund --no-audit --no-update-notifier --loglevel=error --prefix "$@"
}

check_toolchain() {
  missing=""
  cxx=${CXX:-c++}
  native="make pkg-config"
  [ "$os" != FreeBSD ] || native=gmake
  for tool in node npm "${cxx%% *}" $native python3 git cargo; do
    command -v "$tool" >/dev/null || missing="$missing $tool"
  done
  [ -z "$missing" ] || fail "Not in PATH:$missing. The Dockerfiles in packaging/containers list the packages."

  # The server decodes legacy Chinese text and exits at startup when ICU lacks the converter.
  node -e 'new TextDecoder("gb18030")' 2>/dev/null || fail "Node needs the full ICU data (Alpine: icu-data-full)."

  step "Node $(node --version), $(rustc --version)"
}

# The lockfile only installs with the pnpm version the repo names, so distro packages do not fit.
setup_pnpm() {
  version=$(node -p 'require("./package.json").packageManager.replace(/^pnpm@|\+.*$/g, "")')
  # pnpm 12 is a native binary that FreeBSD only has for x64. pnpm 11 is JavaScript and reads the same lockfile.
  if [ "$os" = FreeBSD ] && [ "$(node -p process.arch)" != x64 ]; then
    version=latest-11
    export pnpm_config_pm_on_fail=ignore
  fi
  [ "$(pnpm --version 2>/dev/null)" != "$version" ] || return 0
  step "Fetching pnpm $version into $tools"
  npm_install "$tools/pnpm-$version" "pnpm@$version"
  PATH="$tools/pnpm-$version/node_modules/.bin:$PATH"
  export PATH
}

warn_unsupported_node() {
  node -e '
    const { engines } = require("./apps/server/package.json");
    const { satisfies } = require("./node_modules/.pnpm/node_modules/semver");
    if (!satisfies(process.versions.node, engines.node)) {
      console.warn(`warning: the server supports Node ${engines.node}, not ${process.versions.node}. Trying anyway.`);
    }
  '
}

# The build runs .ts files directly. Debian and Ubuntu compile Node without TypeScript support, so tsx fills in.
setup_typescript() {
  [ "$(node -p 'Boolean(process.features.typescript)')" = false ] || return 0
  step "Node lacks TypeScript support, fetching tsx into $tools"
  npm_install "$tools/tsx" tsx
  NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--import=file://$tools/tsx/node_modules/tsx/dist/loader.mjs"
  export NODE_OPTIONS
  echo 'const ok: boolean = true; process.exit(ok ? 0 : 1)' > "$tools/check.ts"
  node "$tools/check.ts" || fail "Node cannot run TypeScript files."
}

# sharp's prebuilt binary links libstdc++, so libc++ systems compile it against the system libvips.
build_sharp() {
  sharp=$(readlink -f apps/marketing/node_modules/sharp)
  (cd "$sharp" && node -e 'require("sharp")') 2>/dev/null && return
  pkg-config --exists vips-cpp || fail "The prebuilt sharp does not load here. Install libvips with SVG and WebP support."
  step "Compiling sharp against the system libvips"
  build_deps=$(node -p '
    const { devDependencies } = require(process.argv[1]);
    ["node-gyp", "node-addon-api"].map((name) => `${name}@${devDependencies[name]}`).join(" ");
  ' "$sharp/package.json")
  # shellcheck disable=SC2086 # two package specs
  npm_install "$tools/sharp" $build_deps
  (
    cd "$sharp"
    PATH="$tools/sharp/node_modules/.bin:$PATH" NODE_PATH="$tools/sharp/node_modules" node install/build.js
    node -e 'require("sharp")'
  )
}

# Vite+ and several bundler plugins have no FreeBSD binaries. NODE_PATH adds their WebAssembly builds and a
# stand-in for Vite+ without touching the lockfile. Native packages win where they exist.
setup_freebsd_bundler() {
  step "Fetching WebAssembly builds of the bundler into $tools"
  packages=$(node -e '
    const { existsSync, readFileSync, realpathSync } = require("node:fs");
    const { createRequire } = require("node:module");
    // Reads the files directly because some packages do not export their package.json.
    const find = (dir, ...names) => {
      for (const name of names) {
        const candidates = createRequire(`${dir}/package.json`).resolve.paths(name);
        dir = realpathSync(candidates.map((path) => `${path}/${name}`).find(existsSync));
      }
      return JSON.parse(readFileSync(`${dir}/package.json`, "utf8"));
    };
    const root = process.cwd();
    const web = `${root}/apps/web`;
    console.log(
      `@rolldown/binding-wasm32-wasi@${find(root, "vite-plus", "vite").bundledVersions.rolldown}`,
      `@oxc-transform-react/binding-wasm32-wasi@${find(web, "@vitejs/plugin-react", "oxc-transform-react").version}`,
      `@tailwindcss/oxide-wasm32-wasi@${find(web, "@tailwindcss/vite", "@tailwindcss/oxide").version}`,
      `lightningcss-wasm@${find(web, "@tailwindcss/vite", "@tailwindcss/node", "lightningcss").version}`,
    );
  ')
  # shellcheck disable=SC2086 # one spec per package
  npm_install "$tools/freebsd" --force --cpu=wasm32 $packages

  export NODE_PATH="$tools/freebsd/node_modules"
  # On x64, pnpm hoists native bindings of other rolldown versions, which the loader would accept.
  export NAPI_RS_ENFORCE_VERSION_CHECK=1
  arch=$(node -p process.arch)
  vite_plus="$NODE_PATH/@voidzero-dev/vite-plus-freebsd-$arch"
  mkdir -p "$vite_plus" "$NODE_PATH/lightningcss-freebsd-$arch"
  cp packaging/containers/freebsd-vite-plus.cjs "$vite_plus/index.js"
  node -p 'JSON.stringify({ version: require("./node_modules/vite-plus/package.json").version })' \
    > "$vite_plus/package.json"
  echo 'module.exports = require("lightningcss-wasm");' > "$NODE_PATH/lightningcss-freebsd-$arch/index.js"
}

# `vp run` is part of the missing binary, so this runs the tasks of `pnpm run build` in order. The marketing
# site and docs stay out: Astro's compiler has no FreeBSD build either.
build_freebsd_apps() {
  # Node takes FreeBSD's data segment limit (1 GB on arm64) for the available memory and sizes its heap to fit.
  NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--max-old-space-size=4096"
  export NODE_OPTIONS
  (cd apps/web && pnpm run build)
  (cd apps/server && node scripts/cli.ts build)
  (cd apps/desktop && node scripts/build-preview-annotation-css.mjs && pnpm exec vp pack)
}

check_toolchain
setup_typescript
setup_pnpm

step "Installing dependencies"
if [ "$os" = FreeBSD ]; then
  # The install scripts of the root and of React Native packages call Vite+ or fetch mobile sources.
  pnpm install --frozen-lockfile --ignore-scripts
  pnpm rebuild -r node-pty
  crates="resource-monitor"
else
  pnpm install --frozen-lockfile
  crates="resource-monitor kde-snap-shot hyprland-snap-shot"
fi
warn_unsupported_node
(cd apps/server && node -e 'require("node-pty")') || fail "node-pty does not load, so the server would not start."

if [ "$os" = FreeBSD ]; then
  setup_freebsd_bundler
  step "Building the apps"
  build_freebsd_apps
else
  build_sharp
  step "Building the apps"
  pnpm run build
fi

for crate in $crates; do
  step "Building native/$crate"
  cargo build --locked --release --manifest-path "native/$crate/Cargo.toml"
done

step "Done. Start the server with: node apps/server/dist/bin.mjs"
