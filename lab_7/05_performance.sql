-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №7. ИТОГОВЫЙ ПРОЕКТ
--  Эксперимент EXPLAIN (ANALYZE, BUFFERS): планы до индексов,
--  четыре целевых индекса, планы после и размеры объектов.
--
--  Запуск: psql -v ON_ERROR_STOP=1 -d marketplace -f lab_7/05_performance.sql
--  Выполнять после 01_schema.sql и 02_seed.sql.
--  Скрипт временно удаляет четыре настроенных индекса и в конце
--  восстанавливает их. Итог — схема в оптимизированном состоянии.
--  Абсолютное время зависит от оборудования и кэша; важны узлы плана,
--  число прочитанных страниц BUFFERS и порядок величины ускорения.
-- ============================================================

SET client_min_messages TO warning;
SET TIME ZONE 'Europe/Moscow';
SET max_parallel_workers_per_gather = 0; -- сопоставимые последовательные планы стенда
SET max_parallel_maintenance_workers = 0;

-- ------------------------------------------------------------
-- 0. Исходное состояние «до»: только PK/UNIQUE и инфраструктурный
--    индекс отзывов. ANALYZE обновляет статистику.
-- ------------------------------------------------------------
DROP INDEX IF EXISTS idx_products_category_price;
DROP INDEX IF EXISTS idx_products_attributes_gin;
DROP INDEX IF EXISTS idx_orders_user_created;
DROP INDEX IF EXISTS idx_order_items_product;

VACUUM (ANALYZE, PARALLEL 0) products, orders, order_items, reviews;

SELECT 'Q1_JSONB_BEFORE' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'color' AS color,
       p.attributes ->> 'memory_gb' AS memory_gb,
       p.price AS price_rub
FROM products AS p
WHERE p.attributes @> '{"color": "black", "memory_gb": 256}'
ORDER BY p.id;

SELECT 'Q2_CATEGORY_TOP_BEFORE' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.category_id = 6
  AND p.is_active
ORDER BY p.price DESC, p.id
LIMIT 10;

SELECT 'Q3_USER_ORDERS_BEFORE' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.id,
       o.status,
       o.total_amount,
       o.created_at
FROM orders AS o
WHERE o.user_id = 1234
ORDER BY o.created_at DESC, o.id DESC
LIMIT 10;

SELECT 'Q4_PRODUCT_SALES_BEFORE' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT SUM(oi.quantity) AS units_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue
FROM order_items AS oi
WHERE oi.product_id = 4100;


-- ------------------------------------------------------------
-- 1. Создание четырёх индексов (те же определения, что в 01_schema.sql).
-- ------------------------------------------------------------
CREATE INDEX idx_products_category_price
    ON products (category_id, price DESC, id)
    WHERE is_active;

CREATE INDEX idx_products_attributes_gin
    ON products USING GIN (attributes);

CREATE INDEX idx_orders_user_created
    ON orders (user_id, created_at DESC, id DESC);

CREATE INDEX idx_order_items_product
    ON order_items (product_id)
    INCLUDE (order_id, quantity, unit_price);

-- VACUUM фиксирует карту видимости для Index Only Scan;
-- ANALYZE собирает статистику уже с учётом индексов.
VACUUM (ANALYZE, PARALLEL 0) products, orders, order_items;


-- ------------------------------------------------------------
-- 2. Те же четыре запроса после создания индексов.
-- ------------------------------------------------------------
SELECT 'Q1_JSONB_AFTER' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'color' AS color,
       p.attributes ->> 'memory_gb' AS memory_gb,
       p.price AS price_rub
FROM products AS p
WHERE p.attributes @> '{"color": "black", "memory_gb": 256}'
ORDER BY p.id;

SELECT 'Q2_CATEGORY_TOP_AFTER' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.category_id = 6
  AND p.is_active
ORDER BY p.price DESC, p.id
LIMIT 10;

SELECT 'Q3_USER_ORDERS_AFTER' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.id,
       o.status,
       o.total_amount,
       o.created_at
FROM orders AS o
WHERE o.user_id = 1234
ORDER BY o.created_at DESC, o.id DESC
LIMIT 10;

SELECT 'Q4_PRODUCT_SALES_AFTER' AS measurement;
EXPLAIN (ANALYZE, BUFFERS)
SELECT SUM(oi.quantity) AS units_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue
FROM order_items AS oi
WHERE oi.product_id = 4100;


-- ------------------------------------------------------------
-- 3. Фактические размеры таблиц, индексов и покрытие запросов.
-- ------------------------------------------------------------
SELECT 'OBJECT_SIZES' AS measurement;
SELECT c.relname AS object_name,
       c.relkind,
       pg_size_pretty(pg_relation_size(c.oid)) AS size,
       COALESCE(i.indisvalid, TRUE) AS valid
FROM pg_class AS c
LEFT JOIN pg_index AS i ON i.indexrelid = c.oid
WHERE c.oid IN (
    'products'::regclass,
    'orders'::regclass,
    'order_items'::regclass,
    'idx_products_category_price'::regclass,
    'idx_products_attributes_gin'::regclass,
    'idx_orders_user_created'::regclass,
    'idx_order_items_product'::regclass,
    'idx_reviews_product'::regclass
)
ORDER BY pg_relation_size(c.oid) DESC;
