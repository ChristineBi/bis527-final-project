# Methods 6.4, equations 22-26. Run from the repository root.
stopifnot(requireNamespace("MASS", quietly = TRUE))
out <- "results_final"
dir.create(out, showWarnings = FALSE)
RNGkind("Mersenne-Twister", "Inversion", "Rejection")

w <- readRDS("data/shared/networks_r/weights.rds")
W <- list(border = w$main$W_border, knn = w$main$W_knn)
ids <- rownames(W$border)

nodes <- read.csv("data/shared/networks_r/nodes.csv",
                  colClasses = c(health_region = "character"))
d <- read.csv("data/shared/region_panel.csv",
              colClasses = c(health_region = "character"))
A <- lapply(W, function(z) (z > 0) * 1)

stopifnot(
  length(ids) == 450,
  identical(ids, nodes$health_region),
  identical(ids, rownames(W$knn)),
  nrow(d) == 5400,
  !anyDuplicated(d[c("health_region", "year")]),
  all(d$B > 0), all(d$Y >= 0)
)
for (g in A) {
  stopifnot(isSymmetric(g), all(diag(g) == 0))
}
stopifnot(
  sum(A$border) / 2 == 1248,
  sum(A$knn) / 2 == 1339,
  sum(A$border * A$knn) / 2 == 1024
)

# Align observations and networks; construct own lag.
i <- match(d$health_region, ids)
j <- match(d$year, 2013:2024)
stopifnot(!anyNA(i), !anyNA(j))

x <- matrix(NA_real_, 450, 12)
x[cbind(i, j)] <- log1p(1000 * d$Y / d$B)
stopifnot(!anyNA(x))
lag_x <- cbind(NA_real_, x[, -12])

d$own_lag <- lag_x[cbind(i, j)]
d$trend <- d$year - 2014
d$uf <- factor(d$uf)
train <- d$year >= 2014 & d$year <= 2021

# Mean neighbor log-rate, standardized within the training period.
# Regions with no eligible neighbors receive Z = 0.
neighbor_z <- function(g) {
  degree <- rowSums(g)
  raw <- (g %*% lag_x) / pmax(degree, 1)
  value <- raw[cbind(i, j)]
  eligible <- degree[i] > 0
  
  mu <- mean(value[train & eligible])
  sig <- sd(value[train & eligible])
  stopifnot(is.finite(sig), sig > 0)
  
  z <- (value - mu) / sig
  z[!eligible] <- 0
  z
}
Z <- lapply(A, neighbor_z)

# Confirm agreement with the two real 2022 M1 models in Part 1.
reference <- read.csv(
  "data/shared/results_r/rolling_placebo_results.csv"
)
for (nm in names(A)) {
  dd <- d
  dd$Z <- Z[[nm]]
  f <- MASS::glm.nb(
    Y ~ own_lag + Z + uf + trend + offset(log(B)),
    data = dd[train, ], control = glm.control(maxit = 100)
  )
  expected <- unique(reference$real_gamma[
    reference$test_year == 2022 & reference$network == nm
  ])
  stopifnot(
    f$converged, length(expected) == 1,
    abs(coef(f)["Z"] - expected) < 1e-6
  )
}

# Degree-preserving swaps of EXTRA edges only.
# Proposed links cannot overlap the fixed network.
swap_extra <- function(g, fixed, seed) {
  set.seed(seed)
  original <- g
  e <- which(upper.tri(g) & g == 1, arr.ind = TRUE)
  m <- nrow(e)
  accepted <- 0L
  
  for (it in seq_len(10 * m)) {
    k <- sample.int(m, 2)
    a <- e[k[1], 1]; b <- e[k[1], 2]
    c <- e[k[2], 1]; dd <- e[k[2], 2]
    if (runif(1) < .5) {
      tmp <- c; c <- dd; dd <- tmp
    }
    if (
      a == dd || c == b ||
      g[a, dd] == 1 || g[c, b] == 1 ||
      fixed[a, dd] == 1 || fixed[c, b] == 1
    ) next
    
    g[a, b] <- g[b, a] <- g[c, dd] <- g[dd, c] <- 0
    g[a, dd] <- g[dd, a] <- g[c, b] <- g[b, c] <- 1
    e[k[1], ] <- c(a, dd)
    e[k[2], ] <- c(c, b)
    accepted <- accepted + 1L
  }
  
  stopifnot(
    isSymmetric(g), all(diag(g) == 0),
    all(rowSums(g) == rowSums(original)),
    sum(g * fixed) == 0
  )
  list(
    A = g, accepted = accepted,
    changed = 1 - sum(g * original) / sum(original)
  )
}

settings <- data.frame(
  extra = c("knn", "border"),
  fixed = c("border", "knn"),
  seed_base = c(20000L, 30000L)
)

rows <- list()
for (q in seq_len(nrow(settings))) {
  extra <- settings$extra[q]
  fixed <- settings$fixed[q]
  unique_A <- A[[extra]] * (1 - A[[fixed]])
  
  dd <- d
  dd$Z_fixed <- Z[[fixed]]
  
  for (b in 0:199) {
    seed <- if (b == 0) NA_integer_ else settings$seed_base[q] + b
    
    g <- if (b == 0) {
      list(A = unique_A, accepted = 0L, changed = 0)
    } else {
      swap_extra(unique_A, A[[fixed]], seed)
    }
    
    dd$Z_extra <- neighbor_z(g$A)
    fit <- MASS::glm.nb(
      Y ~ own_lag + Z_fixed + Z_extra + uf + trend + offset(log(B)),
      data = dd[train, ], control = glm.control(maxit = 100)
    )
    co <- summary(fit)$coefficients["Z_extra", ]
    stopifnot(
      fit$converged, is.finite(fit$theta), is.finite(co[1])
    )
    
    rows[[length(rows) + 1L]] <- data.frame(
      extra = extra, fixed = fixed,
      replicate_id = b, seed = seed,
      unique_edges = sum(unique_A) / 2,
      nonisolates = sum(rowSums(unique_A) > 0),
      gamma2 = unname(co[1]), se = unname(co[2]),
      converged = fit$converged,
      accepted_swaps = g$accepted,
      changed_fraction = g$changed
    )
    
    if (b %% 50 == 0 || b == 199) {
      message(extra, " given ", fixed, "  ", b, "/199")
    }
  }
}

draws <- do.call(rbind, rows)
write.csv(
  draws, file.path(out, "h6_draws.csv"), row.names = FALSE
)

result <- do.call(rbind, lapply(settings$extra, function(nm) {
  z <- draws[draws$extra == nm, ]
  real <- z[z$replicate_id == 0, ]
  null <- z[z$replicate_id > 0, ]
  n_ge <- sum(null$gamma2 >= real$gamma2)
  
  data.frame(
    extra = nm, fixed = real$fixed,
    unique_edges = real$unique_edges,
    nonisolates = real$nonisolates,
    gamma2 = real$gamma2,
    rate_ratio = exp(real$gamma2),
    median_placebo_gamma2 = median(null$gamma2),
    n_ge = n_ge,
    rank_p = (1 + n_ge) / 200,
    min_changed_fraction = min(null$changed_fraction)
  )
}))

write.csv(
  result, file.path(out, "Table2_H6.csv"), row.names = FALSE
)
capture.output(
  sessionInfo(), file = file.path(out, "H6_sessionInfo.txt")
)
print(result, row.names = FALSE, digits = 5)