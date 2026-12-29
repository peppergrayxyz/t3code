# packaging/containers/build-in-container.sh gentoo
# STAGE3: latest (GCC, glibc), musl (GCC) or musl-llvm (no GCC)
ARG STAGE3=musl-llvm
FROM docker.io/gentoo/stage3:${STAGE3}

# Containers cannot create Portage's namespaces. merge-wait would hold every package until the slowest is built.
ENV FEATURES="-ipc-sandbox -network-sandbox -pid-sandbox -merge-wait parallel-install"

RUN emerge-webrsync --quiet

# Without GCC, Node and Rust accept LLVM's runtimes in its place, but Portage prefers GCC unless it is masked.
# libgcc must match the installed libunwind, or Portage tries to upgrade LLVM.
# sharp's prebuilt binary needs libstdc++, so only LLVM systems compile it and need libvips.
RUN . /etc/profile \
  && packages="app-crypt/libsecret dev-lang/rust-bin dev-vcs/git net-libs/nodejs" \
  && if ! command -v gcc >/dev/null; then \
    packages="$packages media-libs/vips" \
    && llvm=$(portageq best_version / llvm-runtimes/libunwind | sed 's/.*libunwind-//; s/-r[0-9]*$//') \
    && echo "sys-devel/gcc" > /etc/portage/package.mask/t3code \
    && echo "media-libs/vips svg webp" > /etc/portage/package.use/t3code \
    && printf '%s\n' "llvm-runtimes/libatomic-stub **" "~llvm-runtimes/libgcc-$llvm ~*" "media-libs/vips ~*" \
      > /etc/portage/package.accept_keywords/t3code; \
  fi \
  && getuto \
  && emerge --getbinpkg --autounmask --autounmask-continue --quiet --quiet-build=y \
    --jobs=8 --load-average="$(nproc)" $packages \
  && rm -rf /var/cache/distfiles/* /var/tmp/portage/*

WORKDIR /src
COPY . .
RUN . /etc/profile && packaging/containers/build.sh
