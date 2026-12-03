# tests/testthat/test-demand-filter.R
# Tests for the current-demand-level helper and the one-pick button selector.
# Bug (2026-11-27): the All-cities map took each city's level at its own peak
# hour, which is always that city's top third, so every city was "large" and
# the buttons had nothing to filter; in single-city view they did nothing.
# The one-pick / click-again-clears selector is now reused by the Live Map
# availability buttons (Few bikes / Some / Plenty); the level popup was retired.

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
