# tests/testthat/test-feed-health.R
# GCP Stream tab (2026-12-03): is the live station feed healthy?
# The Cloud Run poller writes one 5-minute window per city to BigQuery.
# Status comes from the newest window: LIVE (15 min or less), DELAYED (60 min
# or less), STOPPED (older, the same limit the daily cost audit uses).
# A city is flagged when its latest window has fewer than 80% of its usual
# (2-hour median) number of stations reporting.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

now <- as.POSIXct("2026-12-03 10:00:00", tz = "UTC")                       # fixed clock for the tests

windows <- function(newest_min_ago, n_windows = 24, cities = c("nyc", "london"), last_n = c(2000, 800)) {
  starts <- now - (newest_min_ago + 5 * (seq_len(n_windows) - 1)) * 60     # newest first, 5 min apart
  do.call(rbind, lapply(seq_along(cities), function(k) {                   # one block per city
    n <- rep(c(2000, 800)[k], n_windows)                                   # usual station count
    n[1] <- last_n[k]                                                      # latest window's count
    data.frame(city = cities[k], window_start = starts, n_stations = n, stringsAsFactors = FALSE)
  }))
}

test_that("status follows the age of the newest window", {
  expect_equal(feed_health(windows(3), now)$status, "LIVE")                # 3 min old
  expect_equal(feed_health(windows(15), now)$status, "LIVE")               # boundary: 15 min is still live
  expect_equal(feed_health(windows(40), now)$status, "DELAYED")            # 40 min old
  expect_equal(feed_health(windows(90), now)$status, "STOPPED")            # older than an hour
})

test_that("reports the newest time, its age and windows received", {
  h <- feed_health(windows(3, n_windows = 20), now)
  expect_equal(h$minutes_old, 3)                                           # whole minutes
  expect_equal(h$newest, now - 180)                                        # the newest window start
  expect_equal(h$windows_received, 20)                                     # 20 of 24 expected in 2 h
})

test_that("flags a city whose station count dropped below 80% of usual", {
  h <- feed_health(windows(3, last_n = c(2000, 500)), now)                 # London 500 of usual 800
  expect_equal(h$cities$city, c("london", "nyc"))                          # sorted by slug
  expect_equal(h$cities$latest_n, c(500, 2000))                            # latest window counts
  expect_equal(h$cities$usual_n, c(800, 2000))                             # 2-hour medians
  expect_equal(h$cities$dropped, c(TRUE, FALSE))                           # only London flagged
})

test_that("no rows in the last 2 hours → STOPPED, with a fallback newest time", {
  empty <- windows(3)[0, ]                                                 # nothing received
  h <- feed_health(empty, now)
  expect_equal(h$status, "STOPPED")                                        # nothing recent
  expect_true(is.na(h$newest))                                             # unknown without a fallback
  h2 <- feed_health(empty, now, newest_fallback = now - 5 * 3600)          # newest from the 24 h query
  expect_equal(h2$minutes_old, 300)                                        # 5 hours old
  expect_equal(h2$windows_received, 0)                                     # none in 2 h
})

test_that("a NULL input is handled like an empty one", {
  expect_equal(feed_health(NULL, now)$status, "STOPPED")                   # query failure → stopped
})

test_that("status colours match the header badge", {
  expect_equal(feed_status_colour("LIVE"), "#43ac6a")                      # green
  expect_equal(feed_status_colour("DELAYED"), "#e99002")                   # amber
  expect_equal(feed_status_colour("STOPPED"), "#f04124")                   # red
  expect_equal(feed_status_colour("NOT CONFIGURED"), "#888888")            # grey
})
