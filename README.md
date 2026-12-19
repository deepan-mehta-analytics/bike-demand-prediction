# 🚲 Bike-Sharing Demand Prediction System

---

## ⚡ Quick Summary

This project started as an **IBM Applied Data Science Capstone submission**: Seoul ridership data, six regression models and a graded R notebook. Across nine shipped versions it grew, one engineering layer at a time, into a full-stack predictive analytics system: an **R Shiny dashboard** for six cities, fed by per-city machine-learning models on **Google Cloud Run** and live station data in **BigQuery**.

### Capstone origin. Production-grade evolution. The version history is the portfolio.

#### 🗺️ The dashboard

- 🚲 **Live Map** — Leaflet map with colour-coded demand, live station markers and **Few bikes / Some / Plenty** buttons that filter stations by bikes available; thresholds are measured weekly from the live feed, or come from a capacity rule
- 🚚 **Operator tab** — fleet alerts, **Empty soon / Balanced / Full soon** buttons that classify every station by where it will be in 30 minutes from its own measured usual change, and a planner that suggests which stations to move bikes between
- 🌤️ **Rider tab** — the best time to ride, skipping night and rain, with a ride-planner timeline
- 📡 **GCP Stream tab** — station snapshots from BigQuery with a LIVE / DELAYED / STOPPED feed-health check *(feed live again since 2026-11-27 behind hard cost limits, after a June–November zero-cost pause)*
- 🕐 **Local time and real rain** — forecasts use each city's own clock and the rain in the forecast (v1.8.0); Operator cards and the ride planner open in a large window (v1.9.0)

#### 🤖 The models

- 🌲 **R modelling pipeline** — six model types compared on a chronological 80/20 split; the Random Forest reached **RMSE 369.5 bikes/hr** (mean of five seeds), a 33% gain over the baseline
- 🌍 **One model per city** — six Random Forests trained on each city's own data, scored on a time-ordered hold-out (Paris RMSE 25.08, Chicago 237.66) and size-capped so all six fit in one 512 MiB Cloud Run instance
- ⚡ **FastAPI inference service** — the app sends the OpenWeather forecast to `/predict` on Cloud Run; the full Shiny + FastAPI stack also runs locally with Docker Compose

#### 🧪 The quality gates

- ✅ **170 automated tests** across 17 files — 164 `testthat` tests (356 assertions) and 6 `shinytest2` browser tests (9 assertions, 7 of them checked in CI), run in two CI jobs on every push

#### 🧠 Engineering choices that signal the skills

- 📐 **Right-sizing the GCP pipeline (v3.1.0 ML)** — live station data first ran on **Apache Beam / Dataflow** with Pub/Sub. Polling four feeds (New York, Washington DC, Chicago, London) every five minutes is a scheduled job, not a large continuous stream, so it was rebuilt:
  - **What replaced it** — a **Cloud Run** service triggered by **Cloud Scheduler** (every 5 minutes, OIDC auth) that writes to BigQuery with load jobs, which are free at this volume, unlike streaming inserts
  - **Storage to match** — daily partitions kept for 7 days, sized to the app's 2-hour and 24-hour queries
  - **Outcome** — the same live data at **zero cost within the free tier**, with no Beam pipeline or streaming job to look after
- 🔎 **A dashboard that shows its sources (v1.6.0)** — every chart subtitle, stat card, operator alert and CSV export states which data is driving it, and the `testthat` suite checks this on every push

---

## 🏷️ Project Badges

[![R](https://img.shields.io/badge/R-4.4-276DC3?style=for-the-badge&logo=r&logoColor=white)](https://www.r-project.org/)
[![Shiny](https://img.shields.io/badge/Shiny-Dashboard-1F77B4?style=for-the-badge&logo=posit&logoColor=white)](https://shiny.posit.co/)
[![Python](https://img.shields.io/badge/Python-Notebooks-3776AB?style=for-the-badge&logo=python&logoColor=white)](https://www.python.org/)
[![Leaflet](https://img.shields.io/badge/Leaflet-Maps-199900?style=for-the-badge&logo=leaflet&logoColor=white)](https://leafletjs.com/)
[![scikit-learn](https://img.shields.io/badge/scikit--learn-6_City_Models-F7931E?style=for-the-badge&logo=scikitlearn&logoColor=white)](https://scikit-learn.org/)

[![Cloud Run](https://img.shields.io/badge/Cloud_Run-FastAPI_Models-4285F4?style=for-the-badge&logo=googlecloud&logoColor=white)](https://github.com/deepan-mehta-analytics/bike-demand-ml-system)
[![BigQuery](https://img.shields.io/badge/BigQuery-Live_Stations-669DF6?style=for-the-badge&logo=googlebigquery&logoColor=white)](https://cloud.google.com/bigquery)
[![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://www.docker.com/)
[![OpenWeather](https://img.shields.io/badge/OpenWeather-Live_Forecast-EB6E4B?style=for-the-badge)](https://openweathermap.org/)
[![IBM Capstone](https://img.shields.io/badge/IBM-Data_Analytics_Capstone-054ADA?style=for-the-badge)](#-notebook-tracks--important-context)

[![CI](https://img.shields.io/github/actions/workflow/status/deepan-mehta-analytics/bike-demand-prediction/ci.yml?branch=main&style=for-the-badge&label=CI&logo=githubactions&logoColor=white)](https://github.com/deepan-mehta-analytics/bike-demand-prediction/actions/workflows/ci.yml)
[![Tests](https://img.shields.io/badge/Tests-170-0A9EDC?style=for-the-badge)](#-tests)
[![Release](https://img.shields.io/badge/v1.9.0-Released-success?style=for-the-badge)](https://github.com/deepan-mehta-analytics/bike-demand-prediction/releases)
[![License](https://img.shields.io/badge/License-All_Rights_Reserved-6C757D?style=for-the-badge)](LICENSE)

---

## 📌 Project Overview

The repository holds the whole journey: raw data, two parallel notebook pipelines, and the live dashboard built on top of them. The models behind the dashboard are trained and served by the companion repository, [bike-demand-ml-system](https://github.com/deepan-mehta-analytics/bike-demand-ml-system).

### ✅ Analysis and modelling

- 🔀 **Dual-language pipelines** — parallel R and Python versions of the full workflow, from raw data to a saved model
- 🔁 **End to end** — ETL → SQL exploration → regularised regression → Random Forest → deployed dashboard, reproducible from source
- 📊 **Six model types compared** — Baseline OLS, Refined OLS, Ridge, Lasso, Elastic Net and Random Forest on a chronological 80/20 hold-out
- 🎓 **IBM Capstone structure** — three notebook tracks: self-built Python, self-built R and the graded R submission

### ✅ Live product

- 🌦️ **Live weather integration** — the OpenWeather 5-day forecast drives 24-hour demand predictions
- 🌍 **Six global cities** — Seoul, London, New York, Paris, Chicago and Washington DC on one interactive map
- 🚚 **Decisions, not only charts** — suggested bike moves for operators and the best time to ride for riders

### 🔜 Planned

- 📉 **Drift detection and a retraining policy** — ML `v4.7.0`
- 🏙️ **More cities and station-level forecasts** — see the [Roadmap](#-roadmap)

---

## ⚙️ Tech Stack

| Layer | Tool | Purpose |
|---|---|---|
| 📐 **Languages** | ![R](https://img.shields.io/badge/R-4.4-276DC3?style=flat-square&logo=r&logoColor=white) ![Python](https://img.shields.io/badge/Python-3776AB?style=flat-square&logo=python&logoColor=white) | R for the dashboard and the main analysis, Python for the parallel notebooks |
| 🧹 **Data wrangling** | ![tidyverse](https://img.shields.io/badge/dplyr_%C2%B7_tidyr_%C2%B7_stringr-1A162D?style=flat-square&logo=tidyverse&logoColor=white) ![pandas](https://img.shields.io/badge/pandas-150458?style=flat-square&logo=pandas&logoColor=white) ![NumPy](https://img.shields.io/badge/NumPy-013243?style=flat-square&logo=numpy&logoColor=white) | Reshape, filter and clean tabular data |
| 🗄️ **Database / SQL** | ![SQLite](https://img.shields.io/badge/SQLite-RSQLite_%C2%B7_sqlite3-003B57?style=flat-square&logo=sqlite&logoColor=white) ![SQLAlchemy](https://img.shields.io/badge/SQLAlchemy-D71F00?style=flat-square&logo=sqlalchemy&logoColor=white) | Local storage and SQL exploration (`DBI` in R) |
| 🌲 **Modelling** | ![R models](https://img.shields.io/badge/caret_%C2%B7_glmnet_%C2%B7_randomForest-276DC3?style=flat-square&logo=r&logoColor=white) ![scikit-learn](https://img.shields.io/badge/scikit--learn-F7931E?style=flat-square&logo=scikitlearn&logoColor=white) | Regularised regression, cross-validation and Random Forest |
| 📈 **Visualisation** | ![ggplot2](https://img.shields.io/badge/ggplot2-276DC3?style=flat-square&logo=r&logoColor=white) ![Leaflet](https://img.shields.io/badge/Leaflet-199900?style=flat-square&logo=leaflet&logoColor=white) ![matplotlib](https://img.shields.io/badge/matplotlib_%C2%B7_seaborn-11557C?style=flat-square) ![Plotly](https://img.shields.io/badge/Plotly-3F4F75?style=flat-square&logo=plotly&logoColor=white) | Statistical plots and interactive maps |
| 📊 **Dashboard** | ![Shiny](https://img.shields.io/badge/R_Shiny-Yeti_theme-1F77B4?style=flat-square&logo=posit&logoColor=white) ![shinyjs](https://img.shields.io/badge/shinythemes_%C2%B7_shinyjs-276DC3?style=flat-square&logo=r&logoColor=white) | The live Bikecast 24-hour demand app |
| 🌦️ **Weather feed** | ![OpenWeather](https://img.shields.io/badge/OpenWeather-5--day_forecast-EB6E4B?style=flat-square) | Forecast input, fetched with `httr` (R) and `requests` (Python) |
| 🚲 **Live stations** | ![GBFS](https://img.shields.io/badge/GBFS_v2-NYC_%C2%B7_DC_%C2%B7_Paris_%C2%B7_Chicago-2E7D32?style=flat-square) ![TfL](https://img.shields.io/badge/TfL_BikePoint-London-0019A8?style=flat-square) ![Seoul](https://img.shields.io/badge/Open_API-Seoul-C2185B?style=flat-square) | Bikes available per station, in real time |
| 🤖 **ML inference** | ![FastAPI](https://img.shields.io/badge/FastAPI-%2Fpredict-009688?style=flat-square&logo=fastapi&logoColor=white) ![Cloud Run](https://img.shields.io/badge/Cloud_Run-4285F4?style=flat-square&logo=googlecloud&logoColor=white) | One Random Forest per city, served by the companion ML repository (v1.1) |
| 📡 **Live station pipeline** | ![Cloud Scheduler](https://img.shields.io/badge/Cloud_Scheduler-every_5_min-4285F4?style=flat-square&logo=googlecloud&logoColor=white) ![Cloud Run](https://img.shields.io/badge/Cloud_Run-GBFS_poller-4285F4?style=flat-square&logo=googlecloud&logoColor=white) ![BigQuery](https://img.shields.io/badge/BigQuery-bigrquery-669DF6?style=flat-square&logo=googlebigquery&logoColor=white) | 5-minute station snapshots behind the GCP Stream tab (v1.2, rebuilt v1.6.0; live with hard cost limits since 2026-11-27) |
| 🎯 **Station calibration** | ![BigQuery](https://img.shields.io/badge/BigQuery-2_weekly_tables-669DF6?style=flat-square&logo=googlebigquery&logoColor=white) | `availability_thresholds` and `station_drain_rates`: Few / Some / Plenty limits per city and each station's usual 30-minute change by hour, with a capacity rule when a city has no history (v1.9) |
| 🐳 **Containers** | ![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?style=flat-square&logo=docker&logoColor=white) ![GHCR](https://img.shields.io/badge/GHCR-181717?style=flat-square&logo=github&logoColor=white) | Reproducible local and cloud runs (v1.1) |
| 🧪 **Testing** | ![testthat](https://img.shields.io/badge/testthat-164_tests-276DC3?style=flat-square&logo=r&logoColor=white) ![shinytest2](https://img.shields.io/badge/shinytest2-6_browser_tests-4285F4?style=flat-square&logo=googlechrome&logoColor=white) | 170 tests in 17 files; `mockery` stands in for live HTTP calls |
| ⚙️ **CI** | ![GitHub Actions](https://img.shields.io/badge/GitHub_Actions-ubuntu--26.04-2088FF?style=flat-square&logo=githubactions&logoColor=white) | 6 jobs on every push and pull request, including a guard that keeps runners pinned to an exact image |
| 📦 **Packages** | ![renv](https://img.shields.io/badge/renv-211_packages-276DC3?style=flat-square&logo=r&logoColor=white) | Exact R package versions in `renv.lock` |
| 💻 **Development** | ![RStudio](https://img.shields.io/badge/RStudio-75AADB?style=flat-square&logo=rstudioide&logoColor=white) ![JupyterLab](https://img.shields.io/badge/JupyterLab-F37626?style=flat-square&logo=jupyter&logoColor=white) | Notebook authoring and Shiny development |

---

## 🎯 Business Problem

> **The IBM Capstone question:** How can weather and time-of-day patterns be used to forecast hourly bike-sharing demand, enabling operators to pre-position bikes, balance station inventory, and reduce rebalancing costs?

That was the starting point — one city (Seoul), one statistical model, one academic exercise grounded in the UCI Bike Sharing dataset (8,760 hourly observations, Dec 2017 – Nov 2018; the IBM capstone copy used here has 8,465). The system grew into a live six-city production dashboard, and the business problem grew with it. Three distinct questions emerged:

### 📈 Problem 1 — City-native demand forecasting

> A single proxy model applied to all cities is not a product — it is a placeholder. Each city has a distinct ridership culture, GBFS data quality, and weather sensitivity profile. Can city-specific models trained on city-native open data produce accurate 24-hour demand forecasts, city by city?

Answering this required sourcing and training on city-native datasets for each market: Seoul (Seoul Open Data Plaza OA-15182, 35,063 rows, 2022–2025), Paris (Vélib' Métropole open data, 17,539 rows, 2023–2024), Chicago (Divvy quarterly CSVs, 32,720 rows, 2019–2022), plus GBFS-aligned data for London, NYC, and Washington DC. The Paris model also required a data-quality gate — in the 2022 source export the rush-hour peaks came two hours later than in 2023–2024 (root cause not identified), so it was dropped. These are not configuration choices; they are data engineering decisions that directly affect model accuracy. (See Dataset and Model Summary sections for full detail.)

### 👥 Problem 2 — Real-time operational intelligence for two user roles

> Operators need to know *today* which stations will run empty and when to dispatch rebalancing trucks. Riders need to know *now* whether it is worth walking to a station — given both live availability and the forecast demand trend. A static model output answers neither question.

This required two Shiny use-case tabs built on top of the demand forecast. The **Operator tab** compares predicted 24-hour demand against live GBFS station capacity, identifies stations at risk of hitting zero bikes, flags when fill rate is critically low, and since v1.8.0 suggests the top five moves (which station to take bikes from, which to bring them to) against a forecast-adjusted target fill — turning a model score into a dispatch decision. The **Rider tab** computes an availability score for the next three hours, surfaces a best-time-to-ride recommendation (waking hours only, skipping rain), and delivers a natural-language summary — turning the same model output into a plain-English answer a rider can act on without reading a chart.

### 💰 Problem 3 — Live data infrastructure at zero operational cost

> How do you keep a dashboard live with real GBFS station snapshot data — refreshing on a 5-minute cadence across six cities — without incurring cloud infrastructure costs that would make the system impractical to run?

The original answer was Apache Beam / Dataflow: a managed streaming service with Pub/Sub ingestion and windowed aggregations. It worked, but the workload is fundamentally a polling job, not a continuous stream — Dataflow was the wrong tool, and it consumed paid GCP resources unnecessarily. The production answer is a lightweight Cloud Run FastAPI poller triggered by Cloud Scheduler every 5 minutes, loading aggregated snapshots into BigQuery via load jobs (unconditionally free at this volume, unlike streaming inserts). The GCP Stream tab in the Shiny dashboard surfaces the result. See the Quick Summary above for the full redesign rationale.

---

## 🏗️ Architecture

```mermaid
flowchart LR
    FEEDS["🚲 Live station feeds<br/>GBFS · TfL · Seoul"]
    OW["🌦️ OpenWeather<br/>5-day forecast"]

    subgraph ML["☁️ Google Cloud (companion ML repo)"]
        direction LR
        SCH["⏰ Cloud Scheduler<br/>every 5 min"] --> POLL["📡 Cloud Run<br/>GBFS poller"] --> BQ[("🗄️ BigQuery<br/>station_snapshots")]
        BQ --> CAL["🎯 Weekly calibration<br/>GitHub Actions"] --> TAB[("🗄️ BigQuery<br/>thresholds + drain rates")]
        API["🤖 Cloud Run<br/>FastAPI /predict"]
    end

    subgraph APP["📊 Bikecast (R Shiny)"]
        direction LR
        MP["🧮 model_prediction.R<br/>weather → demand"] --> TABS["🗺️ Live Map · 🚚 Operator<br/>🌤️ Rider"]
        ST["📡 GCP Stream"]
    end

    FEEDS --> POLL
    FEEDS --> TABS
    OW --> MP
    MP <-->|"8 time slots per city"| API
    CSV["📄 model.csv<br/>built-in fallback model"] -.-> MP
    BQ --> ST
    TAB --> TABS

    classDef done fill:#e8f5e9,stroke:#2e7d32,color:#1b5e20
    class API,SCH,POLL,BQ,CAL,TAB,MP,TABS,ST done
```

```mermaid
flowchart LR
    UCI[("📄 Seoul UCI data<br/>8,465 hourly rows")] --> ETL["🧹 Collect and clean"] --> EDA["🔍 SQL + visual EDA"] --> MOD["🌲 Models<br/>OLS → Random Forest"] --> OUT["💾 Saved models<br/>.rds and .pkl"]
    classDef done fill:#e8f5e9,stroke:#2e7d32,color:#1b5e20
    class ETL,EDA,MOD,OUT done
```

*Top: the live dashboard. Bottom: the notebook tracks (R and Python). Solid arrows are live data paths. The dotted arrow is the built-in fallback: if the API doesn't answer, the app predicts with the linear model in `model.csv`.*

| Layer | Component | Technology |
|---|---|---|
| 📥 **Data ingestion** | UCI dataset, peer cities and API fetch | R httr / Python requests |
| 🗄️ **Storage** | Local SQLite database | RSQLite / sqlite3 |
| 🧹 **ETL** | Wrangling, normalisation, feature engineering | dplyr / pandas |
| 🔍 **Exploration** | SQL queries + visual EDA | ggplot2 / matplotlib, seaborn |
| 🌲 **Modelling** | Baseline → Ridge → Lasso → Elastic Net → Random Forest | caret, glmnet, randomForest / scikit-learn |
| 💾 **Serialisation** | Saved models | RDS + CSV / joblib pkl |
| 🤖 **Inference** | Per-city models behind `/predict` | FastAPI on Cloud Run |
| 📡 **Live stations** | Snapshots, thresholds and usual change | Cloud Run, Cloud Scheduler, BigQuery |
| 📊 **Dashboard** | 24-hour forecast + interactive Leaflet map | R Shiny, shinythemes, shinyjs |

### 📓 What each notebook does

| Step | Track 1 — Python | Track 2 — R |
|---|---|---|
| 01 | Data collection | Data collection |
| 02 | ETL / wrangling | Data wrangling |
| 03 | SQL EDA | SQL EDA |
| 04 | Baseline model | Baseline model |
| 05 | Model refinement | Model refinement |
| 06 | Evaluation and diagnostics | Evaluation |
| 07 | Feature importance | Feature importance |
| 08 | Model selection → `.pkl` | Model selection → `my_trained_model.rds` |
| 09 | API integration | API pipeline |
| 10 | Prediction pipeline | Dashboard data preparation |
| 11 | Dashboard preparation | Shiny integration |
| 12 | Project summary | — |

Track 3 holds the graded IBM submission notebooks (modelling is in 04–08).

---

## 📓 Notebook Tracks — Important Context

This repository contains **three parallel notebook tracks**.

| # | Language | Folder | Purpose |
|---|----------|--------|---------|
| 1 | 🐍 Python | `notebooks/Python/` | Exploratory parallel implementation of the full pipeline |
| 2 | 📐 R | `notebooks/R/` | Full self-built R pipeline — produces own trained model |
| 3 | 🎓 R | `notebooks/R_submission/` | IBM Coursera-mandated pipeline used for graded submission and presentation |

### 🤔 Why three tracks?

The capstone runs in two stages:

**Modules 1–4 (self-directed):** The pipeline was built independently. Both Python and R implementations were developed in parallel.

**Module 5 (graded submission):** IBM Coursera provided a specific set of R starter notebooks and their own pre-trained `model.csv` for the Shiny dashboard. The notebooks were completed, all graded artefacts were produced, and those results were used for the capstone presentation.

> The presentation is based on the submission track.  
> The Shiny app uses the IBM-provided deployment model (`model.csv`), which differs from the self-trained models developed in the R pipeline.

This separation reflects real-world machine learning workflows, where experimentation, validation, and deployment often rely on different model pipelines.

---

## 📊 Dashboard Preview

> 💡 Right-click any screenshot → **Open image in new tab** to view full size.

### 🗺️ Live Map — Find a Bike (Paris)
![Live Map with Few bikes / Some / Plenty station filter](results/screenshots/live_map_find_a_bike.jpg)

### 🚚 Operator — Coming-Demand Rebalancing (London)
![Operator tab with Empty soon / Balanced / Full soon buttons and the rebalancing planner](results/screenshots/operator_rebalancing.jpg)

### 🚲 Rider — Best Time and Ride Planner (London)
![Rider tab with demand score, best time to ride and the ride planner](results/screenshots/rider_planner.jpg)

### 📡 GCP Stream — Live Feed Health (New York)
![GCP Stream tab with the live BigQuery feed and feed health](results/screenshots/gcp_stream_feed_health.jpg)

> Screenshots taken from the v1.9.0 app on 2026-12-04 with live data. Cards with an expand icon (Live Map charts, every Operator card, the Rider ride planner) open in a large window.

---

## 📁 Repository Structure

```
bike-demand-prediction/
│
├── README.md
├── LICENSE                                     # All Rights Reserved (MIT up to v1.8.0)
├── .github/workflows/ci.yml                    # 6-job CI pipeline
├── renv.lock                                   # Pinned R packages (211)
├── install_packages.R                          # Latest-CRAN alternative to renv::restore()
├── requirements.txt                            # Pinned Python packages for the notebooks
│
├── data/
│   ├── raw/
│   │   ├── seoul_bike_sharing.csv              # Original Seoul dataset (UCI)
│   │   └── selected_cities.csv                 # 6 cities with lat/lng (Seoul, London, NYC, Paris, Chicago, Washington DC)
│   └── processed/
│       ├── clean_bike_data.csv                 # Wrangled, complete-case dataset
│       ├── feature_importance.csv              # Per-city RF factor weights from the ML repo (What Drives Demand chart, v1.8.0)
│       └── model.csv                           # IBM-provided model (used by Shiny app)
│
├── notebooks/
│   │
│   ├── Python/                                 # ── TRACK 1: Python pipeline
│   │   ├── 01_data_collection_py.ipynb
│   │   ├── 02_etl_py.ipynb
│   │   ├── 03_eda_py.ipynb
│   │   ├── 04_baseline_model_py.ipynb
│   │   ├── 05_model_refinement_py.ipynb
│   │   ├── 06_model_evaluation_py.ipynb
│   │   ├── 07_feature_importance_py.ipynb
│   │   ├── 08_model_selection_py.ipynb
│   │   ├── 09_api_integration_py.ipynb
│   │   ├── 10_prediction_pipeline_py.ipynb
│   │   ├── 11_dashboard_preparation_py.ipynb
│   │   └── 12_final_project_summary_py.ipynb
│   │
│   ├── R/                                      # ── TRACK 2: R self-built pipeline
│   │   ├── 01_data_collection_R.ipynb
│   │   ├── 02_data_wrangling_R.ipynb
│   │   ├── 03_exploratory_data_analysis_R.ipynb
│   │   ├── 04_baseline_model_R.ipynb
│   │   ├── 05_model_refinement_R.ipynb
│   │   ├── 06_model_evaluation_R.ipynb
│   │   ├── 07_feature_importance_R.ipynb
│   │   ├── 08_model_selection_R.ipynb          # → produces my_trained_model.csv/.rds
│   │   ├── 09_api_pipeline_R.ipynb
│   │   ├── 10_dashboard_data_preparation_R.ipynb
│   │   └── 11_shiny_dashboard_integration_R.ipynb
│   │
│   └── R_submission/                           # ── TRACK 3: IBM graded submission
│       ├── 01_data_collection_R.ipynb
│       ├── 02_data_wrangling_R.ipynb
│       ├── 03_exploratory_data_analysis_R.ipynb
│       ├── 04_baseline_model_R.ipynb
│       ├── 05_model_refinement_R.ipynb
│       ├── 06_model_evaluation_diagnostics_R.ipynb
│       ├── 07_feature_importance_R.ipynb
│       ├── 08_final_model_selection_R.ipynb
│       ├── 09_api_data_collection_and_prediction_pipeline_R.ipynb
│       ├── 10_dashboard_data_preparation_R.ipynb
│       └── 11_shiny_dashboard_integration_R.ipynb
│
├── reports/
│   └── Applied_Data_Science_with_R_Capstone_project.pdf   ← capstone presentation (PDF)
│
├── results/
│   ├── models/
│   │   ├── my_trained_model.csv                # Model comparison table — all 6 evaluated models (Random Forest: mean of five seeds)
│   │   ├── my_trained_model.rds                # Serialised Random Forest model object (R binary)
│   │   └── final_bike_demand_model.pkl         # Serialised Random Forest model object (Python/joblib); gitignored, written by notebook 08
│   └── screenshots/                            # v1.9.0 app, one per tab
│       ├── live_map_find_a_bike.jpg
│       ├── operator_rebalancing.jpg
│       ├── rider_planner.jpg
│       └── gcp_stream_feed_health.jpg
│
├── config/                                     # ── Phase 7 configuration
│   ├── cities.yaml                             # GBFS URLs, BigQuery datasets, timezones per city
│   └── gcp_config.yaml                         # Reference settings of the original Pub/Sub + Dataflow design
│
├── shiny_app/                                  # ── Bikecast dashboard
│   ├── ui.R
│   ├── server.R
│   ├── model_prediction.R
│   ├── server_helpers.R                        # Pure helpers: footer/subtitles, % of peak, availability + coming-demand classes, rebalancing moves, best ride slot, feed health, expand-window charts
│   ├── gbfs_client.R                           # Live GBFS / TfL station data client (Phase 7B)
│   └── bigquery_client.R                       # BigQuery auth + trend / latest-snapshot / feed-health queries (Phase 7F; feed health v1.8.0) + availability tables (v1.9.0)
│
├── Dockerfile.shiny                            # Containerises R Shiny app (rocker/shiny:4.4.3 + renv)
├── docker-compose.yml                          # Orchestrates Shiny + FastAPI services locally
│
├── tests/                                      # ── test suites (170 tests, CI-enforced)
│   ├── testthat.R                              # Local run entrypoint: setwd(shiny_app/), test_dir()
│   └── testthat/
│       ├── helper-workdir.R                    # Sets cwd to shiny_app/ once; testthat resets it per file, so each test file sets it again
│       ├── test-shinytest2-golden-path.R       # 6 AppDriver tests (v1.7.0; 2 added v1.9.0) — demo-mode boot, city selector reactive, city count, Leaflet map, Plenty filter, Empty soon filter; skip guard fires without Chrome; really runs in CI since 2026-12-04
│       ├── test-model-prediction.R             # 22 test_that blocks (31 assertions) — model.csv linear regressor, demo generator, C4 quantile thresholds, WIND_SPEED schema
│       ├── test-data-source-footer.R           # 9 test_that blocks (16 assertions) — B3 reactive footer + chart subtitle helpers
│       ├── test-operator-alert.R               # 9 test_that blocks — C5 operator alert level (zero-bike % thresholds + data-quality variant)
│       ├── test-build-bike-chart.R             # 4 test_that blocks — C1 engine indicator subtitle (build_engine_subtitle_line)
│       ├── test-stat-card.R                    # 4 test_that blocks — C3 derived stat-card counts (count_unique_cities, FORECAST_HOURS_CONSTANT)
│       ├── test-download-handler.R             # 6 test_that blocks (10 assertions) — C6 CSV filename + header block
│       ├── test-demand-filter.R                # 5 test_that blocks (5 assertions) — current-slot level, pick / switch / clear for the filter buttons
│       ├── test-local-time-rain.R              # 8 test_that blocks (18 assertions) — city-local time + rain parsing for model inputs (v1.8.0)
│       ├── test-compare-metrics.R              # 6 test_that blocks (11 assertions) — % of peak (incl. one peak for many slots), city keys, top factors (v1.8.0)
│       ├── test-operator-moves.R               # 33 test_that blocks (80 assertions) — target fill, distance, suggested moves (v1.8.0); coming-demand classes, map markers, button notes (v1.9.0)
│       ├── test-availability.R                 # 9 test_that blocks (48 assertions) — capacity rule, measured thresholds, Few / Some / Plenty classes, button notes (v1.9.0)
│       ├── test-enlarge-plot.R                 # 3 test_that blocks (8 assertions) — bigger text in expand windows, card plot untouched (v1.9.0)
│       ├── test-ride-slot.R                    # 10 test_that blocks (18 assertions) — best time to ride, skip summary, wind words (v1.8.0)
│       ├── test-feed-health.R                  # 6 test_that blocks (20 assertions) — LIVE / DELAYED / STOPPED, city drop flag (v1.8.0)
│       ├── test-gbfs-client.R                  # 16 test_that blocks (38 assertions) — GBFS/TfL parsers; mockery-stubbed HTTP
│       └── test-bigquery-client.R              # 14 test_that blocks (36 assertions) — BQ city slug lookups; availability-table readers with safe fallback (v1.9.0)
│
└── .gitignore
```

---

## 🤖 Model Summary

Two model pipelines exist in this project, corresponding to each stage of the programme.

### 🌲 R Track — Random Forest Regressor ★
*Track 2 · `notebooks/R/08_model_selection_R.ipynb` · `results/models/my_trained_model.rds`*

Trained on the Seoul Bike Sharing dataset using a chronological 80/20 train-test split
(200 estimators, full feature set, seed 123). Six model classes evaluated on held-out test data.

| Model | Specification | Test RMSE | Test R² |
|-------|--------------|-----------|---------|
| Baseline OLS | temperature + humidity + wind_speed | 549.03 | 0.338 |
| Refined OLS | + temp², humidity², temp×humidity | 509.53 | 0.385 |
| Ridge (α=0) | Full feature set, λ via 10-fold CV | 437.25 | 0.518 |
| Lasso (α=1) | Full feature set, λ via 10-fold CV | 417.52 | 0.536 |
| Elastic Net (α=0.5) | Full feature set, λ via 10-fold CV | 417.54 | 0.536 |
| **Random Forest ★** | **200 trees, full feature set, mean of five seeds** | **369.5** | **0.690** |

Random Forest achieves a **33% RMSE reduction over the baseline**. R² in this table is squared correlation.
Top predictors by importance: temperature, hour, dew point temperature, humidity, solar radiation.

### 🐍 Python Track — Random Forest Regressor
*Track 1 · `notebooks/Python/08_model_selection_py.ipynb` · `results/models/final_bike_demand_model.pkl`*

Trained on the normalised Seoul dataset using a chronological 80/20 split and serialised via joblib.
The ETL stage applies min-max scaling to all numeric columns; RMSE values below are reported in original units (bikes/hr) via inverse transform: `x = x_norm × (y_max − y_min) + y_min` (y_min=2, y_max=3556).

| Model | Test R² | Test RMSE (bikes/hr) |
|-------|---------|----------------------|
| Polynomial (degree=2) | 0.351 | 482.7 |
| Ridge | 0.476 | 433.9 |
| Lasso | −0.120 | 634.4 |
| Elastic Net | −0.120 | 634.4 |
| **Random Forest ★** | **0.584** | **386.7** |

Random Forest is the selected model. Lasso and Elastic Net produce negative R² at this
regularisation strength (α=0.1), indicating over-penalisation on a normalised target.
The Python and R forests reach similar accuracy (386.7 and 369.5 bikes/hr). Compare the tracks on RMSE:
R² is 1 − SSE/SST here and squared correlation in Track 2. The live app uses the per-city models trained
and scored in `bike-demand-ml-system`.

### 🎓 IBM Deployed Model
*Track 3 · provided by IBM Skills Network · `data/processed/model.csv`*

Used by the Bikecast Shiny app. A fixed-effects linear model with weather coefficients plus per-season and per-hour offsets, applied via `model_prediction.R`.

```
PREDICTED_BIKES =
    938.84
  + TEMPERATURE  × 25.18
  + HUMIDITY     × (−8.45)
  + WIND_SPEED   × 2.42
  + VISIBILITY   × 0.007
  + season_offset   # SPRING +2.32 | AUTUMN +160.19 | WINTER −204.27
  + hour_offset     # 24 individual offsets, floored at 0 via pmax()
```

Scored on the same held-out test set as Track 2 (chronological 80/20 split, Sep–Nov 2018):

| Metric | IBM Linear (model.csv) | Random Forest ★ (Track 2) |
|--------|------------------------|---------------------------|
| Test RMSE | **342.5 bikes/hr** | 369.5 bikes/hr |
| Test R² (1 − SSE/SST) | **0.673** | 0.620 |

The IBM fixed-effects linear model outperforms every regularised model in Track 2 (Ridge, Lasso, Elastic Net) and the Random Forest on this test period, helped by its 24 individual hour offsets, which capture the daily demand cycle.

---

## 🔍 Key EDA Findings

| Finding | Detail | Source |
|---------|--------|--------|
| 🕕 Peak hours | 17:00–19:00 (evening commute) | SQL Query 7 |
| 🌡️ Top predictor | Temperature — strong positive linear relationship | Notebooks 07/08 |
| 📅 Seasonal swing | Summer avg 1,034 bikes/hr vs Winter 226 — a 4.6× range | SQL Query 9 |
| 💧 Humidity response | Concave: positive at low %, suppressive at high % | Notebook 05 |
| 🌧️ Precipitation | Even <1mm rainfall significantly reduces demand | EDA viz |
| 🕐 Daily cycle | Bimodal peaks at 08:00 and 18:00; near-zero 01:00–05:00 | SQL Query 8 |

---

## 🚀 Bikecast — R Shiny Dashboard

A professional three-column dashboard built on the **Yeti Bootswatch** theme.

### 🗺️ v1.0 — Forecast dashboard

- 🌦️ Live 24-hour forecast via OpenWeather API (8 × 3-hour slots)
- 🗺️ Interactive Leaflet map with colour-coded demand markers
- 🎚️ Demand selector buttons (Low / Medium / High) — pick one level to see where and when demand reaches it; click again to show all *(fixed 2026-11-27; replaced in v1.9.0 by the Few bikes / Some / Plenty station filter)*
- 🔍 City drill-down with three charts — all click-to-inspect
- 🖼️ Expand-to-modal on every chart for full-screen view
- 📊 City comparison bar chart + summary table in the global overview
- 🚲 **Live GBFS station markers** — city drill-down shows individual stations coloured by current available bike count (green ≥ 5 / yellow 1–4 / red 0 until v1.9.0, now Few bikes / Some / Plenty against per-city thresholds); popups show station name, bikes available, free docks, and capacity *(Phase 7B)*

### 🤖 v1.1 — Per-city models and user tabs

- ⚡ **FastAPI prediction engine** — per-city RF models replace the linear model.csv fallback; `USE_FASTAPI` env var switches engines *(Phase 7C ✅)*
- 🚚 **Operator tab (UC1)** — fleet rebalancing alerts, demand vs. station capacity heatmap, CSV export of 24-hr forecast *(Phase 7D ✅)*
- 🌤️ **Rider tab (UC2)** — demand score (Low / Medium / High) for next 3 hours, best-time-to-ride recommendation, natural-language availability summary *(Phase 7E ✅)*
- 🐳 **Docker Compose deployment** — `docker compose up` runs the full Shiny + FastAPI stack locally *(Phase 7H ✅)*

### 📡 v1.2 — Live station stream

- 📡 **GCP Stream tab** — `bigrquery` queries `bike_demand.station_snapshots` in BigQuery; displays live 5-min windowed avg/min/max bike availability for NYC, DC, London, Chicago; auto-refreshes every 5 min *(Phase 7F ✅; the `gbfs-poller-cron` scheduler was paused June–November 2026 to hold cost at zero and runs again since 2026-11-27 behind hard limits)*

### 💓 v1.3 — Feed health

- 💓 **Feed Health panel** — colour-coded sidebar panel (LIVE / DELAYED / DOWN) per city; `reactiveTimer` auto-refresh every 5 min; graceful demo fallback when `OPENWEATHER_KEY` not set *(v1.3.0 ✅)*

### 🌍 v1.4 — City-native models

- 🌲 **Seoul RF model** — city-specific Seoul Open Data Plaza model (RMSE 1635.16 bikes/hr since ML v4.6.1; 1637.84 post-v4.5.2 time-ordered split; 1363.03 post-v4.5.1; 1386.77 in v4.5.0; was 1503.52 on 2022–2024 baseline; OA-15182, 35,063 rows 2022–2025); served via FastAPI endpoint *(v1.4.0 ✅; refreshed in Python v4.5.0, size-capped in v4.5.1, re-scored in v4.5.2)*
- 🌲 **Paris RF model** — city-specific Vélib' Métropole model (RMSE 25.08 bikes/hr since ML v4.6.1; 25.18 post-v4.5.2 time-ordered split; 20.59 post-v4.5.1; 20.51 post-v4.3.0; was 23.30 in v1.4.0 baseline); replaces Seoul fallback proxy *(v1.4.0 ✅; refreshed in Python v4.3.0, size-capped in v4.5.1, re-scored in v4.5.2)*
- 🌲 **Chicago RF model** — city-specific Divvy model (RMSE 237.66 bikes/hr since ML v4.6.1; 237.87 post-v4.5.2 time-ordered split; 200.69 post-v4.5.1; 202.99 before); replaces Seoul fallback proxy *(v1.4.0 ✅; size-capped in Python v4.5.1, re-scored in v4.5.2)*

### 🧪 v1.5 — Automated tests

- ✅ **testthat suite** — 37-test automated suite (63 assertions at v1.5.0 ship; 74 tests / 116 assertions after Sprint 2–3 additions across 8 test files; 78 tests / 120 assertions total including v1.7.0 shinytest2 AppDriver suite; 90 / 132 after the 2026-11-27 demand-selector tests) — HTTP layer stubbed via `mockery`, enforced by GitHub Actions CI on every push and PR *(v1.5.0 ✅)*

### 🔎 v1.6 — Live refresh and visible sources

- 📡 **GCP Stream pipeline reactivated** — `gbfs-poller` FastAPI service on Cloud Run + `gbfs-poller-cron` Cloud Scheduler (5-min cron, OIDC auth) replaces the v3.0.0 Dataflow path at zero always-free-tier cost; BQ table recreated with DAY partitioning and 7-day TTL; 6,032 rows confirmed at first automated cron window *(Sprint 1 — Workstream A ✅)*
- 🔄 **Hourly reactive weather refresh** — `weatherTimer` (1-hour `reactiveTimer`) replaces startup-only one-shot fetch; demo fallback (`generate_demo_weather_data()`) serves synthetic forecast when `OPENWEATHER_KEY` not set; sinusoidal diurnal variation added to demo TEMPERATURE / HUMIDITY so charts show realistic variation *(Sprint 2 — Workstream B ✅)*
- 🏷️ **Reactive data-source footer** — footer and chart subtitles surface whether data comes from OpenWeather API or demo fallback; `build_data_source_footer()` + `build_data_source_subtitle_line()` helpers in `server_helpers.R` *(Sprint 3 — B3 ✅)*
- ⚙️ **Engine indicator** — bike demand chart subtitle 3rd line shows `Engine: Local linear regression` or `Engine: FastAPI Random Forest` based on `USE_FASTAPI` env var *(Sprint 3 — C1 ✅)*
- 📉 **Linear humidity smoother** — `poly(4)` wavy smoother replaced with straight linear fit; subtitle reads `Linear trend across 8 forecast slots` *(Sprint 3 — C2 ✅)*
- 🔢 **Derived stat-card counts** — Cities and Hr Forecast stat-card values computed from actual data (not hardcoded), so changes to `cities.yaml` propagate automatically *(Sprint 3 — C3 ✅)*
- 📏 **Per-city quantile demand thresholds** — demand bands (Low / Medium / High) computed as city-specific quantiles of the 24h forecast rather than global fixed values; legend updated to "bottom/middle/top third of this city's 24h forecast" *(Sprint 3 — C4 ✅)*
- 🚨 **Operator alert rewrite** — alert severity computed from zero-bike-station % thresholds (🔴 ≥ 25% zero-bike stations; 🟡 ≥ 10% zero-bike or ≤ 20% fill rate) replacing the previous demand÷capacity ratio; body references 24h peak forecast as capacity planning context only *(Sprint 3 — C5 ✅)*
- 📥 **CSV download: timestamped filename + source metadata** — filename pattern `bike-demand-forecast-<city>-YYYYMMDD-HHMM.csv` (UTC); 4 `#`-prefixed metadata rows; column headers unquoted for pandas compatibility; `WIND_SPEED` column restored *(Sprint 3 — C6 ✅)*

### 🖥️ v1.7 — Browser tests

- 🖥️ **shinytest2 AppDriver suite** — 4 browser-level integration tests: demo-mode boot, city-selector reactive chain, 6-city count, Leaflet map render; skip guard auto-skips without Chrome; dedicated `shinytest2` CI job (5th job) with Chromium *(Sprint 2 — v1.7.0 ✅)*
- 📘 **Production Readiness README section** — documents deployed Cloud Run / OIDC / BQ TTL / RF models / CI / cost monitoring infrastructure and frames the next engineering scaling layer *(Sprint 2 — v1.7.0 ✅)*

### 🕐 v1.8 — Local time, rain and planners

- 🕐 **City-local time + real rain in the forecast** — model inputs (hour, season, date) now use each city's local time instead of UTC, and the forecast's rain (mm per 3 h → mm per hour) is sent to the models instead of a fixed 0; charts show local time with the zone (e.g. KST)
- 🗺️ **Live Map upgrades** — comparison chart as % of each city's own peak (fair across Paris's per-station scale), demand bands behind the demand chart, rain bars on the temperature chart, and **What Drives Demand** (each city's top RF factors, exported from the ML repo) in place of Humidity vs Demand
- 🚚 **Operator rebalancing planner** — next-24-h glance, demand by 3-hour slot, top-5 suggested moves (bikes needed against a 40 / 50 / 60% target fill set by the next slot's demand, paired with the station holding the most spare bikes within 2 km) with a [show] line on the map, and where spare bikes are
- 🌤️ **Rider best time + ride planner** — best time skips night (22:00–06:00) and wet slots (> 0.2 mm or a 50%+ chance), then picks the quietest, lighter wind breaking ties; a timeline of demand, temperature, rain and wind shares the same rule
- 📡 **GCP Stream feed health** — LIVE (≤ 15 min) / DELAYED (≤ 60 min) / STOPPED from the newest BigQuery window, windows received out of 24 in 2 h, per-city station-count drop flag; header badge follows the status; pipeline explainer corrected (Cloud Run poller, not Dataflow)
- ⚙️ **CI on `ubuntu-26.04`** — after a green trial run; system Abseil for `s2`, PPM URL from the runner's codename

### 🚚 v1.9 — Find a bike and coming demand

- 🚲 **Find a Bike (Live Map)** — Few bikes / Some / Plenty buttons filter a city's stations by bikes available now; one pick at a time, click again to show all. Thresholds come from the weekly calibration in BigQuery (`availability_thresholds`, measured from 7 days of the live feed), or a capacity rule (red ≤ 2 bikes; green from a quarter of the city's median dock count, at least 5; +2 in busy hours) when a city has no history. The note under the buttons states the bike counts the picked class covers and where the numbers came from. In the All view each city is coloured by its share of Plenty stations. A picked city opens one zoom level further out
- 🚚 **Coming-demand rebalancing (Operator)** — Empty soon / Balanced / Full soon buttons classify every station by where it will be in 30 minutes: its bikes now plus its usual change for this local hour (`station_drain_rates`), or the city forecast where a station has no history (the empty limit widens by 2 before a High slot). Empty soon = send bikes, Full soon (≤ 2 free docks, counted from the docks the feed reports free so broken docks are left out) = collect bikes. The map, key, note, popups and Suggested Moves all use the same classes and the 40 / 50 / 60% target fill
- 🖼️ **Expand windows** — all five Operator right-pane cards and the Rider ride planner open in a large window, like the Live Map charts; charts in any expand window are redrawn with 1.5× text
- 🔧 **Fix** — the Operator's demand-by-slot bars were all drawn at the first slot's height (`pct_of_peak()` returned one value for a single peak); each bar now shows its own share of the day's peak

### 🎨 Demand bands

| Level | Threshold (v1.6.0+) | Map Marker |
|-------|---------------------|------------|
| 🟢 Low | Bottom third of this city's 24h forecast | Green, radius 6 |
| 🟡 Medium | Middle third of this city's 24h forecast | Yellow, radius 10 |
| 🔴 High | Top third of this city's 24h forecast | Red, radius 12 |

🌍 **Cities covered:** Seoul · London · New York · Paris · Chicago · Washington DC

---

## ▶️ How to Run

### 💻 Option 1 — Local (RStudio or VS Code)

#### 1. Clone the repository

```bash
git clone https://github.com/deepan-mehta-analytics/bike-demand-prediction.git
cd bike-demand-prediction
```

#### 2. Set your OpenWeather API key

Get a free key at [openweathermap.org](https://home.openweathermap.org/api_keys). Store it securely — **never paste it directly into code**.

```r
# Run this in your R console to open .Renviron:
usethis::edit_r_environ()
```

Add this line and save:
```
OPENWEATHER_KEY=your_actual_key_here
```

Restart R. New keys can take up to **2 hours** to activate on OpenWeather's free tier.

#### 3. Install dependencies

**R packages (recommended — uses pinned versions from `renv.lock`):**
```r
renv::restore()
```

**R packages (alternative — installs latest CRAN versions):**
```r
source("install_packages.R")
```

**Python packages:**
```bash
pip install -r requirements.txt
```

#### 4. Run the Shiny app

```r
shiny::runApp("shiny_app/")
```

All Shiny-specific packages install automatically on first run if not already present.

### 🐳 Option 2 — Docker (Shiny app only)

```bash
docker build -f Dockerfile.shiny -t bikecast-shiny:latest .
docker run -p 3838:3838 -e OPENWEATHER_KEY=your_actual_key_here bikecast-shiny:latest
```

The app will be available at `http://localhost:3838/`.

### 🧩 Option 3 — Docker Compose (full stack)

Runs Shiny and FastAPI locally (requires the [bike-demand-ml-system](https://github.com/deepan-mehta-analytics/bike-demand-ml-system) repo cloned as a sibling directory):

```bash
# Create .env in the repo root:
echo "OPENWEATHER_KEY=your_actual_key_here" > .env

docker compose up
```

Shiny at `http://localhost:3838/` · FastAPI at `http://localhost:8000/docs`.

### ☁️ Option 4 — Docker with the Cloud Run models

Runs the Shiny app locally and takes predictions from FastAPI on GCP:

```bash
docker build -f Dockerfile.shiny -t bikecast-shiny:latest .
docker run -p 3838:3838 \
  -e OPENWEATHER_KEY=your_actual_key_here \
  -e USE_FASTAPI=true \
  -e FASTAPI_URL=https://bike-demand-api-76372oragq-uc.a.run.app \
  bikecast-shiny:latest
```

Shiny at `http://localhost:3838/` · FastAPI served from Cloud Run (no sibling repo needed; it scales to zero when idle, so the first call after a quiet spell takes a few seconds).

### 🔑 Optional — Seoul full-coverage upgrade

Seoul live-station markers ship in the city drill-down map by default. `shiny_app/gbfs_client.R::parse_seoul_openapi()` runs on Seoul Open API's public `"sample"` key out of the box and returns 5 real stations near Mapo-gu — enough to verify the data plumbing works.

To unlock the full ~1,471-station Seoul coverage, register a free personal key at [data.seoul.go.kr](https://data.seoul.go.kr) and add it to your `.Renviron`:

```
SEOUL_API_KEY=your_actual_seoul_key_here
```

Restart the Shiny app to pick up the new key. This is a runtime config change — no version bump, no code release, no Docker rebuild.

> Note: the ML training pipeline (`bike-demand-ml-system` repo, now at `v4.6.1`) uses Seoul OA-15182 historical data from the same `data.seoul.go.kr` platform, but as a **public dataset download** that requires no authentication. The `SEOUL_API_KEY` here is only for the live-station endpoint.

---

## 🧪 Tests

The **testthat suite** (v1.5.0, extended through v1.6.0 Sprint 3, the 2026-11-27 demand selector, the v1.8.0 panes and the v1.9.0 filters) covers **164 tests / 356 assertions** across sixteen test files, enforced by the `testthat` CI job on every push. A dedicated **shinytest2 AppDriver suite** (v1.7.0, extended v1.9.0) adds 6 browser-level integration tests covering demo-mode boot, reactive chain, city count, Leaflet map render, and the Plenty and Empty soon filters — run in a separate `shinytest2` CI job with Chromium (genuinely executed there only since 2026-12-04; before that the file skipped silently).

### 🔍 Manual verification

- **Chronological 80/20 train/test split** — time-aware holdout prevents data leakage by design
- **RMSE and R² on held-out test data** — all model numbers reported from the unseen test set
- **Dashboard manual validation** — Shiny app verified against live OpenWeather responses

### 🤖 Automated suite

```r
# Run from repo root (unit tests only — shinytest2 skips without Chrome):
Rscript tests/testthat.R
# Expected last line: [ FAIL 0 | WARN 0 | SKIP 1 | PASS 356 ]   (the AppDriver file skips as one)

# Run shinytest2 AppDriver tests (requires Chrome/Chromium; NOT_CRAN stops skip_on_cran()):
NOT_CRAN=true CHROMOTE_CHROME=/usr/bin/chromium-browser Rscript tests/testthat.R
# Expected last line: [ FAIL 0 | WARN 0 | SKIP 0 | PASS 365 ]
# In CI (no live TfL feed) the Empty soon test skips: [ FAIL 0 | WARN 0 | SKIP 1 | PASS 363 ]
```

| Module | Tests | Assertions | Status | Covers |
|--------|-------|------------|--------|--------|
| `test-shinytest2-golden-path.R` | 6 | 9 | ✅ Shipped (v1.7.0; +2 v1.9.0) | AppDriver: demo-mode boot, city selector reactive chain, demo city count, Leaflet map render, Plenty filter, Empty soon filter |
| `test-model-prediction.R` | 22 | 31 | ✅ Shipped | `safe_val`, `calculate_bike_prediction_level`, `load_saved_model`, `predict_bike_demand`, `generate_demo_weather_data`, WIND_SPEED schema, C4 quantile thresholds |
| `test-data-source-footer.R` | 9 | 16 | ✅ Shipped | `build_data_source_footer()`, `build_data_source_subtitle_line()` — B3 reactive footer helpers |
| `test-operator-alert.R` | 9 | 9 | ✅ Shipped | `compute_operator_alert_level()` — C5 zero-bike % thresholds + data-quality variant |
| `test-build-bike-chart.R` | 4 | 4 | ✅ Shipped | `build_engine_subtitle_line()` — C1 engine indicator |
| `test-stat-card.R` | 4 | 4 | ✅ Shipped | `count_unique_cities()`, `FORECAST_HOURS_CONSTANT` — C3 derived stat-card counts |
| `test-download-handler.R` | 6 | 10 | ✅ Shipped | `build_csv_filename()`, `build_csv_header_block()` — C6 CSV metadata |
| `test-gbfs-client.R` | 16 | 38 | ✅ Shipped | `%\|\|%`, `EMPTY_STATIONS_SCHEMA`, parsers, `get_city_live_stations` (HTTP-mocked via `mockery`) |
| `test-bigquery-client.R` | 14 | 36 | ✅ Shipped (extended v1.9.0) | `BQ_CITY_SLUG_TO_NAME` / `BQ_CITY_NAME_TO_SLUG` lookup tables; `query_availability_thresholds()`, `query_station_drain_rates()` typed zero-row fallbacks and id handling |
| `test-demand-filter.R` | 5 | 5 | ✅ Shipped (2026-11-27) | `current_slot_level()`, `next_selected_level()` (pick / switch / clear, used by both v1.9.0 button rows) |
| `test-local-time-rain.R` | 8 | 18 | ✅ Shipped (v1.8.0) | `CITY_TIMEZONES`, local hour/date/season incl. summer time, `rain_from_slot()`, demo data in local time with rain |
| `test-compare-metrics.R` | 6 | 11 | ✅ Shipped (v1.8.0) | `pct_of_peak()` (incl. one peak for many slots, v1.9.0), `feature_label()`, `city_feature_key()`, `top_features()`, shipped importance table covers six cities |
| `test-operator-moves.R` | 33 | 80 | ✅ Shipped (v1.8.0; extended v1.9.0) | `target_fill()`, `haversine_km()`, `suggest_moves()` (each source used once, partial moves); `operator_classes()` (free docks from the feed, zero capacity as unknown), `operator_marker_frame()`, `inventory_line()`, `method_note()`, `operator_need_line()` |
| `test-ride-slot.R` | 10 | 18 | ✅ Shipped (v1.8.0) | `best_ride_slot()` (night, rain, wind tie-break, all wet), `ride_skip_summary()`, `wind_word()` |
| `test-feed-health.R` | 6 | 20 | ✅ Shipped (v1.8.0) | `feed_health()` status thresholds and city drop flag, `feed_status_colour()` |
| `test-availability.R` | 9 | 48 | ✅ Shipped (v1.9.0) | `rule_c_thresholds()`, `resolve_thresholds()`, `availability_class()`, `availability_legend()` (per picked button), `city_availability_summary()` |
| `test-enlarge-plot.R` | 3 | 8 | ✅ Shipped (v1.9.0) | `enlarge_plot()` — bigger text in expand windows; the card plot is left untouched |

---

## ⚙️ Production Readiness

The dashboard ships with a production-grade infrastructure layer built across v1.1–v1.9.0. These are not aspirational claims — each item is deployed and CI-verified.

### ✅ What is production-grade today

| Signal | Detail |
|--------|--------|
| ☁️ **Cloud Run autoscale** | `maxScale=20`, `concurrency=80`, `min-instances=0`; startup CPU boost enabled; 300 s request timeout |
| 🔐 **OIDC service-to-service auth** | Cloud Scheduler calls the private GBFS poller and cost audit with OIDC tokens; each service runs as its own least-privilege service account; kill-switch is private (invoke-only). GitHub Actions (deploys and the weekly calibration) still signs in with a service-account key held in GitHub Secrets — production option: Workload Identity Federation, keyless |
| 🗄️ **BigQuery 7-day TTL** | Station-snapshot partitions expire after 604,800 s — data retention is cost-bounded by design |
| 🌲 **Per-city RF models** | 6 independent Random Forest models trained on city-native data; served via FastAPI on Cloud Run (RMSE on each city's newest 20% of hours: Seoul 1,635, NYC 661, London 313, Chicago 238, DC 123, Paris 25.1 bikes/hr — ML v4.6.1); size-capped and stored compressed (38 MB for six) so all fit in one 512 MiB instance, with a CI size gate |
| ⚙️ **6-job CI pipeline** | `python-check` → `r-check` → `testthat` → `shinytest2` → `docker-compose-build`, plus `runner-pin-guard` (fails on any `*-latest` runner); `FORCE_JAVASCRIPT_ACTIONS_TO_NODE24` at workflow level |
| 🖥️ **shinytest2 AppDriver suite** | 6 `AppDriver` browser-level tests (v1.7.0; 2 added v1.9.0): demo-mode boot, city-selector reactive chain, 6-city demo count, Leaflet map render, Live Map Plenty filter, Operator Empty soon filter — runs in CI with Chromium (verified run 47348113678: 7 assertions; the Empty soon test skips when no live London stations are reachable), auto-skips without Chrome. Before 2026-12-04 the file silently skipped in CI (working-directory and `NOT_CRAN` bug) |
| 💰 **GCP cost monitoring** | Daily Cloud Run cost-audit with Slack and email alerts (also alerts when the station feed stops); registry cleanup policy (keep-recent-5); ₹1000 monthly billing budget with alerts at 50 / 90 / 100% and a kill-switch that unlinks billing at 100% (chain verified end-to-end) |
| 🐳 **Reproducible Docker image** | GHCR-published `Dockerfile.shiny`; `renv.lock` pins all 211 R packages; renv cache shared across 3 CI jobs |

### 🔭 The scaling path from here

Understood and scoped for this portfolio:

- 🧾 **MLflow model versioning** — experiment tracking, model registry, A/B rollout gates
- 🧪 **Full reactive test suite** — `AppDriver` tests across all 6 cities and all 4 tabs (Operator, Rider, GCP Stream, Live Map)
- 🌐 **Multi-region Cloud Run** — geo-distributed deployment for sub-50 ms city-local latency
- 🚦 **Staging environment** — promotion gate between staging and production with smoke-test gate
- 🔁 **Automated retraining** — data drift detection triggering re-fit of city RF models with version bump

---

## 📄 Presentation

The capstone presentation covers the full pipeline from data collection through to the live dashboard.

> **`reports/Applied_Data_Science_with_R_Capstone_project.pdf`**

| Slides | Content |
|--------|---------|
| 1–13 | Executive summary, introduction, methodology |
| 14–20 | EDA results — SQL queries, seasonality, peer-city analysis |
| 21–25 | Visualisation results — scatter plots, histogram, precipitation |
| 26–30 | Modelling — coefficients, RMSE/R² comparison, Q-Q diagnostics |
| 31–34 | Bikecast dashboard screenshots and technical walkthrough |
| 35–52 | Conclusion, appendix, references |

> Results on slides 26–30 are based on the IBM submission notebooks (`notebooks/R_submission/`). The Shiny app uses the IBM-provided `model.csv` rather than the self-trained Random Forest — both models are documented in the Model Summary section above.

---

## ⚠️ Known Limitations

- **Notebook R² values use two definitions** — squared correlation in the R notebooks, 1 − SSE/SST in Python; compare the tracks on RMSE
- **Lasso / Elastic Net over-penalised on Python track** — both produce negative R² at α=0.1 on the normalised target, indicating regularisation is too aggressive at that scale
- **IBM model scored on Track 2 test set** — RMSE 342.5, R² 0.673; see IBM Deployed Model section for full comparison
- **Paris RMSE (25.08 since ML v4.6.1; 25.18 post-v4.5.2; 20.59 post-v4.5.1; 20.51 post-v4.3.0; was 23.30 in v1.4.0 baseline) uses normalised MEAN scale** — Vélib' source data reports individual station averages (~50–500 bikes/hr), not city-wide summed volume; value is correct relative to the training data distribution. The v4.3.0 refresh applied a timezone fix (Paris-local wall-clock alignment) plus a 2022 source-export drop (data-quality gate; reversible)
- **OpenWeather free tier** — new API keys take up to 2 hours to activate and calls are rate-limited; a budget choice for this demo. Production option: a paid OpenWeather plan for higher call limits at scale
- **Full reactive coverage not yet implemented** — `server.R` and `ui.R` reactive flows have a golden-path `shinytest2` AppDriver suite (6 tests — demo boot, city selector, city count, Leaflet map, and the v1.9.0 Plenty and Empty soon filters; in CI the Empty soon test skips because the live London feed is not reachable there, so it needs a stubbed feed). Full multi-city, multi-tab coverage is the next testing layer (see Production Readiness — scaling path)
- **Seoul live-station coverage is sample-key-only by default** — `shiny_app/gbfs_client.R::parse_seoul_openapi()` ships and runs on Seoul Open API's public `"sample"` key, returning 5 real stations near Mapo-gu (verified in commit `8682242`). Full ~1,471-station coverage is a `.Renviron` upgrade (`SEOUL_API_KEY=<registered_key>`) documented under "Optional — Seoul full-coverage upgrade" in How to Run — it is not a code release or backlog feature
- **`USE_FASTAPI` is env-var controlled** — no in-app toggle (by design for Docker simplicity); flip via `USE_FASTAPI=true` to switch from the local `model.csv` linear fallback to the FastAPI per-city RF prediction service
- **GCP Stream tab requires service-account credentials** — `GOOGLE_APPLICATION_CREDENTIALS` env var must point to a GCP service-account JSON with BigQuery Job User + Data Viewer roles; tab gracefully shows 3-step setup instructions when not set, so the rest of the app is unaffected
- **Rebalancing target fill is city-level** — since v1.9.0 each station's 30-minute outlook uses its own measured usual change, but the target fill (40 / 50 / 60%) still follows the city's next-slot demand; a per-station demand forecast is the production path (Roadmap)
- **Usual change is an average** — the measured 30-minute change per station and hour comes from the last 7 days of snapshots (the BigQuery table keeps 7 days), so one-off events (a concert, a closed road, a public holiday) are not in it
- **Measured thresholds sit at their floors for now** — every calibration run so far (latest 2026-12-14, 6 days of data) measured red 0 / green 3 bikes for all four polled cities, the lowest values the job allows; the numbers are real and can move with the season
- **Paris and Seoul use the capacity rule** — their stations are not polled into BigQuery, so they have no measured thresholds or usual change; the Operator falls back to the city forecast for them
- **30-minute van assumption** — the Operator's outlook assumes a van can reach any station within 30 minutes; real travel times are not modelled
- **renv library not included** — `renv/library/` is gitignored (platform-specific binaries); run `renv::restore()` to rebuild the local library from `renv.lock`

---

## 🔜 Roadmap

### ✅ v1.0.0 — Released (2026-05-07)

- [x] Convert Python RMSE to original scale — inverse min-max; RF RMSE 376.7 bikes/hr at ship (386.7 in the current notebooks)
- [x] `requirements.txt` (Python) and `install_packages.R` (R) added
- [x] IBM model scored on held-out test set — RMSE 342.5, R² 0.673
- [x] Pin R packages via `renv::snapshot()` — `renv.lock` (R 4.4.3, 139 packages pinned at v1.0.0 ship; 211 today after `bigrquery` + `testthat` + `mockery` + `shinytest2` additions in v1.2 / v1.5 / v1.7)
- [x] Add LICENSE (MIT up to v1.8.0; All Rights Reserved from 2026-12-03)
- [x] Add GitHub Actions CI — Python + R smoke tests, `model.csv` integrity check

### ✅ v1.1 — Shipped

#### Phase 7A — City Replacement ✅
- [x] Replace Suzhou (no GBFS) with Chicago (Divvy GBFS v2)
- [x] `config/cities.yaml` — GBFS URLs, BigQuery datasets, timezones for all 5 cities (Washington DC added later as 6th city in 2026-05-08; `cities.yaml` now covers 6)
- [x] `config/gcp_config.yaml` — Pub/Sub topic, BigQuery dataset, local-mode paths

#### Phase 7B — Live Station Data ✅
- [x] `shiny_app/gbfs_client.R` — GBFS v2 client (NYC, Paris, Chicago) + TfL BikePoint (London)
- [x] City drill-down map: individual station markers coloured by available bike count
- [x] Graceful fallback — GBFS failure never crashes the app

#### Phase 7C — FastAPI Integration ✅
- [x] Wire `httr::POST` to Python FastAPI `/predict` in `model_prediction.R`
- [x] `USE_FASTAPI` env var switches prediction engine (FastAPI RF vs model.csv fallback)
- [x] `docker-compose.yml` — Shiny + FastAPI as co-located services

#### Phase 7D — UC1 Operator Tab ✅
- [x] New Shiny tab: demand vs. station capacity alerts (predicted demand > available bikes)
- [x] Fleet rebalancing heatmap layer on Leaflet
- [x] CSV export of 24-hr demand forecast for operations teams

#### Phase 7E — UC2 Rider Tab ✅
- [x] New Shiny tab: demand score (Low / Medium / High) for next 3 hours
- [x] "Best time to ride today" recommendation
- [x] Natural-language summary: available bikes at nearest station

#### Phase 7F — GCP Streaming Dashboard ✅ (v1.2.0 — 2026-05-16)
- [x] Python pipeline live — `bike_demand.station_snapshots` in BigQuery populated with real GBFS data (Python repo v3.0.0, 2026-05-15)
- [x] `bigrquery` 1.6.2 + 22 deps added to `renv.lock` via `renv::record()`; `shiny_app/bigquery_client.R` created
- [x] Live 5-min windowed avg/min/max bike availability on the GCP Stream tab; auto-refresh every 5 min

#### Phase 7G — Documentation ✅
- [x] README architecture diagram updated with full v1.1 stack
- [x] Tech Stack and Roadmap updated for Phase 7 scope

#### Phase 7H — Containerisation & CI ✅
- [x] `Dockerfile.shiny` — rocker/shiny:4.4.3 base, renv restore via PPM, EXPOSE 3838
- [x] CI extended with Docker Compose smoke test (`docker-compose-build` job)

### ✅ v1.2.0 — Released (2026-05-16)

- [x] `shiny_app/bigquery_client.R` — BQ service-account auth, `query_city_trend()` (2h rolling window), `query_latest_snapshot()` (newest window per city)
- [x] GCP Stream tab — `bigrquery` queries `bike_demand.station_snapshots`; ggplot2 ribbon (min/max band) + avg line; auto-refresh every 5 min
- [x] `renv.lock` — bigrquery 1.6.2 + 22 deps added via `renv::record()` (182 packages total at v1.2.0 ship; 211 today after v1.5 `testthat` + `mockery` and v1.7 `shinytest2` additions)
- [x] Graceful degradation — tab shows 3-step setup instructions when `GOOGLE_APPLICATION_CREDENTIALS` not set

### ✅ v1.3.0 — Released (2026-05-17)

- [x] Feed Health sidebar panel — colour-coded Bootstrap rows (panel-success / panel-warning / panel-danger) per city GBFS feed
- [x] `reactiveTimer(300000)` auto-refresh; `feed_state` reactiveValues; `live_stations_df` reactiveVal replaces startup-only static fetch
- [x] `build_feed_status_text()` + `update_feed_state()` — LIVE / DELAYED / DOWN with minutes-since-last-fetch age
- [x] Shared chart reactives — sidebar and modal consume same reactive object; modal titles reactive to city dropdown
- [x] Demo fallback — `generate_demo_weather_data()` serves synthetic forecast when `OPENWEATHER_KEY` not set; server never crashes
- [x] Three bug fixes: reactive self-invalidation loop (`isolate()`); server crash on missing API key (`tryCatch`); flex-item height collapse (`overflow:hidden` on inner div)

### ✅ v1.4.0 — Released (2026-05-18)

- [x] Seoul RF model — Seoul Open Data Plaza OA-15182 (2022–2025, 35,063 rows; refreshed in Python v4.5.0); RMSE **1386.77** bikes/hr post-v4.5.0 (was 1503.52 on 2022–2024 baseline; 1637.84 under ML v4.5.2's time-ordered split); served via FastAPI endpoint
- [x] Paris RF model — Vélib' Métropole open data (2023–2024, 17,539 rows; 2022 dropped in v4.3.0 as a data-quality gate); RMSE **20.51** bikes/hr post-v4.3.0 (was 23.30 in v1.4.0 baseline; 25.18 under ML v4.5.2's time-ordered split); HOUR (0.71) top feature; replaces Seoul fallback
- [x] Chicago RF model — Divvy quarterly CSVs (2019–2022, 32,720 rows); RMSE **202.99** bikes/hr at ship (237.87 under ML v4.5.2's time-ordered split); HOUR + TEMPERATURE (0.39 each at ship); replaces Seoul fallback

### ✅ v1.6.0 — Released (2026-05-28)

- [x] GCP Stream pipeline reactivated — `gbfs-poller` Cloud Run + `gbfs-poller-cron` Scheduler (5-min cron, OIDC auth) replaces Dataflow at zero always-free-tier cost; BQ DAY-partitioned (7-day TTL) *(Sprint 1)*
- [x] Hourly reactive weather refresh — `weatherTimer` `reactiveTimer`; sinusoidal diurnal variation (±5°C TEMPERATURE, ±8pp HUMIDITY) in demo fallback *(Sprint 2)*
- [x] Reactive data-source footer + chart subtitles — `build_data_source_footer()` / `build_data_source_subtitle_line()` in `server_helpers.R` *(Sprint 3 — B3)*
- [x] Engine indicator on bike demand chart subtitle — `build_engine_subtitle_line()` reads `USE_FASTAPI` env var *(Sprint 3 — C1)*
- [x] Linear humidity smoother — `stat_smooth(method='lm')` replaces `poly(4)`; subtitle updated *(Sprint 3 — C2)*
- [x] Derived stat-card counts — `count_unique_cities()` + `FORECAST_HOURS_CONSTANT` replace hardcoded values *(Sprint 3 — C3)*
- [x] Per-city quantile demand thresholds — city-specific q33/q67 per `group_by(CITY_ASCII)` replace global 1,000 / 3,000 fixed thresholds *(Sprint 3 — C4)*
- [x] Operator alert rewrite — `compute_operator_alert_level()` with zero-bike-station % logic; demand framed as capacity-planning context *(Sprint 3 — C5)*
- [x] CSV download: timestamped filename + 4-row `#`-prefixed metadata header; `WIND_SPEED` column restored; `quote=FALSE` for pandas compatibility *(Sprint 3 — C6)*
- [x] testthat suite extended to 74 tests / 116 assertions across 8 test files *(Sprint 3)*

### ✅ v1.7.0 — Released (2026-06-02)

- [x] shinytest2 AppDriver golden-path suite — 4 `AppDriver` browser-level integration tests (demo-mode boot, city-selector reactive chain, demo city count, Leaflet map render) in `tests/testthat/test-shinytest2-golden-path.R`; skip guard auto-skips without Chrome *(Sprint 2; the file skipped silently in CI until the 2026-12-04 fix)*
- [x] Dedicated `shinytest2` CI job (5th job) — Chromium via apt, `CHROMOTE_CHROME=/usr/bin/chromium-browser` env var; runs after `testthat`, parallel with Docker build; all 5 CI jobs green *(Sprint 2)*
- [x] `## ⚙️ Production Readiness` README section — documents deployed infrastructure and the engineering scaling path *(Sprint 2)*

### ✅ v1.8.0 — Released (2026-12-03)

- [x] City-local time and real rain in model inputs (F1, F2)
- [x] Live Map: % of peak comparison, demand bands, rain bars, What Drives Demand chart (feature importances exported from ML repo `1b68520`)
- [x] Operator rebalancing planner with suggested moves and map lines
- [x] Rider best time (skips night and rain) + ride-planner timeline
- [x] GCP Stream feed health (LIVE / DELAYED / STOPPED) + status badge + corrected explainer
- [x] CI moved to `ubuntu-26.04`; testthat suite 122 tests / 214 assertions

### ✅ v1.9.0 — Released (2026-12-04)

- [x] Find a Bike: Few bikes / Some / Plenty station filter with measured or rule thresholds and a note that follows the pick
- [x] Coming-demand rebalancing: Empty soon / Balanced / Full soon from each station's measured 30-minute change (ML `v4.6.0` calibration job)
- [x] Expand windows on all five Operator right-pane cards and the Rider ride planner; bigger text in all expand-window charts
- [x] Fix: Operator demand-by-slot bars each at their own height
- [x] Licence changed to All Rights Reserved (2026-12-03; earlier MIT copies stay MIT)
- [x] testthat suite 164 tests / 356 assertions; AppDriver 6 tests, now genuinely run in CI (they had been silently skipped since v1.7.0; fixed 2026-12-04)

### 🔮 Backlog — Priority Ordered

- [x] Washington DC added — Capital Bikeshare GBFS v2, RF model RMSE 119.31 bikes/hr at ship (123.42 under ML v4.5.2's time-ordered split)
- [x] ~~**Priority 4**~~ — Train Paris + Chicago RF models (v1.4.0) ✅ Shipped 2026-05-18
- [x] ~~**Priority 5**~~ — testthat suite (36 tests / 62 assertions at v1.5.0 ship; 74 tests / 116 assertions after Sprint 2–3 across 8 test files; 78 tests / 120 assertions total after v1.7.0 shinytest2 AppDriver additions across 9 test files) covering model_prediction.R, server_helpers.R, gbfs_client.R, bigquery_client.R + GitHub Actions CI ✅ Shipped 2026-05-19 (v1.5.0); extended through v1.7.0 (2026-06-02)
- [x] ~~**Priority 7**~~ — Seoul GBFS integration ✅ Shipped on `sample` key 2026-05-17 (commit `8682242`); full-coverage upgrade demoted 2026-05-23 to runtime `.Renviron` config — see "Optional — Seoul full-coverage upgrade" in How to Run
- [ ] **Priority 8** — Expand to 8 cities — San Francisco (Ford GoBike) or Amsterdam (OV-fiets)
- [ ] Station-level demand forecast for the Operator target fill (the 30-minute outlook already uses each station's measured change since v1.9.0)
- [ ] Drift detection + retraining policy — ML `v4.7.0`
- [ ] Hover tooltips on charts (plotly or ggiraph; adds a dependency to a ~46 min cold CI build)

---

## 📂 Dataset

The project started with one dataset and grew to six as the system expanded from capstone to production. Each city required its own source, schema alignment, and data-quality decisions.

### 🎓 Capstone origin — Seoul (UCI)

| Attribute | Detail |
|-----------|--------|
| **Name** | Seoul Bike Sharing Demand |
| **Source** | UCI Machine Learning Repository |
| **Records** | 8,760 hourly observations in the UCI release; 8,465 in the IBM capstone copy in `data/raw/` |
| **Period** | December 2017 – November 2018 |
| **Features** | 14 — weather (temperature, humidity, wind speed, visibility, solar radiation, rainfall, snowfall) + temporal (date, hour, season, holiday, functioning day) |
| **Target** | `rented_bike_count` — bikes rented per hour |
| **License** | Creative Commons Attribution 4.0 |

Sathishkumar V.E., Park J., Cho Y. (2020). *Using data mining techniques for bike sharing demand prediction in metropolitan city.* Computer Communications, 153, 353–366.

### 🌍 Production city datasets

| City | Source | Records | Period | Notes |
|------|--------|---------|--------|-------|
| **Seoul** | Seoul Open Data Plaza OA-15182 + Open-Meteo | 35,063 hourly rows | 2022–2025 | Replaces UCI baseline for the Python RF model (v4.5.0); public download, no auth |
| **Paris** | Vélib' Métropole open data + Open-Meteo | 17,539 hourly rows | 2023–2024 | 2022 export dropped as data-quality gate (rush-hour peaks two hours later than 2023–2024; root cause not identified; reversible) |
| **Chicago** | Divvy quarterly trip CSVs + Open-Meteo | 32,720 hourly rows | 2019–2022 | Trip-level CSVs aggregated to city-wide hourly demand |
| **New York** | BigQuery `new_york_citibike` + Open-Meteo | 34,187 hourly rows | 2014–2018 | Public dataset; fetched via `data/fetch_nyc_weather.py`; RMSE 660.64 bikes/hr (ML v4.6.1; fast ridership growth and a 2016–17 source gap) |
| **Washington DC** | Capital Bikeshare trip CSVs + Open-Meteo | 37,663 hourly rows | 2014–2018 | Aggregated via `data/fetch_dc_weather.py`; RMSE 123.09 bikes/hr (ML v4.6.1) |
| **London** | Kaggle London Bike Sharing (TfL) | 17,414 hourly rows | 2015–2017 | Weather included in the Kaggle file; prepared via `data/prepare_city_data.py`; RMSE 312.92 bikes/hr (ML v4.6.1) |

### ⚖️ Data terms and attribution

Each source keeps its own licence and terms; this project follows them and is not affiliated with or endorsed by any bike-share operator or transport authority. Operator names are used only to identify where the data comes from.

| Source | Terms |
|---|---|
| London live stations (TfL BikePoint) | Powered by TfL Open Data — [TfL Transport Data Service terms](https://tfl.gov.uk/corporate/terms-and-conditions/transport-data-service) (based on the Open Government Licence v2.0) |
| New York, Chicago, Washington DC (Citi Bike, Divvy, Capital Bikeshare) | Data provided by Lyft Bikes and Scooters, LLC under each system's data licence agreement (e.g. [Citi Bike](https://ride.citibikenyc.com/data-sharing-policy)); names and logos belong to their owners |
| Paris (Vélib' Métropole) | [Licence Ouverte / Open Licence (Etalab)](https://prim.iledefrance-mobilites.fr/en/apis/idfm-velib) |
| Seoul (Seoul Open Data Plaza) | Terms on the [dataset page](https://data.seoul.go.kr/dataList/OA-15182/F/1/datasetView.do) |
| Weather (Open-Meteo, OpenWeather) | Each provider's attribution terms ([Open-Meteo](https://open-meteo.com/), [OpenWeather](https://openweathermap.org/)) |

---

## 👤 Author

**Deepan Mehta**

- Data Analytics → Data Engineering → AI/ML Engineering
- Focused on building end-to-end data and ML systems combining analytics, automation, and deployment
- Experience in ETL pipelines, predictive modelling, and interactive dashboards

🔗 GitHub: [deepan-mehta-analytics](https://github.com/deepan-mehta-analytics)

---

## 📜 License

**All rights reserved.** © 2026 Deepan Mehta. The code is published for viewing only; no licence is granted to use, copy, modify or distribute it without written permission — see [LICENSE](LICENSE). Versions up to and including `7f5b1c0` (release `v1.8.0`) were released under the MIT License, and copies of those versions stay under it.

---

## 📚 References

1. Sathishkumar V.E., Park J., Cho Y. (2020). *Using data mining techniques for bike sharing demand prediction in metropolitan city.* Computer Communications, 153, 353–366.
2. Seoul Bike Sharing Demand Dataset — UCI Machine Learning Repository
3. Luo Y., Grossman J., Ahuja R. et al. — IBM Skills Network / Coursera: *IBM Data Analytics Professional with Excel and R*
4. OpenWeather 5-Day Forecast API — https://openweathermap.org/forecast5

---
