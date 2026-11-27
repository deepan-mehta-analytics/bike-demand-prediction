# tests/testthat/test-local-time-rain.R
# F1 (2026-11-27): the ML models were trained on each city's LOCAL wall-clock
# time, but the app derived HOUR / SEASON / DATE from the UTC forecast stamp, so
# rush hours were forecast at the wrong time everywhere except London in winter.
# F2 (2026-11-27): rain was never parsed and RAINFALL was always sent as 0.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

suppressMessages(source("model_prediction.R"))                             # module under test

# ── city_timezone() ───────────────────────────────────────────────────────────

test_that("every app city has its IANA time zone and unknown cities fall back to UTC", {
  expect_equal(city_timezone("Seoul"), "Asia/Seoul")                       # Korea
  expect_equal(city_timezone("Washington DC"), "America/New_York")         # same zone as New York
  expect_equal(city_timezone("Atlantis"), "UTC")                           # unknown → safe default
})

# ── local_time_parts() ────────────────────────────────────────────────────────

test_that("09:00 UTC is the 18:00 evening rush in Seoul", {
  p <- local_time_parts(as.POSIXct("2026-11-27 09:00:00", tz = "UTC"), "Seoul")
  expect_equal(p$hour, 18L)                                                # local hour sent to the model
  expect_equal(p$local_string, "2026-11-27 18:00:00")                      # local stamp for DATE + display
  expect_equal(p$tz_abbr, "KST")                                           # label for chart axes
})

test_that("summer time is applied (New York in July is UTC-4)", {
  p <- local_time_parts(as.POSIXct("2026-07-01 12:00:00", tz = "UTC"), "New York")
  expect_equal(p$hour, 8L)                                                 # 12:00 UTC = 08:00 EDT
  expect_equal(p$tz_abbr, "EDT")                                           # daylight-saving label
})

test_that("the local date can differ from the UTC date", {
  p <- local_time_parts(as.POSIXct("2026-11-27 23:00:00", tz = "UTC"), "Seoul")
  expect_equal(p$local_string, "2026-11-28 08:00:00")                      # already the next morning in Seoul
  expect_equal(p$month, 11L)                                               # month from the local date
})

# ── season_from_month() ──────────────────────────────────────────────────────

test_that("months map to the app's season labels", {
  expect_equal(season_from_month(c(1L, 4L, 7L, 10L, 12L)),
               c("WINTER", "SPRING", "SUMMER", "AUTUMN", "WINTER"))      # one per quarter + December
})

# ── Demo data uses local time too ─────────────────────────────────────────────

test_that("demo data's HOURS is each city's local hour, not UTC", {
  demo <- generate_demo_weather_data()                                     # synthetic 6 cities x 8 slots
  seoul <- demo[demo$CITY_ASCII == "Seoul", ]                              # one city
  utc <- as.POSIXct(seoul$FORECASTDATETIME, tz = "UTC")                    # canonical UTC instants
  expect_equal(seoul$HOURS, as.integer(format(utc, "%H", tz = "Asia/Seoul")))  # local hour
  expect_true(all(c("LOCAL_DATETIME", "TZ_ABBR") %in% names(demo)))        # display columns present
})

# ── Rain parsing (F2) ─────────────────────────────────────────────────────────

test_that("rain_from_slot reads the 3-hour rain volume and probability, defaulting to 0", {
  wet <- list(rain = list(`3h` = 2.4), pop = 0.8)                          # OpenWeather slot with rain
  dry <- list(pop = 0.1)                                                   # no rain block at all
  expect_equal(rain_from_slot(wet), list(mm_3h = 2.4, prob = 0.8))         # values read
  expect_equal(rain_from_slot(dry), list(mm_3h = 0, prob = 0.1))           # missing rain → 0 mm
  expect_equal(rain_from_slot(list()), list(mm_3h = 0, prob = 0))          # nothing → zeros
})

test_that("demo data carries rain columns", {
  demo <- generate_demo_weather_data()                                     # synthetic data
  expect_true(all(c("RAIN_MM_3H", "RAIN_PROB") %in% names(demo)))          # columns present
  expect_true(all(demo$RAIN_MM_3H >= 0) && all(demo$RAIN_PROB >= 0 & demo$RAIN_PROB <= 1))  # valid ranges
})
