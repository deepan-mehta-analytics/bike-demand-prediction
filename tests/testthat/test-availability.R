# tests/testthat/test-availability.R
# Availability thresholds (2026-12-03): rule C from live dock capacity, measured
# rows from BigQuery when present, station classes and the map legend text.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# ── rule_c_thresholds() ───────────────────────────────────────────────────────

test_that("rule C scales with the median dock capacity", {
  paris <- rule_c_thresholds(c(20, 30, 40))                                # median 30 → ceiling(30 / 4) = 8
  expect_equal(paris$green_min_normal, 8L)                                 # normal-hour green threshold
  expect_equal(paris$green_min_busy, 10L)                                  # busy adds 2
  expect_equal(paris$red_max, 2L)                                          # red is always 2 or fewer
  expect_equal(paris$source, "rule")                                       # labelled as the rule
  chicago <- rule_c_thresholds(c(8, 10, 12))                               # median 10 → ceiling(2.5) = 3, floored to 5
  expect_equal(chicago$green_min_normal, 5L)                               # minimum of 5
  expect_equal(chicago$green_min_busy, 7L)                                 # busy = 5 + 2
})

test_that("rule C falls back to 5 / 7 without usable capacity", {
  expect_equal(rule_c_thresholds(c(NA_real_, NA_real_))$green_min_normal, 5L)  # all NA
  expect_equal(rule_c_thresholds(c(NA_real_, NA_real_))$green_min_busy, 7L)    # all NA, busy
  expect_equal(rule_c_thresholds(numeric(0))$green_min_normal, 5L)         # empty vector
  expect_equal(rule_c_thresholds(c(0, 0, NA))$green_min_busy, 7L)          # zero capacity ignored
  expect_equal(rule_c_thresholds(c(0, 40, NA))$green_min_normal, 10L)      # zeros and NA dropped from the median
})

# ── resolve_thresholds() ──────────────────────────────────────────────────────

test_that("a measured row wins and carries its date", {
  row <- data.frame(red_max = 1L, green_min_normal = 6L, green_min_busy = 9L,
                    source = "measured", measured_on = as.Date("2026-12-07"),
                    stringsAsFactors = FALSE)                              # one measured row
  th <- resolve_thresholds(row, c(20, 30, 40))                             # capacity would give 8 / 10
  expect_equal(th$source, "measured")                                      # measured source
  expect_equal(th$red_max, 1L)                                             # measured red
  expect_equal(th$green_min_normal, 6L)                                    # measured normal green
  expect_equal(th$green_min_busy, 9L)                                      # measured busy green
  expect_equal(th$measured_on, as.Date("2026-12-07"))                      # date carried through
})

test_that("a row with NA thresholds, NULL or zero rows uses rule C", {
  empty_row <- data.frame(red_max = NA_integer_, green_min_normal = NA_integer_,
                          green_min_busy = NA_integer_, source = "rule",
                          measured_on = as.Date(NA), stringsAsFactors = FALSE)  # unmeasured city
  expect_equal(resolve_thresholds(empty_row, c(20, 30, 40))$source, "rule")     # NA → rule
  expect_equal(resolve_thresholds(empty_row, c(20, 30, 40))$green_min_normal, 8L)  # rule C value
  expect_equal(resolve_thresholds(NULL, c(20, 30, 40))$green_min_busy, 10L)     # NULL → rule
  expect_equal(resolve_thresholds(empty_row[0, ], c(8, 10))$green_min_normal, 5L)  # zero rows → rule
})

# ── availability_class() ──────────────────────────────────────────────────────

test_that("classes follow the thresholds", {
  th <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # busy green 8
  expect_equal(availability_class(c(0L, 2L, 3L, 7L, 8L), th, busy = TRUE),
               c("few", "few", "some", "some", "plenty"))                  # busy boundaries
  expect_equal(availability_class(c(5L, 6L), th, busy = FALSE), c("some", "plenty"))  # normal green is 6
  expect_equal(availability_class(c(5L, 6L), th, busy = TRUE), c("some", "some"))     # busy green is 8
  expect_equal(availability_class(NA_integer_, th, busy = FALSE), "few")   # unknown bikes → few
  expect_equal(availability_class(integer(0), th, busy = FALSE), character(0))  # empty in, empty out
})

# ── colours and legend ────────────────────────────────────────────────────────

test_that("colours and legend text are exact", {
  expect_equal(AVAILABILITY_COLOURS, c(few = "#f04124", some = "#e99002", plenty = "#43ac6a"))  # palette
  rule <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # rule thresholds
  expect_equal(availability_legend("Paris", rule, TRUE),
               "Plenty = 8+ bikes in Paris now (busy hour) \u00b7 rule")   # busy wording
  expect_equal(availability_legend("Paris", rule, FALSE),
               "Plenty = 6+ bikes in Paris now \u00b7 rule")               # normal wording
  measured <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L,
                   source = "measured", measured_on = as.Date("2026-12-07"))  # measured thresholds
  expect_equal(availability_legend("Paris", measured, TRUE),
               "Plenty = 8+ bikes in Paris now (busy hour) \u00b7 measured 2026-12-07")  # measured wording
})

test_that("legend text follows the picked button", {
  rule <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # rule thresholds
  expect_equal(availability_legend("Paris", rule, FALSE, pick = "plenty"),
               "Plenty = 6+ bikes in Paris now \u00b7 rule")               # plenty keeps the default wording
  expect_equal(availability_legend("Paris", rule, FALSE, pick = NULL),
               "Plenty = 6+ bikes in Paris now \u00b7 rule")               # nothing picked keeps the default
  expect_equal(availability_legend("Paris", rule, FALSE, pick = "few"),
               "Few bikes = 2 or fewer bikes (or unknown) in Paris now \u00b7 rule")  # few wording
  expect_equal(availability_legend("Paris", rule, FALSE, pick = "some"),
               "Some = 3\u20135 bikes in Paris now \u00b7 rule")           # some range, normal hours
  expect_equal(availability_legend("Paris", rule, TRUE, pick = "some"),
               "Some = 3\u20137 bikes in Paris now (busy hour) \u00b7 rule")  # some range widens in busy hours
  floor <- list(red_max = 0L, green_min_normal = 3L, green_min_busy = 3L,
                source = "measured", measured_on = as.Date("2026-12-07"))  # measured at the clamp floors
  expect_equal(availability_legend("Paris", floor, FALSE, pick = "few"),
               "Few bikes = 0 bikes (or unknown) in Paris now \u00b7 measured 2026-12-07")  # red limit 0
  expect_equal(availability_legend("Paris", floor, FALSE, pick = "some"),
               "Some = 1\u20132 bikes in Paris now \u00b7 measured 2026-12-07")  # 1 to 2 bikes
  one <- list(red_max = 2L, green_min_normal = 4L, green_min_busy = 4L, source = "rule")  # some is exactly 3
  expect_equal(availability_legend("Paris", one, FALSE, pick = "some"),
               "Some = 3 bikes in Paris now \u00b7 rule")                  # single count, no range
  single <- list(red_max = 0L, green_min_normal = 2L, green_min_busy = 2L, source = "rule")  # some is exactly 1
  expect_equal(availability_legend("Paris", single, FALSE, pick = "some"),
               "Some = 1 bike in Paris now \u00b7 rule")                   # singular bike
  gap <- list(red_max = 2L, green_min_normal = 3L, green_min_busy = 3L, source = "rule")  # no room for some
  expect_equal(availability_legend("Paris", gap, FALSE, pick = "some"),
               "Some = none (few ends at 2, plenty starts at 3) in Paris now \u00b7 rule")  # empty range
})

# ── city_availability_summary() ───────────────────────────────────────────────

test_that("summary counts stations per class and the plenty share", {
  th <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # normal green is 6
  stations <- data.frame(AVAILABLE_BIKES = c(0L, 1L, 2L, 3L, 5L, 6L, 9L, 12L, 20L, NA))  # 10-station fixture
  out <- city_availability_summary(stations, th, busy = FALSE)             # normal hours
  expect_equal(out$few, 4L)                                                # 0, 1, 2 and NA
  expect_equal(out$some, 2L)                                               # 3 and 5
  expect_equal(out$plenty, 4L)                                             # 6, 9, 12, 20
  expect_equal(out$share_plenty, 0.4)                                      # 4 of 10
  busy <- city_availability_summary(stations, th, busy = TRUE)             # busy hours raise green to 8
  expect_equal(busy$plenty, 3L)                                            # 9, 12, 20
  expect_equal(busy$some, 3L)                                              # 3, 5, 6
})

test_that("summary of no stations is all zeros", {
  th <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # any thresholds
  out <- city_availability_summary(data.frame(AVAILABLE_BIKES = integer(0)), th, busy = FALSE)  # empty frame
  expect_equal(c(out$few, out$some, out$plenty), c(0L, 0L, 0L))            # no counts
  expect_equal(out$share_plenty, 0)                                        # no division by zero
  expect_equal(nrow(city_availability_summary(NULL, th, busy = FALSE)), 1L)  # NULL input also gives one zero row
})
