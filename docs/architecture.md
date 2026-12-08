# Architecture

## Bronze table contract

The input relation is `bronze.detailed_creator_profiles`. The model `creator_jsonlprofiles` is the sanitize entry point and retains all source columns with `select *`; it filters only rows without an `id` or creator handle. The companion `creator_jsonlprofiles_extra` table also retains the complete wide row so post-level, social, location, enrichment, and operational columns are never dropped. Keeping both models wide is intentional because the supplied extracts have evolving headers and variable post columns; downstream models select only stable business fields.

## Lineage

`bronze.detailed_creator_profiles` feeds `creator_jsonlprofiles` and `creator_jsonlprofiles_extra`. The explicit `creator_jsonlprofiles_table3` model projects every supplied table-3 header as a separate column for downstream consumers. `stg_creators` keeps the latest non-empty creator handle record. `int_creator_enriched` applies the supplied business rules for cleaned names, geography fallbacks, pricing, and creator metadata. `gold_creators` is the stable consumer model in the `gold` schema.

## Table-3 contract

Table 3 contains the complete creator document: identity, profile, social links, niche, geography, engagement, content signals, risk flags, inferred demographics, and five pricing bands. The SQL model uses an explicit projection rather than `select *`, so a missing or renamed input column fails visibly during `dbt build` instead of silently losing data. The Python helper preserves the same 87 headers for TSV and JSONL files and emits null for absent values.

## CI/CD

`.github/workflows/dbt.yml` is the deployment gate. Pull requests parse and build the project; pushes to `main` additionally check source freshness. Configure the listed `DBT_*` values as GitHub Actions secrets, copy the example profile into the CI profile directory, and require the workflow to pass before merging. Production scheduling should invoke `scripts/run_pipeline.sh` from a protected runner or warehouse scheduler; run `dbt build --full-refresh` for intentional historical or structural rebuilds.

## Porting decisions

The original SQL Server views used `dbo`, `GO`, `ISNULL`, SQL Server regex limitations, and view-specific object names. This project uses dbt `source()`/`ref()`, PostgreSQL `coalesce`, `regexp_replace`, explicit casts, and incremental materialization. Source column names are intentionally accessed through `coalesce` so either the analyzed or marketplace payload can provide optional enrichment fields.

## Data contract

`username` is the natural key and must be non-null and unique after staging. Follower counts and prices are numeric and nonnegative. Country defaults to `US` only when the source provides no country signal; accepted-value tests warn rather than fail for new markets.

## Operational notes

The project expects a PostgreSQL-compatible warehouse. Run source freshness before a production build. Incremental gold loads use `source_updated_at`; use `dbt build --full-refresh` after structural changes or historical corrections. The supplied Python scripts remain ingestion utilities and should run before dbt, not inside model SQL.
