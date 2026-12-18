-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №6
--  JSONB в таблице products: добавление столбца, заполнение
--  характеристик по категориям и запросы к JSONB.
--  База данных: marketplace (PostgreSQL 18)
--
--  Выполнять после lab_1/01_schema.sql и lab_2/01_seed.sql
--  (а также после lab_5/01_schema_functions_triggers.sql,
--  если он уже применялся).
--
--  В pgAdmin: Query Tool -> открыть файл -> Execute (F5).
--  Скрипт идемпотентен: повторный запуск безопасен.
-- ============================================================

SET client_min_messages TO warning;

-- ------------------------------------------------------------
-- 1. Добавление столбца JSONB для характеристик товара.
--    Для разных категорий набор характеристик различается
--    (смартфон, книга, одежда, мебель и т. д.), поэтому
--    хранить их в JSONB удобнее, чем заводить десятки
--    необязательных столбцов.
-- ------------------------------------------------------------
ALTER TABLE products
    ADD COLUMN IF NOT EXISTS attributes JSONB;

COMMENT ON COLUMN products.attributes IS
    'Характеристики товара в JSONB: набор полей зависит от категории';

-- ------------------------------------------------------------
-- 2. Заполнение характеристик для всех 1 200 товаров.
--    Значения детерминированно зависят от id товара, поэтому
--    результаты запросов воспроизводимы.
-- ------------------------------------------------------------
UPDATE products AS p
SET attributes = CASE p.category_id
    -- Электроника
    WHEN 6 THEN jsonb_build_object(          -- Смартфоны
        'color', (ARRAY['black', 'white', 'blue', 'green'])[1 + ((p.id / 20) % 4)::int],
        'memory_gb', (ARRAY[256, 128, 512, 64])[1 + ((p.id / 20) % 4)::int],
        'ram_gb', (ARRAY[4, 6, 8, 12])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', round((5.8 + ((p.id / 20) % 5) * 0.3)::numeric, 1),
        'battery_mah', 3000 + ((p.id / 20) % 7)::int * 500,
        '5g', ((p.id / 20) % 2 = 0)
    )
    WHEN 7 THEN jsonb_build_object(          -- Ноутбуки
        'color', (ARRAY['black', 'silver', 'grey', 'white'])[1 + ((p.id / 20) % 4)::int],
        'ram_gb', (ARRAY[8, 16, 32, 64])[1 + ((p.id / 20) % 4)::int],
        'storage_gb', (ARRAY[256, 512, 1024, 2048])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', round((13.3 + ((p.id / 20) % 5) * 0.7)::numeric, 1),
        'cpu', (ARRAY['Intel Core i5', 'Intel Core i7', 'AMD Ryzen 7', 'Apple M3'])[1 + ((p.id / 20) % 4)::int],
        'os', (ARRAY['Windows 11', 'Linux', 'macOS'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 8 THEN jsonb_build_object(          -- Наушники
        'color', (ARRAY['black', 'white', 'red', 'blue'])[1 + ((p.id / 20) % 4)::int],
        'wireless', ((p.id / 20) % 2 = 0),
        'battery_hours', 10 + ((p.id / 20) % 8)::int * 5,
        'noise_cancellation', ((p.id / 20) % 3 = 0),
        'connector', (ARRAY['USB-C', '3.5 mm', 'Bluetooth'])[1 + ((p.id / 20) % 3)::int]
    )
    WHEN 9 THEN jsonb_build_object(          -- Телевизоры
        'diagonal_inch', (ARRAY[32, 43, 50, 55, 65])[1 + ((p.id / 20) % 5)::int],
        'resolution', (ARRAY['Full HD', '4K UHD', '8K'])[1 + ((p.id / 20) % 3)::int],
        'smart_tv', true,
        'matrix', (ARRAY['LED', 'QLED', 'OLED'])[1 + ((p.id / 20) % 3)::int],
        'refresh_hz', (ARRAY[60, 120])[1 + ((p.id / 20) % 2)::int]
    )
    WHEN 10 THEN jsonb_build_object(         -- Планшеты
        'color', (ARRAY['black', 'silver', 'blue'])[1 + ((p.id / 20) % 3)::int],
        'memory_gb', (ARRAY[64, 128, 256, 512])[1 + ((p.id / 20) % 4)::int],
        'screen_inch', (ARRAY[10.1, 11.0, 12.9])[1 + ((p.id / 20) % 3)::int],
        'cellular', ((p.id / 20) % 2 = 0),
        'os', (ARRAY['Android', 'iPadOS', 'Windows'])[1 + ((p.id / 20) % 3)::int]
    )

    -- Книги
    WHEN 11 THEN jsonb_build_object(         -- Художественная литература
        'author', (ARRAY['Иванов А.', 'Петрова Е.', 'Соколов Д.', 'Морозова Н.'])[1 + ((p.id / 20) % 4)::int],
        'pages', 320 + ((p.id / 20) % 12)::int * 24,
        'cover', (ARRAY['мягкая', 'твёрдая'])[1 + ((p.id / 20) % 2)::int],
        'year', 2018 + ((p.id / 20) % 8)::int,
        'genre', (ARRAY['роман', 'детектив', 'поэзия', 'проза'])[1 + ((p.id / 20) % 4)::int]
    )
    WHEN 12 THEN jsonb_build_object(         -- Учебники
        'author', (ARRAY['Кузнецов В.', 'Смирнова О.', 'Новиков П.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 240 + ((p.id / 20) % 10)::int * 20,
        'subject', (ARRAY['Математика', 'Физика', 'Информатика', 'История', 'Химия'])[1 + ((p.id / 20) % 5)::int],
        'grade', 5 + ((p.id / 20) % 7)::int,
        'year', 2019 + ((p.id / 20) % 7)::int
    )
    WHEN 13 THEN jsonb_build_object(         -- Детские книги
        'author', (ARRAY['Лебедева Т.', 'Козлов И.', 'Попова М.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 48 + ((p.id / 20) % 8)::int * 16,
        'age_min', (ARRAY[0, 3, 6])[1 + ((p.id / 20) % 3)::int],
        'cover', (ARRAY['мягкая', 'твёрдая'])[1 + ((p.id / 20) % 2)::int],
        'illustrations', true
    )
    WHEN 14 THEN jsonb_build_object(         -- Фантастика
        'author', (ARRAY['Волков С.', 'Орлова А.', 'Зайцев Р.'])[1 + ((p.id / 20) % 3)::int],
        'pages', 400 + ((p.id / 20) % 10)::int * 30,
        'cycle', (ARRAY['Звёздный путь', 'Хроники Севера', 'Мир будущего'])[1 + ((p.id / 20) % 3)::int],
        'year', 2015 + ((p.id / 20) % 10)::int,
        'genre', (ARRAY['космоопера', 'киберпанк', 'фэнтези'])[1 + ((p.id / 20) % 3)::int]
    )

    -- Одежда
    WHEN 15 THEN jsonb_build_object(         -- Мужская одежда
        'color', (ARRAY['black', 'blue', 'grey', 'beige', 'green'])[1 + ((p.id / 20) % 5)::int],
        'size', (ARRAY['S', 'M', 'L', 'XL'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['хлопок', 'шерсть', 'полиэстер', 'лён'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'care', 'машинная стирка 30°'
    )
    WHEN 16 THEN jsonb_build_object(         -- Женская одежда
        'color', (ARRAY['black', 'white', 'pink', 'beige', 'blue'])[1 + ((p.id / 20) % 5)::int],
        'size', (ARRAY['XS', 'S', 'M', 'L'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['хлопок', 'вискоза', 'полиэстер', 'лён'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'care', 'деликатная стирка 30°'
    )
    WHEN 17 THEN jsonb_build_object(         -- Обувь
        'color', (ARRAY['black', 'white', 'brown', 'blue'])[1 + ((p.id / 20) % 4)::int],
        'size', 36 + ((p.id / 20) % 12)::int,
        'material', (ARRAY['кожа', 'замша', 'текстиль', 'искусственная кожа'])[1 + ((p.id / 20) % 4)::int],
        'season', (ARRAY['лето', 'демисезон', 'зима'])[1 + ((p.id / 20) % 3)::int],
        'heel_cm', round((((p.id / 20) % 6) * 0.5)::numeric, 1)
    )
    WHEN 18 THEN jsonb_build_object(         -- Аксессуары
        'color', (ARRAY['black', 'brown', 'grey', 'red'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['кожа', 'текстиль', 'металл'])[1 + ((p.id / 20) % 3)::int],
        'type', (ARRAY['рюкзак', 'сумка', 'ремень', 'кошелёк'])[1 + ((p.id / 20) % 4)::int],
        'waterproof', ((p.id / 20) % 2 = 0)
    )

    -- Дом и сад
    WHEN 19 THEN jsonb_build_object(         -- Мебель
        'color', (ARRAY['white', 'black', 'brown', 'grey'])[1 + ((p.id / 20) % 4)::int],
        'material', (ARRAY['ЛДСП', 'массив дерева', 'МДФ', 'металл'])[1 + ((p.id / 20) % 4)::int],
        'seats', 1 + ((p.id / 20) % 4)::int,
        'dimensions', jsonb_build_object(
            'width_cm', 60 + ((p.id / 20) % 10)::int * 15,
            'height_cm', 45 + ((p.id / 20) % 12)::int * 10,
            'depth_cm', 40 + ((p.id / 20) % 8)::int * 10
        )
    )
    WHEN 20 THEN jsonb_build_object(         -- Посуда
        'material', (ARRAY['стекло', 'керамика', 'нержавеющая сталь'])[1 + ((p.id / 20) % 3)::int],
        'color', (ARRAY['white', 'transparent', 'silver', 'black'])[1 + ((p.id / 20) % 4)::int],
        'volume_ml', 250 + ((p.id / 20) % 12)::int * 250,
        'dishwasher_safe', ((p.id / 20) % 2 = 0),
        'pieces', 1 + ((p.id / 20) % 6)::int
    )
    WHEN 21 THEN jsonb_build_object(         -- Освещение
        'color', (ARRAY['white', 'black', 'gold', 'silver'])[1 + ((p.id / 20) % 4)::int],
        'power_w', 5 + ((p.id / 20) % 10)::int * 5,
        'lamp_type', (ARRAY['LED', 'галоген', 'люминесцентная'])[1 + ((p.id / 20) % 3)::int],
        'dimmable', ((p.id / 20) % 3 = 0),
        'voltage_v', 220
    )
    WHEN 22 THEN jsonb_build_object(         -- Текстиль
        'color', (ARRAY['white', 'beige', 'grey', 'blue', 'green'])[1 + ((p.id / 20) % 5)::int],
        'material', (ARRAY['хлопок', 'лён', 'шерсть', 'синтетика'])[1 + ((p.id / 20) % 4)::int],
        'size', (ARRAY['140x200', '160x200', '180x200', '200x220'])[1 + ((p.id / 20) % 4)::int],
        'density_g_m2', 120 + ((p.id / 20) % 8)::int * 20,
        'washable', true
    )

    -- Спорт
    WHEN 23 THEN jsonb_build_object(         -- Тренажёры
        'type', (ARRAY['беговая дорожка', 'велотренажёр', 'эллиптический', 'силовой'])[1 + ((p.id / 20) % 4)::int],
        'max_weight_kg', (ARRAY[100, 120, 150])[1 + ((p.id / 20) % 3)::int],
        'weight_kg', 25 + ((p.id / 20) % 10)::int * 5,
        'monitor', ((p.id / 20) % 2 = 0)
    )
    WHEN 24 THEN jsonb_build_object(         -- Велосипеды
        'type', (ARRAY['горный', 'городской', 'шоссейный', 'детский'])[1 + ((p.id / 20) % 4)::int],
        'wheel_size_inch', (ARRAY[20, 24, 26, 27.5, 29])[1 + ((p.id / 20) % 5)::int],
        'speeds', (ARRAY[7, 18, 21, 24])[1 + ((p.id / 20) % 4)::int],
        'frame_material', (ARRAY['алюминий', 'сталь', 'карбон'])[1 + ((p.id / 20) % 3)::int],
        'weight_kg', round((9 + ((p.id / 20) % 8) * 0.7)::numeric, 1)
    )
    WHEN 25 THEN jsonb_build_object(         -- Туризм
        'type', (ARRAY['палатка', 'спальник', 'рюкзак', 'коврик'])[1 + ((p.id / 20) % 4)::int],
        'capacity', 1 + ((p.id / 20) % 4)::int,
        'waterproof', ((p.id / 20) % 3 <> 0),
        'weight_kg', round((0.8 + ((p.id / 20) % 10) * 0.35)::numeric, 1),
        'water_resistance_mm', (ARRAY[1500, 3000, 5000])[1 + ((p.id / 20) % 3)::int]
    )
    ELSE jsonb_build_object('note', 'нет характеристик для категории')
END;

ANALYZE products;

-- ------------------------------------------------------------
-- 3. Проверка заполнения: по одному примеру из каждой категории.
-- ------------------------------------------------------------
SELECT DISTINCT ON (p.category_id)
       p.category_id,
       c.name AS category,
       p.title AS product_name,
       p.attributes
FROM products AS p
JOIN categories AS c ON c.id = p.category_id
ORDER BY p.category_id, p.id;

-- ------------------------------------------------------------
-- 4. Извлечение полей операторами -> (как JSON) и ->> (как текст).
-- ------------------------------------------------------------
SELECT p.id,
       p.title AS product_name,
       p.attributes -> 'color' AS color_json,
       p.attributes ->> 'color' AS color_text,
       p.attributes ->> 'memory_gb' AS memory_gb
FROM products AS p
WHERE p.category_id = 6
ORDER BY p.id
LIMIT 8;

-- ------------------------------------------------------------
-- 5. Извлечение вложенных полей операторами #> и #>>.
--    У мебели характеристики размеров лежат в объекте dimensions.
-- ------------------------------------------------------------
SELECT p.id,
       p.title AS product_name,
       p.attributes #> '{dimensions}' AS dimensions_json,
       p.attributes #>> '{dimensions,width_cm}' AS width_cm,
       p.attributes #>> '{dimensions,height_cm}' AS height_cm,
       p.attributes #>> '{dimensions,depth_cm}' AS depth_cm
FROM products AS p
WHERE p.category_id = 19
ORDER BY p.id
LIMIT 8;

-- ------------------------------------------------------------
-- 6. Фильтрация по вхождению фрагмента оператором @>.
-- ------------------------------------------------------------
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'color' AS color,
       p.attributes ->> 'memory_gb' AS memory_gb,
       p.price AS price_rub
FROM products AS p
WHERE p.attributes @> '{"color": "black", "memory_gb": 256}'
ORDER BY p.id;

-- ------------------------------------------------------------
-- 7. Проверка наличия ключа оператором ? и фильтр по фрагменту
--    с логическим значением.
-- ------------------------------------------------------------
SELECT p.id,
       p.title AS product_name,
       p.attributes ->> 'battery_mah' AS battery_mah,
       p.attributes ->> '5g' AS is_5g
FROM products AS p
WHERE p.category_id = 6
  AND p.attributes @> '{"5g": true}'
ORDER BY p.id
LIMIT 8;

-- ------------------------------------------------------------
-- 8. Агрегация по значению, извлечённому из JSONB.
-- ------------------------------------------------------------
SELECT p.attributes ->> 'color' AS color,
       COUNT(*) AS products_count
FROM products AS p
WHERE p.attributes ? 'color'
GROUP BY p.attributes ->> 'color'
ORDER BY products_count DESC, color;
