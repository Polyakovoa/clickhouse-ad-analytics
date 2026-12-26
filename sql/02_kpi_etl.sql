-- Проект ClickHouse: Аналитика рекламных кампаний (ad_analytics)
-- Автор: Поляков Олег Андреевич (группа М25-555, НИЯУ МИФИ)
-- Файл 2: ETL-загрузка и расчёт KPI в витрине campaign_kpi

-- Идемпотентная перезагрузка витрины
TRUNCATE TABLE ad_analytics.campaign_kpi;

INSERT INTO ad_analytics.campaign_kpi (
    campaign_id,
    event_date,
    channel_id,
    impressions,
    clicks,
    conversions,
    spend,
    revenue,
    ctr,
    cvr,
    cpa,
    roi
)
SELECT
    campaign_id,
    event_date,
    channel_id,
    impressions,
    clicks,
    conversions,
    spend,
    revenue,
    if(impressions = 0, 0.0, round(clicks * 100.0 / impressions, 2)) AS ctr,
    if(clicks = 0, 0.0, round(conversions * 100.0 / clicks, 2)) AS cvr,
    if(conversions = 0, 0.0, round(toFloat64(spend) / conversions, 2)) AS cpa,
    if(toFloat64(spend) = 0, 0.0, round((toFloat64(revenue) - toFloat64(spend)) * 100.0 / toFloat64(spend), 2)) AS roi
FROM (
    SELECT
        campaign_id,
        event_date,
        channel_id,
        countIf(event_type = 'impression') AS impressions,
        countIf(event_type = 'click') AS clicks,
        countIf(event_type = 'conversion') AS conversions,
        sum(cost) AS spend,
        sum(revenue) AS revenue
    FROM ad_analytics.raw_ads_events
    GROUP BY campaign_id, event_date, channel_id
);