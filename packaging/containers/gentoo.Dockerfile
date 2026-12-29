# packaging/containers/build-in-container.sh gentoo
# TOOLCHAIN: llvm (Clang, musl, no GCC), musl (GCC) or gnu (GCC, glibc)
ARG TOOLCHAIN=llvm

# The package tree is the same for every architecture, but its image only names amd64.
FROM --platform=linux/amd64 docker.io/gentoo/portage:latest AS portage
FROM docker.io/gentoo/stage3:latest AS stage3-gnu
FROM docker.io/gentoo/stage3:musl AS stage3-musl
FROM docker.io/gentoo/stage3:musl-llvm AS stage3-llvm

FROM stage3-${TOOLCHAIN} AS base
# Containers cannot create Portage's namespaces. merge-wait would hold every package until the slowest is built.
ENV FEATURES="-ipc-sandbox -network-sandbox -pid-sandbox -merge-wait parallel-install" \
  PACKAGES="app-crypt/libsecret dev-lang/rust-bin dev-vcs/git net-libs/nodejs"
COPY --from=portage /var/db/repos/gentoo /var/db/repos/gentoo
# libsecret asks for a keyring service, which a build does not need. Without this, musl compiles GTK and Mesa for it.
RUN getuto \
  && mkdir -p /etc/portage/profile \
  && echo "gnome-base/gnome-keyring-9999" > /etc/portage/profile/package.provided

FROM base AS musl
# Brings a font. The desktop app shows no text without one, and the other two get it through other packages.
ENV PACKAGES="$PACKAGES media-libs/fontconfig"

FROM base AS gnu
# For the desktop app. On musl, start-desktop.sh brings the libraries along.
ENV PACKAGES="$PACKAGES dev-libs/nss media-libs/alsa-lib media-libs/mesa net-print/cups x11-libs/gtk+:3 \
  x11-libs/libxkbcommon"
RUN echo "x11-libs/gtk+ X" > /etc/portage/package.use/t3code

FROM base AS llvm
# sharp's prebuilt binary needs libstdc++, so it is compiled here and needs libvips.
ENV PACKAGES="$PACKAGES media-libs/vips"
# Node and Rust accept LLVM's runtimes in place of GCC, but Portage prefers GCC unless it is masked.
# libgcc must match the installed libunwind, or Portage tries to upgrade LLVM.
RUN . /etc/profile \
  && llvm=$(portageq best_version / llvm-runtimes/libunwind | sed 's/.*libunwind-//; s/-r[0-9]*$//') \
  && echo "sys-devel/gcc" > /etc/portage/package.mask/t3code \
  && echo "media-libs/vips svg webp" > /etc/portage/package.use/t3code \
  && printf '%s\n' "llvm-runtimes/libatomic-stub **" "~llvm-runtimes/libgcc-$llvm ~*" "media-libs/vips ~*" \
    > /etc/portage/package.accept_keywords/t3code

FROM ${TOOLCHAIN}
RUN . /etc/profile \
  && emerge --getbinpkg --autounmask --autounmask-continue --quiet --quiet-build=y \
    --jobs=8 --load-average="$(nproc)" $PACKAGES \
  && rm -rf /var/cache/distfiles/* /var/tmp/portage/*

WORKDIR /src
COPY . .
RUN . /etc/profile && packaging/containers/build.sh
