SET search_path TO dz1;

DROP TABLE IF EXISTS events_part;
DROP INDEX IF EXISTS idx_events_created_type;
DROP INDEX IF EXISTS idx_events_customer_created;
DROP INDEX IF EXISTS idx_customers_lower_email;

-- Задача 1
WITH purchases AS (
    SELECT DISTINCT
           customer_id,
           date_trunc('month', created_at)::date AS month
    FROM orders
    WHERE status <> 'cancelled'
),
cohorts AS (
    SELECT customer_id, min(month) AS cohort
    FROM purchases
    GROUP BY customer_id
),
cohort_sizes AS (
    SELECT cohort, count(*) AS size
    FROM cohorts
    GROUP BY cohort
),
activity AS (
    SELECT c.cohort, p.month, count(*) AS clients
    FROM cohorts c
    JOIN purchases p ON p.customer_id = c.customer_id
    GROUP BY c.cohort, p.month
),
retention AS (
    SELECT s.cohort,
           s.size,
           k.n AS month_no,
           round(100.0 * coalesce(a.clients, 0) / s.size, 1) AS pct
    FROM cohort_sizes s
    CROSS JOIN generate_series(0, 6) AS k(n)
    LEFT JOIN activity a
           ON a.cohort = s.cohort
          AND a.month = s.cohort + k.n * interval '1 month'
    WHERE s.cohort + k.n * interval '1 month' < date '2025-01-01'
)
SELECT to_char(cohort, 'YYYY-MM')        AS cohort,
       size,
       max(pct) FILTER (WHERE month_no = 0) AS m0,
       max(pct) FILTER (WHERE month_no = 1) AS m1,
       max(pct) FILTER (WHERE month_no = 2) AS m2,
       max(pct) FILTER (WHERE month_no = 3) AS m3,
       max(pct) FILTER (WHERE month_no = 4) AS m4,
       max(pct) FILTER (WHERE month_no = 5) AS m5,
       max(pct) FILTER (WHERE month_no = 6) AS m6
FROM retention
GROUP BY cohort, size
ORDER BY cohort;

WITH purchases AS (
    SELECT DISTINCT customer_id, date_trunc('month', created_at)::date AS month
    FROM orders
    WHERE status <> 'cancelled'
),
cohorts AS (
    SELECT customer_id, min(month) AS cohort
    FROM purchases
    GROUP BY customer_id
)
SELECT to_char(c.cohort, 'YYYY-MM')                AS cohort,
       extract(year FROM cu.created_at)::int       AS reg_year,
       count(*)                                    AS size,
       round(100.0 * count(p.customer_id) / count(*), 1) AS m1
FROM cohorts c
JOIN customers cu ON cu.customer_id = c.customer_id
LEFT JOIN purchases p
       ON p.customer_id = c.customer_id
      AND p.month = c.cohort + interval '1 month'
WHERE c.cohort < date '2024-12-01'
GROUP BY c.cohort, reg_year
ORDER BY reg_year, c.cohort;

-- Задача 2а
WITH steps (step, event_type) AS (
    VALUES (1, 'view'), (2, 'cart'), (3, 'order')
),
counts AS (
    SELECT event_type, count(DISTINCT customer_id) AS clients
    FROM events
    GROUP BY event_type
)
SELECT s.step,
       s.event_type,
       c.clients,
       round(100.0 * c.clients / lag(c.clients)         OVER (ORDER BY s.step), 1) AS pct_of_prev,
       round(100.0 * c.clients / first_value(c.clients) OVER (ORDER BY s.step), 1) AS pct_of_first
FROM steps s
JOIN counts c ON c.event_type = s.event_type
ORDER BY s.step;

-- Задача 2б
WITH weekly AS (
    SELECT date_trunc('week', created_at)::date AS week,
           count(DISTINCT created_at::date)     AS days,
           count(DISTINCT customer_id) FILTER (WHERE event_type = 'view')  AS viewers,
           count(DISTINCT customer_id) FILTER (WHERE event_type = 'cart')  AS carters,
           count(DISTINCT customer_id) FILTER (WHERE event_type = 'order') AS buyers
    FROM events
    GROUP BY date_trunc('week', created_at)
)
SELECT week, days, viewers, carters, buyers,
       round(100.0 * carters / nullif(viewers, 0), 1) AS view_to_cart,
       round(100.0 * buyers  / nullif(carters, 0), 1) AS cart_to_order,
       round(100.0 * buyers  / nullif(viewers, 0), 1) AS view_to_order
FROM weekly
ORDER BY week;

SELECT date_trunc('week', created_at)::date AS week,
       round(100.0 * count(DISTINCT customer_id) FILTER (WHERE event_type = 'cart')
                   / count(DISTINCT customer_id) FILTER (WHERE event_type = 'view'), 1) AS view_to_cart_mon_tue
FROM events
WHERE extract(isodow FROM created_at) <= 2
GROUP BY 1
ORDER BY 1;

SELECT round(avg(weeks), 1) AS avg_active_weeks
FROM (
    SELECT customer_id, count(DISTINCT date_trunc('week', created_at)) AS weeks
    FROM events
    GROUP BY customer_id
) t;

-- Задача 3а
WITH calendar AS (
    SELECT d::date AS day
    FROM generate_series(timestamp '2024-01-01', timestamp '2024-12-31', interval '1 day') AS d
),
daily AS (
    SELECT o.created_at::date AS day,
           sum(oi.quantity * oi.unit_price) AS revenue
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.status <> 'cancelled'
    GROUP BY o.created_at::date
),
filled AS (
    SELECT c.day, coalesce(d.revenue, 0) AS revenue
    FROM calendar c
    LEFT JOIN daily d ON d.day = c.day
)
SELECT day,
       revenue,
       round(avg(revenue) OVER (ORDER BY day
                                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2) AS avg_7d,
       sum(revenue) OVER (PARTITION BY date_trunc('month', day)
                          ORDER BY day
                          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)   AS month_to_date
FROM filled
ORDER BY day;

SELECT created_at::date AS day, count(*) AS orders
FROM orders
WHERE created_at >= '2024-06-13' AND created_at < '2024-06-19'
GROUP BY created_at::date
ORDER BY day;

-- Задача 3б
WITH monthly AS (
    SELECT date_trunc('month', o.created_at)::date AS month,
           p.category,
           sum(oi.quantity * oi.unit_price) AS revenue
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN products p ON p.product_id = oi.product_id
    WHERE o.status <> 'cancelled'
    GROUP BY date_trunc('month', o.created_at), p.category
),
ranked AS (
    SELECT month,
           category,
           revenue,
           row_number() OVER (PARTITION BY month ORDER BY revenue DESC, category) AS place,
           sum(revenue) OVER (PARTITION BY month)                                 AS month_revenue,
           lag(revenue) OVER (PARTITION BY category ORDER BY month)               AS prev_revenue
    FROM monthly
)
SELECT to_char(month, 'YYYY-MM') AS month,
       place,
       category,
       revenue,
       round(100.0 * revenue / month_revenue, 1)                  AS share_pct,
       round(100.0 * (revenue - prev_revenue) / prev_revenue, 1)  AS change_pct
FROM ranked
WHERE place <= 3
ORDER BY month, place;

VACUUM ANALYZE events;

-- Задача 4.1
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, count(*)
FROM events
WHERE created_at::date = '2024-12-10'
GROUP BY event_type;

CREATE INDEX idx_tmp_created ON events (created_at);

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, count(*)
FROM events
WHERE created_at::date = '2024-12-10'
GROUP BY event_type;

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, count(*)
FROM events
WHERE created_at >= '2024-12-10' AND created_at < '2024-12-11'
GROUP BY event_type;

DROP INDEX idx_tmp_created;

CREATE INDEX idx_events_created_type ON events (created_at, event_type);

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, count(*)
FROM events
WHERE created_at >= '2024-12-10' AND created_at < '2024-12-11'
GROUP BY event_type;

-- Задача 4.2
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events
WHERE customer_id = 777
ORDER BY created_at DESC
LIMIT 20;

CREATE INDEX idx_tmp_customer ON events (customer_id);

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events
WHERE customer_id = 777
ORDER BY created_at DESC
LIMIT 20;

DROP INDEX idx_tmp_customer;

CREATE INDEX idx_events_customer_created ON events (customer_id, created_at);

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events
WHERE customer_id = 777
ORDER BY created_at DESC
LIMIT 20;

-- Задача 4.3
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM customers
WHERE lower(email) = 'user4242@example.com';

CREATE INDEX idx_customers_lower_email ON customers (lower(email));
ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM customers
WHERE lower(email) = 'user4242@example.com';

-- Задача 5г
CREATE TABLE events_part (
    event_id    bigint    NOT NULL,
    customer_id int       NOT NULL,
    event_type  text      NOT NULL CHECK (event_type IN ('view', 'cart', 'order')),
    product_id  int,
    created_at  timestamp NOT NULL,
    PRIMARY KEY (event_id, created_at)
) PARTITION BY RANGE (created_at);

CREATE TABLE events_part_2024_10 PARTITION OF events_part
    FOR VALUES FROM ('2024-10-01') TO ('2024-11-01');
CREATE TABLE events_part_2024_11 PARTITION OF events_part
    FOR VALUES FROM ('2024-11-01') TO ('2024-12-01');
CREATE TABLE events_part_2024_12 PARTITION OF events_part
    FOR VALUES FROM ('2024-12-01') TO ('2025-01-01');

INSERT INTO events_part (event_id, customer_id, event_type, product_id, created_at)
SELECT event_id, customer_id, event_type, product_id, created_at
FROM events
ORDER BY created_at;

CREATE INDEX idx_events_part_customer_created ON events_part (customer_id, created_at);
CREATE INDEX idx_events_part_created_brin ON events_part
    USING brin (created_at) WITH (pages_per_range = 32);

VACUUM ANALYZE events_part;

SELECT tableoid::regclass AS partition, count(*) AS events,
       min(created_at) AS first_event, max(created_at) AS last_event
FROM events_part
GROUP BY tableoid
ORDER BY 1;

EXPLAIN (ANALYZE, BUFFERS)
SELECT created_at::date AS day,
       count(DISTINCT customer_id) FILTER (WHERE event_type = 'view')  AS viewers,
       count(DISTINCT customer_id) FILTER (WHERE event_type = 'cart')  AS carters,
       count(DISTINCT customer_id) FILTER (WHERE event_type = 'order') AS buyers
FROM events_part
WHERE created_at >= '2024-12-25' AND created_at < '2025-01-01'
GROUP BY created_at::date
ORDER BY day;

EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events_part
WHERE customer_id = 777
  AND created_at >= '2024-11-15' AND created_at < '2024-12-15'
ORDER BY created_at DESC;

BEGIN;
EXPLAIN (ANALYZE, BUFFERS, WAL)
DELETE FROM events_part
WHERE created_at < '2024-11-01';
ROLLBACK;

BEGIN;
SELECT clock_timestamp() AS started;
ALTER TABLE events_part DETACH PARTITION events_part_2024_10;
DROP TABLE events_part_2024_10;
SELECT clock_timestamp() AS finished;
ROLLBACK;

SELECT count(*) AS october_events
FROM events_part
WHERE created_at < '2024-11-01';

VACUUM events_part;
