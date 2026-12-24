-- ============================================================
--  ЛАБОРАТОРНАЯ РАБОТА №7. ИТОГОВЫЙ ПРОЕКТ
--  Автоматическая проверка целостности и серверной логики.
--
--  Запуск: psql -v ON_ERROR_STOP=1 -d marketplace -f lab_7/04_integrity_tests.sql
--  Каждый тест выполняется в транзакции и завершается ROLLBACK,
--  поэтому рабочий набор данных после скрипта не меняется.
--  Ожидаемые ошибки перехватываются внутри PL/pgSQL-блоков.
-- ============================================================

SET client_min_messages TO warning;
SET TIME ZONE 'Europe/Moscow';

CREATE TEMP TABLE lab7_test_log (
    test_no    INTEGER,
    test_name  TEXT,
    status     TEXT,
    details    TEXT
) ON COMMIT PRESERVE ROWS;


-- ------------------------------------------------------------
-- T01. Успешное атомарное оформление корзины из двух позиций.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_cart_user       BIGINT;
    v_addr            BIGINT;
    v_orders_before   BIGINT;
    v_order           BIGINT;
    v_items           INTEGER;
    v_total           NUMERIC(14, 2);
    v_pay_status      VARCHAR(20);
    v_pay_amount      NUMERIC(14, 2);
    v_del_status      VARCHAR(20);
    v_del_addr        BIGINT;
    v_after_31        INTEGER;
    v_after_48        INTEGER;
BEGIN
    SELECT user_id INTO v_cart_user FROM carts WHERE id = 1;
    SELECT id INTO v_addr
    FROM addresses WHERE user_id = v_cart_user ORDER BY id LIMIT 1;
    SELECT count(*) INTO v_orders_before FROM orders;

    v_order := checkout_cart(v_cart_user, 1, v_addr);

    IF v_order IS NULL THEN
        RAISE EXCEPTION 'checkout_cart не вернула id заказа';
    END IF;
    IF (SELECT count(*) FROM orders) <> v_orders_before + 1 THEN
        RAISE EXCEPTION 'Ожидался ровно один новый заказ';
    END IF;
    IF (SELECT count(*) FROM cart_items WHERE cart_id = 1) <> 0 THEN
        RAISE EXCEPTION 'Корзина не очищена после оформления';
    END IF;

    SELECT count(*), SUM(quantity * unit_price)
    INTO v_items, v_total
    FROM order_items
    WHERE order_id = v_order;

    IF v_items <> 2 OR v_total <> 13541.00 THEN
        RAISE EXCEPTION 'Неверный состав/сумма: позиций %, сумма %', v_items, v_total;
    END IF;
    IF (SELECT total_amount FROM orders WHERE id = v_order) <> v_total THEN
        RAISE EXCEPTION 'orders.total_amount не равен сумме позиций';
    END IF;
    IF (SELECT status FROM orders WHERE id = v_order) <> 'created' THEN
        RAISE EXCEPTION 'Новый заказ должен иметь статус created';
    END IF;

    SELECT quantity INTO v_after_31 FROM stock WHERE product_id = 31;
    SELECT quantity INTO v_after_48 FROM stock WHERE product_id = 48;
    IF v_after_31 <> 402 OR v_after_48 <> 121 THEN
        RAISE EXCEPTION 'Остатки списаны неверно: %, %', v_after_31, v_after_48;
    END IF;

    SELECT status, amount INTO v_pay_status, v_pay_amount
    FROM payments WHERE order_id = v_order;
    IF v_pay_status <> 'pending' OR v_pay_amount <> v_total THEN
        RAISE EXCEPTION 'Некорректный платёж: %, %', v_pay_status, v_pay_amount;
    END IF;

    SELECT delivery_status, address_id INTO v_del_status, v_del_addr
    FROM deliveries WHERE order_id = v_order;
    IF v_del_status <> 'pending' OR v_del_addr <> v_addr THEN
        RAISE EXCEPTION 'Некорректная доставка: %, %', v_del_status, v_del_addr;
    END IF;

    IF (SELECT count(*) FROM order_status_history
        WHERE order_id = v_order AND old_status IS NULL AND new_status = 'created') <> 1 THEN
        RAISE EXCEPTION 'Начальная запись истории статусов не создана';
    END IF;
    IF (SELECT count(*) FROM stock_movements
        WHERE order_id = v_order AND movement_type = 'sale') <> 2 THEN
        RAISE EXCEPTION 'Не созданы два движения склада sale';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (1, 'checkout_cart: успешное оформление', 'PASS',
     '2 позиции, total_amount = 13541.00; остатки 403→402 и 123→121; корзина очищена');


-- ------------------------------------------------------------
-- T02. Недостаточный остаток: исключение и отсутствие частичных изменений.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_orders_before BIGINT;
    v_items_before  BIGINT;
    v_moves_before  BIGINT;
    v_caught        BOOLEAN := FALSE;
    v_message       TEXT;
BEGIN
    SELECT count(*) INTO v_orders_before FROM orders;
    SELECT count(*) INTO v_items_before FROM cart_items WHERE cart_id = 1;
    SELECT count(*) INTO v_moves_before FROM stock_movements;

    -- Искусственно создаём дефицит в тестовой транзакции.
    UPDATE stock SET quantity = 0 WHERE product_id = 31;

    BEGIN
        PERFORM checkout_cart(1, 1, 1);
    EXCEPTION WHEN raise_exception THEN
        v_caught := TRUE;
        v_message := SQLERRM;
    END;

    IF NOT v_caught OR v_message NOT LIKE 'Недостаточно товара%' THEN
        RAISE EXCEPTION 'Ожидалась ошибка остатка, получено: %', COALESCE(v_message, 'нет');
    END IF;
    IF (SELECT count(*) FROM orders) <> v_orders_before
       OR (SELECT count(*) FROM cart_items WHERE cart_id = 1) <> v_items_before
       OR (SELECT count(*) FROM stock_movements) <> v_moves_before
       OR (SELECT quantity FROM stock WHERE product_id = 31) <> 0 THEN
        RAISE EXCEPTION 'После ошибки остались частичные изменения';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (2, 'checkout_cart: недостаточный остаток', 'PASS',
     'Исключение «Недостаточно товара 31...»; заказ, корзина, остаток и журнал не изменены');


-- ------------------------------------------------------------
-- T03. Ошибочные входы checkout: чужой адрес, пустая корзина,
-- неактивный товар. Ни один сценарий не создаёт заказ.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_before BIGINT;
    v_caught BOOLEAN;
    v_empty_cart BIGINT;
    v_addr4001   BIGINT;
BEGIN
    SELECT count(*) INTO v_before FROM orders;

    v_caught := FALSE;
    BEGIN
        PERFORM checkout_cart(1, 1, 2); -- адрес принадлежит пользователю 2
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Чужой адрес не отклонён'; END IF;

    INSERT INTO carts (user_id) VALUES (4001) RETURNING id INTO v_empty_cart;
    SELECT id INTO v_addr4001 FROM addresses WHERE user_id = 4001 ORDER BY id LIMIT 1;
    v_caught := FALSE;
    BEGIN
        PERFORM checkout_cart(4001, v_empty_cart, v_addr4001);
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Пустая корзина не отклонена'; END IF;

    UPDATE products SET is_active = FALSE WHERE id = 31;
    v_caught := FALSE;
    BEGIN
        PERFORM checkout_cart(1, 1, 1);
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Неактивный товар не отклонён'; END IF;

    IF (SELECT count(*) FROM orders) <> v_before
       OR (SELECT count(*) FROM cart_items WHERE cart_id = 1) <> 2 THEN
        RAISE EXCEPTION 'Ошибочный вызов изменил заказы или корзину';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (3, 'checkout_cart: неверные входные сценарии', 'PASS',
     'Отклонены чужой адрес, пустая корзина и неактивный товар; заказы не созданы');


-- ------------------------------------------------------------
-- T04. Полный жизненный цикл created → paid → shipped → delivered.
-- Повторная оплата и отмена доставленного заказа запрещены.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_order    BIGINT;
    v_statuses TEXT;
    v_paid_at  TIMESTAMPTZ;
    v_caught   BOOLEAN;
BEGIN
    v_order := checkout_cart(1, 1, 1);
    PERFORM pay_order(v_order);

    IF (SELECT status FROM orders WHERE id = v_order) <> 'paid' THEN
        RAISE EXCEPTION 'Заказ не перешёл в paid';
    END IF;
    SELECT paid_at INTO v_paid_at FROM payments
    WHERE order_id = v_order AND status = 'paid';
    IF v_paid_at IS NULL THEN
        RAISE EXCEPTION 'У paid-платежа отсутствует paid_at';
    END IF;

    v_caught := FALSE;
    BEGIN
        PERFORM pay_order(v_order);
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Повторная оплата не отклонена'; END IF;
    IF (SELECT paid_at FROM payments WHERE order_id = v_order) <> v_paid_at THEN
        RAISE EXCEPTION 'Повторная оплата изменила paid_at';
    END IF;

    PERFORM ship_order(v_order);
    IF NOT EXISTS (
        SELECT 1 FROM orders o JOIN deliveries d ON d.order_id = o.id
        WHERE o.id = v_order AND o.status = 'shipped'
          AND d.delivery_status = 'in_transit'
    ) THEN
        RAISE EXCEPTION 'Переход shipped не синхронизирован с доставкой';
    END IF;

    PERFORM deliver_order(v_order);
    IF NOT EXISTS (
        SELECT 1 FROM orders o JOIN deliveries d ON d.order_id = o.id
        WHERE o.id = v_order AND o.status = 'delivered'
          AND d.delivery_status = 'delivered' AND d.delivery_date IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Переход delivered не синхронизирован с доставкой';
    END IF;

    v_caught := FALSE;
    BEGIN
        PERFORM cancel_order(v_order);
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Отмена доставленного заказа не запрещена'; END IF;
    IF (SELECT status FROM orders WHERE id = v_order) <> 'delivered' THEN
        RAISE EXCEPTION 'Статус доставленного заказа изменился после отказа';
    END IF;

    SELECT string_agg(new_status, ',' ORDER BY id) INTO v_statuses
    FROM order_status_history WHERE order_id = v_order;
    IF v_statuses <> 'created,paid,shipped,delivered' THEN
        RAISE EXCEPTION 'Неверная история переходов: %', v_statuses;
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (4, 'Жизненный цикл заказа created→paid→shipped→delivered', 'PASS',
     'Статусы платежа и доставки синхронизированы; повторная оплата и отмена delivered отклонены');


-- ------------------------------------------------------------
-- T05. Отмена оплаченного заказа: возврат остатка и денег,
-- защита от повторного возврата.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_order       BIGINT;
    v_before_31   INTEGER;
    v_before_48   INTEGER;
    v_payment     RECORD;
    v_delivery    RECORD;
    v_caught      BOOLEAN := FALSE;
    v_statuses    TEXT;
BEGIN
    SELECT quantity INTO v_before_31 FROM stock WHERE product_id = 31;
    SELECT quantity INTO v_before_48 FROM stock WHERE product_id = 48;

    v_order := checkout_cart(1, 1, 1);
    PERFORM pay_order(v_order);
    PERFORM cancel_order(v_order);

    IF (SELECT status FROM orders WHERE id = v_order) <> 'cancelled' THEN
        RAISE EXCEPTION 'Заказ не перешёл в cancelled';
    END IF;
    SELECT status, paid_at INTO v_payment
    FROM payments WHERE order_id = v_order;
    IF v_payment.status <> 'refunded' OR v_payment.paid_at IS NULL THEN
        RAISE EXCEPTION 'Оплаченный заказ не получил refunded';
    END IF;
    SELECT delivery_status, delivery_date INTO v_delivery
    FROM deliveries WHERE order_id = v_order;
    IF v_delivery.delivery_status <> 'returned' OR v_delivery.delivery_date IS NOT NULL THEN
        RAISE EXCEPTION 'Доставка отменённого заказа должна быть returned без даты';
    END IF;
    IF (SELECT quantity FROM stock WHERE product_id = 31) <> v_before_31
       OR (SELECT quantity FROM stock WHERE product_id = 48) <> v_before_48 THEN
        RAISE EXCEPTION 'Остатки не восстановлены после отмены';
    END IF;
    IF (SELECT count(*) FROM stock_movements
        WHERE order_id = v_order AND movement_type = 'cancellation') <> 2 THEN
        RAISE EXCEPTION 'Не созданы два движения cancellation';
    END IF;

    BEGIN
        PERFORM cancel_order(v_order);
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN RAISE EXCEPTION 'Повторная отмена не отклонена'; END IF;
    IF (SELECT quantity FROM stock WHERE product_id = 31) <> v_before_31
       OR (SELECT count(*) FROM stock_movements
           WHERE order_id = v_order AND movement_type = 'cancellation') <> 2 THEN
        RAISE EXCEPTION 'Повторный вызов вернул остаток ещё раз';
    END IF;

    SELECT string_agg(new_status, ',' ORDER BY id) INTO v_statuses
    FROM order_status_history WHERE order_id = v_order;
    IF v_statuses <> 'created,paid,cancelled' THEN
        RAISE EXCEPTION 'Неверная история отмены: %', v_statuses;
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (5, 'cancel_order: возврат остатков и платежа', 'PASS',
     'Остатки 402→403 и 121→123; платёж refunded; повторная отмена не вернула товар дважды');


-- ------------------------------------------------------------
-- T06. Триггер статусов блокирует обход маршрута.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_caught BOOLEAN := FALSE;
    v_msg    TEXT;
BEGIN
    BEGIN
        UPDATE orders SET status = 'delivered' WHERE id = 1; -- created → delivered
    EXCEPTION WHEN check_violation THEN
        v_caught := TRUE;
        v_msg := SQLERRM;
    END;
    IF NOT v_caught OR v_msg NOT LIKE 'Недопустимый переход статуса%' THEN
        RAISE EXCEPTION 'Нелегальный переход created→delivered не был отклонён';
    END IF;
    IF (SELECT status FROM orders WHERE id = 1) <> 'created' THEN
        RAISE EXCEPTION 'Статус заказа 1 изменился после ошибки';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (6, 'Триггер конечного автомата статусов', 'PASS',
     'Прямой UPDATE created→delivered отклонён с SQLSTATE 23514; статус остался created');


-- ------------------------------------------------------------
-- T07. Декларативные ограничения: UNIQUE корзины, CHECK остатка,
-- CHECK JSONB, CHECK paid_at и запрет циклов категорий.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_unique  BOOLEAN := FALSE;
    v_stock   BOOLEAN := FALSE;
    v_json    BOOLEAN := FALSE;
    v_paid    BOOLEAN := FALSE;
    v_cycle   BOOLEAN := FALSE;
BEGIN
    BEGIN
        INSERT INTO carts (user_id) VALUES (1);
    EXCEPTION WHEN unique_violation THEN v_unique := TRUE;
    END;
    BEGIN
        UPDATE stock SET quantity = -1 WHERE product_id = 1;
    EXCEPTION WHEN check_violation THEN v_stock := TRUE;
    END;
    BEGIN
        UPDATE products SET attributes = '[]'::jsonb WHERE id = 1;
    EXCEPTION WHEN check_violation THEN v_json := TRUE;
    END;
    BEGIN
        UPDATE payments SET status = 'paid'
        WHERE order_id = (
            SELECT order_id FROM payments WHERE status = 'pending' ORDER BY order_id LIMIT 1
        );
    EXCEPTION WHEN check_violation THEN v_paid := TRUE;
    END;
    BEGIN
        UPDATE categories SET parent_id = 6 WHERE id = 1; -- корень в своего потомка
    EXCEPTION WHEN raise_exception THEN v_cycle := TRUE;
    END;

    IF NOT (v_unique AND v_stock AND v_json AND v_paid AND v_cycle) THEN
        RAISE EXCEPTION 'Одно из ограничений не сработало: u=% s=% j=% p=% c=%',
            v_unique, v_stock, v_json, v_paid, v_cycle;
    END IF;
    IF (SELECT quantity FROM stock WHERE product_id = 1) < 0
       OR (SELECT parent_id FROM categories WHERE id = 1) IS NOT NULL
       OR jsonb_typeof((SELECT attributes FROM products WHERE id = 1)) <> 'object'
       OR (SELECT status FROM payments WHERE order_id = 1) <> 'pending' THEN
        RAISE EXCEPTION 'Значения изменились после отклонённых команд';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (7, 'Декларативные и триггерные ограничения', 'PASS',
     'Сработали UNIQUE(user_id) у carts, CHECK stock, JSONB, paid_at и запрет цикла категорий');


-- ------------------------------------------------------------
-- T08. Аудит изменения цены (AFTER UPDATE OF price).
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_old         NUMERIC(12, 2);
    v_new         NUMERIC(12, 2);
    v_audit_count BIGINT;
    v_row         RECORD;
BEGIN
    SELECT price INTO v_old FROM products WHERE id = 1;
    UPDATE products SET price = price + 100 WHERE id = 1;
    SELECT price INTO v_new FROM products WHERE id = 1;

    SELECT count(*) INTO v_audit_count FROM product_price_audit WHERE product_id = 1;
    SELECT old_price, new_price, changed_by INTO v_row
    FROM product_price_audit WHERE product_id = 1 ORDER BY id DESC LIMIT 1;
    IF v_audit_count <> 1
       OR v_row.old_price <> v_old
       OR v_row.new_price <> v_new
       OR v_row.changed_by <> current_user THEN
        RAISE EXCEPTION 'Запись аудита цены некорректна';
    END IF;

    UPDATE products SET price = price WHERE id = 1;
    IF (SELECT count(*) FROM product_price_audit WHERE product_id = 1) <> 1 THEN
        RAISE EXCEPTION 'UPDATE без изменения цены создал лишнюю запись аудита';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (8, 'Триггер аудита цены', 'PASS',
     'Для товара 1 записано 1083.00→1183.00; UPDATE с тем же значением запись не создал');


-- ------------------------------------------------------------
-- T09. Средний рейтинг при INSERT / UPDATE / DELETE отзыва.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_before   NUMERIC(3, 2);
    v_expected NUMERIC(3, 2);
    v_actual   NUMERIC(3, 2);
BEGIN
    SELECT rating INTO v_before FROM products WHERE id = 1;

    INSERT INTO reviews (user_id, product_id, score, comment)
    VALUES (1, 1, 5, 'Тестовый отзыв: проверка рейтинга');
    SELECT ROUND(AVG(score)::numeric, 2) INTO v_expected
    FROM reviews WHERE product_id = 1;
    SELECT rating INTO v_actual FROM products WHERE id = 1;
    IF v_actual <> v_expected THEN
        RAISE EXCEPTION 'Рейтинг после INSERT: % вместо %', v_actual, v_expected;
    END IF;

    UPDATE reviews SET score = 1 WHERE user_id = 1 AND product_id = 1;
    SELECT ROUND(AVG(score)::numeric, 2) INTO v_expected
    FROM reviews WHERE product_id = 1;
    SELECT rating INTO v_actual FROM products WHERE id = 1;
    IF v_actual <> v_expected THEN
        RAISE EXCEPTION 'Рейтинг после UPDATE: % вместо %', v_actual, v_expected;
    END IF;

    DELETE FROM reviews WHERE user_id = 1 AND product_id = 1;
    SELECT rating INTO v_actual FROM products WHERE id = 1;
    IF v_actual <> v_before THEN
        RAISE EXCEPTION 'Рейтинг после DELETE не вернулся к %', v_before;
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (9, 'Триггеры рейтинга при INSERT / UPDATE / DELETE', 'PASS',
     'Для товара 1 rating совпал с AVG(score) на каждом шаге и вернулся к исходному после DELETE');


-- ------------------------------------------------------------
-- T10. Кэш суммы заказа на UPDATE и DELETE позиции.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_product BIGINT;
    v_total   NUMERIC(14, 2);
    v_sum     NUMERIC(14, 2);
BEGIN
    SELECT product_id INTO v_product
    FROM order_items WHERE order_id = 1 ORDER BY product_id LIMIT 1;
    SELECT total_amount INTO v_total FROM orders WHERE id = 1;

    UPDATE order_items SET quantity = quantity + 1
    WHERE order_id = 1 AND product_id = v_product;
    SELECT COALESCE(SUM(quantity * unit_price), 0) INTO v_sum
    FROM order_items WHERE order_id = 1;
    IF (SELECT total_amount FROM orders WHERE id = 1) <> v_sum
       OR v_sum <= v_total THEN
        RAISE EXCEPTION 'После UPDATE позиции total_amount не пересчитан';
    END IF;

    DELETE FROM order_items WHERE order_id = 1 AND product_id = v_product;
    SELECT COALESCE(SUM(quantity * unit_price), 0) INTO v_sum
    FROM order_items WHERE order_id = 1;
    IF (SELECT total_amount FROM orders WHERE id = 1) <> v_sum THEN
        RAISE EXCEPTION 'После DELETE позиции total_amount не пересчитан';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (10, 'Statement-триггеры суммы заказа на UPDATE и DELETE', 'PASS',
     'После изменения и удаления позиции orders.total_amount совпал с SUM(quantity * unit_price)');


-- ------------------------------------------------------------
-- T11. seller_revenue: совпадение с эталонным запросом и
-- защита от перевёрнутого периода.
-- ------------------------------------------------------------
BEGIN;
DO $$
DECLARE
    v_fn      NUMERIC(16, 2);
    v_ref     NUMERIC(16, 2);
    v_all     NUMERIC(16, 2);
    v_caught  BOOLEAN := FALSE;
BEGIN
    v_fn := seller_revenue(3, DATE '2025-12-01', DATE '2026-11-30');

    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0)::numeric(16, 2)
    INTO v_ref
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE p.seller_id = 3
      AND o.status IN ('paid', 'shipped', 'delivered')
      AND o.created_at >= (DATE '2025-12-01'::timestamp AT TIME ZONE 'Europe/Moscow')
      AND o.created_at < ((DATE '2026-11-30' + 1)::timestamp AT TIME ZONE 'Europe/Moscow');

    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0)::numeric(16, 2)
    INTO v_all
    FROM products AS p
    JOIN order_items AS oi ON oi.product_id = p.id
    JOIN orders AS o ON o.id = oi.order_id
    WHERE p.seller_id = 3;

    IF v_fn <> v_ref OR v_fn <= 0 THEN
        RAISE EXCEPTION 'seller_revenue вернула % вместо %', v_fn, v_ref;
    END IF;
    IF v_fn >= v_all THEN
        RAISE EXCEPTION 'В выручку ошибочно включены created/cancelled';
    END IF;

    BEGIN
        PERFORM seller_revenue(3, DATE '2026-12-01', DATE '2026-11-01');
    EXCEPTION WHEN raise_exception THEN v_caught := TRUE;
    END;
    IF NOT v_caught THEN
        RAISE EXCEPTION 'Перевёрнутый период не отклонён';
    END IF;
END;
$$;
ROLLBACK;
INSERT INTO lab7_test_log VALUES
    (11, 'seller_revenue: период и политика признания', 'PASS',
     'Результат совпал с эталонным SUM по paid/shipped/delivered и меньше суммы по всем статусам');


SELECT test_no, test_name, status, details
FROM lab7_test_log
ORDER BY test_no;
