# Run with the GitHub project root as the working directory.
src <- "data/shared/results_r"
out <- "results_final"
dir.create(out, showWarnings = FALSE)

rd <- function(f) read.csv(file.path(src, f), stringsAsFactors = FALSE)
save_csv <- function(x, f) {
  write.csv(x, file.path(out, f), row.names = FALSE)
}
wrmse <- function(r, pred, B) {
  sqrt(sum(B * (r - pred)^2) / sum(B))
}

models <- c("P", "M0", "M1_border", "M1_knn")
yrs <- 2022:2024

p <- read.csv(file.path(src, "rolling_predictions.csv"),
              colClasses = c(health_region = "character"))
s <- rd("rolling_scores.csv")
boot <- rd("rolling_bootstrap.csv")

panel <- read.csv("data/shared/region_panel.csv",
                  colClasses = c(health_region = "character"))
nodes <- read.csv("data/shared/networks_r/nodes.csv",
                  colClasses = c(health_region = "character"))
ids <- nodes$health_region
key <- function(y, id) paste(y, id, sep = "_")

# Check sample size, identifiers, truth and predictions.
stopifnot(
  length(ids) == 450, !anyDuplicated(ids),
  nrow(p) == 5400,
  setequal(p$model, models), setequal(p$test_year, yrs),
  !anyDuplicated(p[c("test_year", "model", "health_region")]),
  all(is.finite(as.matrix(p[c("Y", "B", "r", "r_hat")]))),
  all(p$B > 0), all(p$Y >= 0), all(p$r_hat >= 0)
)
stopifnot(!anyDuplicated(panel[c("year", "health_region")]))

j <- match(key(p$test_year, p$health_region),
           key(panel$year, panel$health_region))
stopifnot(
  !anyNA(j),
  all(p$Y == panel$Y[j]), all(p$B == panel$B[j]),
  max(abs(p$r - 1000 * p$Y / p$B)) < 1e-8
)

# Check persistence against the previous year's observed rate.
pp <- p[p$model == "P", ]
j <- match(key(pp$test_year - 1, pp$health_region),
           key(panel$year, panel$health_region))
stopifnot(
  !anyNA(j),
  max(abs(pp$r_hat - 1000 * panel$Y[j] / panel$B[j])) < 1e-8
)

stopifnot(
  nrow(s) == 27, nrow(boot) == 6000,
  !anyDuplicated(s[c("test_year", "statistic")]),
  !anyDuplicated(boot[c("test_year", "draw")])
)

# Recalculate all estimates and confidence interval endpoints.
checked <- do.call(rbind, lapply(yrs, function(y) {
  e <- setNames(sapply(models, function(m) {
    z <- p[p$test_year == y & p$model == m, ]
    stopifnot(nrow(z) == 450, setequal(z$health_region, ids))
    wrmse(z$r, z$r_hat, z$B)
  }), models)
  
  e <- c(
    e,
    D = unname(e["P"] - e["M0"]),
    T_border = unname(e["M0"] - e["M1_border"]),
    T_knn = unname(e["M0"] - e["M1_knn"]),
    T_P_border = unname(e["P"] - e["M1_border"]),
    T_P_knn = unname(e["P"] - e["M1_knn"])
  )
  
  b <- boot[boot$test_year == y, ]
  stopifnot(
    identical(sort(b$draw), 1:2000),
    max(abs(b$D - (b$P - b$M0))) < 1e-8,
    max(abs(b$T_border - (b$M0 - b$M1_border))) < 1e-8,
    max(abs(b$T_knn - (b$M0 - b$M1_knn))) < 1e-8,
    max(abs(b$T_P_border - (b$D + b$T_border))) < 1e-8,
    max(abs(b$T_P_knn - (b$D + b$T_knn))) < 1e-8
  )
  
  do.call(rbind, lapply(names(e), function(k) {
    a <- s[s$test_year == y & s$statistic == k, ]
    ci <- quantile(b[[k]], c(.025, .975))
    stopifnot(
      nrow(a) == 1,
      abs(a$estimate - e[k]) < 1e-8,
      max(abs(c(a$ci_low, a$ci_high) - ci)) < 1e-8
    )
    data.frame(
      test_year = y, statistic = k,
      estimate = unname(e[k]),
      ci_low = unname(ci[1]), ci_high = unname(ci[2])
    )
  }))
}))
save_csv(checked, "checked_scores.csv")

# Table 1, WRMSE with official bootstrap intervals.
tab1 <- data.frame(Year = yrs)
for (m in models) {
  z <- checked[checked$statistic == m, ]
  tab1[[m]] <- sprintf(
    "%.4f [%.4f, %.4f]", z$estimate, z$ci_low, z$ci_high
  )
}
save_csv(tab1, "Table1_WRMSE.csv")

# Supplementary table of differences and percentages.
gain <- checked[!checked$statistic %in% models, ]
gain$pct_reduction <- mapply(function(y, k, value) {
  baseline <- if (k %in% c("D", "T_border", "T_knn")) "M0" else "P"
  den <- checked$estimate[
    checked$test_year == y & checked$statistic == baseline
  ]
  100 * value / den
}, gain$test_year, gain$statistic, gain$estimate)
save_csv(gain, "TableS1_gains.csv")

save_csv(
  data.frame(
    check = c("Sample and truth", "Persistence",
              "All 27 estimates", "All 27 CI endpoints"),
    passed = TRUE
  ),
  "results_checks.csv"
)

# Common plotting function.
plot_ci <- function(stats, labels, colors, title, ylab,
                    file, zero = FALSE) {
  a <- checked[checked$statistic %in% stats, ]
  lim <- range(c(a$ci_low, a$ci_high, if (zero) 0))
  pad <- max(diff(lim) * .12, .01)
  
  png(file.path(out, file), width = 1800, height = 1100, res = 200)
  par(mar = c(5, 5, 4, 1))
  plot(
    NA, xlim = c(2021.6, 2024.4),
    ylim = lim + c(-pad, 2 * pad),
    xaxt = "n", xlab = "Test year", ylab = ylab, main = title
  )
  axis(1, at = yrs, labels = c("2022", "2023", "2024*"))
  if (zero) abline(h = 0, col = "grey45", lty = 2)
  
  offsets <- seq(-.18, .18, length.out = length(stats))
  for (i in seq_along(stats)) {
    z <- checked[checked$statistic == stats[i], ]
    x <- z$test_year + offsets[i]
    arrows(
      x, z$ci_low, x, z$ci_high,
      angle = 90, code = 3, length = .04,
      col = colors[i], lwd = 2
    )
    points(x, z$estimate, pch = 15 + i, col = colors[i], cex = 1.2)
  }
  legend(
    "top", legend = labels, col = colors,
    pch = 16:(15 + length(stats)),
    ncol = length(stats), bty = "n", cex = .85
  )
  mtext(
    "*2024 preliminary. Paired 95% bootstrap intervals; predictions held fixed.",
    side = 1, line = 3.6, cex = .75
  )
  dev.off()
}

plot_ci(
  c("T_border", "T_knn"), c("Border", "k-NN"),
  c("#007F8B", "#C65322"),
  "Prediction gain from adding neighbors",
  "T = WRMSE(M0) - WRMSE(M1)", "Figure1_T.png", TRUE
)

plot_ci(
  models, c("Persistence", "M0", "Border", "k-NN"),
  c("#333333", "#8B6AA8", "#007F8B", "#C65322"),
  "Annual forecast errors", "WRMSE per 1,000 live births",
  "FigureS1_WRMSE.png"
)

plot_ci(
  c("D", "T_P_border", "T_P_knn"), c("M0", "Border", "k-NN"),
  c("#8B6AA8", "#007F8B", "#C65322"),
  "Prediction gain compared with persistence",
  "WRMSE(P) - WRMSE(model)", "FigureS2_vs_P.png", TRUE
)

print(tab1, row.names = FALSE)
print(gain, row.names = FALSE, digits = 5)
cat("\nAll score and interval checks passed.\n")