-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №7. ИТОГОВЫЙ ПРОЕКТ
--  Маркетплейс: полная схема БД, ограничения целостности,
--  серверная логика, аналитические представления и индексы.
--
--  СУБД: PostgreSQL 18.6 (требуется PostgreSQL 15+).
--  База данных: marketplace. Схема: public. Кодировка: UTF8.
--
--  Запуск (psql, из корня репозитория):
--    createdb marketplace
--    psql -v ON_ERROR_STOP=1 -d marketplace -f lab_7/01_schema.sql
--
--  Скрипт воссоздаёт объекты своего проекта с нуля и очищает
--  данные прежнего запуска. Не применяйте его к рабочей БД.
--  После схемы выполните 02_seed.sql, затем 03_analytics.sql.
-- ============================================================

SET client_min_messages TO warning;
SET TIME ZONE 'Europe/Moscow';

BEGIN;

-- ------------------------------------------------------------
-- 0. Чистое развёртывание объектов итогового проекта.
-- ------------------------------------------------------------
DROP TABLE IF EXISTS stock_movements, order_status_history,
    product_price_audit, reviews, deliveries, payments, order_items,
    orders, cart_items, carts, stock, products, categories,
    addresses, sellers, users CASCADE;

DROP FUNCTION IF EXISTS seller_revenue(BIGINT, DATE, DATE) CASCADE;
DROP FUNCTION IF EXISTS place_order(BIGINT, BIGINT, INT) CASCADE;
DROP FUNCTION IF EXISTS log_product_price_change() CASCADE;
DROP FUNCTION IF EXISTS refresh_product_rating() CASCADE;
DROP FUNCTION IF EXISTS check_category_parent() CASCADE;
DROP FUNCTION IF EXISTS order_items_recalc_after_insert() CASCADE;
DROP FUNCTION IF EXISTS order_items_recalc_after_update() CASCADE;
DROP FUNCTION IF EXISTS order_items_recalc_after_delete() CASCADE;
DROP FUNCTION IF EXISTS log_order_status() CASCADE;
DROP FUNCTION IF EXISTS validate_order_status_transition() CASCADE;
DROP FUNCTION IF EXISTS checkout_cart(BIGINT, BIGINT, BIGINT) CASCADE;
DROP FUNCTION IF EXISTS pay_order(BIGINT) CASCADE;
DROP FUNCTION IF EXISTS ship_order(BIGINT) CASCADE;
DROP FUNCTION IF EXISTS deliver_order(BIGINT) CASCADE;
DROP FUNCTION IF EXISTS cancel_order(BIGINT) CASCADE;

-- ============================================================
-- 1. РЕЛЯЦИОННАЯ СХЕМА (3НФ)
-- ============================================================

-- Учётные записи. Роль не выводится из других таблиц и хранится
-- только в users; магазин связан с владельцем отношением 1:1.
CREATE TABLE users (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name  VARCHAR(255) NOT NULL,
    email      VARCHAR(255) NOT NULL,
    phone      VARCHAR(20),
    role       VARCHAR(20)  NOT NULL DEFAULT 'customer',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT users_email_uq UNIQUE (email),
    CONSTRAINT users_email_ck CHECK (
        email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
    ),
    CONSTRAINT users_full_name_ck CHECK (btrim(full_name) <> ''),
    CONSTRAINT users_role_ck CHECK (role IN ('customer', 'seller', 'admin'))
);

CREATE TABLE sellers (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL,
    store_name  VARCHAR(255) NOT NULL,
    description TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT sellers_user_uq UNIQUE (user_id),
    CONSTRAINT sellers_name_uq UNIQUE (store_name),
    CONSTRAINT sellers_name_ck CHECK (btrim(store_name) <> ''),
    CONSTRAINT sellers_user_fk FOREIGN KEY (user_id)
        REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE addresses (
    id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id   BIGINT NOT NULL,
    city      VARCHAR(100) NOT NULL,
    street    VARCHAR(255) NOT NULL,
    house     VARCHAR(50)  NOT NULL,
    apartment VARCHAR(50),
    CONSTRAINT addresses_user_fk FOREIGN KEY (user_id)
        REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT addresses_city_ck CHECK (btrim(city) <> ''),
    CONSTRAINT addresses_street_ck CHECK (btrim(street) <> '')
);

-- Иерархический справочник. Циклы запрещает триггер ниже.
CREATE TABLE categories (
    id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id BIGINT,
    name      VARCHAR(255) NOT NULL,
    CONSTRAINT categories_name_uq UNIQUE (name),
    CONSTRAINT categories_name_ck CHECK (btrim(name) <> ''),
    CONSTRAINT categories_not_self_ck CHECK (parent_id IS NULL OR parent_id <> id),
    CONSTRAINT categories_parent_fk FOREIGN KEY (parent_id)
        REFERENCES categories(id) ON DELETE RESTRICT
);

-- attributes — слабоструктурированные характеристики по категориям.
-- rating — кэш среднего балла, которым управляет триггер отзывов.
CREATE TABLE products (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seller_id   BIGINT NOT NULL,
    category_id BIGINT NOT NULL,
    title       VARCHAR(255) NOT NULL,
    description TEXT,
    price       NUMERIC(12, 2) NOT NULL,
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    attributes  JSONB   NOT NULL DEFAULT '{}'::jsonb,
    rating      NUMERIC(3, 2) NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT products_seller_fk FOREIGN KEY (seller_id)
        REFERENCES sellers(id) ON DELETE RESTRICT,
    CONSTRAINT products_category_fk FOREIGN KEY (category_id)
        REFERENCES categories(id) ON DELETE RESTRICT,
    CONSTRAINT products_price_ck CHECK (price > 0),
    CONSTRAINT products_title_ck CHECK (btrim(title) <> ''),
    CONSTRAINT products_rating_ck CHECK (rating BETWEEN 0 AND 5),
    CONSTRAINT products_attributes_object_ck
        CHECK (jsonb_typeof(attributes) = 'object')
);

CREATE TABLE stock (
    product_id BIGINT PRIMARY KEY,
    quantity   INTEGER NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT stock_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE CASCADE,
    CONSTRAINT stock_quantity_ck CHECK (quantity >= 0)
);

-- Одна корзина на пользователя; позиции корзины — таблица связи N:M.
CREATE TABLE carts (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT carts_user_uq UNIQUE (user_id),
    CONSTRAINT carts_user_fk FOREIGN KEY (user_id)
        REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE cart_items (
    cart_id    BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    quantity   INTEGER NOT NULL,
    PRIMARY KEY (cart_id, product_id),
    CONSTRAINT cart_items_cart_fk FOREIGN KEY (cart_id)
        REFERENCES carts(id) ON DELETE CASCADE,
    CONSTRAINT cart_items_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE CASCADE,
    CONSTRAINT cart_items_quantity_ck CHECK (quantity > 0)
);

-- total_amount — кэш суммы позиций; его поддерживают statement-
-- триггеры таблицы order_items для INSERT, UPDATE и DELETE.
CREATE TABLE orders (
    id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id      BIGINT NOT NULL,
    status       VARCHAR(20) NOT NULL DEFAULT 'created',
    total_amount NUMERIC(14, 2) NOT NULL DEFAULT 0,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT orders_user_fk FOREIGN KEY (user_id)
        REFERENCES users(id) ON DELETE RESTRICT,
    CONSTRAINT orders_status_ck CHECK (
        status IN ('created', 'paid', 'shipped', 'delivered', 'cancelled')
    ),
    CONSTRAINT orders_total_ck CHECK (total_amount >= 0)
);

-- Цена фиксируется в unit_price и не зависит от будущих правок товара.
CREATE TABLE order_items (
    order_id   BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    quantity   INTEGER NOT NULL,
    unit_price NUMERIC(12, 2) NOT NULL,
    PRIMARY KEY (order_id, product_id),
    CONSTRAINT order_items_order_fk FOREIGN KEY (order_id)
        REFERENCES orders(id) ON DELETE CASCADE,
    CONSTRAINT order_items_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE RESTRICT,
    CONSTRAINT order_items_quantity_ck CHECK (quantity > 0),
    CONSTRAINT order_items_price_ck CHECK (unit_price > 0)
);

CREATE TABLE payments (
    id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL,
    amount   NUMERIC(14, 2) NOT NULL,
    status   VARCHAR(20) NOT NULL DEFAULT 'pending',
    paid_at  TIMESTAMPTZ,
    CONSTRAINT payments_order_uq UNIQUE (order_id),
    CONSTRAINT payments_order_fk FOREIGN KEY (order_id)
        REFERENCES orders(id) ON DELETE CASCADE,
    CONSTRAINT payments_amount_ck CHECK (amount > 0),
    CONSTRAINT payments_status_ck CHECK (
        status IN ('pending', 'paid', 'failed', 'refunded')
    ),
    CONSTRAINT payments_paid_at_ck CHECK (
        (status IN ('paid', 'refunded') AND paid_at IS NOT NULL)
        OR (status IN ('pending', 'failed') AND paid_at IS NULL)
    )
);

CREATE TABLE deliveries (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id        BIGINT NOT NULL,
    address_id      BIGINT NOT NULL,
    delivery_status VARCHAR(20) NOT NULL DEFAULT 'pending',
    delivery_date   TIMESTAMPTZ,
    CONSTRAINT deliveries_order_uq UNIQUE (order_id),
    CONSTRAINT deliveries_order_fk FOREIGN KEY (order_id)
        REFERENCES orders(id) ON DELETE CASCADE,
    CONSTRAINT deliveries_address_fk FOREIGN KEY (address_id)
        REFERENCES addresses(id) ON DELETE RESTRICT,
    CONSTRAINT deliveries_status_ck CHECK (
        delivery_status IN ('pending', 'in_transit', 'delivered', 'returned')
    ),
    CONSTRAINT deliveries_date_ck CHECK (
        (delivery_status = 'delivered' AND delivery_date IS NOT NULL)
        OR (delivery_status <> 'delivered' AND delivery_date IS NULL)
    )
);

CREATE TABLE reviews (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    score      INTEGER NOT NULL,
    comment    TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT reviews_user_product_uq UNIQUE (user_id, product_id),
    CONSTRAINT reviews_user_fk FOREIGN KEY (user_id)
        REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT reviews_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE CASCADE,
    CONSTRAINT reviews_score_ck CHECK (score BETWEEN 1 AND 5),
    CONSTRAINT reviews_comment_ck CHECK (comment IS NULL OR btrim(comment) <> '')
);

-- Журнал изменения цен: заполняется только триггером.
CREATE TABLE product_price_audit (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id BIGINT NOT NULL,
    old_price  NUMERIC(12, 2) NOT NULL,
    new_price  NUMERIC(12, 2) NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    changed_by TEXT NOT NULL DEFAULT current_user,
    CONSTRAINT price_audit_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE CASCADE,
    CONSTRAINT price_audit_prices_ck CHECK (old_price > 0 AND new_price > 0),
    CONSTRAINT price_audit_changed_ck CHECK (old_price <> new_price)
);

-- История статусов заказа: начальная строка (old_status IS NULL)
-- и каждая допустимая смена статуса.
CREATE TABLE order_status_history (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id   BIGINT NOT NULL,
    old_status VARCHAR(20),
    new_status VARCHAR(20) NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    changed_by TEXT NOT NULL DEFAULT current_user,
    CONSTRAINT order_history_order_fk FOREIGN KEY (order_id)
        REFERENCES orders(id) ON DELETE CASCADE,
    CONSTRAINT order_history_old_ck CHECK (
        old_status IS NULL OR old_status IN ('created', 'paid', 'shipped', 'delivered', 'cancelled')
    ),
    CONSTRAINT order_history_new_ck CHECK (
        new_status IN ('created', 'paid', 'shipped', 'delivered', 'cancelled')
    ),
    CONSTRAINT order_history_change_ck CHECK (
        old_status IS NULL OR old_status <> new_status
    )
);

-- Складской журнал: открывающий остаток, списание при оформлении
-- и возврат при отмене. Пишется функциями, а не триггером stock.
CREATE TABLE stock_movements (
    id             BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id     BIGINT NOT NULL,
    order_id       BIGINT,
    movement_type  VARCHAR(20) NOT NULL,
    quantity_delta INTEGER NOT NULL,
    stock_after    INTEGER NOT NULL,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_by     TEXT NOT NULL DEFAULT current_user,
    CONSTRAINT stock_movements_product_fk FOREIGN KEY (product_id)
        REFERENCES products(id) ON DELETE CASCADE,
    CONSTRAINT stock_movements_order_fk FOREIGN KEY (order_id)
        REFERENCES orders(id) ON DELETE SET NULL,
    CONSTRAINT stock_movements_type_ck CHECK (
        movement_type IN ('opening', 'sale', 'cancellation', 'adjustment')
    ),
    CONSTRAINT stock_movements_stock_after_ck CHECK (stock_after >= 0),
    CONSTRAINT stock_movements_sign_ck CHECK (
        (movement_type = 'opening' AND quantity_delta >= 0)
        OR (movement_type = 'sale' AND quantity_delta < 0)
        OR (movement_type = 'cancellation' AND quantity_delta > 0)
        OR (movement_type = 'adjustment' AND quantity_delta <> 0)
    )
);

-- ============================================================
-- 2. ТРИГГЕРЫ ЦЕЛОСТНОСТИ И АУДИТА
-- ============================================================

-- 2.1. Дерево категорий: запрет циклов при смене родителя.
CREATE FUNCTION check_category_parent()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.parent_id IS NULL THEN
        RETURN NEW;
    END IF;

    IF NEW.parent_id = NEW.id THEN
        RAISE EXCEPTION 'Категория % не может быть родителем самой себе', NEW.id;
    END IF;

    IF TG_OP = 'UPDATE' AND EXISTS (
        WITH RECURSIVE subtree AS (
            SELECT c.id
            FROM categories AS c
            WHERE c.id = NEW.id
            UNION ALL
            SELECT c.id
            FROM categories AS c
            JOIN subtree AS s ON c.parent_id = s.id
        )
        SELECT 1
        FROM subtree
        WHERE id = NEW.parent_id
    ) THEN
        RAISE EXCEPTION
            'Нельзя назначить родителем категории % её потомка %',
            NEW.id, NEW.parent_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_categories_no_cycles
BEFORE INSERT OR UPDATE OF parent_id ON categories
FOR EACH ROW
EXECUTE FUNCTION check_category_parent();

-- 2.2. Аудит изменения цены товара.
CREATE FUNCTION log_product_price_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO product_price_audit (product_id, old_price, new_price)
    VALUES (OLD.id, OLD.price, NEW.price);
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_product_price_audit
AFTER UPDATE OF price ON products
FOR EACH ROW
WHEN (OLD.price IS DISTINCT FROM NEW.price)
EXECUTE FUNCTION log_product_price_change();

-- 2.3. Кэш суммы заказа. Statement-триггеры с transition tables
-- пересчитывают каждый затронутый заказ один раз на SQL-команду,
-- а не по одному разу на строку (важно для массовой загрузки).
CREATE FUNCTION order_items_recalc_after_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE orders AS o
    SET total_amount = COALESCE((
        SELECT SUM(oi.quantity * oi.unit_price)
        FROM order_items AS oi
        WHERE oi.order_id = o.id
    ), 0)
    WHERE o.id IN (SELECT order_id FROM new_rows);
    RETURN NULL;
END;
$$;

CREATE FUNCTION order_items_recalc_after_update()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE orders AS o
    SET total_amount = COALESCE((
        SELECT SUM(oi.quantity * oi.unit_price)
        FROM order_items AS oi
        WHERE oi.order_id = o.id
    ), 0)
    WHERE o.id IN (
        SELECT order_id FROM old_rows
        UNION
        SELECT order_id FROM new_rows
    );
    RETURN NULL;
END;
$$;

CREATE FUNCTION order_items_recalc_after_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE orders AS o
    SET total_amount = COALESCE((
        SELECT SUM(oi.quantity * oi.unit_price)
        FROM order_items AS oi
        WHERE oi.order_id = o.id
    ), 0)
    WHERE o.id IN (SELECT order_id FROM old_rows);
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_order_items_total_ins
AFTER INSERT ON order_items
REFERENCING NEW TABLE AS new_rows
FOR EACH STATEMENT
EXECUTE FUNCTION order_items_recalc_after_insert();

CREATE TRIGGER trg_order_items_total_upd
AFTER UPDATE ON order_items
REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows
FOR EACH STATEMENT
EXECUTE FUNCTION order_items_recalc_after_update();

CREATE TRIGGER trg_order_items_total_del
AFTER DELETE ON order_items
REFERENCING OLD TABLE AS old_rows
FOR EACH STATEMENT
EXECUTE FUNCTION order_items_recalc_after_delete();

-- 2.4. Кэш среднего рейтинга товара. Три statement-триггера
-- обновляют только товары, затронутые отзывами.
CREATE FUNCTION refresh_product_rating()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        UPDATE products AS p
        SET rating = COALESCE((
            SELECT ROUND(AVG(r.score)::numeric, 2)
            FROM reviews AS r
            WHERE r.product_id = p.id
        ), 0)
        WHERE p.id IN (SELECT product_id FROM new_rows);
    ELSIF TG_OP = 'DELETE' THEN
        UPDATE products AS p
        SET rating = COALESCE((
            SELECT ROUND(AVG(r.score)::numeric, 2)
            FROM reviews AS r
            WHERE r.product_id = p.id
        ), 0)
        WHERE p.id IN (SELECT product_id FROM old_rows);
    ELSE
        UPDATE products AS p
        SET rating = COALESCE((
            SELECT ROUND(AVG(r.score)::numeric, 2)
            FROM reviews AS r
            WHERE r.product_id = p.id
        ), 0)
        WHERE p.id IN (
            SELECT product_id FROM old_rows
            UNION
            SELECT product_id FROM new_rows
        );
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_refresh_product_rating_ins
AFTER INSERT ON reviews
REFERENCING NEW TABLE AS new_rows
FOR EACH STATEMENT
EXECUTE FUNCTION refresh_product_rating();

CREATE TRIGGER trg_refresh_product_rating_upd
AFTER UPDATE ON reviews
REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows
FOR EACH STATEMENT
EXECUTE FUNCTION refresh_product_rating();

CREATE TRIGGER trg_refresh_product_rating_del
AFTER DELETE ON reviews
REFERENCING OLD TABLE AS old_rows
FOR EACH STATEMENT
EXECUTE FUNCTION refresh_product_rating();

-- 2.5. Конечный автомат статусов заказа.
-- created -> paid | cancelled; paid -> shipped | cancelled;
-- shipped -> delivered; delivered и cancelled — конечные.
CREATE FUNCTION validate_order_status_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;

    IF NOT (
        (OLD.status = 'created' AND NEW.status IN ('paid', 'cancelled'))
        OR (OLD.status = 'paid' AND NEW.status IN ('shipped', 'cancelled'))
        OR (OLD.status = 'shipped' AND NEW.status = 'delivered')
    ) THEN
        RAISE EXCEPTION
            'Недопустимый переход статуса заказа %: % -> %',
            NEW.id, OLD.status, NEW.status
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_orders_validate_status
BEFORE UPDATE OF status ON orders
FOR EACH ROW
EXECUTE FUNCTION validate_order_status_transition();

CREATE FUNCTION log_order_status()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.status IS NOT DISTINCT FROM NEW.status THEN
        RETURN NULL;
    END IF;

    INSERT INTO order_status_history (order_id, old_status, new_status)
    VALUES (
        NEW.id,
        CASE WHEN TG_OP = 'UPDATE' THEN OLD.status ELSE NULL END,
        NEW.status
    );
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_orders_status_history
AFTER INSERT OR UPDATE OF status ON orders
FOR EACH ROW
EXECUTE FUNCTION log_order_status();

-- ============================================================
-- 3. ТРАНЗАКЦИОННАЯ СЕРВЕРНАЯ ЛОГИКА (PL/pgSQL)
-- ============================================================

-- 3.1. Атомарное оформление всей корзины.
-- Блокировки: корзина -> строки остатков в порядке product_id.
-- Единый порядок блокировок снижает риск взаимных блокировок.
CREATE FUNCTION checkout_cart(
    p_user_id    BIGINT,
    p_cart_id    BIGINT,
    p_address_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_id      BIGINT;
    v_item          RECORD;
    v_items_count   INTEGER;
    v_price         NUMERIC(12, 2);
    v_is_active     BOOLEAN;
    v_stock_qty     INTEGER;
    v_stock_after   INTEGER;
    v_total         NUMERIC(14, 2) := 0;
BEGIN
    IF p_user_id IS NULL OR p_cart_id IS NULL OR p_address_id IS NULL THEN
        RAISE EXCEPTION 'Покупатель, корзина и адрес обязательны';
    END IF;

    -- Сериализует параллельные попытки оформить одну корзину.
    PERFORM 1
    FROM carts
    WHERE id = p_cart_id AND user_id = p_user_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Корзина % не принадлежит пользователю %',
            p_cart_id, p_user_id;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM addresses
        WHERE id = p_address_id AND user_id = p_user_id
    ) THEN
        RAISE EXCEPTION 'Адрес % не найден у пользователя %',
            p_address_id, p_user_id;
    END IF;

    SELECT COUNT(*)
    INTO v_items_count
    FROM cart_items
    WHERE cart_id = p_cart_id;
    IF v_items_count = 0 THEN
        RAISE EXCEPTION 'Корзина % пуста', p_cart_id;
    END IF;

    INSERT INTO orders (user_id, status, total_amount)
    VALUES (p_user_id, 'created', 0)
    RETURNING id INTO v_order_id;

    FOR v_item IN
        SELECT ci.product_id, ci.quantity
        FROM cart_items AS ci
        WHERE ci.cart_id = p_cart_id
        ORDER BY ci.product_id
    LOOP
        SELECT p.price, p.is_active, s.quantity
        INTO v_price, v_is_active, v_stock_qty
        FROM products AS p
        JOIN stock AS s ON s.product_id = p.id
        WHERE p.id = v_item.product_id
        FOR UPDATE OF p, s;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Товар % не найден или для него нет остатка',
                v_item.product_id;
        END IF;
        IF NOT v_is_active THEN
            RAISE EXCEPTION 'Товар % снят с продажи', v_item.product_id;
        END IF;
        IF v_stock_qty < v_item.quantity THEN
            RAISE EXCEPTION
                'Недостаточно товара %: запрошено %, доступно %',
                v_item.product_id, v_item.quantity, v_stock_qty;
        END IF;

        INSERT INTO order_items (order_id, product_id, quantity, unit_price)
        VALUES (v_order_id, v_item.product_id, v_item.quantity, v_price);

        v_total := v_total + v_price * v_item.quantity;
        v_stock_after := v_stock_qty - v_item.quantity;

        UPDATE stock
        SET quantity = v_stock_after,
            updated_at = now()
        WHERE product_id = v_item.product_id;

        INSERT INTO stock_movements (
            product_id, order_id, movement_type, quantity_delta, stock_after
        )
        VALUES (
            v_item.product_id, v_order_id, 'sale',
            -v_item.quantity, v_stock_after
        );
    END LOOP;

    -- Триггер порядка уже записал v_total в orders.total_amount.
    INSERT INTO payments (order_id, amount, status)
    VALUES (v_order_id, v_total, 'pending');

    INSERT INTO deliveries (order_id, address_id, delivery_status)
    VALUES (v_order_id, p_address_id, 'pending');

    DELETE FROM cart_items
    WHERE cart_id = p_cart_id;

    RETURN v_order_id;
END;
$$;

-- 3.2. Подтверждение оплаты: created -> paid.
CREATE FUNCTION pay_order(p_order_id BIGINT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_status   VARCHAR(20);
    v_order_total    NUMERIC(14, 2);
    v_payment_status VARCHAR(20);
    v_payment_amount NUMERIC(14, 2);
BEGIN
    SELECT status, total_amount
    INTO v_order_status, v_order_total
    FROM orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заказ % не найден', p_order_id;
    END IF;
    IF v_order_status <> 'created' THEN
        RAISE EXCEPTION
            'Оплата возможна только для created; заказ % в статусе %',
            p_order_id, v_order_status;
    END IF;

    SELECT status, amount
    INTO v_payment_status, v_payment_amount
    FROM payments
    WHERE order_id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'У заказа % нет записи о платеже', p_order_id;
    END IF;
    IF v_payment_status NOT IN ('pending', 'failed') THEN
        RAISE EXCEPTION 'Платёж заказа % нельзя оплатить из статуса %',
            p_order_id, v_payment_status;
    END IF;
    IF v_payment_amount <> v_order_total OR v_payment_amount <= 0 THEN
        RAISE EXCEPTION
            'Сумма платежа % не совпадает с суммой заказа %',
            v_payment_amount, v_order_total;
    END IF;

    UPDATE payments
    SET status = 'paid', paid_at = now()
    WHERE order_id = p_order_id;

    UPDATE orders
    SET status = 'paid'
    WHERE id = p_order_id;
END;
$$;

-- 3.3. Передача в доставку: paid -> shipped.
CREATE FUNCTION ship_order(p_order_id BIGINT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_status VARCHAR(20);
BEGIN
    SELECT status
    INTO v_status
    FROM orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заказ % не найден', p_order_id;
    END IF;
    IF v_status <> 'paid' THEN
        RAISE EXCEPTION
            'Отправить можно только оплаченный заказ; заказ % в статусе %',
            p_order_id, v_status;
    END IF;

    UPDATE deliveries
    SET delivery_status = 'in_transit'
    WHERE order_id = p_order_id
      AND delivery_status = 'pending';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Для заказа % нет ожидающей доставки', p_order_id;
    END IF;

    UPDATE orders
    SET status = 'shipped'
    WHERE id = p_order_id;
END;
$$;

-- 3.4. Получение заказа: shipped -> delivered.
CREATE FUNCTION deliver_order(p_order_id BIGINT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_status VARCHAR(20);
BEGIN
    SELECT status
    INTO v_status
    FROM orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заказ % не найден', p_order_id;
    END IF;
    IF v_status <> 'shipped' THEN
        RAISE EXCEPTION
            'Доставить можно только отправленный заказ; заказ % в статусе %',
            p_order_id, v_status;
    END IF;

    UPDATE deliveries
    SET delivery_status = 'delivered',
        delivery_date = now()
    WHERE order_id = p_order_id
      AND delivery_status = 'in_transit';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Для заказа % нет доставки в пути', p_order_id;
    END IF;

    UPDATE orders
    SET status = 'delivered'
    WHERE id = p_order_id;
END;
$$;

-- 3.5. Отмена и возврат остатков: created|paid -> cancelled.
-- Повторная отмена запрещена статусом, поэтому остаток не
-- начисляется дважды. Строки stock блокируются по product_id.
CREATE FUNCTION cancel_order(p_order_id BIGINT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_status      VARCHAR(20);
    v_item        RECORD;
    v_stock_after INTEGER;
BEGIN
    SELECT status
    INTO v_status
    FROM orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заказ % не найден', p_order_id;
    END IF;
    IF v_status NOT IN ('created', 'paid') THEN
        RAISE EXCEPTION 'Заказ % нельзя отменить из статуса %',
            p_order_id, v_status;
    END IF;

    FOR v_item IN
        SELECT oi.product_id, oi.quantity
        FROM order_items AS oi
        WHERE oi.order_id = p_order_id
        ORDER BY oi.product_id
    LOOP
        UPDATE stock
        SET quantity = quantity + v_item.quantity,
            updated_at = now()
        WHERE product_id = v_item.product_id
        RETURNING quantity INTO v_stock_after;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Для товара % отсутствует строка остатка',
                v_item.product_id;
        END IF;

        INSERT INTO stock_movements (
            product_id, order_id, movement_type, quantity_delta, stock_after
        )
        VALUES (
            v_item.product_id, p_order_id, 'cancellation',
            v_item.quantity, v_stock_after
        );
    END LOOP;

    IF v_status = 'paid' THEN
        UPDATE payments
        SET status = 'refunded'
        WHERE order_id = p_order_id
          AND status = 'paid';
        IF NOT FOUND THEN
            RAISE EXCEPTION 'У оплаченного заказа % нет платежа paid',
                p_order_id;
        END IF;
    ELSE
        UPDATE payments
        SET status = 'failed'
        WHERE order_id = p_order_id
          AND status IN ('pending', 'failed');
    END IF;

    UPDATE deliveries
    SET delivery_status = 'returned'
    WHERE order_id = p_order_id
      AND delivery_status IN ('pending', 'in_transit');

    UPDATE orders
    SET status = 'cancelled'
    WHERE id = p_order_id;
END;
$$;

-- 3.6. Выручка продавца за включительный период дат.
-- Признаётся только выручка оплаченных, отправленных и доставленных
-- заказов; created и cancelled не входят. Границы периода напрямую
-- сравниваются с created_at, чтобы использовать индекс по дате.
CREATE FUNCTION seller_revenue(
    p_seller_id BIGINT,
    p_from      DATE,
    p_to        DATE
)
RETURNS NUMERIC(16, 2)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_revenue NUMERIC(16, 2);
BEGIN
    IF p_seller_id IS NULL OR p_from IS NULL OR p_to IS NULL THEN
        RAISE EXCEPTION 'Продавец и границы периода обязательны';
    END IF;
    IF p_to < p_from THEN
        RAISE EXCEPTION 'Дата окончания % раньше даты начала %', p_to, p_from;
    END IF;

    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0)::numeric(16, 2)
    INTO v_revenue
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE p.seller_id = p_seller_id
      AND o.status IN ('paid', 'shipped', 'delivered')
      AND o.created_at >= (p_from::timestamp AT TIME ZONE 'Europe/Moscow')
      AND o.created_at < ((p_to + 1)::timestamp AT TIME ZONE 'Europe/Moscow');

    RETURN v_revenue;
END;
$$;

-- ============================================================
-- 4. АНАЛИТИЧЕСКИЕ ПРЕДСТАВЛЕНИЯ
-- ============================================================

-- Витрина каталога: товар, категория, корневая категория, магазин,
-- остаток, рейтинг и JSONB-характеристики.
CREATE VIEW v_product_catalog AS
SELECT p.id AS product_id,
       p.title AS product_name,
       c.id AS category_id,
       c.name AS category,
       COALESCE(parent.name, c.name) AS root_category,
       s.id AS seller_id,
       s.store_name AS seller,
       p.price AS price_rub,
       p.rating,
       p.is_active,
       COALESCE(st.quantity, 0) AS stock_quantity,
       p.attributes
FROM products AS p
JOIN categories AS c ON c.id = p.category_id
LEFT JOIN categories AS parent ON parent.id = c.parent_id
JOIN sellers AS s ON s.id = p.seller_id
LEFT JOIN stock AS st ON st.product_id = p.id;

-- Продажи по календарным дням (московское время).
CREATE VIEW v_daily_sales AS
SELECT (o.created_at AT TIME ZONE 'Europe/Moscow')::date AS sales_day,
       COUNT(DISTINCT o.id) AS orders_count,
       SUM(oi.quantity) AS units_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue,
       ROUND(
           SUM(oi.quantity * oi.unit_price) / NULLIF(COUNT(DISTINCT o.id), 0),
           2
       ) AS avg_order_value
FROM orders AS o
JOIN order_items AS oi ON oi.order_id = o.id
WHERE o.status IN ('paid', 'shipped', 'delivered')
GROUP BY (o.created_at AT TIME ZONE 'Europe/Moscow')::date;

-- Выручка подкатегорий и её доля в признанной выручке площадки.
CREATE VIEW v_category_sales AS
WITH category_stats AS (
    SELECT c.id AS category_id,
           c.name AS category,
           COALESCE(parent.name, c.name) AS root_category,
           COUNT(DISTINCT o.id) AS orders_count,
           SUM(oi.quantity) AS units_sold,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM categories AS c
    JOIN products AS p ON p.category_id = c.id
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    LEFT JOIN categories AS parent ON parent.id = c.parent_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY c.id, c.name, parent.name
)
SELECT category_id,
       category,
       root_category,
       orders_count,
       units_sold,
       ROUND(revenue, 2) AS revenue,
       ROUND(
           100 * revenue / NULLIF(SUM(revenue) OVER (), 0),
           2
       ) AS share_percent
FROM category_stats;

-- KPI продавцов. Продажи и отзывы агрегируются в разных CTE,
-- чтобы соединение не размножало суммы.
CREATE VIEW v_seller_performance AS
WITH recognized_sales AS (
    SELECT p.seller_id,
           COUNT(DISTINCT o.id) AS orders_count,
           SUM(oi.quantity) AS units_sold,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE o.status IN ('paid', 'shipped', 'delivered')
    GROUP BY p.seller_id
),
product_stats AS (
    SELECT p.seller_id,
           COUNT(*) AS products_count,
           COUNT(*) FILTER (WHERE p.is_active) AS active_products_count
    FROM products AS p
    GROUP BY p.seller_id
),
review_stats AS (
    SELECT p.seller_id,
           ROUND(AVG(r.score)::numeric, 2) AS avg_review_score
    FROM reviews AS r
    JOIN products AS p ON p.id = r.product_id
    GROUP BY p.seller_id
)
SELECT s.id AS seller_id,
       s.store_name AS seller,
       COALESCE(ss.orders_count, 0)::bigint AS recognized_orders,
       COALESCE(ss.units_sold, 0)::bigint AS units_sold,
       COALESCE(ss.revenue, 0)::numeric(16, 2) AS revenue,
       ROUND(
           COALESCE(ss.revenue, 0) / NULLIF(ss.orders_count, 0),
           2
       ) AS avg_order_value,
       COALESCE(ps.products_count, 0)::bigint AS products_count,
       COALESCE(ps.active_products_count, 0)::bigint AS active_products_count,
       rv.avg_review_score
FROM sellers AS s
LEFT JOIN recognized_sales AS ss ON ss.seller_id = s.id
LEFT JOIN product_stats AS ps ON ps.seller_id = s.id
LEFT JOIN review_stats AS rv ON rv.seller_id = s.id;

-- Материализованный срез для дашборда: обновляется REFRESH.
CREATE MATERIALIZED VIEW mv_monthly_sales AS
SELECT date_trunc('month', o.created_at AT TIME ZONE 'Europe/Moscow')::date
           AS month_start,
       COUNT(DISTINCT o.id) AS orders_count,
       SUM(oi.quantity) AS units_sold,
       ROUND(SUM(oi.quantity * oi.unit_price), 2) AS revenue
FROM orders AS o
JOIN order_items AS oi ON oi.order_id = o.id
WHERE o.status IN ('paid', 'shipped', 'delivered')
GROUP BY date_trunc('month', o.created_at AT TIME ZONE 'Europe/Moscow')::date
WITH DATA;

CREATE UNIQUE INDEX mv_monthly_sales_month_uidx
    ON mv_monthly_sales (month_start);

-- ============================================================
-- 5. ФИЗИЧЕСКАЯ ОПТИМИЗАЦИЯ: ИНДЕКСЫ ПОД КЛЮЧЕВЫЕ ЗАПРОСЫ
-- ============================================================

-- Инфраструктурный индекс для внешнего ключа и агрегата рейтинга:
-- statement-триггер отзывов ищет строки reviews по product_id.
CREATE INDEX idx_reviews_product
    ON reviews (product_id)
    INCLUDE (score);

-- Ниже — четыре индекса, эффективность которых подтверждена
-- сравнением EXPLAIN (ANALYZE, BUFFERS) в 05_performance.sql.

-- Q2: топ-N активных товаров категории по убыванию цены.
CREATE INDEX idx_products_category_price
    ON products (category_id, price DESC, id)
    WHERE is_active;

-- Q1: поиск по фрагменту JSONB оператором @> и ключам.
CREATE INDEX idx_products_attributes_gin
    ON products USING GIN (attributes);

-- Q3: последние заказы конкретного покупателя.
CREATE INDEX idx_orders_user_created
    ON orders (user_id, created_at DESC, id DESC);

-- Q4: продажи конкретного товара; покрывающий индекс для SUM.
CREATE INDEX idx_order_items_product
    ON order_items (product_id)
    INCLUDE (order_id, quantity, unit_price);

COMMIT;
