# tests/testthat/test-demand-filter.R
# Tests for the Low / Medium / High demand selector helpers.
# Bug (2026-11-27): the All-cities map took each city's level at its own peak
# hour, which is always that city's top third, so every city was "large" and
# the buttons had nothing to filter; in single-city view they did nothing.
# New behaviour (owner, 2026-11-27): pick ONE level; the map shows where and
# when demand is at that level over the next 24 hours. Click again to clear.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# ── current_slot_level() ──────────────────────────────────────────────────────

test_that("current_slot_level returns the level of the earliest forecast slot, not the peak", {
  times  <- as.POSIXct("2026-11-27 00:00", tz = "UTC") + 3600 * 3 * 0:7   # eight 3-hour slots
  levels <- c("small", "small", "medium", "large", "large", "medium", "small", "medium")  # per-slot levels
  expect_equal(current_slot_level(levels, times), "small")                # first slot is "small" although the peak is "large"
})

test_that("current_slot_level uses time order, not row order", {
  times  <- as.POSIXct("2026-11-27 06:00", tz = "UTC") - 3600 * 3 * 0:2   # rows arrive newest first
  levels <- c("large", "medium", "small")                                  # earliest slot is the last row
  expect_equal(current_slot_level(levels, times), "small")                # picks the earliest time
})

# ── next_selected_level() ─────────────────────────────────────────────────────

test_that("clicking a level selects it", {
  expect_equal(next_selected_level(NULL, "small"), "small")               # nothing selected → Low selected
})

test_that("clicking another level switches to it", {
  expect_equal(next_selected_level("small", "large"), "large")            # Low selected → High selected
})

test_that("clicking the selected level again clears the selection", {
  expect_null(next_selected_level("medium", "medium"))                    # Medium twice → show everything
})

# ── level_slots_popup() ───────────────────────────────────────────────────────

test_that("level_slots_popup lists only the times and predictions it is given, in time order", {
  times <- as.POSIXct(c("2026-11-27 06:00", "2026-11-27 03:00"), tz = "UTC")  # unsorted on purpose
  html  <- level_slots_popup("Seoul", "small", times, c(620.4, 410.2))     # two Low slots
  expect_match(html, "Seoul")                                              # city name shown
  expect_match(html, "Low demand")                                         # level named in plain words
  expect_lt(regexpr("03:00", html), regexpr("06:00", html))                # earliest slot listed first
  expect_match(html, "410 bikes/hr")                                       # rounded prediction shown
})

test_that("level_slots_popup shows times in the city's local zone when tz is given", {
  t <- as.POSIXct("2026-11-27 03:00", tz = "UTC")                          # 03:00 UTC
  html <- level_slots_popup("Seoul", "large", t, 5000, tz = "Asia/Seoul")  # Seoul popup
  expect_match(html, "12:00 KST", fixed = TRUE)                            # 03:00 UTC = 12:00 KST
})

test_that("level_slots_popup does not pad short numbers", {
  times <- as.POSIXct(c("2026-11-27 00:00", "2026-11-27 03:00"), tz = "UTC")  # two slots
  html  <- level_slots_popup("Paris", "small", times, c(36, 9))            # one- and two-digit predictions
  expect_match(html, "~9 bikes/hr", fixed = TRUE)                          # no space between ~ and 9
})

test_that("level_slots_popup names each level in plain words", {
  t <- as.POSIXct("2026-11-27 03:00", tz = "UTC")                          # one slot
  expect_match(level_slots_popup("Paris", "medium", t, 30), "Medium demand")  # medium → Medium
  expect_match(level_slots_popup("Paris", "large",  t, 30), "High demand")    # large → High
})
