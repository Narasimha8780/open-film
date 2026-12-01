#!/usr/bin/env bash
set -euo pipefail

echo "=== GPU & Environment Check ==="
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader || true
else
  echo "nvidia-smi not found (running without NVIDIA GPU?)"
fi

MODE="${MODE:-render}"

if [ "$MODE" = "doctor" ] || [ "${1:-}" = "doctor" ]; then
  echo "=== Running openfilm doctor ==="
  exec openfilm doctor
fi

# Determine project directory:
# 1. PROJECT_DIR env var (e.g., /films/my-video on a GCS FUSE volume mount)
# 2. FILM_URL env var (e.g., https://github.com/owner/repo)
# 3. First CLI arg if provided
TARGET_DIR="${PROJECT_DIR:-${1:-}}"

if [ -n "${FILM_URL:-}" ]; then
  echo "=== Opening remote film: ${FILM_URL} ==="
  openfilm open "${FILM_URL}"
  # When opened from URL, find the latest project under ~/Movies/OpenFilm or ~/.local/share/openfilm
  TARGET_DIR="${TARGET_DIR:-/workspace}"
fi

if [ -z "$TARGET_DIR" ]; then
  echo "ERROR: Set PROJECT_DIR (e.g. /films/my-project) or FILM_URL, or pass MODE=doctor." >&2
  exit 2
fi

if [ ! -d "$TARGET_DIR" ]; then
  echo "ERROR: Project directory does not exist: $TARGET_DIR" >&2
  exit 2
fi

cd "$TARGET_DIR"
echo "=== Rendering project in: $TARGET_DIR ==="

RENDER_ARGS=()
[ -n "${OUT_PATH:-}" ] && RENDER_ARGS+=(--out "$OUT_PATH")
[ -n "${FPS:-}" ] && RENDER_ARGS+=(--fps "$FPS")
[ "${FOUR_K:-false}" = "true" ] && RENDER_ARGS+=(--4k)
[ -n "${WORKERS:-}" ] && RENDER_ARGS+=(--workers "$WORKERS")
[ -n "${LOUDNESS:-}" ] && RENDER_ARGS+=(--loudness "$LOUDNESS")

# Allow passing extra flags via EXTRA_ARGS
if [ -n "${EXTRA_ARGS:-}" ]; then
  # shellcheck disable=SC2206
  RENDER_ARGS+=($EXTRA_ARGS)
fi

openfilm render "${RENDER_ARGS[@]}"
echo "=== Render complete ==="
