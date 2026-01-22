-- ===============================================
-- DML-шаблон для домашки
-- Тема: статусы клиента (STG → ODS → DDS SCD2)
-- Цель: по customer_status_events.csv построить историю статусов
-- ===============================================

-- Подсказка:
-- 1) Загрузите CSV в stg.customer_status_raw (через COPY или \copy в psql).
--    См. пример структуры файла в dwh-modeling/data/customer_status_events.csv
-- 2) Переложите данные в ods.customer_status с приведением типов.
--    customer_id → INT, status → VARCHAR(20), event_ts / load_ts → TIMESTAMP
--    (в STG/ODS эта колонка будет жить как _load_ts).
-- 3) Постройте из ods.customer_status измерение dds.dim_customer_status в стиле SCD2:
--    - одна строка на период действия статуса (valid_from / valid_to);
--    - актуальная строка для клиента — та, где valid_to IS NULL;
--    - hashdiff можно считать, например, от одного поля status.
-- 4) При желании добавьте инкрементальную логику (как в 03_demo_increment.sql).
-- 5) Опционально: соберите витрину dm.mart_customer_status_daily
--    с количеством клиентов по статусам на каждую дату.

-- Ниже — ЗАГОТОВКИ блоков, которые можно дописать.
-- Они намеренно оставлены пустыми, чтобы вы написали SQL сами.

-- 1. ODS: очистка и типизация
TRUNCATE ods.customer_status;
INSERT INTO ods.customer_status (customer_id, status, event_ts, _load_id, _load_ts)
SELECT trim(customer_id)::integer, trim(status)::varchar(20), trim(event_ts)::timestamp,
trim(_load_id), _load_ts
FROM stg.customer_status_raw;

-- 2. DDS: начальная загрузка SCD2
-- Примерный план:
--   - рассчитать hashdiff по (status);
--   - по каждому клиенту отсортировать события по времени;
--   - построить для каждой строки valid_from и valid_to (LEAD() OVER ...), последняя valid_to = NULL;
--   - вставить в dds.dim_customer_status.
INSERT INTO dds.dim_customer_status 
    (customer_bk, status, hashdiff, valid_from, valid_to, created_at, updated_at)
WITH status_history AS (
    SELECT 
        customer_id,
        status,
        event_ts,
        _load_ts,
        MD5(status) as hashdiff,
        ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY event_ts) as rn,
        LEAD(event_ts) OVER (PARTITION BY customer_id ORDER BY event_ts) as next_event_ts
    FROM ods.customer_status
)
SELECT 
    customer_id as customer_bk,
    status,
    hashdiff,
    event_ts::date as valid_from,
    CASE 
        WHEN next_event_ts IS NOT NULL THEN next_event_ts::date - INTERVAL '1 day'
        ELSE NULL 
    END::date as valid_to,
    _load_ts as created_at,
    _load_ts as updated_at
FROM status_history
ORDER BY customer_bk, valid_from;
-- 3. DDS: инкрементальная загрузка (по желанию)
-- Можно ориентироваться на примеры в 03_demo_increment.sql.

-- 4. DM: витрина статусов клиентов по датам (по желанию)
-- Пример целевой структуры:
-- CREATE TABLE dm.mart_customer_status_daily (
--     date_actual    DATE        NOT NULL,
--     status         VARCHAR(20) NOT NULL,
--     customers_cnt  INT         NOT NULL
-- );
-- Идея: на каждую дату взять актуальный статус клиента
-- через JOIN dds.dim_customer_status + dds.dim_date.
