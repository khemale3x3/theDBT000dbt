# Detailed Architecture Guide

Comprehensive technical architecture documenting the dbt creator analytics pipeline, data flows, transformation logic, and design decisions.

## System Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                    Data Ingestion & Loading                     │
│  (Python scripts, external APIs, partner feeds)                 │
│  scripts/generate_creator_table3.py (87-column contract)        │
└──────────────────────┬──────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────────┐
│                     BRONZE Layer (Raw)                          │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │ bronze.detailed_creator_profiles (raw source)            │   │
│  │ - All columns from source export                         │   │
│  │ - No transformations or filters                          │   │
│  │ - Audit columns: ingested_at, source_updated_at          │   │
│  └──────────────────────────────────────────────────────────┘   │
│           │                 │                     │             │
│           ▼                 ▼                     ▼             │
│  ┌─────────────┐  ┌──────────────────┐  ┌──────────────────┐    │
│  │ jsonl       │  │ extra wide       │  │ table3 explicit  │    │
│  │ profiles    │  │ columns preserved│  │ 87-column        │    │
│  │             │  │                  │  │ contract         │    │
│  └─────────────┘  └──────────────────┘  └──────────────────┘    │
└────────────────────────┬────────────────────────────────────────┘
                         │
         ┌───────────────┴───────────────┐
         │                               │
         ▼                               ▼
┌──────────────────────────────┐  ┌──────────────────────────────┐
│  SILVER Layer (Cleansed)     │  │  REFERENCE Tables            │
│  ┌────────────────────────┐  │  │  (geo, enrichment lookup)    │
│  │ stg_creators           │  │  │                              │
│  │ - Deduplicate by       │  │  │ ┌──────────────────────────┐ │
│  │   creator_username     │  │  │ │ geo_countries            │ │
│  │ - Latest non-empty     │  │  │ │ geo_states               │ │
│  │   handle               │  │  │ │ geo_cities               │ │
│  │ - Type coercion        │  │  │ │                          │ │
│  │ - Null-safe defaults   │  │  │ └──────────────────────────┘ │
│  │                        │  │  │                              │
│  │ Columns:               │  │  │ Used for:                    │
│  │ - creator_username     │  │  │ - Geography fallbacks        │
│  │ - platform             │  │  │ - Country/state/city lookup  │
│  │ - follower_count       │  │  │ - Timezone enrichment        │
│  │ - engagement_rate      │  │  │ - Market segmentation        │
│  │ - source_updated_at    │  │  │                              │
│  │ - ingested_at          │  │  │                              │
│  └────────────────────────┘  │  │                              │
└──────────────┬───────────────┘  └──────────────────────────────┘
               │
               ▼
┌──────────────────────────────┐
│  GOLD Layer (Analytics)      │
│  ┌────────────────────────┐  │
│  │ int_creator_enriched   │  │
│  │ (intermediate model)   │  │
│  │ - Apply all business   │  │
│  │   rules                │  │
│  │ - Geo fallbacks        │  │
│  │ - Price normalization  │  │
│  │ - Name cleaning        │  │
│  │ - Risk classification  │  │
│  │                        │  │
│  │ Columns:               │  │
│  │ - clean_creator_name   │  │
│  │ - normalized_country   │  │
│  │ - price_usd_normalized │  │
│  │ - creator_classification│ │
│  │ - risk_flags_summary   │  │
│  └────────────────────────┘  │
│           │                   │
│           ▼                   │
│  ┌────────────────────────┐  │
│  │ gold_creators          │  │
│  │ (incremental table)    │  │
│  │                        │  │
│  │ Materialized as:       │  │
│  │ incremental            │  │
│  │ unique_key: username   │  │
│  │ on_schema_change:      │  │
│  │ fail                   │  │
│  │                        │  │
│  │ Final output for:      │  │
│  │ - Marketplace frontend │  │
│  │ - Analytics dashboards │  │
│  │ - Reporting            │  │
│  │ - Data exports         │  │
│  └────────────────────────┘  │
└──────────────────────────────┘
         │
         ├─► Data export API
         ├─► BI tool (Looker, Tableau)
         ├─► Downstream ML pipeline
         └─► Reporting cache
```

## Data Transformation Layers

### Layer 1: Bronze (Raw Ingestion)

**Purpose:** Preserve the complete raw data without transformation or filtering.

**Tables:**

1. **`bronze.detailed_creator_profiles`** — Source of truth
   - Contains all columns from ingestion export
   - No schema enforcement (schema-on-read)
   - Supports evolving headers (new columns added without pipeline breaking)
   - Materialized as: TABLE (full copy)
   - Freshness check: 24 hours

2. **`bronze.creator_jsonlprofiles`** — Sanitize entry point
   ```sql
   select *
   from bronze.detailed_creator_profiles
   where not (username is null or username = '')
     and not (platform is null or platform = '')
   ```
   - Filters invalid rows (missing identity)
   - Retains 100% of columns from source
   - Materialized as: TABLE
   - Purpose: Enable downstream models to validate source without schema assumptions

3. **`bronze.creator_jsonlprofiles_extra`** — Wide column preservation
   - Same as `creator_jsonlprofiles` but includes schema fingerprint
   - Retains **every** non-standard column that may appear in enrichment exports
   - Example: `enrichment_source_v2`, `api_call_timestamp`, etc.
   - Materialized as: TABLE
   - Purpose: Archive evolving enrichment payloads

4. **`bronze.creator_jsonlprofiles_table3`** — Explicit 87-column contract
   ```sql
   select
     username,
     platform,
     creator_full_name,
     email,
     bio,
     -- ... all 87 declared columns
     profile_picture_url,
     followers_count,
     engagement_rate,
     -- ... (see DATA_EXAMPLES.md for complete list)
     pricing_greater_than_5_minutes
   from bronze.creator_jsonlprofiles
   where username is not null
   ```
   - Materialized as: TABLE
   - Contract enforced: All 87 columns explicitly projected
   - Missing columns default to NULL
   - Purpose: Provide the complete creator document for analytics

### Layer 2: Silver (Cleansed & Deduplicated)

**Purpose:** Clean, normalize, and deduplicate the raw data while retaining traceability.

**Tables:**

**`staging.stg_creators`** — Deduplicated creator records

Logic:
```sql
with ranked as (
  select
    coalesce(
      nullif(trim(lower(username)), ''),
      nullif(trim(lower(user_name)), '')
    ) as creator_username,
    platform,
    followers_count,
    engagement_rate,
    country,
    primary_niche,
    source_updated_at,
    ingested_at,
    row_number() over (
      partition by
        coalesce(
          nullif(trim(lower(username)), ''),
          nullif(trim(lower(user_name)), '')
        )
      order by source_updated_at desc nulls last
    ) as row_num
  from {{ ref('creator_jsonlprofiles') }}
  where username is not null or user_name is not null
)
select
  creator_username,
  platform,
  followers_count,
  engagement_rate,
  coalesce(country, 'US') as country,
  primary_niche,
  source_updated_at,
  ingested_at
from ranked
where row_num = 1
```

**Key Decisions:**
- **Deduplication key:** `creator_username` (normalized by platform+username)
- **Latest-wins:** Rows are ordered by `source_updated_at` DESC, so the most recent record wins
- **Fallback fields:** Uses `coalesce(username, user_name)` to support both column names in evolving source
- **Country default:** Missing country defaults to `US` (common marketplace assumption)
- **No null usernames:** Filters out rows without identity

**Contracts:**
- `creator_username` is NOT NULL and UNIQUE
- `follower_count` >= 0
- `engagement_rate` between 0 and 1 (or null)

### Layer 3: Intermediate (Business Rules Applied)

**Purpose:** Apply business rules, enrichment, and normalization.

**Tables:**

**`intermediate.int_creator_enriched`** — Normalized creator profile

Logic (pseudocode):

```
Input: stg_creators (deduplicated stage)
       geo_countries (reference)

1. Name Cleaning:
   - Trim whitespace
   - Replace invalid characters
   - Handle special UTF-8 characters
   - Lowercase platform identifiers

2. Geography Enrichment:
   - Look up country → ISO code, timezone, region
   - Fallback: country || state || city to city lookup
   - If city not found, default to country centroid (lat/long)
   - If country not found, default to US

3. Niche Classification:
   - Parse primary_niche
   - Validate against accepted values
   - Flag mismatches as risky

4. Pricing Normalization:
   - Convert pricing_15_seconds → USD
   - Handle currency codes
   - Validate price >= 0
   - Flag suspicious pricing (e.g., $0 for macro creators)

5. Risk Scoring:
   - engagement_rate < 0.1% → low engagement risk
   - engagement_volatility > 0.5 → high volatility risk
   - posting_frequency_days > 30 → inactive risk
   - Combine risk flags

6. Metadata:
   - pipeline_version = git commit hash
   - transform_timestamp = now()
```

**Example transformation:**

```sql
select
  stg.creator_username as username,
  stg.platform,
  initcap(trim(stg.creator_full_name)) as clean_creator_name,
  stg.followers_count,
  stg.engagement_rate,

  -- Geography enrichment
  coalesce(
    gc.iso_country_code,
    'US'
  ) as normalized_country,
  coalesce(
    gc.region,
    'North America'
  ) as region,

  -- Pricing
  case
    when stg.pricing_15_seconds is null then 0
    when stg.pricing_15_seconds < 0 then 0
    else round(stg.pricing_15_seconds::numeric, 2)
  end as price_usd_normalized,

  -- Risk scoring
  case
    when stg.engagement_rate < 0.001 then 'low_engagement'
    when stg.engagement_volatility > 0.5 then 'high_volatility'
    when stg.posting_frequency_days > 30 then 'dormant'
    else 'normal'
  end as risk_classification,

  stg.source_updated_at,
  stg.ingested_at,
  current_timestamp as transform_timestamp
from {{ ref('stg_creators') }} stg
left join {{ ref('geo_countries') }} gc
  on upper(stg.country) = gc.country_name
```

### Layer 4: Gold (Analytics-Ready)

**Purpose:** Provide stable, query-optimized dimension for analytics and reporting.

**Tables:**

**`gold.gold_creators`** — Final consumer model

Materialization:
- Type: `incremental`
- Unique key: `username`
- On schema change: `fail`
- Full refresh: Monthly or on structural changes

Logic:

```sql
{{
  config(
    materialized='incremental',
    unique_key='username',
    on_schema_change='fail',
    incremental_strategy='merge',
    merge_update_columns=['*']
  )
}}

select
  ie.username,
  ie.platform,
  ie.clean_creator_name,
  ie.followers_count,
  ie.engagement_rate,
  ie.normalized_country as country,
  ie.region,
  ie.primary_niche as niche,
  ie.price_usd_normalized as price_usd,
  ie.risk_classification,
  case
    when ie.followers_count >= 1000000 then 'mega'
    when ie.followers_count >= 100000 then 'macro'
    when ie.followers_count >= 10000 then 'mid'
    when ie.followers_count >= 1000 then 'micro'
    else 'nano'
  end as tier,
  ie.transform_timestamp,
  ie.source_updated_at,
  ie.ingested_at
from {{ ref('int_creator_enriched') }} ie

{% if execute %}
  {% if is_incremental() %}
    where ie.source_updated_at >= (select max(ingested_at) from {{ this }})
  {% endif %}
{% endif %}
```

**Indexes (recommended):**

```sql
create index idx_gold_creators_username on gold.gold_creators(username);
create index idx_gold_creators_country on gold.gold_creators(country);
create index idx_gold_creators_niche on gold.gold_creators(niche);
create index idx_gold_creators_tier on gold.gold_creators(tier);
create index idx_gold_creators_followers on gold.gold_creators(followers_count desc);
```

## Data Contracts & Validation

### Schema Contracts

**`stg_creators` contract:**

```yaml
models:
  - name: stg_creators
    columns:
      - name: creator_username
        tests:
          - not_null
          - unique
      - name: follower_count
        tests:
          - not_null
          - nonnegative:
              max_value: 1000000000
      - name: engagement_rate
        tests:
          - expression_is_true:
              expression: "engagement_rate between 0 and 1 or engagement_rate is null"
```

**`gold_creators` contract:**

```yaml
models:
  - name: gold_creators
    config:
      contract:
        enforced: true
    columns:
      - name: username
        data_type: varchar
        tests:
          - not_null
          - unique
      - name: platform
        data_type: varchar
      - name: followers_count
        data_type: numeric
        tests:
          - not_null
          - nonnegative
      - name: price_usd
        data_type: numeric
        tests:
          - not_null
          - nonnegative
      - name: country
        data_type: varchar
        tests:
          - accepted_values:
              values: ['US', 'CA', 'GB', 'AU', 'IN']
              config:
                severity: warn
```

### Freshness Checks

```yaml
sources:
  - name: bronze
    database: analytics_db
    schema: bronze
    tables:
      - name: detailed_creator_profiles
        loaded_at_field: ingested_at
        freshness:
          warn_after: {count: 24, period: hour}
          error_after: {count: 48, period: hour}
        description: Raw source of creator profiles
```

**Interpretation:**
- If data hasn't updated in 24 hours → warning
- If data hasn't updated in 48 hours → error (fail build)
- Run freshness check before each production build

### Data Quality Tests

**Generic tests (dbt-utils):**

```yaml
models:
  - name: gold_creators
    tests:
      - dbt_utils.expression_is_true:
          expression: "followers_count >= 0"
      - dbt_utils.accepted_values:
          column: tier
          values: ['nano', 'micro', 'mid', 'macro', 'mega']
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - username
            - platform
```

**Singular tests (custom SQL):**

```sql
-- tests/assert_gold_usernames_unique.sql
select username, count(*)
from {{ ref('gold_creators') }}
group by username
having count(*) > 1
```

```sql
-- tests/assert_nonnegative_creator_metrics.sql
select *
from {{ ref('gold_creators') }}
where followers_count < 0
  or price_usd < 0
```

## Macros & Helper Functions

### `generate_schema_name` Macro

```sql
{% macro generate_schema_name(custom_schema_name, node) -%}
  {%- set default_schema = var('dbt_schema', 'public') -%}
  {%- if custom_schema_name is none -%}
    {{ default_schema }}
  {%- else -%}
    {%- if target.name == 'dev' -%}
      {{ target.schema }}_{{ custom_schema_name }}
    {%- else -%}
      {{ custom_schema_name }}
    {%- endif -%}
  {%- endif -%}
{%- endmacro %}
```

**Behavior:**
- **Local dev:** Schema = `dbt_dev_staging` (custom_schema_name = "staging")
- **Production:** Schema = `staging` (uses custom_schema_name directly)

### Example: Niche Classification Macro

```sql
{% macro classify_niche(niche_column) %}
  case
    when {{ niche_column }} ilike '%lifestyle%' then 'lifestyle'
    when {{ niche_column }} ilike '%fashion%' then 'fashion'
    when {{ niche_column }} ilike '%beauty%' then 'beauty'
    when {{ niche_column }} ilike '%travel%' then 'travel'
    when {{ niche_column }} ilike '%tech%' then 'tech'
    else 'other'
  end
{% endmacro %}
```

## Materialization Strategy

| Layer | Model | Materialization | Refresh | Reason |
|-------|-------|-----------------|---------|--------|
| Bronze | `creator_jsonlprofiles` | table | Never | Source is truth; no transformation |
| Bronze | `creator_jsonlprofiles_extra` | table | Never | Archive for schema evolution |
| Bronze | `creator_jsonlprofiles_table3` | table | Never | Full 87-column contract snapshot |
| Silver | `stg_creators` | view | Every run | Lightweight; dedup always fresh |
| Intermediate | `int_creator_enriched` | table | Every run | Enrichment changes frequently |
| Gold | `gold_creators` | incremental | Every run | Incremental for scale; upsert on key |

## Lineage & Dependencies

```
Source: bronze.detailed_creator_profiles
  ├─ depends on: external API / batch export
  └─ freshness: 24h

Bronze models:
  ├─ creator_jsonlprofiles (sanitize)
  ├─ creator_jsonlprofiles_extra (wide)
  └─ creator_jsonlprofiles_table3 (87-col)

Reference tables:
  ├─ geo_countries
  ├─ geo_states
  └─ geo_cities

Silver models:
  └─ stg_creators
     ├─ depends on: creator_jsonlprofiles
     ├─ depends on: creator_jsonlprofiles_table3
     └─ deduplicates by username

Intermediate models:
  └─ int_creator_enriched
     ├─ depends on: stg_creators
     ├─ depends on: geo_countries
     └─ applies business rules

Gold models:
  └─ gold_creators
     ├─ depends on: int_creator_enriched
     ├─ unique_key: username
     ├─ materialization: incremental
     └─ consumers: dashboards, APIs
```

## Performance Considerations

### Query Optimization

**Bronze tables (OLAP read-optimized):**
```sql
-- Create columnstore indexes for analytics scans
create index idx_creators_tier_niche
  on gold_creators (tier, niche)
  include (followers_count, engagement_rate);

-- Partitioning by country for large tables
partition by range (followers_count) (
  partition p_nano values less than (1000),
  partition p_micro values less than (10000),
  partition p_mid values less than (100000),
  partition p_macro values less than (1000000),
  partition p_mega values less than (maxvalue)
);
```

**Incremental builds:**
```sql
-- Use source_updated_at to avoid full table scans
where source_updated_at >= (select max(ingested_at) from {{ this }})
```

### Build Times

Typical execution:

| Model | Time | Strategy |
|-------|------|----------|
| stg_creators | 2s | View (no materialization) |
| int_creator_enriched | 15s | Table join with geo reference |
| gold_creators | 30s | Incremental merge (full on cold start) |
| All tests | 45s | Parallel execution |
| **Total** | **~2 min** | Full pipeline |

## Disaster Recovery

### Backup Strategy

```bash
# Daily export of gold layer
pg_dump -h warehouse -U dbt_user -d analytics_db \
  --schema gold \
  --compress \
  -f backup_gold_$(date +%Y%m%d).sql.gz

# Retention: 30 days
find . -name "backup_gold_*.sql.gz" -mtime +30 -delete
```

### Rollback Procedure

1. **If model has bug:** Revert commit, fix, re-merge
2. **If data is corrupted:** Restore from daily backup and re-run pipeline
3. **If schema breaks:** Use `dbt build --full-refresh` to rebuild from scratch

## Security & Access Control

**Database roles:**

```sql
create role dbt_user;
grant usage on schema bronze to dbt_user;
grant select on all tables in schema bronze to dbt_user;
grant usage on schema public to dbt_user;
grant all on schema staging to dbt_user;
grant all on schema intermediate to dbt_user;
grant all on schema gold to dbt_user;
```

**Row-level security (optional):**

```sql
alter table gold_creators enable row level security;

create policy gold_creators_access on gold_creators
  as permissive
  for select
  to authenticated_user
  using (country in (select allowed_countries from user_permissions));
```

## Monitoring & Observability

### Logging

dbt generates artifacts for monitoring:

- `target/manifest.json` — Complete project graph
- `target/run_results.json` — Execution times and test results
- `dbt.log` — Detailed execution logs

### Metrics

Track in your warehouse:

```sql
create table dbt_pipeline_metrics as
select
  'gold_creators' as model,
  count(*) as row_count,
  max(ingested_at) as latest_update,
  current_timestamp as recorded_at
from gold_creators;
```

### Alerting

Recommended alerts:

- Build fails (Slack/PagerDuty)
- Freshness check fails
- Row count drops > 10%
- Null ratio increases
- Build time increases > 2x

## Migration Path from SQL Server

**Original SQL Server views:**
- `dbo.vw_creator_classificte` → `int_creator_enriched`
- `dbo.vw_geocountries` → `geo_countries` reference table
- `dbo.vw_geostates` → `geo_states` reference table
- `dbo.gold_backend_creators` → `gold_creators`

**Key adaptations:**
- `ISNULL()` → `coalesce()`
- `CAST AS INT` → `::integer` (PostgreSQL)
- `DATEADD()` → `now() + interval '...'`
- `CREATE VIEW` → `{{ ref() }}` dbt model
- Stored procedures → dbt macros or Python scripts
