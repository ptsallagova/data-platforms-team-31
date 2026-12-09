SELECT current_user, current_database(), current_schema();

CREATE EXTERNAL TABLE team31.team31_ext (
    pickup_day DATE,
    pickup_zone_id INTEGER,
    passenger_count NUMERIC,
    trip_distance NUMERIC,
    amount_cents INTEGER,
    vendor_id INTEGER,
    pickup_at TIMESTAMP,
    dropoff_at TIMESTAMP
)
LOCATION (
    'gpfdist://10.5.0.10:8081/team31/taxi_small.csv'
)
FORMAT 'CSV' (HEADER DELIMITER ',');

SELECT COUNT(*)
FROM team31.team31_ext;

SELECT *
FROM team31.team31_ext
LIMIT 5;
