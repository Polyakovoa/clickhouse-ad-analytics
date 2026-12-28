-- Проект ClickHouse: Аналитика рекламных кампаний (ad_analytics)
-- Автор: Поляков Олег Андреевич (группа М25-555, НИЯУ МИФИ)
-- Файл 1: Создание БД, таблиц, идемпотентная загрузка справочников и событий

CREATE DATABASE IF NOT EXISTS ad_analytics;

-- 1. Справочник каналов
CREATE TABLE IF NOT EXISTS ad_analytics.channels (
    channel_id   UInt32,
    channel_name String,
    channel_type LowCardinality(String)
)
ENGINE = MergeTree()
ORDER BY channel_id;

-- 2. Справочник кампаний
CREATE TABLE IF NOT EXISTS ad_analytics.campaigns (
    campaign_id     UInt32,
    campaign_name   String,
    channel_id      UInt32,
    start_date      Date,
    end_date        Date,
    daily_budget    Decimal(12, 2),
    target_audience LowCardinality(String)
)
ENGINE = MergeTree()
ORDER BY (campaign_id, channel_id);

-- 3. Сырые рекламные события (партиционирование по месяцам + TTL 180 дней)
CREATE TABLE IF NOT EXISTS ad_analytics.raw_ads_events (
    event_id    UUID,
    event_date  Date,
    campaign_id UInt32,
    channel_id  UInt32,
    event_type  LowCardinality(String),
    cost        Decimal(10, 4),
    revenue     Decimal(10, 4),
    device      LowCardinality(String),
    country     LowCardinality(String)
)
ENGINE = MergeTree()
PARTITION BY toYYYYMM(event_date)
ORDER BY (campaign_id, event_date, channel_id, event_type)
TTL event_date + INTERVAL 180 DAY;

-- 4. Итоговая витрина KPI (партиционирование по месяцам + TTL 365 дней)
CREATE TABLE IF NOT EXISTS ad_analytics.campaign_kpi (
    campaign_id UInt32,
    event_date  Date,
    channel_id  UInt32,
    impressions UInt64,
    clicks      UInt64,
    conversions UInt64,
    spend       Decimal(14, 4),
    revenue     Decimal(14, 4),
    ctr         Float64,
    cvr         Float64,
    cpa         Float64,
    roi         Float64
)
ENGINE = MergeTree()
PARTITION BY toYYYYMM(event_date)
ORDER BY (campaign_id, event_date, channel_id)
TTL event_date + INTERVAL 365 DAY;

-- 5. Идемпотентная очистка перед загрузкой
TRUNCATE TABLE ad_analytics.channels;
TRUNCATE TABLE ad_analytics.campaigns;
TRUNCATE TABLE ad_analytics.raw_ads_events;

-- 6. Заполнение справочника каналов (5 каналов)
INSERT INTO ad_analytics.channels (channel_id, channel_name, channel_type) VALUES
(1, 'Яндекс.Директ', 'Paid Search'),
(2, 'VK Реклама', 'Social Media'),
(3, 'Telegram Ads', 'Messenger'),
(4, 'Google Ads', 'Paid Search'),
(5, 'Email-рассылка', 'Direct');

-- 7. Заполнение справочника кампаний (6 кампаний с разными аудиториями)
INSERT INTO ad_analytics.campaigns (campaign_id, campaign_name, channel_id, start_date, end_date, daily_budget, target_audience) VALUES
(1, 'Brand Search Q4',      1, '2026-12-01', '2026-12-31', 15000.00, 'B2B Decision Makers'),
(2, 'VK Retargeting',       2, '2026-12-01', '2026-12-31', 10000.00, 'Warm Leads 25-45'),
(3, 'Telegram Tech Launch', 3, '2026-12-05', '2026-12-31', 20000.00, 'IT & Data Engineers'),
(4, 'New Year Promo',       2, '2026-12-10', '2026-12-31', 18000.00, 'Mass Market 18-35'),
(5, 'Competitors Search',   4, '2026-12-01', '2026-12-31', 12000.00, 'High Intent Buyers'),
(6, 'VIP Newsletter',       5, '2026-12-01', '2026-12-31',  5000.00, 'Existing VIP Clients');

-- 8. Генерация 15 000 согласованных событий (воронка в каждый день каждой кампании)
--    Даты строго попадают в [start_date, end_date] соответствующей кампании.
INSERT INTO ad_analytics.raw_ads_events (
    event_id,
    event_date,
    campaign_id,
    channel_id,
    event_type,
    cost,
    revenue,
    device,
    country
)
SELECT
    generateUUIDv4() AS event_id,
    c.start_date + (src.day_seq % (toUInt64(c.end_date - c.start_date) + 1)) AS event_date,
    c.campaign_id,
    c.channel_id,
    src.etype AS event_type,
    multiIf(
        src.etype = 'impression', toDecimal64(round(0.2 + (src.number % 10) * 0.05, 4), 4),
        src.etype = 'click',      toDecimal64(round(8.0 + (src.number % 35) * 1.2, 4), 4),
        toDecimal64(0, 4)
    ) AS cost,
    if(
        src.etype = 'conversion',
        toDecimal64(round(800 + (src.number % 15) * 350, 4), 4),
        toDecimal64(0, 4)
    ) AS revenue,
    arrayElement(['mobile', 'desktop', 'tablet'], (src.number % 3) + 1) AS device,
    arrayElement(['RU', 'KZ', 'BY', 'PL', 'DE'], (src.number % 5) + 1) AS country
FROM (
    SELECT
        number,
        (number % 6) + 1 AS cid,
        intDiv(number, 600) AS day_seq,
        multiIf(
            (number % 100) < 85, 'impression',
            (number % 100) < 97, 'click',
            'conversion'
        ) AS etype
    FROM numbers(15000)
) AS src
JOIN ad_analytics.campaigns AS c ON src.cid = c.campaign_id;