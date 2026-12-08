# CI/CD Deployment Guide

Complete guide to deploy the dbt creator analytics pipeline using GitHub Actions and production warehouse orchestration.

## GitHub Actions Workflow Setup

### 1. Repository Configuration

#### Add Secrets to Your Repository

Navigate to **Settings → Secrets and variables → Actions** and add these secrets:

| Secret Name | Description | Example |
|-------------|-------------|---------|
| `DBT_HOST` | PostgreSQL warehouse hostname | `warehouse.example.com` |
| `DBT_USER` | Database username | `dbt_user` |
| `DBT_PASSWORD` | Database password | `secure_password_123` |
| `DBT_DATABASE` | Target database name | `analytics_db` |
| `DBT_PORT` | PostgreSQL port (optional, default 5432) | `5432` |
| `DBT_SCHEMA` | Default dbt schema (optional) | `public` |
| `DBT_BRONZE_SCHEMA` | Bronze layer schema (optional) | `bronze` |
| `DBT_GEO_SCHEMA` | Geography reference schema (optional) | `geo` |

#### Protect the Main Branch

1. Go to **Settings → Branches → Add Rule**
2. Set branch name pattern to `main`
3. Enable:
   - ✅ Require a pull request before merging
   - ✅ Require approvals (recommended: 1)
   - ✅ Dismiss stale pull request approvals when new commits are pushed
   - ✅ Require status checks to pass before merging
   - ✅ Require branches to be up to date before merging
4. Select `dbt workflow` as required status check
5. Save

### 2. Workflow File Structure

The workflow is located at `.github/workflows/dbt.yml`:

```yaml
name: dbt workflow

on:
  push:
    branches: [main]
  pull_request:
    branches: [main]

jobs:
  dbt:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Set up Python
        uses: actions/setup-python@v4
        with:
          python-version: '3.11'

      - name: Install dbt
        run: |
          pip install dbt-postgres dbt-core

      - name: Create profiles directory
        run: mkdir -p ~/.dbt

      - name: Generate profiles.yml
        run: |
          cat > ~/.dbt/profiles.yml << 'EOF'
          creator_analytics:
            target: dev
            outputs:
              dev:
                type: postgres
                host: ${{ secrets.DBT_HOST }}
                port: ${{ secrets.DBT_PORT || 5432 }}
                user: ${{ secrets.DBT_USER }}
                password: ${{ secrets.DBT_PASSWORD }}
                dbname: ${{ secrets.DBT_DATABASE }}
                schema: ${{ secrets.DBT_SCHEMA || 'public' }}
                threads: 4
                keepalives_idle: 0
          EOF
          chmod 600 ~/.dbt/profiles.yml

      - name: dbt parse
        run: dbt parse

      - name: dbt deps
        run: dbt deps

      - name: dbt build
        run: dbt build --fail-fast

      - name: dbt test (if main)
        if: github.ref == 'refs/heads/main'
        run: dbt test

      - name: dbt source freshness (if main)
        if: github.ref == 'refs/heads/main'
        run: dbt source freshness
```

### 3. Pull Request Workflow

#### Developer Flow

1. **Create a branch from main:**
   ```bash
   git checkout main
   git pull origin main
   git checkout -b feature/add-new-creator-logic
   ```

2. **Make changes locally:**
   ```bash
   # Edit models, tests, macros, etc.
   make build  # Validate locally
   ```

3. **Commit and push:**
   ```bash
   git add models/ tests/ macros/
   git commit -m "Add creator enrichment for new market segment"
   git push origin feature/add-new-creator-logic
   ```

4. **Create a pull request** in GitHub:
   - Title: `Add creator enrichment for new market segment`
   - Description: Explain what changed and why
   - Link to any related issues

5. **Automated checks run** (parse, build, test):
   - Green checkmark = ready to merge
   - Red X = fix issues and push again

6. **Code review** and approval

7. **Merge to main** — workflow runs full pipeline including freshness checks

#### PR Template (Optional)

Create `.github/pull_request_template.md`:

```markdown
## Description
Brief summary of changes

## Type of Change
- [ ] New model
- [ ] Modified existing model
- [ ] Added test
- [ ] Updated documentation
- [ ] Other (specify)

## Models/Tests Added or Changed
- `models/staging/...`
- `tests/...`

## Testing
- [ ] Ran `make build` locally
- [ ] Ran `make test` locally
- [ ] Data quality checks pass

## Checklist
- [ ] Changes follow project conventions
- [ ] Documentation updated
- [ ] Tests added for new logic
- [ ] No credentials in code
```

## Production Deployment

### Option 1: Scheduled Orchestration (Recommended)

#### Using GitHub Actions Scheduler

Create `.github/workflows/dbt-scheduled.yml`:

```yaml
name: dbt scheduled build

on:
  schedule:
    - cron: '0 6 * * *'  # Daily at 6 AM UTC

jobs:
  dbt-build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Set up Python
        uses: actions/setup-python@v4
        with:
          python-version: '3.11'

      - name: Install dbt
        run: |
          pip install dbt-postgres dbt-core

      - name: Create profiles directory
        run: mkdir -p ~/.dbt

      - name: Generate profiles.yml
        run: |
          cat > ~/.dbt/profiles.yml << 'EOF'
          creator_analytics:
            target: prod
            outputs:
              prod:
                type: postgres
                host: ${{ secrets.DBT_HOST }}
                port: ${{ secrets.DBT_PORT || 5432 }}
                user: ${{ secrets.DBT_USER }}
                password: ${{ secrets.DBT_PASSWORD }}
                dbname: ${{ secrets.DBT_DATABASE }}
                schema: ${{ secrets.DBT_SCHEMA }}
                threads: 8
                keepalives_idle: 0
          EOF

      - name: Source freshness check
        run: dbt source freshness

      - name: Full refresh build
        if: github.event_name == 'schedule'
        run: dbt build --select state:modified+ --fail-fast

      - name: Run tests
        run: dbt test

      - name: Generate docs
        run: dbt docs generate

      - name: Notify on failure
        if: failure()
        uses: actions/github-script@v6
        with:
          script: |
            github.rest.issues.createComment({
              issue_number: context.issue.number,
              owner: context.repo.owner,
              repo: context.repo.repo,
              body: '❌ Scheduled dbt build failed. Check Actions log.'
            })
```

#### Using External Orchestrator (Airflow, Prefect, Dagster)

**Airflow DAG Example:**

```python
from airflow import DAG
from airflow.operators.bash import BashOperator
from datetime import datetime, timedelta

default_args = {
    'owner': 'data-team',
    'retries': 2,
    'retry_delay': timedelta(minutes=5),
    'start_date': datetime(2024, 1, 1),
}

with DAG(
    'dbt_creator_pipeline',
    default_args=default_args,
    schedule_interval='0 6 * * *',  # Daily at 6 AM
    catchup=False,
) as dag:

    freshness_check = BashOperator(
        task_id='source_freshness',
        bash_command='cd /path/to/dbt && dbt source freshness',
    )

    full_build = BashOperator(
        task_id='dbt_build',
        bash_command='cd /path/to/dbt && dbt build --fail-fast',
        retries=1,
    )

    run_tests = BashOperator(
        task_id='dbt_tests',
        bash_command='cd /path/to/dbt && dbt test',
    )

    freshness_check >> full_build >> run_tests
```

### Option 2: Manual Deployment

#### Local Run (for testing)

```bash
# Set environment variables
export DBT_HOST=warehouse.example.com
export DBT_USER=dbt_user
export DBT_PASSWORD=secure_password_123
export DBT_DATABASE=analytics_db

# Validate and build
make debug
make build

# Generate documentation
make docs
```

#### Remote Machine Deployment

1. **SSH into production runner:**
   ```bash
   ssh deploy@prod-runner.example.com
   ```

2. **Clone repository:**
   ```bash
   cd /opt/dbt-projects
   git clone https://github.com/your-org/dbt-creator-analytics.git
   cd dbt-creator-analytics
   ```

3. **Set up environment:**
   ```bash
   python3 -m venv venv
   source venv/bin/activate
   pip install dbt-postgres dbt-core dbt-utils
   ```

4. **Configure credentials:**
   ```bash
   mkdir -p ~/.dbt
   cat > ~/.dbt/profiles.yml << 'EOF'
   creator_analytics:
     target: prod
     outputs:
       prod:
         type: postgres
         host: warehouse.example.com
         port: 5432
         user: ${DBT_USER}
         password: ${DBT_PASSWORD}
         dbname: ${DBT_DATABASE}
         schema: public
         threads: 8
   EOF
   chmod 600 ~/.dbt/profiles.yml
   ```

5. **Export secrets (from secure vault):**
   ```bash
   export DBT_USER=$(vault kv get -field=username secret/dbt/prod)
   export DBT_PASSWORD=$(vault kv get -field=password secret/dbt/prod)
   export DBT_HOST=$(vault kv get -field=host secret/dbt/prod)
   export DBT_DATABASE=$(vault kv get -field=database secret/dbt/prod)
   ```

6. **Run pipeline:**
   ```bash
   cd /opt/dbt-projects/dbt-creator-analytics
   bash scripts/run_pipeline.sh
   ```

## Ingestion Before dbt (Python Pipeline)

### Table-3 Generation Script

The Python ingestion helper runs **before dbt** to materialize the complete creator document:

```bash
# Generate table-3 from TSV export
python3 scripts/generate_creator_table3.py \
  ./data/creators_export.tsv \
  ./data/creator_table3.jsonl

# Generate table-3 from JSONL
python3 scripts/generate_creator_table3.py \
  ./data/creators_export.jsonl \
  ./data/creator_table3.jsonl

# Load into warehouse (psql, psycopg2, or INSERT statement)
psql -h warehouse.example.com -U dbt_user -d analytics_db \
  -c "COPY bronze.creator_jsonlprofiles_table3 FROM stdin;" \
  < ./data/creator_table3.jsonl
```

### Full Ingestion + dbt Pipeline

Create `scripts/deploy_pipeline.sh`:

```bash
#!/bin/bash
set -euo pipefail

# Configuration
export DBT_HOST="${DBT_HOST:?Error: DBT_HOST not set}"
export DBT_USER="${DBT_USER:?Error: DBT_USER not set}"
export DBT_PASSWORD="${DBT_PASSWORD:?Error: DBT_PASSWORD not set}"
export DBT_DATABASE="${DBT_DATABASE:?Error: DBT_DATABASE not set}"

DATA_EXPORT="${DATA_EXPORT:-/data/creators_export.tsv}"
JSONL_OUTPUT="${JSONL_OUTPUT:-/tmp/creator_table3.jsonl}"
LOG_FILE="${LOG_FILE:-/var/log/dbt_pipeline.log}"

echo "$(date '+%Y-%m-%d %H:%M:%S') Starting creator analytics pipeline..." | tee -a "$LOG_FILE"

# Step 1: Generate table-3
echo "$(date '+%Y-%m-%d %H:%M:%S') [1/4] Generating table-3 from $DATA_EXPORT..." | tee -a "$LOG_FILE"
python3 scripts/generate_creator_table3.py "$DATA_EXPORT" "$JSONL_OUTPUT" 2>&1 | tee -a "$LOG_FILE"

# Step 2: Load table-3 into warehouse
echo "$(date '+%Y-%m-%d %H:%M:%S') [2/4] Loading table-3 into warehouse..." | tee -a "$LOG_FILE"
psql \
  -h "$DBT_HOST" \
  -U "$DBT_USER" \
  -d "$DBT_DATABASE" \
  -v ON_ERROR_STOP=1 \
  -c "TRUNCATE TABLE bronze.creator_jsonlprofiles_table3;" \
  -c "COPY bronze.creator_jsonlprofiles_table3 FROM stdin WITH (FORMAT json);" < "$JSONL_OUTPUT" 2>&1 | tee -a "$LOG_FILE"

# Step 3: Check source freshness
echo "$(date '+%Y-%m-%d %H:%M:%S') [3/4] Checking source freshness..." | tee -a "$LOG_FILE"
dbt source freshness 2>&1 | tee -a "$LOG_FILE"

# Step 4: Build dbt models
echo "$(date '+%Y-%m-%d %H:%M:%S') [4/4] Building dbt models..." | tee -a "$LOG_FILE"
dbt build --fail-fast 2>&1 | tee -a "$LOG_FILE"

echo "$(date '+%Y-%m-%d %H:%M:%S') Pipeline completed successfully." | tee -a "$LOG_FILE"
```

Run the complete pipeline:

```bash
bash scripts/deploy_pipeline.sh
```

## Monitoring & Alerts

### dbt Artifacts

After each run, inspect:

```bash
# Latest run manifest
ls -lh target/manifest.json

# Execution times
cat target/run_results.json | jq '.results[] | {name: .unique_id, timing}'

# Test results
cat target/run_results.json | jq '.results[] | select(.resource_type == "test")'
```

### Slack Notifications (GitHub Actions)

Add to `.github/workflows/dbt.yml`:

```yaml
- name: Notify Slack on success
  if: success()
  uses: slackapi/slack-github-action@v1
  with:
    payload: |
      {
        "text": "✅ dbt pipeline succeeded",
        "blocks": [
          {"type": "section", "text": {"type": "mrkdwn", "text": "*dbt Creator Analytics*\n✅ Build succeeded\n${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}"}}
        ]
      }
  env:
    SLACK_WEBHOOK_URL: ${{ secrets.SLACK_WEBHOOK_URL }}

- name: Notify Slack on failure
  if: failure()
  uses: slackapi/slack-github-action@v1
  with:
    payload: |
      {
        "text": "❌ dbt pipeline failed",
        "blocks": [
          {"type": "section", "text": {"type": "mrkdwn", "text": "*dbt Creator Analytics*\n❌ Build failed\n${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}"}}
        ]
      }
  env:
    SLACK_WEBHOOK_URL: ${{ secrets.SLACK_WEBHOOK_URL }}
```

### Warehouse Query Logging

Monitor dbt runs in the warehouse:

```sql
-- Check run timing by model
select
    model,
    count(*) as executions,
    avg(execution_time_ms) as avg_time_ms,
    max(execution_time_ms) as max_time_ms
from dbt_audit_logs
where execution_date >= now() - interval '7 days'
group by model
order by avg_time_ms desc;

-- Alert on failed builds
select
    run_id,
    model,
    error_message,
    execution_date
from dbt_audit_logs
where status = 'failed'
  and execution_date >= now() - interval '24 hours'
order by execution_date desc;
```

## Troubleshooting

### Common Issues

| Issue | Solution |
|-------|----------|
| `Password authentication failed` | Verify `DBT_USER`, `DBT_PASSWORD`, and `DBT_HOST` secrets |
| `source relation not found` | Ensure `bronze.detailed_creator_profiles` exists and is accessible |
| `model compilation failed` | Run `dbt parse --profiles-dir ~/.dbt` locally to debug |
| `freshness check timed out` | Increase warehouse timeout or reduce check frequency |
| `insufficient privileges` | Grant `dbt_user` SELECT on sources and CREATE on target schema |

### Debug Logs

```bash
# Verbose output
dbt build --debug

# Parse and show compiled SQL
dbt parse --select stg_creators --show

# Dry-run without execution
dbt build --select gold_creators --dry-run
```

## Rollback Procedure

If a production build fails:

1. **Check dbt run results:**
   ```bash
   dbt retry
   ```

2. **Revert last commit (if schema breaking):**
   ```bash
   git revert HEAD
   git push origin main
   ```

3. **Restart pipeline:**
   ```bash
   bash scripts/run_pipeline.sh
   ```

## Security Best Practices

- ✅ Never commit credentials or `.env` files
- ✅ Use GitHub Actions secrets for all sensitive data
- ✅ Rotate passwords quarterly
- ✅ Enable IP allowlisting on warehouse
- ✅ Use service accounts (not personal credentials)
- ✅ Audit warehouse access logs weekly
- ✅ Enforce SSL/TLS connections
- ✅ Use separate profiles for dev/prod environments
