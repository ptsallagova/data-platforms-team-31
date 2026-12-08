\set ON_ERROR_STOP on
\pset pager off
\echo 'Part 2: create and load the internal table'

-- Если проверка не пройдет, создание таблицы и загрузка отменятся.
BEGIN;

-- Проверяю подключение и наличие нужных таблиц.
DO $$
BEGIN
    IF current_user <> 'team31' OR current_database() <> 'idp' THEN
        RAISE EXCEPTION 'Expected user team31 and database idp';
    END IF;
    IF to_regclass('team31.team31_ext') IS NULL THEN
        RAISE EXCEPTION 'Source team31.team31_ext is missing';
    END IF;
    IF to_regclass('team31.team31_taxi') IS NOT NULL THEN
        RAISE EXCEPTION 'team31.team31_taxi already exists; run 05-check-distribution.sql to inspect it';
    END IF;
END
$$;

-- Смотрю количество строк и разные значения времени начала поездки.
SELECT count(*) AS source_rows,
       count(DISTINCT pickup_at) AS pickup_at_distinct,
       count(*) FILTER (WHERE pickup_at IS NULL) AS pickup_at_nulls
FROM team31.team31_ext;

-- В pickup_at много разных значений и нет пропусков.
-- Проверка ниже покажет, насколько равномерно распределились строки.
CREATE TABLE team31.team31_taxi (
    pickup_day      date,
    pickup_zone_id  integer,
    passenger_count numeric,
    trip_distance   numeric,
    amount_cents    integer,
    vendor_id       integer,
    pickup_at       timestamp without time zone,
    dropoff_at      timestamp without time zone
)
DISTRIBUTED BY (pickup_at);

-- Копирую все восемь столбцов из внешней таблицы.
INSERT INTO team31.team31_taxi (
    pickup_day, pickup_zone_id, passenger_count, trip_distance,
    amount_cents, vendor_id, pickup_at, dropoff_at
)
SELECT pickup_day, pickup_zone_id, passenger_count, trip_distance,
       amount_cents, vendor_id, pickup_at, dropoff_at
FROM team31.team31_ext;

-- Проверяю количество строк, содержимое и распределение по сегментам.
DO $$
DECLARE
    source_rows bigint;
    target_rows bigint;
    segment_count integer;
    first_segment integer;
    last_segment integer;
    smallest_count bigint;
    largest_count bigint;
BEGIN
    SELECT count(*) INTO source_rows FROM team31.team31_ext;
    SELECT count(*) INTO target_rows FROM team31.team31_taxi;
    IF source_rows <> 100000 OR target_rows <> source_rows THEN
        RAISE EXCEPTION 'Row count mismatch: source %, target %, expected 100000', source_rows, target_rows;
    END IF;

    -- Сравниваю данные в обе стороны. EXCEPT ALL учитывает и повторы строк.
    IF EXISTS (
        (SELECT * FROM team31.team31_ext EXCEPT ALL SELECT * FROM team31.team31_taxi)
        UNION ALL
        (SELECT * FROM team31.team31_taxi EXCEPT ALL SELECT * FROM team31.team31_ext)
    ) THEN
        RAISE EXCEPTION 'Source and target contents differ';
    END IF;

    -- Нужны оба сегмента, 0 и 1. Число строк должно отличаться не более чем в 2 раза.
    SELECT count(*), min(segment_id), max(segment_id), min(rows), max(rows)
    INTO segment_count, first_segment, last_segment, smallest_count, largest_count
    FROM (
        SELECT gp_segment_id AS segment_id, count(*) AS rows
        FROM team31.team31_taxi GROUP BY gp_segment_id
    ) AS distribution;

    IF segment_count <> 2 OR first_segment <> 0 OR last_segment <> 1
       OR largest_count::numeric / NULLIF(smallest_count, 0) > 2 THEN
        RAISE EXCEPTION 'Distribution check failed: segments %, min rows %, max rows %',
            segment_count, smallest_count, largest_count;
    END IF;
    RAISE NOTICE 'Verified % rows, identical contents, two segments, skew %',
        target_rows, round(largest_count::numeric / smallest_count, 6);
END
$$;

-- Сохраняю результат после успешных проверок.
COMMIT;
