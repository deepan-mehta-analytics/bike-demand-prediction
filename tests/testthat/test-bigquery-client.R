# tests/testthat/test-bigquery-client.R
# Working directory: resolved to shiny_app/ via rprojroot before source() is called.
# Only tests pure lookup table constants — no GCP auth tested.
library(testthat)                                              # test framework
setwd(file.path(rprojroot::find_root(rprojroot::is_git_root), "shiny_app"))  # absolute path — works from any invocation dir
suppressMessages(source("bigquery_client.R"))                  # defines BQ_CITY_SLUG_TO_NAME + BQ_CITY_NAME_TO_SLUG


# ── BQ_CITY_SLUG_TO_NAME ──────────────────────────────────────────────────────

test_that("BQ_CITY_SLUG_TO_NAME: nyc maps to New York", {
  expect_equal(unname(BQ_CITY_SLUG_TO_NAME["nyc"]), "New York")   # unname() strips the key from comparison
})

test_that("BQ_CITY_SLUG_TO_NAME: dc maps to Washington DC", {
  expect_equal(unname(BQ_CITY_SLUG_TO_NAME["dc"]), "Washington DC")
})

test_that("BQ_CITY_SLUG_TO_NAME: london maps to London", {
  expect_equal(unname(BQ_CITY_SLUG_TO_NAME["london"]), "London")
})


# ── BQ_CITY_NAME_TO_SLUG ──────────────────────────────────────────────────────

test_that("BQ_CITY_NAME_TO_SLUG: New York maps to nyc (inverse mapping correct)", {
  expect_equal(unname(BQ_CITY_NAME_TO_SLUG["New York"]), "nyc")   # reverse of BQ_CITY_SLUG_TO_NAME
})


# ── Availability readers: shared expectations ─────────────────────────────────

threshold_columns <- c("city", "red_max", "green_min_normal", "green_min_busy",   # expected threshold frame columns
                       "lookahead_min", "source", "measured_on",                  # in the documented order
                       "days_of_data", "observations")                            # last two count the evidence
drain_columns <- c("STATION_ID", "local_hour", "net_change_per_30min")            # expected drain-rate frame columns

# ── query_availability_thresholds ─────────────────────────────────────────────

test_that("query_availability_thresholds: failed auth gives a typed zero-row frame", {
  mockery::stub(query_availability_thresholds, "bq_auth_safe", FALSE)    # pretend authentication failed
  out <- suppressWarnings(query_availability_thresholds())               # call the reader
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), threshold_columns)                            # right columns
  expect_type(out$red_max, "integer")                                    # integer type kept
  expect_s3_class(out$measured_on, "Date")                               # Date type kept
  expect_type(out$city, "character")                                     # city is text
})

test_that("query_availability_thresholds: query error gives a typed zero-row frame", {
  mockery::stub(query_availability_thresholds, "bq_auth_safe", TRUE)     # authentication succeeds
  mockery::stub(query_availability_thresholds, "bigrquery::bq_project_query",
                function(...) stop("table not found"))                    # query blows up (missing table)
  out <- suppressWarnings(query_availability_thresholds())               # call the reader
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), threshold_columns)                            # right columns
})

test_that("query_availability_thresholds: maps slugs to display names and types", {
  raw <- data.frame(                                                     # fake BigQuery download (int64 as double-ish)
    city = c("nyc", "paris", "seoul"),                                   # slugs incl. rule-only cities
    red_max = c(2, NA, NA), green_min_normal = c(6, NA, NA),             # rule rows carry NULL thresholds
    green_min_busy = c(8, NA, NA), lookahead_min = c(30, 30, 30),        # thirty-minute look-ahead
    source = c("measured", "rule", "rule"),                              # provenance
    measured_on = as.character(c("2026-12-01", "2026-12-01", "2026-12-01")),  # date as text from BQ
    days_of_data = c(5, 0, 0), observations = c(1000, 0, 0),            # evidence counts
    stringsAsFactors = FALSE)                                            # keep text as text
  mockery::stub(query_availability_thresholds, "bq_auth_safe", TRUE)     # authentication succeeds
  mockery::stub(query_availability_thresholds, "bigrquery::bq_project_query", "job")  # fake query handle
  mockery::stub(query_availability_thresholds, "bigrquery::bq_table_download", raw)   # fake rows
  out <- query_availability_thresholds()                                 # call the reader
  expect_equal(out$city, c("New York", "Paris", "Seoul"))                # slugs mapped to display names
  expect_type(out$red_max, "integer")                                    # integers are integer
  expect_type(out$green_min_busy, "integer")                             # integers are integer
  expect_s3_class(out$measured_on, "Date")                               # date column is a Date
  expect_equal(out$red_max, c(2L, NA, NA))                               # NULL thresholds stay NA
})

# ── query_station_drain_rates ─────────────────────────────────────────────────

test_that("query_station_drain_rates: failed auth gives a typed zero-row frame", {
  mockery::stub(query_station_drain_rates, "bq_auth_safe", FALSE)        # pretend authentication failed
  out <- suppressWarnings(query_station_drain_rates("New York"))         # call the reader
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), drain_columns)                                # right columns
  expect_type(out$STATION_ID, "character")                               # station key is text
  expect_type(out$local_hour, "integer")                                 # hour is integer
  expect_type(out$net_change_per_30min, "double")                        # rate is double
})

test_that("query_station_drain_rates: unknown city gives a typed zero-row frame", {
  out <- suppressWarnings(query_station_drain_rates("Atlantis"))         # city not in the lookup
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), drain_columns)                                # right columns
})

test_that("query_station_drain_rates: query error gives a typed zero-row frame", {
  mockery::stub(query_station_drain_rates, "bq_auth_safe", TRUE)         # authentication succeeds
  mockery::stub(query_station_drain_rates, "bigrquery::bq_project_query",
                function(...) stop("boom"))                               # query fails
  out <- suppressWarnings(query_station_drain_rates("New York"))         # call the reader
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), drain_columns)                                # right columns
})

test_that("query_station_drain_rates: filters by city slug in SQL and types the result", {
  seen_sql <- NULL                                                       # will capture the SQL sent
  raw <- data.frame(station_id = c("abc", "def"), local_hour = c(8, 9),  # fake BigQuery rows
                    net_change_per_30min = c(-1.5, 0.25),                # drain rates
                    stringsAsFactors = FALSE)                            # keep text as text
  mockery::stub(query_station_drain_rates, "bq_auth_safe", TRUE)         # authentication succeeds
  mockery::stub(query_station_drain_rates, "bigrquery::bq_project_query",
                function(project, sql, ...) { seen_sql <<- sql; "job" })  # record the SQL
  mockery::stub(query_station_drain_rates, "bigrquery::bq_table_download", raw)  # fake rows
  out <- query_station_drain_rates("Washington DC")                      # call the reader
  expect_match(seen_sql, "city = 'dc'", fixed = TRUE)                    # filtered by slug in SQL
  expect_equal(out$STATION_ID, c("abc", "def"))                          # ids kept exactly as stored
  expect_type(out$local_hour, "integer")                                 # hour is integer
  expect_type(out$net_change_per_30min, "double")                        # rate is double
})

test_that("query_station_drain_rates: ids join against live-style lowercase and mixed-case ids", {
  raw <- data.frame(station_id = c("abc-1", "BikePoints_12", "Mixed7"),  # ids as the Python job stores them
                    local_hour = c(8, 9, 10), net_change_per_30min = c(-1, 0.5, 2),  # fake rates
                    stringsAsFactors = FALSE)                            # keep text as text
  mockery::stub(query_station_drain_rates, "bq_auth_safe", TRUE)         # authentication succeeds
  mockery::stub(query_station_drain_rates, "bigrquery::bq_project_query", "job")  # fake query handle
  mockery::stub(query_station_drain_rates, "bigrquery::bq_table_download", raw)   # fake rows
  out  <- query_station_drain_rates("New York")                          # call the reader
  live <- data.frame(STATION_ID = c("Mixed7", "abc-1", "BikePoints_12"), bikes = 1:3,  # live-style frame
                     stringsAsFactors = FALSE)                           # keep text as text
  joined <- merge(live, out, by = "STATION_ID")                          # join the way later tasks will
  expect_equal(nrow(joined), 3)                                          # every station matches
})

test_that("query_station_drain_rates: Paris returns a silent typed empty frame without BigQuery", {
  auth_mock  <- mockery::mock(TRUE)                                      # would record any auth call
  query_mock <- mockery::mock("job")                                     # would record any query call
  mockery::stub(query_station_drain_rates, "bq_auth_safe", auth_mock)    # watch authentication
  mockery::stub(query_station_drain_rates, "bigrquery::bq_project_query", query_mock)  # watch querying
  expect_no_warning(out <- query_station_drain_rates("Paris"))           # expected case must not warn
  expect_equal(nrow(out), 0)                                             # no rows
  expect_equal(names(out), drain_columns)                                # right columns
  mockery::expect_called(auth_mock, 0)                                   # auth never called
  mockery::expect_called(query_mock, 0)                                  # BigQuery never called
})

test_that("query_station_drain_rates: a truly unknown city still warns", {
  expect_warning(query_station_drain_rates("Atlantis"), "Unknown city")  # unknown names still warn
})
