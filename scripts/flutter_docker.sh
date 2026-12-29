#!/usr/bin/env bash
# Run Flutter/Dart commands inside a memory/CPU-bounded Docker container
# (never installs heavy Android SDK/Gradle on the production host).
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUB_CACHE_DIR="${FUCKUESTC_FLUTTER_PUB_CACHE:-$HOME/.cache/fuckuestc-flutter-pub}"
IMAGE="${FUCKUESTC_FLUTTER_IMAGE:-ghcr.io/cirruslabs/flutter:3.27.3}"
MEMORY_LIMIT="${FUCKUESTC_DOCKER_MEMORY:-2g}"
CPU_LIMIT="${FUCKUESTC_DOCKER_CPUS:-2}"
HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

mkdir -p "$PUB_CACHE_DIR"

if [ "$#" -eq 0 ]; then
  echo "Usage: $0 <command...>" >&2
  echo "Examples:" >&2
  echo "  $0 pub get" >&2
  echo "  $0 analyze --fatal-infos" >&2
  echo "  $0 test test/core" >&2
  echo "  $0 dart analyze lib/core test/core" >&2
  echo "  $0 flutter test" >&2
  exit 1
fi

# Support convenient shorthand subcommands (analyze/format -> dart, test/pub/build -> flutter)
case "$1" in
  analyze|format|fix)
    set -- dart "$@"
    ;;
  test|pub|build|create|doctor|clean)
    set -- flutter "$@"
    ;;
esac

# Quote arguments safely for bash -c
CMD_STR=""
for arg in "$@"; do
  CMD_STR+="$(printf '%q ' "$arg")"
done

docker run --rm \
  --memory="$MEMORY_LIMIT" \
  --cpus="$CPU_LIMIT" \
  -e PUB_CACHE=/pub-cache \
  -e GIT_CONFIG_COUNT=1 \
  -e GIT_CONFIG_KEY_0=safe.directory \
  -e GIT_CONFIG_VALUE_0='*' \
  -v "$APP_DIR:/workspace" \
  -v "$PUB_CACHE_DIR:/pub-cache" \
  -w /workspace \
  "$IMAGE" \
  bash -c "trap 'chown -R ${HOST_UID}:${HOST_GID} /workspace /pub-cache 2>/dev/null || true' EXIT; ${CMD_STR}"
