# theDBT000dbt

## dbt creator analytics pipeline

Production-oriented dbt Core project that ports the supplied creator ingestion and SQL Server view logic to PostgreSQL-compatible dbt models.

## What is included

- Bronze source contract for `bronze.detailed_creator_profiles`, with the complete wide row preserved.
- `bronze.creator_jsonlprofiles` is the sanitize-pipeline table; `bronze.creator_jsonlprofiles_extra` is the companion wide table retaining every additional source column.
- `bronze.creator_jsonlprofiles_table3` is the explicit 87-column table-3 contract from the supplied header and preserves the complete creator document.
- `scripts/generate_creator_table3.py` converts TSV or JSONL exports into complete table-3 JSONL documents, filling absent headers with null.
- Deduplicated staging, normalized intermediate, and incremental gold creator models.
- PostgreSQL-safe replacements for legacy SQL Server naming, regex, and null-handling patterns.
- Column documentation, freshness checks, uniqueness checks, nonnegative metric checks, and reusable macros.
- Environment-driven Python loader/analyzer scaffolding and a shell pipeline runner.

## Setup

1. Install dbt Core with the PostgreSQL adapter.
2. Copy `profiles.yml.example` to `~/.dbt/profiles.yml`.
3. Export `DBT_HOST`, `DBT_USER`, `DBT_PASSWORD`, `DBT_DATABASE`; optionally set `DBT_PORT`, `DBT_SCHEMA`, `DBT_BRONZE_SCHEMA`, and `DBT_GEO_SCHEMA`.
4. Ensure the bronze tables exist and match `models/sources.yml`.
5. Run `make debug`, then `make build`.

## Commands

```bash
make deps      # install packages if packages.yml is added
make debug     # validate profile and source connectivity
make build     # seed, source freshness, and build models
make test      # run dbt tests
make docs      # generate and serve docs locally
make pipeline  # run the complete pipeline script
make table3 INPUT=./data/creators.tsv OUTPUT=./data/creator_table3.jsonl
```


## CI/CD deployment

The GitHub Actions workflow at `.github/workflows/dbt.yml` runs `dbt deps`, `dbt parse`, source freshness on pushes, and `dbt build --fail-fast`. Add `DBT_HOST`, `DBT_USER`, `DBT_PASSWORD`, `DBT_DATABASE`, `DBT_SCHEMA`, `DBT_BRONZE_SCHEMA`, and `DBT_GEO_SCHEMA` as repository or environment secrets; the workflow creates its profile from `profiles.yml.example`. Protect `main` with the workflow as a required check, then deploy by merging a reviewed pull request. Schedule production refreshes with a separate scheduled workflow or your warehouse orchestrator, using `bash scripts/run_pipeline.sh` and the same secrets.

For local table-3 generation, use `make table3 INPUT=./data/creators.tsv OUTPUT=./data/creator_table3.jsonl`; the input header must contain the supplied table-3 columns. Do not commit credentials, `.env` files, `target/`, or `dbt_packages/`. See `docs/architecture.md` for lineage, contracts, and migration notes.
