// =====================================================================
// GCP Cost Intelligence - Power Query (M)
// Parameters (Manage Parameters > New, type Text):
//   BQ_Project = "<PROJECT_ID>"
//   BQ_Dataset = "<DATASET>"
// Each query below = one Blank Query, pasted in the Advanced Editor.
// =====================================================================


// ---------------------------------------------------------------------
// Fact_Cost
// Money in CLP: Currency.Type (fixed decimal, exact to 4 places).
// Money in USD and usage volumes: type number (amounts can be < 0.0001).
// ---------------------------------------------------------------------
let
    Source  = GoogleBigQuery.Database(),
    Project = Source{[Name = BQ_Project]}[Data],
    Dataset = Project{[Name = BQ_Dataset, Kind = "Schema"]}[Data],
    View    = Dataset{[Name = "vw_fact_daily_cost", Kind = "View"]}[Data],
    Typed   = Table.TransformColumnTypes(View, {
        {"usage_date", type date},
        {"gross_cost", Currency.Type}, {"promotional_credits", Currency.Type},
        {"discount_credits", Currency.Type}, {"net_cost", Currency.Type},
        {"gross_cost_usd", type number}, {"promotional_credits_usd", type number},
        {"discount_credits_usd", type number}, {"net_cost_usd", type number},
        {"storage_gib_month", type number}, {"compute_hours", type number},
        {"memory_gib_hours", type number}, {"data_gib", type number},
        {"request_count", type number}, {"line_items", Int64.Type}
    })
in
    Typed


// ---------------------------------------------------------------------
// Dim_Sku   (all text columns: no type step needed)
// ---------------------------------------------------------------------
let
    Source  = GoogleBigQuery.Database(),
    Project = Source{[Name = BQ_Project]}[Data],
    Dataset = Project{[Name = BQ_Dataset, Kind = "Schema"]}[Data],
    View    = Dataset{[Name = "vw_dim_sku", Kind = "View"]}[Data]
in
    View


// ---------------------------------------------------------------------
// Dim_Project
// ---------------------------------------------------------------------
let
    Source  = GoogleBigQuery.Database(),
    Project = Source{[Name = BQ_Project]}[Data],
    Dataset = Project{[Name = BQ_Dataset, Kind = "Schema"]}[Data],
    View    = Dataset{[Name = "vw_dim_project", Kind = "View"]}[Data]
in
    View
