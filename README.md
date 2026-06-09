# Azure Data Factory Sales Pipeline

End-to-end incremental data pipeline on Azure: daily sales CSV files land in ADLS Gen2, ADF copies them to a Synapse SQL Pool staging table, a stored procedure upserts into the curated `sales_mart`, and Terraform provisions every resource from scratch.

## Architecture

```
ADLS Gen2 (raw/)
    │  daily CSV drop  (automated or upstream system)
    ▼
ADF — IngestSalesFromBlob pipeline
    │  Copy Activity (PolyBase → Synapse staging)
    ▼
Synapse SQL Pool (staging.sales_raw)
    │  TransformSales pipeline
    │  sp: upsert_sales_mart  →  MERGE INTO sales_mart
    │  sp: update_watermark
    ▼
Synapse SQL Pool (dbo.sales_mart)  ← Power BI / Looker
```

## Files

| Path | What it does |
|---|---|
| `pipelines/ingest_sales.json` | ADF pipeline: ADLS wildcard copy → Synapse staging, then triggers transform |
| `pipelines/transform_sales.json` | ADF pipeline: calls stored procedures to upsert and watermark |
| `sql/upsert_sales_mart.sql` | Synapse `MERGE INTO` logic + watermark update stored procedure |
| `terraform/main.tf` | Full IaC: resource group, ADLS Gen2, Synapse workspace + pool, ADF, RBAC, daily trigger |

## Quick Start

```bash
# 1. Provision infrastructure
cd terraform
terraform init
terraform apply -var="synapse_sql_password=<yourpassword>"

# 2. Import ADF pipeline definitions
az datafactory pipeline create \
  --factory-name <adf-name> \
  --resource-group <rg-name> \
  --name IngestSalesFromBlob \
  --pipeline @pipelines/ingest_sales.json

az datafactory pipeline create \
  --factory-name <adf-name> \
  --resource-group <rg-name> \
  --name TransformSales \
  --pipeline @pipelines/transform_sales.json

# 3. Create Synapse objects
sqlcmd -S <synapse-endpoint> -d <database> -i sql/upsert_sales_mart.sql
```

## Key design decisions

**PolyBase staging** — ADF uses PolyBase to load CSVs into Synapse, which is ~10× faster than row-by-row INSERT for large files.

**MERGE INTO** — Idempotent upsert handles late-arriving files and pipeline re-runs without duplicates.

**Watermark table** — `pipeline_watermarks` tracks the last successfully processed date per table. ADF reads this before deciding which partition to copy, enabling safe daily re-runs.

**Managed Identity RBAC** — ADF's system-assigned identity is granted `Storage Blob Data Contributor` on ADLS. No credentials stored in ADF linked services or pipeline parameters.
