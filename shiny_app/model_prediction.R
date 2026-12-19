# =============================================================================
# model_prediction.R
# -----------------------------------------------------------------------------
# This file contains all the "behind the scenes" logic for the app:
#   1. Fetching live weather forecasts from the OpenWeather API
#   2. Loading a pre-trained regression model from a CSV file
#   3. Predicting bike-sharing demand using that model
#   4. Categorising demand into levels (small / medium / large)
#   5. Combining everything into one tidy data frame for the Shiny app
# =============================================================================


# -----------------------------------------------------------------------------
# SECTION 1 — Load required packages
# -----------------------------------------------------------------------------
# 'if (!require(...))' means: "if this package is NOT already installed,
# install it now, then load it."  This ensures the app works on any machine
# without the user having to run install.packages() manually first.

if (!require(tidyverse)) install.packages("tidyverse")  # Data wrangling tools (dplyr, tibble, etc.)
if (!require(httr))      install.packages("httr")       # Tools for making HTTP/API web requests


# -----------------------------------------------------------------------------
# SECTION 2 — Helper function: safe_val()
# -----------------------------------------------------------------------------
# The OpenWeather API sometimes returns NULL for a field instead of a number.
# In R, appending NULL to a vector silently drops it, making the vector shorter
# than the others — this causes errors later when building a data frame.
#
# safe_val() fixes this: if the value is NULL it returns NA instead,
# which R DOES keep in a vector (it shows up as a missing value placeholder).
#
# Arguments:
#   x       — the value to check (could be a number or NULL)
#   default — what to return if x is NULL (defaults to NA_real_, a numeric NA)

safe_val <- function(x, default = NA_real_) {
  if (is.null(x)) default else x   # Return default if NULL, otherwise return x as-is
}


# -----------------------------------------------------------------------------
# SECTION 2b — Local time + rain helpers (F1 / F2, 2026-11-27)
# -----------------------------------------------------------------------------
# The ML models were trained on each city's LOCAL wall-clock time, so the hour,
# season and date sent to them must be local, not UTC. OpenWeather also reports
# rain per 3-hour slot, which the models use (RAINFALL) and the charts show.

CITY_TIMEZONES <- c(                                   # IANA zone per app city
  "Seoul"         = "Asia/Seoul",                      # KST, UTC+9, no daylight saving
  "London"        = "Europe/London",                   # GMT / BST
  "New York"      = "America/New_York",                # EST / EDT
  "Paris"         = "Europe/Paris",                    # CET / CEST
  "Chicago"       = "America/Chicago",                 # CST / CDT
  "Washington DC" = "America/New_York"                 # same zone as New York
)

city_timezone <- function(city) {                      # zone name for one city
  tz <- unname(CITY_TIMEZONES[city])                   # look the city up (NA if unknown)
  if (length(tz) == 0 || is.na(tz)) "UTC" else tz      # unknown city → UTC so nothing breaks
}

season_from_month <- function(month) {                 # month 1-12 → app season label (vectorised)
  dplyr::case_when(
    month >= 3 & month <= 5  ~ "SPRING",               # Mar-May
    month >= 6 & month <= 8  ~ "SUMMER",               # Jun-Aug
    month >= 9 & month <= 11 ~ "AUTUMN",               # Sep-Nov
    TRUE                     ~ "WINTER"                # Dec-Feb (and NA → WINTER as before)
  )
}

local_time_parts <- function(dt_utc, city) {           # UTC instants → local hour/month/stamp/zone label
  tz <- city_timezone(city)                            # the city's zone
  list(
    local_string = format(dt_utc, "%Y-%m-%d %H:%M:%S", tz = tz),  # local "YYYY-MM-DD HH:MM:SS"
    hour         = as.integer(format(dt_utc, "%H", tz = tz)),     # local hour 0-23
    month        = as.integer(format(dt_utc, "%m", tz = tz)),     # local month 1-12
    tz_abbr      = format(dt_utc, "%Z", tz = tz)                  # e.g. "KST", "EDT"
  )
}

rain_from_slot <- function(slot) {                     # one OpenWeather forecast slot → rain fields
  mm <- slot$rain$`3h`                                 # rain volume over the 3 hours (mm), absent when dry
  list(
    mm_3h = if (is.null(mm)) 0 else as.numeric(mm),    # 0 mm when the block is missing
    prob  = if (is.null(slot$pop)) 0 else as.numeric(slot$pop)   # probability of precipitation 0-1
  )
}


# -----------------------------------------------------------------------------
# SECTION 3 — get_weather_forecaset_by_cities()
# -----------------------------------------------------------------------------
# Loops over a list of city names, calls the OpenWeather forecast API
# for each one, and collects the results into vectors which are then combined
# into a single tidy data frame (tibble) at the end.
#
# Argument:
#   city_names — a character vector of city names e.g. c("Seoul", "London")
#
# Returns: a tibble with one row per forecast time slot per city

get_weather_forecaset_by_cities <- function(city_names) {
  
  # --- Initialise empty typed vectors ---
  # We use typed empty vectors (character(0), numeric(0)) instead of plain c().
  # In R, c() returns NULL, and tibble() will refuse NULL columns.
  # Typed empty vectors are safe — they just produce a zero-row tibble if
  # the API returns nothing at all.
  
  city                   <- character(0)  # Will hold the city name for each forecast row
  weather                <- character(0)  # Weather condition e.g. "Rain", "Clouds"
  temperature            <- numeric(0)    # Temperature in Celsius
  visibility             <- numeric(0)    # Visibility in metres
  humidity               <- numeric(0)    # Relative humidity as a percentage
  wind_speed             <- numeric(0)    # Wind speed in metres per second
  seasons                <- character(0)  # Season derived from the forecast month
  hours                  <- numeric(0)    # Hour of day (0–23) of each forecast slot
  forecast_date          <- character(0)  # Full datetime string from the API
  weather_labels         <- character(0)  # Short HTML label for the overview map popup
  weather_details_labels <- character(0)  # Detailed HTML label for the drill-down popup
  local_datetimes        <- character(0)  # F1: city-local "YYYY-MM-DD HH:MM:SS" of each slot
  tz_abbrs               <- character(0)  # F1: local zone label, e.g. "KST"
  rain_mm                <- numeric(0)    # F2: rain over the 3-hour slot (mm)
  rain_prob              <- numeric(0)    # F2: probability of precipitation (0-1)

  
  # --- Loop over each city ---
  for (city_name in city_names) {
    
    # The base URL for the OpenWeather 5-day / 3-hour forecast endpoint
    url_get <- "https://api.openweathermap.org/data/2.5/forecast"
    
    # Your OpenWeather API key — stored in .Renviron so it stays out of source code.
    # To set this up: run usethis::edit_r_environ() and add the line:
    #   OPENWEATHER_KEY=your_actual_key_here
    # Then restart R. Sys.getenv() reads it back safely at runtime.
    api_key <- Sys.getenv("OPENWEATHER_KEY")
    
    # Build the query parameters that get appended to the URL:
    #   q     = city name to search for
    #   appid = your API key for authentication
    #   units = "metric" means temperatures come back in Celsius
    forecast_query <- list(q = city_name, appid = api_key, units = "metric")
    
    # Make the HTTP GET request to the API and store the response object
    response <- GET(url_get, query = forecast_query)
    
    # --- Check for HTTP errors ---
    # http_error() returns TRUE if the server responded with an error code
    # (e.g. 401 Unauthorised = bad API key, 404 Not Found = city not recognised)
    if (http_error(response)) {
      json_err <- content(response, as = "parsed")   # Parse the error response body
      stop(paste0(
        "API error for city '", city_name, "': ",
        "HTTP ", status_code(response), " -- ",       # Show the numeric status code
        safe_val(json_err$message, "no message returned"),  # Show API's error message
        "\nCheck that your API key is valid and active."
      ))
    }
    
    # Parse the successful JSON response into an R list
    json_list <- content(response, as = "parsed")
    
    # The forecast data lives inside the "list" element of the response
    # Limit to first 8 slots = next 24 hours (8 x 3h intervals)
    results <- head(json_list$list, 8)
    
    # --- Guard: skip city if the results list is empty ---
    # is.null() catches a missing element; length() == 0 catches an empty list
    if (is.null(results) || length(results) == 0) {
      warning(paste("No forecast results returned for city:", city_name))
      next   # 'next' skips the rest of this loop iteration and moves to the next city
    }
    
    
    # --- Loop over each forecast time slot for this city ---
    # The full API returns up to 40 slots (5 days × 8 slots per day, every 3 hours)
    for (result in results) {
      
      # Append the city name to the city vector (one entry per forecast slot)
      city <- c(city, city_name)
      
      # Extract the main weather condition (e.g. "Rain", "Clouds", "Clear")
      # safe_val() protects against the field being NULL in the API response
      weather <- c(weather, safe_val(result$weather[[1]]$main, "Unknown"))
      
      # --- Extract numeric weather variables ---
      # Each is wrapped in safe_val() so a missing API field becomes NA
      # rather than being silently dropped (which would shorten the vector)
      temp_val <- safe_val(result$main$temp)       # Temperature °C
      vis_val  <- safe_val(result$visibility)      # Visibility in metres
      hum_val  <- safe_val(result$main$humidity)   # Humidity %
      wind_val <- safe_val(result$wind$speed)      # Wind speed m/s
      
      # Append each value to its respective vector
      temperature <- c(temperature, temp_val)
      visibility  <- c(visibility,  vis_val)
      humidity    <- c(humidity,    hum_val)
      wind_speed  <- c(wind_speed,  wind_val)
      
      # --- Parse the forecast datetime string ---
      # dt_txt comes from the API as a string like "2024-04-13 12:00:00"
      forecast_datetime <- result$dt_txt
      
      # Convert the string to a proper POSIXct datetime object so we can
      # extract the hour and month as numbers reliably
      forecast_dt_parsed <- as.POSIXct(forecast_datetime,
                                       format = "%Y-%m-%d %H:%M:%S",
                                       tz = "UTC")
      
      # F1: hour, month and date come from the city's LOCAL time (the models were trained on local time)
      local <- local_time_parts(forecast_dt_parsed, city_name)  # local hour/month/stamp/zone label
      hour  <- local$hour                                        # local hour (0–23)
      month <- local$month                                       # local month (1–12)
      local_datetimes <- c(local_datetimes, local$local_string)  # local stamp (DATE sent to the model + display)
      tz_abbrs        <- c(tz_abbrs, local$tz_abbr)              # zone label for chart axes

      # F2: rain volume and probability for this slot
      rain     <- rain_from_slot(result)                         # list(mm_3h, prob); zeros when absent
      rain_mm   <- c(rain_mm, rain$mm_3h)                        # mm over 3 hours
      rain_prob <- c(rain_prob, rain$prob)                       # 0-1 probability

      # Store the original (UTC) datetime string — the canonical instant
      forecast_date <- c(forecast_date, forecast_datetime)

      # --- Determine season from the LOCAL month number ---
      season <- season_from_month(month)                         # SPRING / SUMMER / AUTUMN / WINTER
      
      # --- Build HTML popup labels ---
      # paste() with sep="" concatenates strings with no separator between them.
      # These strings contain HTML tags (<b>, </br> etc.) that Leaflet renders
      # as formatted text inside the map popup bubble.
      
      # Short label — just city name + weather condition (used on the overview map)
      weather_label <- paste(sep = "",
                             "<b><a href=''>", city_name, "</a></b>", "</br>",
                             "<b>", safe_val(result$weather[[1]]$main, "N/A"), "</b></br>"
      )
      
      # Detailed label — all weather fields (used in the city drill-down view)
      weather_detail_label <- paste(sep = "",
                                    "<b><a href=''>", city_name, "</a></b>", "</br>",
                                    "<b>", safe_val(result$weather[[1]]$main, "N/A"), "</b></br>",
                                    "Temperature: ", temp_val, " C </br>",
                                    "Visibility: ",  vis_val,  " m </br>",
                                    "Humidity: ",    hum_val,  " % </br>",
                                    "Wind Speed: ",  wind_val, " m/s </br>",
                                    "Datetime: ", forecast_datetime, " </br>"
      )
      
      # Append both labels to their respective vectors
      weather_labels         <- c(weather_labels,         weather_label)
      weather_details_labels <- c(weather_details_labels, weather_detail_label)
      
      # Append season and hour to their vectors
      seasons <- c(seasons, season)
      hours   <- c(hours,   hour)
      
    }  # end inner for loop (forecast slots)
  }    # end outer for loop (cities)
  
  
  # --- Combine all vectors into a single tidy tibble ---
  # Every vector must be the same length — one element per forecast slot.
  # Note: SEASONS uses the full 'seasons' vector (built in the loop),
  # NOT 'season' (which would just be the last single value — a common bug!)
  weather_df <- tibble(
    CITY_ASCII      = city,
    WEATHER         = weather,
    TEMPERATURE     = temperature,
    VISIBILITY      = visibility,
    HUMIDITY        = humidity,
    WIND_SPEED      = wind_speed,
    SEASONS         = seasons,         # <-- plural vector, NOT scalar 'season'
    HOURS           = hours,
    FORECASTDATETIME = forecast_date,
    LOCAL_DATETIME  = local_datetimes, # F1: city-local stamp
    TZ_ABBR         = tz_abbrs,        # F1: local zone label
    RAIN_MM_3H      = rain_mm,         # F2: rain over the slot (mm)
    RAIN_PROB       = rain_prob,       # F2: probability of precipitation
    LABEL           = weather_labels,
    DETAILED_LABEL  = weather_details_labels
  )
  
  return(weather_df)  # Return the completed data frame to the caller
}


# -----------------------------------------------------------------------------
# SECTION 4 — load_saved_model()
# -----------------------------------------------------------------------------
# Reads a pre-trained linear regression model from a CSV file.
# The CSV has two columns: "Variable" (predictor name) and "Coef" (coefficient).
# We turn this into a named numeric vector so we can do:
#   model["TEMPERATURE"]  →  25.17  (the coefficient for temperature)
#
# Argument:
#   model_name — file path to the CSV e.g. "model.csv"
#
# Returns: a named numeric vector of model coefficients

load_saved_model <- function(model_name) {
  
  model <- read_csv(model_name)   # Read the CSV into a data frame
  
  # The Variable column may contain stray quote characters from the CSV export.
  # gsub() finds and removes all " characters from the Variable column.
  model <- model %>%
    mutate(Variable = gsub('"', '', Variable))
  
  # setNames() creates a named vector: the VALUES are the coefficients,
  # and the NAMES are the variable names — so we can look them up by name later.
  coefs <- setNames(model$Coef, as.list(model$Variable))
  
  return(coefs)
}


# -----------------------------------------------------------------------------
# SECTION 5 — predict_bike_demand()
# -----------------------------------------------------------------------------
# Uses the loaded regression model to predict how many bikes will be needed.
# A linear regression model predicts an outcome as a weighted sum of inputs:
#
#   prediction = Intercept
#              + (TEMPERATURE × coef_temp)
#              + (HUMIDITY    × coef_humidity)
#              + ...
#              + season_coefficient
#              + hour_coefficient
#
# Arguments: vectors of weather values — one element per forecast row
# Returns:   integer vector of predicted bike counts (minimum 0, no negatives)

predict_bike_demand <- function(TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY, SEASONS, HOURS) {
  
  # Load the model coefficients from CSV
  model <- load_saved_model("model.csv")
  
  # --- Calculate the continuous weather terms ---
  # This is a vectorised operation: R multiplies each element of TEMPERATURE
  # by model['TEMPERATURE'] simultaneously for all rows at once.
  # model['Intercept'] is the baseline prediction before any inputs are applied.
  weather_terms <- model['Intercept'] +
    TEMPERATURE * model['TEMPERATURE'] +
    HUMIDITY    * model['HUMIDITY']    +
    WIND_SPEED  * model['WIND_SPEED']  +
    VISIBILITY  * model['VISIBILITY']
  
  # --- Calculate season coefficients ---
  # The model has a separate coefficient for each season.
  # We loop over each row's season value and look up the matching coefficient.
  # switch() works like a lookup table: given a season string, return its coefficient.
  # The trailing '0' is a default — if the season doesn't match any case,
  # return 0 instead of NULL (NULL would silently shorten the vector and cause errors).
  season_terms <- c()   # Start with an empty vector to collect results into
  for (season in SEASONS) {
    season_term <- switch(season,
                          'SPRING' = model['SPRING'],
                          'SUMMER' = model['SUMMER'],
                          'AUTUMN' = model['AUTUMN'],
                          'WINTER' = model['WINTER'],
                          0                             # Default: unknown season contributes 0
    )
    season_terms <- c(season_terms, season_term)  # Append this row's season term
  }
  
  # --- Calculate hour-of-day coefficients ---
  # Bike demand varies greatly by time of day (peak commute hours vs. overnight).
  # The model has a separate coefficient for each of the 24 hours.
  # as.character(hour) converts the number to a string for switch() to match on.
  hour_terms <- c()   # Start with an empty vector to collect results into
  for (hour in HOURS) {
    hour_term <- switch(as.character(hour),
                        '0'  = model['0'],  '1'  = model['1'],  '2'  = model['2'],  '3'  = model['3'],
                        '4'  = model['4'],  '5'  = model['5'],  '6'  = model['6'],  '7'  = model['7'],
                        '8'  = model['8'],  '9'  = model['9'],  '10' = model['10'], '11' = model['11'],
                        '12' = model['12'], '13' = model['13'], '14' = model['14'], '15' = model['15'],
                        '16' = model['16'], '17' = model['17'], '18' = model['18'], '19' = model['19'],
                        '20' = model['20'], '21' = model['21'], '22' = model['22'], '23' = model['23'],
                        0                             # Default: unknown hour contributes 0
    )
    hour_terms <- c(hour_terms, hour_term)  # Append this row's hour term
  }
  
  # --- Sum all terms and clamp negatives to zero ---
  # Add all three term vectors together to get the raw prediction for each row.
  # as.integer() rounds to whole numbers (you can't have 1.5 bikes).
  # pmax(..., 0, na.rm=TRUE) is the "parallel maximum" function:
  #   - It compares each element against 0 and keeps whichever is larger.
  #   - This prevents negative predictions (a model can predict < 0 but
  #     you can't have negative bikes in reality).
  #   - na.rm=TRUE means any NA value is treated as 0 rather than crashing.
  regression_terms <- pmax(
    as.integer(weather_terms + season_terms + hour_terms),
    0L,          # Floor value — 0L preserves integer type; 0 (double) would coerce result to numeric
    na.rm = TRUE # Treat NA predictions as 0 instead of propagating the error
  )
  
  return(regression_terms)  # Return the vector of predicted bike counts
}


# -----------------------------------------------------------------------------
# SECTION 5B — predict_bike_demand_fastapi()
# -----------------------------------------------------------------------------
# Alternative prediction engine: calls the Python FastAPI service
# (bike-demand-ml-system repo) via HTTP POST instead of the local model.csv.
#
# Active when USE_FASTAPI env var == "true" (set in Docker Compose or shell).
# Falls back silently to model.csv if FastAPI is unreachable — app never crashes.
#
# Arguments: vectors aligned to forecast rows (one element per row)
#   FORECASTDATETIME — ISO datetime string; used to extract DATE and HOUR
#   TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY — numeric weather fields
#   SEASONS   — character vector: "SPRING"/"SUMMER"/"AUTUMN"/"WINTER" (uppercase)
#   HOURS     — integer vector of hour-of-day (0–23)
#
# Returns: integer vector of predicted bike counts (same length as input)

predict_bike_demand_fastapi <- function(FORECASTDATETIME, TEMPERATURE, HUMIDITY,
                                        WIND_SPEED, VISIBILITY, SEASONS, HOURS,
                                        city = "seoul",             # city name routed to per-city RF artifact
                                        RAINFALL = 0) {             # F2: rain in mm per hour (training unit); 0 when unknown

  # ── Config ────────────────────────────────────────────────────────────────
  fastapi_url <- Sys.getenv("FASTAPI_URL", unset = "http://localhost:8000")  # service endpoint; overridden by Docker Compose or Cloud Run (https://bike-demand-api-246440913351.us-central1.run.app)
  predict_url <- paste0(fastapi_url, "/predict")                              # full POST path

  # ── Season case conversion ─────────────────────────────────────────────────
  # FastAPI was trained on Title Case seasons ("Winter") not uppercase ("WINTER")
  season_map <- c(                          # named vector: uppercase → Title Case
    SPRING = "Spring",                      # map SPRING → Spring
    SUMMER = "Summer",                      # map SUMMER → Summer
    AUTUMN = "Autumn",                      # map AUTUMN → Autumn
    WINTER = "Winter"                       # map WINTER → Winter
  )
  seasons_titled <- unname(season_map[SEASONS])  # look up each season; drops names to keep plain vector

  # ── Date extraction ────────────────────────────────────────────────────────
  # FastAPI expects DATE as "DD/MM/YYYY". Callers pass the city-LOCAL stamp (F1),
  # so the day (and day of week the model derives from it) matches local time.
  forecast_dates <- as.POSIXct(FORECASTDATETIME, tz = "UTC")                     # parse the stamp's wall-clock fields as-is
  date_strings   <- format(forecast_dates, "%d/%m/%Y")                           # reformat to DD/MM/YYYY
  rainfall       <- rep_len(as.numeric(RAINFALL), length(HOURS))                 # F2: one value per row (recycles a scalar 0)

  # ── Build request records ──────────────────────────────────────────────────
  # FastAPI expects {"data": [{...}, {...}]} — one object per forecast row.
  # The API schema requires dew point, solar radiation and snowfall, which the
  # forecast does not supply, so they are sent as 0.0. The models ignore all three
  # since ML v4.6.1. Before that the zeros were not harmless: Seoul's RMSE was 5% higher.
  records <- lapply(seq_along(HOURS), function(i) {  # iterate over each forecast row by index
    list(
      DATE                  = date_strings[i],     # "DD/MM/YYYY" date string
      HOUR                  = as.integer(HOURS[i]),# integer hour (0–23)
      TEMPERATURE           = TEMPERATURE[i],      # degrees Celsius
      HUMIDITY              = HUMIDITY[i],         # percentage (0–100)
      WIND_SPEED            = WIND_SPEED[i],       # m/s
      VISIBILITY            = VISIBILITY[i],       # metres
      DEW_POINT_TEMPERATURE = 0.0,                 # required by the schema, unused by the models
      SOLAR_RADIATION       = 0.0,                 # required by the schema, unused by the models
      RAINFALL              = rainfall[i],         # F2: mm per hour from OpenWeather's 3-hour volume
      SNOWFALL              = 0.0,                 # required by the schema, unused by the models
      SEASONS               = seasons_titled[i],   # Title Case season string
      HOLIDAY               = "No Holiday",        # no holiday calendar loaded; costs London about 8% RMSE
      FUNCTIONING_DAY       = "Yes"                # assume operational during forecast window
    )
  })
  request_body <- list(city = tolower(city), data = records)  # city routes to per-city RF artifact; data = hourly records

  # ── POST to FastAPI ────────────────────────────────────────────────────────
  predictions <- tryCatch({
    response <- POST(                              # send HTTP POST request
      url     = predict_url,                       # FastAPI /predict endpoint
      body    = request_body,                      # request payload
      encode  = "json",                            # serialise list to JSON
      timeout(30)                                  # absorb Cloud Run scale-to-zero cold start (~2.7s boot) + first per-city RF model load (~4.4s); 10s was too tight and fell back to model.csv on the first request
    )

    if (http_error(response)) {                    # non-2xx status → treat as failure
      warning(paste("FastAPI returned HTTP", status_code(response), "— falling back to model.csv"))
      return(NULL)                                 # signal fallback to caller
    }

    parsed      <- content(response, as = "parsed")  # parse JSON response body
    pred_values <- parsed$predictions                 # extract numeric predictions list

    pmax(as.integer(unlist(pred_values)), 0L, na.rm = TRUE)  # coerce to integer; clamp negatives to 0

  }, error = function(e) {
    warning(paste("FastAPI unreachable:", conditionMessage(e), "— falling back to model.csv"))
    NULL  # return NULL so caller can trigger fallback
  })

  # ── Fallback ───────────────────────────────────────────────────────────────
  if (is.null(predictions)) {                        # FastAPI failed or returned NULL
    return(predict_bike_demand(                      # delegate to model.csv linear regression
      TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY, SEASONS, HOURS
    ))
  }

  return(predictions)  # return FastAPI RF predictions
}


# -----------------------------------------------------------------------------
# SECTION 6 — calculate_bike_prediction_level()
# -----------------------------------------------------------------------------
# Classifies each prediction into a tertile-based demand level.
# Thresholds (33rd and 67th percentiles) are computed from the input vector
# itself, so the function MUST be called inside group_by(CITY_ASCII) %>%
# mutate(...) to ensure each city gets its own local thresholds.
# Used to colour-code the map markers (green / yellow / red).
#
# Argument:  predictions — numeric vector of predicted bike counts (one city's slots)
# Returns:   character vector of "small", "medium", or "large"; NA passes through

calculate_bike_prediction_level <- function(predictions) {                  # C4: per-group tertile split
  q33 <- quantile(predictions, 0.33, na.rm = TRUE)                          # 33rd percentile of input
  q67 <- quantile(predictions, 0.67, na.rm = TRUE)                          # 67th percentile of input
  dplyr::case_when(                                                         # vectorised; preserves NA
    is.na(predictions)     ~ NA_character_,                                 # NA in → NA out
    predictions <= q33     ~ "small",                                       # bottom tertile
    predictions <= q67     ~ "medium",                                      # middle tertile
    TRUE                   ~ "large"                                        # top tertile
  )
}


# -----------------------------------------------------------------------------
# SECTION 7 — generate_city_weather_bike_data()
# -----------------------------------------------------------------------------
# This is the main entry point called by server.R.
# It orchestrates all the functions above into one pipeline:
#   1. Load the list of cities from CSV
#   2. Fetch live weather forecasts for those cities
#   3. Add bike demand predictions to each forecast row
#   4. Add demand level labels (small / medium / large)
#   5. Join city coordinates back in and return the final data frame
#
# Returns: a tibble with one row per forecast slot per city,
#          containing weather data, bike predictions, and map labels

generate_city_weather_bike_data <- function() {
  
  # Read the list of cities (with their lat/lng coordinates) from the CSV file
  cities_df <- read_csv("selected_cities.csv")
  
  # Fetch live 24-hour weather forecast data (next 8 x 3-hour slots) for every city in the list
  weather_df <- get_weather_forecaset_by_cities(cities_df$CITY_ASCII)
  
  # Add a BIKE_PREDICTION column — engine selected by USE_FASTAPI env var.
  # USE_FASTAPI=true  → Python FastAPI per-city RF (RMSE per city in the bike-demand-ml-system README) via httr POST
  # USE_FASTAPI=false → local model.csv linear regression (RMSE 334 bikes/hr)
  # The FastAPI path falls back silently to model.csv on any network error.
  use_fastapi <- Sys.getenv("USE_FASTAPI", unset = "false") == "true"  # read env var; default off

  if (use_fastapi) {
    results <- weather_df %>%                           # FastAPI RF prediction path — one API call per city
      group_by(CITY_ASCII) %>%                          # split rows by city so each group gets its own model
      group_modify(~ {                                  # apply function to each city group; .y holds group key
        .x %>% mutate(BIKE_PREDICTION = predict_bike_demand_fastapi(
          LOCAL_DATETIME, TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY, SEASONS, HOURS,  # F1: local stamp, local hour + season
          city = tolower(.y$CITY_ASCII),                # pass lowercase city name to route to correct artifact
          RAINFALL = RAIN_MM_3H / 3                     # F2: 3-hour volume → mm per hour
        ))
      }) %>%
      ungroup() %>%                                     # remove grouping so downstream code sees a flat data frame
      group_by(CITY_ASCII) %>%                          # C4: regroup so tertiles are city-local
      mutate(BIKE_PREDICTION_LEVEL = calculate_bike_prediction_level(BIKE_PREDICTION)) %>%
      ungroup()                                         # flatten back to a plain data frame for the join
  } else {
    results <- weather_df %>%                           # local model.csv fallback path
      mutate(BIKE_PREDICTION = predict_bike_demand(
        TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY, SEASONS, HOURS
      )) %>%
      group_by(CITY_ASCII) %>%                          # C4: city-local quantiles
      mutate(BIKE_PREDICTION_LEVEL = calculate_bike_prediction_level(BIKE_PREDICTION)) %>%
      ungroup()                                         # flatten back to a plain data frame for the join
  }
  
  # Join the city coordinates (LAT, LNG) from cities_df back onto the results.
  # left_join() matches rows by the shared column (CITY_ASCII) and adds the
  # coordinate columns from cities_df to every matching row in results.
  # select() then keeps only the columns the Shiny app actually needs.
  cities_bike_pred <- cities_df %>%
    left_join(results) %>%
    mutate(data_source = "openweather_live") %>%                            # B3: honest live-path source label
    select(
      CITY_ASCII,            # City name (used to filter by dropdown selection)
      LNG, LAT,             # Coordinates (used to place markers on the map)
      TEMPERATURE,           # Temperature for display in the popup
      HUMIDITY,              # Humidity for display in the popup
      WIND_SPEED,            # T7 follow-up: needed by CSV export (operationally relevant)
      BIKE_PREDICTION,       # Predicted number of bikes needed
      BIKE_PREDICTION_LEVEL, # "small", "medium", or "large" (controls marker colour)
      LABEL,                 # Short HTML popup for the overview map
      DETAILED_LABEL,        # Full HTML popup for the city drill-down view
      FORECASTDATETIME,      # Forecast date and time string (UTC, canonical instant)
      LOCAL_DATETIME,        # F1: city-local stamp for display
      TZ_ABBR,               # F1: local zone label
      HOURS,                 # F1: local hour (rider waking-hours rule)
      RAIN_MM_3H,            # F2: rain over the slot (mm)
      RAIN_PROB,             # F2: probability of precipitation
      data_source            # B3: carried through to consumers (openweather_live or demo_fallback)
    )

  return(cities_bike_pred)  # Return the complete data frame to server.R
}


# -----------------------------------------------------------------------------
# SECTION 8 — generate_demo_weather_data()
# -----------------------------------------------------------------------------
# Returns a synthetic 24-hour forecast dataset when the OpenWeather API is
# unavailable (missing or expired OPENWEATHER_KEY).  Uses realistic May values
# per city and the same model.csv linear predictor so BIKE_PREDICTION is real.
#
# Returns: tibble matching the schema of generate_city_weather_bike_data()

generate_demo_weather_data <- function() {

  # ── City parameters — realistic May conditions (metric) ─────────────────────
  city_params <- tibble(                                              # one row per supported city
    CITY_ASCII  = c("Seoul", "London", "New York", "Paris", "Chicago", "Washington DC"),
    LAT         = c(37.5833, 51.5072, 40.6943, 48.8566, 41.8781, 38.8951),
    LNG         = c(127.0000, -0.1275, -73.9249,  2.3522, -87.6298, -77.0364),
    TEMPERATURE = c(18.0, 14.0, 20.0, 16.0, 18.0, 22.0),           # Celsius, typical May daytime
    HUMIDITY    = c(62L, 72L, 58L, 68L, 60L, 65L),                  # percent relative humidity
    WIND_SPEED  = c(3.5, 4.2, 3.8, 3.0, 5.1, 4.4),                 # m/s surface wind
    VISIBILITY  = c(10000L, 8000L, 9000L, 7000L, 10000L, 9500L)     # metres
  )

  # ── Time grid — 8 slots, 3 hours apart from now (UTC) ───────────────────────
  base_time      <- Sys.time()                                        # current UTC time as forecast anchor
  offsets_secs   <- seq(0L, 21L, by = 3L) * 3600L                   # 0, 3, ..., 21 hours in seconds
  slot_times     <- base_time + offsets_secs                          # 8 POSIXct timestamps

  current_month  <- as.integer(format(base_time, "%m", tz = "UTC"))  # month 1-12 for season determination
  current_season <- if      (current_month >= 3L  && current_month <= 5L)  "SPRING"
                    else if (current_month >= 6L  && current_month <= 8L)  "SUMMER"
                    else if (current_month >= 9L  && current_month <= 11L) "AUTUMN"
                    else                                                    "WINTER"

  slots <- tibble(                                                    # one row per forecast slot
    FORECASTDATETIME = format(slot_times, "%Y-%m-%d %H:%M:%S", tz = "UTC"), # "YYYY-MM-DD HH:MM:SS" UTC string
    SEASONS          = current_season,                                         # same season across all slots
    SLOT             = seq_along(slot_times)                                   # slot number 1-8 (drives demo rain)
  )

  # ── Cross-join: 6 cities × 8 slots = 48 rows ────────────────────────────────
  df <- cross_join(city_params, slots)                                # every city paired with every slot

  # ── F1: local hour / stamp / zone per city; F2: plausible demo rain ─────────
  df <- df %>%
    group_by(CITY_ASCII) %>%                                          # one time zone per city
    mutate(
      HOURS          = local_time_parts(as.POSIXct(FORECASTDATETIME, tz = "UTC"), first(CITY_ASCII))$hour,          # local hour 0-23
      LOCAL_DATETIME = local_time_parts(as.POSIXct(FORECASTDATETIME, tz = "UTC"), first(CITY_ASCII))$local_string,  # local stamp
      TZ_ABBR        = local_time_parts(as.POSIXct(FORECASTDATETIME, tz = "UTC"), first(CITY_ASCII))$tz_abbr        # zone label
    ) %>%
    ungroup() %>%
    mutate(
      RAIN_MM_3H = ifelse(SLOT %in% c(3L, 4L) & CITY_ASCII %in% c("London", "Paris"), 1.5, 0),  # demo: a wet afternoon in two cities
      RAIN_PROB  = ifelse(RAIN_MM_3H > 0, 0.7, 0.1)                   # likely rain where it rains, low elsewhere
    ) %>%
    select(-SLOT)                                                     # helper column no longer needed

  # ── Apply diurnal temperature/humidity variation ──────────────────────────────
  # Replaces the city-constant TEMPERATURE and HUMIDITY from city_params with
  # slot-varying sinusoids so the chart shows a realistic curve instead of a flat line.
  # TEMPERATURE peaks ~12:00 UTC (noon), troughs ~00:00 UTC (midnight), amplitude ±5 °C.
  # HUMIDITY inversely correlated, amplitude ±8 pp, bounded to 35–95 %.
  # HOURS is already an integer 0-23 column in df from the slots tibble.
  df <- df %>%
    mutate(
      TEMPERATURE = TEMPERATURE + 5 * sin((as.numeric(HOURS) - 6) * pi / 12),   # diurnal cycle
      HUMIDITY    = pmin(95L, pmax(35L, HUMIDITY + as.integer(                   # inverse, bounded
                      round(-8 * sin((as.numeric(HOURS) - 6) * pi / 12)))))
    )

  # ── Bike demand prediction + HTML popup labels ───────────────────────────────
  df %>%
    group_by(CITY_ASCII) %>%                                                # C4: city-local quantiles for demo path too
    mutate(
      BIKE_PREDICTION       = predict_bike_demand(                    # model.csv linear regression
        TEMPERATURE, HUMIDITY, WIND_SPEED, VISIBILITY, SEASONS, HOURS
      ),
      BIKE_PREDICTION_LEVEL = calculate_bike_prediction_level(BIKE_PREDICTION),  # "small"/"medium"/"large"
      LABEL                 = paste0(                                 # short popup for overview map
        "<b><a href=''>", CITY_ASCII, "</a></b></br>",
        "<b>[Demo — Clear]</b></br>"
      ),
      DETAILED_LABEL        = paste0(                                 # full popup for city drill-down
        "<b><a href=''>", CITY_ASCII, "</a></b></br>",
        "<b>[Demo data — weather API key not set]</b></br>",
        "Temperature: ", TEMPERATURE, " C </br>",
        "Visibility: ",  VISIBILITY,  " m </br>",
        "Humidity: ",    HUMIDITY,    " % </br>",
        "Wind Speed: ",  WIND_SPEED,  " m/s </br>",
        "Datetime: ",    FORECASTDATETIME, " </br>"
      )
    ) %>%
    ungroup() %>%                                                           # flatten before appending source label
    mutate(data_source = "demo_fallback") %>%                               # B3: honest demo-path source label
    select(                                                            # keep columns server.R + download handler expect
      CITY_ASCII, LNG, LAT,
      TEMPERATURE, HUMIDITY, WIND_SPEED,                                # T7 follow-up: WIND_SPEED kept for CSV export
      BIKE_PREDICTION, BIKE_PREDICTION_LEVEL,
      LABEL, DETAILED_LABEL,
      FORECASTDATETIME,
      LOCAL_DATETIME, TZ_ABBR, HOURS,                                  # F1: local time columns
      RAIN_MM_3H, RAIN_PROB,                                           # F2: rain columns
      data_source                                                      # B3: carried through to consumers
    )
}