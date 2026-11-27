# ============================================================================
# server_helpers.R — Pure helper functions consumed by server.R
# Extracted so testthat can unit-test them without spinning up a Shiny session.
# Each function takes plain inputs and returns plain strings.
# ============================================================================

# ── B3: Footer message based on live/demo split across cities ─────────────────
# Input:  df with CITY_ASCII and data_source columns
# Output: character string suitable for renderUI (HTML-safe plain text)
build_data_source_footer <- function(df) {
  if (nrow(df) == 0L) return("Powered by OpenWeather API")                   # transient: reactive fired pre-load
  if (!"data_source" %in% colnames(df)) {                                    # contract violation, not transient
    warning("build_data_source_footer: 'data_source' column missing from input df")   # surface in R console
    return("Powered by OpenWeather API")                                    # degrade to safe string for UI
  }
  # precondition: data_source is uniform within each city (set at generator level)
  per_city <- unique(df[, c("CITY_ASCII", "data_source")])                  # one row per city
  total    <- nrow(per_city)                                                # total cities in current frame
  demo_n   <- sum(per_city$data_source == "demo_fallback")                  # cities currently on fallback
  if (demo_n == 0L) return("Powered by OpenWeather API")                    # all live → simple claim
  if (demo_n == total) {                                                    # all demo → actionable hint
    return("Demo data — OPENWEATHER_KEY not set; live forecasts disabled")
  }
  sprintf("Powered by OpenWeather API — %d of %d cities on demo fallback",
          demo_n, total)                                                    # mixed-state count
}

# ── B3: Per-chart subtitle line indicating data source for the displayed city ─
# Input:  src       — "openweather_live" or "demo_fallback" (NULL / NA degrade to demo string)
#         build_time — POSIXct timestamp (chart build moment, UTC-format applied)
# Output: character string for ggplot subtitle (single line)
build_data_source_subtitle_line <- function(src, build_time) {
  if (identical(src, "openweather_live")) {                                 # exact-match: NULL/NA fall through
    return(sprintf("Source: OpenWeather, refreshed %s UTC",
                   format(build_time, "%H:%M", tz = "UTC")))                # formatted HH:MM UTC
  }
  "Source: Demo fallback — set OPENWEATHER_KEY in .Renviron and restart"   # actionable user hint
}

# ── C5: Operator alert level based on snapshot state (no forecast comparison) ─
# Inputs (all integers/numerics):
#   n_stations       — total stations in the city
#   n_empty_stations — stations with zero bikes available
#   total_bikes      — sum of bikes available across all stations
#   total_capacity   — sum of dock capacity across all stations
#   red_pct, amber_pct — zero-bike fraction thresholds
#   fill_pct         — fleet fill-rate threshold below which amber fires
# Output: one of "red", "amber", "green"
compute_operator_alert_level <- function(n_stations, n_empty_stations,
                                          total_bikes, total_capacity,
                                          red_pct, amber_pct, fill_pct) {
  if (n_stations == 0L || total_capacity == 0L) return("red")               # degenerate: no fleet → critical
  zero_frac <- n_empty_stations / n_stations                                # fraction of stations with 0 bikes
  fill_frac <- total_bikes / total_capacity                                 # fleet-wide fill rate
  if (zero_frac >= red_pct)                          return("red")          # critical: many empty stations
  if (zero_frac >= amber_pct || fill_frac < fill_pct) return("amber")       # warning: either condition
  "green"                                                                   # healthy
}

# ── C1: Engine indicator line for bike-demand chart subtitle ─────────────────
# Reads USE_FASTAPI at call time (chart-render time). The env var is set at
# container/process start so the value is stable across renders. No RMSE in UI.
# Tests must use withr::with_envvar() to override the value per-test.
build_engine_subtitle_line <- function() {
  if (identical(Sys.getenv("USE_FASTAPI", unset = "false"), "true")) {     # exact-match "true" only; anything else → local
    return("Engine: FastAPI Random Forest")                                 # FastAPI path: model served via Cloud Run
  }
  "Engine: Local linear regression"                                         # default: model.csv IBM linear regression
}

# ── C3: Stat-card helpers — derived city count + documented forecast horizon ──
count_unique_cities <- function(df) {                                        # used by renderText for stat_cities
  if (nrow(df) == 0L) return(0L)                                             # empty df → 0 cities
  length(unique(df$CITY_ASCII))                                              # unique city count
}

# Forecast horizon is genuinely fixed: OpenWeather 5-day/3-hour API yields
# 8 slots × 3 hours = 24 hours. Documented as a string for direct render.
FORECAST_HOURS_CONSTANT <- "24"

# ── C6: CSV download helpers ─────────────────────────────────────────────────
# Filename pattern: bike-demand-forecast-<city-slug>-<YYYYMMDD-HHMM>.csv (UTC)
build_csv_filename <- function(city, exported_at) {
  slug <- tolower(gsub("\\s+", "-", trimws(city)))                          # "Washington DC" → "washington-dc"
  stamp <- format(exported_at, "%Y%m%d-%H%M", tz = "UTC")                   # UTC timestamp YYYYMMDD-HHMM
  sprintf("bike-demand-forecast-%s-%s.csv", slug, stamp)                    # assemble final filename
}

# Header block: 4 commented lines prepended to CSV body
build_csv_header_block <- function(city, source, fmt_start, fmt_end, exported_at) {
  paste(
    sprintf("# Bike Demand 24h Forecast — exported %s UTC",
            format(exported_at, "%Y-%m-%d %H:%M", tz = "UTC")),            # line 1: ISO date + HH:MM UTC
    sprintf("# City: %s", city),                                            # line 2: city name verbatim
    sprintf("# Source: %s", source),                                        # line 3: data source label (live or demo)
    sprintf("# Forecast horizon: %s -> %s UTC", fmt_start, fmt_end),        # line 4: horizon window in UTC (matches line 1)
    sep = "\n"                                                              # newline-separated, no trailing newline
  )
}

# ── Demand filter: level used on the All-cities map ───────────────────────────
# Levels are city-local tertiles of the next 24 hours, so a city's peak slot is
# always "large". The map therefore uses the level of the current (earliest)
# forecast slot: "how busy is this city now compared with its next 24 hours".
# Input:  levels — character vector of per-slot levels for ONE city
#         times  — matching forecast times (POSIXct)
# Output: single string "small" / "medium" / "large" (NA if no slots)
current_slot_level <- function(levels, times) {
  if (length(levels) == 0L) return(NA_character_)                          # no slots → unknown level
  levels[which.min(times)]                                                 # level of the earliest forecast slot
}

# ── Live Map: demand now as % of each city's own peak ─────────────────────────
# Raw numbers are not comparable across cities (Paris predictions are a
# per-station average, Seoul's a city total), so the compare chart shows how
# busy each city is right now relative to its own 24-hour peak.
pct_of_peak <- function(current, peak) {
  ifelse(peak > 0, round(100 * current / peak), 0)                         # whole percent; 0 when no demand at all
}

# ── Live Map: "What drives demand" chart data ─────────────────────────────────
FEATURE_LABELS <- c(                                                       # model column → plain words
  HOUR = "Hour of day", TEMPERATURE = "Temperature", HUMIDITY = "Humidity",
  WIND_SPEED = "Wind", VISIBILITY = "Visibility", DEW_POINT_TEMPERATURE = "Dew point",
  SOLAR_RADIATION = "Sunshine", RAINFALL = "Rain", SNOWFALL = "Snow",
  year = "Year (long-term trend)", month = "Month", day = "Day of month",
  dayofweek = "Day of week", SEASONS = "Season", HOLIDAY = "Public holiday",
  FUNCTIONING_DAY = "Service running"
)

feature_label <- function(feature) {                                       # vectorised lookup
  out <- unname(FEATURE_LABELS[feature])                                   # NA where unknown
  ifelse(is.na(out), feature, out)                                         # unknown names pass through unchanged
}

city_feature_key <- function(city) {                                       # app city name → ML artifact key
  keys <- c("New York" = "nyc", "Washington DC" = "dc")                    # the two that differ from lowercase
  ifelse(city %in% names(keys), unname(keys[city]), tolower(city))         # otherwise just lowercase
}

load_feature_importance <- function(paths = c("feature_importance.csv",                 # Docker image layout
                                              "../data/processed/feature_importance.csv")) {  # repo layout (local dev, tests)
  found <- paths[file.exists(paths)]                                       # first path that exists
  if (length(found) == 0) {                                                # file missing → empty table, chart shows a message
    return(data.frame(city = character(0), feature = character(0), importance = numeric(0)))
  }
  utils::read.csv(found[1], stringsAsFactors = FALSE)                      # city, rank, feature, importance
}

top_features <- function(fi, city, n = 6) {                                # a city's top-n factors for the chart
  rows <- fi[fi$city == city_feature_key(city), , drop = FALSE]            # this city's rows
  rows <- rows[order(-rows$importance), , drop = FALSE]                    # highest first
  rows <- utils::head(rows, n)                                             # keep the top n
  data.frame(label = feature_label(rows$feature),                          # plain words
             percent = round(100 * rows$importance),                       # whole percent of the model's weight
             stringsAsFactors = FALSE)
}

# ── Demand selector: which level is picked after a button click ───────────────
# One level at a time: clicking a level picks it, clicking the picked level
# again clears the choice (NULL = show everything).
# Input:  current — the picked level or NULL; clicked — "small" / "medium" / "large"
# Output: the new picked level, or NULL
next_selected_level <- function(current, clicked) {
  if (!is.null(current) && identical(current, clicked)) return(NULL)       # same button twice → clear
  clicked                                                                  # otherwise pick the clicked level
}

# ── Demand selector: popup listing when a city is at the picked level ─────────
# Input:  city — display name; level — "small" / "medium" / "large"
#         times — POSIXct forecast slots at that level; predictions — matching bikes/hr
# Output: HTML string: heading plus one line per slot, earliest first
level_slots_popup <- function(city, level, times, predictions, tz = "UTC") {  # tz = city zone so times read as local (F1)
  level_word <- c(small = "Low", medium = "Medium", large = "High")[[level]]  # internal level → plain word
  order_idx  <- order(times)                                               # sort slots by time
  lines <- sprintf("%s &nbsp; ~%s bikes/hr",                               # one line per slot
                   format(times[order_idx], "%a %H:%M %Z", tz = tz),       # e.g. "Fri 03:00 KST" in the city's local time
                   trimws(format(round(predictions[order_idx]), big.mark = ",")))  # rounded, thousands separator, no padding
  paste0("<b>", city, "</b><br>",                                          # city name in bold
         "<span style='color:#666;'>", level_word, " demand — next 24 h</span><br>",  # what the list shows
         paste(lines, collapse = "<br>"))                                  # the slot lines
}
