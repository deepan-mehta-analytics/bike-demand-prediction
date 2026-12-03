# 📂 Processed Data

This directory contains cleaned and transformed datasets used for modelling, analysis, and prediction.

---

## 📌 Description

The processed data represents the **transformation layer** of the pipeline, where raw data is:

- Cleaned
- Standardised
- Enriched with engineered features

These datasets are optimised for machine learning and downstream analytics.

---

## 📄 Files

### 1. `clean_bike_data.csv`

- Cleaned version of the raw dataset
- Includes:
  - Parsed datetime features
  - Removed missing or inconsistent values
  - Standardised column formats
  - Derived temporal features (hour, day, season)

---

### 2. `model.csv`

- Linear-model coefficient table for the IBM Capstone Shiny deployment model (33 rows × 2 columns: `Variable`, `Coef`)
- Provided by IBM Skills Network; consumed by `shiny_app/model_prediction.R` when `USE_FASTAPI=false`, and as the fallback when the FastAPI service is unreachable
- Includes:
  - Intercept and weather coefficients (temperature, humidity, wind speed, visibility)
  - Per-season offsets
  - 24 per-hour offsets
- Not a generated output — supplied as-is; `Dockerfile.shiny` copies it into the image and CI copies it into `shiny_app/` before tests

---

### 3. `feature_importance.csv`

- Per-city Random Forest factor weights (columns `city`, `rank`, `feature`, `importance`; one block per city, six cities)
- Exported from the trained v4.5.1 models by `models/export_feature_importance.py` in the [bike-demand-ml-system](https://github.com/deepan-mehta-analytics/bike-demand-ml-system) repo (`reports/feature_importance.csv` there) and copied here
- Drives the Live Map **What Drives Demand** chart (v1.8.0); `Dockerfile.shiny` copies it into the image, and the app falls back to this path when run from `shiny_app/`
- Regenerate: run the export script in the ML repo, then copy the CSV here

---

## ⚙️ Usage

This data is used in:

- **Model Training**
- **Model Evaluation**
- **Feature Importance Analysis**
- **Prediction Pipeline**

---

## 🔁 Pipeline Flow

Raw Data → Cleaning → Feature Engineering → Model Dataset

---

## ⚠️ Notes

- Files in this directory are **generated outputs**
- Should not be manually edited
- Regenerated through notebooks or pipeline scripts
