# =============================================================================
# server.R
# — 24-hour bike demand forecast across 5 cities
# — Dynamic map header showing actual forecast date range
# — All chart titles, axes and legends reflect the 24-hour window
# =============================================================================

if (!require(shiny))     install.packages("shiny")
if (!require(shinyjs))   install.packages("shinyjs")
if (!require(ggplot2))   install.packages("ggplot2")
if (!require(leaflet))   install.packages("leaflet")
if (!require(tidyverse)) install.packages("tidyverse")
if (!require(httr))      install.packages("httr")
if (!require(scales))    install.packages("scales")

source("model_prediction.R")    # weather API + linear regression model
source("gbfs_client.R")         # live GBFS station availability client (Phase 7B)
source("bigquery_client.R")     # BigQuery auth + trend/snapshot queries (Phase 7F)
source("server_helpers.R")      # B3 + C1 + C3 + C5 + C6: pure helpers (build_data_source_footer, build_data_source_subtitle_line, build_engine_subtitle_line, compute_operator_alert_level, count_unique_cities, build_csv_filename, build_csv_header_block)

# ── C5: Operator alert thresholds (tune after one week of live observation) ──
OP_ALERT_RED_ZERO_PCT    <- 0.25                                            # red:   ≥25% stations empty
OP_ALERT_AMBER_ZERO_PCT  <- 0.10                                            # amber: ≥10% stations empty
OP_ALERT_AMBER_FILL_PCT  <- 0.20                                            # amber: fleet fill <20%

# ── Phase 7F: authenticate once on server start ───────────────────────────────
# BQ_AVAILABLE is TRUE if GOOGLE_APPLICATION_CREDENTIALS is set and valid.
# All GCP Stream tab outputs gate on this flag before querying BigQuery.
BQ_AVAILABLE <- bq_auth_safe()  # FALSE if not configured — GCP Stream tab shows setup instructions

test_weather_data_generation <- function() {
  tryCatch({                                                           # catch weather API errors (e.g. missing key)
    df <- generate_city_weather_bike_data()                           # live OpenWeather 5-day forecast path
    stopifnot(length(df) > 0)                                        # guard: abort if response is empty
    print(head(df))                                                   # log first rows for debugging
    df                                                                # return live data
  }, error = function(e) {
    warning(paste(                                                     # log the reason but don't crash server
      "[Bikecast demo mode] Weather API unavailable — serving synthetic",
      "24-hour forecast. Error:", conditionMessage(e)
    ))
    generate_demo_weather_data()                                      # static fallback — model.csv predictions
  })
}


# =============================================================================
# Feed Health helpers
# =============================================================================

# build_feed_status_text()
# -------------------------
# Returns a plain-English string for a city's current feed status.
# Never exposes HTTP codes, R error messages, or API jargon to the user.
#
# Arguments:
#   r — named list: city, status, failures, row_count, fetched_at, message

build_feed_status_text <- function(r) {
  stopifnot(is.list(r), !is.null(r$status))                         # guard: caller must supply a valid status record
  if (r$status == "loading")                                         # first load; not yet fetched
    return("Connecting to station data…")

  if (r$status == "green") {
    if (r$city == "Seoul" && r$row_count <= 5L)                      # sample key returns only 5 rows
      return("Showing 5 demo stations (sample key). Full data requires a Seoul API key.")
    return(paste0("All ", format(r$row_count, big.mark = ","), " stations reporting normally."))
  }

  mins_ago <- if (!is.null(r$fetched_at))                            # minutes since last successful data
    as.integer(difftime(Sys.time(), r$fetched_at, units = "mins"))
  else NA_integer_

  if (r$status == "amber") {
    if (!is.na(mins_ago) && mins_ago > 0L)
      return(paste0(
        "Station data is being refreshed — last update ",
        mins_ago, " minute", if (mins_ago != 1L) "s" else "", " ago. Forecast is unaffected."
      ))
    return("Waiting for station data — retrying shortly. Forecast is unaffected.")
  }

  # red
  "Station map is temporarily unavailable. Your 24-hour forecast is still running."
}


# update_feed_state()
# --------------------
# Mutates feed_state[[city]] in place based on the enriched result from
# get_city_live_stations(). Increments failure count on error; resets on success.
#
# Arguments:
#   feed_state — reactiveValues object (defined inside shinyServer)
#   city       — CITY_ASCII string matching a key in feed_state
#   result     — named list returned by get_city_live_stations()

update_feed_state <- function(feed_state, city, result) {
  if (result$status == "ok") {                                       # successful fetch -> green
    feed_state[[city]] <- list(
      failures   = 0L,                                               # reset failure counter
      status     = "green",
      row_count  = result$row_count,
      fetched_at = result$fetched_at,
      message    = NULL
    )
  } else {                                                           # failed fetch -> amber or red
    prev          <- isolate(feed_state[[city]]$failures) %||% 0L   # isolate: read without declaring reactive dep
    new_failures  <- prev + 1L                                       # increment consecutive failure count
    prev_fetched  <- isolate(feed_state[[city]]$fetched_at)          # isolate: read without declaring reactive dep
    feed_state[[city]] <- list(
      failures   = new_failures,
      status     = if (new_failures >= 3L) "red" else "amber",       # 1-2 fails = amber; 3+ = red
      row_count  = 0L,
      fetched_at = prev_fetched,                                     # last time data was successfully received
      message    = result$message
    )
  }
}


shinyServer(function(input, output, session) {
  
  # ---------------------------------------------------------------------------
  # Hourly weather reactive block — replaces the startup-time plain assignment.
  # weather_timer fires every hour; all derived reactives (forecast_window,
  # cities_max_bike) recompute automatically. Consumers call city_weather_bike_df()
  # and cities_max_bike() with parentheses — they are reactive expressions, not frames.
  # ---------------------------------------------------------------------------

  # ── 1-hour refresh timer ─────────────────────────────────────────────────────
  weather_timer <- reactiveTimer(3600000)                        # fires every 3 600 000 ms = 1 hour

  # ── Main weather + prediction frame ──────────────────────────────────────────
  # Re-runs each time weather_timer() invalidates (hourly) and on session start.
  # test_weather_data_generation() tries live OpenWeather first; falls back to
  # generate_demo_weather_data() on any error (missing key, network failure, etc.).
  city_weather_bike_df <- reactive({
    weather_timer()                                              # declare timer dependency
    df <- test_weather_data_generation()                         # live → demo fallback
    df %>%
      mutate(FORECASTDATETIME_DT = as.POSIXct(                  # parse string → POSIXct UTC
        FORECASTDATETIME,
        format = "%Y-%m-%d %H:%M:%S",
        tz     = "UTC"
      ))
  })

  # ── B3: Reactive footer — reflects live/demo split each weather refresh ────
  output$data_source_footer <- renderUI({                                    # called from ui.R footer slot
    df <- city_weather_bike_df()                                             # () — reactive; re-runs on weather refresh
    HTML(build_data_source_footer(df))                                       # HTML() safe: helper returns plain text
  })

  # ── C3: Stat-card derived counts ────────────────────────────────────────────
  output$stat_cities <- renderText({ count_unique_cities(city_weather_bike_df()) })  # data-driven city count
  output$stat_hours  <- renderText({ FORECAST_HOURS_CONSTANT })                       # documented constant 24

  # ── Forecast window strings ───────────────────────────────────────────────────
  # Returns a named list: list(fmt_start = "...", fmt_end = "...").
  # Callers: w <- forecast_window(); then use w$fmt_start and w$fmt_end.
  forecast_window <- reactive({
    df    <- city_weather_bike_df()                              # read latest weather frame
    start <- min(df$FORECASTDATETIME_DT, na.rm = TRUE)          # earliest forecast slot
    end   <- max(df$FORECASTDATETIME_DT, na.rm = TRUE)          # latest forecast slot
    list(
      fmt_start = format(start, "%d %b %Y %H:%M"),              # e.g. "25 May 2026 14:00"
      fmt_end   = format(end,   "%d %b %Y %H:%M")               # e.g. "26 May 2026 11:00"
    )
  })

  # ── One-row-per-city summary frame ────────────────────────────────────────────
  # Peak demand slot per city; used by the overview map and compare chart.
  # Consumers call cities_max_bike() with parentheses.
  cities_max_bike <- reactive({
    city_weather_bike_df() %>%                                   # read latest weather frame
      group_by(CITY_ASCII, LAT, LNG) %>%
      # ORDER MATTERS: summarise() lets later expressions see columns created
      # earlier in the same call, so every per-slot lookup must come BEFORE
      # BIKE_PREDICTION is overwritten by the peak (fixed 2026-11-27; the old
      # order made "level at peak" and the popups read the first slot instead).
      summarise(
        CURRENT_LEVEL         = current_slot_level(BIKE_PREDICTION_LEVEL, FORECASTDATETIME_DT),  # level right now — drives the All-map filter (peak level is always "large")
        CURRENT_PREDICTION    = BIKE_PREDICTION[which.min(FORECASTDATETIME_DT)],  # demand in the current (earliest) slot
        LABEL                 = LABEL[which.max(BIKE_PREDICTION)],                 # map popup (short) at the peak slot
        DETAILED_LABEL        = DETAILED_LABEL[which.max(BIKE_PREDICTION)],        # map popup (full) at the peak slot
        BIKE_PREDICTION_LEVEL = BIKE_PREDICTION_LEVEL[which.max(BIKE_PREDICTION)],# level at peak
        BIKE_PREDICTION       = max(BIKE_PREDICTION, na.rm = TRUE),               # peak slot demand — LAST, it overwrites the column
        .groups               = "drop"
      ) %>%
      mutate(PCT_OF_PEAK = pct_of_peak(CURRENT_PREDICTION, BIKE_PREDICTION))  # how busy now vs its own peak (scale-free)
  })

  # ── Feed state + live station data ──────────────────────────────────────────
  # feed_state tracks per-city failure counts and display status.
  # live_stations_df is a reactiveVal: the map re-renders automatically when
  # new station data arrives from the 5-minute timer.

  GBFS_CITIES <- names(CITY_GBFS_CONFIG)                            # derived from config — single source of truth

  feed_state <- reactiveValues(                                      # one entry per city; "loading" until first fetch
    Seoul           = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL),
    London          = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL),
    `New York`      = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL),
    Paris           = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL),
    Chicago         = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL),
    `Washington DC` = list(failures=0L, status="loading", row_count=0L, fetched_at=NULL, message=NULL)
  )

  live_stations_df <- reactiveVal(EMPTY_STATIONS_SCHEMA)             # starts empty; replaced by first timer fire

  gbfs_timer <- reactiveTimer(300000)                                # invalidates every 5 minutes (300,000 ms)

  observe({                                                          # runs immediately on startup; re-runs every 5 min
    gbfs_timer()                                                     # declare dependency on timer
    new_data <- lapply(GBFS_CITIES, function(city) {                 # fetch each city independently
      result <- get_city_live_stations(city)                         # enriched return: data + status + metadata
      update_feed_state(feed_state, city, result)                    # update feed_state (side effect)
      result$data                                                    # return just the tibble for stacking
    })
    live_stations_df(bind_rows(new_data))                            # update reactiveVal — triggers map re-render
  })

  # ── Feed Health panel UI ──────────────────────────────────────────────────
  # Renders a colour-coded row per city. Re-renders whenever feed_state changes
  # (i.e. after every timer fire). Fills uiOutput("feed_health_panel") in ui.R.

  output$feed_health_panel <- renderUI({

    rows <- lapply(GBFS_CITIES, function(city) {                     # one record per city in display order
      s <- feed_state[[city]]                                        # read current city state from reactiveValues
      list(
        city       = city,                                           # CITY_ASCII string for display
        status     = s$status,                                       # "loading" | "green" | "amber" | "red"
        failures   = s$failures,                                     # consecutive failure count
        row_count  = s$row_count,                                    # number of stations returned
        fetched_at = s$fetched_at,                                   # POSIXct of last fetch (or NULL)
        message    = s$message                                       # NULL or plain-English failure reason
      )
    })                                                               # inline feed state collapsing (removed unnecessary reactive)

    # Section header
    header <- tags$div(
      style = "padding:10px 12px 6px; border-bottom:1px solid #ddd;",
      tags$div(
        style = "font-size:11px; text-transform:uppercase; font-weight:700;
                 letter-spacing:0.05em; color:#555;",
        "Live Data Status"
      ),
      tags$div(style = "font-size:11px; color:#333; margin-top:2px;",
               "Refreshes every 5 minutes")
    )

    # One colour-coded row per city
    city_rows <- lapply(rows, function(r) {
      cfg <- switch(r$status,
        loading = list(bg="#f8f8f8", border="#cccccc", badge_bg="#aaaaaa", label="..."),
        green   = list(bg="#f0faf2", border="#27ae60", badge_bg="#27ae60", label="LIVE"),
        amber   = list(bg="#fffbf0", border="#f39c12", badge_bg="#f39c12", label="DELAYED"),
        red     = list(bg="#fff5f5", border="#e74c3c", badge_bg="#e74c3c", label="UNAVAILABLE"),
                  list(bg="#f8f8f8", border="#cccccc", badge_bg="#aaaaaa", label="?")  # fallback
      )
      body_text <- build_feed_status_text(r)                        # plain-English status sentence
      tags$div(
        style = sprintf(
          "background:%s; border-left:4px solid %s; padding:9px 12px; border-bottom:1px solid #ddd;",
          cfg$bg, cfg$border
        ),
        tags$div(
          style = "display:flex; justify-content:space-between; align-items:center;",
          tags$span(style = "font-weight:600; color:#1a1a1a; font-size:13px;", r$city),
          tags$span(
            style = sprintf(
              "background:%s; color:white; font-size:10px; padding:2px 7px;
               border-radius:10px; font-weight:600;",
              cfg$badge_bg
            ),
            cfg$label
          )
        ),
        tags$div(style = "color:#555; font-size:11px; margin-top:3px;", body_text)
      )
    })

    # Footer note
    footer <- tags$div(
      style = "padding:8px 12px; background:#f8f8f8; font-size:10px; color:#333; border-top:1px solid #ddd;",
      "Station maps show live availability. Forecasts always run independently."
    )

    tagList(header, city_rows, footer)
  })


  # city_weather_bike_df, forecast_window, and cities_max_bike are reactive
  # expressions defined in the hourly weather block above.
  
  
  # ---------------------------------------------------------------------------
  # Dynamic map header title — shows actual forecast date range from the data
  # ---------------------------------------------------------------------------
  # renderUI() lets us build HTML dynamically so the dates are live values,
  # not hardcoded strings. output$map_date_title fills the uiOutput() in ui.R.
  output$map_date_title <- renderUI({
    w <- forecast_window()                                        # read current fmt_start / fmt_end
    tags$div(
      class = "map-title",
      tags$i(class = "glyphicon glyphicon-globe", style = "margin-right:7px;"),
      paste0("24-Hour Bike Demand Forecast  \u2022  ", w$fmt_start, "  \u2192  ", w$fmt_end)
    )
  })
  
  
  # ---------------------------------------------------------------------------
  # Availability filter: Few bikes / Some / Plenty (live stations, bikes now)
  # ---------------------------------------------------------------------------
  # One class is picked at a time (NULL = nothing picked, show everything).
  # Clicking the picked button again clears it. Non-picked buttons fade.
  selected_availability <- reactiveVal(NULL)                                 # "few" / "some" / "plenty" or NULL
  availability_buttons <- c(avail_few = "few", avail_some = "some", avail_plenty = "plenty")  # button id → class

  lapply(names(availability_buttons), function(btn) {                        # one click handler per button
    observeEvent(input[[btn]], {                                             # runs when this button is clicked
      selected_availability(next_selected_level(selected_availability(), availability_buttons[[btn]]))  # pick, switch or clear
      for (other in names(availability_buttons)) {                           # restyle all three buttons
        faded <- !is.null(selected_availability()) && availability_buttons[[other]] != selected_availability()  # fade the ones not picked
        toggleClass(id = other, class = "btn-faded", condition = faded)      # apply or remove the faded look
      }
    })
  })

  # ── Measured thresholds, read once an hour (never per map redraw) ──────────
  availability_thresholds <- reactive({
    invalidateLater(3600000)                                                 # re-read every hour (3 600 000 ms)
    query_availability_thresholds()                                          # zero rows on any failure → rule C everywhere
  })

  # Stations, thresholds and busy flag for one city (a plain function: called inside reactives)
  availability_for_city <- function(city, all_stations, th_table, city_rows) {
    stations <- all_stations %>% filter(CITY_ASCII == city, IS_RENTING == TRUE)  # only stations that are renting
    row  <- th_table[th_table$city == city, , drop = FALSE]                  # this city's measured row (may be zero rows)
    th   <- resolve_thresholds(row, stations$CAPACITY)                       # measured, else rule C from live capacities
    busy <- identical(city_rows$CURRENT_LEVEL[city_rows$CITY_ASCII == city][1], "large")  # busy = demand level High right now
    if (nrow(stations) > 0) stations$CLASS <- availability_class(stations$AVAILABLE_BIKES, th, busy)  # class per station
    list(stations = stations, th = th, busy = busy)                          # everything the map and legend need
  }

  # ── Selected city: stations with their class (city view only) ──────────────
  city_availability <- reactive({
    req(input$city_dropdown != "All")                                        # single-city view only
    availability_for_city(input$city_dropdown, live_stations_df(),           # () — reactive values
                          availability_thresholds(), cities_max_bike())
  })

  # ── All view: one summary row per city ─────────────────────────────────────
  all_city_availability <- reactive({
    th_table <- availability_thresholds()                                    # () — hourly cached read
    live     <- live_stations_df()                                           # () — latest stations
    rows <- lapply(seq_len(nrow(cities_max_bike())), function(i) {           # one row per city on the map
      city <- cities_max_bike()$CITY_ASCII[i]                                # display name
      info <- availability_for_city(city, live, th_table, cities_max_bike()) # stations + thresholds
      cbind(cities_max_bike()[i, c("CITY_ASCII", "LAT", "LNG")],             # position
            city_availability_summary(info$stations, info$th, info$busy),    # few / some / plenty / share
            stations = nrow(info$stations))                                  # stations counted
    })
    do.call(rbind, rows)                                                     # stack into one frame
  })

  # Legend and empty-state message under the buttons
  output$availability_legend <- renderUI({
    pick <- selected_availability()                                          # picked class or NULL
    swatch <- function(label, colour) {                                      # coloured dot + word
      tags$span(style = "margin-right:10px; white-space:nowrap;",
                tags$span(style = paste0("display:inline-block; width:10px; height:10px; border-radius:50%; background:",
                                         colour, "; margin-right:4px;")), label)
    }
    swatches <- tags$div(swatch("Few bikes", AVAILABILITY_COLOURS[["few"]]),  # colour key
                         swatch("Some", AVAILABILITY_COLOURS[["some"]]),
                         swatch("Plenty", AVAILABILITY_COLOURS[["plenty"]]))
    if (input$city_dropdown == "All") {                                      # All view: share-based colours
      text <- "Each city is coloured by the share of its stations with plenty of bikes: green 60% or more, amber 30% or more, red below."
      return(tags$div(class = "filter-hint", swatches, text))                # explain the city colours
    }
    info <- city_availability()                                              # selected city's stations + thresholds
    if (nrow(info$stations) == 0) {                                          # no live stations (e.g. Seoul)
      return(tags$div(class = "filter-hint",
                      paste0("No live station data for ", input$city_dropdown, " right now.")))
    }
    shown <- if (is.null(pick)) nrow(info$stations) else sum(info$stations$CLASS == pick)  # stations on the map
    empty <- if (shown == 0) tags$div(style = "margin-top:3px; font-weight:600;",
                                      paste0("No stations with ", c(few = "few bikes", some = "some bikes",
                                                                    plenty = "plenty of bikes")[[pick]], " right now."))  # empty-state message
    tags$div(class = "filter-hint", swatches,
             availability_legend(input$city_dropdown, info$th, info$busy, pick), empty)  # picked class's counts + source
  })

  # ===========================================================================
  # PART A — Leaflet map
  # ===========================================================================
  output$city_bike_map <- renderLeaflet({
    pick <- selected_availability()                                          # picked class or NULL

    if (input$city_dropdown == "All") {

      # ── All view: one marker per city, coloured by its share of "plenty" stations ──
      summary <- all_city_availability()                                     # () — few / some / plenty per city
      summary$colour <- ifelse(summary$stations == 0, "#888888",             # grey: no live stations
                        ifelse(summary$share_plenty >= 0.6, AVAILABILITY_COLOURS[["plenty"]],  # green: 60% or more
                        ifelse(summary$share_plenty >= 0.3, AVAILABILITY_COLOURS[["some"]],    # amber: 30% or more
                                                            AVAILABILITY_COLOURS[["few"]])))   # red: below 30%
      class_word <- c(few = "Few bikes", some = "Some", plenty = "Plenty")   # button wording
      summary$popup <- vapply(seq_len(nrow(summary)), function(i) {          # one popup per city
        r <- summary[i, ]                                                    # this city's row
        if (r$stations == 0) return(paste0("<b>", r$CITY_ASCII, "</b><br>No live station data"))  # nothing to count
        counts <- if (is.null(pick)) {                                       # nothing picked: all three counts
          paste0("Few bikes: ", r$few, "<br>Some: ", r$some, "<br>Plenty: ", r$plenty)
        } else {                                                             # picked: only that class
          paste0(class_word[[pick]], ": ", r[[pick]], " of ", r$stations, " stations")
        }
        paste0("<b>", r$CITY_ASCII, "</b><br>", counts)                      # city name + counts
      }, character(1))

      return(leaflet(data = summary) %>%                                     # one marker per city
               addTiles() %>%
               addCircleMarkers(
                 lng = ~LNG, lat = ~LAT,                                     # city position
                 radius = 11,                                                # one size: colour carries the message
                 color = ~colour, fillColor = ~colour, fillOpacity = 0.8,    # share-of-plenty colour
                 popup = ~popup                                              # counts per class
               ))

    } else {

      selected_city_coords <- cities_max_bike() %>% filter(CITY_ASCII == input$city_dropdown)  # () — reactive; city centre
      info <- city_availability()                                            # stations + thresholds for this city
      city_stations <- info$stations                                         # renting stations with their class

      if (nrow(city_stations) == 0) {
        # ── Fallback: GBFS unavailable for this city — show city-centre weather marker ──
        # This preserves the pre-Phase-7B behaviour for Seoul (no GBFS) and any failed fetch.
        selected_city <- city_weather_bike_df() %>% filter(CITY_ASCII == input$city_dropdown)  # () — reactive
        leaflet(data = selected_city) %>%                                  # build the fallback map
          addTiles() %>%
          setView(lng  = selected_city_coords$LNG[1],
                  lat  = selected_city_coords$LAT[1],
                  zoom = 11) %>%                                           # one level out: wider view of the city (owner, 2026-12-04)
          addMarkers(lng = ~LNG, lat = ~LAT,
                     popup          = ~DETAILED_LABEL,
                     clusterOptions = markerClusterOptions())              # cluster weather slots at city centre

      } else {
        # ── Live station layer: one circle marker per GBFS station, coloured by class ──
        if (!is.null(pick)) city_stations <- city_stations[city_stations$CLASS == pick, , drop = FALSE]  # keep only the picked class
        city_stations$colour <- unname(AVAILABILITY_COLOURS[city_stations$CLASS])  # hex colour per station
        leaflet(data = city_stations) %>%                                  # build the station map
          addTiles() %>%
          setView(lng  = selected_city_coords$LNG[1],
                  lat  = selected_city_coords$LAT[1],
                  zoom = 13) %>%                                           # zoom 13: wider city view, station dots still visible (owner, 2026-12-04)
          addCircleMarkers(
            lng    = ~LNG,
            lat    = ~LAT,
            radius = 7,                                                    # fixed radius — size shows location, not demand
            color  = ~colour,                                              # border matches the class
            fillColor = ~colour,                                           # fill matches the class
            fillOpacity = 0.85,                                            # slightly transparent fill
            weight      = 1,                                               # thin border
            popup = ~paste0(                                               # HTML popup — Yeti colour scheme
              "<b style='font-size:13px;'>", STATION_NAME, "</b><br>",
              "<b style='color:", colour, ";'>",
              ifelse(is.na(AVAILABLE_BIKES), "Bikes unknown", paste0(AVAILABLE_BIKES, " bikes available")), "</b><br>",
              "<span style='color:#666;'>", AVAILABLE_DOCKS, " docks free &nbsp;|&nbsp; Capacity: ", CAPACITY, "</span>"
            )
          )
      }
    }
  })
  
  
  # ===========================================================================
  # RIGHT PANEL — "All" view: city comparison bar chart + summary table
  # ===========================================================================
  
  # Build a horizontal bar chart comparing peak demand across all cities.
  # Colour-coded green/yellow/red to match the map markers.
  # Title and subtitle now reference the 24-hour window with actual dates.
  build_compare_chart <- function(data, fmt_start, fmt_end) {   # fmt_start/fmt_end passed by caller
    level_colours <- c("small" = "#43ac6a", "medium" = "#e99002", "large" = "#f04124")
    
    # Raw numbers are not comparable across cities (Paris = per-station average,
    # others = city totals), so bars show demand NOW as % of each city's own peak.
    ggplot(data, aes(x    = reorder(CITY_ASCII, PCT_OF_PEAK),   # busiest-now at the top
                     y    = PCT_OF_PEAK,                         # 0-100 % of the city's own 24 h peak
                     fill = CURRENT_LEVEL)) +                    # level right now (not at the peak, which is always High)
      geom_col(width = 0.6, show.legend = FALSE) +
      geom_text(aes(label = paste0(PCT_OF_PEAK, "%")),            # e.g. "64%"
                hjust = -0.15, size = 3.2, color = "#333") +
      scale_fill_manual(values = level_colours) +
      scale_y_continuous(expand = expansion(mult = c(0, 0.25)),  # room for the labels
                         limits = c(0, 100)) +                   # same 0-100 scale for every city
      coord_flip() +
      labs(
        title    = "How Busy Each City Is Now",
        subtitle = paste0("Demand now as % of each city's own peak in the next 24 h\n",
                          fmt_start, "  \u2192  ", fmt_end),
        x        = NULL,
        y        = "% of the city's 24-hour peak"
      ) +
      theme_minimal() +
      theme(
        plot.title    = element_text(face = "bold", size = 12, color = "#004e7c"),
        plot.subtitle = element_text(size = 9, color = "#444"),
        axis.text.y   = element_text(size = 11, color = "#333"),
        axis.title.x  = element_text(size = 9),
        panel.grid.major.y = element_blank(),
        panel.grid.minor   = element_blank()
      )
  }
  
  output$city_compare_chart <- renderPlot({                      # rebuild when weather or city changes
    w <- forecast_window()                                        # read current window strings
    build_compare_chart(cities_max_bike(), w$fmt_start, w$fmt_end)
  })
  
  observeEvent(input$expand_compare, {
    showModal(modalDialog(
      title = tags$span(
        tags$i(class = "glyphicon glyphicon-stats", style = "margin-right:8px; color:#008cba;"),
        paste0("How Busy Each City Is Now — % of Its Own 24-Hour Peak")
      ),
      tags$div(class = "modal-chart-body",
               plotOutput("city_compare_chart_modal", height = "430px")),
      footer    = modalButton("Close"),
      size      = "l",
      easyClose = TRUE
    ))
  })
  output$city_compare_chart_modal <- renderPlot({                # modal must stay in sync with sidebar
    w <- forecast_window()                                        # read current window strings
    enlarge_plot(build_compare_chart(cities_max_bike(), w$fmt_start, w$fmt_end))  # bigger text in the window
  })
  
  
  # City summary table — sorted highest demand first, with coloured level badges
  output$city_summary_table <- renderUI({
    tbl <- cities_max_bike() %>%                                 # () — reactive
      arrange(desc(PCT_OF_PEAK)) %>%                             # busiest-now first
      select(CITY_ASCII, PCT_OF_PEAK, BIKE_PREDICTION, CURRENT_LEVEL)

    rows <- lapply(seq_len(nrow(tbl)), function(i) {             # one table row per city
      level <- tbl$CURRENT_LEVEL[i]                              # level right now
      label <- switch(level, small = "Low", medium = "Medium", large = "High")  # plain word
      peak  <- scales::comma(round(tbl$BIKE_PREDICTION[i]))      # raw 24 h peak
      if (tbl$CITY_ASCII[i] == "Paris") peak <- paste0(peak, "*") # Paris uses a different scale (footnote)
      tags$tr(
        tags$td(tbl$CITY_ASCII[i]),                              # city
        tags$td(paste0(tbl$PCT_OF_PEAK[i], "%")),                # now vs own peak
        tags$td(peak),                                           # raw peak, bikes/hr
        tags$td(tags$span(class = paste0("badge-", level), label))  # Low / Medium / High now
      )
    })

    tagList(
      tags$table(
        class = "summary-table",
        tags$thead(tags$tr(
          tags$th("City"),
          tags$th("Now"),                                        # % of own peak
          tags$th("Peak (24h)"),                                 # raw bikes/hr
          tags$th("Demand now")                                  # level of the current slot
        )),
        tags$tbody(rows)
      ),
      tags$p(style = "font-size:11px; color:#333; margin:6px 0 0;",  # footnote for Paris
             "* Paris forecasts are an average per station, not a city total, so its peak is not comparable with other cities. The % column is.")
    )
  })
  
  
  # ===========================================================================
  # RIGHT PANEL — City detail charts
  # ===========================================================================
  
  # Prepare selected city data — already limited to 8 slots from the API.
  # FORECASTDATETIME_DT was parsed globally above; TIME_INDEX labels each slot.
  selected_city_data <- reactive({
    tz <- city_timezone(input$city_dropdown)                       # F1: the city's own time zone
    city_weather_bike_df() %>%                                     # () — reactive expression
      filter(CITY_ASCII == input$city_dropdown) %>%
      mutate(
        TIME_INDEX  = row_number(),
        LOCAL_DT    = lubridate::with_tz(FORECASTDATETIME_DT, tz), # same instant, shown in local time on the x-axis
        TIME_LABEL  = format(LOCAL_DT, "%H:%M")                    # local HH:MM label
      )
  })

  # x-axis title naming the city's local time zone, e.g. "Time of day (Seoul, KST)"
  local_axis_title <- function(df) {
    paste0("Time of day (", unique(df$CITY_ASCII)[1], ", ", unique(df$TZ_ABBR)[1], ")")
  }

  # Tertile cut-offs used for Low / Medium / High (same rule as calculate_bike_prediction_level)
  level_bands <- function(pred) {
    q <- stats::quantile(pred, c(0.33, 0.67), na.rm = TRUE, names = FALSE)  # the two cut-offs
    data.frame(level = c("small", "medium", "large"),                      # one band per level
               ymin  = c(-Inf, q[1], q[2]),                                # band bottoms
               ymax  = c(q[1], q[2], Inf))                                 # band tops
  }
  
  
  # ── Chart builder functions ───────────────────────────────────────────────
  # Each function returns a ggplot object reused for both sidebar and modal.
  # All titles and axis labels now reference "24 Hours" and show time (HH:MM).
  
  build_temp_chart <- function(df, fmt_start, fmt_end) {         # fmt_start/fmt_end passed by caller
    city <- unique(df$CITY_ASCII)[1]                            # city name for chart title
    rain_max <- max(c(df$RAIN_MM_3H, 1), na.rm = TRUE)          # rain scale top (at least 1 mm so dry days still draw)
    base     <- floor(min(df$TEMPERATURE, na.rm = TRUE)) - 2    # rain bars start below the coldest point
    k        <- (max(df$TEMPERATURE, na.rm = TRUE) - base) / rain_max * 0.5  # bars use up to half the temperature range
    rain_df  <- df %>% mutate(ymin = base, ymax = base + RAIN_MM_3H * k)     # bar extents in temperature units
    ggplot(df, aes(x = LOCAL_DT, y = TEMPERATURE)) +            # F1: x in the city's local time
      geom_rect(data = rain_df,                                  # rain bars under the line (item 6)
                aes(xmin = LOCAL_DT - 3600, xmax = LOCAL_DT + 3600, ymin = ymin, ymax = ymax),
                inherit.aes = FALSE, fill = "#7fb3d5", alpha = 0.7) +
      geom_line(color = "#008cba", linewidth = 0.9) +
      geom_point(color = "#004e7c", size = 2.5) +
      geom_text(aes(label = paste0(round(TEMPERATURE, 1), "\u00b0C")),
                vjust = -0.9, size = 3, color = "#333") +
      labs(
        title    = paste("Temperature Trend \u2014", city),
        subtitle = paste(                                        # B3: 2-line subtitle with source hint
          paste0("Next 24 Hours  \u2022  ", fmt_start, " \u2192 ", fmt_end),
          build_data_source_subtitle_line(unique(df$data_source)[1], Sys.time()),
          sep = "\n"                                             # 2-line subtitle
        ),
        x        = local_axis_title(df),                          # F1: e.g. "Time of day (Seoul, KST)"
        y        = "Temperature (\u00b0C)"
      ) +
      # Secondary axis reads the rain bars back in mm per 3 hours (item 6)
      scale_y_continuous(sec.axis = sec_axis(~ (. - base) / k, name = "Rain (mm / 3 h)")) +
      # Format x-axis as HH:MM in the city's local time, one tick per forecast slot
      scale_x_datetime(date_labels = "%H:%M", breaks = df$LOCAL_DT,
                       timezone = city_timezone(city)) +
      theme_minimal() +
      theme(
        plot.title    = element_text(face = "bold", size = 12, color = "#004e7c"),
        plot.subtitle = element_text(size = 9, color = "#444"),
        axis.title    = element_text(size = 9),
        axis.text.x   = element_text(angle = 30, hjust = 1, size = 8),
        panel.grid.minor = element_blank()
      )
  }
  
  build_bike_chart <- function(df, fmt_start, fmt_end) {
    city  <- unique(df$CITY_ASCII)[1]                           # city name for chart title
    bands <- level_bands(df$BIKE_PREDICTION)                    # Low / Medium / High cut-offs (item 4)
    band_fill <- c(small = "#43ac6a", medium = "#e99002", large = "#f04124")  # same colours as the map
    ggplot(df, aes(x = LOCAL_DT, y = BIKE_PREDICTION)) +        # F1: x in the city's local time
      geom_rect(data = bands, aes(ymin = ymin, ymax = ymax, fill = level),  # background level bands
                xmin = -Inf, xmax = Inf, inherit.aes = FALSE, alpha = 0.10, show.legend = FALSE) +
      scale_fill_manual(values = band_fill) +
      geom_line(color = "#43ac6a", linewidth = 0.9) +
      geom_point(color = "#2d7a4a", size = 2.5) +
      geom_text(aes(label = scales::comma(round(BIKE_PREDICTION))),
                vjust = -0.9, size = 3, color = "#333") +
      labs(
        title    = paste("Bike Demand Forecast \u2014", city),
        subtitle = paste(                                        # C1: 3-line subtitle with source hint + engine label
          paste0("Next 24 Hours  \u2022  ", fmt_start, " \u2192 ", fmt_end),
          build_data_source_subtitle_line(unique(df$data_source)[1], Sys.time()),
          build_engine_subtitle_line(),                          # C1: engine indicator (FastAPI RF vs local linear)
          sep = "\n"                                             # 3-line subtitle
        ),
        x        = local_axis_title(df),                          # F1: city-local time axis
        y        = "Predicted Bikes",
        caption  = "Bands: Low / Medium / High for this city"
      ) +
      scale_x_datetime(date_labels = "%H:%M", breaks = df$LOCAL_DT,          # one tick per forecast slot
                       timezone = city_timezone(city)) +
      theme_minimal() +
      theme(
        plot.title    = element_text(face = "bold", size = 12, color = "#2d7a4a"),
        plot.subtitle = element_text(size = 9, color = "#444"),
        axis.title    = element_text(size = 9),
        axis.text.x   = element_text(angle = 30, hjust = 1, size = 8),
        panel.grid.minor = element_blank()
      )
  }
  
  # Item 5a (2026-11-27): "What drives demand" replaces the humidity scatter
  # (a straight line through 8 points said little). Factor weights come from
  # the ML repo's trained models (reports/feature_importance.csv).
  FEATURE_IMPORTANCE <- load_feature_importance()                   # loaded once per session; small table

  build_humidity_chart <- function(df) {                            # name kept so outputs/modals stay wired
    city <- unique(df$CITY_ASCII)[1]                                # selected city
    top  <- top_features(FEATURE_IMPORTANCE, city, n = 6)           # its 6 biggest factors, plain labels
    if (nrow(top) == 0) {                                           # table missing \u2192 say so instead of erroring
      return(ggplot() + annotate("text", x = 0, y = 0, label = "Model factor data not available") + theme_void())
    }
    ggplot(top, aes(x = reorder(label, percent), y = percent)) +    # biggest factor at the top
      geom_col(fill = "#008cba", width = 0.65) +                    # one bar per factor
      geom_text(aes(label = paste0(percent, "%")), hjust = -0.15, size = 3.2, color = "#333") +  # weight label
      coord_flip() +
      scale_y_continuous(limits = c(0, max(top$percent) * 1.25)) +  # room for labels
      labs(
        title    = paste("What Drives Demand \u2014", city),
        subtitle = "Share of the forecast model's decisions explained by each factor",
        x        = NULL,
        y        = "% of model weight"
      ) +
      theme_minimal() +
      theme(
        plot.title    = element_text(face = "bold", size = 12, color = "#004e7c"),
        plot.subtitle = element_text(size = 9, color = "#444"),
        axis.title    = element_text(size = 9),
        panel.grid.minor = element_blank()
      )
  }
  
  
  # ── Shared chart reactives ────────────────────────────────────────────────
  # One reactive per chart. Both sidebar and modal renderPlots consume the same
  # reactive object — they are guaranteed to always show identical data.

  temp_chart_obj <- reactive({                                       # temperature trend; invalidates on city/timer change
    req(input$city_dropdown != "All")
    w <- forecast_window()                                           # read current window strings
    build_temp_chart(selected_city_data(), w$fmt_start, w$fmt_end)  # pass fmt args explicitly
  })

  bike_chart_obj <- reactive({                                       # bike demand forecast; invalidates on city/timer change
    req(input$city_dropdown != "All")
    w <- forecast_window()                                           # read current window strings
    build_bike_chart(selected_city_data(), w$fmt_start, w$fmt_end)  # pass fmt args explicitly
  })

  humidity_chart_obj <- reactive({                                   # "What drives demand" chart (item 5a; output name kept)
    req(input$city_dropdown != "All")
    build_humidity_chart(selected_city_data())
  })

  # Sidebar outputs — consume shared reactives
  output$temp_line           <- renderPlot({ temp_chart_obj() })    # sidebar temperature chart
  output$bike_line           <- renderPlot({ bike_chart_obj() })    # sidebar bike demand chart
  output$humidity_pred_chart <- renderPlot({ humidity_chart_obj() }) # sidebar humidity chart

  # Modal outputs — same reactive; guaranteed in sync with sidebar
  output$temp_line_modal           <- renderPlot({ enlarge_plot(temp_chart_obj()) })    # expanded temperature chart
  output$bike_line_modal           <- renderPlot({ enlarge_plot(bike_chart_obj()) })    # expanded bike demand chart
  output$humidity_pred_chart_modal <- renderPlot({ enlarge_plot(humidity_chart_obj()) }) # expanded humidity chart

  # ── Reactive modal titles ─────────────────────────────────────────────────
  # Static paste() in showModal() evaluates once at click-time. Using renderUI
  # here means the title re-renders whenever input$city_dropdown changes,
  # even if the modal is already open.

  output$modal_title_temp <- renderUI({
    tags$span(
      tags$i(class="glyphicon glyphicon-signal", style="margin-right:8px; color:#008cba;"),
      paste("Temperature — Next 24h —", input$city_dropdown)      # reactive city name in title
    )
  })

  output$modal_title_bike <- renderUI({
    tags$span(
      tags$i(class="glyphicon glyphicon-stats", style="margin-right:8px; color:#43ac6a;"),
      paste("Bike Demand — Next 24h —", input$city_dropdown)      # reactive city name in title
    )
  })

  output$modal_title_humidity <- renderUI({
    tags$span(
      tags$i(class="glyphicon glyphicon-tasks", style="margin-right:8px; color:#004e7c;"),
      paste("What Drives Demand —", input$city_dropdown)          # reactive city name in title
    )
  })
  
  # ---------------------------------------------------------------------------
  # Click-to-inspect handlers — one per chart
  # ---------------------------------------------------------------------------
  # Each renderText() reads its own input$*_click, which Shiny populates
  # whenever the user clicks the corresponding plotOutput().
  # $x and $y give the data-space coordinates of the click.
  
  # ── Temperature chart click ──
  # $x = UNIX timestamp (POSIXct axis), $y = temperature in °C
  output$temp_click_output <- renderText({
    click <- input$temp_click
    if (is.null(click)) return("Click a point on the chart above.")
    clicked_time <- as.POSIXct(click$x, origin = "1970-01-01", tz = "UTC")  # click position as an instant
    paste0(
      "Time=", format(clicked_time, "%H:%M %Z", tz = city_timezone(input$city_dropdown)),  # F1: city-local time
      "\nTemperature=", round(click$y, 1), " °C"
    )
  })
  
  # ── Bike demand chart click ──
  # $x = UNIX timestamp, $y = predicted bike count
  output$bike_click_output <- renderText({
    click <- input$bike_click
    if (is.null(click)) return("Click a point on the chart above.")
    clicked_time <- as.POSIXct(click$x, origin = "1970-01-01", tz = "UTC")  # click position as an instant
    paste0(
      "Time=", format(clicked_time, "%H:%M %Z", tz = city_timezone(input$city_dropdown)),  # F1: city-local time
      "\nPredicted Bikes=", scales::comma(round(click$y))
    )
  })
  
  # ── Humidity scatter chart click ──
  # $x = humidity %, $y = predicted bike count
  # (no datetime on this chart — x axis is humidity, not time)
  output$humidity_click_output <- renderText({
    click <- input$humidity_click
    if (is.null(click)) return("Click a point on the chart above.")
    paste0(
      "Humidity=", round(click$x, 1), " %",
      "\nPredicted Bikes=", scales::comma(round(click$y))
    )
  })
  
  
  # ── Expand modals ─────────────────────────────────────────────────────────
  observeEvent(input$expand_temp, {
    showModal(modalDialog(
      title     = uiOutput("modal_title_temp"),                      # reactive title — updates on city change
      tags$div(class = "modal-chart-body",
               plotOutput("temp_line_modal", height = "430px")),
      footer    = modalButton("Close"),
      size      = "l",
      easyClose = TRUE
    ))
  })
  
  observeEvent(input$expand_bike, {
    showModal(modalDialog(
      title     = uiOutput("modal_title_bike"),                      # reactive title
      tags$div(class = "modal-chart-body",
               plotOutput("bike_line_modal", height = "430px")),
      footer    = modalButton("Close"),
      size      = "l",
      easyClose = TRUE
    ))
  })
  
  observeEvent(input$expand_humidity, {
    showModal(modalDialog(
      title     = uiOutput("modal_title_humidity"),                  # reactive title
      tags$div(class = "modal-chart-body",
               plotOutput("humidity_pred_chart_modal", height = "430px")),
      footer    = modalButton("Close"),
      size      = "l",
      easyClose = TRUE
    ))
  })
  

  # ===========================================================================
  # OPERATOR TAB (Phase 7D — UC1)
  # Fleet rebalancing view: demand-vs-supply alerts, station heatmap, CSV export
  # ===========================================================================

  # ── Reactives ────────────────────────────────────────────────────────────

  operator_city_data <- reactive({                                          # 8 forecast rows for selected operator city
    city_weather_bike_df() %>%                                              # () — reactive; full 5-city 24h frame
      filter(CITY_ASCII == input$operator_city)                             # keep only the operator's chosen city
  })

  operator_stations <- reactive({                                           # live GBFS stations for selected city
    live_stations_df() %>%                                                  # () inside reactive — declares dependency
      filter(CITY_ASCII == input$operator_city, IS_RENTING == TRUE)         # open stations only; skip closed/maintenance
  })

  operator_peak_demand <- reactive({                                        # peak predicted demand in the 24h window
    max(operator_city_data()$BIKE_PREDICTION, na.rm = TRUE)                # single numeric: highest slot for this city
  })

  operator_fleet_summary <- reactive({                                      # aggregate fleet stats for the selected city
    s <- operator_stations()                                                # live station frame
    list(                                                                   # named list for clean downstream access
      total_bikes    = sum(s$AVAILABLE_BIKES, na.rm = TRUE),               # bikes available right now across all stations
      total_docks    = sum(s$AVAILABLE_DOCKS, na.rm = TRUE),               # free dock spaces right now
      total_capacity = sum(s$CAPACITY,        na.rm = TRUE),               # total theoretical capacity (bikes + docks)
      empty_stations = sum(s$AVAILABLE_BIKES == 0, na.rm = TRUE),          # count of stations with zero bikes
      n_stations     = nrow(s)                                             # total operational (IS_RENTING) stations
    )
  })


  # ── Right pane: rebalancing planner (2026-11-27) ───────────────────────────
  # Station data is live and in the same units everywhere (Paris included);
  # only the forecast scale differs, so demand is shown as % of today's peak.

  operator_slots <- reactive({                                              # the city's 8 slots in time order, local time
    tz <- city_timezone(input$operator_city)                                # city zone
    operator_city_data() %>%
      arrange(FORECASTDATETIME_DT) %>%                                      # earliest first
      mutate(LOCAL_DT = lubridate::with_tz(FORECASTDATETIME_DT, tz),        # local instant for labels
             PCT     = pct_of_peak(BIKE_PREDICTION, max(BIKE_PREDICTION, na.rm = TRUE)))  # % of today's peak
  })

  operator_target <- reactive({                                             # forecast-adjusted target fill (item 5)
    slots <- operator_slots()                                               # time-ordered slots
    nxt <- if (nrow(slots) > 0) slots$BIKE_PREDICTION_LEVEL[1] else NA      # level of the upcoming slot
    list(level = nxt, target = target_fill(nxt))                            # e.g. list("large", 0.6)
  })

  # ── Coming demand: what happens at each station in the next 30 minutes ─────
  selected_need <- reactiveVal(NULL)                                        # "runs_out" / "ok" / "fills_up" or NULL (show all)
  need_buttons <- c(need_runs_out = "runs_out", need_ok = "ok", need_fills_up = "fills_up")  # button id → class

  lapply(names(need_buttons), function(btn) {                               # one click handler per button
    observeEvent(input[[btn]], {                                            # runs when this button is clicked
      selected_need(next_selected_level(selected_need(), need_buttons[[btn]]))  # pick, switch or clear
      for (other in names(need_buttons)) {                                  # restyle all three buttons
        faded <- !is.null(selected_need()) && need_buttons[[other]] != selected_need()  # fade the ones not picked
        toggleClass(id = other, class = "btn-faded", condition = faded)     # apply or remove the faded look
      }
    })
  })

  # ── Station drain rates: one BigQuery read per city per hour (never per redraw) ──
  operator_drain <- reactive({
    query_station_drain_rates(input$operator_city)                          # zero rows on any failure or for Paris / Seoul
  }) %>% bindCache({
    invalidateLater(3600000)                                                # re-evaluate the cache key every hour
    list(input$operator_city, format(Sys.time(), "%Y-%m-%d %H", tz = "UTC"))  # same city + same hour → cached result
  })

  # ── Thresholds in force for the operator's city (shares the hourly thresholds read) ──
  operator_thresholds <- reactive({
    th_table <- availability_thresholds()                                   # () — hourly cached read, shared with the Live Map
    row <- th_table[th_table$city == input$operator_city, , drop = FALSE]   # this city's measured row (may be zero rows)
    resolve_thresholds(row, operator_stations()$CAPACITY)                   # measured, else rule C from live capacities
  })

  # ── Every live station with its coming-demand class ──
  operator_classified <- reactive({
    level <- as.character(operator_target()$level)                          # next slot's level (NA when unknown)
    operator_classes(operator_stations(), operator_drain(), operator_thresholds(),
                     now_utc = Sys.time(), city = input$operator_city,      # local hour is taken from the city's zone
                     next_high = identical(level, "large"),                 # High next slot widens running-out for forecast stations
                     next_level = level)                                    # same 40/50/60 target as the glance line
  })

  operator_plan <- reactive({                                               # top-5 moves + top-5 sources
    suggest_moves(operator_stations(), target = operator_target()$target, n = 5,
                  classified = operator_classified())                       # coming-demand mode
  })

  operator_glance_ui <- reactive({                                     # card content, shared by the card and its expand window
    slots <- operator_slots()                                               # forecast slots
    s     <- operator_stations()                                            # live stations
    if (nrow(slots) == 0) return(tags$p("No forecast available."))          # nothing to show
    word  <- function(l) switch(l, small = "Low", medium = "Medium", large = "High")  # level → plain word
    busy  <- slots[which.max(slots$BIKE_PREDICTION), ]                       # busiest slot
    quiet <- slots[which.min(slots$BIKE_PREDICTION), ]                       # quietest slot
    n     <- nrow(s)                                                         # stations reporting
    empty <- sum(s$AVAILABLE_BIKES == 0, na.rm = TRUE)                       # stations with no bikes
    full  <- sum(s$AVAILABLE_DOCKS == 0, na.rm = TRUE)                       # stations with no free docks
    pct   <- function(x) if (n > 0) paste0(" (", round(100 * x / n), "%)") else ""  # share of stations
    tg    <- operator_target()                                               # target in use + why
    why   <- switch(as.character(tg$level), large = "High demand next", small = "Low demand next", "Medium demand next")
    tags$div(style = "font-size:13px; line-height:1.6;",
      tags$div(tags$b("Busiest: "), format(busy$LOCAL_DT, "%H:%M %Z"), " (", word(busy$BIKE_PREDICTION_LEVEL), ")"),
      tags$div(tags$b("Quietest: "), format(quiet$LOCAL_DT, "%H:%M %Z"), " (", word(quiet$BIKE_PREDICTION_LEVEL), ")"),
      tags$div(tags$b("Right now: "), empty, " stations empty", pct(empty), " · ", full, " full", pct(full)),
      tags$div(tags$b("Target fill: "), paste0(round(100 * tg$target), "%"), " — ", why)
    )
  })

  operator_demand_plot <- reactive({                                         # chart object, shared by the card and its expand window
    slots <- operator_slots()                                               # forecast slots
    req(nrow(slots) > 0)                                                    # wait for data
    s <- operator_stations()                                                # live stations
    empty_pct <- if (nrow(s) > 0) 100 * mean(s$AVAILABLE_BIKES == 0, na.rm = TRUE) else NA  # % stations empty now
    level_colours <- c(small = "#43ac6a", medium = "#e99002", large = "#f04124")           # Low / Medium / High
    p <- ggplot(slots, aes(x = LOCAL_DT, y = PCT, fill = BIKE_PREDICTION_LEVEL)) +
      geom_col(width = 3 * 3600 * 0.8, show.legend = FALSE) +               # one bar per 3-hour slot
      geom_text(aes(label = scales::comma(round(BIKE_PREDICTION))), vjust = -0.4, size = 2.8, color = "#333") +  # raw bikes/hr
      scale_fill_manual(values = level_colours) +
      scale_y_continuous(limits = c(0, 115)) +                              # room for labels
      scale_x_datetime(date_labels = "%H:%M", breaks = slots$LOCAL_DT,
                       timezone = city_timezone(input$operator_city)) +
      labs(title = NULL,
           subtitle = "Bars: demand as % of today's peak (label = bikes/hr)\nDashed line: % of stations empty right now",
           x = paste0("Local time (", slots$TZ_ABBR[1], ")"), y = "% of peak") +
      theme_minimal() +
      theme(plot.subtitle = element_text(size = 9, color = "#444"),
            axis.text.x = element_text(angle = 30, hjust = 1, size = 8),
            panel.grid.minor = element_blank())
    if (!is.na(empty_pct)) {                                                # supply line only when stations reported
      p <- p + geom_hline(yintercept = empty_pct, linetype = "dashed", colour = "#004e7c")
    }
    p
  })

  operator_moves_ui <- reactive({                                     # card content, shared by the card and its expand window
    plan <- operator_plan()$moves                                           # suggested moves
    if (nrow(plan) == 0) {                                                  # nothing below target / no stations
      return(tags$p(style = "font-size:12px;", "No station is below the target right now (or no live station data)."))
    }
    items <- lapply(seq_len(nrow(plan)), function(i) {                      # one block per move
      m <- plan[i, ]
      src <- if (is.na(m$from)) "no station with spare bikes left" else
        paste0("from ", m$from, " (", m$spare, " spare, ", m$km, " km)")    # where to take them
      bring <- if (is.na(m$bikes)) m$needed else m$bikes                    # bikes to move
      tags$div(style = "font-size:12px; margin-bottom:8px;",
        tags$b(paste0(i, ". Bring ", bring, " bikes → ", m$to)),
        tags$span(paste0(" (", m$to_bikes, "/", m$to_capacity, "; needs ", m$needed, ")")),
        tags$br(), tags$span(style = "color:#333;", src), " ",
        if (!is.na(m$from)) tags$a(href = "#", "[show]",                    # zoom the map to this move
          onclick = sprintf("Shiny.setInputValue('show_move', %d, {priority: 'event'}); return false;", i))
      )
    })
    tagList(tags$p(style = "font-size:11px; color:#333;",
                   paste0("Target ", round(100 * operator_target()$target), "% full; empty-soon stations first.")),
            items)
  })

  # Inventory line + method note for the right pane
  operator_inventory_ui <- reactive({                                     # card content, shared by the card and its expand window
    classified <- operator_classified()                                     # every live station with its class
    if (nrow(classified) == 0) return(tags$p(style = "font-size:12px;", "No live station data for this city right now."))  # empty state
    tags$div(style = "font-size:12px; line-height:1.6;",
             tags$div(tags$b(inventory_line(classified))),                  # how many running-out stations the spare bikes cover
             tags$div(style = "color:#333;", method_note(classified, input$operator_city)),  # history vs forecast
             tags$div(style = "color:#333;", "Looks 30 minutes ahead."))    # horizon reminder
  })

  # Rebalancing key: red limit changes by city, so it is rendered here
  output$operator_key <- renderUI({
    th <- operator_thresholds()                                             # thresholds in force
    cl <- operator_classified()                                             # classified stations
    widened <- if (identical(as.character(operator_target()$level), "large") && any(cl$METHOD == "forecast")) {  # High next slot widens forecast stations
      paste0(" (≤ ", th$red_max + 2L, " where only the city forecast is used)")  # wider limit for forecast-only stations
    } else ""                                                               # no extra text otherwise
    row <- function(dot, head, tail) {                                      # one legend row
      tags$div(class = "legend-row", tags$div(class = paste("legend-dot", dot)), tags$div(tags$strong(head), tail))
    }
    tagList(
      row("dot-red", "Empty soon", paste0(" — expected ≤ ", th$red_max, " bikes in 30 min", widened)),  # red limit
      row("dot-green", "Balanced", " — no action"),                         # neither
      row("dot-blue", "Full soon", " — ≤ 2 free docks in 30 min"),          # fixed dock limit
      tags$p(style = "font-size:11px; color:#333; margin:8px 0 0; font-style:italic;",
             "Assumes a van can reach any station in 30 minutes. Circle size reflects station capacity.")
    )
  })

  # Note for the picked button, plus an empty-state message under the buttons
  output$operator_need_note <- renderUI({
    pick <- selected_need()                                                 # picked class or NULL
    classified <- operator_classified()                                     # classified stations
    if (nrow(classified) == 0) return(NULL)                                 # no live stations: map pane says so
    widened <- identical(as.character(operator_target()$level), "large") && any(classified$METHOD == "forecast")  # same rule as the key
    line <- tags$p(class = "filter-hint", operator_need_line(operator_thresholds(), pick, widened))  # limits for the pick
    if (is.null(pick) || sum(classified$NEED == pick) > 0) return(line)     # something to show
    words <- c(runs_out = "empty soon", ok = "balanced", fills_up = "full soon")  # plain wording
    tagList(line, tags$p(class = "filter-hint", style = "font-weight:600;",
                         paste0("No stations ", words[[pick]], " right now.")))  # empty-state message
  })

  operator_sources_ui <- reactive({                                     # card content, shared by the card and its expand window
    src <- operator_plan()$sources                                          # stations with most spare
    if (nrow(src) == 0) return(tags$p(style = "font-size:12px;", "No station is above the target right now."))
    tags$table(class = "summary-table",
      tags$thead(tags$tr(tags$th("Station"), tags$th("Spare"), tags$th("Bikes"))),
      tags$tbody(lapply(seq_len(nrow(src)), function(i) tags$tr(
        tags$td(src$station[i]), tags$td(src$spare[i]),
        tags$td(paste0(src$bikes[i], "/", src$capacity[i])))))
    )
  })

  # ── Right-pane cards: one content reactive each, drawn in the card and in its expand window ──
  output$operator_glance          <- renderUI(operator_glance_ui())         # card: next 24 h at a glance
  output$operator_glance_modal    <- renderUI(operator_glance_ui())         # expand window copy
  output$operator_inventory       <- renderUI(operator_inventory_ui())      # card: coming demand (30 min)
  output$operator_inventory_modal <- renderUI(operator_inventory_ui())      # expand window copy
  output$operator_moves           <- renderUI(operator_moves_ui())          # card: suggested moves
  output$operator_moves_modal     <- renderUI(operator_moves_ui())          # expand window copy
  output$operator_sources         <- renderUI(operator_sources_ui())        # card: take bikes from
  output$operator_sources_modal   <- renderUI(operator_sources_ui())        # expand window copy
  output$operator_demand_chart       <- renderPlot(operator_demand_plot())  # card: demand by slot
  output$operator_demand_chart_modal <- renderPlot(enlarge_plot(operator_demand_plot()))  # expand window copy, bigger text

  # ── Expand windows for the Operator right pane (same look as the Live Map's) ──
  operator_expand <- function(button, title, body) {                        # one click handler per card
    observeEvent(input[[button]], {                                         # runs when that expand icon is clicked
      showModal(modalDialog(
        title     = paste0(title, " — ", input$operator_city),              # card title + city
        tags$div(class = "modal-chart-body", body),                         # enlarged card content
        footer    = modalButton("Close"),                                   # close button
        size      = "l",                                                    # large window
        easyClose = TRUE                                                    # click outside or Esc to close
      ))
    })
  }
  operator_expand("expand_op_glance",    "Next 24 h at a Glance",  tags$div(class = "modal-card-zoom", uiOutput("operator_glance_modal")))
  operator_expand("expand_op_inventory", "Coming Demand (30 min)", tags$div(class = "modal-card-zoom", uiOutput("operator_inventory_modal")))
  operator_expand("expand_op_chart",     "Demand by 3-Hour Slot",  plotOutput("operator_demand_chart_modal", height = "430px"))
  operator_expand("expand_op_moves",     "Suggested Moves",        tags$div(class = "modal-card-zoom", uiOutput("operator_moves_modal")))
  operator_expand("expand_op_sources",   "Take Bikes From",        tags$div(class = "modal-card-zoom", uiOutput("operator_sources_modal")))

  observeEvent(input$show_move, {                                           # [show] clicked on a move
    removeModal()                                                           # close the Suggested Moves window if open, so the map is visible
    m <- operator_plan()$moves[input$show_move, ]                           # that move
    req(!is.na(m$from))                                                     # needs a source to draw
    leafletProxy("operator_map") %>%
      clearGroup("move") %>%                                                # remove the previous highlight
      addPolylines(lng = c(m$from_lng, m$to_lng), lat = c(m$from_lat, m$to_lat),
                   group = "move", color = "#004e7c", weight = 4, dashArray = "6") %>%  # source → destination
      addCircleMarkers(lng = m$from_lng, lat = m$from_lat, group = "move", radius = 10,
                       color = "#43ac6a", fillOpacity = 0.9, label = paste("Take from:", m$from)) %>%
      addCircleMarkers(lng = m$to_lng, lat = m$to_lat, group = "move", radius = 10,
                       color = "#f04124", fillOpacity = 0.9, label = paste("Bring to:", m$to)) %>%
      fitBounds(min(m$from_lng, m$to_lng), min(m$from_lat, m$to_lat),
                max(m$from_lng, m$to_lng), max(m$from_lat, m$to_lat), options = list(maxZoom = 16))  # zoom to the pair
  })

  # ── Map title ─────────────────────────────────────────────────────────────

  output$operator_map_title <- renderUI({                                   # dynamic header for the operator map
    tags$div(                                                               # title block inside the map-header div
      class = "map-title",
      tags$i(class = "glyphicon glyphicon-wrench", style = "margin-right:7px;"),  # wrench icon — operations context
      paste0("Fleet Rebalancing View — ", input$operator_city)        # city name injected at render time
    )
  })


  # ── Demand-vs-supply alert panels ─────────────────────────────────────────

  output$operator_alerts <- renderUI({                                      # Yeti panel-danger/warning/success alert
    peak  <- operator_peak_demand()                                         # peak predicted bikes for the 24h window
    fleet <- operator_fleet_summary()                                       # fleet totals
    total <- fleet$total_bikes                                              # bikes available across all stations now
    empty <- fleet$empty_stations                                           # zero-bike stations count
    n     <- fleet$n_stations                                               # total operational stations

    if (n == 0) {                                                           # no GBFS data (Seoul or any fetch failure)
      return(tags$div(
        class = "panel panel-info",                                         # Yeti info panel — neutral, not a critical alert
        style = "margin-bottom:0;",
        tags$div(class = "panel-heading",
          tags$h3(class = "panel-title",
            tags$i(class = "glyphicon glyphicon-info-sign", style = "margin-right:6px;"),
            "No Live Station Data"
          )
        ),
        tags$div(class = "panel-body",
          "Live GBFS data is unavailable for this city. ",
          "Demand forecast is shown on the map."
        )
      ))
    }

    # ── C5: Compute fleet-state alert level (snapshot-based, not forecast-based) ──
    total_capacity <- fleet$total_capacity                                   # already summed in operator_fleet_summary()
    alert_level <- compute_operator_alert_level(
      n_stations       = n,
      n_empty_stations = empty,
      total_bikes      = total,
      total_capacity   = total_capacity,
      red_pct   = OP_ALERT_RED_ZERO_PCT,
      amber_pct = OP_ALERT_AMBER_ZERO_PCT,
      fill_pct  = OP_ALERT_AMBER_FILL_PCT
    )
    if (alert_level == "red") {                                             # critical: ≥25% stations empty OR no capacity data
      panel_class <- "panel-danger"
      icon_glyph  <- "glyphicon-warning-sign"
      if (total_capacity == 0L) {                                            # T3 follow-up I1: data-quality variant
        alert_title <- "Fleet Capacity Data Unavailable"
        alert_body  <- paste0(
          "GBFS feed reports ", n, " stations but no dock capacity data. ",
          "Verify feed health before acting. ",
          "24h peak demand forecast: ", scales::comma(peak), " bikes — for capacity planning context."
        )
      } else {                                                                # normal red: many empty stations
        alert_title <- "Critical Supply Shortage"
        alert_body  <- paste0(
          round(empty / n * 100), "% of stations (", empty, " of ", n,
          ") have zero bikes. Immediate rebalancing required. ",
          "24h peak demand forecast: ", scales::comma(peak), " bikes — for capacity planning context."
        )
      }
    } else if (alert_level == "amber") {                                    # warning: ≥10% empty OR <20% fill
      panel_class <- "panel-warning"
      icon_glyph  <- "glyphicon-exclamation-sign"
      alert_title <- "Low Supply Warning"
      fill_pct_disp <- if (total_capacity > 0L) round(total / total_capacity * 100) else 0L  # display fill %
      alert_body  <- paste0(
        round(empty / n * 100), "% of stations empty; fleet fill ",
        fill_pct_disp, "%. Proactive rebalancing advised. ",
        "24h peak demand forecast: ", scales::comma(peak), " bikes — for capacity planning context."
      )
    } else {                                                                # green: healthy
      panel_class <- "panel-success"
      icon_glyph  <- "glyphicon-ok-sign"
      alert_title <- "Supply Adequate"
      fill_pct_disp <- if (total_capacity > 0L) round(total / total_capacity * 100) else 0L  # display fill %
      alert_body  <- paste0(
        "Fleet is well-positioned. ", fill_pct_disp, "% fill rate, ",
        empty, " of ", n, " stations empty. ",
        "24h peak demand forecast: ", scales::comma(peak), " bikes — for capacity planning context."
      )
    }

    main_panel <- tags$div(                                                 # primary demand-vs-supply alert
      class = paste("panel", panel_class),
      style = "margin-bottom:0;",
      tags$div(class = "panel-heading",
        tags$h3(class = "panel-title",
          tags$i(class = paste("glyphicon", icon_glyph), style = "margin-right:6px;"),
          alert_title
        )
      ),
      tags$div(class = "panel-body", alert_body)
    )

    if (empty > 0) {                                                       # secondary panel: empty station count
      empty_panel <- tags$div(
        class = "panel panel-warning",
        style = "margin-top:12px; margin-bottom:0;",                       # top margin handled inline (inside uiOutput wrapper)
        tags$div(class = "panel-heading",
          tags$h3(class = "panel-title",
            tags$i(class = "glyphicon glyphicon-ban-circle", style = "margin-right:6px;"),
            paste0(empty, " Empty Station", if (empty != 1) "s" else "")  # pluralise correctly
          )
        ),
        tags$div(class = "panel-body",
          paste0(empty, " of ", n, " stations have zero bikes. ",
                 "Priority restock targets shown in red on the map.")
        )
      )
      return(tagList(main_panel, empty_panel))                             # return both panels
    }

    main_panel                                                             # no empty stations — return single panel
  })


  # ── Fleet fill-rate summary with Yeti progress bar ────────────────────────

  output$operator_station_stats <- renderUI({                              # dash-card: fleet fill rate + progress bar
    fleet <- operator_fleet_summary()
    if (fleet$n_stations == 0) return(NULL)                               # hide card if no GBFS data

    fill_pct <- if (fleet$total_capacity > 0)                             # fleet-wide fill rate as integer %
      as.integer(fleet$total_bikes / fleet$total_capacity * 100) else 0L

    bar_class <- if (fill_pct < 20)  "progress-bar-danger"               # red: critically low
                 else if (fill_pct < 60) "progress-bar-warning"          # amber: moderate
                 else "progress-bar-success"                              # green: healthy

    tags$div(class = "dash-card",
      tags$h5("Fleet Status"),
      tags$p(style = "font-size:12px; color:#555; margin-bottom:6px;",
        tags$strong(scales::comma(fleet$total_bikes)), " bikes available across ",
        tags$strong(fleet$n_stations), " stations"
      ),
      tags$div(class = "progress", style = "margin-bottom:2px; height:16px;",  # Bootstrap 3 progress container
        tags$div(
          class = paste("progress-bar", bar_class),                       # Yeti contextual colour applied here
          role  = "progressbar",
          style = paste0("width:", fill_pct, "%;")                        # width only — label moved outside
        )
      ),
      tags$p(style = "font-size:11px; color:#555; margin-bottom:4px;",
        paste0(fill_pct, "% fleet capacity")                              # label below bar — always readable
      ),
      tags$p(style = "font-size:11px; color:#333; margin:0;",
        scales::comma(fleet$total_docks), " dock spaces free"
      )
    )
  })


  # ── Fleet rebalancing Leaflet map ─────────────────────────────────────────

  output$operator_map <- renderLeaflet({                                   # station heatmap: size = capacity, colour = fill rate
    stations    <- operator_stations()                                     # live stations for selected city
    city_coords <- cities_max_bike() %>%                                   # () — reactive; city centre
      filter(CITY_ASCII == input$operator_city)

    centre_lng <- if (nrow(city_coords) > 0) city_coords$LNG[1] else 0   # fallback to 0,0 if city not in data
    centre_lat <- if (nrow(city_coords) > 0) city_coords$LAT[1] else 20

    base_map <- leaflet() %>%                                              # bare Leaflet map
      addTiles() %>%                                                       # OpenStreetMap tile layer
      setView(lng = centre_lng, lat = centre_lat, zoom = 13)              # centre on selected city, street-level zoom

    if (nrow(stations) == 0) {                                            # no GBFS data for this city (Seoul or failure)
      cd <- operator_city_data()                                          # fall back to forecast markers at city centre
      return(base_map %>%
        addMarkers(
          data           = cd,
          lng            = ~LNG, lat = ~LAT,
          popup          = ~paste0("<b>", CITY_ASCII, "</b><br>",
                                   "Forecast: ", scales::comma(BIKE_PREDICTION),
                                   " bikes at ", FORECASTDATETIME),
          clusterOptions = markerClusterOptions()                         # cluster 8 overlapping forecast slots
        )
      )
    }

    # ── Colour and popup per station from its coming-demand class ──
    stations <- operator_marker_frame(operator_classified(), selected_need())  # filtered, coloured, zero-row safe
    if (nrow(stations) == 0) return(base_map)                              # pick has no stations: keep the city map, the note explains

    base_map %>%
      addCircleMarkers(                                                    # one circle per station
        data        = stations,
        lng         = ~LNG, lat = ~LAT,
        radius      = ~marker_radius,                                     # bigger = higher capacity station
        color       = ~marker_color,                                      # border matches the class
        fillColor   = ~marker_color,
        fillOpacity = 0.75,
        weight      = 1.5,
        popup       = ~popup                                              # prepared above
      )
  })


  # ── 24-hour forecast CSV download ─────────────────────────────────────────

  output$download_forecast <- downloadHandler(                              # C6: timestamped filename + metadata header
    filename = function() {
      build_csv_filename(input$operator_city, Sys.time())                   # helper: UTC-stamped slug
    },
    content = function(file) {
      df <- operator_city_data()                                            # 8 forecast slots for selected city
      src <- if (nrow(df) > 0L                                              # T7 follow-up M1: guard against NA src
              && "data_source" %in% colnames(df)
              && !is.na(df$data_source[1])) {
        df$data_source[1]                                                   # T1 column, non-NA value
      } else {
        "unknown"                                                           # safe default for empty / missing / NA
      }
      w   <- forecast_window()                                              # reactive window strings
      header <- build_csv_header_block(                                     # helper: 4 commented lines
        city        = input$operator_city,
        source      = src,
        fmt_start   = w$fmt_start,
        fmt_end     = w$fmt_end,
        exported_at = Sys.time()
      )
      writeLines(header, con = file)                                        # write 4 header lines first
      suppressWarnings(                                                     # T7 follow-up M2: silence "appending column names" noise
        df %>%                                                              # then append CSV body
          select(CITY_ASCII, FORECASTDATETIME, TEMPERATURE, HUMIDITY,
                 WIND_SPEED, BIKE_PREDICTION, BIKE_PREDICTION_LEVEL) %>%
          write.table(file, sep = ",", row.names = FALSE, quote = FALSE,    # T7 follow-up I1: quote=FALSE for pandas
                      append = TRUE, col.names = TRUE)                      # column header row included for consumers
      )
    }
  )


  # ===========================================================================
  # RIDER TAB (Phase 7E — UC2)
  # Demand score badges, best-time recommendation, natural-language summary,
  # top-station table, live availability map
  # ===========================================================================

  # ── Reactives ────────────────────────────────────────────────────────────

  rider_city_data <- reactive({                                            # forecast rows for selected rider city
    tz <- city_timezone(input$rider_city)                                  # city zone (F1: show local time)
    city_weather_bike_df() %>%                                             # () — reactive; full 6-city 24h frame
      filter(CITY_ASCII == input$rider_city) %>%                          # filter to chosen city
      arrange(FORECASTDATETIME_DT) %>%                                    # ensure chronological order
      mutate(LOCAL_DT   = lubridate::with_tz(FORECASTDATETIME_DT, tz),    # same instant in the city's zone
             TIME_LABEL = format(LOCAL_DT, "%H:%M"))                      # local HH:MM label
  })

  rider_pick <- reactive({                                                 # shared best-time rule (card + timeline)
    best_ride_slot(rider_city_data())                                      # list(best, reasons, all_wet)
  })

  rider_stations <- reactive({                                             # live GBFS stations for selected rider city
    live_stations_df() %>%                                                 # () inside reactive — re-evaluates on new data
      filter(CITY_ASCII == input$rider_city, IS_RENTING == TRUE)          # open stations only
  })


  # ── Map title ─────────────────────────────────────────────────────────────

  output$rider_map_title <- renderUI({                                     # dynamic Rider map header
    tags$div(
      class = "map-title",
      tags$i(class = "glyphicon glyphicon-map-marker", style = "margin-right:7px;"),
      paste0("Live Station Availability — ", input$rider_city)
    )
  })


  # ── Demand score cards — next 3 forecast slots ────────────────────────────

  output$rider_demand_scores <- renderUI({                                 # 3-up grid of Yeti label demand badges
    df <- rider_city_data() %>% head(3L)                                  # first 3 time slots = next 9 hours
    if (nrow(df) == 0) return(tags$p("No forecast data available."))

    cards <- lapply(seq_len(nrow(df)), function(i) {                      # one card per forecast slot
      row       <- df[i, ]                                                 # single-row data frame
      time_lbl  <- row$TIME_LABEL                                         # local time, e.g. "09:00"
      level     <- row$BIKE_PREDICTION_LEVEL                               # "small" / "medium" / "large"

      badge_cls <- switch(level,                                           # map level to Yeti label class
        small  = "label label-success",                                    # green  — low demand
        medium = "label label-warning",                                    # amber  — moderate demand
        large  = "label label-danger",                                     # red    — high demand
        "label label-default"                                              # fallback
      )
      demand_text <- switch(level,
        small  = "Low", medium = "Med", large = "High", "?"               # short text fits inside badge
      )

      tags$div(class = "col-xs-4", style = "padding:4px;",               # Bootstrap 3: 3 equal columns
        tags$div(class = "well well-sm demand-card",                      # Yeti well as card background
          tags$p(class = "demand-time", time_lbl),                        # time slot label
          tags$span(class = paste(badge_cls, "demand-badge"), demand_text),# coloured demand badge
          tags$p(class = "demand-bikes",                                  # predicted count below badge
            scales::comma(row$BIKE_PREDICTION)
          )
        )
      )
    })

    tags$div(class = "row", style = "margin:0;", cards)                   # Bootstrap grid row containing 3 cards
  })


  # ── Best time to ride recommendation ──────────────────────────────────────

  output$rider_best_time <- renderUI({                                     # quiet, dry, waking-hours slot (best_ride_slot)
    df   <- rider_city_data()                                              # the city's slots, local time
    pick <- rider_pick()                                                   # shared rule
    if (nrow(df) == 0 || is.na(pick$best)) return(NULL)                    # nothing to recommend

    best_row  <- df[pick$best, ]                                           # the chosen slot
    best_time <- best_row$TIME_LABEL                                       # local HH:MM
    zone      <- best_row$TZ_ABBR                                          # e.g. "KST"
    is_now    <- pick$best == 1L                                           # soonest slot is the best
    wind_txt  <- wind_word(best_row$WIND_SPEED)                            # "light wind" etc.
    headline  <- if (pick$all_wet) {                                       # rain all day
      paste0("Rain all day. Quietest waking time: ", best_time, " ", zone, ". Take a rain jacket.")
    } else if (is_now) {
      paste0("Now (next 3 hours) — quiet and dry, ", wind_txt, ".")
    } else {
      paste0("Best: around ", best_time, " ", zone, " — quiet and dry, ", wind_txt, ".")
    }
    skipped <- ride_skip_summary(df$TIME_LABEL, pick$reasons)              # "18:00 (rain); 00:00 (night)"

    level     <- best_row$BIKE_PREDICTION_LEVEL
    badge_cls <- switch(level,                                            # Yeti label for the best-slot demand level
      small  = "label label-success",
      medium = "label label-warning",
      large  = "label label-danger",
      "label label-default"
    )
    level_text <- switch(level,
      small = "Low", medium = "Moderate", large = "High", "Unknown"
    )

    tags$div(class = "dash-card",
      tags$h5("Best Time to Ride (Next 24 h)"),
      tags$div(class = "well", style = "padding:12px; margin-bottom:0; background:#f9fbfc;",
        tags$p(style = "margin:0 0 5px;",                                # recommendation with clock icon
          tags$i(class = "glyphicon glyphicon-time",
                 style = "color:#43ac6a; margin-right:6px;"),
          tags$strong(headline)
        ),
        tags$p(style = "font-size:12px; color:#333; margin:0 0 4px;",    # demand level + count
          "Demand: ", tags$span(class = badge_cls, level_text),
          " — ", scales::comma(round(best_row$BIKE_PREDICTION)), " bikes/hr predicted"
        ),
        if (nzchar(skipped))                                              # which slots were ruled out
          tags$p(style = "font-size:11.5px; color:#444; margin:0;", "Skipped: ", skipped)
      )
    )
  })


  # ── Ride planner timeline (right pane) ────────────────────────────────────

  rider_timeline_plot <- reactive({                                       # chart object, shared by the card and its expand window
    df   <- rider_city_data()                                              # local-time slots
    pick <- rider_pick()                                                   # same rule as the card
    req(nrow(df) > 0)                                                      # wait for data
    rain <- if (is.null(df$RAIN_MM_3H)) rep(0, nrow(df)) else df$RAIN_MM_3H  # mm per 3 h
    prob <- if (is.null(df$RAIN_PROB)) rep(0, nrow(df)) else df$RAIN_PROB    # chance of rain 0-1
    rows <- c("Demand (bikes/hr)", "Temperature (°C)", "Rain (mm / 3 h)", "Wind (km/h)")  # facet order
    mark <- ifelse(seq_len(nrow(df)) %in% pick$best, "best",               # ★ slot
                   ifelse(pick$reasons == "", "ok", "skip"))               # greyed when ruled out
    long <- rbind(                                                         # one long frame, one block per row
      data.frame(LOCAL_DT = df$LOCAL_DT, metric = rows[1], value = df$BIKE_PREDICTION,
                 fill = ifelse(mark == "skip", "skip", as.character(df$BIKE_PREDICTION_LEVEL)),
                 label = ifelse(mark == "best", "\u2605 best", pick$reasons)),  # ★ or the skip reason
      data.frame(LOCAL_DT = df$LOCAL_DT, metric = rows[2], value = df$TEMPERATURE, fill = "line",
                 label = paste0(round(df$TEMPERATURE), "°")),
      data.frame(LOCAL_DT = df$LOCAL_DT, metric = rows[3], value = rain, fill = "rain",
                 label = ifelse(prob > 0, paste0(round(100 * prob), "%"), "")),  # chance of rain on the bar
      data.frame(LOCAL_DT = df$LOCAL_DT, metric = rows[4], value = round(df$WIND_SPEED * 3.6), fill = "line",
                 label = round(df$WIND_SPEED * 3.6))                       # m/s → km/h
    )
    long$metric <- factor(long$metric, levels = rows)                      # keep the row order
    bars  <- long[long$metric %in% rows[c(1, 3)], ]                        # demand + rain as bars
    lines <- long[long$metric %in% rows[c(2, 4)], ]                        # temperature + wind as lines
    fills <- c(small = "#43ac6a", medium = "#e99002", large = "#f04124",   # Low / Medium / High
               skip = "#c8ccd0", rain = "#4a90c2", line = "#004e7c")       # ruled out / rain / unused
    ggplot() +
      geom_col(data = bars, aes(x = LOCAL_DT, y = value, fill = fill),
               width = 3 * 3600 * 0.8, show.legend = FALSE) +              # one bar per 3-hour slot
      geom_text(data = bars, aes(x = LOCAL_DT, y = value, label = label),
                vjust = -0.4, size = 2.8, colour = "#333") +               # ★ / reason / rain chance
      geom_line(data = lines, aes(x = LOCAL_DT, y = value), colour = "#004e7c") +
      geom_point(data = lines, aes(x = LOCAL_DT, y = value), colour = "#004e7c", size = 1.5) +
      geom_text(data = lines, aes(x = LOCAL_DT, y = value, label = label),
                vjust = -0.8, size = 2.6, colour = "#333") +               # value labels
      facet_wrap(~metric, ncol = 1, scales = "free_y") +                   # shared local-time x-axis
      scale_fill_manual(values = fills) +
      scale_y_continuous(expand = expansion(mult = c(0.05, 0.35))) +       # room for labels
      scale_x_datetime(date_labels = "%H:%M", breaks = df$LOCAL_DT,
                       timezone = city_timezone(input$rider_city)) +
      labs(x = paste0("Local time (", df$TZ_ABBR[1], ")"), y = NULL,
           subtitle = "\u2605 = best slot · grey = skipped
(night 22:00-06:00, or rain)") +
      theme_minimal() +
      theme(plot.subtitle = element_text(size = 9, colour = "#444"),
            strip.text = element_text(face = "bold", hjust = 0, size = 9),
            axis.text.x = element_text(angle = 30, hjust = 1, size = 8),
            panel.grid.minor = element_blank())
  })

  output$rider_timeline       <- renderPlot(rider_timeline_plot())         # card: ride planner
  output$rider_timeline_modal <- renderPlot(enlarge_plot(rider_timeline_plot()))  # expand window copy, bigger text

  # ── Expand window for the Ride Planner (same look as the other tabs) ──
  observeEvent(input$expand_rider_timeline, {                               # expand icon clicked
    showModal(modalDialog(
      title     = paste0("Ride Planner — Next 24 h — ", input$rider_city),  # card title + city
      tags$div(class = "modal-chart-body",
               plotOutput("rider_timeline_modal", height = "620px")),      # taller than the 520px card
      footer    = modalButton("Close"),                                     # close button
      size      = "l",                                                      # large window
      easyClose = TRUE                                                      # click outside or Esc to close
    ))
  })


  # ── Natural-language availability summary ─────────────────────────────────

  output$rider_summary <- renderUI({                                       # plain-language 3-sentence summary
    df       <- rider_city_data()
    stations <- rider_stations()
    if (nrow(df) == 0) return(NULL)

    first_row  <- df %>% slice(1L)                                        # soonest forecast slot
    city       <- first_row$CITY_ASCII                                    # city name for prose
    level      <- first_row$BIKE_PREDICTION_LEVEL
    now_pred   <- scales::comma(first_row$BIKE_PREDICTION)                # formatted bikes count

    level_class <- switch(level,                                          # Yeti label for inline badge
      small  = "label label-success",
      medium = "label label-warning",
      large  = "label label-danger",
      "label label-default"
    )
    level_word <- switch(level,
      small = "LOW", medium = "MODERATE", large = "HIGH", "UNKNOWN"      # uppercase for badge text
    )

    has_gbfs    <- nrow(stations) > 0                                     # whether live data is available
    total_bikes <- if (has_gbfs) scales::comma(sum(stations$AVAILABLE_BIKES, na.rm = TRUE)) else NULL
    n_stations  <- nrow(stations)

    pick        <- rider_pick()                                           # same rule as the best-time card
    best_time   <- if (is.na(pick$best)) first_row$TIME_LABEL else df$TIME_LABEL[pick$best]  # local HH:MM
    first_time  <- first_row$TIME_LABEL                                   # soonest slot, local

    tags$div(class = "dash-card",
      tags$h5("Availability Summary"),
      tags$div(class = "well",
               style = "padding:12px; margin-bottom:0; font-size:12.5px; line-height:1.65; color:#444;",

        # Line 1: current demand level
        tags$p(style = "margin:0 0 7px;",
          "Demand in ", tags$strong(city), " right now: ",
          tags$span(class = level_class, level_word),
          " (", now_pred, " bikes predicted)."
        ),

        # Line 2: live fleet availability (or absence of data)
        if (has_gbfs)
          tags$p(style = "margin:0 0 7px;",
            tags$strong(total_bikes), " bikes available across ",
            tags$strong(n_stations), " open stations."
          )
        else
          tags$p(style = "margin:0 0 7px; color:#333; font-style:italic;",
            "Live station data is unavailable for this city."
          ),

        # Line 3: best-time hint
        if (best_time != first_time)
          tags$p(style = "margin:0;",
            tags$i(class = "glyphicon glyphicon-thumbs-up",
                   style = "color:#43ac6a; margin-right:4px;"),
            "Best time to ride: ", tags$strong(best_time),
            " — see the ride planner for why."
          )
        else
          tags$p(style = "margin:0;",
            tags$i(class = "glyphicon glyphicon-thumbs-up",
                   style = "color:#43ac6a; margin-right:4px;"),
            "Now is already the best time to ride in the next 24 hours."
          )
      )
    )
  })


  # ── Top-5 stations by available bikes ─────────────────────────────────────

  output$rider_station_table <- renderUI({                                 # Yeti table-striped + label badges
    stations <- rider_stations()

    if (nrow(stations) == 0) {                                            # no GBFS for this city
      return(tags$div(class = "dash-card",
        tags$h5("Live Station Availability"),
        tags$p(style = "font-size:12px; color:#333; margin:0;",
          "No live data available for this city."
        )
      ))
    }

    top <- stations %>%
      arrange(desc(AVAILABLE_BIKES)) %>%                                  # highest-stocked first
      head(5L)                                                             # top 5 — fits sidebar without scrolling

    rows <- lapply(seq_len(nrow(top)), function(i) {                      # one table row per station
      s     <- top[i, ]
      avail <- s$AVAILABLE_BIKES

      status_cls  <- if (avail >= 5) "label label-success"               # green: good supply
                     else if (avail >= 1) "label label-warning"          # amber: low supply
                     else "label label-danger"                           # red: empty
      status_text <- if (avail >= 5) "Good" else if (avail >= 1) "Low" else "Empty"

      name <- s$STATION_NAME                                              # truncate long names for narrow column
      if (nchar(name) > 22) name <- paste0(substr(name, 1L, 20L), "…")

      tags$tr(
        tags$td(name, style = "font-size:11px;"),
        tags$td(avail, style = "font-size:11px; text-align:center;"),
        tags$td(style = "text-align:center;",
          tags$span(class = status_cls, status_text)                     # Yeti label badge
        )
      )
    })

    tags$div(class = "dash-card",
      tags$h5("Top Stations — Live Availability"),
      tags$table(
        class = "table table-striped table-condensed table-hover",        # Yeti Bootstrap 3 table classes
        style = "margin-bottom:0; font-size:12px;",
        tags$thead(
          tags$tr(
            tags$th("Station"),
            tags$th(style = "text-align:center;", "Bikes"),
            tags$th(style = "text-align:center;", "Status")
          )
        ),
        tags$tbody(rows)
      )
    )
  })


  # ── Rider live station availability map ───────────────────────────────────

  output$rider_map <- renderLeaflet({                                     # same colour logic as Live Map (Phase 7B)
    stations    <- rider_stations()
    city_coords <- cities_max_bike() %>% filter(CITY_ASCII == input$rider_city)  # () — reactive

    centre_lng <- if (nrow(city_coords) > 0) city_coords$LNG[1] else 0
    centre_lat <- if (nrow(city_coords) > 0) city_coords$LAT[1] else 20

    base_map <- leaflet() %>%
      addTiles() %>%
      setView(lng = centre_lng, lat = centre_lat, zoom = 14)              # street-level zoom for finding stations

    if (nrow(stations) == 0) {                                            # Seoul / GBFS failure fallback
      cd <- rider_city_data()
      return(base_map %>%
        addMarkers(
          data           = cd,
          lng            = ~LNG, lat = ~LAT,
          popup          = ~paste0("<b>", CITY_ASCII, "</b><br>",
                                   "Forecast: ", scales::comma(BIKE_PREDICTION),
                                   " bikes at ", FORECASTDATETIME),
          clusterOptions = markerClusterOptions()
        )
      )
    }

    # Colour by available bikes: green (>=5), amber (1-4), red (0)
    # Consistent with Live Map palette so riders recognise the scheme
    base_map %>%
      addCircleMarkers(
        data        = stations,
        lng         = ~LNG, lat = ~LAT,
        radius      = 7,                                                  # fixed radius — size = location, not demand
        color       = ~ifelse(AVAILABLE_BIKES >= 5, "#43ac6a",
                       ifelse(AVAILABLE_BIKES >= 1, "#e99002", "#f04124")),
        fillColor   = ~ifelse(AVAILABLE_BIKES >= 5, "#43ac6a",
                       ifelse(AVAILABLE_BIKES >= 1, "#e99002", "#f04124")),
        fillOpacity = 0.85,
        weight      = 1,
        popup = ~paste0(
          "<b style='font-size:13px;'>", STATION_NAME, "</b><br>",
          "<b style='color:",
          ifelse(AVAILABLE_BIKES >= 5, "#43ac6a",
          ifelse(AVAILABLE_BIKES >= 1, "#e99002", "#f04124")),
          ";'>", AVAILABLE_BIKES, " bikes available</b><br>",
          "<span style='color:#666;'>",
          AVAILABLE_DOCKS, " docks free | Capacity: ", CAPACITY, "</span>"
        )
      )
  })


  # ===========================================================================
  # GCP STREAM TAB (Phase 7F)
  # Live station availability from BigQuery (written by the Cloud Run gbfs-poller).
  # Queries bike-demand-ml-system.bike_demand.station_snapshots every 5 minutes.
  # ===========================================================================

  # ── 5-minute auto-refresh timer ──────────────────────────────────────────────
  bq_timer <- reactiveTimer(300000)                        # fire every 300 000 ms (5 minutes)

  # ── Manual refresh trigger ────────────────────────────────────────────────────
  bq_refresh_counter <- reactiveVal(0L)                    # incremented by the Refresh Now button
  observeEvent(input$bq_refresh, {
    bq_refresh_counter(bq_refresh_counter() + 1L)         # bumping the counter invalidates bq_trend/bq_latest
  })

  # ── Last successful refresh timestamp ────────────────────────────────────────
  bq_last_refresh <- reactiveVal(NULL)                     # set to Sys.time() each time a query returns rows

  # ── BQ trend data reactive ────────────────────────────────────────────────────
  # Re-executes on: 5-min timer, manual refresh, or city dropdown change.
  bq_trend <- reactive({
    bq_timer()                                             # auto-refresh dependency
    bq_refresh_counter()                                   # manual refresh dependency
    if (!BQ_AVAILABLE) return(NULL)                        # skip query when not authenticated
    df <- query_city_trend(input$bq_city, hours_back = 2) # last 2 hours for the selected city
    if (!is.null(df)) bq_last_refresh(Sys.time())         # record refresh time when data arrives
    df
  })

  # ── BQ latest snapshot reactive ───────────────────────────────────────────────
  # Returns one row per city: most recent window in the last 24 hours.
  bq_latest <- reactive({
    bq_timer()                                             # auto-refresh dependency
    bq_refresh_counter()                                   # manual refresh dependency
    if (!BQ_AVAILABLE) return(NULL)
    query_latest_snapshot()
  })

  # ── Feed health reactive (2026-12-03) ─────────────────────────────────────────
  # LIVE / DELAYED / STOPPED from the newest window; NULL when not configured.
  bq_health <- reactive({
    bq_timer()                                             # auto-refresh dependency
    bq_refresh_counter()                                   # manual refresh dependency
    if (!BQ_AVAILABLE) return(NULL)                        # header shows NOT CONFIGURED
    latest   <- bq_latest()                                # newest window per city in 24 h
    fallback <- if (is.null(latest) || nrow(latest) == 0) NA else max(latest$latest_window)  # age when 2 h is empty
    feed_health(query_feed_windows(2), now = Sys.time(), newest_fallback = fallback)
  })

  output$bq_status_badge <- renderUI({                     # header badge follows the feed status
    status <- if (!BQ_AVAILABLE) "NOT CONFIGURED" else {
      h <- bq_health(); if (is.null(h)) "STOPPED" else h$status
    }
    tags$div(class = "map-badge",
             style = paste0("background:", feed_status_colour(status), "; color:#fff;"),
             paste0("BigQuery \u2022 ", status))          # e.g. "BigQuery • LIVE"
  })

  output$bq_feed_health <- renderUI({                      # right pane: is the feed healthy?
    if (!BQ_AVAILABLE) {
      return(tags$p(style = "font-size:12px;", "Not configured on this machine (no BigQuery credentials)."))
    }
    h <- bq_health()                                       # list from feed_health()
    req(h)
    colour <- feed_status_colour(h$status)                 # status colour
    why <- switch(h$status,                                # plain meaning of each status
      LIVE    = "New data within the last 15 minutes.",
      DELAYED = "Newest data is 15-60 minutes old.",
      STOPPED = "No new data for over an hour (the daily cost check alerts on this).")
    newest_txt <- if (is.na(h$newest)) "none in the last 24 h" else
      paste0(format(h$newest, "%d %b %H:%M", tz = "UTC"), " UTC (", h$minutes_old, " min ago)")
    city_rows <- lapply(seq_len(nrow(h$cities)), function(i) {   # stations per city vs usual
      r <- h$cities[i, ]
      tags$tr(tags$td(unname(BQ_CITY_SLUG_TO_NAME[r$city])),
              tags$td(r$latest_n), tags$td(round(r$usual_n)),
              tags$td(if (r$dropped) tags$span(style = "color:#f04124;", "\u26a0 below 80%") else "OK"))
    })
    tagList(
      tags$p(style = "margin:0 0 6px;",
             tags$span(style = paste0("background:", colour, "; color:#fff; padding:2px 8px; border-radius:3px; font-weight:bold;"),
                       h$status), " ", tags$span(style = "font-size:12px;", why)),
      tags$p(style = "font-size:12px; margin:0 0 2px;", tags$b("Newest window: "), newest_txt),
      tags$p(style = "font-size:12px; margin:0 0 8px;", tags$b("Windows received (last 2 h): "),
             h$windows_received, " of 24"),
      if (length(city_rows) > 0)
        tags$table(class = "summary-table",
          tags$thead(tags$tr(tags$th("City"), tags$th("Stations now"), tags$th("Usual (2 h)"), tags$th(""))),
          tags$tbody(city_rows))
    )
  })

  # ── Connection status panel ────────────────────────────────────────────────────
  output$bq_status_panel <- renderUI({
    if (!BQ_AVAILABLE) {                                   # auth failed or bigrquery not installed
      return(tags$div(
        class = "panel panel-warning", style = "margin-bottom:0;",
        tags$div(class = "panel-heading",
          tags$h3(class = "panel-title",
            tags$i(class = "glyphicon glyphicon-warning-sign", style = "margin-right:6px;"),
            "GCP Not Configured"
          )
        ),
        tags$div(class = "panel-body",
          tags$p(style = "margin:0 0 8px; font-size:12px;",
            "To enable live BigQuery data:"
          ),
          tags$ol(style = "font-size:12px; padding-left:18px; margin:0;",
            tags$li(tags$code("renv::install('bigrquery')"), " then ",
                    tags$code("renv::snapshot()")),       # Step 1: install the package
            tags$li("Export a service account key for GCP project ",
                    tags$code("bike-demand-ml-system")),  # Step 2: create credentials
            tags$li("Set env var ",
                    tags$code("GOOGLE_APPLICATION_CREDENTIALS"),
                    " to the JSON file path")             # Step 3: configure the env var
          )
        )
      ))
    }
    latest      <- bq_latest()                            # current latest-snapshot data
    n_cities    <- if (is.null(latest)) 0L else nrow(latest)  # count cities with recent data
    last_ref    <- bq_last_refresh()                      # time of most recent successful query

    tags$div(
      class = "panel panel-success", style = "margin-bottom:0;",
      tags$div(class = "panel-heading",
        tags$h3(class = "panel-title",
          tags$i(class = "glyphicon glyphicon-ok-circle", style = "margin-right:6px;"),
          "BigQuery Connected"
        )
      ),
      tags$div(class = "panel-body",
        tags$p(style = "margin:0; font-size:12px;",
          tags$strong(n_cities), " cities with recent data  •  5-min windows"
        ),
        if (!is.null(last_ref))                           # show refresh time once a query has run
          tags$p(style = "font-size:11px; color:#333; margin:4px 0 0;",
            "Last refresh: ", format(last_ref, "%H:%M:%S UTC", tz = "UTC")  # convert, not just label
          )
      )
    )
  })

  # ── Latest snapshot stat cards ─────────────────────────────────────────────────
  output$bq_city_stats <- renderUI({
    latest <- bq_latest()

    if (is.null(latest)) {                                 # no data in last 24 hours
      if (!BQ_AVAILABLE) return(NULL)                      # hide — the status panel already explains why
      return(tags$div(class = "dash-card",
        tags$h5("Pipeline Status"),
        tags$p(style = "font-size:12px; color:#333; margin:0;",
          tags$i(class = "glyphicon glyphicon-time",
                 style = "margin-right:5px; color:#e99002;"),
          "No data in last 24 hours. Is the pipeline running?"
        )
      ))
    }

    rows <- lapply(seq_len(nrow(latest)), function(i) {   # one display row per city with data
      r       <- latest[i, ]
      age_min <- as.numeric(difftime(Sys.time(), r$latest_window, units = "mins"))  # minutes old
      age_txt <- if (age_min < 60)                         # format age as "Xm ago" or "X.Xh ago"
        paste0(round(age_min), "m ago")
      else
        paste0(round(age_min / 60, 1), "h ago")

      tags$div(
        style = paste0(
          "display:flex; justify-content:space-between; align-items:center;",
          "padding:6px 0; border-bottom:1px solid #f0f4f8; font-size:12px;"
        ),
        tags$span(style = "font-weight:600; color:#004e7c;", r$city_name),  # city name (left)
        tags$span(                                          # avg bikes + age (right)
          tags$strong(scales::comma(r$avg_bikes)), " avg  ",
          tags$span(style = "color:#333;", age_txt)
        )
      )
    })

    tags$div(class = "dash-card",
      tags$h5("Latest Snapshot — All Cities"),
      rows
    )
  })

  # ── BQ trend time-series chart builder ────────────────────────────────────────
  # One ggplot per call: avg line + min/max ribbon + per-window point labels.
  build_bq_trend_chart <- function(df, city_name) {
    ggplot(df, aes(x = window_start)) +
      geom_ribbon(                                         # shaded band = min/max bike range across stations
        aes(ymin = min_bikes, ymax = max_bikes),
        fill  = "#e8f4fb",
        alpha = 0.55
      ) +
      geom_line(                                           # solid line = avg bikes per station per window
        aes(y = avg_bikes),
        color     = "#008cba",
        linewidth = 1.1
      ) +
      geom_point(                                          # dot per window for visual inspection
        aes(y = avg_bikes),
        color = "#004e7c",
        size  = 2.5
      ) +
      geom_text(                                           # numeric labels above each point
        aes(y = avg_bikes, label = round(avg_bikes, 0)),
        vjust = -0.8,
        size  = 3,
        color = "#333"
      ) +
      labs(
        title    = paste("Live Station Feed —", city_name),
        subtitle = paste0(
          "5-minute windows  •  avg bikes / station (ribbon = min/max)  •  ",
          nrow(df), " windows"
        ),
        x = "Window Start (UTC)",
        y = "Bikes Available (avg per station)"
      ) +
      scale_x_datetime(date_labels = "%H:%M", date_breaks = "15 min") +
      theme_minimal() +
      theme(
        plot.title       = element_text(face = "bold", size = 12, color = "#004e7c"),
        plot.subtitle    = element_text(size = 9, color = "#444"),
        axis.title       = element_text(size = 9),
        axis.text.x      = element_text(angle = 30, hjust = 1, size = 8),
        panel.grid.minor = element_blank()
      )
  }

  # ── GCP Stream chart output ────────────────────────────────────────────────────
  output$bq_stream_chart <- renderPlot({
    df <- bq_trend()                                       # current BQ trend data for selected city

    if (!BQ_AVAILABLE) return(NULL)                        # empty plot when not configured

    if (is.null(df) || nrow(df) == 0) {                   # no data for city in last 2 hours
      ggplot() +
        annotate(                                          # centre-aligned message on blank canvas
          "text",
          x     = 0.5, y = 0.5,
          label = paste0(
            input$bq_city, " has no data in the last 2 hours.\n",
            "The GBFS poller may not currently be publishing this city."
          ),
          size  = 4.5, color = "#888",
          hjust = 0.5,  vjust = 0.5
        ) +
        xlim(0, 1) + ylim(0, 1) +
        theme_void() +
        labs(
          title    = paste("Live Station Feed —", input$bq_city),
          subtitle = "No data in last 2 hours"
        ) +
        theme(
          plot.title    = element_text(face = "bold", size = 12, color = "#004e7c"),
          plot.subtitle = element_text(size = 9, color = "#444")
        )
    } else {
      build_bq_trend_chart(df, input$bq_city)             # full trend chart when data is present
    }
  })

  # ── Last refresh text (shown below Refresh Now button) ────────────────────────
  output$bq_refresh_text <- renderUI({
    if (!BQ_AVAILABLE) return(NULL)
    tags$p(
      style = "font-size:10px; color:#333; margin:4px 0 0; font-style:italic;",
      "Auto-refreshes every 5 minutes."
    )
  })

})  # end shinyServer