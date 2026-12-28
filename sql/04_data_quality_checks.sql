-- Проект ClickHouse: Аналитика рекламных кампаний (ad_analytics)
-- Файл 4: Проверки качества и согласованности данных (DQ Checks)
-- Все метрики anomalies_count должны быть равны 0.

-- 1. События за пределами сроков действия кампании
SELECT 'events_outside_campaign_dates' AS check_name, count() AS anomalies_count
FROM ad_analytics.raw_ads_events AS e
JOIN ad_analytics.campaigns AS c ON e.campaign_id = c.campaign_id
WHERE e.event_date < c.start_date OR e.event_date > c.end_date

UNION ALL

-- 2. Несоответствие channel_id между событием и кампанией
SELECT 'channel_mismatch', count()
FROM ad_analytics.raw_ads_events AS e
JOIN ad_analytics.campaigns AS c ON e.campaign_id = c.campaign_id
WHERE e.channel_id != c.channel_id

UNION ALL

-- 3. Сломанная воронка по кампании и дню (conversions > clicks или clicks > impressions)
SELECT 'broken_funnel_daily', count()
FROM ad_analytics.campaign_kpi
WHERE clicks > impressions OR conversions > clicks

UNION ALL

-- 4. Дубликаты event_id в сырых событиях
SELECT 'duplicate_event_ids', count() - uniqExact(event_id)
FROM ad_analytics.raw_ads_events

UNION ALL

-- 5. Отрицательные значения, NaN или Inf в витрине KPI
SELECT 'invalid_kpi_values', count()
FROM ad_analytics.campaign_kpi
WHERE impressions < 0
   OR clicks < 0
   OR conversions < 0
   OR spend < 0
   OR revenue < 0
   OR isNaN(ctr) OR isInfinite(ctr)
   OR isNaN(cvr) OR isInfinite(cvr)
   OR isNaN(cpa) OR isInfinite(cpa)
   OR isNaN(roi) OR isInfinite(roi)

UNION ALL

-- 6. Расхождение сумм показов, кликов и конверсий между raw и kpi
SELECT 'raw_vs_kpi_counts_diff',
       abs(
           toInt64((SELECT countIf(event_type = 'impression') FROM ad_analytics.raw_ads_events))
           - toInt64((SELECT sum(impressions) FROM ad_analytics.campaign_kpi))
       )
       + abs(
           toInt64((SELECT countIf(event_type = 'click') FROM ad_analytics.raw_ads_events))
           - toInt64((SELECT sum(clicks) FROM ad_analytics.campaign_kpi))
       )
       + abs(
           toInt64((SELECT countIf(event_type = 'conversion') FROM ad_analytics.raw_ads_events))
           - toInt64((SELECT sum(conversions) FROM ad_analytics.campaign_kpi))
       );