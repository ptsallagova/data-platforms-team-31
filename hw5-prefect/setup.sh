#!/usr/bin/env bash
set -euo pipefail

HW4_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HW4_BASE_PYTHON="${HW4_BASE_PYTHON:-/usr/bin/python3}"

if [[ ! -s "$HW4_DIR/requirements.lock.txt" ]]; then
  printf 'Не найден файл зависимостей: %s\n' "$HW4_DIR/requirements.lock.txt" >&2
  exit 1
fi

if [[ ! -x "$HW4_DIR/.venv/bin/python" ]]; then
  "$HW4_BASE_PYTHON" -m venv "$HW4_DIR/.venv"
fi

HW4_PYTHON="$HW4_DIR/.venv/bin/python"

"$HW4_PYTHON" -m pip install -r "$HW4_DIR/requirements.lock.txt"
"$HW4_PYTHON" -m pip check
"$HW4_DIR/.venv/bin/prefect" version
