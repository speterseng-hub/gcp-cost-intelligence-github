-- =====================================================================
-- GCP Billing Analytics - BigQuery semantic layer
-- Source: Cloud Billing detailed (resource-level) export
--
--   Layer 1 - Staging
--     vw_billing_line_items   one row per export line, cleaned + business rules
--
--   Layer 2 - Star schema (what Power BI loads)
--     vw_fact_daily_cost      grain: date x project x SKU x region x cost_type
--     vw_dim_sku              one row per SKU
--     vw_dim_project          one row per project
--
-- Design notes
--   * Dates in Pacific Time: Cloud Billing reports and invoices use PT, not UTC,
--     so totals reconcile with the Billing console.
--   * No ROUND() at row level: rounding before SUM causes drift. Round in the report.
--   * Credits split by nature: promotional (free money) vs discounts (pricing).
--   * Amounts in billing currency (CLP) and in USD, converted per line with GCP's daily rate.
--   * Usage normalised by pricing unit: GiB, GiB-month and hours are never mixed.
--   * All business rules live in the staging view only (single source of truth).
--
-- Before running: find and replace the placeholders
--   <PROJECT_ID>          your GCP project
--   <DATASET>             the BigQuery dataset holding the billing export
--   <BILLING_ACCOUNT_ID>  the suffix of your export table (e.g. 012345_ABCDEF_678901)
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1) STAGING: cleaned line items
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW `<PROJECT_ID>.<DATASET>.vw_billing_line_items` AS
WITH src AS (
  SELECT
    e.*,
    -- Credits come as negative amounts
    (SELECT IFNULL(SUM(c.amount), 0)
       FROM UNNEST(e.credits) AS c
      WHERE c.type IN ('PROMOTION', 'FREE_TIER'))            AS promotional_credits,
    (SELECT IFNULL(SUM(c.amount), 0)
       FROM UNNEST(e.credits) AS c
      WHERE c.type IS NULL
         OR c.type NOT IN ('PROMOTION', 'FREE_TIER'))        AS discount_credits
  FROM `<PROJECT_ID>.<DATASET>.gcp_billing_export_resource_v1_<BILLING_ACCOUNT_ID>` AS e
)
SELECT
  -- Time ------------------------------------------------------------
  DATE(usage_start_time, 'America/Los_Angeles')                    AS usage_date,
  invoice.month                                                    AS invoice_month,

  -- Project ---------------------------------------------------------
  COALESCE(project.id, '(unassigned)')                             AS project_id,
  COALESCE(project.name, 'Billing account level')                 AS project_name,

  -- Service & SKU ---------------------------------------------------
  service.id                                                       AS service_id,
  service.description                                              AS service_name,
  COALESCE(sku.id, 'N/A')                                          AS sku_id,
  sku.description                                                  AS sku_description,

  CASE
    WHEN service.description = 'Invoice'                           THEN 'Billing Adjustments'  -- rounding errors, taxes, credits notes
    WHEN service.description LIKE '%BigQuery%'                     THEN 'BigQuery'
    WHEN service.description LIKE '%Compute Engine%'               THEN 'Compute Engine'
    WHEN service.description LIKE '%Cloud Storage%'                THEN 'Cloud Storage'
    WHEN service.description LIKE '%Kubernetes%'
      OR service.description LIKE '%GKE%'                          THEN 'Kubernetes Engine'
    WHEN service.description LIKE '%Cloud SQL%'                    THEN 'Cloud SQL'
    WHEN service.description LIKE '%Cloud Run%'                    THEN 'Cloud Run'
    WHEN service.description LIKE '%Cloud Functions%'              THEN 'Cloud Functions'
    WHEN service.description LIKE '%Dataflow%'                     THEN 'Dataflow'
    WHEN service.description LIKE '%Pub/Sub%'                      THEN 'Pub/Sub'
    WHEN service.description LIKE '%Logging%'
      OR service.description LIKE '%Monitoring%'
      OR service.description LIKE '%Stackdriver%'                  THEN 'Logging & Monitoring'
    WHEN service.description LIKE '%Networking%'
      OR service.description LIKE '%VPC%'
      OR service.description LIKE '%Load Balancing%'               THEN 'Networking'
    WHEN service.description LIKE '%Firebase%'                     THEN 'Firebase'
    WHEN service.description LIKE '%Vertex AI%'
      OR service.description LIKE '%Gemini%'
      OR service.description LIKE '%Machine Learning%'             THEN 'AI / ML'
    ELSE service.description
  END                                                              AS service_category,

  CASE
    -- BigQuery
    WHEN service.description LIKE '%BigQuery%' AND sku.description LIKE '%Analysis%'                                   THEN 'Query Processing'
    WHEN service.description LIKE '%BigQuery%' AND sku.description LIKE '%Storage%' AND sku.description LIKE '%Active%' THEN 'Active Storage'
    WHEN service.description LIKE '%BigQuery%' AND sku.description LIKE '%Storage%' AND sku.description LIKE '%Long%'   THEN 'Long-term Storage'
    WHEN service.description LIKE '%BigQuery%' AND sku.description LIKE '%Streaming%'                                  THEN 'Streaming Inserts'
    -- Compute Engine
    WHEN service.description LIKE '%Compute Engine%' AND sku.description LIKE '%Instance%'  THEN 'VM Instances'
    WHEN service.description LIKE '%Compute Engine%' AND sku.description LIKE '%Storage%'   THEN 'Persistent Disk'
    WHEN service.description LIKE '%Compute Engine%' AND sku.description LIKE '%Network%'   THEN 'Network'
    WHEN service.description LIKE '%Compute Engine%' AND sku.description LIKE '%Licensing%' THEN 'Licensing'
    -- Cloud Storage
    WHEN service.description LIKE '%Cloud Storage%' AND sku.description LIKE '%Standard%' THEN 'Standard Storage'
    WHEN service.description LIKE '%Cloud Storage%' AND sku.description LIKE '%Nearline%' THEN 'Nearline Storage'
    WHEN service.description LIKE '%Cloud Storage%' AND sku.description LIKE '%Coldline%' THEN 'Coldline Storage'
    WHEN service.description LIKE '%Cloud Storage%' AND sku.description LIKE '%Archive%'  THEN 'Archive Storage'
    WHEN service.description LIKE '%Cloud Storage%' AND sku.description LIKE '%Download%' THEN 'Egress'
    -- Kubernetes
    WHEN service.description LIKE '%Kubernetes%' AND sku.description LIKE '%Cluster%'   THEN 'Cluster Management'
    WHEN service.description LIKE '%Kubernetes%' AND sku.description LIKE '%Autopilot%' THEN 'Autopilot'
    ELSE sku.description
  END                                                              AS resource_type,

  -- Labels ----------------------------------------------------------
  (SELECT value FROM UNNEST(labels) WHERE key = 'user_email'  LIMIT 1) AS label_user,
  (SELECT value FROM UNNEST(labels) WHERE key = 'team'        LIMIT 1) AS label_team,
  (SELECT value FROM UNNEST(labels) WHERE key = 'environment' LIMIT 1) AS label_environment,
  (SELECT value FROM UNNEST(labels) WHERE key = 'cost_center' LIMIT 1) AS label_cost_center,
  ARRAY_TO_STRING(ARRAY(SELECT CONCAT(key, ':', value) FROM UNNEST(labels)), ', ') AS all_labels,

  -- Usage -----------------------------------------------------------
  usage.amount                                                     AS usage_amount,
  usage.unit                                                       AS usage_unit,
  usage.amount_in_pricing_units                                    AS usage_pricing_amount,
  usage.pricing_unit                                               AS pricing_unit,

  -- Unit family: every pricing unit present in the export is mapped (see check e)
  CASE
    WHEN usage.pricing_unit = 'gibibyte month'                          THEN 'Storage'
    WHEN usage.pricing_unit IN ('hour', 'minute', 'second')             THEN 'Compute time'
    WHEN usage.pricing_unit IN ('gibibyte hour', 'gibibyte second')     THEN 'Memory time'
    WHEN usage.pricing_unit IN ('gibibyte', 'tebibyte', 'mebibyte')     THEN 'Data processed / transferred'
    WHEN usage.pricing_unit = 'count'                                   THEN 'Requests and operations'
    WHEN usage.pricing_unit = 'month'                                   THEN 'Fixed monthly fees'
    ELSE 'Other'
  END                                                              AS unit_family,

  -- Volumes normalised to ONE unit per family
  CASE usage.pricing_unit
    WHEN 'gibibyte month' THEN usage.amount_in_pricing_units
  END                                                              AS storage_gib_month,
  CASE usage.pricing_unit
    WHEN 'hour'   THEN usage.amount_in_pricing_units
    WHEN 'minute' THEN usage.amount_in_pricing_units / 60
    WHEN 'second' THEN usage.amount_in_pricing_units / 3600
  END                                                              AS compute_hours,
  CASE usage.pricing_unit
    WHEN 'gibibyte hour'   THEN usage.amount_in_pricing_units
    WHEN 'gibibyte second' THEN usage.amount_in_pricing_units / 3600
  END                                                              AS memory_gib_hours,
  CASE usage.pricing_unit
    WHEN 'gibibyte' THEN usage.amount_in_pricing_units
    WHEN 'tebibyte' THEN usage.amount_in_pricing_units * 1024
    WHEN 'mebibyte' THEN usage.amount_in_pricing_units / 1024
  END                                                              AS data_gib,
  CASE usage.pricing_unit
    WHEN 'count' THEN usage.amount_in_pricing_units
  END                                                              AS request_count,

  -- Cost ------------------------------------------------------------
  cost_type,                                                       -- regular | tax | adjustment | rounding_error
  cost                                                             AS gross_cost,
  promotional_credits,
  discount_credits,
  cost + promotional_credits + discount_credits                    AS net_cost,
  ARRAY_TO_STRING(ARRAY(SELECT CONCAT(c.name, ': ', CAST(ROUND(c.amount, 2) AS STRING))
                          FROM UNNEST(credits) AS c), ', ')        AS credit_details,
  currency,
  currency_conversion_rate,                                        -- billing currency units per 1 USD

  -- USD amounts, converted per line with GCP's own daily rate
  SAFE_DIVIDE(cost, currency_conversion_rate)                      AS gross_cost_usd,
  SAFE_DIVIDE(promotional_credits, currency_conversion_rate)       AS promotional_credits_usd,
  SAFE_DIVIDE(discount_credits, currency_conversion_rate)          AS discount_credits_usd,
  SAFE_DIVIDE(cost + promotional_credits + discount_credits,
              currency_conversion_rate)                            AS net_cost_usd,

  -- Location & resource ---------------------------------------------
  COALESCE(NULLIF(location.region, ''), NULLIF(location.location, ''), 'global') AS region,
  location.location                                                AS location,
  location.country                                                 AS country,
  location.zone                                                    AS zone,
  resource.name                                                    AS resource_name,
  resource.global_name                                             AS resource_global_name

FROM src;


-- ---------------------------------------------------------------------
-- 2) FACT: daily cost
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW `<PROJECT_ID>.<DATASET>.vw_fact_daily_cost` AS
SELECT
  usage_date,
  project_id,
  sku_id,
  region,
  cost_type,
  SUM(gross_cost)            AS gross_cost,
  SUM(promotional_credits)   AS promotional_credits,
  SUM(discount_credits)      AS discount_credits,
  SUM(net_cost)              AS net_cost,
  SUM(gross_cost_usd)          AS gross_cost_usd,
  SUM(promotional_credits_usd) AS promotional_credits_usd,
  SUM(discount_credits_usd)    AS discount_credits_usd,
  SUM(net_cost_usd)            AS net_cost_usd,
  SUM(storage_gib_month)     AS storage_gib_month,
  SUM(compute_hours)         AS compute_hours,
  SUM(memory_gib_hours)      AS memory_gib_hours,
  SUM(data_gib)              AS data_gib,
  SUM(request_count)         AS request_count,
  COUNT(*)                   AS line_items
FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
GROUP BY usage_date, project_id, sku_id, region, cost_type;


-- ---------------------------------------------------------------------
-- 3) DIM SKU  (category -> service -> resource type -> SKU)
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW `<PROJECT_ID>.<DATASET>.vw_dim_sku` AS
WITH by_unit AS (
  SELECT sku_id, pricing_unit, unit_family,
         SUM(gross_cost) AS cost,
         COUNT(*)        AS line_count
  FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
  GROUP BY sku_id, pricing_unit, unit_family
),
dominant AS (
  -- deterministic: the unit carrying the most cost (then most lines, then name)
  SELECT
    sku_id,
    ARRAY_AGG(STRUCT(pricing_unit, unit_family)
              ORDER BY cost DESC, line_count DESC, pricing_unit
              LIMIT 1)[OFFSET(0)] AS d
  FROM by_unit
  GROUP BY sku_id
),
descriptors AS (
  -- constant per SKU, so ANY_VALUE is safe here
  SELECT
    sku_id,
    ANY_VALUE(sku_description)   AS sku_description,
    ANY_VALUE(service_id)        AS service_id,
    ANY_VALUE(service_name)      AS service_name,
    ANY_VALUE(service_category)  AS service_category,
    ANY_VALUE(resource_type)     AS resource_type
  FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
  GROUP BY sku_id
)
SELECT
  x.*,
  dominant.d.pricing_unit AS pricing_unit,
  dominant.d.unit_family  AS unit_family,
  -- short label for slicers and an explicit display order
  CASE dominant.d.unit_family
    WHEN 'Storage'                      THEN 'Storage'
    WHEN 'Compute time'                 THEN 'Compute'
    WHEN 'Memory time'                  THEN 'Memory'
    WHEN 'Requests and operations'      THEN 'Requests'
    WHEN 'Data processed / transferred' THEN 'Data'
    WHEN 'Fixed monthly fees'           THEN 'Fixed fees'
    ELSE 'Other'
  END AS unit_family_label,
  CASE dominant.d.unit_family
    WHEN 'Storage'                      THEN 1
    WHEN 'Compute time'                 THEN 2
    WHEN 'Memory time'                  THEN 3
    WHEN 'Requests and operations'      THEN 4
    WHEN 'Data processed / transferred' THEN 5
    WHEN 'Fixed monthly fees'           THEN 6
    ELSE 7
  END AS unit_family_order
FROM descriptors AS x
JOIN dominant USING (sku_id);


-- ---------------------------------------------------------------------
-- 4) DIM PROJECT
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW `<PROJECT_ID>.<DATASET>.vw_dim_project` AS
SELECT
  project_id,
  ANY_VALUE(project_name) AS project_name
FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
GROUP BY project_id;


-- ---------------------------------------------------------------------
-- 5) Validation queries (run after creating the views)
-- ---------------------------------------------------------------------
-- a) Fact total must match the raw export (difference ~0)
SELECT
  (SELECT SUM(net_cost)
     FROM `<PROJECT_ID>.<DATASET>.vw_fact_daily_cost`) AS fact_net,
  (SELECT SUM(cost + IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0))
     FROM `<PROJECT_ID>.<DATASET>.gcp_billing_export_resource_v1_<BILLING_ACCOUNT_ID>`) AS raw_net;

-- b) Every SKU in the fact exists in the dimension (expect 0 rows)
SELECT DISTINCT f.sku_id
FROM `<PROJECT_ID>.<DATASET>.vw_fact_daily_cost` AS f
LEFT JOIN `<PROJECT_ID>.<DATASET>.vw_dim_sku` AS d USING (sku_id)
WHERE d.sku_id IS NULL;

-- c) Monthly totals to reconcile with Billing console > Reports
SELECT
  FORMAT_DATE('%Y-%m', usage_date)                        AS month,
  ROUND(SUM(gross_cost), 2)                               AS gross_cost,
  ROUND(SUM(promotional_credits + discount_credits), 2)   AS credits,
  ROUND(SUM(net_cost), 2)                                 AS net_cost
FROM `<PROJECT_ID>.<DATASET>.vw_fact_daily_cost`
GROUP BY month
ORDER BY month;

-- d) What is behind service 'Invoice'? (confirms the 'Billing Adjustments' label)
SELECT service_name, sku_description, cost_type, ROUND(SUM(gross_cost), 2) AS gross_cost
FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
WHERE service_name = 'Invoice'
GROUP BY 1, 2, 3
ORDER BY gross_cost DESC;

-- e) Pricing-unit inventory: every unit with cost must map to a family other than 'Other'
SELECT pricing_unit, unit_family,
       COUNT(DISTINCT sku_id)    AS skus,
       ROUND(SUM(gross_cost), 2) AS gross_cost
FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
GROUP BY 1, 2
ORDER BY gross_cost DESC;

-- f) SKUs whose rows fall into more than one unit FAMILY (expect 0 rows)
--    Two units in the same family (e.g. second | hour) are fine: they are converted.
SELECT sku_id, ANY_VALUE(sku_description) AS sku_description,
       STRING_AGG(DISTINCT unit_family, ' | ') AS families
FROM `<PROJECT_ID>.<DATASET>.vw_billing_line_items`
GROUP BY sku_id
HAVING COUNT(DISTINCT unit_family) > 1;
