#!/usr/bin/env bash
set -euo pipefail

: "${DBT_PROFILES_DIR:=$HOME/.dbt}"
export DBT_PROFILES_DIR

command -v dbt >/dev/null 2>&1 || { echo "dbt is required; install dbt-postgres first" >&2; exit 127; }

echo "[dbt] validating profile"
dbt debug

echo "[dbt] installing packages"
dbt deps

echo "[dbt] checking source freshness"
dbt source freshness

echo "[dbt] building models and tests"
dbt build --fail-fast "$@"
