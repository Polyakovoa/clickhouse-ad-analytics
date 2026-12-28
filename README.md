# ClickHouse Ad Analytics DWH

![ClickHouse](https://img.shields.io/badge/ClickHouse-MergeTree-FFCC01?style=flat-square&logo=clickhouse&logoColor=black)
![Docker](https://img.shields.io/badge/Docker-2496ED?style=flat-square&logo=docker&logoColor=white)
![SQL](https://img.shields.io/badge/SQL-OLAP-4479A1?style=flat-square)
![TTL](https://img.shields.io/badge/Storage-Partitioning%20%26%20TTL-orange?style=flat-square)

Аналитическое хранилище данных (DWH) на базе **ClickHouse** (Docker) для сбора рекламных событий, расчёта ключевых маркетинговых KPI (**CTR, CVR, CPA, ROI**) и быстрого ответа на регулярные бизнес-вопросы.

В проекте реализованы идемпотентная загрузка справочников и 15 000 согласованных событий (с сохранением воронки `impression → click → conversion` в пределах дат кампаний), ETL-пайплайн с защитой от деления на ноль, оптимизация хранения (**`LowCardinality`**, помесячное партиционирование, **`TTL`**), отдельный скрипт проверок качества данных (DQ Checks) и диагностика через системные таблицы ClickHouse.

## Архитектура данных

```mermaid
flowchart LR
    subgraph SRC["Справочники (MergeTree)"]
        direction TB
        c1["channels (5 каналов)"]
        c2["campaigns (6 кампаний)"]
    end

    subgraph RAW["Сырые события (MergeTree)"]
        r1["raw_ads_events (15 000 событий)<br/>PARTITION BY toYYYYMM(event_date)<br/>TTL 180 DAY · LowCardinality"]
    end

    subgraph MART["Витрина KPI (MergeTree)"]
        m1["campaign_kpi<br/>CTR · CVR · CPA · ROI<br/>PARTITION BY toYYYYMM(event_date)<br/>TTL 365 DAY"]
    end

    subgraph BI["Аналитика и контроль"]
        b1["5 бизнес-отчётов:<br/>ROI · CPA · CTR < 1% ·<br/>Динамика · Бюджет"]
        q1["DQ Checks:<br/>04_data_quality_checks.sql"]
    end

    RAW -->|ETL: 02_kpi_etl.sql| MART
    SRC --> BI
    MART --> BI
```

### Ключевые проектные решения
- **Движок `MergeTree()`:** колоночное хранение с поддержкой партиционирования, `ORDER BY`-индекса и политики `TTL`.
- **`LowCardinality(String)`:** словарное кодирование для полей с малым числом уникальных значений (`channel_type`, `target_audience`, `event_type`, `device`, `country`).
- **Порядок `ORDER BY`:** `(campaign_id, event_date, channel_id, ...)` — заточен под основные фильтры и группировки маркетинговых отчётов.
- **Управление историей (`TTL`):** автоматическая очистка сырых событий через 180 дней, агрегированной витрины KPI — через 365 дней.
- **Идемпотентность:** `TRUNCATE TABLE` перед повторной загрузкой справочников, сырых событий и витрины `campaign_kpi` исключает появление дублей.

## Контроль качества и производительность

| Показатель | Результат |
|---|---|
| Сверка `raw_ads_events` vs `campaign_kpi` | `12 750` показов · `1 800` кликов · `450` конверсий · `55 851` spend · `1 620 000` revenue (100% совпадение) |
| Сжатие `raw_ads_events` (`system.parts`) | `240.02 KiB` на диске vs `659.50 KiB` несжатых (**2.75×**, 1 активная часть) |
| Сжатие `campaign_kpi` (`system.parts`) | `1.71 KiB` на диске vs `4.80 KiB` несжатых (**2.8×**, 1 активная часть) |
| Время выполнения запросов (`system.query_log`) | `2–47 мс` (ETL-загрузка 15 000 строк — `10 мс`) |
| DQ Checks (`04_data_quality_checks.sql`) | `0` событий вне дат кампаний, `0` нарушений воронки, `0` дублей `event_id`, `0` `NaN`/`Inf` |

## Структура репозитория

```text
├── sql/
│   ├── 01_schema_and_load.sql     # БД, 4 таблицы, TRUNCATE, справочники и 15 000 событий
│   ├── 02_kpi_etl.sql             # Идемпотентная ETL-агрегация и расчёт KPI в campaign_kpi
│   ├── 03_business_reports.sql    # 5 обязательных бизнес-отчётов
│   └── 04_data_quality_checks.sql # Автоматизированные проверки качества и согласованности данных
├── docs/
│   └── report.md                  # Подробный отчёт (архитектура, формулы KPI, system.*)
└── README.md
```

## Быстрый старт

```bash
# 1. Запуск контейнера ClickHouse
docker run -d --name clickhouse-server -p 8123:8123 -p 9000:9000 yandex/clickhouse-server:latest

# 2. Последовательный запуск SQL-скриптов (флаг --multiquery позволяет выполнять несколько запросов за раз)
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/01_schema_and_load.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/02_kpi_etl.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/03_business_reports.sql
docker exec -i clickhouse-server clickhouse-client --multiquery < sql/04_data_quality_checks.sql
```

Подробное обоснование архитектуры, формул KPI и результаты проверок `system.parts`, `system.merges`, `system.query_log` — в [`docs/report.md`](docs/report.md).

---

**Автор:** Поляков Олег Андреевич · [GitHub](https://github.com/Polyakovoa)