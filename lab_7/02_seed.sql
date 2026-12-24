-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №7. ИТОГОВЫЙ ПРОЕКТ
--  Детерминированный набор согласованных данных маркетплейса.
--
--  Запуск: psql -v ON_ERROR_STOP=1 -d marketplace -f lab_7/02_seed.sql
--  Скрипт очищает таблицы и загружает набор заново, поэтому его
--  можно повторять. Все даты сгенерированы относительно фиксированной
--  точки 2026-12-01 00:00:00+03, числа — механически от id.
-- ============================================================

SET client_min_messages TO warning;
SET TIME ZONE 'Europe/Moscow';

BEGIN;

TRUNCATE TABLE stock_movements, order_status_history, product_price_audit,
               reviews, deliveries, payments, order_items, orders,
               cart_items, carts, stock, products, categories,
               addresses, sellers, users
RESTART IDENTITY CASCADE;

-- ------------------------------------------------------------
-- 1. Пользователи: 1–5000 покупатели, 5001–5250 владельцы магазинов.
-- ------------------------------------------------------------
INSERT INTO users (id, full_name, email, phone, role, created_at)
OVERRIDING SYSTEM VALUE
SELECT g,
       (ARRAY['Иванов', 'Петров', 'Смирнов', 'Кузнецов', 'Соколов',
              'Попов', 'Лебедев', 'Козлов', 'Новиков', 'Морозов',
              'Иванова', 'Петрова', 'Смирнова', 'Кузнецова', 'Соколова',
              'Попова', 'Лебедева', 'Козлова', 'Новикова', 'Морозова'])[1 + ((g - 1) % 20)]
       || ' ' ||
       (ARRAY['Иван', 'Пётр', 'Алексей', 'Сергей', 'Дмитрий',
              'Андрей', 'Михаил', 'Николай', 'Владимир', 'Артём',
              'Елена', 'Ольга', 'Анна', 'Мария', 'Татьяна',
              'Наталья', 'Ирина', 'Светлана', 'Юлия', 'Екатерина'])[1 + ((g - 1) % 20)],
       'user' || g || '@example.com',
       CASE WHEN g % 11 = 0 THEN NULL
            ELSE '+7-900-' || lpad(((g * 7) % 1000)::text, 3, '0')
                 || '-' || lpad(((g * 13) % 10000)::text, 4, '0')
       END,
       CASE WHEN g BETWEEN 5001 AND 5250 THEN 'seller' ELSE 'customer' END,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 400) || ' days')::interval
FROM generate_series(1, 5250) AS g;

-- ------------------------------------------------------------
-- 2. 250 магазинов. Товары получают первые 240 продавцов,
--    10 магазинов остаются без товаров (для антисоединений).
-- ------------------------------------------------------------
INSERT INTO sellers (id, user_id, store_name, description, created_at)
OVERRIDING SYSTEM VALUE
SELECT g,
       5000 + g,
       (ARRAY['ТехноМир', 'Цифровой мир', 'Книжный дом', 'Читай-город',
              'Модный стиль', 'Одежда Plus', 'Уютный дом', 'Дом и сад',
              'СпортЛайф', 'Активный отдых', 'МегаМаркет', 'Товары 24',
              'ГаджетПлюс', 'СмартШоп', 'Всё для дома'])[1 + ((g - 1) % 15)]
       || ' №' || g,
       CASE WHEN g % 6 = 0 THEN NULL
            ELSE 'Официальный магазин на маркетплейсе. №' || g || '.'
       END,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 300) || ' days')::interval
FROM generate_series(1, 250) AS g;

-- ------------------------------------------------------------
-- 3. Дерево категорий: 5 корневых и 20 подкатегорий.
-- ------------------------------------------------------------
INSERT INTO categories (id, parent_id, name)
OVERRIDING SYSTEM VALUE
VALUES
    (1,  NULL, 'Электроника'),
    (2,  NULL, 'Книги'),
    (3,  NULL, 'Одежда'),
    (4,  NULL, 'Дом и сад'),
    (5,  NULL, 'Спорт'),
    (6,  1, 'Смартфоны'),
    (7,  1, 'Ноутбуки'),
    (8,  1, 'Наушники'),
    (9,  1, 'Телевизоры'),
    (10, 1, 'Планшеты'),
    (11, 2, 'Художественная литература'),
    (12, 2, 'Учебники'),
    (13, 2, 'Детские книги'),
    (14, 2, 'Фантастика'),
    (15, 3, 'Мужская одежда'),
    (16, 3, 'Женская одежда'),
    (17, 3, 'Обувь'),
    (18, 3, 'Аксессуары'),
    (19, 4, 'Мебель'),
    (20, 4, 'Посуда'),
    (21, 4, 'Освещение'),
    (22, 4, 'Текстиль'),
    (23, 5, 'Тренажёры'),
    (24, 5, 'Велосипеды'),
    (25, 5, 'Туризм');

-- ------------------------------------------------------------
-- 4. Товары: 6000 строк, по 300 на каждую из 20 подкатегорий.
-- ------------------------------------------------------------
INSERT INTO products (
    id, seller_id, category_id, title, description, price, is_active, created_at
)
OVERRIDING SYSTEM VALUE
SELECT g,
       1 + ((g - 1) % 240),
       6 + ((g - 1) % 20),
       CASE 6 + ((g - 1) % 20)
           WHEN 6  THEN 'Телефон '
           WHEN 7  THEN 'Ноутбук '
           WHEN 8  THEN 'Наушники '
           WHEN 9  THEN 'Телевизор '
           WHEN 10 THEN 'Планшет '
           WHEN 11 THEN 'Книга '
           WHEN 12 THEN 'Учебник '
           WHEN 13 THEN 'Детская книга '
           WHEN 14 THEN 'Фантастика '
           WHEN 15 THEN 'Куртка '
           WHEN 16 THEN 'Платье '
           WHEN 17 THEN 'Кроссовки '
           WHEN 18 THEN 'Сумка '
           WHEN 19 THEN 'Стол '
           WHEN 20 THEN 'Набор посуды '
           WHEN 21 THEN 'Лампа '
           WHEN 22 THEN 'Плед '
           WHEN 23 THEN 'Тренажёр '
           WHEN 24 THEN 'Велосипед '
           ELSE 'Палатка '
       END
       || (ARRAY['Galaxy', 'Pulse', 'Aero', 'Nova', 'Prime'])[1 + ((g - 1) % 5)]
       || ' ' || (ARRAY['S', 'M', 'L', 'X', 'Pro'])[1 + ((g - 1) % 5)]
       || ' №' || g,
       CASE WHEN g % 7 = 0 THEN NULL
            ELSE 'Описание товара №' || g || '. Гарантия 12 месяцев.'
       END,
       (1000 + (g * 83) % 99000)::numeric(12, 2),
       g % 13 <> 0,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 365) || ' days')::interval
FROM generate_series(1, 6000) AS g;

-- ------------------------------------------------------------
-- 5. Характеристики JSONB: набор ключей зависит от категории.
-- ------------------------------------------------------------
UPDATE products AS p
SET attributes = CASE p.category_id
    WHEN 6 THEN jsonb_build_object(
        'color', (ARRAY['black', 'white', 'blue', 'green'])[1 + ((p.id / 20) % 4)::int],
        'memory_gb', (ARRAY[256, 128, 512, 64])[1 + ((p.id / 20) % 4)::int],
        'ram_gb', (ARRAY[4, 6, 8, 12])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', round((5.8 + ((p.id / 20) % 5) * 0.3)::numeric, 1),
        'battery_mah', 3000 + ((p.id / 20) % 7)::int * 500,
        '5g', ((p.id / 20) % 2 = 0)
    )
    WHEN 7 THEN jsonb_build_object(
        'color', (ARRAY['black', 'silver', 'grey', 'white'])[1 + ((p.id / 20) % 4)::int],
        'ram_gb', (ARRAY[8, 16, 32, 64])[1 + ((p.id / 20) % 4)::int],
        'storage_gb', (ARRAY[256, 512, 1024, 2048])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', round((13.3 + ((p.id / 20) % 5) * 0.7)::numeric, 1),
        'cpu', (ARRAY['Intel Core i5', 'Intel Core i7', 'AMD Ryzen 7', 'Apple M3'])[1 + ((p.id / 20) % 4)::int],
        'os', (ARRAY['Windows 11', 'Linux', 'macOS'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 8 THEN jsonb_build_object(
        'color', (ARRAY['black', 'white', 'red', 'blue'])[1 + ((p.id / 20) % 4)::int],
        'wireless', ((p.id / 20) % 2 = 0),
        'battery_hours', 10 + ((p.id / 20) % 8)::int * 5,
        'noise_cancellation', ((p.id / 20) % 3 = 0),
        'connector', (ARRAY['USB-C', '3.5 mm', 'Bluetooth'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 9 THEN jsonb_build_object(
        'diagonal_inch', (ARRAY[32, 43, 50, 55, 65])[1 + ((p.id / 20) % 5)::int],
        'resolution', (ARRAY['Full HD', '4K UHD', '8K'])[1 + ((p.id / 20) % 3)::int],
        'smart_tv', true,
        'matrix', (ARRAY['LED', 'QLED', 'OLED'])[1 + ((p.id / 20) % 3)::int],
        'refresh_hz', (ARRAY[60, 120])[1 + ((p.id / 20) % 2)::int]
    )
    WHEN 10 THEN jsonb_build_object(
        'color', (ARRAY['black', 'silver', 'blue'])[1 + ((p.id / 20) % 3)::int],
        'memory_gb', (ARRAY[64, 128, 256, 512])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', (ARRAY[10.1, 11.0, 12.9])[1 + ((p.id / 20) % 3)::int],
        'cellular', ((p.id / 20) % 2 = 0),
        'os', (ARRAY['Android', 'iPadOS', 'Windows'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 11 THEN jsonb_build_object(
        'author', (ARRAY['Иванов А.', 'Петрова Е.', 'Соколов Д.', 'Морозова Н.'])[1 + ((p.id / 20) % 4)::int],
        'pages', 320 + ((p.id / 20) % 12)::int * 24,
        'cover', (ARRAY['мягкая', 'твёрдая'])[1 + ((p.id / 20) % 2)::int],
        'year', 2018 + ((p.id / 20) % 8)::int,
        'genre', (ARRAY['роман', 'детектив', 'поэзия', 'проза'])[1 + ((p.id / 20) % 4)::int]
    )
    WHEN 12 THEN jsonb_build_object(
        'author', (ARRAY['Кузнецов В.', 'Смирнова О.', 'Новиков П.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 240 + ((p.id / 20) % 10)::int * 20,
        'subject', (ARRAY['Математика', 'Физика', 'Информатика', 'История', 'Химия'])[1 + ((p.id / 20) % 5)::int],
        'grade', 5 + ((p.id / 20) % 7)::int,
        'year', 2019 + ((p.id / 20) % 7)::int
    )
    WHEN 13 THEN jsonb_build_object(
        'author', (ARRAY['Лебедева Т.', 'Козлов И.', 'Попова М.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 48 + ((p.id / 20) % 8)::int * 16,
        'age_min', (ARRAY[0, 3, 6])[1 + ((p.id / 20) % 3)::int],
        'cover', (ARRAY['мягкая', 'твёрдая'])[1 + ((p.id / 20) % 2)::int],
        'illustrations', true
    )
    WHEN 14 THEN jsonb_build_object(
        'author', (ARRAY['Волков С.', 'Орлова А.', 'Зайцев Р.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 400 + ((p.id / 20) % 10)::int * 30,
        'cycle', (ARRAY['Звёздный путь', 'Хроники Севера', 'Мир будущего'])[1 + ((p.id / 20) % 3)::int],
        'year', 2015 + ((p.id / 20) % 10)::int,
        'genre', (ARRAY['космоопера', 'киберпанк', 'фэнтези'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 15 THEN jsonb_build_object(
        'color', (ARRAY['black', 'blue', 'grey', 'beige', 'green'])[1 + ((p.id / 20) % 5)::int],
        'size', (ARRAY['S', 'M', 'L', 'XL'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['хлопок', 'шерсть', 'полиэстер', 'лён'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'care', 'машинная стирка 30°'
    )
    WHEN 16 THEN jsonb_build_object(
        'color', (ARRAY['black', 'white', 'pink', 'beige', 'blue'])[1 + ((p.id / 20) % 5)::int],
        'size', (ARRAY['XS', 'S', 'M', 'L'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['хлопок', 'вискоза', 'полиэстер', 'лён'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'care', 'деликатная стирка 30°'
    )
    WHEN 17 THEN jsonb_build_object(
        'color', (ARRAY['black', 'white', 'brown', 'blue'])[1 + ((p.id / 20) % 4)::int],
        'size', 36 + ((p.id / 20) % 12)::int,
        'material', (ARRAY['кожа', 'замша', 'текстиль', 'искусственная кожа'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'heel_cm', round((((p.id / 20) % 6) * 0.5)::numeric, 1)
    )
    WHEN 18 THEN jsonb_build_object(
        'color', (ARRAY['black', 'brown', 'grey', 'red'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['кожа', 'текстиль', 'металл'])[1 + ((p.id / 20) % 3)::int],
        'type', (ARRAY['рюкзак', 'сумка', 'ремень', 'кошелёк'])[1 + ((p.id / 20) % 4)::int],
        'waterproof', ((p.id / 20) % 2 = 0)
    )
    WHEN 19 THEN jsonb_build_object(
        'color', (ARRAY['white', 'black', 'brown', 'grey'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['ЛДСП', 'массив дерева', 'МДФ', 'металл'])[1 + ((p.id / 20) % 4)::int],
        'seats', 1 + ((p.id / 20) % 4)::int,
        'dimensions', jsonb_build_object(
            'width_cm', 60 + ((p.id / 20) % 10)::int * 15,
            'height_cm', 45 + ((p.id / 20) % 12)::int * 10,
            'depth_cm', 40 + ((p.id / 20) % 8)::int * 10
        )
    )
    WHEN 20 THEN jsonb_build_object(
        'material', (ARRAY['стекло', 'керамика', 'нержавеющая сталь'])[1 + ((p.id / 20) % 3)::int],
        'color', (ARRAY['white', 'transparent', 'silver', 'black'])[1 + ((p.id / 20) % 4)::int],
        'volume_ml', 250 + ((p.id / 20) % 12)::int * 250,
        'dishwasher_safe', ((p.id / 20) % 2 = 0),
        'pieces', 1 + ((p.id / 20) % 6)::int
    )
    WHEN 21 THEN jsonb_build_object(
        'color', (ARRAY['white', 'black', 'gold', 'silver'])[1 + ((p.id / 20) % 4)::int],
        'power_w', 5 + ((p.id / 20) % 10)::int * 5,
        'lamp_type', (ARRAY['LED', 'галоген', 'люминесцентная'])[1 + ((p.id / 20) % 3)::int],
        'dimmable', ((p.id / 20) % 3 = 0),
        'voltage_v', 220
    )
    WHEN 22 THEN jsonb_build_object(
        'color', (ARRAY['white', 'beige', 'grey', 'blue', 'green'])[1 + ((p.id / 20) % 5)::int],
        'material', (ARRAY['хлопок', 'лён', 'шерсть', 'синтетика'])[1 + ((p.id / 20) % 4)::int],
        'size', (ARRAY['140x200', '160x200', '180x200', '200x220'])[1 + ((p.id / 20) % 4)::int],
        'density_g_m2', 120 + ((p.id / 20) % 8)::int * 20,
        'washable', true
    )
    WHEN 23 THEN jsonb_build_object(
        'type', (ARRAY['беговая дорожка', 'велотренажёр', 'эллиптический', 'силовой'])[1 + ((p.id / 20) % 4)::int],
        'max_weight_kg', (ARRAY[100, 120, 150])[1 + ((p.id / 20) % 3)::int],
        'weight_kg', 25 + ((p.id / 20) % 10)::int * 5,
        'monitor', ((p.id / 20) % 2 = 0)
    )
    WHEN 24 THEN jsonb_build_object(
        'type', (ARRAY['горный', 'городской', 'шоссейный', 'детский'])[1 + ((p.id / 20) % 4)::int],
        'wheel_size_inch', (ARRAY[20, 24, 26, 27.5, 29])[1 + ((p.id / 20) % 5)::int],
        'speeds', (ARRAY[7, 18, 21, 24])[1 + ((p.id / 20) % 4)::int],
        'frame_material', (ARRAY['алюминий', 'сталь', 'карбон'])[1 + ((p.id / 20) % 3)::int],
        'weight_kg', round((9 + ((p.id / 20) % 8) * 0.7)::numeric, 1)
    )
    WHEN 25 THEN jsonb_build_object(
        'type', (ARRAY['палатка', 'спальник', 'рюкзак', 'коврик'])[1 + ((p.id / 20) % 4)::int],
        'capacity', 1 + ((p.id / 20) % 4)::int,
        'waterproof', ((p.id / 20) % 3 <> 0),
        'weight_kg', round((0.8 + ((p.id / 20) % 10) * 0.35)::numeric, 1),
        'water_resistance_mm', (ARRAY[1500, 3000, 5000])[1 + ((p.id / 20) % 3)::int]
    )
END;

-- ------------------------------------------------------------
-- 6. Остатки и открывающие движения склада.
-- ------------------------------------------------------------
INSERT INTO stock (product_id, quantity, updated_at)
SELECT g,
       (g * 13) % 501,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 30) || ' days')::interval
FROM generate_series(1, 6000) AS g;

INSERT INTO stock_movements (
    product_id, order_id, movement_type, quantity_delta,
    stock_after, created_at, created_by
)
SELECT product_id, NULL, 'opening', quantity,
       quantity, updated_at, current_user
FROM stock;

-- ------------------------------------------------------------
-- 7. Адреса, корзины и позиции корзин.
-- ------------------------------------------------------------
INSERT INTO addresses (user_id, city, street, house, apartment)
SELECT 1 + ((g - 1) % 5000),
       (ARRAY['Москва', 'Санкт-Петербург', 'Казань', 'Екатеринбург',
              'Новосибирск', 'Нижний Новгород', 'Самара', 'Омск',
              'Ростов-на-Дону', 'Краснодар'])[1 + ((g - 1) % 10)],
       (ARRAY['ул. Ленина', 'ул. Мира', 'ул. Гагарина', 'ул. Советская',
              'ул. Пушкина', 'ул. Чехова', 'ул. Горького', 'ул. Садовая'])[1 + ((g - 1) % 8)],
       (1 + (g % 120))::text,
       CASE WHEN g % 8 = 0 THEN NULL ELSE (1 + (g % 200))::text END
FROM generate_series(1, 6000) AS g;

INSERT INTO carts (id, user_id, created_at)
OVERRIDING SYSTEM VALUE
SELECT g,
       g,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 90) || ' days')::interval
FROM generate_series(1, 4000) AS g;

INSERT INTO cart_items (cart_id, product_id, quantity)
SELECT c.id,
       1 + ((c.id * 13 + s.k * 17) % 6000),
       1 + ((c.id + s.k) % 2)
FROM carts AS c
CROSS JOIN generate_series(1, 2) AS s(k)
ON CONFLICT DO NOTHING;

-- ------------------------------------------------------------
-- 8. Заказы: 30 000 строк за год до 2026-12-01.
-- Распределение по 20 позициям: created 2, paid 3, shipped 2,
-- delivered 11, cancelled 2.
-- ------------------------------------------------------------
INSERT INTO orders (id, user_id, status, total_amount, created_at)
OVERRIDING SYSTEM VALUE
SELECT g,
       1 + ((g * 19) % 5000),
       CASE
           WHEN (g - 1) % 20 < 2  THEN 'created'
           WHEN (g - 1) % 20 < 5  THEN 'paid'
           WHEN (g - 1) % 20 < 7  THEN 'shipped'
           WHEN (g - 1) % 20 < 18 THEN 'delivered'
           ELSE 'cancelled'
       END,
       0,
       TIMESTAMPTZ '2026-12-01 00:00:00+03'
           - (((g * 37) % 365) || ' days')::interval
           - (((g * 7) % 24) || ' hours')::interval
FROM generate_series(1, 30000) AS g;

-- 9. Позиции: от 2 до 4 различных товаров в каждом заказе.
-- Statement-триггер пересчитает orders.total_amount после вставки.
INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT raw.order_id,
       raw.product_id,
       raw.quantity,
       round(p.price * (1 - ((raw.order_id + raw.k) % 3) * 0.05), 2)
FROM (
    SELECT o.id AS order_id,
           s.k,
           1 + ((o.id * 11 + s.k * 17) % 6000) AS product_id,
           1 + ((o.id + s.k) % 3) AS quantity
    FROM orders AS o
    CROSS JOIN LATERAL generate_series(1, 2 + (o.id % 3)) AS s(k)
) AS raw
JOIN products AS p ON p.id = raw.product_id
ON CONFLICT DO NOTHING;

-- 10. Платежи по всем неотменённым заказам.
INSERT INTO payments (order_id, amount, status, paid_at)
SELECT o.id,
       o.total_amount,
       CASE
           WHEN o.status IN ('paid', 'shipped', 'delivered') THEN 'paid'
           WHEN o.id % 7 = 0 THEN 'failed'
           ELSE 'pending'
       END,
       CASE
           WHEN o.status IN ('paid', 'shipped', 'delivered')
               THEN o.created_at + interval '1 hour'
           ELSE NULL
       END
FROM orders AS o
WHERE o.status <> 'cancelled';

-- 11. Доставки по всем неотменённым заказам.
INSERT INTO deliveries (
    order_id, address_id, delivery_status, delivery_date
)
SELECT o.id,
       a.id,
       CASE o.status
           WHEN 'delivered' THEN 'delivered'
           WHEN 'shipped'   THEN 'in_transit'
           ELSE 'pending'
       END,
       CASE
           WHEN o.status = 'delivered'
               THEN o.created_at + interval '3 days'
           ELSE NULL
       END
FROM orders AS o
CROSS JOIN LATERAL (
    SELECT ad.id
    FROM addresses AS ad
    WHERE ad.user_id = o.user_id
    ORDER BY ad.id
    LIMIT 1
) AS a
WHERE o.status <> 'cancelled';

-- 12. Отзывы: 8000 уникальных пар покупатель–товар.
-- Statement-триггер пересчитывает products.rating.
INSERT INTO reviews (user_id, product_id, score, comment, created_at)
SELECT 1 + ((g * 23) % 5000),
       1 + ((g * 29) % 6000),
       1 + ((g * 3 + g / 7) % 5),
       CASE WHEN g % 5 = 0 THEN NULL
            ELSE (ARRAY['Отлично', 'Хорошо', 'Нормально', 'Не рекомендую'])[1 + (g % 4)]
                 || ', отзыв №' || g
       END,
       TIMESTAMPTZ '2026-12-01 00:00:00+03' - ((g % 365) || ' days')::interval
FROM generate_series(1, 8000) AS g;

-- 13. Синхронизация последовательностей явно заданных id.
SELECT setval(pg_get_serial_sequence('users', 'id'), (SELECT max(id) FROM users));
SELECT setval(pg_get_serial_sequence('sellers', 'id'), (SELECT max(id) FROM sellers));
SELECT setval(pg_get_serial_sequence('categories', 'id'), (SELECT max(id) FROM categories));
SELECT setval(pg_get_serial_sequence('products', 'id'), (SELECT max(id) FROM products));
SELECT setval(pg_get_serial_sequence('carts', 'id'), (SELECT max(id) FROM carts));
SELECT setval(pg_get_serial_sequence('orders', 'id'), (SELECT max(id) FROM orders));

COMMIT;

REFRESH MATERIALIZED VIEW mv_monthly_sales;
ANALYZE;
