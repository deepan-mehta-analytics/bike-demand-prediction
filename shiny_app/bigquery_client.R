# =============================================================================
# bigquery_client.R
# Phase 7F — GCP Streaming Dashboard
# Authenticates with BigQuery and queries bike_demand.station_snapshots,
# the table written by the Cloud Run GBFS poller (gbfs-poller Cloud Run service).
#
# BQ table: bike-demand-ml-system.bike_demand.station_snapshots
# Schema  : city | station_id | station_name | window_start | window_end |
#           avg_bikes_available | min_bikes_available | max_bikes_available |
#           total_snapshots
# City slugs: nyc, dc, london, chicago  (from gcp_config.yaml in the Python repo)
# =============================================================================

# ── City Lookup Tables ────────────────────────────────────────────────────────

BQ_CITY_SLUG_TO_NAME <- c(                    # Python pipeline slug → Shiny display name
  nyc     = "New York",                       # Citi Bike NYC
  dc      = "Washington DC",                  # Capital Bikeshare
  london  = "London",                         # TfL Santander Cycles
  chicago = "Chicago"                         # Divvy Bikes
)

BQ_CITY_NAME_TO_SLUG <- setNames(             # reverse: display name → BQ slug for WHERE clauses
  names(BQ_CITY_SLUG_TO_NAME),                # slugs become the values
  BQ_CITY_SLUG_TO_NAME                        # display names become the keys
)

BQ_PROJECT_ID <- "bike-demand-ml-system"      # GCP project ID (from Python repo config/gcp_config.yaml)

BQ_TABLE <- paste0(                           # fully qualified BQ table reference with backtick quoting
  "`", BQ_PROJECT_ID, ".bike_demand.station_snapshots`"
)


# ── Authentication ────────────────────────────────────────────────────────────
# Requires GOOGLE_APPLICATION_CREDENTIALS to point to a service account JSON file.
# Explicit service-account-only auth: avoids triggering interactive OAuth in Shiny.
# Returns TRUE on success, FALSE on any failure (never crashes the app).
bq_auth_safe <- function() {
  if (!requireNamespace("bigrquery", quietly = TRUE)) {  # package not installed yet
    message("[BigQuery] bigrquery not installed — run renv::install('bigrquery') then renv::snapshot().")
    return(FALSE)                                         # caller shows setup instructions in the tab
  }
  key_path <- Sys.getenv("GOOGLE_APPLICATION_CREDENTIALS", unset = "")  # path to service account JSON
  if (nchar(key_path) == 0) {                            # env var not configured
    message("[BigQuery] GOOGLE_APPLICATION_CREDENTIALS not set — GCP Stream tab disabled.")
    return(FALSE)
  }
  if (!file.exists(key_path)) {                          # env var set but the file doesn't exist
    warning("[BigQuery] Credentials file not found: ", key_path)
    return(FALSE)
  }
  tryCatch({
    bigrquery::bq_auth(path = key_path)                  # authenticate with service account JSON
    message("[BigQuery] Authenticated via service account key.")
    TRUE
  }, error = function(e) {
    warning("[BigQuery] Auth failed: ", conditionMessage(e))
    FALSE
  })
}


# ── City Trend Query ──────────────────────────────────────────────────────────
# Queries the last `hours_back` hours of station_snapshots for one city.
# Groups by window_start → one row per 5-minute window with per-station avg/min/max.
# Returns a data frame or NULL on failure / empty result.
query_city_trend <- function(city_name, hours_back = 2) {
  city_slug <- BQ_CITY_NAME_TO_SLUG[city_name]           # resolve display name → pipeline slug
  if (is.na(city_slug)) {                                 # city not in the pipeline config
    warning("[BigQuery] Unknown city for BQ query: ", city_name)
    return(NULL)
  }
  sql <- paste0(                                          # build parameterised SQL
    "SELECT ",
    "  city, ",
    "  window_start, ",
    "  ROUND(AVG(avg_bikes_available), 1) AS avg_bikes, ",  # mean bikes per station in window
    "  MIN(min_bikes_available)           AS min_bikes, ",  # emptiest station seen in window
    "  MAX(max_bikes_available)           AS max_bikes, ",  # fullest station seen in window
    "  COUNT(*)                           AS n_stations ",  # stations reporting in this window
    "FROM ", BQ_TABLE, " ",
    "WHERE window_start >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL ", hours_back, " HOUR) ",
    "  AND city = '", city_slug, "' ",                    # single-city filter
    "GROUP BY city, window_start ",                        # one aggregate row per 5-min window
    "ORDER BY window_start ASC"                            # ascending so chart reads left-to-right
  )
  tryCatch({
    result <- bigrquery::bq_project_query(BQ_PROJECT_ID, sql)  # execute query; returns BQ temp table ref
    df     <- bigrquery::bq_table_download(result, quiet = TRUE)  # download rows into an R data frame
    if (nrow(df) == 0) return(NULL)                        # empty window — pipeline not running
    df$window_start <- as.POSIXct(df$window_start, tz = "UTC")  # BQ TIMESTAMP → POSIXct UTC
    df$city_name    <- city_name                           # add display-name column for plot labels
    df                                                     # return cleaned trend data frame
  }, error = function(e) {
    warning("[BigQuery] Trend query failed: ", conditionMessage(e))
    NULL                                                   # graceful failure; caller shows empty-state panel
  })
}


# ── Latest Snapshot Per City ──────────────────────────────────────────────────
# Returns one row per city: the most recent 5-minute window's aggregate stats.
# Only cities with data in the last 24 hours appear in the result.
# Columns: city, city_name, latest_window, avg_bikes, min_bikes, max_bikes, n_stations
query_latest_snapshot <- function() {
  sql <- paste0(                                          # ROW_NUMBER() picks the newest window per city
    "SELECT city, window_start AS latest_window, avg_bikes, min_bikes, max_bikes, n_stations ",
    "FROM ( ",
    "  SELECT ",
    "    city, ",
    "    window_start, ",
    "    ROUND(AVG(avg_bikes_available), 1)  AS avg_bikes, ",
    "    MIN(min_bikes_available)            AS min_bikes, ",
    "    MAX(max_bikes_available)            AS max_bikes, ",
    "    COUNT(*)                            AS n_stations, ",
    "    ROW_NUMBER() OVER (PARTITION BY city ORDER BY window_start DESC) AS rn ",
    "  FROM ", BQ_TABLE, " ",
    "  WHERE window_start >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 24 HOUR) ",
    "  GROUP BY city, window_start ",
    ") WHERE rn = 1 ",                                    # keep only the latest window per city
    "ORDER BY city"
  )
  tryCatch({
    result <- bigrquery::bq_project_query(BQ_PROJECT_ID, sql)
    df     <- bigrquery::bq_table_download(result, quiet = TRUE)
    if (nrow(df) == 0) return(NULL)
    df$latest_window <- as.POSIXct(df$latest_window, tz = "UTC")
    df$city_name     <- BQ_CITY_SLUG_TO_NAME[df$city]    # add display names for UI labels
    df
  }, error = function(e) {
    warning("[BigQuery] Latest snapshot query failed: ", conditionMessage(e))
    NULL
  })
}


# ── Feed Health Query (2026-12-03) ────────────────────────────────────────────
# Stations reporting per city per 5-minute window over the last 2 hours.
# One small aggregate (at most 4 cities × 24 windows); feed_health() in
# server_helpers.R turns it into LIVE / DELAYED / STOPPED.
# Returns a data frame city | window_start | n_stations, an empty frame when
# nothing arrived, or NULL on failure.
query_feed_windows <- function(hours_back = 2) {
  sql <- paste0(                                          # count rows (= stations) per city and window
    "SELECT city, window_start, COUNT(*) AS n_stations ",
    "FROM ", BQ_TABLE, " ",
    "WHERE window_start >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL ", hours_back, " HOUR) ",
    "GROUP BY city, window_start ",                        # one row per city-window
    "ORDER BY city, window_start"
  )
  tryCatch({
    result <- bigrquery::bq_project_query(BQ_PROJECT_ID, sql)    # run the query
    df     <- bigrquery::bq_table_download(result, quiet = TRUE) # rows into R
    df     <- as.data.frame(df)                                  # plain data frame for the helper
    df$window_start <- as.POSIXct(df$window_start, tz = "UTC")   # BQ TIMESTAMP → POSIXct UTC
    df                                                           # may have zero rows (feed stopped)
  }, error = function(e) {
    warning("[BigQuery] Feed health query failed: ", conditionMessage(e))
    NULL                                                         # caller shows STOPPED / unknown
  })
}


# ── Availability Tables (2026-12-03) ──────────────────────────────────────────
# Readers for the two tables the weekly Python calibration job writes:
#   availability_thresholds  one row per city (measured, or a "rule" row with NULL thresholds)
#   station_drain_rates      per station and local hour: typical bike change over 30 minutes
# Both readers never raise: on any failure they return a zero-row frame with the right
# columns and types, so the app falls back to rule C and the forecast.

AVAILABILITY_SLUG_TO_NAME <- c(               # slug → display name, including the rule-only cities
  BQ_CITY_SLUG_TO_NAME,                       # reuse the four live-feed cities unchanged
  paris = "Paris",                            # rule row only, no live feed
  seoul = "Seoul"                             # rule row only, no live feed
)

BQ_THRESHOLDS_TABLE <- paste0(                # fully qualified thresholds table with backtick quoting
  "`", BQ_PROJECT_ID, ".bike_demand.availability_thresholds`"
)

BQ_DRAIN_TABLE <- paste0(                     # fully qualified drain-rate table with backtick quoting
  "`", BQ_PROJECT_ID, ".bike_demand.station_drain_rates`"
)

BQ_NO_DRAIN_CITIES <- c("Paris", "Seoul")      # known cities with no live feed, so no drain rates

# Zero-row thresholds frame with the documented columns and types.
empty_thresholds_frame <- function() {
  data.frame(
    city             = character(),           # display name
    red_max          = integer(),             # largest bike count shown red
    green_min_normal = integer(),             # smallest green count in normal hours
    green_min_busy   = integer(),             # smallest green count in busy hours
    lookahead_min    = integer(),             # minutes looked ahead
    source           = character(),           # "measured" or "rule"
    measured_on      = as.Date(character()),  # date the job measured
    days_of_data     = integer(),             # usable calendar days
    observations     = integer(),             # observations behind the numbers
    stringsAsFactors = FALSE                  # keep text as text
  )
}

# Zero-row drain-rate frame with the documented columns and types.
empty_drain_frame <- function() {
  data.frame(
    STATION_ID           = character(),      # station id as stored; column name matches the live frames
    local_hour           = integer(),        # hour of day in the city's local time
    net_change_per_30min = double(),         # typical bike change over 30 minutes
    stringsAsFactors = FALSE                 # keep text as text
  )
}

# Returns one row per city with typed columns; zero rows on any failure.
query_availability_thresholds <- function() {
  if (!bq_auth_safe()) return(empty_thresholds_frame())  # no credentials: safe empty frame
  sql <- paste0(                                          # small table (about six rows)
    "SELECT city, red_max, green_min_normal, green_min_busy, lookahead_min, ",
    "source, measured_on, days_of_data, observations ",
    "FROM ", BQ_THRESHOLDS_TABLE
  )
  tryCatch({
    result <- bigrquery::bq_project_query(BQ_PROJECT_ID, sql)       # run the query
    df     <- as.data.frame(bigrquery::bq_table_download(result, quiet = TRUE))  # rows into R
    if (nrow(df) == 0) return(empty_thresholds_frame())             # nothing written yet
    out <- empty_thresholds_frame()[seq_len(nrow(df)), ]            # typed template with NA rows
    out$city             <- unname(AVAILABILITY_SLUG_TO_NAME[as.character(df$city)])  # slug → display name
    out$red_max          <- as.integer(df$red_max)                  # NULL becomes NA_integer_
    out$green_min_normal <- as.integer(df$green_min_normal)         # normal-hours green threshold
    out$green_min_busy   <- as.integer(df$green_min_busy)           # busy-hours green threshold
    out$lookahead_min    <- as.integer(df$lookahead_min)            # look-ahead minutes
    out$source           <- as.character(df$source)                 # measured or rule
    out$measured_on      <- as.Date(df$measured_on)                 # DATE → Date
    out$days_of_data     <- as.integer(df$days_of_data)             # usable days
    out$observations     <- as.integer(df$observations)             # evidence count
    rownames(out) <- NULL                                           # clean row names
    out                                                             # typed frame
  }, error = function(e) {
    warning("[BigQuery] Availability thresholds query failed: ", conditionMessage(e))
    empty_thresholds_frame()                                        # app falls back to rule C
  })
}

# Ids are kept exactly as stored so joins on STATION_ID match the live frames.
# Returns STATION_ID | local_hour | net_change_per_30min for one city; zero rows on failure.
# Filters by city in SQL: the table holds about 150k rows, up to 60k for one city.
query_station_drain_rates <- function(city_name) {
  if (length(city_name) == 1 && city_name %in% BQ_NO_DRAIN_CITIES) {  # known city without live feed
    return(empty_drain_frame())                           # expected case: silent empty frame, no BigQuery call
  }
  city_slug <- unname(BQ_CITY_NAME_TO_SLUG[city_name])    # display name → slug
  if (length(city_slug) != 1 || is.na(city_slug)) {       # city has no live feed / drain rates
    warning("[BigQuery] Unknown city for drain-rate query: ", city_name)
    return(empty_drain_frame())                           # safe empty frame
  }
  if (!bq_auth_safe()) return(empty_drain_frame())        # no credentials: safe empty frame
  sql <- paste0(                                          # one city only, never the whole table
    "SELECT station_id, local_hour, net_change_per_30min ",
    "FROM ", BQ_DRAIN_TABLE, " ",
    "WHERE city = '", city_slug, "'"
  )
  tryCatch({
    result <- bigrquery::bq_project_query(BQ_PROJECT_ID, sql)       # run the query
    df     <- as.data.frame(bigrquery::bq_table_download(result, quiet = TRUE))  # rows into R
    if (nrow(df) == 0) return(empty_drain_frame())                  # no rates for this city
    data.frame(
      STATION_ID           = as.character(df$station_id),           # column named like the live frames; values exactly as stored
      local_hour           = as.integer(df$local_hour),             # integer hour
      net_change_per_30min = as.numeric(df$net_change_per_30min),   # double rate
      stringsAsFactors = FALSE                                      # keep text as text
    )
  }, error = function(e) {
    warning("[BigQuery] Drain-rate query failed: ", conditionMessage(e))
    empty_drain_frame()                                             # app falls back to forecast
  })
}
