#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HW5_PYTHON="${HW5_PYTHON:-/home/hadoop/hw4_part1/.venv/bin/python}"
export HW4_LOG_DIR="${HW4_LOG_DIR:-$PROJECT_DIR/logs}"

if [[ ! -x "$HW5_PYTHON" ]]; then
    printf 'Не найден Python из окружения Prefect: %s\n' "$HW5_PYTHON" >&2
    exit 1
fi

mkdir -p -- "$HW4_LOG_DIR"
LOG_FILE="$(mktemp "$HW4_LOG_DIR/hw5-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX.log")"
printf 'Лог Prefect: %s\n' "$LOG_FILE"
"$HW5_PYTHON" "$PROJECT_DIR/hw5_flow.py" "$@" 2>&1 | tee "$LOG_FILE"
