-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №7. ИТОГОВЫЙ ПРОЕКТ
--  Аналитические запросы: JOIN, агрегация, подзапросы, CTE,
--  рекурсия, оконные функции и JSONB.
--
--  Запуск: psql -v ON_ERROR_STOP=1 -d marketplace -f lab_7/03_analytics.sql
--  Скрипт только читает данные. Признанные продажи — оплаченные,
--  отправленные и доставленные заказы (paid, shipped, delivered).
-- ============================================================

SET TIME ZONE 'Europe/Moscow';

-- ------------------------------------------------------------
-- Q1. Витрина каталога: многотабличное представление + JSONB.
-- Активные смартфоны 256 ГБ, чёрные, с 5G и остатком.
-- ------------------------------------------------------------
SELECT product_id,
       product_name,
       category,
       seller,
       price_rub,
       stock_quantity,
       attributes ->> 'color' AS color,
       attributes ->> 'memory_gb' AS memory_gb,
       attributes ->> '5g' AS is_5g
FROM v_product_catalog
WHERE category_id = 6
  AND is_active
  AND stock_quantity > 0
  AND attributes @> '{"color": "black", "memory_gb": 256, "5g": true}'
ORDER BY price_rub DESC, product_id
LIMIT 10;


-- ------------------------------------------------------------
-- Q2. Рейтинг продавцов по выручке: CTE, агрегация и окна.
-- DENSE_RANK не делает разрывов в местах; share_percent — доля
-- продавца в признанной выручке всей площадки.
-- ------------------------------------------------------------
WITH seller_sales AS (
    SELECT s.id AS seller_id,
           s.store_name AS seller,
           COUNT(DISTINCT o.id) AS orders_count,
           SUM(oi.quantity) AS units_sold,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM sellers AS s
    JOIN products AS p ON p.seller_id = s.id
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY s.id, s.store_name
)
SELECT DENSE_RANK() OVER (ORDER BY revenue DESC) AS revenue_rank,
       seller,
       orders_count,
       units_sold,
       ROUND(revenue, 2) AS revenue,
       ROUND(100 * revenue / SUM(revenue) OVER (), 2) AS share_percent,
       ROUND(revenue / orders_count, 2) AS avg_order_value
FROM seller_sales
ORDER BY revenue DESC, seller
LIMIT 10;


-- ------------------------------------------------------------
-- Q3. Рекурсивное дерево категорий и выручка всего поддерева.
-- path_ids — массив предков сверху вниз; потомок входит в
-- поддерево предка, если id предка — элемент его path_ids.
-- Родительские строки включают выручку дочерних категорий.
-- ------------------------------------------------------------
WITH RECURSIVE tree AS (
    SELECT c.id,
           c.parent_id,
           c.name,
           1 AS level,
           c.name::text AS path,
           ARRAY[c.id] AS path_ids
    FROM categories AS c
    WHERE c.parent_id IS NULL

    UNION ALL

    SELECT c.id,
           c.parent_id,
           c.name,
           t.level + 1,
           t.path || ' -> ' || c.name,
           t.path_ids || c.id
    FROM categories AS c
    JOIN tree AS t ON c.parent_id = t.id
),
leaf_sales AS (
    SELECT p.category_id,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY p.category_id
),
rollup AS (
    SELECT ancestor.id,
           COALESCE(SUM(leaf_sales.revenue), 0) AS revenue
    FROM tree AS ancestor
    JOIN tree AS descendant
      ON ancestor.id = ANY (descendant.path_ids)
    LEFT JOIN leaf_sales ON leaf_sales.category_id = descendant.id
    GROUP BY ancestor.id
)
SELECT t.id AS category_id,
       t.level,
       t.path,
       ROUND(r.revenue, 2) AS subtree_revenue,
       ROUND(
           100 * r.revenue / NULLIF((SELECT SUM(revenue) FROM leaf_sales), 0),
           2
       ) AS share_percent
FROM tree AS t
JOIN rollup AS r ON r.id = t.id
ORDER BY t.path_ids;


-- ------------------------------------------------------------
-- Q4. Динамика выручки по месяцам из materialized view:
-- LAG, темп прироста и нарастающий итог.
-- ------------------------------------------------------------
WITH monthly AS (
    SELECT month_start, orders_count, revenue
    FROM mv_monthly_sales
)
SELECT month_start,
       orders_count,
       ROUND(revenue, 2) AS revenue,
       ROUND(revenue - LAG(revenue) OVER (ORDER BY month_start), 2)
           AS delta_to_previous,
       ROUND(
           100 * (revenue / NULLIF(LAG(revenue) OVER (ORDER BY month_start), 0) - 1),
           2
       ) AS growth_percent,
       ROUND(
           SUM(revenue) OVER (
               ORDER BY month_start
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
           ),
           2
       ) AS running_total
FROM monthly
ORDER BY month_start;


-- ------------------------------------------------------------
-- Q5. Топ-3 товара по выручке в каждой категории.
-- CTE считает выручку товара, оконные функции ранжируют.
-- ------------------------------------------------------------
WITH product_sales AS (
    SELECT p.id AS product_id,
           p.title AS product_name,
           p.category_id,
           c.name AS category,
           SUM(oi.quantity) AS units_sold,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products AS p
    JOIN categories AS c ON c.id = p.category_id
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY p.id, p.title, p.category_id, c.name
),
ranked AS (
    SELECT product_sales.*,
           ROW_NUMBER() OVER (
               PARTITION BY category_id
               ORDER BY revenue DESC, product_id
           ) AS position,
           DENSE_RANK() OVER (
               PARTITION BY category_id
               ORDER BY revenue DESC
           ) AS revenue_rank
    FROM product_sales
)
SELECT category,
       position,
       revenue_rank,
       product_name,
       units_sold,
       ROUND(revenue, 2) AS revenue
FROM ranked
WHERE position <= 3
ORDER BY category_id, position;


-- ------------------------------------------------------------
-- Q6. Топ-10 покупателей по пожизненной выручке:
-- окна с накопительной долей и разбиением на квартили.
-- ------------------------------------------------------------
WITH customer_sales AS (
    SELECT u.id AS user_id,
           u.full_name,
           u.email,
           COUNT(DISTINCT o.id) AS orders_count,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM users AS u
    JOIN orders AS o ON o.user_id = u.id
    JOIN order_items AS oi ON oi.order_id = o.id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY u.id, u.full_name, u.email
),
ranked AS (
    SELECT customer_sales.*,
           ROW_NUMBER() OVER (ORDER BY revenue DESC, user_id) AS place,
           SUM(revenue) OVER () AS total_revenue,
           SUM(revenue) OVER (
               ORDER BY revenue DESC, user_id
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
           ) AS cumulative_revenue,
           NTILE(4) OVER (ORDER BY revenue DESC, user_id) AS quartile
    FROM customer_sales
)
SELECT place,
       user_id,
       full_name,
       email,
       orders_count,
       ROUND(revenue, 2) AS revenue,
       ROUND(100 * cumulative_revenue / total_revenue, 2) AS cumulative_share_percent,
       quartile
FROM ranked
WHERE place <= 10
ORDER BY place;


-- ------------------------------------------------------------
-- Q7. Продавцы без признанных продаж: NOT EXISTS и скалярный
-- коррелированный подзапрос для числа товаров.
-- В набор входят 10 продавцов без товаров и продавцы без продаж.
-- ------------------------------------------------------------
SELECT s.id AS seller_id,
       s.store_name,
       (
           SELECT COUNT(*)
           FROM products AS p
           WHERE p.seller_id = s.id
       ) AS products_count
FROM sellers AS s
WHERE NOT EXISTS (
    SELECT 1
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE p.seller_id = s.id
      AND o.status IN ('paid', 'shipped', 'delivered')
)
ORDER BY s.id;


-- ------------------------------------------------------------
-- Q8. Агрегация по JSONB: распределение товаров по цвету.
-- Оператор ? проверяет наличие ключа верхнего уровня.
-- ------------------------------------------------------------
SELECT p.attributes ->> 'color' AS color,
       COUNT(*) AS products_count,
       COUNT(*) FILTER (WHERE p.is_active) AS active_count,
       ROUND(AVG(p.price), 2) AS avg_price,
       ROUND(AVG(p.rating), 2) AS avg_rating
FROM products AS p
WHERE p.attributes ? 'color'
GROUP BY p.attributes ->> 'color'
ORDER BY products_count DESC, color;


-- ------------------------------------------------------------
-- Q9. Вложенный JSONB мебели: извлечение размеров #>>
-- и вычисление объёма упаковки/предмета в литрах.
-- ------------------------------------------------------------
SELECT p.id AS product_id,
       p.title AS product_name,
       p.attributes ->> 'material' AS material,
       (p.attributes ->> 'seats')::int AS seats,
       (p.attributes #>> '{dimensions,width_cm}')::int AS width_cm,
       (p.attributes #>> '{dimensions,height_cm}')::int AS height_cm,
       (p.attributes #>> '{dimensions,depth_cm}')::int AS depth_cm,
       ROUND(
           (p.attributes #>> '{dimensions,width_cm}')::numeric
           * (p.attributes #>> '{dimensions,height_cm}')::numeric
           * (p.attributes #>> '{dimensions,depth_cm}')::numeric
           / 1000,
           1
       ) AS volume_l
FROM products AS p
WHERE p.category_id = 19
  AND (p.attributes #>> '{dimensions,width_cm}')::int >= 120
ORDER BY width_cm, product_id
LIMIT 8;


-- ------------------------------------------------------------
-- Q10. ABC-анализ ассортимента по признанной выручке.
-- A — первые 80 % накопленной выручки, B — до 95 %, C — остаток.
-- Оконные SUM и CASE группируют тысячи товаров в три класса.
-- ------------------------------------------------------------
WITH product_revenue AS (
    SELECT p.id AS product_id,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY p.id
),
shares AS (
    SELECT product_id,
           revenue,
           SUM(revenue) OVER (
               ORDER BY revenue DESC, product_id
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
           ) / SUM(revenue) OVER () AS cumulative_share
    FROM product_revenue
),
classified AS (
    SELECT revenue,
           CASE
               WHEN cumulative_share <= 0.80 THEN 'A'
               WHEN cumulative_share <= 0.95 THEN 'B'
               ELSE 'C'
           END AS abc_class
    FROM shares
)
SELECT abc_class,
       COUNT(*) AS products_count,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS products_share_percent,
       ROUND(SUM(revenue), 2) AS revenue,
       ROUND(100 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 2) AS revenue_share_percent
FROM classified
GROUP BY abc_class
ORDER BY abc_class;
