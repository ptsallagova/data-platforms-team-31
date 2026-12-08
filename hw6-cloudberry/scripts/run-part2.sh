#!/usr/bin/env bash
# Запускать на сервере ДЗ 6 от пользователя team31.
# При ошибке выполнение остановится.
set -euo pipefail

# Определяю папку задания, чтобы скрипт можно было вызвать из любой папки.
hw6_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# Подключаю настройки Cloudberry, чтобы была доступна команда psql.
source /usr/cloudberry-db/cloudberry-env.sh

# Сначала создаю и загружаю таблицу, затем вывожу результаты проверок.
psql -X -w -h team-05-nn -U team31 -d idp -v ON_ERROR_STOP=1 \
    -f "$hw6_root/sql/04-load-taxi.sql" \
    -f "$hw6_root/sql/05-check-distribution.sql"
