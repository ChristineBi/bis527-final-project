# Placebo reporting, simulations and independent checks.
src <- "data/shared/results_r"
out <- "results_final"
dir.create(out, showWarnings = FALSE)

rd <- function(f) read.csv(file.path(src, f), stringsAsFactors = FALSE)
save_csv <- function(x, f) {
  write.csv(x, file.path(out, f), row.names = FALSE)
}
rank_p <- function(real, null) {
  (1 + sum(null >= real)) / (1 + length(null))
}

pr <- rd("rolling_placebo_results.csv")
ps <- rd("rolling_placebo_scores.csv")
sc <- rd("rolling_scores.csv")

stopifnot(
  nrow(pr) == 12, nrow(ps) == 2388, all(ps$converged),
  !anyDuplicated(pr[c("test_year", "network", "design")]),
  !anyDuplicated(ps[c("test_year", "network", "design", "seed")])
)

# Recalculate all placebo rankings.
for (k in seq_len(nrow(pr))) {
  a <- pr[k, ]
  z <- ps[
    ps$test_year == a$test_year &
      ps$network == a$network & ps$design == a$design, ]
  ss <- sc[sc$test_year == a$test_year, ]
  m0 <- ss$estimate[ss$statistic == "M0"]
  real_T <- ss$estimate[ss$statistic == paste0("T_", a$network)]
  
  stopifnot(
    identical(sort(z$seed), 1:199),
    max(abs(z$T - (m0 - z$score))) < 1e-8,
    abs(a$real_T - real_T) < 1e-8,
    abs(a$placebo_T - median(z$T)) < 1e-8,
    abs(a$T_rank_p - rank_p(real_T, z$T)) < 1e-12,
    abs(a$gamma_rank_p - rank_p(a$real_gamma, z$gamma)) < 1e-12
  )
}
save_csv(pr, "TableS2_placebo.csv")
assoc <- unique(pr[c(
  "test_year", "network", "real_gamma",
  "rate_ratio", "rr_low", "rr_high", "wald_p"
)])
save_csv(assoc, "TableS3_association.csv")

# Independently regenerate all 6,000 paired bootstrap draws.
# Calculate WRMSE from prediction errors in CASE COUNTS.
p <- read.csv(file.path(src, "rolling_predictions.csv"),
              colClasses = c(health_region = "character"))
nodes <- read.csv("data/shared/networks_r/nodes.csv",
                  colClasses = c(health_region = "character"))
bs <- rd("rolling_bootstrap.csv")
models <- c("P", "M0", "M1_border", "M1_knn")

RNGkind("Mersenne-Twister", "Inversion", "Rejection")
set.seed(527)

for (y in 2022:2024) {
  z <- p[p$test_year == y & p$model == "P", ]
  z <- z[match(nodes$health_region, z$health_region), ]
  
  loss <- sapply(models, function(m) {
    a <- p[p$test_year == y & p$model == m, ]
    a <- a[match(nodes$health_region, a$health_region), ]
    (a$Y - a$r_hat * a$B / 1000)^2 / a$B
  })
  
  score <- function(idx) {
    e <- 1000 * sqrt(
      colSums(loss[idx, , drop = FALSE]) / sum(z$B[idx])
    )
    c(
      e,
      D = unname(e[1] - e[2]),
      T_border = unname(e[2] - e[3]),
      T_knn = unname(e[2] - e[4]),
      T_P_border = unname(e[1] - e[3]),
      T_P_knn = unname(e[1] - e[4])
    )
  }
  
  actual <- score(1:450)
  a <- sc[sc$test_year == y, ]
  stopifnot(max(abs(actual[a$statistic] - a$estimate)) < 1e-8)
  
  b <- t(replicate(
    2000, score(sample.int(450, 450, replace = TRUE))
  ))
  old <- bs[bs$test_year == y, ]
  old <- old[order(old$draw), colnames(b)]
  stopifnot(max(abs(b - as.matrix(old))) < 1e-8)
}

# Check H6 rankings if H6 output has been supplied.
if (file.exists(file.path(out, "h6_draws.csv"))) {
  h <- read.csv(file.path(out, "h6_draws.csv"))
  hs <- read.csv(file.path(out, "Table2_H6.csv"))
  
  for (k in seq_len(nrow(hs))) {
    z <- h[h$extra == hs$extra[k], ]
    stopifnot(
      all(z$converged),
      identical(sort(z$replicate_id), 0:199),
      abs(
        rank_p(
          z$gamma2[z$replicate_id == 0],
          z$gamma2[z$replicate_id > 0]
        ) - hs$rank_p[k]
      ) < 1e-12
    )
  }
}

save_csv(
  data.frame(
    check = c("Scores by count errors", "6000 bootstrap draws",
              "12 placebo rankings"),
    passed = TRUE
  ),
  "independent_checks.csv"
)

# Six-panel placebo figures.
breaks <- seq(
  min(c(ps$T, pr$real_T, 0)) - .001,
  max(c(ps$T, pr$real_T, 0)) + .001,
  length.out = 36
)

for (net in c("border", "knn")) {
  file <- if (net == "border") {
    "Figure2_placebo_border.png"
  } else {
    "FigureS3_placebo_knn.png"
  }
  
  png(file.path(out, file), width = 2200, height = 1400, res = 200)
  par(
    mfrow = c(2, 3),
    mar = c(4.1, 3.5, 3.5, 1), oma = c(1, 0, 3, 0)
  )
  
  for (des in c("within state", "nationwide swaps")) {
    for (y in 2022:2024) {
      z <- ps[
        ps$network == net & ps$design == des & ps$test_year == y, ]
      a <- pr[
        pr$network == net & pr$design == des & pr$test_year == y, ]
      
      hist(
        z$T, breaks = breaks, col = "#A8C0CA", border = "white",
        main = paste0(
          y, if (y == 2024) "*" else "", "\n", des,
          "  p = ", sprintf("%.3f", a$T_rank_p)
        ),
        xlab = "T = WRMSE(M0) - WRMSE(M1)",
        ylab = "Count", cex.main = .85
      )
      abline(v = 0, lty = 2, col = "grey35")
      abline(v = a$real_T, col = "#C65322", lwd = 2)
    }
  }
  
  mtext(
    paste(net, "- real T (orange) versus 199 placebo networks per panel"),
    outer = TRUE, line = 1, cex = 1
  )
  mtext(
    "*2024 preliminary. Dashed line marks zero.",
    outer = TRUE, side = 1, cex = .8
  )
  dev.off()
}

# Simulation study.
sim <- rd("simulation_check.csv")
stopifnot(nrow(sim) == 300, all(table(sim$true_gamma) == 100))

ss <- aggregate(
  sim[c("gamma_rank_p", "T_rank_p")] <= .05,
  by = list(true_gamma = sim$true_gamma), FUN = mean
)
names(ss)[2:3] <- c("rejection_rate_gamma", "rejection_rate_T")
ss$replicates <- 100
save_csv(ss, "TableS4_simulation.csv")

cross <- rd("simulation_cross.csv")
stopifnot(
  nrow(cross) == 400,
  all(table(cross$generator, cross$true_gamma) == 100)
)
cross$correct_lower_AIC <- ifelse(
  cross$generator == "border",
  cross$aic_border < cross$aic_knn,
  cross$aic_knn < cross$aic_border
)
cross$AIC_tie <- abs(cross$aic_border - cross$aic_knn) < 1e-8

cc <- aggregate(
  cross[c("correct_lower_AIC", "AIC_tie")],
  by = cross[c("generator", "true_gamma")], FUN = mean
)
save_csv(cc, "TableS5_cross_network.csv")

print(
  pr[c("test_year", "network", "design", "T_rank_p", "gamma_rank_p")],
  row.names = FALSE
)
print(ss, row.names = FALSE)
print(cc, row.names = FALSE)
cat("\nAll placebo checks passed.\n")