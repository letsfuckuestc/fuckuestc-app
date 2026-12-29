FROM ghcr.io/cirruslabs/flutter:stable

ARG FLUTTER_VERSION=3.50.4
ENV DEBIAN_FRONTEND=noninteractive
ENV GIT_CONFIG_COUNT=1
ENV GIT_CONFIG_KEY_0=safe.directory
ENV GIT_CONFIG_VALUE_0=*

# Install Linux Desktop release build dependencies alongside preinstalled Android SDK + JDK 21
RUN apt-get update && apt-get install -y --no-install-recommends \
      clang cmake ninja-build pkg-config \
      libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev \
      dpkg-dev fakeroot \
    && rm -rf /var/lib/apt/lists/*

# Pin exact Flutter SDK version matching GitHub Actions CI/Release
RUN git -C /sdks/flutter fetch --depth 1 origin "refs/tags/${FLUTTER_VERSION}:refs/tags/${FLUTTER_VERSION}" \
    && git -C /sdks/flutter checkout --force "tags/${FLUTTER_VERSION}" \
    && flutter --version \
    && flutter precache --android --linux --no-ios --no-web --no-macos --no-windows
