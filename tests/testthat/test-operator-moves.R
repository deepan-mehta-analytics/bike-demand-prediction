# tests/testthat/test-operator-moves.R
# Operator right pane (2026-11-27): rebalancing suggestions in the style real
# operators use — a target fill level per station (50%, raised to 60% before a
# High-demand slot and lowered to 40% before a Low one), bikes needed / spare
# against that target, and each station needing bikes paired with the nearest
# unused station that has spare bikes.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# ── target_fill() ─────────────────────────────────────────────────────────────

test_that("target fill follows the next slot's demand level", {
  expect_equal(target_fill("large"), 0.6)                                  # High next → keep stations fuller
  expect_equal(target_fill("small"), 0.4)                                  # Low next → can run leaner
  expect_equal(target_fill("medium"), 0.5)                                 # Medium → middle
  expect_equal(target_fill(NA), 0.5)                                       # unknown → middle
})

# ── haversine_km() ───────────────────────────────────────────────────────────

test_that("haversine distance is about right for a known pair", {
  d <- haversine_km(48.8566, 2.3522, 48.8606, 2.3376)                      # Paris centre → Louvre area
  expect_true(d > 1.0 && d < 1.3)                                          # ~1.1 km
  expect_equal(haversine_km(0, 0, 0, 0), 0)                                # same point
})

# ── suggest_moves() ──────────────────────────────────────────────────────────

stations <- data.frame(                                                    # small synthetic city
  STATION_NAME    = c("Empty A", "Low B", "Full C", "Full D", "Mid E"),
  LAT             = c(48.850, 48.851, 48.852, 48.900, 48.853),
  LNG             = c(2.350, 2.351, 2.352, 2.400, 2.353),
  AVAILABLE_BIKES = c(0L, 3L, 18L, 20L, 10L),
  CAPACITY        = c(20L, 20L, 20L, 20L, 20L),
  stringsAsFactors = FALSE
)

test_that("restock list is ranked by bikes needed to reach the target", {
  out <- suggest_moves(stations, target = 0.5, n = 5)                     # 50% of 20 = 10 bikes
  expect_equal(out$moves$to, c("Empty A", "Low B"))                        # A needs 10, B needs 7
  expect_equal(out$moves$needed, c(10, 7))                                 # bikes to reach 10
})

test_that("each restock station gets the nearest unused source, and a source is used once", {
  out <- suggest_moves(stations, target = 0.5, n = 5)
  expect_equal(out$moves$from, c("Full C", "Full D"))                      # C is nearest to A; C taken → D for B
  expect_equal(out$moves$bikes, c(8, 7))                                   # C has 8 spare (A gets 8 of 10); D gives B its 7
  expect_true(all(out$moves$km >= 0))                                      # distances present
})

test_that("within 2 km, the source that can give the most bikes beats a nearer small one", {
  st <- data.frame(
    STATION_NAME    = c("Needy", "Near small", "Bit further big"),
    LAT             = c(48.8500, 48.8505, 48.8600),                       # ~0.06 km and ~1.1 km away
    LNG             = c(2.3500, 2.3505, 2.3500),
    AVAILABLE_BIKES = c(0L, 12L, 30L),                                     # spare at 50% of 20: 2 and 20
    CAPACITY        = c(20L, 20L, 20L),
    stringsAsFactors = FALSE)
  out <- suggest_moves(st, target = 0.5)
  expect_equal(out$moves$from, "Bit further big")                         # covers the whole need (10) within 2 km
  expect_equal(out$moves$bikes, 10)
})

test_that("source list is ranked by spare bikes above the target", {
  out <- suggest_moves(stations, target = 0.5, n = 5)
  expect_equal(out$sources$station, c("Full D", "Full C"))                 # D 10 spare, C 8 spare
  expect_equal(out$sources$spare, c(10, 8))
})

test_that("a higher target needs more bikes", {
  out <- suggest_moves(stations, target = 0.6, n = 5)                      # 60% of 20 = 12 bikes
  expect_equal(out$moves$needed[1], 12)                                    # Empty A now needs 12
})

test_that("no stations gives empty lists, not an error", {
  out <- suggest_moves(stations[0, ], target = 0.5)                        # zero rows
  expect_equal(nrow(out$moves), 0L)
  expect_equal(nrow(out$sources), 0L)
})

test_that("a restock station with no source left is listed with no source", {
  only_empty <- stations[stations$STATION_NAME %in% c("Empty A", "Low B"), ]  # nothing spare anywhere
  out <- suggest_moves(only_empty, target = 0.5)
  expect_equal(nrow(out$moves), 2L)                                        # still listed (needs bikes)
  expect_true(all(is.na(out$moves$from)))                                  # but no source to take from
})
