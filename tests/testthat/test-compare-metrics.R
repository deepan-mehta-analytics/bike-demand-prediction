# tests/testthat/test-compare-metrics.R
# Live Map right-pane helpers (2026-11-27): % of each city's own peak (so Paris's
# per-station scale no longer distorts the comparison) and the "What drives
# demand" chart's data (plain labels, city keys, top-N selection).

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# ── pct_of_peak() ─────────────────────────────────────────────────────────────

test_that("pct_of_peak gives demand now as a whole-number percent of the 24 h peak", {
  expect_equal(pct_of_peak(c(50, 140, 9400), c(200, 140, 9400)), c(25, 100, 100))  # scale-free
  expect_equal(pct_of_peak(0, 0), 0)                                       # no demand at all → 0, not NaN
  x <- c(128, 951, 552, 0)                                                 # one city's slots (Operator chart)
  expect_equal(pct_of_peak(x, max(x)), c(13, 100, 58, 0))                  # one peak for every slot → one % per slot
  expect_equal(pct_of_peak(c(0, 0), 0), c(0, 0))                           # all-zero day → zeros, one per slot
})

# ── feature_label() / city_feature_key() ─────────────────────────────────────

test_that("model feature names become plain words", {
  expect_equal(feature_label(c("HOUR", "RAINFALL", "dayofweek", "SEASONS", "year")),
               c("Hour of day", "Rain", "Day of week", "Season", "Year (long-term trend)"))
  expect_equal(feature_label("SOMETHING_NEW"), "SOMETHING_NEW")            # unknown names pass through
})

test_that("app city names map to the ML repo's city keys", {
  expect_equal(city_feature_key(c("Seoul", "New York", "Washington DC", "Paris")),
               c("seoul", "nyc", "dc", "paris"))                           # ML artifact folder names
})

# ── top_features() ───────────────────────────────────────────────────────────

test_that("top_features returns a city's n highest factors with plain labels, as percents", {
  fi <- data.frame(city = c("seoul", "seoul", "seoul", "paris"),
                   feature = c("HOUR", "TEMPERATURE", "RAINFALL", "HOUR"),
                   importance = c(0.48, 0.16, 0.10, 0.72))                 # tiny importance table
  top <- top_features(fi, "Seoul", n = 2)                                  # Seoul's top 2
  expect_equal(top$label, c("Hour of day", "Temperature"))                 # highest first, plain words
  expect_equal(top$percent, c(48, 16))                                     # shown as whole percents
})

test_that("top_features returns an empty frame for a city with no data", {
  fi <- data.frame(city = "seoul", feature = "HOUR", importance = 0.5)    # only Seoul present
  expect_equal(nrow(top_features(fi, "London")), 0L)                       # chart shows a message instead
})

test_that("the shipped importance table covers all six cities", {
  fi <- load_feature_importance()                                          # reads the repo's CSV copy
  expect_setequal(unique(fi$city), c("seoul", "london", "nyc", "dc", "paris", "chicago"))
})
