#!/usr/bin/env bash
# Run Flutter/Dart CI, Android APK builds, and Linux Desktop builds inside a
# pinned local Docker image (exact Flutter 3.50.4 matching GitHub Actions CI).
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUB_CACHE_DIR="${FUCKUESTC_FLUTTER_PUB_CACHE:-$HOME/.cache/fuckuestc-flutter-pub}"
GRADLE_CACHE_DIR="${FUCKUESTC_GRADLE_CACHE:-$HOME/.cache/fuckuestc-gradle}"
FLUTTER_VERSION="${FUCKUESTC_FLUTTER_VERSION:-3.50.4}"
DEFAULT_IMAGE="fuckuestc-flutter-builder:${FLUTTER_VERSION}"
IMAGE="${FUCKUESTC_FLUTTER_IMAGE:-$DEFAULT_IMAGE}"
MEMORY_LIMIT="${FUCKUESTC_DOCKER_MEMORY:-5g}"
CPU_LIMIT="${FUCKUESTC_DOCKER_CPUS:-4}"
HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

mkdir -p "$PUB_CACHE_DIR" "$GRADLE_CACHE_DIR"

usage() {
  cat >&2 <<EOF
Usage: $0 <command...>
Pinned Flutter version: ${FLUTTER_VERSION} (image: ${IMAGE})

High-level shortcuts:
  $0 setup                 Build local Docker builder image (${DEFAULT_IMAGE})
  $0 ci                    Run exact GitHub CI gate (pub get + analyze --fatal-infos + test)
  $0 apk [extra flags]     Build Android arm64-v8a release APK locally (uses persistent Gradle cache)
  $0 apk-all [extra flags] Build Android arm64-v8a + universal release APKs locally
  $0 linux [extra flags]   Build Linux x64 release desktop bundle locally

Direct Flutter / Dart pass-through:
  $0 pub get
  $0 analyze --fatal-infos
  $0 test test/core
  $0 flutter build apk --release --split-per-abi
EOF
}

if [ "$#" -eq 0 ]; then
  usage
  exit 1
fi

if [ "$1" = "setup" ]; then
  exec docker build \
    --build-arg "FLUTTER_VERSION=${FLUTTER_VERSION}" \
    -f "${APP_DIR}/scripts/Dockerfile.builder" \
    -t "${DEFAULT_IMAGE}" \
    "${APP_DIR}/scripts"
fi

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "Image ${IMAGE} not found locally; run '$0 setup' first (or set FUCKUESTC_FLUTTER_IMAGE)." >&2
  exit 1
fi

CMD_STR=""
case "$1" in
  ci)
    shift
    CMD_STR="flutter pub get && dart analyze --fatal-infos && flutter test --reporter expanded"
    if [ "$#" -gt 0 ]; then
      for arg in "$@"; do
        CMD_STR+=" $(printf '%q' "$arg")"
      done
    fi
    ;;
  apk)
    shift
    BUILD_DATE="${APP_RELEASE_DATE:-$(date -u +%Y-%m-%d)}"
    CMD_STR="flutter pub get && flutter build apk --release --split-per-abi --dart-define=$(printf '%q' "APP_RELEASE_DATE=${BUILD_DATE}")"
    for arg in "$@"; do
      CMD_STR+=" $(printf '%q' "$arg")"
    done
    ;;
  apk-all)
    shift
    BUILD_DATE="${APP_RELEASE_DATE:-$(date -u +%Y-%m-%d)}"
    EXTRA=" --dart-define=$(printf '%q' "APP_RELEASE_DATE=${BUILD_DATE}")"
    for arg in "$@"; do
      EXTRA+=" $(printf '%q' "$arg")"
    done
    CMD_STR="flutter pub get && flutter build apk --release --split-per-abi${EXTRA} && flutter build apk --release${EXTRA}"
    ;;
  linux)
    shift
    BUILD_DATE="${APP_RELEASE_DATE:-$(date -u +%Y-%m-%d)}"
    CMD_STR="flutter pub get && flutter build linux --release --dart-define=$(printf '%q' "APP_RELEASE_DATE=${BUILD_DATE}")"
    for arg in "$@"; do
      CMD_STR+=" $(printf '%q' "$arg")"
    done
    ;;
  analyze|format|fix)
    set -- dart "$@"
    for arg in "$@"; do
      CMD_STR+="$(printf '%q ' "$arg")"
    done
    ;;
  test|pub|build|create|doctor|clean)
    set -- flutter "$@"
    for arg in "$@"; do
      CMD_STR+="$(printf '%q ' "$arg")"
    done
    ;;
  *)
    for arg in "$@"; do
      CMD_STR+="$(printf '%q ' "$arg")"
    done
    ;;
esac

docker run --rm \
  --memory="$MEMORY_LIMIT" \
  --cpus="$CPU_LIMIT" \
  -e PUB_CACHE=/pub-cache \
  -e GRADLE_USER_HOME=/gradle-cache \
  -e GRADLE_OPTS="-Dorg.gradle.daemon=false -Xmx2560m" \
  -e GIT_CONFIG_COUNT=1 \
  -e GIT_CONFIG_KEY_0=safe.directory \
  -e GIT_CONFIG_VALUE_0='*' \
  -v "$APP_DIR:/workspace" \
  -v "$PUB_CACHE_DIR:/pub-cache" \
  -v "$GRADLE_CACHE_DIR:/gradle-cache" \
  -w /workspace \
  "$IMAGE" \
  bash -c "trap 'chown -R ${HOST_UID}:${HOST_GID} /workspace /pub-cache /gradle-cache 2>/dev/null || true' EXIT; ${CMD_STR}"
