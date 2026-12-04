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

# ── operator_classes() / inventory_line() / method_note() (2026-12-03) ───────

suppressMessages(source("model_prediction.R"))                             # city_timezone() used for the local hour

th_rule <- list(red_max = 2L, green_min_normal = 5L, green_min_busy = 7L, source = "rule")  # rule C thresholds
chicago_midnight <- as.POSIXct("2026-12-03 06:00:00", tz = "UTC")          # 00:00 in Chicago (CST, UTC-6)

live <- function(ids, bikes, cap) data.frame(                              # tiny live frame builder
  STATION_ID = ids, STATION_NAME = paste("S", ids), LAT = 41.88 + seq_along(ids) / 1000,
  LNG = -87.63 + seq_along(ids) / 1000, AVAILABLE_BIKES = as.integer(bikes),
  CAPACITY = as.integer(cap), stringsAsFactors = FALSE)
rates <- function(ids, hour, change) data.frame(                           # drain-rate frame builder
  STATION_ID = ids, local_hour = as.integer(hour), net_change_per_30min = change, stringsAsFactors = FALSE)

test_that("a station losing 6 bikes with 5 left runs out", {
  out <- operator_classes(live("a", 5, 20), rates("a", 0, -6), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$NEED, "runs_out")
  expect_equal(out$METHOD, "history")
  expect_equal(out$EXPECTED_BIKES, 0)                                      # clamped at zero
})

test_that("a station gaining bikes up to 2 free docks fills up", {
  out <- operator_classes(live("a", 6, 10), rates("a", 0, 3), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$NEED, "fills_up")                                       # 9 of 10 docks
})

test_that("unknown capacity never fills up", {
  st <- live("a", 6, 10); st$CAPACITY <- NA_integer_
  out <- operator_classes(st, rates("a", 0, 3), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$NEED, "ok")
  expect_equal(out$TARGET_BIKES, 5)                                        # falls back to green_min_normal
})

test_that("a station absent from the drain frame uses the forecast with change 0", {
  out <- operator_classes(live(c("a", "b"), c(8, 8), c(20, 20)), rates("a", 0, -1), th_rule,
                          chicago_midnight, "Chicago", FALSE)
  expect_equal(out$METHOD, c("history", "forecast"))
  expect_equal(out$EXPECTED_BIKES, c(7, 8))
})

test_that("a drain row for a station not in the live feed is ignored", {
  out <- operator_classes(live("a", 8, 20), rates(c("a", "ghost"), c(0, 0), c(-1, -9)), th_rule,
                          chicago_midnight, "Chicago", FALSE)
  expect_equal(nrow(out), 1L)
  expect_equal(out$EXPECTED_BIKES, 7)
})

test_that("the local hour comes from the city zone", {
  d <- rates(c("a", "a"), c(0, 6), c(-4, +4))                              # hour 0 drains, hour 6 gains
  out <- operator_classes(live("a", 8, 20), d, th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$EXPECTED_BIKES, 4)                                      # Chicago is at hour 0 (UTC hour is 6)
  out_utc <- operator_classes(live("a", 8, 20), d, th_rule, chicago_midnight, "Nowhere", FALSE)
  expect_equal(out_utc$EXPECTED_BIKES, 12)                                 # unknown city → UTC hour 6
})

test_that("daylight saving shifts the hour (Chicago summer is UTC-5)", {
  d <- rates(c("a", "a"), c(0, 1), c(-4, +4))
  out <- operator_classes(live("a", 8, 20), d, th_rule, as.POSIXct("2026-07-03 06:00:00", tz = "UTC"), "Chicago", FALSE)
  expect_equal(out$EXPECTED_BIKES, 12)                                     # 01:00 local in July
})

test_that("next_high widens running out by 2 only for forecast stations", {
  st <- live(c("a", "b"), c(4, 4), c(20, 20))
  d <- rates("b", 0, 0)                                                    # b has history, a does not
  calm <- operator_classes(st, d, th_rule, chicago_midnight, "Chicago", FALSE)
  busy <- operator_classes(st, d, th_rule, chicago_midnight, "Chicago", TRUE)
  expect_equal(calm$NEED, c("ok", "ok"))                                   # 4 bikes > red_max 2
  expect_equal(busy$NEED, c("runs_out", "ok"))                             # forecast a: 4 <= 2 + 2; history b stays ok
})

test_that("empty and NULL inputs give an empty frame", {
  expect_equal(nrow(operator_classes(live("a", 1, 2)[0, ], rates("a", 0, 0)[0, ], th_rule, chicago_midnight, "Paris", FALSE)), 0L)
  expect_equal(nrow(operator_classes(NULL, NULL, th_rule, chicago_midnight, "Paris", FALSE)), 0L)
  expect_equal(nrow(operator_classes(live("a", 5, 20), rates("a", 0, 0)[0, ], th_rule, chicago_midnight, "Paris", FALSE)), 1L)
})

test_that("need colours are the agreed palette", {
  expect_equal(unname(NEED_COLOURS), c("#f04124", "#43ac6a", "#008cba"))
  expect_equal(names(NEED_COLOURS), c("runs_out", "ok", "fills_up"))
})

# Shared city for the line / ranking tests: two stations run out, one fills up, one has spare
cls_city <- function() {
  st <- live(c("r1", "r2", "f1", "k1"), c(1, 0, 18, 14), c(20, 20, 20, 20))
  operator_classes(st, rates(c("r1", "r2", "f1"), 0, c(-1, 0, 2)), th_rule, chicago_midnight, "Chicago", FALSE)
}

test_that("inventory line counts how many running-out stations the spare bikes cover", {
  cls <- cls_city()                                                        # target 10: r2 needs 10, r1 needs 10; spare f1 8 (after +2 expected 20 → spare uses current 18-10), k1 4
  expect_equal(cls$NEED, c("runs_out", "runs_out", "fills_up", "ok"))
  expect_equal(inventory_line(cls), "Spare bikes can cover 1 of 2 empty-soon stations.")  # 12 spare covers r2 (10) only
  one <- cls[c(2, 3), ]                                                    # one running out, plenty spare
  expect_equal(inventory_line(one), "Spare bikes can cover 0 of 1 empty-soon station.")   # 8 spare < 10 needed
})

test_that("method note covers history, partial history and the no-history form", {
  cls <- cls_city()
  expect_equal(method_note(cls, "Chicago"), "Station history for 3 of 4 stations; city forecast for the rest.")
  none <- operator_classes(live(c("a", "b"), c(5, 5), c(20, 20)), rates("a", 0, 0)[0, ], th_rule, chicago_midnight, "Paris", FALSE)
  expect_equal(method_note(none, "Paris"), "City forecast for all stations (no history for Paris yet).")
  expect_equal(method_note(cls[1, ], "Chicago"), "Station history for 1 of 1 station; city forecast for the rest.")
})

test_that("coming-demand moves rank by expected bikes and prefer fills-up sources", {
  cls <- cls_city()
  out <- suggest_moves(NULL, classified = cls, n = 5)
  expect_equal(out$moves$to, c("S r2", "S r1"))                            # expected 0 before expected 0 → tie by current bikes (0 first)
  expect_equal(out$moves$from[1], "S f1")                                  # fills_up source preferred over bigger-or-equal ok source
  expect_equal(out$sources$station[1], "S f1")                             # fills_up listed first
  expect_equal(nrow(suggest_moves(cls[0, ], classified = cls[0, ])$moves), 0L)
})

test_that("a running-out station with no history is ranked by its expected bikes", {
  st <- live(c("x", "y", "z"), c(2, 1, 15), c(20, 20, 20))
  cls <- operator_classes(st, rates("x", 0, -2)[0, ], th_rule, chicago_midnight, "Chicago", FALSE)
  out <- suggest_moves(NULL, classified = cls)
  expect_equal(out$moves$to, c("S y", "S x"))                              # 1 bike before 2 bikes
})

# ── fix round 1: 40/50/60 target fill and unknown bike counts ────────────────

test_that("target bikes follow the next slot level (40 / 50 / 60 percent)", {
  st <- live("a", 5, 25)                                                   # capacity 25
  tb <- function(...) operator_classes(st, rates("a", 0, 0)[0, ], th_rule, chicago_midnight, "Chicago", ...)$TARGET_BIKES
  expect_equal(tb(FALSE, "small"), 10)                                     # ceiling(0.4 * 25)
  expect_equal(tb(FALSE, "medium"), 13)                                    # ceiling(0.5 * 25)
  expect_equal(tb(TRUE, "large"), 15)                                      # ceiling(0.6 * 25)
  expect_equal(tb(FALSE), 13)                                              # NA level, not High → 50%
  expect_equal(tb(TRUE), 15)                                               # NA level but next_high → 60%
})

test_that("a station with unknown bikes is ok, spares nothing and is never a move end", {
  st <- live(c("n", "r", "g"), c(NA, 0, 18), c(20, 20, 20))
  cls <- operator_classes(st, rates("n", 0, 0)[0, ], th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(cls$NEED, c("ok", "runs_out", "fills_up"))
  expect_equal(operator_needs(cls)$spare[1], 0)                            # contributes no spare
  out <- suggest_moves(NULL, classified = cls)
  expect_false("S n" %in% c(out$moves$to, out$moves$from, out$sources$station))
})

# ── operator_marker_frame(): map markers for a picked class ──────────────────
mk <- function() data.frame(STATION_NAME = c("a", "b"), LAT = c(1, 2), LNG = c(1, 2),  # two classified stations
                            AVAILABLE_BIKES = c(1, NA), CAPACITY = c(20, NA), AVAILABLE_DOCKS = c(19, NA),
                            NEED = c("runs_out", "ok"), EXPECTED_BIKES = c(0.4, NA),
                            METHOD = c("history", "forecast"), stringsAsFactors = FALSE)  # NA bikes row included

test_that("operator_marker_frame keeps only the picked class and builds popups", {
  out <- operator_marker_frame(mk(), "runs_out")                           # pick running out
  expect_equal(nrow(out), 1L)                                              # one station left
  expect_match(out$popup, "EMPTY SOON — send bikes here")                  # class wording
  expect_equal(out$marker_color, unname(NEED_COLOURS["runs_out"]))         # class colour
})

test_that("operator_marker_frame says bikes unknown for NA bikes", {
  out <- operator_marker_frame(mk(), NULL)                                 # nothing picked
  expect_match(out$popup[2], "Bikes unknown")                              # NA bikes wording
})

test_that("operator_marker_frame is safe for a pick with no stations", {
  out <- operator_marker_frame(mk(), "fills_up")                           # no fills_up stations
  expect_equal(nrow(out), 0L)                                              # zero rows, no error
  expect_true(all(c("marker_color", "marker_radius", "popup") %in% names(out)))  # columns still present
})

# ── operator_need_line(): note under the Operator buttons ────────────────────
test_that("operator note follows the picked button", {
  rule <- list(red_max = 2L, green_min_normal = 6L, green_min_busy = 8L, source = "rule")  # rule thresholds
  expect_equal(operator_need_line(rule, NULL, widened = FALSE),
               "All stations, coloured by where they'll be in 30 min · rule")  # nothing picked
  expect_equal(operator_need_line(rule, "runs_out", widened = FALSE),
               "Empty soon = 2 or fewer bikes expected in 30 min · send bikes · rule")  # red limit
  expect_equal(operator_need_line(rule, "runs_out", widened = TRUE),
               paste0("Empty soon = 2 or fewer bikes expected in 30 min (4 or fewer where only ",
                      "the city forecast is used) · send bikes · rule"))  # High next slot widens forecast stations
  expect_equal(operator_need_line(rule, "ok", widened = FALSE),
               "Balanced = 3+ bikes and 3+ free docks expected in 30 min · no action · rule")  # neither
  expect_equal(operator_need_line(rule, "ok", widened = TRUE),
               paste0("Balanced = 3+ bikes (5+ where only the city forecast is used) and 3+ free docks ",
                      "expected in 30 min · no action · rule"))  # widened lower bound
  expect_equal(operator_need_line(rule, "fills_up", widened = FALSE),
               "Full soon = 2 or fewer free docks expected in 30 min · collect bikes · rule")  # dock limit
  floor <- list(red_max = 0L, green_min_normal = 3L, green_min_busy = 3L,
                source = "measured", measured_on = as.Date("2026-12-07"))  # measured at the clamp floors
  expect_equal(operator_need_line(floor, "runs_out", widened = FALSE),
               "Empty soon = 0 bikes expected in 30 min · send bikes · measured 2026-12-07")  # red limit 0
  expect_equal(operator_need_line(floor, "ok", widened = FALSE),
               "Balanced = 1+ bikes and 3+ free docks expected in 30 min · no action · measured 2026-12-07")
})

# ── operator_classes(): free docks from the feed (final review, 2026-12-04) ───
test_that("full soon uses the free docks the feed reports, not total capacity", {
  st <- live("a", 10, 20); st$AVAILABLE_DOCKS <- 2L                        # 20 docks, 8 broken: 10 bikes + 2 free
  out <- operator_classes(st, rates("a", 0, 0), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$NEED, "fills_up")                                       # only 2 free docks → full soon
})

test_that("expected bikes cannot exceed bikes plus free docks", {
  st <- live("a", 10, 20); st$AVAILABLE_DOCKS <- 2L                        # room for 2 more bikes only
  out <- operator_classes(st, rates("a", 0, 6), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$EXPECTED_BIKES, 12)                                     # 10 + 6 clamped to 10 + 2
  expect_equal(out$NEED, "fills_up")                                       # no free docks left
})

test_that("missing free docks fall back to capacity", {
  st <- live("a", 6, 10); st$AVAILABLE_DOCKS <- NA_integer_                # feed gave no dock count
  out <- operator_classes(st, rates("a", 0, 3), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$NEED, "fills_up")                                       # 9 of 10 by capacity
})

test_that("a capacity of 0 counts as unknown", {
  st <- live("a", 4, 0)                                                    # feed reported 0 docks (missing)
  out <- operator_classes(st, rates("a", 0, 0), th_rule, chicago_midnight, "Chicago", FALSE)
  expect_equal(out$EXPECTED_BIKES, 4)                                      # not clamped to 0
  expect_equal(out$NEED, "ok")                                             # not empty soon
  expect_equal(out$TARGET_BIKES, 5)                                        # unknown capacity → green threshold
})
