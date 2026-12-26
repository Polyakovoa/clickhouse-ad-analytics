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
3. Заполнить справочники и сгенерировать 15 000 рекламных событий (`impression`, `click`, `conversion`).
4. Реализовать ETL-перенос из `raw_ads_events` в `campaign_kpi` с защитой от деления на ноль.
5. Подготовить 5 обязательных бизнес-отчётов и проверить оптимизацию через системные таблицы ClickHouse.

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

**Сверка данных (`raw_ads_events` vs `campaign_kpi`):** полное совпадение по всем показателям: `12 750` показов, `1 800` кликов, `450` конверсий, расходы `55 851`, выручка `1 620 000`.  
**Проверка инвариантов (`campaign_kpi`, 60 строк):** `neg_counts = 0`, `neg_money = 0`, `bad_float_kpi = 0`.

## 4. Результаты системных проверок и оптимизации

Из `system.parts` (активные части):
- `raw_ads_events` (партиция `202612`): 1 активная часть, **15 000** строк, **240.02 KiB** на диске против **659.50 KiB** в несжатом виде (сжатие **2.75×**).
- `campaign_kpi` (партиция `202612`): 1 активная часть, **60** строк, **1.71 KiB** на диске против **4.80 KiB** в несжатом виде (сжатие **2.8×**).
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
```