# Creator Data Pipeline (dbt)

> **dbt Core · Amazon RDS PostgreSQL · Medallion Architecture**

Welcome to the  Creator Data Pipeline! This project uses **dbt Core** to transform raw creator data (**Bronze**) into cleaned (**Silver**) and backend-ready (**Gold**) tables in Amazon RDS PostgreSQL. This automation follows the diagram : https://app.clickup.com/90181433115/whiteboards/2kzkpxrv-104158

---

## Prerequisites

Ensure the following tools are installed before you begin:

| Tool | Required | Notes |
|------|----------|-------|
| Python 3.8+ | Yes | Runtime for dbt Core |
| Git | Yes | For cloning the repository |

---

## Initial Setup

### Step 1 — Clone the Repository

```bash
git clone https://gitlab.com/Mekhma/creators_dbt_pipeline.git
cd creators_dbt_pipeline
```

### Step 2 — Create a Virtual Environment

**Windows (PowerShell):**
```powershell
python -m venv venv
.\venv\Scripts\activate
```

**Mac / Linux:**
```bash
python3 -m venv venv
source venv/bin/activate
```

### Step 3 — Install Dependencies

```bash
`pip install dbt-core dbt-postgres`
```

---

## Database Connection (The "Profile")

dbt stores credentials separately from code for security. You need to create a `profiles.yml` file in your home directory's `.dbt` folder.

**File location:**
- **Windows:** `%USERPROFILE%\.dbt\profiles.yml`
- **Mac/Linux:** `~/.dbt/profiles.yml`

Paste this configuration:

```yaml
_creators_pipeline_cloud:
  outputs:
    dev:
      dbname: 'creators_dbt'
      host: 'data-filtration.cuhp98oe4phe.us-west-2.rds.amazonaws.com'
      pass: 'dbt123'
      port: 5432
      schema: 'silver'
      threads: 1
      type: postgres
      user: 'dbt_user'
  target: dev
```

---

## Data Architecture

We follow the **Medallion Architecture** to ensure high-quality, reliable data at every stage:

```
Raw CSVs  ──►  Bronze (Sources)  ──►  Silver (Models)  ──►  Gold (Backend)
```

| Layer | Description | Example |
|-------|-------------|---------|
| 🥉 **Bronze** | Raw data imported from CSVs | `instagram_analyzed` |
| 🥈 **Silver** | Deduplicated records — keeps newest by `analyzed_date` | `silver_creators` |
| 🥇 **Gold** | Backend-ready — cleaned names, `@` removed, fields formatted | `gold_creators` |

---

## Running the Pipeline

### Quick Command Reference

| What it does | Command |
|--------------|---------|
| Test DB connection | `dbt debug` |
| Build / run all models | `dbt run` |
| Run data quality tests | `dbt test` |
| Rebuild everything from scratch | `dbt run --full-refresh` |
| Install packages | `dbt deps` |
| Generate documentation site | `dbt docs generate` |
| Launch docs in browser | `dbt docs serve` |

### 1. Verify Your Connection

```bash
dbt debug
```

### 2. Build the Tables

```bash
dbt run
```

### 3. Run Data Quality Tests

Ensures there are no duplicate handles or missing emails:

```bash
dbt test
```

### 4. Generate & View Documentation

dbt creates a website showing exactly how data flows through all models:

```bash
dbt docs generate
dbt docs serve
```

---

## 💡 Pro Tips for Beginners

**What is `ref()`?**
You'll see `{{ ref('silver_creators') }}` throughout the code. This tells dbt the execution order — it ensures Silver is always built before Gold automatically.

**Upsert Builds:**
Our models are upsert, meaning dbt processes new or updated rows since the last run. This keeps pipelines produce high quality latest data.

**Full Refresh:**
If you change the logic in a model and want to rebuild the entire table from scratch:

```bash
dbt run --full-refresh
```

---

## Troubleshooting

**Database Connection Error**
Your IP may not be whitelisted. Ask your manager to add your IP address to the Amazon RDS Security Group.

**Package Not Found Error**
If you see errors about missing packages, run:
```bash
dbt deps
```

---

* Incorporation · Creator Data Pipeline · Internal Documentation*