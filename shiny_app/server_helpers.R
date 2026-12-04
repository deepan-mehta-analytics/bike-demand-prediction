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
  n <- max(length(current), length(peak))                                  # one result per value, even with a single peak
  current <- rep_len(current, n)                                           # match lengths before ifelse()
  peak <- rep_len(peak, n)                                                 # (ifelse returns the length of its condition)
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

# ── Operator: rebalancing suggestions (2026-11-27) ────────────────────────────
# Real operators set a target fill level per station from a demand forecast,
# then route vans from stations with spare bikes to stations that need them.
# We have a city-level forecast (not per station), so the target is city-wide:
# 50%, raised to 60% before a High-demand slot, lowered to 40% before a Low one.
target_fill <- function(next_level) {
  if (is.na(next_level) || length(next_level) == 0) return(0.5)            # unknown → middle
  switch(next_level, large = 0.6, small = 0.4, 0.5)                        # High / Low / otherwise
}

haversine_km <- function(lat1, lon1, lat2, lon2) {                         # great-circle distance in km (vectorised)
  to_rad <- pi / 180                                                       # degrees → radians
  dlat <- (lat2 - lat1) * to_rad                                           # latitude difference
  dlon <- (lon2 - lon1) * to_rad                                           # longitude difference
  a <- sin(dlat / 2)^2 + cos(lat1 * to_rad) * cos(lat2 * to_rad) * sin(dlon / 2)^2  # haversine term
  6371 * 2 * atan2(sqrt(a), sqrt(1 - a))                                   # Earth radius × central angle
}

# ── Operator: coming demand (next 30 minutes) ────────────────────────────────

# Colours for the three coming-demand classes (same palette as the rest of the app)
NEED_COLOURS <- c(runs_out = "#f04124", ok = "#43ac6a", fills_up = "#008cba")  # red / green / blue

# Classify each live station by where its bike count is heading in 30 minutes
# Input:  stations — live frame (STATION_ID, AVAILABLE_BIKES, CAPACITY; NULL or zero rows allowed)
#         drain — STATION_ID | local_hour | net_change_per_30min (zero rows when no history)
#         th — thresholds list from resolve_thresholds(); now_utc — POSIXct; city — app city name
#         next_high — TRUE when the city's next demand slot is High (widens running out for forecast stations)
#         next_level — the next slot's level ("large"/"medium"/"small") for the 60/50/40% target fill;
#           NA (default) gives target_fill()'s own default of 50%, or 60% when only next_high is TRUE
# Stations with an unknown bike count (NA) are always NEED "ok": never a van destination, never counted as spare
# Output: stations plus EXPECTED_BIKES, METHOD ("history"/"forecast"), NEED, TARGET_BIKES
operator_classes <- function(stations, drain, th, now_utc, city, next_high, next_level = NA_character_) {
  # ── Empty input ──
  high_next <- isTRUE(next_high) || identical(next_level, "large")         # High next slot by either argument
  level <- if (!is.na(next_level)) next_level else if (high_next) "large" else NA_character_  # level that sets the target fill
  if (is.null(stations) || nrow(stations) == 0) {                          # nothing to classify
    return(data.frame(EXPECTED_BIKES = numeric(0), METHOD = character(0),
                      NEED = character(0), TARGET_BIKES = numeric(0),
                      stringsAsFactors = FALSE))                           # typed zero-row result
  }

  # ── Usual change for the city's current local hour ──
  hour_now <- as.integer(format(now_utc, "%H", tz = city_timezone(city)))  # local hour in the city's own zone (handles daylight saving)
  rates <- if (is.null(drain) || nrow(drain) == 0) NULL else               # no history at all → nothing to join
    drain[!is.na(drain$local_hour) & drain$local_hour == hour_now, , drop = FALSE]  # only this hour's rows
  row_at <- if (is.null(rates)) rep(NA_integer_, nrow(stations)) else      # live station → its drain row, if any
    match(stations$STATION_ID, rates$STATION_ID)                           # ids joined exactly as stored; unknown drain ids are ignored
  change <- if (is.null(rates)) rep(NA_real_, nrow(stations)) else rates$net_change_per_30min[row_at]  # NA where no row
  has_history <- !is.na(change)                                            # TRUE when a measured rate exists
  change[!has_history] <- 0                                                # fallback: no change expected

  # ── Expected bikes in 30 minutes ──
  bikes <- stations$AVAILABLE_BIKES                                        # bikes right now
  cap <- stations$CAPACITY                                                 # total docks (includes broken ones)
  cap[!is.na(cap) & cap <= 0] <- NA                                        # 0 docks means the feed left it out → unknown
  docks <- if (is.null(stations$AVAILABLE_DOCKS)) rep(NA_real_, nrow(stations)) else stations$AVAILABLE_DOCKS  # free docks reported now
  room <- ifelse(!is.na(docks) & !is.na(bikes), bikes + docks, cap)        # usable docks: bikes + free when reported, else capacity
  expected <- bikes + change                                               # where the count is heading
  expected <- pmax(expected, 0)                                            # a station cannot hold fewer than 0 bikes
  known_room <- !is.na(room)                                               # usable docks known?
  expected[known_room] <- pmin(expected[known_room], room[known_room])     # nor more than its working docks

  # ── Class ──
  red_limit <- ifelse(has_history, th$red_max,                             # measured rate → plain red limit
                      th$red_max + if (high_next) 2L else 0L)      # forecast fallback + High next slot → widen by 2
  need <- rep("ok", nrow(stations))                                        # default class (also kept for unknown bike counts)
  free_docks <- room - expected                                            # free docks in 30 min; NA when unknown
  need[!is.na(free_docks) & free_docks <= 2] <- "fills_up"                 # at most 2 free docks left (dock count must be known)
  need[!is.na(expected) & expected <= red_limit] <- "runs_out"             # running out wins over everything else

  # ── Target fill, used for bikes needed / spare ──
  goal <- ceiling(target_fill(level) * cap)                                # 60% High / 50% Medium / 40% Low of total docks
  goal[is.na(goal)] <- th$green_min_normal                                 # unknown capacity → the green threshold

  out <- stations                                                          # keep every live column
  out$EXPECTED_BIKES <- expected                                           # bikes in 30 minutes
  out$METHOD <- ifelse(has_history, "history", "forecast")                 # where the change came from
  out$NEED <- need                                                         # runs_out / ok / fills_up
  out$TARGET_BIKES <- goal                                                 # bikes each station should hold
  out                                                                      # classified frame
}

# Map markers for the Operator map: filter to the picked class, add colour, size and popup
# Input:  classified — operator_classes() output; pick — "runs_out"/"ok"/"fills_up" or NULL (all)
# Output: the (possibly zero-row) frame plus marker_color, marker_radius, popup; never errors on zero rows
operator_marker_frame <- function(classified, pick = NULL) {
  stations <- classified                                                   # work on a copy
  if (!is.null(pick)) stations <- stations[stations$NEED == pick, , drop = FALSE]  # keep only the picked class
  n <- nrow(stations)                                                      # rows left to draw
  need_words <- c(runs_out = "EMPTY SOON — send bikes here",          # operator-facing wording per class
                  ok = "BALANCED — no action needed",
                  fills_up = "FULL SOON — collect bikes here")
  if (n == 0) {                                                            # nothing to draw: typed empty columns
    stations$marker_color <- character(0)                                  # no colours
    stations$marker_radius <- integer(0)                                   # no sizes
    stations$popup <- character(0)                                         # no popups
    return(stations)                                                       # zero-row frame
  }
  stations$marker_color <- unname(NEED_COLOURS[stations$NEED])             # hex colour per station
  stations$marker_radius <- ifelse(is.na(stations$CAPACITY), 6L,           # unknown capacity → smallest circle
                                   as.integer(pmax(6L, pmin(20L, stations$CAPACITY %/% 8L))))  # scale 6–20px by capacity
  bikes_text <- ifelse(is.na(stations$AVAILABLE_BIKES), "Bikes unknown (no van sent)",  # NA bikes are never a destination
                       paste0(stations$AVAILABLE_BIKES, " / ", stations$CAPACITY, " bikes now"))
  stations$popup <- paste0(                                                # HTML popup with coming-demand context
    "<b style='font-size:13px;'>", stations$STATION_NAME, "</b><br>",
    "<b style='color:", stations$marker_color, ";'>", unname(need_words[stations$NEED]), "</b><br>",
    bikes_text, "<br>",
    ifelse(is.na(stations$AVAILABLE_BIKES), "",                            # no expectation without a count
           paste0("Expected in 30 min: <b>", round(stations$EXPECTED_BIKES), "</b> bikes (",
                  ifelse(stations$METHOD == "history", "station history", "city forecast"), ")<br>")),
    "<span style='color:#666;'>", stations$AVAILABLE_DOCKS, " dock spaces free</span>"
  )
  stations                                                                 # frame ready for addCircleMarkers
}

# Bikes each running-out station needs, and bikes every other station can spare
# Output: list(need, spare) — numeric vectors, one value per row of classified
operator_needs <- function(classified) {
  runs_out <- classified$NEED == "runs_out"                                # stations that will be short
  need <- pmax(classified$TARGET_BIKES - classified$EXPECTED_BIKES, 0)     # bikes to reach target by the time demand hits
  need[!runs_out] <- 0                                                     # only running-out stations need bikes
  spare <- pmax(classified$AVAILABLE_BIKES - classified$TARGET_BIKES, 0)   # bikes above target right now
  spare[runs_out | is.na(spare)] <- 0                                      # a running-out or unknown station gives nothing
  list(need = need, spare = spare)                                         # both per-station vectors
}

# One line saying how many running-out stations the spare bikes can cover
inventory_line <- function(classified) {
  amounts <- operator_needs(classified)                                    # needed and spare per station
  runs_out <- which(classified$NEED == "runs_out")                         # running-out rows
  ranked <- runs_out[order(classified$EXPECTED_BIKES[runs_out], classified$AVAILABLE_BIKES[runs_out])]  # most urgent first
  covered <- sum(cumsum(amounts$need[ranked]) <= sum(amounts$spare))       # how many fit in the spare total, in order
  paste0("Spare bikes can cover ", covered, " of ", length(runs_out), " ",  # N of M
         if (length(runs_out) == 1) "empty-soon station." else "empty-soon stations.")  # singular for exactly one
}

# One line saying how much of the picture comes from station history
method_note <- function(classified, city) {
  total <- nrow(classified)                                                # live stations
  with_history <- sum(classified$METHOD == "history")                      # stations using their own history
  if (with_history == 0) return(paste0("City forecast for all stations (no history for ", city, " yet)."))  # no history anywhere
  paste0("Station history for ", with_history, " of ", total, " ",         # X of Y
         if (total == 1) "station" else "stations",                        # singular for exactly one
         "; city forecast for the rest.")                                  # fallback wording
}

# Pair stations that need bikes with stations that can give them
# `classified` (from operator_classes) switches to coming-demand mode: destinations are the
# running-out stations, most urgent first, and sources that will fill up come first.
suggest_moves <- function(stations, target = 0.5, n = 5, radius_km = 2, classified = NULL) {   # radius = how far a crew will reasonably drive for a better source
  empty_moves   <- data.frame(to = character(0), to_bikes = integer(0), to_capacity = integer(0),
                              needed = numeric(0), from = character(0), spare = numeric(0),
                              bikes = numeric(0), km = numeric(0),
                              to_lat = numeric(0), to_lng = numeric(0), from_lat = numeric(0), from_lng = numeric(0),
                              stringsAsFactors = FALSE)                    # typed zero-row result
  empty_sources <- data.frame(station = character(0), spare = numeric(0), bikes = integer(0),
                              capacity = integer(0), stringsAsFactors = FALSE)
  if (!is.null(classified)) stations <- classified                         # coming-demand mode uses the classified frame
  if (is.null(stations) || nrow(stations) == 0) return(list(moves = empty_moves, sources = empty_sources))

  if (is.null(classified)) {                                               # ── plain mode: gap to a city-wide target ──
    goal  <- ceiling(target * stations$CAPACITY)                           # bikes each station should hold
    need  <- goal - stations$AVAILABLE_BIKES                               # >0 = needs bikes, <0 = has spare
    needy <- stations[need > 0, , drop = FALSE]                            # stations below target
    needy$needed <- need[need > 0]                                         # how many each needs
    needy <- needy[order(-needy$needed, needy$AVAILABLE_BIKES), , drop = FALSE]  # most needed first; ties → emptier first
    spare <- stations[need < 0, , drop = FALSE]                            # stations above target
    spare$spare <- -need[need < 0]                                         # how many each can give
    spare$fills <- rep(FALSE, nrow(spare))                                 # no coming-demand preference in plain mode
    spare <- spare[order(-spare$spare), , drop = FALSE]                    # most spare first
  } else {                                                                 # ── coming-demand mode ──
    amounts <- operator_needs(classified)                                  # needed / spare per station
    needy <- classified[classified$NEED == "runs_out" & amounts$need > 0, , drop = FALSE]  # running out and short of target
    needy$needed <- amounts$need[classified$NEED == "runs_out" & amounts$need > 0]  # bikes each needs
    needy <- needy[order(needy$EXPECTED_BIKES, needy$AVAILABLE_BIKES), , drop = FALSE]  # most urgent (lowest expected) first
    giving <- amounts$spare > 0                                            # stations with something to give
    spare <- classified[giving, , drop = FALSE]                            # candidate sources
    spare$spare <- amounts$spare[giving]                                   # bikes each can give
    spare$fills <- spare$NEED == "fills_up"                                # stations about to overfill give first
    spare <- spare[order(-spare$fills, -spare$spare), , drop = FALSE]      # fills-up first, then most spare
  }
  needy <- utils::head(needy, n)                                           # top n

  sources <- data.frame(station = spare$STATION_NAME, spare = spare$spare,
                        bikes = spare$AVAILABLE_BIKES, capacity = spare$CAPACITY,
                        stringsAsFactors = FALSE)                          # full source ranking
  used <- rep(FALSE, nrow(spare))                                          # each source is used once
  rows <- lapply(seq_len(nrow(needy)), function(i) NULL)                   # placeholder list
  for (i in seq_len(nrow(needy))) {                                        # pair in rank order (greedy)
    s <- needy[i, ]                                                        # station needing bikes
    free <- which(!used)                                                   # sources not yet assigned
    if (length(free) == 0) {                                               # nothing left to take from
      rows[[i]] <- data.frame(to = s$STATION_NAME, to_bikes = s$AVAILABLE_BIKES, to_capacity = s$CAPACITY,
                              needed = s$needed, from = NA_character_, spare = NA_real_, bikes = NA_real_,
                              km = NA_real_, to_lat = s$LAT, to_lng = s$LNG, from_lat = NA_real_,
                              from_lng = NA_real_, stringsAsFactors = FALSE)
      next
    }
    d <- haversine_km(s$LAT, s$LNG, spare$LAT[free], spare$LNG[free])     # distance to each free source
    gives <- pmin(s$needed, spare$spare[free])                             # bikes each source could supply
    near  <- d <= radius_km                                                # sources within driving radius
    pick  <- if (any(near)) {                                              # most bikes within radius, nearest on ties
      which(near)[order(-spare$fills[free][near], -gives[near], d[near])[1]]  # fills-up sources first (coming-demand mode)
    } else which.min(d)                                                    # nobody close → nearest overall
    j <- free[pick]                                                        # chosen source
    d <- d[pick]                                                           # its distance (used below)
    used[j] <- TRUE                                                        # take it out of the pool
    rows[[i]] <- data.frame(to = s$STATION_NAME, to_bikes = s$AVAILABLE_BIKES, to_capacity = s$CAPACITY,
                            needed = s$needed, from = spare$STATION_NAME[j], spare = spare$spare[j],
                            bikes = min(s$needed, spare$spare[j]),         # move what the source can give
                            km = round(min(d), 2), to_lat = s$LAT, to_lng = s$LNG,
                            from_lat = spare$LAT[j], from_lng = spare$LNG[j], stringsAsFactors = FALSE)
  }
  moves <- if (length(rows) == 0) empty_moves else do.call(rbind, rows)    # one row per suggested move
  rownames(moves) <- NULL                                                  # clean row names
  list(moves = moves, sources = utils::head(sources, n))                   # top-n of each
}

# ── Live Map selector: which button is picked after a click ───────────────────
# One choice at a time: clicking a button picks it, clicking the picked button
# again clears the choice (NULL = show everything). Used by the availability
# buttons ("few" / "some" / "plenty").
# Input:  current — the picked value or NULL; clicked — the clicked button's value
# Output: the new picked value, or NULL
next_selected_level <- function(current, clicked) {
  if (!is.null(current) && identical(current, clicked)) return(NULL)       # same button twice → clear
  clicked                                                                  # otherwise pick the clicked level
}

# ── Rider: best time to ride in the next 24 h (2026-12-03) ────────────────────
# One rule shared by the sidebar card and the ride-planner timeline:
# waking hours only (local 06:00-22:00), skip wet slots (> 0.2 mm in the 3 h
# or a 50%+ chance of rain), take the quietest slot, lighter wind breaks ties.
# Input:  df — forecast slots with HOURS (local hour), BIKE_PREDICTION,
#         optional RAIN_MM_3H / RAIN_PROB / WIND_SPEED
# Output: list(best = row index or NA, reasons = "" / "night" / "rain" per
#         slot, all_wet = TRUE when every waking slot is wet)
best_ride_slot <- function(df) {
  n <- nrow(df)                                                            # number of slots
  if (is.null(df) || n == 0) return(list(best = NA_integer_, reasons = character(0), all_wet = FALSE))
  hour  <- as.integer(as.character(df$HOURS))                              # local hour 0-23 (factor-safe)
  rain  <- if (is.null(df$RAIN_MM_3H)) rep(0, n) else df$RAIN_MM_3H        # older frames had no rain column
  prob  <- if (is.null(df$RAIN_PROB))  rep(0, n) else df$RAIN_PROB         # likewise for chance of rain
  wind  <- if (is.null(df$WIND_SPEED)) rep(0, n) else df$WIND_SPEED        # m/s; 0 if unknown
  rain[is.na(rain)] <- 0; prob[is.na(prob)] <- 0; wind[is.na(wind)] <- 0   # missing values count as calm and dry
  waking <- hour >= 6 & hour <= 22                                         # local 06:00-22:00 inclusive
  wet    <- rain > 0.2 | prob >= 0.5                                       # rain amount or likely rain
  reasons <- ifelse(!waking, "night", ifelse(wet, "rain", ""))             # why a slot can't be the pick
  rank_in <- function(idx) idx[order(df$BIKE_PREDICTION[idx], wind[idx])][1]  # quietest, then calmest
  ok <- which(waking & !wet)                                               # dry waking slots
  if (length(ok) > 0) return(list(best = rank_in(ok), reasons = reasons, all_wet = FALSE))
  awake <- which(waking)                                                   # no dry slot → any waking slot
  if (length(awake) > 0) return(list(best = rank_in(awake), reasons = reasons, all_wet = TRUE))
  list(best = rank_in(seq_len(n)), reasons = reasons, all_wet = FALSE)     # guard: no waking slot at all
}

# Skipped slots as one line, rain first: "18:00 (rain); 00:00, 03:00 (night)"
ride_skip_summary <- function(labels, reasons) {
  parts <- vapply(c("rain", "night"), function(r) {                        # one group per reason
    hit <- labels[reasons == r]                                            # times skipped for this reason
    if (length(hit) == 0) "" else paste0(paste(hit, collapse = ", "), " (", r, ")")
  }, character(1))
  paste(parts[parts != ""], collapse = "; ")                               # join the non-empty groups
}

# Wind speed (m/s) in plain words for the rider card
wind_word <- function(ms) {
  if (is.na(ms) || ms < 4) "light wind" else if (ms < 8) "moderate wind" else "strong wind"  # < 4 / 4-8 / 8+ m/s
}

# ── GCP Stream: feed health from the newest BigQuery windows (2026-12-03) ─────
# The Cloud Run poller writes one 5-minute window per city. Status from the
# newest window: LIVE (<= 15 min), DELAYED (<= 60 min), STOPPED (older; the
# daily cost audit uses the same 60-minute limit).
# Input:  windows — data frame city | window_start (POSIXct UTC) | n_stations
#         for the last 2 h (NULL or empty when nothing arrived)
#         now — current time; newest_fallback — newest window from a wider query
# Output: list(status, newest, minutes_old, windows_received, cities)
#         cities = city | latest_n | usual_n (2-h median) | dropped (< 80%)
feed_health <- function(windows, now = Sys.time(), newest_fallback = NA) {
  no_cities <- data.frame(city = character(0), latest_n = numeric(0), usual_n = numeric(0),
                          dropped = logical(0), stringsAsFactors = FALSE)  # typed zero-row result
  has_rows <- !is.null(windows) && nrow(windows) > 0                       # anything in the last 2 h?
  newest <- if (has_rows) max(windows$window_start) else as.POSIXct(newest_fallback, tz = "UTC")  # latest window seen
  minutes_old <- if (is.na(newest)) NA_real_ else                          # age in whole minutes
    floor(as.numeric(difftime(now, newest, units = "mins")))
  status <- if (is.na(minutes_old) || minutes_old > 60) "STOPPED" else     # nothing for over an hour
    if (minutes_old > 15) "DELAYED" else "LIVE"                            # late, or on time
  if (!has_rows) {                                                         # nothing to break down by city
    return(list(status = status, newest = newest, minutes_old = minutes_old,
                windows_received = 0, cities = no_cities))
  }
  cities <- sort(unique(windows$city))                                     # slugs, alphabetical
  per_city <- do.call(rbind, lapply(cities, function(cty) {                # one summary row per city
    w <- windows[windows$city == cty, , drop = FALSE]                      # this city's windows
    latest_n <- w$n_stations[which.max(w$window_start)]                    # stations in its newest window
    usual_n  <- stats::median(w$n_stations)                                # its usual count over 2 h
    data.frame(city = cty, latest_n = latest_n, usual_n = usual_n,
               dropped = latest_n < 0.8 * usual_n, stringsAsFactors = FALSE)  # flag a big drop
  }))
  list(status = status, newest = newest, minutes_old = minutes_old,
       windows_received = length(unique(windows$window_start)),            # of 24 expected in 2 h
       cities = per_city)
}

# Badge colour for a feed status (same palette as the demand levels)
feed_status_colour <- function(status) {
  switch(status, LIVE = "#43ac6a", DELAYED = "#e99002", STOPPED = "#f04124", "#888888")  # green / amber / red / grey
}

# ── Availability thresholds (few / some / plenty bikes) ──────────────────────

# Colours for the three availability classes (same palette as the demand levels)
AVAILABILITY_COLOURS <- c(few = "#f04124", some = "#e99002", plenty = "#43ac6a")  # red / amber / green

# Rule C: thresholds computed live from the city's dock capacities
rule_c_thresholds <- function(capacity) {
  usable <- capacity[!is.na(capacity) & capacity > 0]                      # ignore missing and zero capacities
  green_normal <- if (length(usable) == 0) 5L else                         # no usable capacity → minimum of 5
    as.integer(max(5, ceiling(stats::median(usable) / 4)))                 # a quarter of the median capacity, at least 5
  list(red_max = 2L,                                                       # red: 2 bikes or fewer
       green_min_normal = green_normal,                                    # green from this many bikes in normal hours
       green_min_busy = green_normal + 2L,                                 # green needs 2 more bikes in busy hours
       source = "rule")                                                    # label shown in the legend
}

# Pick measured thresholds when a usable row exists, else rule C
resolve_thresholds <- function(row, capacity) {
  needed <- c("red_max", "green_min_normal", "green_min_busy")             # columns that must hold numbers
  has_row <- !is.null(row) && nrow(row) >= 1 && all(needed %in% names(row))  # a row with the right columns
  usable <- has_row && !any(is.na(unlist(row[1, needed])))                 # every threshold is a number
  if (!usable) return(rule_c_thresholds(capacity))                         # fall back to the live rule
  list(red_max = as.integer(row$red_max[1]),                               # measured red limit
       green_min_normal = as.integer(row$green_min_normal[1]),             # measured normal-hour green
       green_min_busy = as.integer(row$green_min_busy[1]),                 # measured busy-hour green
       source = "measured",                                                # label shown in the legend
       measured_on = as.Date(row$measured_on[1]))                          # day the job measured it
}

# Class of each station: "few", "some" or "plenty" (unknown bikes count as few)
availability_class <- function(bikes, th, busy) {
  green_min <- if (isTRUE(busy)) th$green_min_busy else th$green_min_normal  # threshold in force right now
  result <- rep("some", length(bikes))                                     # default class, character even when empty
  result[!is.na(bikes) & bikes >= green_min] <- "plenty"                   # enough bikes → plenty
  result[is.na(bikes) | bikes <= th$red_max] <- "few"                      # unknown or at most the red limit → few
  result                                                                   # one class per station
}

# Where the thresholds came from: "measured YYYY-MM-DD" or "rule"
threshold_origin <- function(th) {
  if (identical(th$source, "measured"))                                    # measured by the weekly job
    paste("measured", format(th$measured_on, "%Y-%m-%d")) else "rule"      # measured date or plain rule
}

# One-line note under the Operator buttons for the picked class (coming demand, 30 min ahead)
# Input:  th — thresholds list; pick — "runs_out"/"ok"/"fills_up" or NULL (nothing picked)
#         widened — TRUE when forecast-only stations use the red limit + 2 (High next slot)
# Output: one character string
operator_need_line <- function(th, pick, widened) {
  origin <- threshold_origin(th)                                           # measured date or rule
  if (is.null(pick)) {                                                     # nothing picked: explain the colours
    return(paste0("All stations, coloured by where they'll be in 30 min \u00b7 ", origin))
  }
  red <- th$red_max                                                        # plain red limit
  wide <- red + 2L                                                         # widened limit for forecast-only stations
  body <- switch(pick,                                                     # wording per class
    runs_out = paste0("Empty soon = ",
                      if (red == 0) "0 bikes" else paste0(red, " or fewer bikes"),  # red limit of zero reads plainly
                      " expected in 30 min",
                      if (isTRUE(widened)) paste0(" (", wide, " or fewer where only the city forecast is used)") else "",
                      " \u00b7 send bikes"),                                # what the operator does
    ok = paste0("Balanced = ", red + 1L, "+ bikes",                         # first count above the red limit
                if (isTRUE(widened)) paste0(" (", wide + 1L, "+ where only the city forecast is used)") else "",
                " and 3+ free docks expected in 30 min \u00b7 no action"),   # 3+ docks = not full soon
    fills_up = "Full soon = 2 or fewer free docks expected in 30 min \u00b7 collect bikes")  # fixed dock limit
  paste0(body, " \u00b7 ", origin)                                         # add the source
}

# One-line legend text for the picked button: the bike counts that class covers
# in force right now, and where the thresholds came from.
# pick: "few" / "some" / "plenty" or NULL (NULL and "plenty" show the Plenty line)
availability_legend <- function(city, th, busy, pick = NULL) {
  green_min <- if (isTRUE(busy)) th$green_min_busy else th$green_min_normal  # threshold in force right now
  when <- if (isTRUE(busy)) "now (busy hour)" else "now"                   # busy-hour wording
  origin <- threshold_origin(th)                                           # where the numbers came from
  pick <- if (is.null(pick)) "plenty" else pick                            # nothing picked \u2192 Plenty line
  range_text <- switch(pick,                                               # wording for the picked class
    few = if (th$red_max == 0) "Few bikes = 0 bikes (or unknown)" else     # red limit of zero
      paste0("Few bikes = ", th$red_max, " or fewer bikes (or unknown)"),  # up to the red limit
    some = {
      low  <- th$red_max + 1                                               # first count above the red limit
      high <- green_min - 1                                                # last count below plenty
      if (high < low) {                                                    # no counts left between the two
        paste0("Some = none (few ends at ", th$red_max, ", plenty starts at ", green_min, ")")
      } else if (high == low) {                                            # exactly one count
        paste0("Some = ", low, if (low == 1) " bike" else " bikes")        # singular for one bike
      } else {
        paste0("Some = ", low, "\u2013", high, " bikes")                   # a range, with an en dash
      }
    },
    paste0("Plenty = ", green_min, "+ bikes"))                             # default: plenty wording
  paste0(range_text, " in ", city, " ", when, " \u00b7 ", origin)          # assemble the line
}

# Counts of stations per class for one city, plus the share that has plenty
# Input:  stations — data frame with AVAILABLE_BIKES (NULL or zero rows allowed)
#         th — thresholds list; busy — TRUE when the city's demand is High now
# Output: one-row data frame: few, some, plenty (integers), share_plenty (0 to 1)
city_availability_summary <- function(stations, th, busy) {
  bikes <- if (is.null(stations)) integer(0) else stations$AVAILABLE_BIKES  # bikes per station
  classes <- availability_class(bikes, th, busy)                           # few / some / plenty for each
  total <- length(classes)                                                 # stations counted
  data.frame(few = sum(classes == "few"),                                  # stations with few bikes
             some = sum(classes == "some"),                                # stations with some bikes
             plenty = sum(classes == "plenty"),                            # stations with plenty of bikes
             share_plenty = if (total == 0) 0 else sum(classes == "plenty") / total,  # 0 when no stations
             stringsAsFactors = FALSE)
}

# ── Expand windows: bigger chart text ────────────────────────────────────────

# Copy of a ggplot with every fixed text size scaled up, for drawing in a large window.
# The card's own plot is never changed (layers are copied, the theme is rebuilt).
# Input:  p — a ggplot (anything else is returned unchanged); factor — size multiplier
# Output: the enlarged ggplot
enlarge_plot <- function(p, factor = 1.5) {
  if (!ggplot2::is_ggplot(p)) return(p)                                    # not a ggplot: leave as is
  th <- ggplot2::complete_theme(p$theme)                                   # every theme element filled in
  for (name in names(th)) {                                                # walk each theme element
    el <- th[[name]]                                                       # one element
    if (inherits(el, "element_text") && is.numeric(el$size) && !inherits(el$size, "rel")) {  # fixed text size
      el$size <- el$size * factor                                          # scale it up
      th[[name]] <- el                                                     # put it back
    }                                                                      # rel() sizes follow their scaled parent
  }
  p$theme <- th                                                            # new theme on the copy only
  p$layers <- lapply(p$layers, function(layer) {                           # copy every layer
    copy <- ggplot2::ggproto(NULL, layer)                                  # child object: edits never reach the card's layer
    if (inherits(layer$geom, "GeomText") || inherits(layer$geom, "GeomLabel")) {  # value labels on the chart
      base <- if (is.null(layer$aes_params$size)) 3.88 else layer$aes_params$size  # 3.88 = ggplot2's default label size
      copy$aes_params$size <- base * factor                                # bigger labels in the window
    }
    copy                                                                   # the copied layer
  })
  p                                                                        # enlarged copy
}
