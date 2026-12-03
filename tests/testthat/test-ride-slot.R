# tests/testthat/test-ride-slot.R
# Rider tab (2026-12-03): one shared rule picks the best time to ride in the
# next 24 h. Waking hours only (local 06:00-22:00), skip wet slots (more than
# 0.2 mm of rain in the 3 hours, or a 50%+ chance of rain), then take the
# quietest slot, with lighter wind breaking ties. The sidebar card and the
# ride-planner timeline both use it, so they can never disagree.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# ── Fixture: 8 three-hour slots starting at local midnight ───────────────────
slots <- function(pred, rain = rep(0, 8), prob = rep(0, 8), wind = rep(3, 8)) {
  data.frame(HOURS = seq(0L, 21L, by = 3L),                                # 00:00, 03:00 … 21:00 local
             BIKE_PREDICTION = pred,                                       # predicted bikes/hr
             RAIN_MM_3H = rain, RAIN_PROB = prob,                          # rain amount and chance
             WIND_SPEED = wind,                                            # m/s
             stringsAsFactors = FALSE)
}

# ── best_ride_slot() ─────────────────────────────────────────────────────────

test_that("picks the quietest dry waking slot, never a night slot", {
  df <- slots(pred = c(10, 5, 400, 300, 200, 350, 500, 450))               # night slots are quietest
  r  <- best_ride_slot(df)
  expect_equal(r$best, 5L)                                                 # 12:00 (200) beats the 00:00/03:00 lows
  expect_false(r$all_wet)                                                  # a dry option existed
  expect_equal(r$reasons[1:2], c("night", "night"))                        # 00:00 and 03:00 skipped as night
  expect_equal(r$reasons[5], "")                                           # the chosen slot has no reason
})

test_that("skips wet slots by amount or by chance of rain", {
  df <- slots(pred = c(10, 5, 100, 150, 120, 300, 500, 450),
              rain = c(0, 0, 1.0, 0, 0, 0, 0, 0),                          # 06:00 rains 1 mm
              prob = c(0, 0, 0, 0, 0.6, 0, 0, 0))                          # 12:00 has a 60% chance
  r  <- best_ride_slot(df)
  expect_equal(r$best, 4L)                                                 # 09:00 (150) is the quietest dry one
  expect_equal(r$reasons[c(3, 5)], c("rain", "rain"))                      # both wet slots flagged
})

test_that("light rain under 0.2 mm with a low chance still counts as dry", {
  df <- slots(pred = c(10, 5, 100, 150, 120, 300, 500, 450),
              rain = c(0, 0, 0.1, 0, 0, 0, 0, 0), prob = c(0, 0, 0.3, 0, 0, 0, 0, 0))
  expect_equal(best_ride_slot(df)$best, 3L)                                # 06:00 (100) is fine
})

test_that("lighter wind breaks a tie in demand", {
  df <- slots(pred = c(10, 5, 100, 100, 300, 300, 500, 450),
              wind = c(3, 3, 7, 2, 3, 3, 3, 3))                            # 06:00 windy, 09:00 calm
  expect_equal(best_ride_slot(df)$best, 4L)                                # calm 09:00 wins the tie
})

test_that("all waking slots wet → quietest waking slot, flagged all_wet", {
  df <- slots(pred = c(10, 5, 100, 150, 120, 300, 500, 450),
              rain = c(0, 0, 2, 2, 2, 2, 2, 2))                            # rain all day
  r  <- best_ride_slot(df)
  expect_true(r$all_wet)                                                   # caller says "take a rain jacket"
  expect_equal(r$best, 3L)                                                 # 06:00 is the quietest waking slot
})

test_that("no waking slots at all → quietest overall (guard)", {
  df <- data.frame(HOURS = c(0L, 3L, 23L), BIKE_PREDICTION = c(50, 20, 40),
                   RAIN_MM_3H = 0, RAIN_PROB = 0, WIND_SPEED = 3)
  expect_equal(best_ride_slot(df)$best, 2L)                                # 03:00, the quietest
})

test_that("missing rain columns are treated as dry", {
  df <- slots(pred = c(10, 5, 100, 150, 120, 300, 500, 450))
  df$RAIN_MM_3H <- NULL; df$RAIN_PROB <- NULL                              # older data frames had no rain
  expect_equal(best_ride_slot(df)$best, 3L)                                # 06:00 still chosen
})

test_that("an empty frame returns NA without an error", {
  r <- best_ride_slot(slots(pred = numeric(8))[0, ])
  expect_true(is.na(r$best))                                               # nothing to pick
})

# ── ride_skip_summary() and wind_word() ──────────────────────────────────────

test_that("skip summary groups times by reason", {
  txt <- ride_skip_summary(c("00:00", "03:00", "06:00", "18:00"), c("night", "night", "", "rain"))
  expect_equal(txt, "18:00 (rain); 00:00, 03:00 (night)")                  # rain first, then night
  expect_equal(ride_skip_summary(c("06:00"), c("")), "")                   # nothing skipped → empty
})

test_that("wind is described in plain words", {
  expect_equal(wind_word(2), "light wind")                                 # under 4 m/s
  expect_equal(wind_word(6), "moderate wind")                              # 4-8 m/s
  expect_equal(wind_word(10), "strong wind")                               # 8 m/s and above
})
