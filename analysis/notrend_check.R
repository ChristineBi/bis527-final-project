# Check: does M0's linear time trend explain why persistence does so well?
# Refits M0 and M1 (border and k-NN) without the trend term for each test
# year 2022-2024, with the same training windows as rolling_evaluation.Rmd,
# and gets paired bootstrap 95% CIs (2,000 draws).
# Run from the repository root:  Rscript analysis/notrend_check.R
# Writes data/shared/results_r/notrend_scores.csv and notrend_coefs.csv.

suppressMessages(library(dplyr))

rp <- read.csv("data/shared/region_panel.csv",
               colClasses = c(health_region = "character")) |>
  mutate(r = 1000 * Y / B, x = log1p(r))
w <- readRDS("data/shared/networks_r/weights.rds")
W <- list(border = w$main$W_border, knn = w$main$W_knn)
codes <- rownames(W$border)
years <- 2013:2024

i_row <- match(rp$health_region, codes)
j_col <- match(rp$year, years)
to_matrix <- function(v) {
  m <- matrix(NA_real_, length(codes), length(years))
  m[cbind(i_row, j_col)] <- v
  m
}
x_mat <- to_matrix(rp$x)
r_mat <- to_matrix(rp$r)
lag_x <- cbind(NA, x_mat[, -length(years)])

model_data <- function(Wm, test_year) {
  nbr <- Wm %*% lag_x
  rp |>
    mutate(own_lag = lag_x[cbind(i_row, j_col)],
           nbr = nbr[cbind(i_row, j_col)],
           trend = year - 2014) |>
    filter(year >= 2014, year <= test_year) |>
    mutate(train = year < test_year,
           Z = (nbr - mean(nbr[train])) / sd(nbr[train]))
}

fit_predict <- function(Wm, with_z, with_trend, test_year) {
  rhs <- c("own_lag", if (with_z) "Z", "uf", if (with_trend) "trend",
           "offset(log(B))")
  d <- model_data(Wm, test_year)
  fit <- MASS::glm.nb(reformulate(rhs, "Y"), data = d[d$train, ])
  test <- d[!d$train, ]
  test <- test[match(codes, test$health_region), ]
  list(r_hat = 1000 * unname(predict(fit, newdata = test, type = "response")) /
         test$B,
       converged = fit$converged, coef = coef(fit), se = sqrt(diag(vcov(fit))))
}

wrmse <- function(r, r_hat, B) sqrt(sum(B * (r - r_hat)^2) / sum(B))
saved <- read.csv("data/shared/results_r/rolling_scores.csv")

set.seed(527)
n <- length(codes)
scores <- list()
coefs <- list()
for (ty in 2022:2024) {
  truth <- rp[rp$year == ty, ]
  truth <- truth[match(codes, truth$health_region), ]
  P <- r_mat[, match(ty - 1, years)]  # persistence: last year's rate

  f <- list(M0 = fit_predict(W$border, FALSE, TRUE, ty),
            M0_nt = fit_predict(W$border, FALSE, FALSE, ty),
            M1_border_nt = fit_predict(W$border, TRUE, FALSE, ty),
            M1_knn_nt = fit_predict(W$knn, TRUE, FALSE, ty))
  stopifnot(all(sapply(f, `[[`, "converged")))
  preds <- c(list(P = P), lapply(f, `[[`, "r_hat"))

  score <- function(idx) {
    s <- sapply(preds, function(p) wrmse(truth$r[idx], p[idx], truth$B[idx]))
    c(s,
      trend_gain = s[["M0"]] - s[["M0_nt"]],          # > 0: dropping trend helps
      G_M0_nt = s[["P"]] - s[["M0_nt"]],              # > 0: M0 no-trend beats P
      T_border_nt = s[["M0_nt"]] - s[["M1_border_nt"]],
      T_knn_nt = s[["M0_nt"]] - s[["M1_knn_nt"]])
  }
  est <- score(seq_len(n))

  # P and M0 must match rolling_evaluation.Rmd
  for (s in c("P", "M0")) {
    stopifnot(abs(est[[s]] - saved$estimate[saved$test_year == ty &
                                              saved$statistic == s]) < 1e-8)
  }

  b <- t(replicate(2000, score(sample.int(n, n, replace = TRUE))))
  scores[[as.character(ty)]] <- data.frame(
    test_year = ty, statistic = names(est), estimate = est,
    ci_low = apply(b, 2, quantile, 0.025),
    ci_high = apply(b, 2, quantile, 0.975), row.names = NULL)
  coefs[[as.character(ty)]] <- data.frame(
    test_year = ty,
    trend = f$M0$coef[["trend"]], trend_se = f$M0$se[["trend"]],
    own_lag_with_trend = f$M0$coef[["own_lag"]],
    own_lag_no_trend = f$M0_nt$coef[["own_lag"]],
    gamma_border_nt = f$M1_border_nt$coef[["Z"]],
    gamma_border_nt_se = f$M1_border_nt$se[["Z"]],
    gamma_knn_nt = f$M1_knn_nt$coef[["Z"]],
    gamma_knn_nt_se = f$M1_knn_nt$se[["Z"]])
}

scores <- do.call(rbind, scores)
coefs <- do.call(rbind, coefs)
write.csv(scores, "data/shared/results_r/notrend_scores.csv", row.names = FALSE)
write.csv(coefs, "data/shared/results_r/notrend_coefs.csv", row.names = FALSE)
print(scores, digits = 4, row.names = FALSE)
print(coefs, digits = 4, row.names = FALSE)
