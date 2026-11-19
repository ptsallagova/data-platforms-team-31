#!/usr/bin/env bash
set -euo pipefail

HW4_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HW4_PYTHON="$HW4_DIR/.venv/bin/python"

if [[ ! -x "$HW4_PYTHON" ]]; then
  printf 'Нет Python-окружения: %s\n' "$HW4_PYTHON" >&2
  exit 1
fi

mkdir -p "$HW4_DIR/logs"
HW4_LAUNCH_LOG="$(mktemp "$HW4_DIR/logs/prefect-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX.log")"

printf 'Лог Prefect: %s\n' "$HW4_LAUNCH_LOG"

"$HW4_PYTHON" "$HW4_DIR/flow.py" "$@" 2>&1 | tee "$HW4_LAUNCH_LOG"
