#!/bin/sh
# Builds T3 Code in a container image with Podman or Docker.
#
#   packaging/containers/build-in-container.sh <ubuntu|alpine|gentoo> [image build options]
#
# TOOLCHAIN  ubuntu: gnu. alpine: musl (default), llvm. gentoo: llvm (default), musl, gnu.
# ARCH       x86_64 or aarch64, default: this machine's. Others need QEMU's binfmt handlers.
# UPDATE=1   pulls the newest base image first.
# ENGINE     podman or docker, default: the first one found.
set -eu
cd "$(dirname "$0")/../.."

fail() {
  echo "error: $*" >&2
  exit 2
}

[ $# -gt 0 ] || fail "Name a target: ubuntu, alpine or gentoo."
target=$1
shift

arch=${ARCH:-$(uname -m)}
case "$arch" in
  x86_64 | amd64) arch=x86_64 platform=linux/amd64 ;;
  aarch64 | arm64) arch=aarch64 platform=linux/arm64 ;;
  *) fail "Unsupported ARCH: $arch. Vite+ has Linux binaries for x86_64 and aarch64 only." ;;
esac

case "$target" in
  ubuntu) toolchain=${TOOLCHAIN:-gnu} ;;
  alpine) toolchain=${TOOLCHAIN:-musl} ;;
  gentoo) toolchain=${TOOLCHAIN:-llvm} ;;
  *) fail "Unknown target: $target. Use ubuntu, alpine or gentoo." ;;
esac

case "$target-$toolchain" in
  ubuntu-gnu) ;;
  alpine-musl | alpine-llvm) set -- --build-arg "TOOLCHAIN=$toolchain" "$@" ;;
  gentoo-gnu) set -- --build-arg STAGE3=latest "$@" ;;
  gentoo-musl) set -- --build-arg STAGE3=musl "$@" ;;
  gentoo-llvm) set -- --build-arg STAGE3=musl-llvm "$@" ;;
  *) fail "Unsupported toolchain for $target: $toolchain" ;;
esac

engine=${ENGINE:-$(command -v podman || command -v docker)} || fail "Install Podman or Docker."
[ -z "${UPDATE:-}" ] || set -- --pull "$@"

image="t3code-$target-$toolchain:$arch"
echo "==> Building $image for $platform"
"$engine" build --platform "$platform" -t "$image" -f "packaging/containers/$target.Dockerfile" "$@" .

echo "==> Done. Start the server with: ${engine##*/} run --rm -it --network host $image node apps/server/dist/bin.mjs serve"
