-- Проект ClickHouse: Аналитика рекламных кампаний (ad_analytics)
-- Автор: Поляков Олег Андреевич (группа М25-555, НИЯУ МИФИ)
-- Файл 3: 5 обязательных бизнес-отчётов на базе campaign_kpi

-- Отчёт 1: Топ-5 кампаний по лучшему ROI за последние 7 дней
SELECT
    k.campaign_id,
    c.campaign_name,
    sum(k.spend) AS total_spend,
    sum(k.revenue) AS total_revenue,
    if(toFloat64(sum(k.spend)) = 0, 0.0, round((toFloat64(sum(k.revenue)) - toFloat64(sum(k.spend))) * 100.0 / toFloat64(sum(k.spend)), 2)) AS roi_pct
FROM ad_analytics.campaign_kpi AS k
JOIN ad_analytics.campaigns AS c ON k.campaign_id = c.campaign_id
WHERE k.event_date >= (SELECT max(event_date) - 6 FROM ad_analytics.campaign_kpi)
GROUP BY k.campaign_id, c.campaign_name
ORDER BY roi_pct DESC
LIMIT 5;

-- Отчёт 2: Топ-5 каналов с лучшим CPA
SELECT
    k.channel_id,
    ch.channel_name,
    sum(k.conversions) AS total_conversions,
    sum(k.spend) AS total_spend,
    if(sum(k.conversions) = 0, 0.0, round(toFloat64(sum(k.spend)) / sum(k.conversions), 2)) AS cpa
FROM ad_analytics.campaign_kpi AS k
JOIN ad_analytics.channels AS ch ON k.channel_id = ch.channel_id
GROUP BY k.channel_id, ch.channel_name
HAVING total_conversions > 0
ORDER BY cpa ASC
LIMIT 5;

-- Отчёт 3: Кампании с CTR ниже 1%
SELECT
    k.campaign_id,
    c.campaign_name,
    sum(k.impressions) AS total_impressions,
    sum(k.clicks) AS total_clicks,
    if(sum(k.impressions) = 0, 0.0, round(sum(k.clicks) * 100.0 / sum(k.impressions), 2)) AS ctr_pct
FROM ad_analytics.campaign_kpi AS k
JOIN ad_analytics.campaigns AS c ON k.campaign_id = c.campaign_id
GROUP BY k.campaign_id, c.campaign_name
HAVING ctr_pct < 1.0
ORDER BY ctr_pct ASC;

-- Отчёт 4: Динамика расходов и доходов по дням для кампании 1
SELECT
    event_date,
    impressions,
    clicks,
    conversions,
    spend,
    revenue,
    roi
FROM ad_analytics.campaign_kpi
WHERE campaign_id = 1
ORDER BY event_date ASC;

-- Отчёт 5: Соотношение фактических затрат с дневным бюджетом
SELECT
    k.campaign_id,
    c.campaign_name,
    k.event_date,
    c.daily_budget,
    k.spend AS actual_spend,
    c.daily_budget - k.spend AS budget_remaining,
    if(toFloat64(c.daily_budget) = 0, 0.0, round(toFloat64(k.spend) * 100.0 / toFloat64(c.daily_budget), 2)) AS budget_utilization_pct
FROM ad_analytics.campaign_kpi AS k
JOIN ad_analytics.campaigns AS c ON k.campaign_id = c.campaign_id
ORDER BY k.event_date DESC, budget_utilization_pct DESC
LIMIT 15;