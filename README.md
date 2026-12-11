# BIS 527 project data pipeline

Builds the database for our project on maternal and congenital syphilis in
Brazilian municipalities, 2013–2024. One command downloads the public data,
loads it into a DuckDB database, and checks it.

## Setup (once)

Needs Python 3.10 or newer and conda.

```bash
git clone https://github.com/ChristineBi/bis527-final-project.git
cd bis527-final-project
conda create -n bis527 python=3.12 -y
conda activate bis527
pip install -r requirements.txt
```

To get teammates' later changes: `git pull`.

## Run

```bash
conda activate bis527
python run_pipeline.py          # all steps, about 10-20 minutes
python -m pytest -q             # data checks
```

You can also run one step at a time, for example
`python run_pipeline.py tabnet`. Each run writes a log to `logs/`.

| Step | What it does |
|------|--------------|
| `tabnet` | Downloads counts from DATASUS TabNet: syphilis in pregnancy and congenital syphilis by mother's municipality of residence and year of diagnosis (SINAN), live births by mother's municipality of residence and year (SINASC), and congenital cases by prenatal care and by when the mother was diagnosed. Raw responses are kept in `data/raw/tabnet/` with a manifest of every query. |
| `boundaries` | Downloads municipal boundaries (2022) with the geobr package and adds each municipality's health region (2023) from `data/reference/health_regions_2023.csv`. |
| `build` | Loads everything into `db/syphilis.duckdb` and saves the analysis panel as `data/processed/panel.csv`. |
| `check` | Writes `data/processed/check_report.txt`: yearly national totals, the 2024 totals next to the Ministry's bulletin, and how many counts could not be placed in a municipality. |
| `region` | Builds the health-region-year panel (`data/shared/region_panel.csv`) with its checks (`data_checks.csv`) and exclusions log (`exclusions_log.csv`). See `docs/data_dictionary.md`. |

## Why TabNet

TabNet is the Ministry of Health's own tabulation site, and it counts
confirmed cases the same way the national syphilis bulletin does. When we
built this, its 2024 case totals matched the 2025 bulletin exactly: 89,724
cases in pregnancy and 24,443 congenital cases.

Births: the bulletin lists 2,537,576 live births for 2024, but that is the
SINASC count for 2023. The bulletin divided 2024 cases by 2023 births,
probably because 2024 births were not final yet. We use each year's own
births (2,389,325 in 2024), so our 2024 rates are higher than the
bulletin's (for example 37.6 instead of 35.4 per 1,000 for syphilis in
pregnancy).

The raw microdata files are on the DATASUS FTP server, but that server does
not accept connections from outside Brazil. The optional `download` and
`convert` steps (`pipeline/download.py`, `pipeline/convert.py`,
`pipeline/dbf.py`) can fetch and read them from a Brazilian connection if we
ever need record-level data.

## Health-region panel (the main analysis file)

`data/shared/region_panel.csv` has one row per health region and year
(450 × 12 = 5,400 rows): congenital cases `Y`, live births `B`, and the rate
per 1,000 births. It is kept in Git, so you can use it without running the
pipeline. Column definitions, rules and how to reproduce a regional total are
in `docs/data_dictionary.md`; every check is in `data/shared/data_checks.csv`.

## Using the database

The main view is `panel`: one row per municipality and year (2013–2024)
with `gestational_cases`, `congenital_cases`, `births`, `priority`
(Sífilis Não), and `health_region`. If you just want a spreadsheet, use
`data/processed/panel.csv`.

Other tables: `congenital_prenatal_care` and
`congenital_maternal_diagnosis` (congenital cases by municipality, year,
and category), and `municipalities` (with each boundary in `geom_wkb` for
building neighbor networks: `LOAD spatial; ST_GeomFromWKB(geom_wkb)`).

From R:

```r
library(duckdb)
con <- dbConnect(duckdb(), "db/syphilis.duckdb", read_only = TRUE)
panel <- dbGetQuery(con, "SELECT * FROM panel")
```

From Python:

```python
import duckdb
con = duckdb.connect("db/syphilis.duckdb", read_only=True)
panel = con.sql("SELECT * FROM panel").df()
```

## Things to know

- Municipality codes: IBGE uses 7 digits; SINAN and SINASC use 6 (the
  7th is a check digit). The database has both, `code7` and `code6`, and
  joins on `code6`.
- Cases whose municipality is unknown ("Ignorado ou exterior") are kept in
  the `tabnet_*` tables with an empty `code6` but are not in `panel`.
- TabNet data are as of June 30, 2025, and 2024 is still preliminary.
- `data/reference/health_regions_2023.csv` is our saved copy of geobr's 2023
  health regions (municipality code, region code, region name). Newer geobr
  data releases no longer include 2023, so the pipeline reads this file
  instead of downloading it. `scripts/save_health_regions.py` rebuilds it.
- `data/reference/sifilis_nao_priority.csv` is the Ministry's 2017 list of
  100 priority municipalities, matched to IBGE codes by
  `scripts/match_priority_list.py`.
- `tests/test_tabnet.py` checks the TabNet parsing against saved real
  pages and runs without internet; `tests/test_data.py` checks the built
  database; `tests/test_region.py` checks the health-region panel.

## Running the analysis (final report)

After `python run_pipeline.py` has written `data/shared/region_panel.csv`,
run these from the repository root, in this order:

| Step | File | What it makes |
|---|---|---|
| 1 | `analysis/border_network.Rmd` | border and k-NN networks in `data/shared/networks_r/`, midpoint 2022 results |
| 2 | `analysis/rolling_evaluation.Rmd` | persistence, M0 and M1 forecasts for 2022–2024, bootstrap intervals, placebo tests (`rolling_*.csv`) |
| 3 | `analysis/simulation_check.Rmd` | simulation study (`simulation_check.csv`, `simulation_cross.csv`) |
| 4 | `analysis/01_results.R` | Table 1 and independent forecast checks in `results_final/` |
| 5 | `analysis/02_h6.R` | competing-network test, Table 5 (`h6_draws.csv`, `Table2_H6.csv`) |
| 6 | `analysis/03_teammate.R` | association, placebo and simulation tables (Tables 2–4) and placebo figures |
| 7 | `analysis/notrend_check.R` | M0 and M1 refit without the time trend (`notrend_*.csv`) |

`.Rmd` files can be knitted in RStudio or with `rmarkdown::render("analysis/<file>.Rmd")`,
and `.R` files run with `Rscript analysis/<file>.R`.
`analysis/results_h6.Rmd` is a write-up of steps 4–5.
Steps 1–7 write to `data/shared/results_r/` and `results_final/`, and the saved copies there are the ones used in the report.
