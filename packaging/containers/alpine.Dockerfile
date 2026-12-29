# packaging/containers/build-in-container.sh alpine
# TOOLCHAIN: musl (GCC) or llvm (Clang, lld, libc++)
ARG TOOLCHAIN=musl

FROM docker.io/library/alpine:latest AS base
# The font is for the desktop app, which shows no text without one.
RUN apk add --no-cache \
  cargo font-dejavu git icu-data-full libsecret-dev make musl-dev nodejs npm pkgconf python3

FROM base AS musl
RUN apk add --no-cache build-base

FROM base AS llvm
RUN apk add --no-cache clang compiler-rt libc++-dev lld llvm llvm-libunwind-dev
# Alpine's clang defaults to GNU ld, libgcc and libstdc++. Its Rust package still pulls in GCC, unused here.
ENV CC=clang \
  CXX=clang++ \
  CXXFLAGS="-stdlib=libc++" \
  LDFLAGS="-stdlib=libc++ -fuse-ld=lld -rtlib=compiler-rt -unwindlib=libunwind" \
  RUSTFLAGS="-Clinker=clang -Clink-arg=-fuse-ld=lld"

FROM ${TOOLCHAIN}
WORKDIR /src
COPY . .
RUN packaging/containers/build.sh
