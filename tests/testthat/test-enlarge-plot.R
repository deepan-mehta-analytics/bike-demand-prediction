# tests/testthat/test-enlarge-plot.R
# Expand windows (2026-12-04): charts drawn in a large window get bigger text,
# while the small card version of the same chart stays exactly as it was.

library(testthat)                                                          # testthat framework
library(rprojroot)                                                         # repo-root resolution for source()
library(ggplot2)                                                           # plots under test
proj_root <- find_root(is_git_root)                                        # walk to the .git boundary
setwd(file.path(proj_root, "shiny_app"))                                   # match the Shiny app's working dir

source("server_helpers.R")                                                 # module under test

# Small chart like the app's: bars with value labels and a fixed-size subtitle
make_plot <- function() {
  df <- data.frame(x = c("a", "b"), y = c(1, 2))                           # two bars
  ggplot(df, aes(x, y)) +
    geom_col() +                                                           # bars
    geom_text(aes(label = y), size = 2.8) +                                # labels at the card size
    labs(subtitle = "note") +                                              # subtitle like the app charts
    theme_minimal() +
    theme(plot.subtitle = element_text(size = 9),                          # explicit small sizes, as in the app
          axis.text.x = element_text(angle = 30, hjust = 1, size = 8))
}

test_that("enlarge_plot makes label layers and theme text bigger", {
  big <- enlarge_plot(make_plot(), factor = 1.5)                           # window version
  expect_equal(big$layers[[2]]$aes_params$size, 2.8 * 1.5)                 # labels scaled up
  built <- ggplot2::calc_element("plot.subtitle", ggplot2::complete_theme(big$theme))  # resolved subtitle
  expect_equal(built$size, 9 * 1.5)                                        # subtitle scaled up
  axis_x <- ggplot2::calc_element("axis.text.x", ggplot2::complete_theme(big$theme))  # resolved x labels
  expect_equal(axis_x$size, 8 * 1.5)                                       # axis labels scaled up
  expect_equal(axis_x$angle, 30)                                           # angle kept
})

test_that("enlarge_plot leaves the card plot untouched", {
  card <- make_plot()                                                      # the plot the card draws
  enlarge_plot(card, factor = 1.5)                                         # build a window copy
  expect_equal(card$layers[[2]]$aes_params$size, 2.8)                      # card labels unchanged
  expect_equal(card$theme$plot.subtitle$size, 9)                           # card subtitle unchanged
})

test_that("enlarge_plot passes non-ggplot objects through", {
  expect_null(enlarge_plot(NULL))                                          # nothing in, nothing out
  expect_equal(enlarge_plot("x"), "x")                                     # unknown object unchanged
})
