# GCP Cost Intelligence · Power BI

An end-to-end analytics project on real Google Cloud billing data: **BigQuery SQL → star schema → Power Query → DAX → Power BI**. The report answers four questions a cloud owner actually asks: **what are we spending, where, why is it changing, and is our usage efficient?**

Every number in the report is reconciled back to the raw BigQuery billing export.

![Executive summary](docs/screenshots/01-executive-summary.png)

| | |
|---|---|
| ![Cost drivers](docs/screenshots/02-cost-drivers.png) | ![Unit economics](docs/screenshots/03-unit-economics.png) |

## What the analysis found

1. **Credit coverage fell from 62% to 23%** (Mar → Oct 2026): gross spend is stable, net cost rises because credits cover less each month.
2. **Credits cover the wrong services:** almost all credits go to Networking and Cloud Run; the three services driving net cost receive none.
3. **Concentration:** 3 of 12 services make up 87% of net cost.
4. **Storage growth is usage, not price:** volume grew 3.3× from May to Oct while cost per GiB-month fell 29% → recommended action: a retention policy for Artifact Registry.
5. **The April spike was a new workload**, not a price increase: the price-volume-mix analysis attributes it to new Compute Engine SKUs.

## Skills demonstrated

| Area | What's in this repo |
|---|---|
| **SQL (BigQuery)** | layered views (staging → star schema), `UNNEST` of nested credits, unit normalisation across 11 pricing units, deterministic dimensions with `ARRAY_AGG … ORDER BY … LIMIT 1`, 6 validation queries |
| **Data modelling** | star schema, marked date table, inactive relationships + `USERELATIONSHIP` for independent period comparison, disconnected parameter tables |
| **Power Query** | parameterised source, explicit typing (fixed decimal for money), Import vs DirectQuery reasoning |
| **DAX** | like-for-like time intelligence, run-rate forecast, robust anomaly detection (median-based), Top N + Other, metric switcher, **price-volume-mix decomposition per SKU**, dynamic text and formats |
| **Report design** | headline-first pages, a custom theme, dynamic titles, conditional colours, synced slicers, an About page documenting architecture and validation |

## Report pages

| Page | Question it answers |
|---|---|
| **Executive summary** | How much are we paying, where is the month heading, and what changed? |
| **Cost drivers** | Which services drive cost? Switch between net, gross and credits; Top N + Other; decomposition tree |
| **Unit economics** | Is cost growing because we use more or because units cost more? Price-volume-mix bridge between any two months |
| **About this report** | Architecture, validation and findings |

> Status: pages 1, 2, 4 and the About page are done · next: daily anomalies page, CLP/USD switch (see [Backlog](#backlog))
>
> Amounts are in **CLP**, the billing currency of the account.

---

## 1. Architecture

![Architecture](docs/architecture.png)

```
GCP Cloud Billing
  └─ BigQuery export: gcp_billing_export_resource_v1_<ACCOUNT>   (raw, one row per line item)
       └─ vw_billing_line_items     staging: cleaning + ALL business rules (single source of truth)
            ├─ vw_fact_daily_cost   fact: date × project × SKU × region × cost_type
            ├─ vw_dim_sku           dimension: one row per SKU
            └─ vw_dim_project       dimension: one row per project
                 └─ Power Query     parameterised source, column types (Import mode)
                      └─ Model      star schema + Calendar + selector tables
                           └─ DAX   measures in _Measures, by display folder
```

| Folder | Content |
|---|---|
| `sql/` | BigQuery views + validation queries |
| `powerquery/` | M code for the three queries |
| `dax/` | calculated tables and measures, one file per page / layer |
| `theme/` | report theme (import: View > Themes > Browse) |
| `report/` | the Power BI project (`.pbip`): report and semantic model as text files |
| `docs/` | architecture diagram (and the script that draws it), screenshots |

---

## 2. Build order (from scratch)

1. **BigQuery:** run the four `CREATE OR REPLACE VIEW` statements in `sql/01_gcp_billing_star_schema.sql`, in order (staging → fact → dim_sku → dim_project). Then run validation queries **a–f**.
2. **Power Query:** create parameters `BQ_Project` and `BQ_Dataset`, then the three queries in `powerquery/queries.m`. Choose **Import** mode.
3. **Model:** create the tables in `dax/01_model_tables.dax`, with the relationships and settings written under each one. Hide every `Fact_Cost` column except `region` and `cost_type`.
4. **Measures:** create the `_Measures` table (Enter data, empty), then run each `dax/0x_*.dax` file in the DAX query view → *Update model with changes*.
5. **Report settings:** File > Options > *Current file* > Regional settings: **English (United States)** for both import and format-string locale, and tick *Default display units "none"*.
6. **Theme:** import `theme/gcp_cost_theme.json`.

---

## 3. Data lineage

| Field | Export (raw) | Staging (`vw_billing_line_items`) | Fact / Dim | Power Query | DAX |
|---|---|---|---|---|---|
| `usage_date` | `usage_start_time` (UTC) | `DATE(usage_start_time, 'America/Los_Angeles')`, the invoice time zone | grouping key | `date` | active → `Calendar`; inactive → `Base Date`, `Compare Date` |
| `sku_id` | `sku.id` | `COALESCE(sku.id, 'N/A')` | key | text | `Fact_Cost` → `Dim_Sku` |
| `unit_family` | `usage.pricing_unit` | `CASE` mapping (see below) | dim: unit with most cost per SKU (deterministic) | text | `SELECTEDVALUE` in `[Unit Volume]`, `[Unit Label]` |
| volumes | `usage.amount_in_pricing_units` | converted to one unit per family | `SUM` | decimal | `SUM` → `[Unit Volume]` |
| `gross_cost` | `cost` (CLP) | renamed, **no rounding** | `SUM` | fixed decimal | `[Gross Cost]` |
| credits | `credits[]` (array, negative) | split: `PROMOTION` + `FREE_TIER` vs. all other types | `SUM` | fixed decimal | shown as positive |
| `net_cost` | — | `cost + credits` | `SUM` | fixed decimal | `[Net Cost]` |
| `*_usd` | `currency_conversion_rate` | `amount ÷ rate`, per line with GCP's daily rate | `SUM` | decimal | backlog: currency switch |

### Pricing unit → unit family

| Pricing unit | Family | Normalised unit | Conversion |
|---|---|---|---|
| gibibyte month | Storage | GiB-month | — |
| hour, minute, second | Compute time | hours | min ÷ 60, sec ÷ 3600 |
| gibibyte hour, gibibyte second | Memory time | GiB-hours | sec ÷ 3600 |
| gibibyte, tebibyte, mebibyte | Data processed / transferred | GiB | TiB × 1024, MiB ÷ 1024 |
| count | Requests and operations | count | — |
| month | Fixed monthly fees | (no volume) | — |

Note: summing daily GiB-month values over a month gives the **average GiB stored** in that month.

---

## 4. Validation

Every assumption in the model has a query that proves it. All are in `sql/01_gcp_billing_star_schema.sql`.

| Check | Proves | Expected |
|---|---|---|
| a | fact total = raw export total | difference ≈ 0 |
| b | every SKU in the fact exists in the dimension | 0 rows |
| c | monthly totals | match Billing console > Reports |
| d | what service "Invoice" contains | rounding lines only → label "Billing Adjustments" |
| e | every pricing unit with cost is mapped | nothing with cost in "Other" |
| f | no SKU spans two unit families | 0 rows |
| DAX | measures vs. BigQuery | monthly Net Cost identical; Top N + Other sums to the total |

### Lessons learned

- **`ANY_VALUE` in a dimension is only safe for attributes that are constant per key.** One SKU (Cloud Run functions CPU) was reported in both `second` and `hour`; `ANY_VALUE` picked a different family after a re-run, moving ~CLP 68/month between families. Fixed by converting units and choosing the dominant unit deterministically (check f).
- **Verify a transformation by rebuilding it by hand:** compute hours 1,332.11 + 68,131 s ÷ 3,600 + 100.57 min ÷ 60 = 1,352.7, the same as the view.
- **Profile bars as a test:** the share of non-empty rows across the five volume columns adds up to 100%, proving no row belongs to two families.
- **After changing a database view, refresh the whole model.** Close & Apply only reloads queries whose code changed; a stale `Dim_Sku` kept the old families.
- **Did the data change, or the logic?** Totals moving between runs were new days of data, not errors; always check that first.
- **Sync only slicers that mean the same on every page.** A synced slicer whose field was changed propagated the change to page 1 ("sync field changes" option).

---

## 5. Methodology: page definition

Every page is defined on paper before any DAX is written:

| # | Section | Question |
|---|---|---|
| 1 | Business question | What does the reader want to know? |
| 2 | Audience and decision | Who reads it, and what will they do with it? |
| 3 | Key message | What should the headline say, and how is it calculated? |
| 4 | Scope and rules | Which data, grain, cost basis, caveats? |
| 5 | Controls | What can the user change? |
| 6 | Content | Which visuals, and what does each one answer? |
| 7 | Data requirements | Tables and measures, in build order (layers) |
| 8 | Validation | How do we prove the numbers are right? |

Measures are then built **in layers**, each tested in the DAX query view before the next: controls → context → periods → analysis → text.

### Page 4 definition: Unit Economics

1. **Question:** is cost growing because we use more, or because each unit costs more?
2. **Audience:** engineering manager / finance; decide between optimising usage and optimising price.
3. **Key message:** "[Family] volume grew X from [base] to [compare] while cost per [unit] fell Y%", plus a verdict naming the largest effect. Calculated, never hard-coded; guarded against reversed or empty periods.
4. **Scope:** one unit family at a time; gross cost (price before credits); **whole months only** (month vs month needs no normalisation; partial-period comparisons live on page 1); CLP.
5. **Controls:** unit family (single select, page-only), base month and compare month (independent date tables, complete months only), project and year (synced).
6. **Content:** headline and verdict; 4 KPIs (volume, cost per unit, gross cost, main driver); volume by month and cost per unit by month with the compared months highlighted; price-volume-mix waterfall.
7. **Layers:** A controls · B unit context · C periods · D PVM · E text (`dax/05_page4_unit_economics.dax`).
8. **Validation:** DAX family totals = BigQuery; Volume + Mix + Rate + SKU changes = cost(compare) − cost(base), exactly (Storage Sep→Oct: 67.13 = 67.13).

**Price-volume-mix, per SKU within one unit family:**

| Effect | Question | Formula |
|---|---|---|
| Volume | did we use more units? | (V1 − V0) × R0, with R0 the base average rate |
| Mix | did we shift to cheaper or pricier SKUs? | Σ v1ᵢ·r0ᵢ − V1 × R0 |
| Rate | did the same SKUs change price? | C1 − Σ v1ᵢ·r0ᵢ |
| SKU changes | did SKUs appear or disappear? | cost of SKUs present in only one month |

**Known limitations**
- *Requests and operations* (pricing unit `count`) mixes very different things (storage operations, function invocations, networking counts), so its average cost per request is not meaningful; its changes show up mostly as Mix.
- Unit prices are in CLP, so part of the *Rate* effect can be exchange-rate movement, not a GCP price change (see backlog: exchange-rate analysis).

---

## 6. Findings so far

1. **Credit coverage fell from 62% (Mar) to 23% (Oct 2026).**
2. **Credits cover the wrong services:** almost all credits go to Networking and Cloud Run, while Artifact Registry, Dataflow and Compute Engine, the top net-cost drivers, receive none.
3. **Concentration:** 3 of 12 services make up about 87% of net cost.
4. **Storage is the only line growing every month:** storage volume grew 3.3× from May to Oct while cost per GiB-month fell 29%; the PVM attributes the growth to usage volume. Action: a retention and cleanup policy for Artifact Registry.
5. **Hidden offsetting effects:** Storage Sep→Oct rose CLP 67 = volume +84, mix −54, rate +37. A two-way split would have shown "price −17" and hidden that a cheaper SKU mix offset higher unit prices.
6. **The April spike was new workload, not price:** Compute Mar→Apr is dominated by *SKU changes* (+1,580): Compute Engine vCPU SKUs did not exist in March.
7. **Anomalies:** April and June net cost were more than 2× the median month (Compute Engine VM instances).

---

## 7. Design decisions

- **Star schema in SQL, not in DAX:** business rules live in one staging view, so every downstream object inherits them.
- **Pacific Time dates:** totals reconcile with GCP invoices.
- **Robust anomaly rule:** ratio to the median month, not mean ± 2σ; with few months, outliers inflate the mean and σ and hide each other.
- **Like-for-like MoM:** an open month is compared with the same days of the previous month.
- **Forecast on complete days only:** the latest day in the export is always partial.
- **Disconnected selector tables** for metric, Top N, PVM steps; **independent date tables** with inactive relationships for period comparison (SQLBI DAX Patterns).
- **Whole months for period comparison:** a more flexible date-range version (with month-equivalent normalisation) was designed and dropped; the extra flexibility was not worth 10 more measures.
- **Text generation rules:** the verb carries the direction and the number is always positive ("fell 41%", never "grew −41%"); multipliers above 2× ("grew 3.3×"); "while" when volume and price move in opposite directions.
- **Import mode:** small daily data; a type step in Power Query makes the fact table ineligible for DirectQuery anyway.
- **`FORMAT(..., "en-US")`** in every text measure, so labels don't depend on the viewer's locale.

---

## Backlog

- [x] Page 4: Unit Economics with price-volume-mix
- [ ] Remove the old `Cost per …` measures (net-based) if no page uses them; `Unit Rate` replaces them
- [ ] Currency switcher CLP / USD (`dax/90_backlog_currency_switch.dax`)
- [ ] Exchange-rate impact analysis (needs the switcher)
- [ ] **Before publishing:** amounts are CLP but formatted with "$"
- [ ] Page 3: daily anomalies with control bands and drill-through
- [ ] Page 5: About this report (architecture, model, this README's findings)
