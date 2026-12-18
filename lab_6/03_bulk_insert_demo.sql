-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №6
--  Обратная сторона индексов: сравнение времени массовой
--  вставки в таблицу без индексов и с индексами.
--  База данных: marketplace (PostgreSQL 18)
--
--  В pgAdmin: Query Tool -> открыть файл -> Execute (F5).
--  Скрипт создаёт две одинаковые UNLOGGED-таблицы:
--    * lab6_bulk_plain   — без индексов;
--    * lab6_bulk_indexed — с теми же индексами, что добавлены
--      к products (3 B-tree + GIN по JSONB).
--  В каждую таблицу 3 раза вставляется по 50 000 строк.
--  Результаты замеров сохраняются в lab6_bulk_benchmark.
-- ============================================================

SET client_min_messages TO warning;

DROP TABLE IF EXISTS lab6_bulk_benchmark;
DROP TABLE IF EXISTS lab6_bulk_plain;
DROP TABLE IF EXISTS lab6_bulk_indexed;

CREATE TABLE lab6_bulk_benchmark (
    run_no      integer NOT NULL,
    mode        text NOT NULL,
    rows_count  integer NOT NULL,
    elapsed_ms  numeric(12, 2) NOT NULL
);

CREATE UNLOGGED TABLE lab6_bulk_plain (
    id          integer NOT NULL,
    seller_id   integer NOT NULL,
    category_id integer NOT NULL,
    title       text NOT NULL,
    price       numeric(12, 2) NOT NULL,
    is_active   boolean NOT NULL,
    attributes  jsonb NOT NULL
);

-- Таблица с индексами повторяет структуру таблицы без индексов.
CREATE UNLOGGED TABLE lab6_bulk_indexed (LIKE lab6_bulk_plain);

-- Индексы те же, что создаются в 02_explain_indexes.sql.
CREATE INDEX idx_lab6_bulk_active_price
    ON lab6_bulk_indexed (price DESC, id)
    WHERE is_active;
CREATE INDEX idx_lab6_bulk_category_price
    ON lab6_bulk_indexed (category_id, price DESC, id);
CREATE INDEX idx_lab6_bulk_seller
    ON lab6_bulk_indexed (seller_id);
CREATE INDEX idx_lab6_bulk_attributes_gin
    ON lab6_bulk_indexed USING GIN (attributes);

ANALYZE lab6_bulk_plain;
ANALYZE lab6_bulk_indexed;

-- ------------------------------------------------------------
-- 1. Три вставки по 50 000 строк в таблицу без индексов.
-- ------------------------------------------------------------
DO $$
DECLARE
    v_start timestamptz;
    v_ms    numeric(12, 2);
    r       integer;
BEGIN
    FOR r IN 1..3 LOOP
        TRUNCATE TABLE lab6_bulk_plain;
        v_start := clock_timestamp();

        INSERT INTO lab6_bulk_plain
            (id, seller_id, category_id, title, price, is_active, attributes)
        SELECT g,
               1 + (g % 150),
               6 + (g % 20),
               'Товар ' || g,
               (1000 + (g % 99000))::numeric(12, 2),
               (g % 10 <> 0),
               jsonb_build_object(
                   'color', (ARRAY['black', 'white', 'blue', 'green'])[1 + (g % 4)],
                   'memory_gb', (ARRAY[64, 128, 256, 512])[1 + (g % 4)],
                   'tags', jsonb_build_array('demo', 'bulk')
               )
        FROM generate_series(1, 50000) AS g;

        v_ms := round(EXTRACT(EPOCH FROM clock_timestamp() - v_start) * 1000, 2);
        INSERT INTO lab6_bulk_benchmark
        VALUES (r, 'без индексов', 50000, v_ms);
    END LOOP;
END;
$$;

-- ------------------------------------------------------------
-- 2. Три вставки по 50 000 строк в таблицу с индексами.
--    При каждой вставке СУБД должна поддерживать 4 индекса.
-- ------------------------------------------------------------
DO $$
DECLARE
    v_start timestamptz;
    v_ms    numeric(12, 2);
    r       integer;
BEGIN
    FOR r IN 1..3 LOOP
        TRUNCATE TABLE lab6_bulk_indexed;
        v_start := clock_timestamp();

        INSERT INTO lab6_bulk_indexed
            (id, seller_id, category_id, title, price, is_active, attributes)
        SELECT g,
               1 + (g % 150),
               6 + (g % 20),
               'Товар ' || g,
               (1000 + (g % 99000))::numeric(12, 2),
               (g % 10 <> 0),
               jsonb_build_object(
                   'color', (ARRAY['black', 'white', 'blue', 'green'])[1 + (g % 4)],
                   'memory_gb', (ARRAY[64, 128, 256, 512])[1 + (g % 4)],
                   'tags', jsonb_build_array('demo', 'bulk')
               )
        FROM generate_series(1, 50000) AS g;

        v_ms := round(EXTRACT(EPOCH FROM clock_timestamp() - v_start) * 1000, 2);
        INSERT INTO lab6_bulk_benchmark
        VALUES (r, 'с индексами', 50000, v_ms);
    END LOOP;
END;
$$;

-- ------------------------------------------------------------
-- 3. Результаты замеров и средние значения.
-- ------------------------------------------------------------
SELECT run_no,
       mode,
       rows_count,
       elapsed_ms
FROM lab6_bulk_benchmark
ORDER BY run_no, mode;

SELECT mode,
       round(avg(elapsed_ms), 2) AS avg_ms,
       round(min(elapsed_ms), 2) AS min_ms,
       round(max(elapsed_ms), 2) AS max_ms,
       round(
           100.0 * avg(elapsed_ms) / (
               SELECT avg(elapsed_ms)
               FROM lab6_bulk_benchmark
               WHERE mode = 'без индексов'
           ) - 100,
           1
       ) AS overhead_percent
FROM lab6_bulk_benchmark
GROUP BY mode
ORDER BY avg_ms;

-- ------------------------------------------------------------
-- 4. Удаляем большие демонстрационные таблицы, оставляя
--    только компактную таблицу с результатами замеров.
-- ------------------------------------------------------------
DROP TABLE lab6_bulk_plain;
DROP TABLE lab6_bulk_indexed;
