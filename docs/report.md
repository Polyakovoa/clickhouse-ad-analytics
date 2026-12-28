# Отчёт по итоговому проекту ClickHouse: Аналитика рекламных кампаний

**Исполнитель:** студент группы М25-555 Поляков Олег Андреевич  
**Учебное заведение:** НИЯУ МИФИ  
**СУБД:** ClickHouse (Docker)  
**База данных:** `ad_analytics`

---

## 1. Цель и задачи проекта
**Цель:** построить аналитическое хранилище рекламных событий в ClickHouse для расчёта маркетинговых KPI (CTR, CVR, CPA, ROI) и быстрого ответа на регулярные бизнес-вопросы.

**Задачи:**
1. Развернуть ClickHouse в Docker и создать базу данных `ad_analytics`.
2. Спроектировать 4 таблицы: справочники `channels` и `campaigns`, сырую таблицу `raw_ads_events` и итоговую витрину `campaign_kpi`.
3. Реализовать идемпотентную загрузку справочников и генерацию 15 000 согласованных рекламных событий (`impression`, `click`, `conversion`).
4. Реализовать идемпотентный ETL-перенос из `raw_ads_events` в `campaign_kpi` с защитой от деления на ноль.
5. Подготовить 5 обязательных бизнес-отчётов, отдельный скрипт проверок качества данных и проверить оптимизацию через системные таблицы ClickHouse.

## 2. Архитектура и проектные решения

| Таблица | Движок | Партиционирование | `ORDER BY` | `TTL` |
|---|---|---|---|---|
| `channels` | `MergeTree()` | — | `channel_id` | — |
| `campaigns` | `MergeTree()` | — | `(campaign_id, channel_id)` | — |
| `raw_ads_events` | `MergeTree()` | `toYYYYMM(event_date)` | `(campaign_id, event_date, channel_id, event_type)` | `event_date + 180 DAY` |
| `campaign_kpi` | `MergeTree()` | `toYYYYMM(event_date)` | `(campaign_id, event_date, channel_id)` | `event_date + 365 DAY` |

**Обоснование решений:**
- **Движок `MergeTree()`:** стандартный высокопроизводительный колоночный движок ClickHouse, оптимальный для аналитических агрегаций, партиционирования и TTL.
- **`LowCardinality(String)`:** применён для полей с низкой кардинальностью (`channel_type`, `target_audience`, `event_type`, `device`, `country`) — экономит память и ускоряет `GROUP BY`.
- **Порядок `ORDER BY`:** начинается с `campaign_id` и `event_date`, что соответствует основным фильтрам и группировкам в бизнес-отчётах.
- **Партиционирование по месяцам (`toYYYYMM(event_date)`):** ускоряет выборки по периоду и позволяет быстро удалять старые данные целыми партициями.
- **Политика `TTL`:** сырые события хранятся 180 дней, агрегированная витрина KPI — 365 дней.
- **Идемпотентность:** перед вставкой в `01_schema_and_load.sql` (`channels`, `campaigns`, `raw_ads_events`) и в `02_kpi_etl.sql` (`campaign_kpi`) выполняется `TRUNCATE TABLE`, поэтому повторный запуск скриптов не создаёт дубликатов.
- **Согласованность данных и воронка событий:** при генерации `raw_ads_events` даты событий вычисляются строго в диапазоне `[start_date, end_date]` соответствующей кампании через `JOIN` с `campaigns`, а распределение типов событий формирует корректную воронку (`conversions <= clicks <= impressions`) в каждый день каждой кампании.

## 3. ETL-логика и формулы KPI
Перенос данных выполняется запросом из `sql/02_kpi_etl.sql` с группировкой по `(campaign_id, event_date, channel_id)`.  
Для защиты от деления на ноль (`NaN` / `Inf`) во всех формулах используется функция `if(знаменатель = 0, 0.0, ...)`:
- `impressions` = `countIf(event_type = 'impression')`
- `clicks` = `countIf(event_type = 'click')`
- `conversions` = `countIf(event_type = 'conversion')`
- `ctr` (%) = `clicks * 100.0 / impressions`
- `cvr` (%) = `conversions * 100.0 / clicks`
- `cpa` = `spend / conversions`
- `roi` (%) = `(revenue - spend) * 100.0 / spend`

**Автоматизированные проверки качества (`sql/04_data_quality_checks.sql`):**
Все 6 проверок возвращают `anomalies_count = 0`:
1. `events_outside_campaign_dates` — события за пределами `[start_date, end_date]` кампании.
2. `channel_mismatch` — несоответствие `channel_id` между событием и кампанией.
3. `broken_funnel_daily` — нарушение воронки (`clicks > impressions` или `conversions > clicks`).
4. `duplicate_event_ids` — дубликаты `event_id` в `raw_ads_events`.
5. `invalid_kpi_values` — отрицательные значения, `NaN` или `Inf` в `campaign_kpi`.
6. `raw_vs_kpi_counts_diff` — расхождение сумм показов, кликов и конверсий между `raw_ads_events` и `campaign_kpi`.

## 4. Результаты системных проверок и оптимизации

Из `system.parts` (активные части):
- `raw_ads_events` (партиция `202612`): 1 активная часть, **15 000** строк, **240.02 KiB** на диске против **659.50 KiB** в несжатом виде (сжатие **2.75×**).
- `campaign_kpi` (партиция `202612`): 1 активная часть, **1.71 KiB** на диске против **4.80 KiB** в несжатом виде (сжатие **2.8×**).
- `channels` (5 строк) и `campaigns` (6 строк): по 1 активной части.

Из `system.merges`: **0** зависших или долгих слияний.  
Из `system.query_log`: все запросы завершились со статусом `QueryFinish` за **2–47 мс** (ETL-загрузка витрины из 15 000 сырых строк заняла **10 мс**).

## 5. Порядок воспроизведения
```bash
# 1. Запуск контейнера ClickHouse
docker run -d --name clickhouse-server -p 8123:8123 -p 9000:9000 yandex/clickhouse-server:latest

# 2. Последовательный запуск скриптов (флаг --multiquery позволяет выполнять несколько запросов за раз)
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/01_schema_and_load.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/02_kpi_etl.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/03_business_reports.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/04_data_quality_checks.sql
```