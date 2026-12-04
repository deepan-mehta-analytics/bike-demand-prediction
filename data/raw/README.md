# 📂 Raw Data

This directory contains the original, unmodified datasets used as inputs for the bike demand prediction system.

---

## 📌 Description

The raw data represents the **initial ingestion layer** of the pipeline and is preserved in its original format to ensure reproducibility and traceability.

No transformations, cleaning, or feature engineering steps are applied at this stage.

---

## 📄 Files

### 1. `seoul_bike_sharing.csv`

- Core dataset containing historical bike rental data: the IBM capstone copy of the UCI Seoul Bike Sharing Demand data (8,465 hourly rows, 1 Dec 2017 – 30 Nov 2018; the full UCI release has 8,760)
- Includes:
  - Date and time information
  - Weather conditions (temperature, humidity, wind speed, visibility, dew point, solar radiation, rainfall, snowfall)
  - Holiday and seasonal indicators
  - Bike rental counts

---

### 2. `selected_cities.csv`

- The 6 cities used for API-based forecasting (Seoul, New York, London, Paris, Chicago, Washington DC) with latitude and longitude
- Supports real-time prediction workflows
- Used in conjunction with the OpenWeather API

---

## ⚙️ Usage

This data is used in:

- **Data Collection / Ingestion**
- **Exploratory Data Analysis (EDA)**
- **Initial feature extraction**

---

## ⚠️ Notes

- Files in this folder should remain **unchanged**
- Any preprocessing must be done in the `data/processed/` directory
- Acts as the **single source of truth** for the pipeline
