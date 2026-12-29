# Building from source

[`build.sh`](./build.sh) builds T3 Code from source with the newest toolchain a distro ships instead
of the versions CI pins, so a failure here usually means a distro moved ahead of, or lags behind, what
the repo supports. The compilers, Node, npm and Rust come from the distro. pnpm comes from npm, because the
lockfile needs the version named in `package.json`, and so do Vite+ and the other JavaScript tools.

## In a container

From anywhere, with Podman or Docker:

```bash
packaging/containers/build-in-container.sh alpine
podman run --rm -it --network host t3code-alpine-musl:x86_64 node apps/server/dist/bin.mjs serve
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

On arm64, Node limits its heap to about 560 MB because FreeBSD caps the data segment at 1 GB. If the
server runs out of memory, start it with `NODE_OPTIONS=--max-old-space-size=4096`.

Searching files in a project and local speech do not work on FreeBSD, because their native libraries
have no FreeBSD build.

## Checking a build

[`smoke-test.sh`](./smoke-test.sh) starts the built server and checks its native parts. For an image:

```bash
podman run --rm --network none t3code-alpine-musl:x86_64 packaging/containers/smoke-test.sh
```

The [Source Builds](../../.github/workflows/source-builds.yml) workflow builds and checks every target on x64
and arm64 when these files change, except FreeBSD on arm64, which GitHub cannot run without emulation yet. It
can also be started by hand, for all targets or a single one.

## Desktop app

The desktop app compiles everywhere, but the Electron that npm downloads needs glibc. On other systems, use
the one your system packages:

| System      | Package                                                                                                                      |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------- |
| Alpine      | `electron` from edge/testing                                                                                                 |
| FreeBSD     | `electron<version>`, or the `devel/electron<version>` port                                                                   |
| musl Gentoo | `dev-util/electron` from the [PF4Public overlay](https://github.com/PF4Public/gentoo-overlay), built from source (not tried) |

```sh
cd apps/desktop
electron dist-electron/main.cjs # FreeBSD: electron<version>
```

FreeBSD also needs `mount -t fdescfs fdescfs /dev/fd`, or the app cannot start its server.

The app is developed against the version in `apps/desktop/package.json`. It starts on Electron 43 on Alpine
and 42 on FreeBSD, but expect gaps: capturing a screen region, for one, uses a library with no musl or
FreeBSD build.
