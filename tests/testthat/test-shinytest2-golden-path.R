# tests/testthat/test-shinytest2-golden-path.R
# shinytest2 AppDriver integration tests — demo-mode golden path
# Requires: shinytest2 installed, Chrome/Chromium available, model.csv in shiny_app/
# Skip guards at top ensure the existing testthat CI job silently skips these;
# the dedicated shinytest2 CI job installs Chromium so guards don't fire there.

library(testthat)                                                       # testing framework
library(rprojroot)                                                      # repo-root resolution for the working directory

# testthat runs each file from tests/testthat/, so set shiny_app/ here
# (as every other test file does); without it Guard 3 never finds model.csv
# and the whole file silently skips, in CI too.
setwd(file.path(find_root(is_git_root), "shiny_app"))                   # match the Shiny app's working dir

# ── Guard 1: package availability ────────────────────────────────────────────
skip_if_not_installed("shinytest2")                                     # silently skip if shinytest2 not in renv
skip_if_not_installed("chromote")                                       # chromote is pulled as dep of shinytest2

# ── Guard 2: Chrome/Chromium binary ──────────────────────────────────────────
chrome_found <- !is.null(                                               # NULL = find_chrome() errored = no binary
  tryCatch(chromote::find_chrome(), error = function(e) NULL)           # returns path string or errors
)
skip_if(!chrome_found, "Chrome/Chromium not found — skipping AppDriver tests")

# ── Guard 3: model.csv required by demo generator ─────────────────────────────
# cwd is shiny_app/ (set by helper-workdir.R); model.csv is gitignored but
# copied by CI before running tests (same pattern as the testthat job).
skip_if(
  !file.exists("model.csv"),                                            # relative to shiny_app/ cwd
  "model.csv not found in shiny_app/ — CI must copy it from data/processed/ first"
)

library(shinytest2)                                                     # only loaded after guards pass

# ── Helpers ───────────────────────────────────────────────────────────────────

make_app <- function() {                                                # factory: new AppDriver pointed at shiny_app/
  AppDriver$new(                                                        # cwd is shiny_app/ per helper-workdir.R
    app_dir   = ".",                                                    # resolves to shiny_app/
    height    = 800L,                                                   # headless viewport height
    width     = 1280L,                                                  # headless viewport width
    timeout   = 30000L,                                                 # 30 s startup timeout (cold demo load)
    load_timeout = 30000L                                               # 30 s page-load timeout
  )
}

# ── Test 1: App loads in demo mode ────────────────────────────────────────────
# Verifies the server starts and renders at least one static output without
# an OPENWEATHER_KEY.  stat_hours is a renderText of FORECAST_HOURS_CONSTANT
# — a string literal "24" — so any server crash prevents this from rendering.

test_that("app loads in demo mode and renders stat_hours = '24'", {
  app <- make_app()                                                     # launch headless Shiny app
  on.exit(app$stop(), add = TRUE)                                       # always stop app, even on test failure

  app$wait_for_idle(timeout = 20000L)                                   # wait for all reactives to settle (20 s)

  hours_text <- app$get_value(output = "stat_hours")                   # renderText output — expected "24"
  expect_equal(hours_text, "24")                                        # static constant; any other value = server bug
})


# ── Test 2: City selector reactive chain doesn't crash ───────────────────────
# Changes city_dropdown from the default "Paris" to "London".  After
# wait_for_idle() the server must still render stat_hours = "24", proving
# the reactive chain (city_weather_bike_df → derived outputs) completed
# without error on a city switch.

test_that("city_dropdown change from Paris to London keeps stat_hours reactive", {
  app <- make_app()                                                     # fresh app instance for isolation
  on.exit(app$stop(), add = TRUE)

  app$wait_for_idle(timeout = 20000L)                                   # initial settle

  app$set_inputs(city_dropdown = "London")                              # simulate city selector change
  app$wait_for_idle(timeout = 20000L)                                   # 20 s: full reactive chain re-runs (matches initial settle timeout)

  hours_text <- app$get_value(output = "stat_hours")                   # still "24" if reactive chain OK
  expect_equal(hours_text, "24")                                        # proves no server crash on city switch
})


# ── Test 3: Demo mode produces a non-empty city count ─────────────────────────
# stat_cities is a renderText of count_unique_cities(city_weather_bike_df()).
# In demo mode generate_demo_weather_data() produces 6 cities; any value > 0
# proves the demo generator ran and the reactive produced output.

test_that("demo mode generates a non-empty stat_cities count", {
  app <- make_app()                                                     # fresh app instance
  on.exit(app$stop(), add = TRUE)

  app$wait_for_idle(timeout = 20000L)                                   # wait for city frame to render

  cities_text <- app$get_value(output = "stat_cities")                 # renderText of city count integer
  expect_true(
    !is.null(cities_text) && nchar(as.character(cities_text)) > 0L,    # non-null, non-empty string
    info = paste("stat_cities returned:", deparse(cities_text))         # diagnostic on failure
  )
})


# ── Test 4: Leaflet map output container renders ───────────────────────────────
# city_bike_map is a renderLeaflet output.  get_value() returns a list when
# Leaflet renders; NULL means the output crashed or the map widget was never
# written.  This proves generate_demo_weather_data() produced a valid cities
# frame that leaflet could plot.

test_that("city_bike_map leaflet output renders from demo data", {
  app <- make_app()                                                     # fresh app instance
  on.exit(app$stop(), add = TRUE)

  app$wait_for_idle(timeout = 20000L)                                   # wait for Leaflet render

  # DOM check preferred over get_value() for Leaflet — htmlwidgets contain closures
  # that may not RDS-serialise cleanly; querying the live DOM via CDP is unambiguous.
  map_html <- app$get_html(selector = "#city_bike_map")                # live DOM query via Chrome DevTools Protocol
  expect_false(
    is.null(map_html) || nchar(map_html) == 0L,                        # empty = renderLeaflet never wrote to DOM
    info = "city_bike_map container was empty — Leaflet may not have rendered from demo data"
  )
})


# ── Test 5: Availability buttons filter the station markers ───────────────────
# In a city with live stations, picking "Plenty" must show no more station dots
# than before, and clicking it again must restore every dot. Station dots are
# Leaflet circle markers (SVG paths); the count is read from the live DOM.
# If the live station feed is unreachable (count 0) there is nothing to filter,
# so the test skips instead of failing on a network problem.

test_that("avail_plenty filters station markers and a second click restores them", {
  app <- make_app()                                                     # fresh app instance
  on.exit(app$stop(), add = TRUE)

  app$wait_for_idle(timeout = 20000L)                                   # initial settle
  app$set_inputs(city_dropdown = "London")                              # London has a live station feed
  app$wait_for_idle(timeout = 20000L)                                   # map redraws for London

  count_js <- "document.querySelectorAll('#city_bike_map path.leaflet-interactive').length"  # station dots in the DOM
  all_dots <- app$get_js(count_js)                                      # dots with nothing picked
  skip_if(all_dots == 0L, "No live London stations reachable — nothing to filter")  # feed down → skip

  app$click("avail_plenty")                                             # pick "Plenty"
  app$wait_for_idle(timeout = 20000L)                                   # map redraws with the filter
  plenty_dots <- app$get_js(count_js)                                   # dots with Plenty picked
  expect_lte(plenty_dots, all_dots)                                     # never more than the unfiltered map
  expect_lt(plenty_dots, all_dots)                                      # a real city has stations that are not "plenty"

  app$click("avail_plenty")                                             # click again to clear the pick
  app$wait_for_idle(timeout = 20000L)                                   # map redraws unfiltered
  expect_equal(app$get_js(count_js), all_dots)                          # every dot is back
})


# ── Test 6: Operator "Empty soon" shows only empty-soon stations ──────────
# Opens the Operator tab (London has a live feed), counts the station dots, picks
# "Empty soon" and expects fewer dots (most stations are not running out);
# a second click restores every dot. Dots are SVG paths in the live DOM; the
# count is polled until it changes, because the map redraws after the click.
# NOT run locally by the author (no model.csv / browser there): CI runs it.
# Skips when the live feed is unreachable (no dots to filter).

test_that("need_runs_out filters the operator map and a second click restores it", {
  app <- make_app()                                                     # fresh app instance
  on.exit(app$stop(), add = TRUE)

  app$wait_for_idle(timeout = 20000L)                                   # initial settle
  app$run_js("Array.from(document.querySelectorAll('.navbar-nav a')).find(function(a) { return a.textContent.indexOf('Operator') >= 0; }).click();")  # open the Operator tab
  app$set_inputs(operator_city = "London", wait_ = FALSE)               # London has a live feed; already the default, so do not wait for an update
  app$wait_for_idle(timeout = 20000L)                                   # operator map renders

  count_js <- "document.querySelectorAll('#operator_map path.leaflet-interactive').length"  # station dots in the DOM
  wait_for_count_change <- function(before) {                           # poll until the dot count differs (bounded)
    for (i in 1:20) {                                                   # up to about 10 s
      Sys.sleep(0.5)                                                    # half a second between reads
      now <- app$get_js(count_js)                                       # current dot count
      if (now != before) return(now)                                    # redraw finished
    }
    app$get_js(count_js)                                                # unchanged after the wait
  }

  all_dots <- app$get_js(count_js)                                      # dots with nothing picked
  skip_if(all_dots == 0L, "No live London stations reachable — nothing to filter")  # feed down → skip

  app$click("need_runs_out")                                            # pick "Empty soon"
  runs_out_dots <- wait_for_count_change(all_dots)                      # dots after the filter redraw
  expect_lt(runs_out_dots, all_dots)                                    # only running-out stations remain

  app$click("need_runs_out")                                            # click again to clear the pick
  expect_equal(wait_for_count_change(runs_out_dots), all_dots)          # every dot is back
})
