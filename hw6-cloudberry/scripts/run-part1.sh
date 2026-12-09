#!/usr/bin/env bash
set -euo pipefail

cp /srv/gpfdist/taxi_small.csv /srv/gpfdist/team31/

ls -lh /srv/gpfdist/team31/taxi_small.csv
head -n 3 /srv/gpfdist/team31/taxi_small.csv
wc -l /srv/gpfdist/team31/taxi_small.csv

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

psql -U team31 -d idp -v ON_ERROR_STOP=1 \
    -f "$SCRIPT_DIR/../sql/part1.sql"
