#!/usr/bin/env bash
set -eo pipefail

mode="${1:-build}"
case "$mode" in
  build)   build=true;  cleanup=false; check_source=true ;;
  check)   build=false; cleanup=false; check_source=false ;;
  cleanup) build=false; cleanup=true;  check_source=true ;;
  *) printf 'Usage: %s [build|check|cleanup]\n' "$0" >&2; exit 2 ;;
esac

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source /usr/cloudberry-db/cloudberry-env.sh
csv=/srv/gpfdist/team31/taxi_small.csv

log_dir="${HW6_LOG_DIR:-$project_dir/logs}"
mkdir -p -- "$log_dir"
log="$(mktemp "$log_dir/part4-$mode-$(date -u +%Y%m%dT%H%M%SZ).log.XXXXXX")"
printf 'Log: %s\n' "$log"

run() {
  if [[ "$check_source" == true ]]; then
    python3 - "$csv" <<'PY' || return $?
import csv
import sys
from pathlib import Path

path = Path(sys.argv[1])
with path.open(encoding="utf-8-sig", newline="") as stream:
    reader = csv.reader(stream, strict=True)
    header = next(reader, None)
    if not header:
        raise SystemExit(f"Missing CSV header: {path}")
    rows = sum(1 for _ in reader)
print(f"CSV: {path} | rows={rows} | bytes={path.stat().st_size}", flush=True)
if rows != 100000:
    raise SystemExit(f"Expected 100000 CSV rows, got {rows}")
PY
  fi

  psql -X -w -h team-05-nn -U team31 -d idp -v ON_ERROR_STOP=1 \
    -v build="$build" -v check_source="$check_source" -v cleanup="$cleanup" \
    -f "$project_dir/sql/part4.sql" || return $?

  if [[ "$cleanup" == true ]]; then
    rm -- "$csv" || return $?
  fi

  if [[ ! -e "$csv" && ! -L "$csv" ]]; then
    printf 'Temporary CSV absent: %s\n' "$csv"
  else
    printf 'Temporary CSV present: %s\n' "$csv"
    if [[ "$cleanup" == true ]]; then
      return 1
    fi
  fi
  printf 'PART4_OK mode=%s\n' "$mode"
}

run 2>&1 | tee "$log"
