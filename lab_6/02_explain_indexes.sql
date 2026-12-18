-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №6
--  Анализ планов EXPLAIN ANALYZE, B-tree-индексы и GIN-индекс
--  для JSONB. База данных: marketplace (PostgreSQL 18)
--
--  Выполнять после lab_6/01_jsonb.sql.
--  В pgAdmin: Query Tool -> открыть файл -> Execute (F5).
--
--  Скрипт сначала удаляет индексы лабораторной №6 и снимает
--  планы «до», затем создаёт индексы и снимает планы «после».
--  Повторный запуск безопасен: индексы пересоздаются заново.
-- ============================================================

SET client_min_messages TO warning;

-- ------------------------------------------------------------
-- 0. Удаляем индексы лабораторной №6, чтобы получить честные
--    планы «до» (в таблицах остаются только первичные ключи,
--    уникальные ограничения и индексы предыдущих работ).
-- ------------------------------------------------------------
DROP INDEX IF EXISTS idx_products_active_price;
DROP INDEX IF EXISTS idx_products_category_price;
DROP INDEX IF EXISTS idx_products_seller;
DROP INDEX IF EXISTS idx_products_attributes_gin;

ANALYZE products;
ANALYZE categories;
ANALYZE sellers;
ANALYZE order_items;
ANALYZE reviews;

-- ============================================================
--  ЧАСТЬ 1. ПЛАНЫ ДО ДОБАВЛЕНИЯ ИНДЕКСОВ
-- ============================================================

-- Запрос 1 (lab_3, запрос 1): витрина активных товаров
-- с сортировкой по цене и LIMIT 15. По плану видно Seq Scan
-- по products и Sort (top-N heapsort) по всей выборке.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       c.name AS category,
       s.store_name AS seller,
       p.price AS price_rub
FROM products AS p
JOIN categories AS c ON c.id = p.category_id
JOIN sellers AS s ON s.id = p.seller_id
WHERE p.is_active = TRUE
ORDER BY p.price DESC, p.id
LIMIT 15;

-- Запрос 2 (lab_2, запрос 3): диапазон цен активных товаров
-- с сортировкой и LIMIT 10. До индекса — Seq Scan + Sort.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.price BETWEEN 5000 AND 15000
  AND p.is_active = TRUE
ORDER BY p.price, p.id
LIMIT 10;

-- Запрос 3 (lab_3, запрос 7): продавцы, у которых есть товары
-- (коррелированный EXISTS). До индекса products(seller_id)
-- подзапрос требует Seq Scan таблицы products.
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.id,
       s.store_name AS seller
FROM sellers AS s
WHERE EXISTS (
    SELECT 1
    FROM products AS p
    WHERE p.seller_id = s.id
)
ORDER BY s.id
LIMIT 10;

-- Запрос 4 (дополнительно, пример из методички): товары
-- категории 6 с ценой ниже 3000 руб. До индекса — Seq Scan.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.category_id = 6
  AND p.price < 3000
ORDER BY p.price;

-- Запрос 5 (JSONB): поиск по фрагменту оператором @>.
-- До GIN-индекса — Seq Scan с фильтром по attributes.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'color' AS color,
       p.attributes ->> 'memory_gb' AS memory_gb,
       p.price AS price_rub
FROM products AS p
WHERE p.attributes @> '{"color": "black", "memory_gb": 256}'
ORDER BY p.id;

-- ============================================================
--  ЧАСТЬ 2. СОЗДАНИЕ B-TREE-ИНДЕКСОВ
-- ============================================================

-- Частичный индекс: обслуживает только активные товары и
-- хранит их в порядке price DESC, id. Подходит для топ-N
-- выборок по цене (запросы 1 и 2: во втором случае индекс
-- читается в обратном направлении).
CREATE INDEX idx_products_active_price
    ON products (price DESC, id)
    WHERE is_active;

-- Составной индекс для выборки по категории и диапазону цен,
-- а также для сортировки товаров категории по убыванию цены.
CREATE INDEX idx_products_category_price
    ON products (category_id, price DESC, id);

-- Индекс по внешнему ключу seller_id: ускоряет коррелированный
-- EXISTS (запрос 3) и соединения products с sellers по продавцу.
CREATE INDEX idx_products_seller
    ON products (seller_id);

ANALYZE products;

-- ============================================================
--  ЧАСТЬ 3. ПЛАНЫ ПОСЛЕ B-TREE-ИНДЕКСОВ
-- ============================================================

-- Запрос 1 после индекса: Index Scan по idx_products_active_price
-- без сортировки всей таблицы; LIMIT 15 останавливает чтение.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       c.name AS category,
       s.store_name AS seller,
       p.price AS price_rub
FROM products AS p
JOIN categories AS c ON c.id = p.category_id
JOIN sellers AS s ON s.id = p.seller_id
WHERE p.is_active = TRUE
ORDER BY p.price DESC, p.id
LIMIT 15;

-- Запрос 2 после индекса: Index Scan Backward по частичному
-- индексу + Incremental Sort; Seq Scan и Sort заменяются.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.price BETWEEN 5000 AND 15000
  AND p.is_active = TRUE
ORDER BY p.price, p.id
LIMIT 10;

-- Запрос 3 после индекса: Index Only Scan по idx_products_seller
-- и Merge Semi Join вместо Seq Scan + Materialize.
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.id,
       s.store_name AS seller
FROM sellers AS s
WHERE EXISTS (
    SELECT 1
    FROM products AS p
    WHERE p.seller_id = s.id
)
ORDER BY s.id
LIMIT 10;

-- Запрос 4 после индекса: Bitmap Index Scan по составному
-- индексу idx_products_category_price и Bitmap Heap Scan.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.title AS product_name,
       p.price AS price_rub
FROM products AS p
WHERE p.category_id = 6
  AND p.price < 3000
ORDER BY p.price;

-- ============================================================
--  ЧАСТЬ 4. GIN-ИНДЕКС ПО JSONB
-- ============================================================

-- GIN (Generalized Inverted Index) индексирует ключи и значения
-- JSONB и поддерживает операторы @>, ?, ?&, ?|. Обычный B-tree
-- для поиска по фрагменту JSONB не подходит.
CREATE INDEX idx_products_attributes_gin
    ON products USING GIN (attributes);

ANALYZE products;

-- Запрос 5 после GIN-индекса: Bitmap Index Scan по
-- idx_products_attributes_gin вместо Seq Scan.
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'color' AS color,
       p.attributes ->> 'memory_gb' AS memory_gb,
       p.price AS price_rub
FROM products AS p
WHERE p.attributes @> '{"color": "black", "memory_gb": 256}'
ORDER BY p.id;

-- Проверка оператора ? (наличие ключа) на плане.
-- Для очень частого ключа (color есть у 720 из 1 200 строк)
-- планировщик может предпочесть Seq Scan: чтение всей маленькой
-- таблицы дешевле обхода большого числа ссылок GIN.
EXPLAIN (ANALYZE, BUFFERS)
SELECT COUNT(*) AS products_with_color
FROM products AS p
WHERE p.attributes ? 'color';

-- ------------------------------------------------------------
-- Сведения об индексах, созданных в лабораторной работе №6.
-- ------------------------------------------------------------
SELECT indexname,
       indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND indexname IN (
      'idx_products_active_price',
      'idx_products_category_price',
      'idx_products_seller',
      'idx_products_attributes_gin'
  )
ORDER BY indexname;
