\set ON_ERROR_STOP on
\pset pager off
\echo 'Part 2: row counts, distribution policy, segment balance, database size'

-- Проверяю, что подключение идет под нужным пользователем к нужной базе.
SELECT current_user, current_database();

-- Считаю загруженные строки.
SELECT count(*) AS target_rows FROM team31.team31_taxi;

-- Показываю, какой ключ распределения задан у таблицы.
SELECT pg_get_table_distributedby('team31.team31_taxi'::regclass) AS distribution_policy;

-- Считаю строки на каждом сегменте и их долю от общего количества.
-- LEFT JOIN позволяет показать сегмент даже тогда, когда на нем нет строк.
WITH actual AS (
    SELECT gp_segment_id AS segment_id, count(*) AS rows
    FROM team31.team31_taxi GROUP BY gp_segment_id
), distribution AS (
    SELECT expected.segment_id, coalesce(actual.rows, 0) AS rows
    FROM (VALUES (0), (1)) AS expected(segment_id)
    LEFT JOIN actual USING (segment_id)
)
SELECT segment_id, rows,
       round(100.0 * rows / NULLIF(sum(rows) OVER (), 0), 3) AS percent
FROM distribution ORDER BY segment_id;

-- Деление большего числа строк на меньшее дает величину перекоса.
-- distribution_ok должно быть true.
WITH actual AS (
    SELECT gp_segment_id AS segment_id, count(*) AS rows
    FROM team31.team31_taxi GROUP BY gp_segment_id
)
SELECT count(*) AS populated_segments,
       round(max(rows)::numeric / NULLIF(min(rows), 0), 6) AS max_to_min_ratio,
       count(*) = 2 AND min(segment_id) = 0 AND max(segment_id) = 1
           AND max(rows)::numeric / NULLIF(min(rows), 0) <= 2 AS distribution_ok
FROM actual;

-- Смотрю размер таблицы в БД через gp_toolkit.
-- Отдельно показаны данные таблицы, TOAST и дополнительные структуры.
SELECT sotdschemaname AS schema_name, sotdtablename AS table_name,
       sotdsize AS table_bytes, sotdtoastsize AS toast_bytes,
       sotdadditionalsize AS additional_bytes,
       sotdsize + sotdtoastsize + sotdadditionalsize AS total_bytes,
       pg_size_pretty(sotdsize + sotdtoastsize + sotdadditionalsize) AS total_size
FROM gp_toolkit.gp_size_of_table_disk
WHERE sotdschemaname = 'team31' AND sotdtablename = 'team31_taxi';
