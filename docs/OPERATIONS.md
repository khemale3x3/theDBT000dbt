# Operations & Maintenance Guide

Runbook for operating, maintaining, and troubleshooting the dbt creator analytics pipeline in production.

## Daily Operations

### Pre-Build Checklist

**Every morning before scheduled build:**

```bash
# 1. Check warehouse connectivity
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE -c "select 1;"

# 2. Verify source data freshness
dbt source freshness

# 3. Check disk space
df -h /var/log/dbt_pipeline.log

# 4. Verify data export file exists
ls -lh /data/creators_export.tsv
```

### Scheduled Build Execution

**Daily at 6 AM UTC:**

```bash
#!/bin/bash
# /opt/dbt-projects/run_daily_build.sh

set -euo pipefail
LOG_DIR="/var/log/dbt"
mkdir -p "$LOG_DIR"

LOG_FILE="$LOG_DIR/build_$(date +%Y%m%d_%H%M%S).log"

{
  echo "=== dbt build started at $(date) ==="

  cd /opt/dbt-projects/dbt-creator-analytics
  source venv/bin/activate

  # Source secrets from vault
  export DBT_HOST=$(aws ssm get-parameter --name /dbt/prod/host --query 'Parameter.Value' --output text)
  export DBT_USER=$(aws ssm get-parameter --name /dbt/prod/user --query 'Parameter.Value' --output text)
  export DBT_PASSWORD=$(aws ssm get-parameter --name /dbt/prod/password --query 'Parameter.Value' --output text --with-decryption)
  export DBT_DATABASE=$(aws ssm get-parameter --name /dbt/prod/database --query 'Parameter.Value' --output text)

  # Run pipeline
  bash scripts/deploy_pipeline.sh

  BUILD_STATUS=$?

  if [ $BUILD_STATUS -eq 0 ]; then
    echo "=== build succeeded ==="
    # Send success notification
    aws sns publish --topic-arn arn:aws:sns:us-east-1:123456789:dbt-alerts \
      --message "dbt build succeeded at $(date)" \
      --subject "✅ dbt pipeline success"
  else
    echo "=== build failed with status $BUILD_STATUS ==="
    # Send failure notification
    aws sns publish --topic-arn arn:aws:sns:us-east-1:123456789:dbt-alerts \
      --message "dbt build failed at $(date). Check $LOG_FILE" \
      --subject "❌ dbt pipeline failure"
    exit $BUILD_STATUS
  fi

} | tee -a "$LOG_FILE"
```

**Add to crontab:**

```bash
crontab -e

# Daily build at 6 AM UTC
0 6 * * * bash /opt/dbt-projects/run_daily_build.sh >> /var/log/dbt/cron.log 2>&1
```

### Post-Build Validation

```bash
#!/bin/bash
# /opt/dbt-projects/validate_build.sh

set -euo pipefail

echo "Validating dbt build..."

# Check row counts didn't drop dramatically
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select
  table_name,
  n_live_tup as row_count
from pg_stat_user_tables
where schemaname in ('gold', 'staging', 'intermediate')
order by schemaname, table_name;
SQL

# Check for null ratios in key columns
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select
  'gold_creators' as table_name,
  round(
    (select count(*) from gold_creators where username is null)::numeric /
    (select count(*) from gold_creators) * 100, 2
  ) as null_ratio_percent
where (select count(*) from gold_creators) > 0;
SQL

# Check latest update timestamp
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select
  max(ingested_at) as latest_ingestion,
  max(source_updated_at) as latest_source_update
from gold_creators;
SQL

echo "Validation complete."
```

## Troubleshooting

### Issue: Build Fails During `dbt parse`

**Symptom:** Error like `relation does not exist` or `column not found`

**Diagnosis:**

```bash
# Check YAML syntax
dbt parse --profiles-dir ~/.dbt

# Show compilation error detail
dbt parse --profiles-dir ~/.dbt --debug 2>&1 | tail -50

# Validate sources exist
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select table_name
from information_schema.tables
where table_schema = 'bronze'
  and table_type = 'BASE TABLE';
SQL
```

**Solution:**

1. Verify source tables exist in warehouse
2. Check `models/sources.yml` for correct schema/table names
3. Run `dbt source freshness` to validate connectivity
4. Check database permissions: `grant select on all tables in schema bronze to dbt_user;`

### Issue: Build Fails During `dbt build`

**Symptom:** Model SQL compilation or execution error

**Diagnosis:**

```bash
# Run single model to isolate
dbt build --select stg_creators --debug

# Show compiled SQL
dbt compile --select stg_creators

# View target/compiled/dbt/models/staging/stg_creators.sql

# Run model SQL directly in warehouse to find error
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE -f target/compiled/...sql
```

**Common causes:**

| Error | Cause | Fix |
|-------|-------|-----|
| `column "username" does not exist` | Source column name mismatch | Update source column in model or YAML |
| `permission denied for schema bronze` | User lacks privileges | `grant usage on schema bronze to dbt_user;` |
| `out of memory` | Result set too large | Add WHERE filter or use incremental model |
| `timeout` | Query too slow | Add index or optimize query logic |

### Issue: Tests Fail

**Symptom:** Red X on test execution

**Diagnosis:**

```bash
# Run specific test in verbose mode
dbt test --select stg_creators --debug

# View test SQL in target/compiled/tests/...
cat target/compiled/tests/assert_nonnegative_creator_metrics.sql

# Run test query directly
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select *
from stg_creators
where follower_count < 0;
SQL
```

**Example fix:**

If `follower_count < 0` test fails:

```sql
-- In stg_creators model
select
  creator_username,
  platform,
  abs(followers_count) as follower_count,  -- Coerce negative to absolute
  -- ... rest of columns
from creator_jsonlprofiles
```

### Issue: Source Freshness Check Fails

**Symptom:** Error like `freshness check failed` or `last loaded > 48 hours ago`

**Diagnosis:**

```bash
# Check source table timestamp
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select max(ingested_at) as last_update
from bronze.detailed_creator_profiles;
SQL

# Check how old the data is
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select
  max(ingested_at) as last_update,
  now() - max(ingested_at) as age
from bronze.detailed_creator_profiles;
SQL

# Check if import process is running
ps aux | grep python | grep generate_creator
```

**Solutions:**

1. **Data is truly stale:** Investigate upstream data export process
   ```bash
   # Check if export job succeeded
   ls -lh /data/creators_export.tsv
   stat /data/creators_export.tsv | grep Modify
   ```

2. **Data is fresh but timestamp not updating:** Update ingestion script
   ```sql
   -- Ensure ingestion script sets ingested_at
   insert into bronze.detailed_creator_profiles (...)
   values (...)
   on conflict (id) do update set ingested_at = now();
   ```

3. **Freshness threshold too strict:** Adjust freshness check
   ```yaml
   # models/sources.yml
   freshness:
     warn_after: {count: 36, period: hour}  # More lenient
     error_after: {count: 48, period: hour}
   ```

### Issue: Incremental Build Not Updating

**Symptom:** `gold_creators` row count not changing, data stale

**Diagnosis:**

```bash
# Check max source_updated_at in staging
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select max(source_updated_at) from stg_creators;
SQL

# Check unique_key constraint
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select * from gold_creators
where username in (select username from stg_creators limit 5);
SQL

# Check dbt run_results for upsert details
cat target/run_results.json | jq '.results[] | select(.name=="gold_creators")'
```

**Solutions:**

1. **Full refresh:** If incremental logic broken
   ```bash
   dbt build --select gold_creators --full-refresh
   ```

2. **Fix incremental WHERE clause:**
   ```sql
   -- gold_creators.sql
   {%- if is_incremental() -%}
   where source_updated_at >= (
     select coalesce(max(source_updated_at), '1970-01-01'::timestamp)
     from {{ this }}
   )
   {%- endif -%}
   ```

3. **Clear target and rebuild:**
   ```bash
   # Delete from gold_creators
   psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
   delete from gold_creators;
   SQL

   # Rebuild
   dbt build --select gold_creators --full-refresh
   ```

### Issue: High Build Time

**Symptom:** Pipeline takes > 10 minutes to complete

**Diagnosis:**

```bash
# Check dbt run_results for slow models
cat target/run_results.json | jq '.results[] | {name: .name, timing: .timing}'

# Check warehouse query logs for slow SQL
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select
  query,
  calls,
  total_time,
  mean_time
from pg_stat_statements
where query like '%creator%'
order by total_time desc
limit 10;
SQL

# Check for missing indexes
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
select schemaname, tablename, indexname, idx_scan
from pg_stat_user_indexes
order by idx_scan asc;
SQL
```

**Solutions:**

1. **Add missing indexes:**
   ```sql
   create index idx_creators_username on stg_creators(creator_username);
   create index idx_creators_platform on stg_creators(platform);
   ```

2. **Check query plan:**
   ```bash
   dbt compile --select stg_creators

   psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
   explain analyze
   select * from creator_jsonlprofiles
   where username is not null;
   SQL
   ```

3. **Reduce threads if warehouse overloaded:**
   ```yaml
   # profiles.yml
   creator_analytics:
     outputs:
       prod:
         threads: 4  # Reduce from 8
   ```

## Maintenance Tasks

### Weekly Tasks

**Monday morning:**

```bash
#!/bin/bash
# Weekly maintenance

echo "=== Weekly dbt maintenance ==="

# Check dbt version updates
pip list --outdated | grep -i dbt

# Validate all tests still pass
dbt test --profiles-dir ~/.dbt

# Generate fresh docs
dbt docs generate

# Check disk usage
du -sh target/ dbt_packages/

# Archive old logs
find /var/log/dbt -name "*.log" -mtime +30 -delete
```

### Monthly Tasks

**First Monday of month:**

```bash
# Full refresh of all models
dbt build --full-refresh

# Archive backups
aws s3 cp /backup/gold_creators_*.sql.gz s3://dbt-backups/archive/

# Review test coverage
dbt test --models @tag:critical

# Update dependencies
dbt deps --upgrade
```

### Quarterly Tasks

**Every 3 months:**

```bash
# Update dbt core and adapters
pip install --upgrade dbt-core dbt-postgres

# Review and update dbt_project.yml settings
# - Check vars values
# - Update project description
# - Review macro documentation

# Audit warehouse for unused tables/indexes
psql -h $DBT_HOST -U $DBT_USER -d $DBT_DATABASE << 'SQL'
-- Unused tables
select schemaname, tablename
from pg_stat_user_tables
where n_tup_ins + n_tup_upd + n_tup_del = 0
  and last_vacuum is null;

-- Unused indexes
select schemaname, tablename, indexname
from pg_stat_user_indexes
where idx_scan = 0;
SQL
```

## Performance Tuning

### Optimize `stg_creators` Deduplication

If deduplication is slow:

```sql
-- Add indexes to source
create index idx_bronze_username on bronze.creator_jsonlprofiles(username);
create index idx_bronze_user_name on bronze.creator_jsonlprofiles(user_name);
create index idx_bronze_source_updated on bronze.creator_jsonlprofiles(source_updated_at);

-- Cluster table on deduplication key
cluster bronze.creator_jsonlprofiles using idx_bronze_username;
```

### Optimize Geography Enrichment

```sql
-- Add indexes to reference tables
create index idx_geo_countries_name on geo_countries(country_name);
create index idx_geo_countries_iso on geo_countries(iso_country_code);

-- Denormalize frequently joined columns
alter table stg_creators add column geo_region varchar;
create index idx_geo_region on stg_creators(geo_region);
```

## Capacity Planning

### Disk Space

Expected growth:

- Bronze tables: +50 MB/day (87-column × 1M creators)
- Silver tables: +5 MB/day (dedup, compression)
- Gold tables: +5 MB/day (final dimension)
- **Monthly:** ~1.5 GB data + 500 MB indexes

**Retention:**

```bash
# Archive old bronze records every 3 months
delete from bronze.detailed_creator_profiles
where ingested_at < now() - interval '3 months';

# Vacuum to reclaim space
vacuum full analyze bronze.detailed_creator_profiles;
```

### Compute / Threads

Recommended thread count by warehouse size:

| Warehouse Size | Creators | Threads | Build Time |
|---|---|---|---|
| Small | < 100K | 2 | 5 min |
| Medium | 100K–1M | 4 | 3 min |
| Large | 1M–10M | 8 | 2 min |
| XL | > 10M | 16 | 1 min |

**Configure:**

```yaml
# profiles.yml
creator_analytics:
  outputs:
    prod:
      threads: 8
```

## Documentation

Keep docs up to date:

```bash
# Generate fresh docs
dbt docs generate

# Serve docs locally
dbt docs serve --profiles-dir ~/.dbt

# Push to S3 for sharing
aws s3 sync target/docs s3://dbt-docs/creator-analytics/
```

## Alerting & Monitoring

### Slack Integration

Add to GitHub Actions workflow:

```yaml
- name: Post status to Slack
  if: always()
  uses: slackapi/slack-github-action@v1
  with:
    payload: |
      {
        "text": "${{ job.status == 'success' && '✅' || '❌' }} dbt build ${{ job.status }}",
        "attachments": [
          {
            "text": "Build took ${{ job.duration }}s",
            "fields": [
              {"title": "Models", "value": "${{ env.MODELS_COUNT }}", "short": true},
              {"title": "Tests", "value": "${{ env.TESTS_COUNT }}", "short": true}
            ]
          }
        ]
      }
  env:
    SLACK_WEBHOOK_URL: ${{ secrets.SLACK_WEBHOOK_URL }}
```

### PagerDuty Integration

For critical failures:

```bash
# In deploy script, on failure:
curl -X POST https://events.pagerduty.com/v2/enqueue \
  -H 'Content-Type: application/json' \
  -d '{
    "routing_key": "'$PAGERDUTY_ROUTING_KEY'",
    "event_action": "trigger",
    "payload": {
      "summary": "dbt pipeline failed",
      "severity": "critical",
      "source": "dbt-creator-analytics"
    }
  }'
```

## Documentation Maintenance

Update documentation when:

- New models added
- Column names change
- Business logic updated
- Freshness thresholds adjusted
- New tests introduced
- Dependencies modified

Review and update quarterly.
