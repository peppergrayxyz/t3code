# Building from source

[`build.sh`](./build.sh) builds T3 Code from source with the newest toolchain a distro ships instead
of the versions CI pins, so a failure here usually means a distro moved ahead of, or lags behind, what
the repo supports. The compilers, Node, npm and Rust come from the distro. pnpm comes from npm, because the
lockfile needs the version named in `package.json`, and so do Vite+ and the other JavaScript tools.

## In a container

From anywhere, with Podman or Docker:

```bash
packaging/containers/build-in-container.sh alpine
podman run --rm -it --network host t3code-alpine-musl:x86_64 packaging/containers/start-cli.sh serve
```

| Target   | `TOOLCHAIN`                                 |
| -------- | ------------------------------------------- |
| `ubuntu` | `gnu`                                       |
| `alpine` | `musl` (GCC, default), `llvm`               |
| `gentoo` | `llvm` (musl, default), `musl` (GCC), `gnu` |

- `ARCH` picks `x86_64` or `aarch64` and defaults to the machine's own. Building for the other one
  needs QEMU's binfmt handlers and is slow.
- `UPDATE=1` pulls the newest base image first. Without it, an old local base image stays in use.
- Arguments after the target go to `podman build` or `docker build`.

The build works on a copy of the checkout and does not touch your `node_modules`. Gentoo's `llvm` image
has no GCC and compiles Node and most other packages from source, so its first build takes much longer.

## On your machine

Install the packages from your distro's Dockerfile, then run `packaging/containers/build.sh`. It builds
in the checkout and replaces its `node_modules`.

Vite+ runs a helper from the temporary directory. If your `/tmp` is mounted `noexec`, the build stops with
"Failed to spawn process: Permission denied": point `TMPDIR` to a directory that allows it.

## On FreeBSD

```sh
pkg install git gmake node npm python3 rust
packaging/containers/build.sh
```

Vite+ and parts of the bundler have no FreeBSD binaries, so the script uses their WebAssembly builds and
[a small stand-in](./freebsd-vite-plus.cjs) for Vite+. It builds the server, web app and desktop bundle,
but not the marketing site and docs.

Searching files in a project and local speech do not work on FreeBSD, because their native libraries
have no FreeBSD build.

## Starting it

```sh
packaging/containers/start-cli.sh # the server for your browser, takes the same arguments as `t3`
packaging/containers/start-desktop.sh
```

## Checking a build

[`smoke-test.sh`](./smoke-test.sh) starts the built server and checks its native parts. For an image:

```bash
podman run --rm --network none t3code-alpine-musl:x86_64 packaging/containers/smoke-test.sh
```

The [Source Builds](../../.github/workflows/source-builds.yml) workflow builds and checks every target on x64
and arm64 when these files change, except FreeBSD on arm64, which GitHub cannot run without emulation yet. It
can also be started by hand, for all targets or a single one.

## Desktop app

[`start-desktop.sh`](./start-desktop.sh) uses the first Electron that fits your system:

- With glibc, the one from npm.
- On FreeBSD, the newest `electron<version>` package you installed.
- With musl, your system's `electron` package. Without one, the script fetches Alpine's build and the
  libraries it needs into `~/.cache/t3code-build` (about 400 MB). It installs nothing and does not need root.
  `UPDATE=1` fetches the newest build again.

It needs at least one font on the system, or the window shows no text.

`ELECTRON=<command>` picks another one. The app is developed against the version in
`apps/desktop/package.json`. Alpine and FreeBSD lag behind it, so expect gaps. Capturing a screen region does
not work on musl and FreeBSD, because it uses a library with no build for them.

[`smoke-test-desktop.sh`](./smoke-test-desktop.sh) checks that the app starts and its window shows the web app.
It needs a display, such as Xvfb.
