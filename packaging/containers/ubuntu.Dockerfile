# packaging/containers/build-in-container.sh ubuntu
FROM docker.io/library/ubuntu:rolling

# The second line is for running the desktop app.
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    build-essential ca-certificates cargo git libsecret-1-dev nodejs npm pkg-config python3 rustc \
    libasound2t64 libgbm1 libgtk-3-0t64 libnss3 \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . .
RUN packaging/containers/build.sh
