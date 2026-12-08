\set ON_ERROR_STOP on
\pset pager off
\pset null '[NULL]'

BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;

\echo '1. Подключение и структура'
SELECT current_user AS db_user, current_database() AS database_name;
\d+ team31.team31_taxi
\d+ public.taxi_zones

-- Проверки исходных условий: при нарушении скрипт останавливается
DO $guard$
BEGIN
    IF current_user <> 'team31' OR current_database() <> 'idp' THEN
        RAISE EXCEPTION 'Expected user team31 and database idp';
    END IF;
    IF (SELECT COUNT(*) FROM team31.team31_taxi) <> 100000 THEN
        RAISE EXCEPTION 'Expected 100000 trips';
    END IF;
    IF EXISTS (
        SELECT location_id
        FROM public.taxi_zones
        WHERE location_id IS NOT NULL
        GROUP BY location_id
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate zone IDs: JOIN would multiply trips';
    END IF;
END;
$guard$;

\echo '2. Объем, период и общая сумма'
SELECT COUNT(*) AS trips_count,
       MIN(pickup_at) AS first_pickup,
       MAX(pickup_at) AS last_pickup,
       ROUND(SUM(amount_cents)::numeric / 100, 2) AS amount_total
FROM team31.team31_taxi;

SELECT EXTRACT(YEAR FROM pickup_at)::integer AS pickup_year,
       COUNT(*) AS trips_count,
       MIN(pickup_at) AS first_pickup,
       MAX(pickup_at) AS last_pickup
FROM team31.team31_taxi
GROUP BY EXTRACT(YEAR FROM pickup_at)::integer
ORDER BY pickup_year NULLS LAST;

\echo '3. смотрим качество данных '
SELECT COUNT(*) FILTER (WHERE amount_cents IS NULL) AS null_amount,
       COUNT(*) FILTER (WHERE amount_cents < 0) AS negative_amount,
       COUNT(*) FILTER (WHERE trip_distance IS NULL) AS null_distance,
       COUNT(*) FILTER (WHERE trip_distance = 0) AS zero_distance,
       COUNT(*) FILTER (WHERE trip_distance < 0) AS negative_distance
FROM team31.team31_taxi;

\echo '4. Проверка справочника и JOIN'
WITH duplicate_ids AS (
    SELECT location_id
    FROM public.taxi_zones
    WHERE location_id IS NOT NULL
    GROUP BY location_id
    HAVING COUNT(*) > 1
)
SELECT (SELECT COUNT(*) FROM duplicate_ids) AS duplicate_zone_ids,
       COUNT(*) AS rows_after_join,
       COUNT(*) FILTER (WHERE z.location_id IS NOT NULL) AS matched_trips,
       COUNT(*) FILTER (WHERE t.pickup_zone_id IS NULL) AS null_zone_id,
       COUNT(*) FILTER (
           WHERE t.pickup_zone_id IS NOT NULL AND z.location_id IS NULL
       ) AS unmatched_trips
FROM team31.team31_taxi AS t
LEFT JOIN public.taxi_zones AS z ON t.pickup_zone_id = z.location_id;

\echo '5. Запрос без JOIN'
SELECT EXTRACT(HOUR FROM pickup_at)::integer AS pickup_hour,
       COUNT(*) AS trips_count,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS trips_share_pct,
       ROUND(SUM(amount_cents)::numeric / 100, 2) AS amount_total,
       ROUND(AVG(amount_cents) / 100, 2) AS avg_amount,
       ROUND(AVG(trip_distance), 3) AS avg_distance
FROM team31.team31_taxi
GROUP BY EXTRACT(HOUR FROM pickup_at)::integer
ORDER BY pickup_hour NULLS LAST;

\echo '6. Запрос с JOIN: топ-10 зон посадки '
SELECT t.pickup_zone_id,
       z.borough,
       z.zone AS pickup_zone,
       COUNT(*) AS trips_count,
       ROUND(SUM(t.amount_cents)::numeric / 100, 2) AS amount_total,
       ROUND(AVG(t.trip_distance), 3) AS avg_distance
FROM team31.team31_taxi AS t
LEFT JOIN public.taxi_zones AS z ON t.pickup_zone_id = z.location_id
GROUP BY t.pickup_zone_id, z.borough, z.zone
ORDER BY trips_count DESC, t.pickup_zone_id ASC NULLS LAST
LIMIT 10;

\echo '7. сверяем группировки по всем часам и всем зонам'
WITH source_totals AS (
    SELECT COUNT(*) AS n, SUM(amount_cents)::numeric AS cents,
           COUNT(amount_cents) AS n_amount,
           SUM(trip_distance) AS distance, COUNT(trip_distance) AS n_distance
    FROM team31.team31_taxi
),
hourly AS (
    SELECT EXTRACT(HOUR FROM pickup_at)::integer AS pickup_hour,
           COUNT(*) AS n, SUM(amount_cents)::numeric AS cents,
           COUNT(amount_cents) AS n_amount,
           SUM(trip_distance) AS distance, COUNT(trip_distance) AS n_distance
    FROM team31.team31_taxi
    GROUP BY EXTRACT(HOUR FROM pickup_at)::integer
),
by_zone AS (
    SELECT t.pickup_zone_id, z.borough, z.zone,
           COUNT(*) AS n, SUM(t.amount_cents)::numeric AS cents,
           COUNT(t.amount_cents) AS n_amount,
           SUM(t.trip_distance) AS distance, COUNT(t.trip_distance) AS n_distance
    FROM team31.team31_taxi AS t
    LEFT JOIN public.taxi_zones AS z ON t.pickup_zone_id = z.location_id
    GROUP BY t.pickup_zone_id, z.borough, z.zone
),
hourly_totals AS (
    SELECT SUM(n) AS n, SUM(cents) AS cents, SUM(n_amount) AS n_amount,
           SUM(distance) AS distance, SUM(n_distance) AS n_distance
    FROM hourly
),
zone_totals AS (
    SELECT SUM(n) AS n, SUM(cents) AS cents, SUM(n_amount) AS n_amount,
           SUM(distance) AS distance, SUM(n_distance) AS n_distance
    FROM by_zone
)
SELECT s.n AS source_rows, h.n AS hourly_rows, z.n AS zone_rows,
       ROUND(s.cents / 100, 2) AS source_amount,
       ROUND(h.cents / 100, 2) AS hourly_amount,
       ROUND(z.cents / 100, 2) AS zone_amount,
       (h.n = s.n AND h.n_amount = s.n_amount AND h.n_distance = s.n_distance
          AND h.cents IS NOT DISTINCT FROM s.cents
          AND h.distance IS NOT DISTINCT FROM s.distance) AS hourly_ok,
       (z.n = s.n AND z.n_amount = s.n_amount AND z.n_distance = s.n_distance
          AND z.cents IS NOT DISTINCT FROM s.cents
          AND z.distance IS NOT DISTINCT FROM s.distance) AS zones_ok
FROM source_totals AS s
CROSS JOIN hourly_totals AS h
CROSS JOIN zone_totals AS z
\gset check_

\echo 'source_rows =' :check_source_rows
\echo 'hourly_rows =' :check_hourly_rows
\echo 'zone_rows =' :check_zone_rows
\echo 'source_amount =' :check_source_amount
\echo 'hourly_amount =' :check_hourly_amount
\echo 'zone_amount =' :check_zone_amount
\echo 'hourly_ok =' :check_hourly_ok
\echo 'zones_ok =' :check_zones_ok

\if :check_hourly_ok
\else
DO $guard$ BEGIN RAISE EXCEPTION 'Hourly totals do not match source'; END; $guard$;
\endif
\if :check_zones_ok
\else
DO $guard$ BEGIN RAISE EXCEPTION 'Zone totals do not match source'; END; $guard$;
\endif

COMMIT;
\echo 'PART3_COMPLETED'
