#!/usr/bin/env bash
set -eo pipefail

part3_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

source /usr/cloudberry-db/cloudberry-env.sh
set -euo pipefail

mkdir -p "$part3_dir/evidence"

part3_log="$part3_dir/evidence/part3-run-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"

{
    printf 'Начало запуска (UTC): %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    psql --version
    psql -X -h team-05-nn -U team31 -d idp \
        -v ON_ERROR_STOP=1 \
        -P pager=off \
        -f "$part3_dir/sql/part3.sql"
} 2>&1 | tee "$part3_log"

cp -- "$part3_log" "$part3_dir/evidence/part3-run.log"

printf '\nЖурнал сохранен: %s\n' "$part3_dir/evidence/part3-run.log"
