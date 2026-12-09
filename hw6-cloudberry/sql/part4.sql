\set ON_ERROR_STOP on
\pset pager off

BEGIN ISOLATION LEVEL REPEATABLE READ;

DO $$
BEGIN
    IF current_user <> 'team31' OR current_database() <> 'idp' THEN
        RAISE EXCEPTION 'Expected team31/idp, got %/%', current_user, current_database();
    END IF;
END
$$;
SELECT current_user AS db_user, current_database() AS database_name;

\if :check_source
DO $$
DECLARE
    source_rows bigint;
BEGIN
    SELECT count(*) INTO source_rows FROM team31.team31_ext;
    IF source_rows <> 100000 THEN
        RAISE EXCEPTION 'Expected 100000 external rows, got %', source_rows;
    END IF;
    RAISE NOTICE 'External rows: %', source_rows;
END
$$;
\endif

\if :build
SELECT to_regclass('team31.team31_daily') IS NULL AS daily_missing \gset
\if :daily_missing
CREATE TABLE team31.team31_daily AS
SELECT pickup_day,
       count(*) AS trip_count,
       sum(amount_cents)::numeric / 100.0 AS revenue,
       avg(trip_distance) AS avg_distance
FROM team31.team31_taxi
GROUP BY pickup_day
DISTRIBUTED BY (pickup_day);
\endif
\endif

DO $$
DECLARE
    target_rows bigint;
    populated_segments integer;
    first_segment integer;
    last_segment integer;
    smallest_count bigint;
    largest_count bigint;
BEGIN
    SELECT count(*) INTO target_rows FROM team31.team31_taxi;
    IF target_rows <> 100000 THEN
        RAISE EXCEPTION 'Expected 100000 internal rows, got %', target_rows;
    END IF;

    SELECT count(*), min(segment_id), max(segment_id), min(rows), max(rows)
    INTO populated_segments, first_segment, last_segment, smallest_count, largest_count
    FROM (
        SELECT gp_segment_id AS segment_id, count(*) AS rows
        FROM team31.team31_taxi
        GROUP BY gp_segment_id
    ) AS distribution;

    IF populated_segments <> 2 OR first_segment <> 0 OR last_segment <> 1
       OR largest_count::numeric / smallest_count > 2 THEN
        RAISE EXCEPTION 'Unexpected segment distribution: segments %, min rows %, max rows %',
            populated_segments, smallest_count, largest_count;
    END IF;

    IF EXISTS (
        WITH expected AS (
            SELECT pickup_day, count(*) AS trip_count,
                   sum(amount_cents)::numeric / 100.0 AS revenue,
                   avg(trip_distance) AS avg_distance
            FROM team31.team31_taxi
            GROUP BY pickup_day
        ), actual AS (
            SELECT pickup_day, trip_count, revenue, avg_distance
            FROM team31.team31_daily
        )
        (SELECT * FROM expected EXCEPT ALL SELECT * FROM actual)
        UNION ALL
        (SELECT * FROM actual EXCEPT ALL SELECT * FROM expected)
    ) THEN
        RAISE EXCEPTION 'Daily mart differs from source aggregates';
    END IF;
    RAISE NOTICE 'Verified % internal rows, segments 0/1 and all daily metrics', target_rows;
END
$$;

\if :build
ANALYZE team31.team31_taxi;
ANALYZE team31.team31_daily;
\endif

SELECT pg_get_table_distributedby('team31.team31_taxi'::regclass) AS taxi_policy,
       pg_get_table_distributedby('team31.team31_daily'::regclass) AS daily_policy;

WITH distribution AS (
    SELECT gp_segment_id AS segment_id, count(*) AS rows
    FROM team31.team31_taxi
    GROUP BY gp_segment_id
)
SELECT segment_id, rows,
       sum(rows) OVER () AS internal_rows,
       round(max(rows) OVER ()::numeric / min(rows) OVER (), 6) AS max_to_min_ratio
FROM distribution
ORDER BY segment_id;

SELECT count(*) AS daily_rows,
       count(pickup_day) AS dated_days,
       min(pickup_day) AS first_day,
       max(pickup_day) AS last_day,
       sum(trip_count) AS trips_in_mart,
       round(sum(revenue), 2) AS revenue_total
FROM team31.team31_daily;

SELECT pickup_day, trip_count, round(revenue, 2) AS revenue,
       round(avg_distance, 3) AS avg_distance
FROM team31.team31_daily
ORDER BY trip_count DESC, pickup_day NULLS LAST
LIMIT 5;

SELECT sotdtablename AS table_name,
       sotdsize + sotdtoastsize + sotdadditionalsize AS total_bytes,
       pg_size_pretty(sotdsize + sotdtoastsize + sotdadditionalsize) AS total_size
FROM gp_toolkit.gp_size_of_table_disk
WHERE sotdschemaname = 'team31'
  AND sotdtablename IN ('team31_taxi', 'team31_daily')
ORDER BY table_name;

\if :cleanup
DROP EXTERNAL TABLE team31.team31_ext;
\endif

COMMIT;

SELECT to_regclass('team31.team31_ext') IS NULL AS external_table_absent;
