# ---------------------------------------------------------------------------
# Reliability (P2 item 8) — product-limit (Survival), Life Distribution,
# Fit Life by X, Fit Parametric Survival, Fit Proportional Hazards and the
# reliability planning calculators.
#
# Observed (string table, sample tables in Samples/Data/Reliability, builtin
# scripts Resources/Builtins/Reliability_*.jsl):
#   * platform grammar `Y(:Time)` / interval `Y(:YLow, :YHigh)`, `Censor(:C)`,
#     `Censor Code(1)` (the value that marks a censored row), `Freq(:F)`,
#     `Grouping(:G)`, `Distribution(Weibull|LogNormal|…)`, `Fit All`,
#     `Confidence Interval Method(Wald|Likelihood)`, `Interval Type(Pointwise|
#     Simultaneous)`, `Relationship(…)`;
#   * product-limit report: Number failed, Number censored, Quantiles
#     (Median Time, 25% Failures, 75% Failures), Tests Between Groups
#     (Log-Rank, Wilcoxon), the rows Survival / Failure / SurvStdErr / At Risk,
#     pointwise limits, simultaneous ("Nair") limits, the Bias flag on the mean;
#   * Life Distribution report: Nonparametric Estimate, Parametric Estimate -
#     <distribution> (Parameter, Estimate, Std Error, Lower 95%, Upper 95%),
#     Covariance Matrix, the Distribution / Quantile / Hazard / Density
#     Profilers, Statistics (Fitting <dist>, -2Loglikelihood, Convergence),
#     Model Comparisons (Distribution, -2Loglikelihood, AICc, BIC, Number of
#     Parameters), distributions Weibull, Lognormal, Loglogistic, Frechet,
#     Exponential, Normal, SEV, Logistic, LEV;
#   * Fit Life by X: Nested Model Tests (No Effect, Regression, Location,
#     Location and Scale), Acceleration Factor, the relationships Arrhenius
#     Kelvin/Celsius/Fahrenheit, Voltage, Linear, Log, Reciprocal, Sqrt,
#     Box-Cox and Custom;
#   * Fit Parametric Survival: whole model test, Parameter Estimates, Effect
#     Likelihood Ratio Tests, Effect Wald Tests;
#   * Fit Proportional Hazards: Whole Model Test (Reduced / Full / Difference
#     LogLikelihood, ChiSquare), Number of Events, Number of Censorings, Total
#     Number, Parameter Estimates, Effect Likelihood Ratio Tests, Effect Wald
#     Tests, Risk Ratios (per unit change, over the entire range, level pairs),
#     Baseline Survival at mean;
#   * planning: the Observed formulas of Reliability_Nonparametric_
#     Demonstration.jsl, Reliability_Parametric_Demonstration.jsl,
#     Reliability_Life_Testing.jsl and Reliability_Life_Reference.jsl.
# Inferred (not documented in the installed tree): the tie approximation of
# the partial likelihood (Breslow by default, Efron available), the log-log
# transformation of the product-limit limits with Nair's equal-precision
# critical value c = quantile(Normal, 1 - alpha/4) for the simultaneous band,
# the restricted mean and its standard error, the per-level models of Fit Life
# by X, the delta-method intervals of the profilers, and the label order of
# the derived Weibull parameters. Threshold (TH), zero-inflated (ZI),
# defective-subpopulation (DS), Generalized Gamma and Weibayes distributions,
# Bayesian estimation, Competing Cause, Recurrence, Reliability Growth,
# Degradation and Reliability Forecast are deferred (see docs/specs/
# Statistics.md §12).
# ---------------------------------------------------------------------------
# Censored data -------------------------------------------------------------------
"""
    CensoredSample

A reliability response reduced to what the platforms need: the representative
`time` of every row, its `lower` / `upper` bounds (`-Inf` / `Inf` when the
observation is not interval bounded), the `kind` of the observation
(`:exact`, `:right`, `:left` or `:interval`), the integer frequency `freq` and
the source `rows` of the table.
"""
struct CensoredSample
    time::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
    kind::Vector{Symbol}
    freq::Vector{Int}
    rows::Vector{Int}
end

_num_or_nothing(v) = (v isa Real && isfinite(v)) ? Float64(v) : nothing

# The censor column value marks a censored observation: numeric and text codes
# are both accepted (the reference allows any column type for the code).
function _same_censor(v, code)
    v === missing && return false
    v isa Real && return isfinite(v) && v == Float64(code)
    return string(v) == string(code)
end

function _freq_name(dt::DataTable, freq)
    freq === nothing && return nothing
    name = Symbol(freq)
    has_column(dt, name) || throw(ArgumentError("Unknown frequency column $name."))
    return name
end

"""
    reliability_data(dt, y; censor = nothing, censor_code = 1, freq = nothing) -> CensoredSample

Read a reliability response from `dt`. `y` is one column name (times) or a
two-element tuple / vector `(lower, upper)` for interval data. With one
column, every row whose `censor` column equals `censor_code` is right censored
(the reference's `Censor Code`, default 1) and every other row is an exact
failure. With two columns a missing lower bound is left censoring at the upper
bound, a missing upper bound is right censoring at the lower bound, equal
bounds are exact, and two ordered bounds are interval censored (Inferred — the
reference expresses its interval format through the `Censor Code` column).
`freq` names an integer frequency column. Rows with missing response or
frequency are dropped.
"""
function reliability_data(dt::DataTable, y; censor = nothing, censor_code = 1,
                          freq = nothing)
    fname = _freq_name(dt, freq)
    names = y isa Union{Tuple,AbstractVector} ? collect(y) : Any[y]
    length(names) in (1, 2) || throw(ArgumentError(
        "A reliability response is one time column or two interval columns, got $(length(names))."))
    tname = Symbol(names[1])
    has_column(dt, tname) || throw(ArgumentError("Unknown response column $tname."))
    hiname = length(names) == 2 ? Symbol(names[2]) : nothing
    hiname === nothing || has_column(dt, hiname) ||
        throw(ArgumentError("Unknown response column $hiname."))
    cname = censor === nothing ? nothing : Symbol(censor)
    cname === nothing || has_column(dt, cname) ||
        throw(ArgumentError("Unknown censor column $cname."))
    time = Float64[]; lower = Float64[]; upper = Float64[]; kind = Symbol[]
    freqv = Int[]; rows = Int[]
    for i in 1:QFData.n_rows(dt)
        w = fname === nothing ? 1.0 : _num_or_nothing(column(dt, fname).data[i])
        w === nothing && continue
        (w >= 1 && isinteger(w)) || throw(ArgumentError(
            "Frequency counts must be positive integers, got $w in row $i."))
        lo = _num_or_nothing(column(dt, tname).data[i])
        hi = hiname === nothing ? nothing : _num_or_nothing(column(dt, hiname).data[i])
        k = nothing; t = NaN
        if hiname === nothing
            lo === nothing && continue
            t = lo
            if cname !== nothing && _same_censor(column(dt, cname).data[i], censor_code)
                k = :right; push!(lower, lo); push!(upper, Inf)
            else
                k = :exact; push!(lower, lo); push!(upper, lo)
            end
        elseif lo === nothing && hi === nothing
            continue
        elseif lo === nothing
            k = :left; t = hi; push!(lower, -Inf); push!(upper, hi)
        elseif hi === nothing
            k = :right; t = lo; push!(lower, lo); push!(upper, Inf)
        elseif hi == lo
            k = :exact; t = lo; push!(lower, lo); push!(upper, lo)
        elseif hi < lo
            throw(ArgumentError("Row $i has an upper bound below its lower bound."))
        else
            k = :interval; t = (lo + hi) / 2; push!(lower, lo); push!(upper, hi)
        end
        push!(time, t); push!(kind, k); push!(freqv, Int(w)); push!(rows, i)
    end
    isempty(rows) && throw(ArgumentError("No complete reliability observations in the table."))
    return CensoredSample(time, lower, upper, kind, freqv, rows)
end

reliability_data(dt::DataTable, y::Union{Symbol,AbstractString}; kw...) =
    reliability_data(dt, Any[y]; kw...)

function _subset_sample(cs::CensoredSample, mask::AbstractVector{Bool})
    idx = findall(mask)
    return CensoredSample(cs.time[idx], cs.lower[idx], cs.upper[idx], cs.kind[idx],
                          cs.freq[idx], cs.rows[idx])
end

_is_failure(k::Symbol) = k !== :right

# ---------------------------------------------------------------------------
# Product-limit (Survival platform)
# ---------------------------------------------------------------------------
"""
    ProductLimitRow

One row of the product-limit table: the interval `(lower_time, time]`, the
counts (`at_risk`, `nevents`, `ncensored`), the estimates `survival` and
`failure`, the Greenwood standard error `stderr` of the survival estimate, and
the pointwise (`ci_low`, `ci_high`) and simultaneous (`s_low`, `s_high`)
confidence limits.
"""
Base.@kwdef struct ProductLimitRow
    lower_time::Float64
    time::Float64
    at_risk::Int
    nevents::Int
    ncensored::Int
    survival::Float64
    failure::Float64
    stderr::Float64
    ci_low::Float64
    ci_high::Float64
    s_low::Float64
    s_high::Float64
end

"""
    ProductLimitGroup

One group of the product-limit report: the counts, the restricted `mean` with
its standard error (`mean_biased` marks the reference's "Biased" flag, set when
the largest observed time is censored), the quartile times (the reference's
"Median Time", "25% Failures" and "75% Failures") with their limits, and the
per-time `rows` of the table.
"""
Base.@kwdef struct ProductLimitGroup
    name::String
    n::Int
    n_failed::Int
    n_censored::Int
    mean::Float64
    mean_stderr::Float64
    mean_lower::Float64
    mean_upper::Float64
    mean_biased::Bool
    median::Float64
    median_lower::Float64
    median_upper::Float64
    q25::Float64
    q25_lower::Float64
    q25_upper::Float64
    q75::Float64
    q75_lower::Float64
    q75_upper::Float64
    rows::Vector{ProductLimitRow}
end

"""
    GroupTest

One row of the reference "Tests Between Groups" table (`Test`, `ChiSquare`,
`DF`, `Prob>ChiSq`).
"""
Base.@kwdef struct GroupTest
    test::String
    chisq::Float64
    df::Int
    p::Float64
end

"""
    ProductLimitResult

The `Survival` platform report: one `ProductLimitGroup` per level of the
grouping column plus the between-group `tests` (Log-Rank and Wilcoxon).
"""
Base.@kwdef struct ProductLimitResult
    response::String
    level::Float64
    interval_type::Symbol
    groups::Vector{ProductLimitGroup}
    tests::Vector{GroupTest}
    warnings::Vector{String}
end

# Kaplan-Meier estimate with frequency weights.
function _km_rows(times::Vector{Float64}, censored::Vector{Bool}, w::Vector{Int},
                  level::Float64, interval_type::Symbol)
    order = sortperm(times)
    t = times[order]; cens = censored[order]; wt = w[order]
    n = length(t)
    uniq = Float64[]; nar = Int[]; ne = Int[]; ncen = Int[]
    atrisk = sum(wt)
    i = 1
    while i <= n
        j = i
        while j < n && t[j + 1] == t[i]
            j += 1
        end
        d = 0; cc = 0
        for k in i:j
            cens[k] ? (cc += wt[k]) : (d += wt[k])
        end
        push!(uniq, t[i]); push!(nar, atrisk); push!(ne, d); push!(ncen, cc)
        atrisk -= d + cc
        i = j + 1
    end
    zpoint = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    # Nair's equal-precision critical value: the alpha-quantile of the
    # supremum of a Brownian motion, quantile(Normal, 1 - alpha/4) (Inferred).
    zsim = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 4)
    rows = ProductLimitRow[]
    S = 1.0; gw = 0.0
    for r in eachindex(uniq)
        d = ne[r]; nr = nar[r]
        if d > 0
            nr > d ? (gw += d / (nr * (nr - d))) : (gw = Inf)
            S *= 1 - d / nr
        end
        gse = sqrt(gw)                                   # Greenwood: standard error of log S
        se = (S > 0 && isfinite(gse)) ? S * gse : 0.0   # the report's SurvStdErr: standard error of S
        lo = hi = slo = shi = NaN
        if 0 < S < 1 && isfinite(gse)
            l = log(-log(S))
            a = zpoint * gse / log(S)
            lo = exp(-exp(l - a)); hi = exp(-exp(l + a))
            a2 = zsim * gse / log(S)
            slo = exp(-exp(l - a2)); shi = exp(-exp(l + a2))
        elseif S <= 0
            lo = hi = slo = shi = 0.0
        end
        push!(rows, ProductLimitRow(lower_time = r == 1 ? 0.0 : uniq[r - 1],
                                    time = uniq[r], at_risk = nr, nevents = d,
                                    ncensored = ncen[r], survival = S, failure = 1 - S,
                                    stderr = se, ci_low = lo, ci_high = hi,
                                    s_low = slo, s_high = shi))
    end
    return rows
end

# The reference's quantile summary: the smallest time at which the survival has
# dropped to `target`, with the standard limits (lower: first time whose upper
# limit reaches the target, upper: first time whose lower limit does).
function _pl_quantile(rows::Vector{ProductLimitRow}, target::Float64, which::Symbol = :estimate)
    for r in rows
        v = which === :estimate ? r.survival :
            which === :lower ? r.ci_low : r.ci_high
        isfinite(v) && v <= target && return r.time
    end
    return NaN
end

# Restricted mean: the area under the product-limit curve up to the largest
# observed time, with the standard error of Klein & Moeschberger (Inferred).
function _pl_mean(rows::Vector{ProductLimitRow}, level::Float64)
    k = length(rows)
    k == 0 && return (NaN, NaN, NaN, NaN, false)
    A = zeros(k)
    tail = 0.0
    for i in k:-1:1
        tnext = i == k ? rows[i].time : rows[i + 1].time
        A[i] = tail + rows[i].survival * (tnext - rows[i].time)
        tail = A[i]
    end
    m = rows[1].time + A[1]
    v = 0.0
    for i in 1:k
        d = rows[i].nevents; nr = rows[i].at_risk
        d > 0 || continue
        nr > d || continue                 # the last time with n = d has no area beyond it
        v += A[i]^2 * d / (nr * (nr - d))
    end
    se = sqrt(v)
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    lo = isfinite(se) ? m - z * se : NaN
    hi = isfinite(se) ? m + z * se : NaN
    return (m, se, lo, hi, rows[end].ncensored > 0)
end

# Weighted k-sample rank tests: `weight` is :logrank (unit weights) or
# :wilcoxon (the generalized Wilcoxon / Gehan test, weights = number at risk).
function _rank_tests(times::Vector{Float64}, censored::Vector{Bool}, w::Vector{Int},
                     grp::Vector{Int}, k::Int, level::Float64)
    zlog = zeros(k - 1); Vlog = zeros(k - 1, k - 1)
    zwil = zeros(k - 1); Vwil = zeros(k - 1, k - 1)
    evtimes = sort(unique(times[findall(!, censored)]))
    for te in evtimes
        nar = zeros(k); d = zeros(k)
        for i in eachindex(times)
            times[i] >= te || continue
            nar[grp[i]] += w[i]
            (!censored[i] && times[i] == te) && (d[grp[i]] += w[i])
        end
        n = sum(nar); dd = sum(d)
        (dd == 0 || n <= 1) && continue
        p = nar ./ n
        V = (dd * (n - dd) / (n - 1)) .* (LinearAlgebra.Diagonal(p) .- p * p')
        for a in 1:(k - 1)
            e = dd * p[a]
            zlog[a] += d[a] - e
            zwil[a] += n * (d[a] - e)
            for b in 1:(k - 1)
                Vlog[a, b] += V[a, b]
                Vwil[a, b] += n^2 * V[a, b]
            end
        end
    end
    out = GroupTest[]
    for (name, z, V) in (("Log-Rank", zlog, Vlog), ("Wilcoxon", zwil, Vwil))
        chi = NaN
        try
            chi = max(0.0, (z' * (V \ z))[1])
        catch
            chi = NaN
        end
        df = k - 1
        p = isnan(chi) ? NaN : Distributions.ccdf(Distributions.Chisq(df), chi)
        push!(out, GroupTest(name, chi, df, p))
    end
    return out
end

"""
    product_limit(dt, y; censor = nothing, censor_code = 1, freq = nothing,
                  by = nothing, level = 0.95, interval_type = :pointwise) -> ProductLimitResult

The reference Survival platform (report title "Product-Limit Survival Fit"):
the Kaplan-Meier estimate per group, the quantile summary (median, 25% and 75%
failures), the restricted mean, and the Log-Rank and Wilcoxon tests between
groups. `by` names the grouping column; without it a single group is fitted.
`interval_type` selects the confidence limits of the survival estimates
(`:pointwise`, or `:simultaneous` for Nair's equal-precision band).
Interval-censored responses are rejected (they belong to the Life
Distribution platform).
"""
function product_limit(dt::DataTable, y; censor = nothing, censor_code = 1,
                       freq = nothing, by = nothing, level::Real = 0.95,
                       interval_type::Symbol = :pointwise)
    level = _check_level(level)
    interval_type in (:pointwise, :simultaneous) || throw(ArgumentError(
        "interval_type must be :pointwise or :simultaneous, got :$interval_type."))
    cs = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    for (i, k) in enumerate(cs.kind)
        k in (:exact, :right) || throw(ArgumentError(
            "The product-limit estimate needs exact or right-censored times; row $(cs.rows[i]) is $k censored."))
    end
    gname = by === nothing ? nothing : Symbol(by)
    gname !== nothing && !has_column(dt, gname) &&
        throw(ArgumentError("Unknown grouping column $gname."))
    warnings = String[]
    if gname === nothing
        labels = [""]
        grp = ones(Int, length(cs.rows))
    else
        raw = Any[column(dt, gname).data[i] for i in cs.rows]
        keep = .!ismissing.(raw)
        if !all(keep)
            push!(warnings, "Rows with a missing $(gname) value were excluded.")
            cs = _subset_sample(cs, keep)
            raw = raw[keep]
        end
        uniq = Any[]
        for v in raw
            v in uniq || push!(uniq, v)
        end
        uniq = try
            sort(uniq)
        catch
            sort(uniq; by = string)
        end
        labels = String[string(v) for v in uniq]
        grp = Int[findfirst(==(v), uniq) for v in raw]
    end
    k = length(labels)
    censored = Bool[cs.kind[i] === :right for i in eachindex(cs.time)]
    groups = ProductLimitGroup[]
    for g in 1:k
        mask = grp .== g
        tg = cs.time[mask]; cg = censored[mask]; wg = cs.freq[mask]
        if !any(!, cg)
            push!(warnings, "Group $(labels[g]) has no failures.")
        end
        rows = _km_rows(tg, cg, wg, level, interval_type)
        m, mse, mlo, mhi, biased = _pl_mean(rows, level)
        med = _pl_quantile(rows, 0.5)
        q25 = _pl_quantile(rows, 0.75)
        q75 = _pl_quantile(rows, 0.25)
        push!(groups, ProductLimitGroup(
            name = labels[g], n = sum(wg), n_failed = sum(wg[findall(!, cg)]),
            n_censored = sum(wg[findall(identity, cg)]),
            mean = m, mean_stderr = mse, mean_lower = mlo, mean_upper = mhi,
            mean_biased = biased,
            median = med, median_lower = _pl_quantile(rows, 0.5, :lower),
            median_upper = _pl_quantile(rows, 0.5, :upper),
            q25 = q25, q25_lower = _pl_quantile(rows, 0.75, :lower),
            q25_upper = _pl_quantile(rows, 0.75, :upper),
            q75 = q75, q75_lower = _pl_quantile(rows, 0.25, :lower),
            q75_upper = _pl_quantile(rows, 0.25, :upper),
            rows = rows))
    end
    tests = k > 1 ? _rank_tests(cs.time, censored, cs.freq, grp, k, level) : GroupTest[]
    return ProductLimitResult(response = string(y), level = level,
                              interval_type = interval_type, groups = groups,
                              tests = tests, warnings = warnings)
end

# ---------------------------------------------------------------------------
# Life Distribution — parametric fits of censored lifetimes
# ---------------------------------------------------------------------------
# Every family is a location-scale family of a standardized variable Z:
# log-location-scale (z = (log t - μ)/σ) for the positive-lifetime families
# Weibull (SEV kernel), Lognormal (Normal), Loglogistic (Logistic) and Frechet
# (LEV), and location-scale (z = (t - μ)/σ) for Normal, SEV, Logistic and LEV.
# The Exponential is the Weibull with σ fixed at 1 (θ = exp μ).
struct LifeFamily{F1,F2,F3,F4,F5}
    key::Symbol
    label::String
    log_scale::Bool
    fixed_sigma::Float64          # 0 = free scale
    logf::F1                      # z -> log density of Z
    dlogf::F2                     # z -> d/dz log f(z)
    cdf::F3                       # z -> F(z)
    logsf::F4                     # z -> log S(z)
    quantile::F5                  # p -> z_p
end

const _EULER = Float64(Base.MathConstants.eulergamma)

_sev_logf(z) = z - exp(z)
_sev_dlogf(z) = 1 - exp(z)
_sev_cdf(z) = -expm1(-exp(z))
_sev_logsf(z) = -exp(z)
_sev_quantile(p) = log(-log1p(-p))
_lev_logf(z) = -z - exp(-z)
_lev_dlogf(z) = exp(-z) - 1
_lev_cdf(z) = exp(-exp(-z))
_lev_logsf(z) = log(-expm1(-exp(-z)))
_lev_quantile(p) = -log(-log(p))
_nor_logf(z) = -0.5 * z^2 - 0.5 * log(2π)
_nor_dlogf(z) = -z
_nor_cdf(z) = Distributions.cdf(Distributions.Normal(), z)
_nor_logsf(z) = Distributions.logccdf(Distributions.Normal(), z)
_nor_quantile(p) = Distributions.quantile(Distributions.Normal(), p)
_lgs_logf(z) = -abs(z) - 2 * log1p(exp(-abs(z)))
_lgs_dlogf(z) = -tanh(z / 2)
_lgs_cdf(z) = 1 / (1 + exp(-z))
_lgs_logsf(z) = -log1p(exp(z))
_lgs_quantile(p) = log(p / (1 - p))

const _LIFE_FAMILIES = Dict{Symbol,LifeFamily}(
    :lognormal   => LifeFamily(:lognormal, "Lognormal", true, 0.0, _nor_logf, _nor_dlogf, _nor_cdf, _nor_logsf, _nor_quantile),
    :weibull     => LifeFamily(:weibull, "Weibull", true, 0.0, _sev_logf, _sev_dlogf, _sev_cdf, _sev_logsf, _sev_quantile),
    :loglogistic => LifeFamily(:loglogistic, "Loglogistic", true, 0.0, _lgs_logf, _lgs_dlogf, _lgs_cdf, _lgs_logsf, _lgs_quantile),
    :frechet     => LifeFamily(:frechet, "Frechet", true, 0.0, _lev_logf, _lev_dlogf, _lev_cdf, _lev_logsf, _lev_quantile),
    :exponential => LifeFamily(:exponential, "Exponential", true, 1.0, _sev_logf, _sev_dlogf, _sev_cdf, _sev_logsf, _sev_quantile),
    :normal      => LifeFamily(:normal, "Normal", false, 0.0, _nor_logf, _nor_dlogf, _nor_cdf, _nor_logsf, _nor_quantile),
    :sev         => LifeFamily(:sev, "SEV", false, 0.0, _sev_logf, _sev_dlogf, _sev_cdf, _sev_logsf, _sev_quantile),
    :logistic    => LifeFamily(:logistic, "Logistic", false, 0.0, _lgs_logf, _lgs_dlogf, _lgs_cdf, _lgs_logsf, _lgs_quantile),
    :lev         => LifeFamily(:lev, "LEV", false, 0.0, _lev_logf, _lev_dlogf, _lev_cdf, _lev_logsf, _lev_quantile),
)

# Menu order of the reference Life Distribution platform.
const _LIFE_ORDER = [:lognormal, :weibull, :loglogistic, :frechet, :exponential,
                     :normal, :sev, :logistic, :lev]

function _life_family(key::Symbol)
    haskey(_LIFE_FAMILIES, key) || throw(ArgumentError(
        "Unknown life distribution :$key; see life_families()."))
    return _LIFE_FAMILIES[key]
end

# Time-scale functions ------------------------------------------------------------
function _life_cdf(fam::LifeFamily, t::Float64, μ::Float64, σ::Float64)
    if fam.log_scale
        t <= 0 && return 0.0
        return fam.cdf((log(t) - μ) / σ)
    end
    return fam.cdf((t - μ) / σ)
end

function _life_logsf(fam::LifeFamily, t::Float64, μ::Float64, σ::Float64)
    if fam.log_scale
        t <= 0 && return 0.0
        return fam.logsf((log(t) - μ) / σ)
    end
    return fam.logsf((t - μ) / σ)
end

function _life_logpdf(fam::LifeFamily, t::Float64, μ::Float64, σ::Float64)
    if fam.log_scale
        t > 0 || return -Inf
        return fam.logf((log(t) - μ) / σ) - log(σ) - log(t)
    end
    return fam.logf((t - μ) / σ) - log(σ)
end

_life_quantile_time(fam::LifeFamily, p::Float64, μ::Float64, σ::Float64) =
    fam.log_scale ? exp(μ + σ * fam.quantile(p)) : μ + σ * fam.quantile(p)

_life_hazard(fam::LifeFamily, t::Float64, μ::Float64, σ::Float64) =
    exp(_life_logpdf(fam, t, μ, σ) - _life_logsf(fam, t, μ, σ))

# Mean time to failure; Inf when the family has no mean (Frechet and
# Loglogistic with σ ≥ 1 — the reference reports that MTTF does not exist).
function _life_mean(fam::LifeFamily, μ::Float64, σ::Float64)
    k = fam.key
    if fam.log_scale
        (k === :weibull || k === :exponential) &&
            return Distributions.mean(Distributions.Weibull(1 / σ, exp(μ)))
        k === :lognormal && return exp(μ + σ^2 / 2)
        k === :loglogistic && return σ < 1 ? exp(μ) * π * σ / sin(π * σ) : Inf
        return σ < 1 ? Distributions.mean(Distributions.Frechet(1 / σ, exp(μ))) : Inf
    end
    k === :sev && return μ - _EULER * σ
    k === :lev && return μ + _EULER * σ
    return μ
end

# Censored log-likelihood -----------------------------------------------------------
# Mixtures of the reference menu: `:none`; `:zi` (Zero Inflated — a mass p at
# time 0 and (1 − p)·F on the positive lifetimes); `:ds` (DS, defective
# subpopulation — a fraction p that eventually fails, S = 1 − p·F).
function _mix_cdf(fam::LifeFamily, mix::Symbol, t::Float64, μ::Float64, σ::Float64, p::Float64)
    mix === :none && return _life_cdf(fam, t, μ, σ)
    mix === :zi && return t < 0 ? 0.0 : p + (1 - p) * _life_cdf(fam, t, μ, σ)
    return p * _life_cdf(fam, t, μ, σ)
end

function _mix_logsf(fam::LifeFamily, mix::Symbol, t::Float64, μ::Float64, σ::Float64, p::Float64)
    mix === :none && return _life_logsf(fam, t, μ, σ)
    mix === :zi && return t < 0 ? 0.0 : log1p(-p) + _life_logsf(fam, t, μ, σ)
    return log1p(-p * _life_cdf(fam, t, μ, σ))
end

# Density of the continuous part (the zero-inflation atom is handled by the likelihood).
function _mix_logpdf(fam::LifeFamily, mix::Symbol, t::Float64, μ::Float64, σ::Float64, p::Float64)
    mix === :none && return _life_logpdf(fam, t, μ, σ)
    mix === :zi && return log1p(-p) + _life_logpdf(fam, t, μ, σ)
    return log(p) + _life_logpdf(fam, t, μ, σ)
end

function _mix_quantile(fam::LifeFamily, mix::Symbol, q::Float64, μ::Float64, σ::Float64, p::Float64)
    mix === :none && return _life_quantile_time(fam, q, μ, σ)
    if mix === :zi
        q <= p && return 0.0
        return _life_quantile_time(fam, (q - p) / (1 - p), μ, σ)
    end
    q >= p && return Inf
    return _life_quantile_time(fam, q / p, μ, σ)
end

function _mix_mean(fam::LifeFamily, mix::Symbol, μ::Float64, σ::Float64, p::Float64)
    mix === :none && return _life_mean(fam, μ, σ)
    mix === :zi && return (1 - p) * _life_mean(fam, μ, σ)
    return Inf                      # a defective subpopulation: part of the units never fail
end

_mix_hazard(fam::LifeFamily, mix::Symbol, t::Float64, μ::Float64, σ::Float64, p::Float64) =
    exp(_mix_logpdf(fam, mix, t, μ, σ, p) - _mix_logsf(fam, mix, t, μ, σ, p))

function _life_negll(fam::LifeFamily, cs::CensoredSample, μ::Float64, σ::Float64,
                     mix::Symbol = :none, p::Float64 = 0.0)
    (isfinite(μ) && isfinite(σ) && σ > 0) || return 1e300
    (mix === :none || 0 < p < 1) || return 1e300
    s = 0.0
    @inbounds for i in eachindex(cs.time)
        k = cs.kind[i]
        lp = if k === :exact
            (mix === :zi && cs.time[i] == 0) ? log(p) : _mix_logpdf(fam, mix, cs.time[i], μ, σ, p)
        elseif k === :right
            _mix_logsf(fam, mix, cs.lower[i], μ, σ, p)
        elseif k === :left
            log(_mix_cdf(fam, mix, cs.upper[i], μ, σ, p))
        else
            log(_mix_cdf(fam, mix, cs.upper[i], μ, σ, p) - _mix_cdf(fam, mix, cs.lower[i], μ, σ, p))
        end
        isfinite(lp) || return 1e300
        s += cs.freq[i] * lp
    end
    return -s
end

# Working-scale values of the failures (interval midpoints), for starting values.
function _life_start(fam::LifeFamily, cs::CensoredSample)
    vals = Float64[]
    for i in eachindex(cs.time)
        _is_failure(cs.kind[i]) || continue
        t = cs.time[i]
        fam.log_scale && t <= 0 && continue
        for _ in 1:cs.freq[i]
            push!(vals, fam.log_scale ? log(t) : t)
        end
    end
    isempty(vals) && throw(ArgumentError("$(fam.label): no usable failure times."))
    m = mean(vals)
    s = length(vals) > 1 ? std(vals) : 0.0
    s > 0 || (s = max(0.1 * abs(m), 0.1))
    nfail = sum(cs.freq[i] for i in eachindex(cs.time) if _is_failure(cs.kind[i]))
    n = sum(cs.freq)
    if nfail < n
        # with censoring, place the location so that the fraction failed by the
        # largest failure time matches the fitted distribution
        p = clamp(nfail / n, 0.01, 0.99)
        m = maximum(vals) - s * fam.quantile(p)
    end
    return (m, s)
end

# Central-difference Hessian of a scalar function.
function _fd_hessian_f(f::Function, θ::Vector{Float64}; rel::Float64 = 1e-4)
    k = length(θ)
    h = Float64[rel * max(1.0, abs(θ[i])) for i in 1:k]
    H = zeros(k, k)
    f0 = f(θ)
    for a in 1:k
        θp = copy(θ); θp[a] += h[a]
        θm = copy(θ); θm[a] -= h[a]
        H[a, a] = (f(θp) - 2 * f0 + f(θm)) / h[a]^2
        for b in (a + 1):k
            θpp = copy(θ); θpp[a] += h[a]; θpp[b] += h[b]
            θpm = copy(θ); θpm[a] += h[a]; θpm[b] -= h[b]
            θmp = copy(θ); θmp[a] -= h[a]; θmp[b] += h[b]
            θmm = copy(θ); θmm[a] -= h[a]; θmm[b] -= h[b]
            H[a, b] = H[b, a] = (f(θpp) - f(θpm) - f(θmp) + f(θmm)) / (4 * h[a] * h[b])
        end
    end
    return H
end

function _safe_inverse(H::Matrix{Float64})
    k = size(H, 1)
    k == 0 && return zeros(0, 0)
    try
        V = LinearAlgebra.inv(LinearAlgebra.Symmetric(H))
        all(isfinite, V) || return fill(NaN, k, k)
        return Matrix(V)
    catch
        return fill(NaN, k, k)
    end
end

# Profile-likelihood bound: expand from the estimate in direction `dir` until
# the profiled negative log-likelihood exceeds `target`, then bisect.
function _profile_bound(prof::Function, vhat::Float64, h::Float64, target::Float64, dir::Int)
    a = vhat
    step = h
    b = vhat + dir * step
    fb = prof(b)
    tries = 0
    while isfinite(fb) && fb < target && tries < 60
        a = b
        step *= 2
        b = a + dir * step
        fb = prof(b)
        tries += 1
    end
    isfinite(fb) || return NaN
    tries >= 60 && return dir > 0 ? Inf : -Inf
    for _ in 1:80
        m = (a + b) / 2
        fm = prof(m)
        if isfinite(fm) && fm < target
            a = m
        else
            b = m
        end
        abs(b - a) <= 1e-9 * max(1.0, abs(vhat)) && break
    end
    return (a + b) / 2
end

function _profile_minimum(f::Function, u0::Vector{Float64})
    isempty(u0) && return f(Float64[])
    res = Optim.optimize(f, u0, Optim.NelderMead(),
                         Optim.Options(iterations = 3000, f_calls_limit = 30_000,
                                       x_abstol = 1e-10, f_abstol = 1e-12))
    return Optim.minimum(res)
end

# Wald interval on the log scale for positive quantities, plain otherwise.
function _wald_interval(v::Float64, se::Float64, z::Float64; positive::Bool)
    (isfinite(se) && se >= 0) || return (NaN, NaN)
    if positive
        v > 0 || return (NaN, NaN)
        return (v * exp(-z * se / v), v * exp(z * se / v))
    end
    return (v - z * se, v + z * se)
end

function _logit_interval(p::Float64, se::Float64, z::Float64)
    (isfinite(se) && se >= 0) || return (NaN, NaN)
    (p <= 0 || p >= 1) && return (p, p)
    η = log(p / (1 - p))
    seη = se / (p * (1 - p))
    return (1 / (1 + exp(-(η - z * seη))), 1 / (1 + exp(-(η + z * seη))))
end

_logit(p) = log(p / (1 - p))
_logistic(x) = 1 / (1 + exp(-x))

# Result structs ------------------------------------------------------------------
"""
    LifeParameter

One row of the "Parametric Estimate" table: `parameter` label, `estimate`,
`stderr` (0 for a fixed parameter), and the `lower` / `upper` limits (Wald or
profile likelihood, see `LifeFit.ci_method`; equal to the value for a fixed
parameter).
"""
Base.@kwdef struct LifeParameter
    parameter::String
    estimate::Float64
    stderr::Float64
    lower::Float64
    upper::Float64
end

"""
    LifeFit

One fitted life distribution: the reported `parameters` (Weibull α / β for the
Weibull, θ = Scale for the Exponential, Location / Scale otherwise, plus the
Zero Inflation or Defective Proportion of a mixture), the internal location
`mu`, scale `sigma`, mixture proportion `p` (NaN without a mixture) and
`fixed` parameters, the `covariance` of the `free` parameters, the likelihood
summaries, the mean time to failure `mttf` (Inf when it does not exist) with
its delta-method standard error, and `converged`. `n` is the total frequency.
"""
Base.@kwdef struct LifeFit
    family::Symbol
    label::String
    mixture::Symbol = :none
    parameters::Vector{LifeParameter}
    mu::Float64
    sigma::Float64
    p::Float64 = NaN
    fixed::Dict{Symbol,Float64} = Dict{Symbol,Float64}()
    free::Vector{Symbol} = Symbol[:location, :scale]
    covariance::Matrix{Float64}
    covariance_names::Vector{String}
    n::Int
    n_params::Int
    loglik::Float64
    neg2loglik::Float64
    aicc::Float64
    bic::Float64
    mttf::Float64
    mttf_stderr::Float64
    converged::Bool
    level::Float64
    ci_method::Symbol
    warnings::Vector{String}
end

"""
    LifeComparisonRow

One row of the reference "Model Comparisons" table: `label`, `n_params`,
`neg2loglik`, `aicc`, `bic`.
"""
Base.@kwdef struct LifeComparisonRow
    family::Symbol
    label::String
    n_params::Int
    neg2loglik::Float64
    aicc::Float64
    bic::Float64
end

"""
    TurnbullRow

One innermost interval of the Turnbull nonparametric estimate for interval-
censored data: `(start, stop]`, its probability mass, the cumulative failure
probability and survival at `stop`, and the standard error of the failure
probability (NaN when the information matrix is singular or too large).
"""
Base.@kwdef struct TurnbullRow
    start::Float64
    stop::Float64
    probability::Float64
    failure::Float64
    survival::Float64
    stderr::Float64
end

"""
    LifeDistributionResult

The Life Distribution report: the counts (`n_failed` counts exact, left and
interval observations, `n_censored` the right-censored ones), the fitted
distributions `fits` ordered by `criterion` (best first), the Model
Comparisons table, and the Nonparametric Estimate: product-limit rows for
exact / right-censored data, the Turnbull estimate otherwise.
"""
Base.@kwdef struct LifeDistributionResult
    response::String
    n::Int
    n_failed::Int
    n_censored::Int
    n_left::Int
    n_interval::Int
    level::Float64
    ci_method::Symbol
    criterion::Symbol
    fits::Vector{LifeFit}
    comparison::Vector{LifeComparisonRow}
    nonparametric::Vector{ProductLimitRow}
    turnbull::Vector{TurnbullRow} = TurnbullRow[]
    warnings::Vector{String}
end

"""
    best_fit(result::LifeDistributionResult) -> LifeFit

The best distribution by the result's comparison criterion.
"""
best_fit(r::LifeDistributionResult) = r.fits[1]

# Delta-method standard error of g(μ, σ, p) over the free parameters.
function _life_delta(fit::LifeFit, g::Function)
    v = g(fit.mu, fit.sigma, fit.p)
    gr = Float64[]
    for nm in fit.free
        if nm === :location
            h = 1e-5 * max(1.0, abs(fit.mu))
            push!(gr, (g(fit.mu + h, fit.sigma, fit.p) - g(fit.mu - h, fit.sigma, fit.p)) / (2h))
        elseif nm === :scale
            h = 1e-5 * fit.sigma
            push!(gr, (g(fit.mu, fit.sigma + h, fit.p) - g(fit.mu, fit.sigma - h, fit.p)) / (2h))
        else
            h = 1e-5 * min(fit.p, 1 - fit.p)
            push!(gr, (g(fit.mu, fit.sigma, fit.p + h) - g(fit.mu, fit.sigma, fit.p - h)) / (2h))
        end
    end
    isempty(gr) && return v, 0.0
    var = (gr' * fit.covariance * gr)[1]
    return v, (isfinite(var) && var >= 0) ? sqrt(var) : NaN
end

# Fitting -------------------------------------------------------------------------
struct _LifeSpec
    fam::LifeFamily
    mix::Symbol
    fixed::Dict{Symbol,Float64}
    label::String
    key::Symbol
end

const _MIXTURE_FAMILIES = [:weibull, :lognormal, :loglogistic, :frechet]

"""
    life_families(kind = :base) -> Vector{Symbol}

The life distributions of the reference menu that this kernel fits. `:base`
(menu order): `:lognormal`, `:weibull`, `:loglogistic`, `:frechet`,
`:exponential`, `:normal`, `:sev`, `:logistic`, `:lev`; `:zi` the Zero
Inflated and `:ds` the DS (defective subpopulation) variants of the four
positive-lifetime families, keyed `:zi_weibull`, `:ds_lognormal`, …
"""
function life_families(kind::Symbol = :base)
    kind === :base && return copy(_LIFE_ORDER)
    kind === :zi && return Symbol[Symbol("zi_", f) for f in _MIXTURE_FAMILIES]
    kind === :ds && return Symbol[Symbol("ds_", f) for f in _MIXTURE_FAMILIES]
    throw(ArgumentError("kind must be :base, :zi or :ds, got :$kind."))
end

function _resolve_life(key::Symbol, fixed)
    s = String(key)
    mix = :none
    base = key
    if startswith(s, "zi_")
        mix = :zi; base = Symbol(s[4:end])
    elseif startswith(s, "ds_")
        mix = :ds; base = Symbol(s[4:end])
    end
    fam = _life_family(base)
    mix !== :none && !(base in _MIXTURE_FAMILIES) && throw(ArgumentError(
        "Zero Inflated and DS models are offered for Weibull, Lognormal, Loglogistic and Frechet, not $base."))
    fx = Dict{Symbol,Float64}()
    for (k, v) in fixed
        kk = Symbol(k)
        if kk in (:mu, :location)
            fx[:location] = Float64(v)
        elseif kk in (:sigma, :scale)
            Float64(v) > 0 || throw(ArgumentError("A fixed scale must be positive, got $v."))
            fx[:scale] = Float64(v)
        elseif kk === :p && mix !== :none
            0 < Float64(v) < 1 || throw(ArgumentError("A fixed mixture proportion must lie in (0, 1), got $v."))
            fx[:p] = Float64(v)
        else
            throw(ArgumentError("Unknown fixed parameter :$kk (use :location, :scale or :p)."))
        end
    end
    fam.fixed_sigma > 0 && (fx[:scale] = fam.fixed_sigma)
    label = mix === :none ? fam.label : mix === :zi ? "Zero Inflated " * fam.label : "DS " * fam.label
    return _LifeSpec(fam, mix, fx, label, key)
end

# Weibayes zero-failure inference (Inferred): with β fixed and every unit right
# censored, the likelihood exp(−Σ tᵢ^β / α^β) increases in α; the Weibayes
# estimate assumes one imminent failure, α̂ = (Σ tᵢ^β)^(1/β), and the one-sided
# lower limit at confidence C is (Σ tᵢ^β / (−ln(1 − C)))^(1/β).
function _weibayes_zero_failures(spec::_LifeSpec, cs::CensoredSample, level::Float64)
    all(==(:right), cs.kind) || throw(ArgumentError("Weibayes analysis only allows right censoring."))
    σ = spec.fixed[:scale]
    β = 1 / σ
    S = sum(cs.freq[i] * cs.lower[i]^β for i in eachindex(cs.time))
    α = S^(1 / β)
    αL = (S / (-log(1 - level)))^(1 / β)
    μ = log(α)
    n = sum(cs.freq)
    ll = -1.0                                   # −Σ (tᵢ/α̂)^β
    params = [LifeParameter("Weibull α", α, NaN, αL, Inf), LifeParameter("Weibull β", β, 0.0, β, β)]
    fit = LifeFit(family = :weibull, label = "Weibayes", mixture = :none, parameters = params, mu = μ,
                  sigma = σ, p = NaN, fixed = Dict(:scale => σ), free = Symbol[:location],
                  covariance = fill(NaN, 1, 1), covariance_names = ["Location"], n = n, n_params = 1,
                  loglik = ll, neg2loglik = -2ll, aicc = n > 2 ? -2ll + 2 + 4 / (n - 2) : NaN,
                  bic = -2ll + log(n), mttf = _life_mean(spec.fam, μ, σ), mttf_stderr = NaN,
                  converged = true, level = level, ci_method = :likelihood,
                  warnings = ["Weibayes (Zero-Failure Inference): every observation is right censored; α assumes one imminent failure and its lower limit is the one-sided $(level) bound."])
    return fit
end

function _life_fit(spec::_LifeSpec, cs::CensoredSample; level::Float64, ci_method::Symbol,
                   start = nothing)
    fam = spec.fam; mix = spec.mix; fx = spec.fixed
    if fam.log_scale
        for i in eachindex(cs.time)
            k = cs.kind[i]
            bad = (k === :exact && (mix === :zi ? cs.time[i] < 0 : cs.time[i] <= 0)) ||
                  (k in (:left, :interval) && cs.upper[i] <= 0)
            bad && throw(ArgumentError(
                "$(spec.label) is defined for positive lifetimes; row $(cs.rows[i]) is not positive."))
        end
    end
    if !any(_is_failure, cs.kind)
        (fam.key === :weibull && haskey(fx, :scale) && mix === :none) ||
            throw(ArgumentError("Cannot compute nonparametric estimate or ML estimates because there were zero failures."))
        return _weibayes_zero_failures(spec, cs, level)
    end
    warnings = String[]
    μ0, σ0 = start === nothing ? _life_start(fam, cs) : (Float64(start[1]), Float64(start[2]))
    nzero = sum(cs.freq[i] for i in eachindex(cs.time) if cs.kind[i] === :exact && cs.time[i] == 0; init = 0)
    p0 = mix === :zi ? clamp(nzero / sum(cs.freq), 0.02, 0.98) : 0.5
    names = mix === :none ? Symbol[:location, :scale] : Symbol[:location, :scale, :p]
    full0 = Float64[get(fx, :location, μ0), log(get(fx, :scale, σ0))]
    mix === :none || push!(full0, _logit(get(fx, :p, p0)))
    free = Int[i for (i, nm) in enumerate(names) if !haskey(fx, nm)]
    function unpack(u::Vector{Float64})
        full = copy(full0)
        for (a, i) in enumerate(free)
            full[i] = u[a]
        end
        return full
    end
    function ffull(full::Vector{Float64})
        # local names differ from the outer μ, σ, p: an inner function assigning a
        # name the enclosing function also assigns would write the outer variable
        μf = full[1]; σf = exp(full[2]); pf = mix === :none ? 0.0 : _logistic(full[3])
        return _life_negll(fam, cs, μf, σf, mix, pf)
    end
    f = u -> ffull(unpack(u))
    if isempty(free)
        u = Float64[]; nll = f(u); converged = true
    else
        u, nll, converged = _minimize(f, full0[free])
    end
    converged || push!(warnings, "$(spec.label): the optimizer did not converge.")
    ufull = unpack(u)
    # fixed parameters keep their exact given values
    μ = haskey(fx, :location) ? fx[:location] : ufull[1]
    σ = haskey(fx, :scale) ? fx[:scale] : exp(ufull[2])
    p = mix === :none ? NaN : (haskey(fx, :p) ? fx[:p] : _logistic(ufull[3]))
    nll < 1e299 || throw(ArgumentError("$(spec.label): the likelihood cannot be evaluated at the optimum."))
    # observed information in the free u-coordinates, mapped to (μ, σ, p)
    Vu = isempty(free) ? zeros(0, 0) : _safe_inverse(_fd_hessian_f(f, u))
    jac = Float64[names[i] === :location ? 1.0 : names[i] === :scale ? σ : p * (1 - p) for i in free]
    V = isempty(free) ? zeros(0, 0) : Matrix(LinearAlgebra.Diagonal(jac) * Vu * LinearAlgebra.Diagonal(jac))
    any(!isfinite, V) && push!(warnings, "$(spec.label): the information matrix is singular; standard errors are not available.")
    sepos(nm) = (j = findfirst(==(nm), names); j === nothing || !(j in free)) ? 0.0 :
                (a = findfirst(==(j), free); V[a, a] >= 0 ? sqrt(V[a, a]) : NaN)
    se_mu = sepos(:location); se_sigma = sepos(:scale); se_p = sepos(:p)
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    target = nll + Distributions.quantile(Distributions.Chisq(1), level) / 2
    # profile-likelihood bounds in u-space for coordinate j
    function profile_u(j::Int, h::Float64)
        others = Int[i for i in free if i != j]
        prof = v -> begin
            g = w -> begin
                uf = copy(ufull); uf[j] = v
                for (a, i) in enumerate(others)
                    uf[i] = w[a]
                end
                ffull(uf)
            end
            _profile_minimum(g, ufull[others])
        end
        return _profile_bound(prof, ufull[j], h, target, -1), _profile_bound(prof, ufull[j], h, target, 1)
    end
    isfree(nm) = findfirst(==(nm), names) in free
    function bounds(kind::Symbol)
        if kind === :mu || kind === :alpha
            isfree(:location) || return kind === :mu ? (μ, μ) : (exp(μ), exp(μ))
            if ci_method === :wald
                return kind === :mu ? _wald_interval(μ, se_mu, z; positive = false) :
                                      _wald_interval(exp(μ), exp(μ) * se_mu, z; positive = true)
            end
            blo, bhi = profile_u(1, isfinite(se_mu) && se_mu > 0 ? se_mu : 0.5)
            return kind === :mu ? (blo, bhi) : (exp(blo), exp(bhi))
        elseif kind === :sigma || kind === :beta
            isfree(:scale) || return kind === :sigma ? (σ, σ) : (1 / σ, 1 / σ)
            if ci_method === :wald
                return kind === :sigma ? _wald_interval(σ, se_sigma, z; positive = true) :
                                         _wald_interval(1 / σ, se_sigma / σ^2, z; positive = true)
            end
            blo, bhi = profile_u(2, isfinite(se_sigma) && se_sigma > 0 ? se_sigma / σ : 0.5)
            return kind === :sigma ? (exp(blo), exp(bhi)) : (exp(-bhi), exp(-blo))
        end
        isfree(:p) || return (p, p)
        ci_method === :wald && return _logit_interval(p, se_p, z)
        blo, bhi = profile_u(3, isfinite(se_p) && se_p > 0 ? se_p / (p * (1 - p)) : 0.5)
        return (_logistic(blo), _logistic(bhi))
    end
    params = LifeParameter[]
    if fam.key === :weibull
        lo, hi = bounds(:alpha)
        push!(params, LifeParameter("Weibull α", exp(μ), isfree(:location) ? exp(μ) * se_mu : 0.0, lo, hi))
        lo, hi = bounds(:beta)
        push!(params, LifeParameter("Weibull β", 1 / σ, isfree(:scale) ? se_sigma / σ^2 : 0.0, lo, hi))
    elseif fam.key === :exponential
        lo, hi = bounds(:alpha)
        push!(params, LifeParameter("Scale", exp(μ), isfree(:location) ? exp(μ) * se_mu : 0.0, lo, hi))
    else
        lo, hi = bounds(:mu)
        push!(params, LifeParameter("Location", μ, isfree(:location) ? se_mu : 0.0, lo, hi))
        lo, hi = bounds(:sigma)
        push!(params, LifeParameter("Scale", σ, isfree(:scale) ? se_sigma : 0.0, lo, hi))
    end
    if mix !== :none
        lo, hi = bounds(:p)
        push!(params, LifeParameter(mix === :zi ? "Zero Inflation" : "Defective Proportion", p,
                                    isfree(:p) ? se_p : 0.0, lo, hi))
    end
    n = sum(cs.freq)
    k = length(free)
    ll = -nll
    aicc = n > k + 1 ? -2ll + 2k + 2k * (k + 1) / (n - k - 1) : NaN
    bic = -2ll + k * log(n)
    freenames = Symbol[names[i] for i in free]
    covnames = String[nm === :location ? "Location" : nm === :scale ? "Scale" :
                      (mix === :zi ? "Zero Inflation" : "Defective Proportion") for nm in freenames]
    mttf = _mix_mean(fam, mix, μ, σ, mix === :none ? 0.0 : p)
    partial = LifeFit(family = spec.key, label = spec.label, mixture = mix, parameters = params, mu = μ,
                      sigma = σ, p = p, fixed = copy(fx), free = freenames, covariance = V,
                      covariance_names = covnames, n = n, n_params = k, loglik = ll, neg2loglik = -2ll,
                      aicc = aicc, bic = bic, mttf = mttf, mttf_stderr = NaN, converged = converged,
                      level = level, ci_method = ci_method, warnings = warnings)
    mttf_se = isfinite(mttf) ? _life_delta(partial, (m, s, q) -> _mix_mean(fam, mix, m, s, mix === :none ? 0.0 : q))[2] : NaN
    return LifeFit(family = spec.key, label = spec.label, mixture = mix, parameters = params, mu = μ,
                   sigma = σ, p = p, fixed = copy(fx), free = freenames, covariance = V,
                   covariance_names = covnames, n = n, n_params = k, loglik = ll, neg2loglik = -2ll,
                   aicc = aicc, bic = bic, mttf = mttf, mttf_stderr = mttf_se, converged = converged,
                   level = level, ci_method = ci_method, warnings = warnings)
end

_life_fit(fam::LifeFamily, cs::CensoredSample; kw...) =
    _life_fit(_resolve_life(fam.key, Dict{Symbol,Float64}()), cs; kw...)

# Turnbull estimate ---------------------------------------------------------------------
"""
    turnbull_estimate(cs::CensoredSample; level = 0.95, standard_errors = true,
                      max_intervals = 200) -> Vector{TurnbullRow}

Turnbull's nonparametric maximum-likelihood estimate for arbitrarily censored
data (self-consistency iteration over the innermost intervals). Exact and
right-censored data reproduce the product-limit estimate. Standard errors of
the failure probabilities come from the observed information of the interval
masses when there are at most `max_intervals` intervals.
"""
function turnbull_estimate(cs::CensoredSample; level::Real = 0.95, standard_errors::Bool = true,
                           max_intervals::Int = 200, tol::Real = 1e-10, maxiter::Int = 20_000)
    n = length(cs.time)
    n > 0 || throw(ArgumentError("No observations."))
    scale = maximum(abs(v) for v in vcat(cs.time, filter(isfinite, cs.lower), filter(isfinite, cs.upper)); init = 1.0)
    ε = 1e-9 * max(scale, 1.0)
    a = zeros(n); b = zeros(n)
    for i in 1:n
        k = cs.kind[i]
        if k === :exact
            a[i] = cs.time[i]; b[i] = cs.time[i]
        elseif k === :right
            a[i] = cs.lower[i] + ε; b[i] = Inf
        elseif k === :left
            a[i] = -Inf; b[i] = cs.upper[i]
        else
            a[i] = cs.lower[i] + ε; b[i] = cs.upper[i]
        end
    end
    # innermost intervals: a left endpoint immediately followed by a right one
    pts = vcat([(a[i], 0) for i in 1:n], [(b[i], 1) for i in 1:n])
    sort!(pts; by = x -> (x[1], x[2]))
    q = Float64[]; r = Float64[]
    for k in 1:(length(pts) - 1)
        if pts[k][2] == 0 && pts[k + 1][2] == 1
            push!(q, pts[k][1]); push!(r, pts[k + 1][1])
        end
    end
    m = length(q)
    m > 0 || throw(ArgumentError("The data support no interval where the failure probability is estimable."))
    α = falses(n, m)
    for i in 1:n, j in 1:m
        α[i, j] = a[i] <= q[j] && r[j] <= b[i]
    end
    w = Float64.(cs.freq)
    W = sum(w)
    s = fill(1 / m, m)
    for _ in 1:maxiter
        snew = zeros(m)
        for i in 1:n
            den = 0.0
            for j in 1:m
                α[i, j] && (den += s[j])
            end
            den > 0 || continue
            for j in 1:m
                α[i, j] && (snew[j] += w[i] * s[j] / den)
            end
        end
        snew ./= W
        δ = maximum(abs.(snew .- s))
        s = snew
        δ < tol && break
    end
    F = cumsum(s)
    se = fill(NaN, m)
    if standard_errors && m >= 2 && m <= max_intervals
        ll = v -> begin
            sv = vcat(v, 1 - sum(v))
            (all(>=(0), sv)) || return 1e300
            total = 0.0
            for i in 1:n
                dn = 0.0                                   # distinct from the EM loop's den
                for j in 1:m
                    α[i, j] && (dn += sv[j])
                end
                dn > 0 || return 1e300
                total += w[i] * log(dn)
            end
            -total
        end
        V = _safe_inverse(_fd_hessian_f(ll, s[1:(m - 1)]; rel = 1e-5))
        if all(isfinite, V)
            for j in 1:(m - 1)
                var = sum(V[1:j, 1:j])
                se[j] = var >= 0 ? sqrt(var) : NaN
            end
            se[m] = 0.0
        end
    end
    starts = Float64[isfinite(q[j]) ? (cs.kind[findfirst(i -> a[i] == q[j], 1:n)] === :exact ? q[j] : q[j] - ε) : q[j] for j in 1:m]
    return TurnbullRow[TurnbullRow(start = starts[j], stop = r[j], probability = s[j], failure = F[j],
                                   survival = 1 - F[j], stderr = se[j]) for j in 1:m]
end

"""
    life_distribution(dt, y; censor = nothing, censor_code = 1, freq = nothing,
                      distribution = :weibull, fixed = Dict(), level = 0.95, ci_method = :wald,
                      criterion = :aicc, interval_type = :pointwise) -> LifeDistributionResult

The reference Life Distribution platform. `distribution` is one family of
`life_families()` (or a Zero Inflated / DS variant such as `:zi_weibull`,
`:ds_lognormal`), a vector of families, `:all` (the reference "Fit All" over
the base menu), `:all_zi` or `:all_ds`. `fixed` pins parameters by name
(`:location`, `:scale`, `:p`) — the reference "Fix Parameter"; a Weibull with
a fixed scale and no failures gives the Weibayes zero-failure inference.
Observations may be exact, right, left or interval censored (see
`reliability_data`). `ci_method` is `:wald` (default, as in the reference) or
`:likelihood` (profile-likelihood intervals); `criterion` orders the fits
(`:aicc`, `:bic` or `:neg2loglik`).
"""
function life_distribution(dt::DataTable, y; censor = nothing, censor_code = 1, freq = nothing,
                           distribution = :weibull, fixed = Dict{Symbol,Float64}(),
                           level::Real = 0.95, ci_method::Symbol = :wald, criterion::Symbol = :aicc,
                           interval_type::Symbol = :pointwise)
    cs = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    return _life_distribution_cs(cs, string(y); distribution = distribution, fixed = fixed, level = level,
                                 ci_method = ci_method, criterion = criterion, interval_type = interval_type)
end

function _life_distribution_cs(cs::CensoredSample, response::String; distribution = :weibull,
                               fixed = Dict{Symbol,Float64}(), level::Real = 0.95,
                               ci_method::Symbol = :wald, criterion::Symbol = :aicc,
                               interval_type::Symbol = :pointwise)
    level = _check_level(level)
    ci_method in (:wald, :likelihood) || throw(ArgumentError(
        "ci_method must be :wald or :likelihood, got :$ci_method."))
    criterion in (:aicc, :bic, :neg2loglik) || throw(ArgumentError(
        "criterion must be :aicc, :bic or :neg2loglik, got :$criterion."))
    interval_type in (:pointwise, :simultaneous) || throw(ArgumentError(
        "interval_type must be :pointwise or :simultaneous, got :$interval_type."))
    fams = distribution === :all ? life_families() :
           distribution === :all_zi ? life_families(:zi) :
           distribution === :all_ds ? life_families(:ds) :
           distribution isa Symbol ? [distribution] : Symbol[Symbol(d) for d in distribution]
    isempty(fams) && throw(ArgumentError("No distribution requested."))
    specs = _LifeSpec[_resolve_life(f, fixed) for f in fams]
    several = length(specs) > 1
    warnings = String[]
    fits = LifeFit[]
    for spec in specs
        try
            push!(fits, _life_fit(spec, cs; level = level, ci_method = ci_method))
        catch err
            (err isa ArgumentError && several) || rethrow()
            push!(warnings, "$(spec.label) was not fitted: $(err.msg)")
        end
    end
    isempty(fits) && throw(ArgumentError("No life distribution could be fitted."))
    key = criterion === :aicc ? (f -> f.aicc) : criterion === :bic ? (f -> f.bic) : (f -> f.neg2loglik)
    sort!(fits; by = f -> (isnan(key(f)) ? Inf : key(f)))
    comparison = LifeComparisonRow[LifeComparisonRow(family = f.family, label = f.label,
                                                     n_params = f.n_params, neg2loglik = f.neg2loglik,
                                                     aicc = f.aicc, bic = f.bic) for f in fits]
    nonpar = ProductLimitRow[]
    tb = TurnbullRow[]
    if all(k -> k in (:exact, :right), cs.kind)
        nonpar = _km_rows(cs.time, Bool[k === :right for k in cs.kind], cs.freq, level, interval_type)
    else
        try
            tb = turnbull_estimate(cs; level = level)
        catch err
            err isa ArgumentError || rethrow()
            push!(warnings, "Turnbull estimate: " * err.msg)
        end
    end
    cnt(sel) = sum(cs.freq[i] for i in eachindex(cs.kind) if sel(cs.kind[i]); init = 0)
    return LifeDistributionResult(response = response, n = sum(cs.freq),
                                  n_failed = cnt(_is_failure), n_censored = cnt(==(:right)),
                                  n_left = cnt(==(:left)), n_interval = cnt(==(:interval)),
                                  level = level, ci_method = ci_method, criterion = criterion,
                                  fits = fits, comparison = comparison, nonparametric = nonpar,
                                  turnbull = tb, warnings = warnings)
end

# Profilers and estimates -----------------------------------------------------------
"""
    LifeEstimate

One estimated quantity of a fitted life distribution: `kind` (`:probability`,
`:survival`, `:quantile`, `:hazard`, `:density`, `:mttf`, `:mrlf`), its
`argument` (time or probability), `estimate`, delta-method `stderr` and the
`lower` / `upper` limits (logit scale for probabilities, log scale for
positive quantities).
"""
Base.@kwdef struct LifeEstimate
    kind::Symbol
    argument::Float64
    estimate::Float64
    stderr::Float64
    lower::Float64
    upper::Float64
end

"""
    LifeProfile

A profiler table: `kind`, the `argument` grid and the `estimate`, `lower` and
`upper` curves.
"""
Base.@kwdef struct LifeProfile
    kind::Symbol
    label::String
    argument::Vector{Float64}
    estimate::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
end

_zlevel(level) = Distributions.quantile(Distributions.Normal(), 1 - (1 - _check_level(level)) / 2)

_fit_family(fit::LifeFit) = _resolve_life(fit.family, Dict{Symbol,Float64}()).fam
_pmix(fit::LifeFit) = fit.mixture === :none ? 0.0 : fit.p

"""
    life_probability(fit, t; level = fit.level) -> LifeEstimate

Failure probability F(t) of the fitted distribution (the Distribution
Profiler); `life_survival` returns 1 - F(t).
"""
function life_probability(fit::LifeFit, t::Real; level::Real = fit.level)
    fam = _fit_family(fit)
    pr, se = _life_delta(fit, (m, s, q) -> _mix_cdf(fam, fit.mixture, Float64(t), m, s, q))
    lo, hi = _logit_interval(pr, se, _zlevel(level))
    return LifeEstimate(kind = :probability, argument = Float64(t), estimate = pr, stderr = se,
                        lower = lo, upper = hi)
end

function life_survival(fit::LifeFit, t::Real; level::Real = fit.level)
    e = life_probability(fit, t; level = level)
    return LifeEstimate(kind = :survival, argument = e.argument, estimate = 1 - e.estimate,
                        stderr = e.stderr, lower = 1 - e.upper, upper = 1 - e.lower)
end

"""
    life_quantile(fit, p; level = fit.level) -> LifeEstimate

Time by which a fraction `p` has failed (the Quantile Profiler; `p = 0.1` is
the reference's B10 life). Inf when a DS model never reaches `p`.
"""
function life_quantile(fit::LifeFit, p::Real; level::Real = fit.level)
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    fam = _fit_family(fit)
    q, se = _life_delta(fit, (m, s, r) -> _mix_quantile(fam, fit.mixture, Float64(p), m, s, r))
    lo, hi = isfinite(q) ? _wald_interval(q, se, _zlevel(level); positive = fam.log_scale) : (NaN, NaN)
    return LifeEstimate(kind = :quantile, argument = Float64(p), estimate = q, stderr = se,
                        lower = lo, upper = hi)
end

"""
    life_hazard(fit, t; level = fit.level) -> LifeEstimate
    life_density(fit, t; level = fit.level) -> LifeEstimate

Hazard rate and density at time `t` (the Hazard and Density Profilers).
"""
function life_hazard(fit::LifeFit, t::Real; level::Real = fit.level)
    fam = _fit_family(fit)
    h, se = _life_delta(fit, (m, s, q) -> _mix_hazard(fam, fit.mixture, Float64(t), m, s, q))
    lo, hi = _wald_interval(h, se, _zlevel(level); positive = true)
    return LifeEstimate(kind = :hazard, argument = Float64(t), estimate = h, stderr = se,
                        lower = lo, upper = hi)
end

function life_density(fit::LifeFit, t::Real; level::Real = fit.level)
    fam = _fit_family(fit)
    d, se = _life_delta(fit, (m, s, q) -> exp(_mix_logpdf(fam, fit.mixture, Float64(t), m, s, q)))
    lo, hi = _wald_interval(d, se, _zlevel(level); positive = true)
    return LifeEstimate(kind = :density, argument = Float64(t), estimate = d, stderr = se,
                        lower = lo, upper = hi)
end

"""
    life_mttf(fit; level = fit.level) -> LifeEstimate

Mean time to failure with its delta-method interval; the estimate is `Inf`
when the fitted family has no mean.
"""
function life_mttf(fit::LifeFit; level::Real = fit.level)
    fam = _fit_family(fit)
    lo, hi = isfinite(fit.mttf) ?
             _wald_interval(fit.mttf, fit.mttf_stderr, _zlevel(level); positive = fam.log_scale) :
             (NaN, NaN)
    return LifeEstimate(kind = :mttf, argument = NaN, estimate = fit.mttf, stderr = fit.mttf_stderr,
                        lower = lo, upper = hi)
end

# E[(T − t)⁺] by integrating the quantile function over the upper tail of probability.
function _mean_residual(fam::LifeFamily, mix::Symbol, t::Float64, μ::Float64, σ::Float64, p::Float64)
    F0 = _mix_cdf(fam, mix, t, μ, σ, p)
    F0 >= 1 && return NaN
    isfinite(_mix_mean(fam, mix, μ, σ, p)) || return Inf
    total = 0.0
    for (a, b) in ((F0, 1 - 1e-3), (1 - 1e-3, 1 - 1e-10))
        b > a || continue
        nodes, w = _gl_on(a, b, 400)
        for (u, wi) in zip(nodes, w)
            total += wi * max(_mix_quantile(fam, mix, u, μ, σ, p) - t, 0.0)
        end
    end
    return total / (1 - F0)
end

"""
    life_mrlf(fit, t; level = fit.level) -> LifeEstimate

Mean remaining life at survival time `t`, E[T − t | T > t] (the reference Mean
Remaining Life calculator's point estimate; limits by the delta method). Inf
when the fitted family has no mean; equals the MTTF at `t = 0`.
"""
function life_mrlf(fit::LifeFit, t::Real; level::Real = fit.level)
    fam = _fit_family(fit)
    m, se = _life_delta(fit, (mu, s, q) -> _mean_residual(fam, fit.mixture, Float64(t), mu, s, q))
    lo, hi = isfinite(m) ? _wald_interval(m, se, _zlevel(level); positive = true) : (NaN, NaN)
    return LifeEstimate(kind = :mrlf, argument = Float64(t), estimate = m, stderr = se, lower = lo, upper = hi)
end

const _PROFILE_PROBS = [0.001, 0.005, 0.01, 0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.95, 0.99]

"""
    life_profiler(fit; kind = :distribution, at = nothing, level = fit.level) -> LifeProfile

The reference profilers: `:distribution` (failure probability against time),
`:quantile` (time against probability), `:hazard` and `:density`. `at` is the
grid; by default 50 times between the 0.5% and 99.5% fitted quantiles, or
the standard probability grid for the quantile profiler.
"""
function life_profiler(fit::LifeFit; kind::Symbol = :distribution, at = nothing,
                       level::Real = fit.level)
    kind in (:distribution, :quantile, :hazard, :density) || throw(ArgumentError(
        "kind must be :distribution, :quantile, :hazard or :density, got :$kind."))
    fam = _fit_family(fit)
    grid = if at !== nothing
        Float64[Float64(v) for v in at]
    elseif kind === :quantile
        copy(_PROFILE_PROBS)
    else
        lo = _life_quantile_time(fam, 0.005, fit.mu, fit.sigma)
        hi = _life_quantile_time(fam, 0.995, fit.mu, fit.sigma)
        collect(range(lo, hi; length = 50))
    end
    f = kind === :distribution ? (t -> life_probability(fit, t; level = level)) :
        kind === :quantile ? (p -> life_quantile(fit, p; level = level)) :
        kind === :hazard ? (t -> life_hazard(fit, t; level = level)) :
        (t -> life_density(fit, t; level = level))
    ests = LifeEstimate[f(v) for v in grid]
    label = kind === :distribution ? "Distribution Profiler" : kind === :quantile ? "Quantile Profiler" :
            kind === :hazard ? "Hazard Profiler" : "Density Profiler"
    return LifeProfile(kind = kind, label = label, argument = grid,
                       estimate = [e.estimate for e in ests], lower = [e.lower for e in ests],
                       upper = [e.upper for e in ests])
end

# ---------------------------------------------------------------------------
# Numerical optimization shared by the regression fits
# ---------------------------------------------------------------------------
function _fd_gradient(f::Function, θ::Vector{Float64}; rel::Float64 = 1e-6)
    g = similar(θ)
    for i in eachindex(θ)
        h = rel * max(1.0, abs(θ[i]))
        θp = copy(θ); θp[i] += h
        θm = copy(θ); θm[i] -= h
        g[i] = (f(θp) - f(θm)) / (2h)
    end
    return g
end

# Nelder-Mead to get close, then finite-difference Newton with step halving to
# polish; returns (minimizer, minimum, converged).
function _minimize(f::Function, u0::Vector{Float64}; nm_iterations::Int = 4000)
    res = Optim.optimize(f, u0, Optim.NelderMead(),
                         Optim.Options(iterations = nm_iterations, f_calls_limit = 20 * nm_iterations,
                                       x_abstol = 1e-10, f_abstol = 1e-12))
    u = Optim.minimizer(res)
    fu = f(u)
    converged = false
    for _ in 1:50
        g = _fd_gradient(f, u)
        H = _fd_hessian_f(f, u)
        step = try
            -(LinearAlgebra.Symmetric(H) \ g)
        catch
            -g
        end
        (all(isfinite, step) && LinearAlgebra.dot(step, g) < 0) || (step = -g)
        τ = 1.0
        improved = false
        for _ in 1:40
            unew = u .+ τ .* step
            fnew = f(unew)
            if isfinite(fnew) && fnew < fu
                u = unew; fu = fnew; improved = true
                break
            end
            τ /= 2
        end
        if !improved || LinearAlgebra.norm(τ .* step) <= 1e-9 * max(1.0, LinearAlgebra.norm(u))
            converged = true
            break
        end
    end
    return u, fu, converged
end

# Sequential rank selection: a column is kept only if it raises the rank of the
# columns before it (later collinear columns are the ones zeroed, as in Fit Model).
function _retained_columns(X::Matrix{Float64}; with_intercept::Bool = false)
    retained = Int[]
    base = with_intercept ? ones(size(X, 1), 1) : zeros(size(X, 1), 0)   # the Cox linear
    r0 = with_intercept ? 1 : 0                                          # predictor is defined up to a constant
    for j in 1:size(X, 2)
        _rank(hcat(base, X[:, vcat(retained, j)])) > length(retained) + r0 && push!(retained, j)
    end
    return retained
end

# Delta-method value and standard error of g(θ) given cov(θ).
function _theta_delta(g::Function, θ::Vector{Float64}, V::Matrix{Float64})
    v = g(θ)
    gr = _fd_gradient(g, θ)
    var = (gr' * V * gr)[1]
    return v, (isfinite(var) && var >= 0) ? sqrt(var) : NaN
end

# ---------------------------------------------------------------------------
# Location-scale regression with censoring (Fit Life by X, Fit Parametric Survival)
# ---------------------------------------------------------------------------
# μ_i = X_i β and log σ_i = Xs_i γ with θ = [β; γ]; an empty Xs fixes σ = 1
# (the Exponential).
function _reg_negll(fam::LifeFamily, cs::CensoredSample, X::Matrix{Float64},
                    Xs::Matrix{Float64}, θ::Vector{Float64})
    p = size(X, 2)
    q = size(Xs, 2)
    s = 0.0
    @inbounds for i in eachindex(cs.time)
        μ = 0.0
        for j in 1:p
            μ += X[i, j] * θ[j]
        end
        lσ = 0.0
        for j in 1:q
            lσ += Xs[i, j] * θ[p + j]
        end
        σ = exp(lσ)
        (isfinite(μ) && isfinite(σ) && σ > 0) || return 1e300
        k = cs.kind[i]
        lp = if k === :exact
            _life_logpdf(fam, cs.time[i], μ, σ)
        elseif k === :right
            _life_logsf(fam, cs.lower[i], μ, σ)
        elseif k === :left
            log(_life_cdf(fam, cs.upper[i], μ, σ))
        else
            log(_life_cdf(fam, cs.upper[i], μ, σ) - _life_cdf(fam, cs.lower[i], μ, σ))
        end
        isfinite(lp) || return 1e300
        s += cs.freq[i] * lp
    end
    return -s
end

function _reg_fit(fam::LifeFamily, cs::CensoredSample, X::Matrix{Float64}, Xs::Matrix{Float64},
                  θ0::Vector{Float64})
    f = θ -> _reg_negll(fam, cs, X, Xs, θ)
    θ, nll, conv = _minimize(f, θ0)
    nll < 1e299 || throw(ArgumentError("$(fam.label): the likelihood cannot be evaluated at the optimum."))
    H = _fd_hessian_f(f, θ)
    return (theta = θ, negll = nll, converged = conv, cov = _safe_inverse(H))
end

function _check_life_support(fam::LifeFamily, cs::CensoredSample)
    fam.log_scale || return nothing
    for i in eachindex(cs.time)
        k = cs.kind[i]
        bad = (k === :exact && cs.time[i] <= 0) || (k in (:left, :interval) && cs.upper[i] <= 0)
        bad && throw(ArgumentError(
            "$(fam.label) is defined for positive lifetimes; row $(cs.rows[i]) is not positive."))
    end
    any(_is_failure, cs.kind) || throw(ArgumentError(
        "$(fam.label): every observation is right censored; the likelihood has no maximum."))
    return nothing
end

# Fit Life by X ---------------------------------------------------------------------
const _ARRHENIUS_K = 11604.5181     # 1/k_B in kelvin per electron-volt (Inferred constant)

const _RELATIONSHIPS = Dict{Symbol,Tuple{String,Function}}(
    :linear => ("Linear", x -> x),
    :log => ("Log", x -> log(x)),
    :voltage => ("Voltage", x -> log(x)),
    :reciprocal => ("Reciprocal", x -> 1 / x),
    :sqrt => ("Sqrt", x -> sqrt(x)),
    :arrhenius_kelvin => ("Arrhenius Kelvin", x -> _ARRHENIUS_K / x),
    :arrhenius_celsius => ("Arrhenius Celsius", x -> _ARRHENIUS_K / (x + 273.15)),
    :arrhenius_fahrenheit => ("Arrhenius Fahrenheit", x -> _ARRHENIUS_K / ((x - 32) / 1.8 + 273.15)),
)

"""
    relationships() -> Vector{Symbol}

The Fit Life by X relationships: `:linear`, `:log`, `:voltage`, `:reciprocal`,
`:sqrt`, `:arrhenius_kelvin`, `:arrhenius_celsius`, `:arrhenius_fahrenheit`,
`:box_cox` (with `lambda`) and `:custom` (with `transform`).
"""
relationships() = vcat(sort!(collect(keys(_RELATIONSHIPS))), [:box_cox, :custom])

"""
    NestedModel

One row of the Fit Life by X "Nested Model Tests" table: `model`, `nparm`,
`neg_loglik`.
"""
Base.@kwdef struct NestedModel
    model::String
    nparm::Int
    neg_loglik::Float64
end

"""
    LifeByXResult

The Fit Life by X report for one distribution and relationship: the parameter
`estimates` of the reported `model` (`:regression` by default; `:no_effect`,
`:location` and `:location_and_scale` are the other nested models), the
Nested Model Tests (`nested_models` rows and the successive likelihood-ratio
`nested_tests`), the likelihood summaries, and what the predictions need
(`levels`, `beta`, `gamma`, `covariance` of `[beta; gamma]`, `transform`).
"""
Base.@kwdef struct LifeByXResult
    response::String
    x::Symbol
    distribution::Symbol
    relationship::Symbol
    relationship_label::String
    n::Int
    n_failed::Int
    n_censored::Int
    level::Float64
    model::Symbol
    estimates::Vector{LifeParameter}
    sigma::Float64
    sigma_stderr::Float64
    loglik::Float64
    neg2loglik::Float64
    aicc::Float64
    bic::Float64
    nested_models::Vector{NestedModel}
    nested_tests::Vector{ChiSqTest}
    levels::Vector{Float64}
    beta::Vector{Float64}
    gamma::Vector{Float64}
    covariance::Matrix{Float64}
    converged::Bool
    transform::Function
    loglinear_sigma::Bool = false
    warnings::Vector{String}
end

"""
    fit_life_by_x(dt, y, x; censor = nothing, censor_code = 1, freq = nothing,
                  distribution = :weibull, relationship = :linear, lambda = 0,
                  transform = nothing, model = :regression, level = 0.95) -> LifeByXResult

The reference Fit Life by X platform: a location-scale regression of the
(log) lifetime on the transformed explanatory variable `x`, with the nested
models No Effect, Regression, Location (a separate location per distinct `x`)
and Location and Scale (separate location and scale), compared by
likelihood-ratio tests. Levels without failures suppress the per-level models
(the reference: "Analysis must exclude groups that are all right censored").
"""
function fit_life_by_x(dt::DataTable, y, x; censor = nothing, censor_code = 1, freq = nothing,
                       distribution::Symbol = :weibull, relationship::Symbol = :linear,
                       lambda::Real = 0.0, transform = nothing, model::Symbol = :regression,
                       loglinear_sigma::Bool = false, level::Real = 0.95)
    level = _check_level(level)
    fam = _life_family(distribution)
    model in (:no_effect, :regression, :location, :location_and_scale) || throw(ArgumentError(
        "model must be :no_effect, :regression, :location or :location_and_scale, got :$model."))
    xname = Symbol(x)
    has_column(dt, xname) || throw(ArgumentError("Unknown column $xname."))
    g, glabel = if relationship === :box_cox
        λ = Float64(lambda)
        (λ == 0 ? (v -> log(v)) : (v -> (v^λ - 1) / λ)), "Box-Cox(λ=$λ)"
    elseif relationship === :custom
        transform === nothing && throw(ArgumentError("relationship = :custom needs a transform function."))
        transform, "Custom"
    else
        haskey(_RELATIONSHIPS, relationship) || throw(ArgumentError(
            "Unknown relationship :$relationship; see relationships()."))
        reverse(_RELATIONSHIPS[relationship])
    end
    cs0 = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    xs = Float64[]
    keep = Bool[]
    for i in cs0.rows
        v = _num_or_nothing(column(dt, xname).data[i])
        push!(keep, v !== nothing)
        v === nothing || push!(xs, v)
    end
    cs = _subset_sample(cs0, keep)
    _check_life_support(fam, cs)
    gx = Float64[Float64(g(v)) for v in xs]
    all(isfinite, gx) || throw(ArgumentError(
        "Cannot fit model, because the $glabel transformation generates missing values."))
    n = length(cs.time)
    levels = sort(unique(xs))
    k = length(levels)
    warnings = String[]
    fixed = fam.fixed_sigma > 0
    Xs_const = fixed ? zeros(n, 0) : ones(n, 1)
    μ0, σ0 = _life_start(fam, cs)
    γ0 = fixed ? Float64[] : [log(σ0)]
    fits = Dict{Symbol,Any}()
    fits[:no_effect] = _reg_fit(fam, cs, ones(n, 1), Xs_const, vcat([μ0], γ0))
    Xreg = hcat(ones(n), gx)
    k >= 2 || push!(warnings, "$(xname) has a single value; the regression is not identifiable.")
    if k >= 2
        fits[:regression] = _reg_fit(fam, cs, Xreg, Xs_const, vcat([μ0, 0.0], γ0))
    end
    if loglinear_sigma && k >= 2 && !fixed
        fits[:regression_loglinear] = _reg_fit(fam, cs, Xreg, Xreg, vcat([μ0, 0.0], [log(σ0), 0.0]))
    end
    level_ok = k >= 2 && all(any(_is_failure(cs.kind[i]) && xs[i] == lv for i in 1:n) for lv in levels)
    if k >= 2 && !level_ok
        push!(warnings, "Analysis must exclude groups that are all right censored to continue Nested Model Tests; the per-level models were not fitted.")
    end
    if level_ok
        Xloc = zeros(n, k)
        for i in 1:n
            Xloc[i, findfirst(==(xs[i]), levels)] = 1.0
        end
        fits[:location] = _reg_fit(fam, cs, Xloc, Xs_const, vcat(fill(μ0, k), γ0))
        if !fixed
            fits[:location_and_scale] = _reg_fit(fam, cs, Xloc, Xloc, vcat(fill(μ0, k), fill(log(σ0), k)))
        end
    end
    order = [(:no_effect, "No Effect"), (:regression, "Regression"), (:location, "Location"),
             (:location_and_scale, "Location and Scale")]
    nested = NestedModel[]
    tests = ChiSqTest[]
    prev = nothing
    for (key, lab) in order
        haskey(fits, key) || continue
        ft = fits[key]
        push!(nested, NestedModel(model = lab, nparm = length(ft.theta), neg_loglik = ft.negll))
        if prev !== nothing
            pkey, plab = prev
            df = length(ft.theta) - length(fits[pkey].theta)
            if df > 0
                chi = max(0.0, 2 * (fits[pkey].negll - ft.negll))
                push!(tests, ChiSqTest(source = "$lab vs $plab", nparm = length(ft.theta), df = df,
                                       chisq = chi, p = Distributions.ccdf(Distributions.Chisq(df), chi)))
            end
        end
        prev = (key, lab)
    end
    if haskey(fits, :regression_loglinear)
        chi = max(0.0, 2 * (fits[:regression].negll - fits[:regression_loglinear].negll))
        push!(tests, ChiSqTest(source = "Loglinear Sigma vs Regression", nparm = 4, df = 1, chisq = chi,
                               p = Distributions.ccdf(Distributions.Chisq(1), chi)))
    end
    haskey(fits, model) || throw(ArgumentError("The $model model could not be fitted for these data."))
    uselog = loglinear_sigma && model === :regression && haskey(fits, :regression_loglinear)
    sel = uselog ? fits[:regression_loglinear] : fits[model]
    θ = sel.theta
    V = sel.cov
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    se = Float64[V[j, j] >= 0 ? sqrt(V[j, j]) : NaN for j in eachindex(θ)]
    pβ = model === :no_effect ? 1 : model === :regression ? 2 : k
    locnames = model === :no_effect ? ["Intercept"] :
               model === :regression ? ["Intercept", "$glabel($xname)"] :
               String["$xname[$(levels[j])]" for j in 1:k]
    ests = LifeParameter[]
    for j in 1:pβ
        lo, hi = _wald_interval(θ[j], se[j], z; positive = false)
        push!(ests, LifeParameter(locnames[j], θ[j], se[j], lo, hi))
    end
    σ = NaN; σse = NaN
    if !fixed && uselog
        for (j, nm) in enumerate(("Log Scale Intercept", "Log Scale $glabel($xname)"))
            lo, hi = _wald_interval(θ[pβ + j], se[pβ + j], z; positive = false)
            push!(ests, LifeParameter(nm, θ[pβ + j], se[pβ + j], lo, hi))
        end
    elseif !fixed
        qγ = length(θ) - pβ
        for j in 1:qγ
            s = exp(θ[pβ + j])
            sse = s * se[pβ + j]
            lo, hi = _wald_interval(s, sse, z; positive = true)
            push!(ests, LifeParameter(qγ == 1 ? "Scale" : "Scale[$(levels[j])]", s, sse, lo, hi))
        end
        if qγ == 1
            σ = exp(θ[end]); σse = σ * se[end]
        end
    else
        σ = 1.0; σse = 0.0
    end
    N = sum(cs.freq)
    kp = length(θ)
    ll = -sel.negll
    aicc = N > kp + 1 ? -2ll + 2kp + 2kp * (kp + 1) / (N - kp - 1) : NaN
    cnt(selk) = sum(cs.freq[i] for i in eachindex(cs.kind) if selk(cs.kind[i]); init = 0)
    return LifeByXResult(response = string(y), x = xname, distribution = fam.key,
                         relationship = relationship, relationship_label = glabel, n = N,
                         n_failed = cnt(_is_failure), n_censored = cnt(==(:right)), level = level,
                         model = model, estimates = ests, sigma = σ, sigma_stderr = σse,
                         loglik = ll, neg2loglik = -2ll, aicc = aicc, bic = -2ll + kp * log(N),
                         nested_models = nested, nested_tests = tests, levels = levels,
                         beta = θ[1:pβ], gamma = θ[(pβ + 1):end], covariance = V,
                         converged = sel.converged, transform = g, loglinear_sigma = uselog,
                         warnings = warnings)
end

# (μ, σ) at x for a Fit Life by X result as a function of θ = [β; γ].
function _lbx_musigma(res::LifeByXResult, θ::Vector{Float64}, xval::Float64)
    pβ = length(res.beta)
    if res.model === :no_effect
        μ = θ[1]
    elseif res.model === :regression
        μ = θ[1] + θ[2] * Float64(res.transform(xval))
    else
        j = findfirst(==(xval), res.levels)
        j === nothing && throw(ArgumentError("x = $xval is not one of the fitted levels $(res.levels)."))
        μ = θ[j]
    end
    γ = θ[(pβ + 1):end]
    σ = isempty(γ) ? 1.0 :
        res.loglinear_sigma ? exp(γ[1] + γ[2] * Float64(res.transform(xval))) :
        length(γ) == 1 ? exp(γ[1]) : exp(γ[findfirst(==(xval), res.levels)])
    return μ, σ
end

"""
    life_by_x_quantile(res, x, p; level = res.level) -> LifeEstimate
    life_by_x_probability(res, x, t; level = res.level) -> LifeEstimate

Quantile (time by which a fraction `p` has failed) and failure probability at
time `t` for the condition `x`, with delta-method limits.
"""
function life_by_x_quantile(res::LifeByXResult, xval::Real, p::Real; level::Real = res.level)
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    fam = _LIFE_FAMILIES[res.distribution]
    θ = vcat(res.beta, res.gamma)
    f = θv -> (ms = _lbx_musigma(res, θv, Float64(xval)); _life_quantile_time(fam, Float64(p), ms[1], ms[2]))
    q, se = _theta_delta(f, θ, res.covariance)
    lo, hi = _wald_interval(q, se, _zlevel(level); positive = fam.log_scale)
    return LifeEstimate(kind = :quantile, argument = Float64(p), estimate = q, stderr = se, lower = lo, upper = hi)
end

function life_by_x_probability(res::LifeByXResult, xval::Real, t::Real; level::Real = res.level)
    fam = _LIFE_FAMILIES[res.distribution]
    θ = vcat(res.beta, res.gamma)
    f = θv -> (ms = _lbx_musigma(res, θv, Float64(xval)); _life_cdf(fam, Float64(t), ms[1], ms[2]))
    pr, se = _theta_delta(f, θ, res.covariance)
    lo, hi = _logit_interval(pr, se, _zlevel(level))
    return LifeEstimate(kind = :probability, argument = Float64(t), estimate = pr, stderr = se, lower = lo, upper = hi)
end

"""
    acceleration_factor(res, x_use, x_test; level = res.level) -> LifeEstimate

The reference Acceleration Factor: the life at the use condition `x_use`
relative to the test condition `x_test`, `exp(μ(x_use) - μ(x_test))` for the
log-location-scale families (the ratio of any quantile), the difference
`μ(x_use) - μ(x_test)` for the location-scale ones.
"""
function acceleration_factor(res::LifeByXResult, x_use::Real, x_test::Real; level::Real = res.level)
    fam = _LIFE_FAMILIES[res.distribution]
    θ = vcat(res.beta, res.gamma)
    f = θv -> begin
        d = _lbx_musigma(res, θv, Float64(x_use))[1] - _lbx_musigma(res, θv, Float64(x_test))[1]
        fam.log_scale ? exp(d) : d
    end
    af, se = _theta_delta(f, θ, res.covariance)
    lo, hi = _wald_interval(af, se, _zlevel(level); positive = fam.log_scale)
    return LifeEstimate(kind = :acceleration_factor, argument = Float64(x_test), estimate = af, stderr = se, lower = lo, upper = hi)
end

# Fit Parametric Survival -----------------------------------------------------------------
"""
    ParametricSurvivalResult

The Fit Model "Parametric Survival" personality report: the counts, Parameter
Estimates (`terms`, `estimate`, `stderr`, `lower`, `upper`, `chisq`,
`pvalue`, `zeroed`), the scale `sigma`, the likelihood summaries, the Whole
Model test, and the Effect Likelihood Ratio / Wald Tests. `covariance` is the
covariance of the retained `[beta; log sigma]`.
"""
Base.@kwdef struct ParametricSurvivalResult
    response::String
    distribution::Symbol
    n::Int
    n_failed::Int
    n_censored::Int
    level::Float64
    effects::Vector{Effect}
    effect_labels::Vector{String}
    terms::Vector{String}
    estimate::Vector{Float64}
    stderr::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
    chisq::Vector{Float64}
    pvalue::Vector{Float64}
    zeroed::Vector{Bool}
    sigma::Float64
    sigma_stderr::Float64
    sigma_lower::Float64
    sigma_upper::Float64
    loglik::Float64
    neg2loglik::Float64
    aicc::Float64
    bic::Float64
    whole_model::ChiSqTest
    lr_tests::Vector{ChiSqTest}
    wald_tests::Vector{ChiSqTest}
    retained::Vector{Int}
    covariance::Matrix{Float64}
    converged::Bool
    rows::Vector{Int}
    design::Any
    warnings::Vector{String}
end

# Align a censored sample with a model frame: both row lists are ascending.
function _align_frame(cs0::CensoredSample, mf)
    csset = Set(cs0.rows)
    mfset = Set(mf.rows)
    keep_mf = Bool[i in csset for i in mf.rows]
    keep_cs = Bool[i in mfset for i in cs0.rows]
    return _subset_sample(cs0, keep_cs), mf.X[keep_mf, :], mf.rows[keep_mf]
end

function _effect_checks(effs::Vector{Effect})
    isempty(effs) && throw(ArgumentError("Fit Model needs at least one effect."))
    for e in effs
        (:random in e.attributes) && throw(ArgumentError("Random effects (\"& Random\") are not supported yet."))
        (:mixture in e.attributes) && throw(ArgumentError("Mixture effects (\"& Mixture\") are not supported yet."))
    end
    return nothing
end

"""
    fit_parametric_survival(dt, y, effects; censor = nothing, censor_code = 1, freq = nothing,
                            distribution = :weibull, level = 0.95,
                            center_polynomials = false) -> ParametricSurvivalResult

The reference Fit Parametric Survival personality: a location-scale regression
of the (log) lifetime on the Fit Model `effects` (effect strings as in
`fit_model`) with a constant scale, for exact, right, left or interval
censored responses (`y` is one column or `(lower, upper)`).
"""
function fit_parametric_survival(dt::DataTable, y, effects; censor = nothing, censor_code = 1,
                                 freq = nothing, distribution::Symbol = :weibull,
                                 level::Real = 0.95, center_polynomials::Bool = false)
    level = _check_level(level)
    fam = _life_family(distribution)
    effs = Effect[parse_effect(e) for e in effects]
    _effect_checks(effs)
    cs0 = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    mf = _model_frame(dt, effs; required = Symbol[], center = center_polynomials)
    ynames = y isa Union{Tuple,AbstractVector} ? Symbol[Symbol(v) for v in y] : [Symbol(y)]
    any(in(mf.used), ynames) && throw(ArgumentError("The response cannot also be an effect."))
    cs, X, rows = _align_frame(cs0, mf)
    n = length(cs.time)
    n >= 2 || throw(ArgumentError("The model needs at least 2 complete rows, got $n."))
    _check_life_support(fam, cs)
    p = size(X, 2)
    retained = _retained_columns(X)
    zeroed = Bool[!(j in retained) for j in 1:p]
    warnings = String[]
    any(zeroed) && push!(warnings, "Collinear columns were zeroed: " * join(mf.terms[zeroed], ", ") * ".")
    fixed = fam.fixed_sigma > 0
    Xs = fixed ? zeros(n, 0) : ones(n, 1)
    μ0, σ0 = _life_start(fam, cs)
    γ0 = fixed ? Float64[] : [log(σ0)]
    pr = length(retained)
    full = _reg_fit(fam, cs, X[:, retained], Xs, vcat([μ0], zeros(pr - 1), γ0))
    full.converged || push!(warnings, "The optimizer did not converge; estimates may be unstable.")
    θ = full.theta
    V = full.cov
    any(!isfinite, V) && push!(warnings, "The information matrix is singular; standard errors are not available.")
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    chi1 = Distributions.Chisq(1)
    est = zeros(p); se = fill(NaN, p); lo = fill(NaN, p); hi = fill(NaN, p)
    cs2 = fill(NaN, p); pv = fill(NaN, p)
    for (a, j) in enumerate(retained)
        est[j] = θ[a]
        se[j] = V[a, a] >= 0 ? sqrt(V[a, a]) : NaN
        lo[j], hi[j] = _wald_interval(est[j], se[j], z; positive = false)
        cs2[j] = isnan(se[j]) ? NaN : (est[j] / se[j])^2
        pv[j] = isnan(cs2[j]) ? NaN : Distributions.ccdf(chi1, cs2[j])
    end
    if fixed
        σ = 1.0; σse = 0.0; σlo = σhi = 1.0
    else
        σ = exp(θ[end])
        σse = V[end, end] >= 0 ? σ * sqrt(V[end, end]) : NaN
        σlo, σhi = _wald_interval(σ, σse, z; positive = true)
    end
    # whole model test: intercept-only reduced model
    reduced = _reg_fit(fam, cs, ones(n, 1), Xs, vcat([μ0], γ0))
    dfm = pr - 1
    chiw = max(0.0, 2 * (reduced.negll - full.negll))
    whole = ChiSqTest(source = "Whole Model", nparm = dfm, df = dfm, chisq = chiw,
                      p = dfm > 0 ? Distributions.ccdf(Distributions.Chisq(dfm), chiw) : NaN)
    lr = ChiSqTest[]
    wald = ChiSqTest[]
    for (ei, e) in enumerate(effs)
        ecols = Int[j + 1 for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        kept = Int[j for j in ecols if j in retained]
        df = length(kept)
        label = effect_label(e)
        if df == 0
            push!(lr, ChiSqTest(source = label, nparm = length(ecols), df = 0, chisq = NaN, p = NaN))
            push!(wald, ChiSqTest(source = label, nparm = length(ecols), df = 0, chisq = NaN, p = NaN))
            continue
        end
        keepcols = Int[j for j in retained if !(j in ecols)]
        idx = Int[findfirst(==(j), retained) for j in keepcols]
        θr0 = vcat(θ[idx], fixed ? Float64[] : [θ[end]])
        red = _reg_fit(fam, cs, X[:, keepcols], Xs, θr0)
        chil = max(0.0, 2 * (red.negll - full.negll))
        push!(lr, ChiSqTest(source = label, nparm = length(ecols), df = df, chisq = chil,
                            p = Distributions.ccdf(Distributions.Chisq(df), chil)))
        eidx = Int[findfirst(==(j), retained) for j in kept]
        βe = θ[eidx]
        Ve = V[eidx, eidx]
        chiwd = try
            max(0.0, (βe' * (LinearAlgebra.Symmetric(Ve) \ βe))[1])
        catch
            NaN
        end
        push!(wald, ChiSqTest(source = label, nparm = length(ecols), df = df, chisq = chiwd,
                              p = isnan(chiwd) ? NaN : Distributions.ccdf(Distributions.Chisq(df), chiwd)))
    end
    N = sum(cs.freq)
    kp = length(θ)
    ll = -full.negll
    aicc = N > kp + 1 ? -2ll + 2kp + 2kp * (kp + 1) / (N - kp - 1) : NaN
    cnt(selk) = sum(cs.freq[i] for i in eachindex(cs.kind) if selk(cs.kind[i]); init = 0)
    design = (cols = mf.cols, infos = mf.infos, retained = retained, family = fam.key,
              theta = θ, fixed = fixed)
    return ParametricSurvivalResult(response = string(y), distribution = fam.key, n = N,
                                    n_failed = cnt(_is_failure), n_censored = cnt(==(:right)),
                                    level = level, effects = effs,
                                    effect_labels = String[effect_label(e) for e in effs],
                                    terms = mf.terms, estimate = est, stderr = se, lower = lo,
                                    upper = hi, chisq = cs2, pvalue = pv, zeroed = zeroed,
                                    sigma = σ, sigma_stderr = σse, sigma_lower = σlo, sigma_upper = σhi,
                                    loglik = ll, neg2loglik = -2ll, aicc = aicc,
                                    bic = -2ll + kp * log(N), whole_model = whole, lr_tests = lr,
                                    wald_tests = wald, retained = retained, covariance = V,
                                    converged = full.converged, rows = rows, design = design,
                                    warnings = warnings)
end

# Design row (with intercept) for new values keyed by column name.
function _design_row(cols::Vector{DesignColumn}, infos, values::AbstractDict)
    vals = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in values)
    x = ones(length(cols) + 1)
    for (j, dc) in enumerate(cols)
        v = 1.0
        for pc in dc.pieces
            haskey(vals, pc.col) || throw(ArgumentError("No value given for column $(pc.col)."))
            v *= _piece_value(pc, infos[pc.col], vals[pc.col])
        end
        x[j + 1] = v
    end
    return x
end

function _ps_musigma(res::ParametricSurvivalResult, θ::Vector{Float64}, values::AbstractDict)
    d = res.design
    xrow = _design_row(d.cols, d.infos, values)[d.retained]
    pr = length(d.retained)
    μ = LinearAlgebra.dot(xrow, θ[1:pr])
    σ = d.fixed ? 1.0 : exp(θ[end])
    return μ, σ
end

"""
    parametric_survival_quantile(res, values, p; level = res.level) -> LifeEstimate
    parametric_survival_probability(res, values, t; level = res.level) -> LifeEstimate

Quantile and failure probability for the covariate `values` (a `Dict` from
column name to value / level), with delta-method limits.
"""
function parametric_survival_quantile(res::ParametricSurvivalResult, values::AbstractDict, p::Real;
                                      level::Real = res.level)
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    fam = _LIFE_FAMILIES[res.distribution]
    θ = res.design.theta
    f = θv -> (ms = _ps_musigma(res, θv, values); _life_quantile_time(fam, Float64(p), ms[1], ms[2]))
    q, se = _theta_delta(f, θ, res.covariance)
    lo, hi = _wald_interval(q, se, _zlevel(level); positive = fam.log_scale)
    return LifeEstimate(kind = :quantile, argument = Float64(p), estimate = q, stderr = se, lower = lo, upper = hi)
end

function parametric_survival_probability(res::ParametricSurvivalResult, values::AbstractDict, t::Real;
                                         level::Real = res.level)
    fam = _LIFE_FAMILIES[res.distribution]
    θ = res.design.theta
    f = θv -> (ms = _ps_musigma(res, θv, values); _life_cdf(fam, Float64(t), ms[1], ms[2]))
    pr, se = _theta_delta(f, θ, res.covariance)
    lo, hi = _logit_interval(pr, se, _zlevel(level))
    return LifeEstimate(kind = :probability, argument = Float64(t), estimate = pr, stderr = se, lower = lo, upper = hi)
end

# ---------------------------------------------------------------------------
# Fit Proportional Hazards (Cox regression)
# ---------------------------------------------------------------------------
# Partial log-likelihood with its gradient and Hessian; ties by Breslow or
# Efron (frequency weights enter as case weights). Observations are processed
# from the largest time down so the risk set is the running sum.
function _cox_loglik(β::Vector{Float64}, X::Matrix{Float64}, t::Vector{Float64},
                     event::Vector{Bool}, w::Vector{Int}, ties::Symbol; derivatives::Bool = true)
    n, p = size(X)
    order = sortperm(t; rev = true)
    η = X * β
    r = exp.(η)
    S0 = 0.0
    S1 = zeros(p)
    S2 = zeros(p, p)
    ℓ = 0.0
    g = zeros(p)
    H = zeros(p, p)
    xi = zeros(p)
    i = 1
    while i <= n
        j = i
        while j < n && t[order[j + 1]] == t[order[i]]
            j += 1
        end
        for k in i:j
            o = order[k]
            wr = w[o] * r[o]
            S0 += wr
            if derivatives
                xi .= @view X[o, :]
                S1 .+= wr .* xi
                S2 .+= wr .* (xi * xi')
            end
        end
        D = Int[order[k] for k in i:j if event[order[k]]]
        if !isempty(D)
            dsum = sum(w[o] for o in D)
            for o in D
                ℓ += w[o] * η[o]
                derivatives && (g .+= w[o] .* @view X[o, :])
            end
            if ties === :breslow
                ℓ -= dsum * log(S0)
                if derivatives
                    m1 = S1 ./ S0
                    g .-= dsum .* m1
                    H .-= dsum .* (S2 ./ S0 .- m1 * m1')
                end
            else
                m = dsum                     # tied individuals: frequency counts replicate rows
                S0D = sum(w[o] * r[o] for o in D)
                S1D = zeros(p); S2D = zeros(p, p)
                if derivatives
                    for o in D
                        xi .= @view X[o, :]
                        S1D .+= (w[o] * r[o]) .* xi
                        S2D .+= (w[o] * r[o]) .* (xi * xi')
                    end
                end
                for jj in 0:(m - 1)
                    frac = jj / m
                    S0j = S0 - frac * S0D
                    ℓ -= log(S0j)
                    if derivatives
                        S1j = S1 .- frac .* S1D
                        S2j = S2 .- frac .* S2D
                        m1 = S1j ./ S0j
                        g .-= m1
                        H .-= S2j ./ S0j .- m1 * m1'
                    end
                end
            end
        end
        i = j + 1
    end
    return ℓ, g, H
end

function _cox_fit(X::Matrix{Float64}, t::Vector{Float64}, event::Vector{Bool}, w::Vector{Int},
                  ties::Symbol; maxiter::Int = 100, tol::Real = 1e-10)
    p = size(X, 2)
    β = zeros(p)
    ℓ, g, H = _cox_loglik(β, X, t, event, w, ties)
    converged = p == 0
    iters = 0
    for it in 1:maxiter
        p == 0 && break
        iters = it
        step = try
            -(LinearAlgebra.Symmetric(H) \ g)
        catch
            g
        end
        (all(isfinite, step) && LinearAlgebra.dot(step, g) > 0) || (step = g)
        τ = 1.0
        improved = false
        βn = β
        ℓn = ℓ
        for _ in 1:50
            βn = β .+ τ .* step
            ℓn, _, _ = _cox_loglik(βn, X, t, event, w, ties; derivatives = false)
            if isfinite(ℓn) && ℓn >= ℓ - 1e-12
                improved = true
                break
            end
            τ /= 2
        end
        improved || break
        Δ = ℓn - ℓ
        β = βn
        ℓ, g, H = _cox_loglik(β, X, t, event, w, ties)
        if abs(Δ) < tol * (1 + abs(ℓ)) && maximum(abs, g) < 1e-6
            converged = true
            break
        end
    end
    return (beta = β, loglik = ℓ, grad = g, hess = H, converged = converged, iterations = iters)
end

"""
    RiskRatio

One row of the reference Risk Ratios report: `effect`, `kind` (`:unit` — per
unit change in the regressor, `:range` — per change over its entire range,
`:levels` — one pair of levels of a nominal effect), `label`, `ratio` and its
limits.
"""
Base.@kwdef struct RiskRatio
    effect::String
    kind::Symbol
    label::String
    ratio::Float64
    lower::Float64
    upper::Float64
end

"""
    BaselineRow

One row of the "Baseline Survival at mean" table: distinct event `time`,
`nevents`, `at_risk`, the Breslow cumulative hazard and the survival at the
mean of the regressors.
"""
Base.@kwdef struct BaselineRow
    time::Float64
    nevents::Int
    at_risk::Int
    cum_hazard::Float64
    survival::Float64
end

"""
    ProportionalHazardsResult

The Fit Proportional Hazards report: counts (`n_events`, `n_censored`),
Parameter Estimates (`terms`, `estimate`, `stderr`, `lower`, `upper`,
`chisq`, `pvalue`, `zeroed`), the Whole Model test (`loglik` full,
`null_loglik` reduced), Effect Likelihood Ratio and Wald Tests, Risk Ratios,
and the Baseline Survival at mean. `ties` is `:breslow` or `:efron`.
"""
Base.@kwdef struct ProportionalHazardsResult
    response::String
    n::Int
    n_events::Int
    n_censored::Int
    level::Float64
    ties::Symbol
    effects::Vector{Effect}
    effect_labels::Vector{String}
    terms::Vector{String}
    estimate::Vector{Float64}
    stderr::Vector{Float64}
    lower::Vector{Float64}
    upper::Vector{Float64}
    chisq::Vector{Float64}
    pvalue::Vector{Float64}
    zeroed::Vector{Bool}
    covariance::Matrix{Float64}
    loglik::Float64
    null_loglik::Float64
    whole_model::ChiSqTest
    lr_tests::Vector{ChiSqTest}
    wald_tests::Vector{ChiSqTest}
    risk_ratios::Vector{RiskRatio}
    baseline::Vector{BaselineRow}
    iterations::Int
    converged::Bool
    retained::Vector{Int}
    rows::Vector{Int}
    warnings::Vector{String}
end

"""
    fit_proportional_hazards(dt, y, effects; censor = nothing, censor_code = 1, freq = nothing,
                             ties = :breslow, level = 0.95,
                             center_polynomials = false) -> ProportionalHazardsResult

The reference Fit Proportional Hazards personality (Cox regression) for a
right-censored response. Nominal effects use the Fit Model effect coding; the
risk ratios between levels do not depend on the coding. `ties` selects the
Breslow (default) or Efron approximation for tied event times (Inferred — the
installed tree does not document the reference's choice).
"""
function fit_proportional_hazards(dt::DataTable, y, effects; censor = nothing, censor_code = 1,
                                  freq = nothing, ties::Symbol = :breslow, level::Real = 0.95,
                                  center_polynomials::Bool = false)
    level = _check_level(level)
    ties in (:breslow, :efron) || throw(ArgumentError("ties must be :breslow or :efron, got :$ties."))
    effs = Effect[parse_effect(e) for e in effects]
    _effect_checks(effs)
    cs0 = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    for (i, k) in enumerate(cs0.kind)
        k in (:exact, :right) || throw(ArgumentError(
            "Fit Proportional Hazards needs exact or right-censored times; row $(cs0.rows[i]) is $k censored."))
    end
    mf = _model_frame(dt, effs; required = Symbol[], center = center_polynomials)
    yname = Symbol(y isa Union{Tuple,AbstractVector} ? first(y) : y)
    yname in mf.used && throw(ArgumentError("The response cannot also be an effect."))
    cs, Xfull, rows = _align_frame(cs0, mf)
    n = length(cs.time)
    n >= 2 || throw(ArgumentError("The model needs at least 2 complete rows, got $n."))
    event = Bool[k === :exact for k in cs.kind]
    any(event) || throw(ArgumentError("Every observation is censored; there are no events."))
    X = Xfull[:, 2:end]                      # no intercept in the partial likelihood
    p = size(X, 2)
    terms = mf.terms[2:end]
    retained = _retained_columns(X; with_intercept = true)
    zeroed = Bool[!(j in retained) for j in 1:p]
    warnings = String[]
    any(zeroed) && push!(warnings, "Collinear columns were zeroed: " * join(terms[zeroed], ", ") * ".")
    Xr = X[:, retained]
    pr = length(retained)
    fit = _cox_fit(Xr, cs.time, event, cs.freq, ties)
    fit.converged || push!(warnings, "The partial likelihood did not converge in $(fit.iterations) iterations (possible monotone likelihood).")
    V = _safe_inverse(-fit.hess)
    any(!isfinite, V) && push!(warnings, "The information matrix is singular; standard errors are not available.")
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    chi1 = Distributions.Chisq(1)
    est = zeros(p); se = fill(NaN, p); lo = fill(NaN, p); hi = fill(NaN, p)
    cs2 = fill(NaN, p); pv = fill(NaN, p)
    for (a, j) in enumerate(retained)
        est[j] = fit.beta[a]
        se[j] = V[a, a] >= 0 ? sqrt(V[a, a]) : NaN
        lo[j] = est[j] - z * se[j]; hi[j] = est[j] + z * se[j]
        cs2[j] = isnan(se[j]) ? NaN : (est[j] / se[j])^2
        pv[j] = isnan(cs2[j]) ? NaN : Distributions.ccdf(chi1, cs2[j])
    end
    ℓ0 = _cox_loglik(zeros(pr), Xr, cs.time, event, cs.freq, ties; derivatives = false)[1]
    chiw = max(0.0, 2 * (fit.loglik - ℓ0))
    whole = ChiSqTest(source = "Whole Model", nparm = pr, df = pr, chisq = chiw,
                      p = pr > 0 ? Distributions.ccdf(Distributions.Chisq(pr), chiw) : NaN)
    lr = ChiSqTest[]
    wald = ChiSqTest[]
    for (ei, e) in enumerate(effs)
        ecols = Int[j for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        kept = Int[j for j in ecols if j in retained]
        df = length(kept)
        label = effect_label(e)
        if df == 0
            push!(lr, ChiSqTest(source = label, nparm = length(ecols), df = 0, chisq = NaN, p = NaN))
            push!(wald, ChiSqTest(source = label, nparm = length(ecols), df = 0, chisq = NaN, p = NaN))
            continue
        end
        keepcols = Int[j for j in retained if !(j in ecols)]
        red = _cox_fit(X[:, keepcols], cs.time, event, cs.freq, ties)
        chil = max(0.0, 2 * (fit.loglik - red.loglik))
        push!(lr, ChiSqTest(source = label, nparm = length(ecols), df = df, chisq = chil,
                            p = Distributions.ccdf(Distributions.Chisq(df), chil)))
        eidx = Int[findfirst(==(j), retained) for j in kept]
        βe = fit.beta[eidx]
        Ve = V[eidx, eidx]
        chiwd = try
            max(0.0, (βe' * (LinearAlgebra.Symmetric(Ve) \ βe))[1])
        catch
            NaN
        end
        push!(wald, ChiSqTest(source = label, nparm = length(ecols), df = df, chisq = chiwd,
                              p = isnan(chiwd) ? NaN : Distributions.ccdf(Distributions.Chisq(df), chiwd)))
    end
    # risk ratios
    rr = RiskRatio[]
    for (ei, e) in enumerate(effs)
        (length(e.terms) == 1 && isempty(e.nest)) || continue
        ecols = Int[j for (j, dc) in enumerate(mf.cols) if dc.effect == ei]
        all(j -> j in retained, ecols) || continue
        info = mf.infos[e.terms[1]]
        label = effect_label(e)
        if info.continuous
            a = findfirst(==(ecols[1]), retained)
            b = fit.beta[a]; s = se[ecols[1]]
            push!(rr, RiskRatio(effect = label, kind = :unit, label = "$label (per unit)",
                                ratio = exp(b), lower = exp(b - z * s), upper = exp(b + z * s)))
            xv = X[:, ecols[1]]
            rng = maximum(xv) - minimum(xv)
            push!(rr, RiskRatio(effect = label, kind = :range, label = "$label (range $rng)",
                                ratio = exp(b * rng), lower = exp((b - z * s) * rng), upper = exp((b + z * s) * rng)))
        else
            lv = info.levels
            k = length(lv)
            eidx = Int[findfirst(==(j), retained) for j in ecols]
            coded = [Float64[_piece_value(mf.cols[j].pieces[1], info, lv[i]) for j in ecols] for i in 1:k]
            for a in 1:k, b in (a + 1):k
                c = coded[a] .- coded[b]
                d = LinearAlgebra.dot(c, fit.beta[eidx])
                var = (c' * V[eidx, eidx] * c)[1]
                s = var >= 0 ? sqrt(var) : NaN
                push!(rr, RiskRatio(effect = label, kind = :levels, label = "$(e.terms[1])[$(lv[a])/$(lv[b])]",
                                    ratio = exp(d), lower = exp(d - z * s), upper = exp(d + z * s)))
            end
        end
    end
    # baseline survival at the mean of the regressors (Breslow estimator)
    base = BaselineRow[]
    wsum = sum(cs.freq)
    xbar = pr > 0 ? vec(sum(Xr .* cs.freq, dims = 1)) ./ wsum : Float64[]
    ηc = pr > 0 ? Xr * fit.beta .- LinearAlgebra.dot(xbar, fit.beta) : zeros(n)
    order = sortperm(cs.time)
    evtimes = sort(unique(cs.time[event]))
    cumh = 0.0
    for te in evtimes
        s0 = 0.0; d = 0; atrisk = 0
        for i in 1:n
            cs.time[i] >= te || continue
            s0 += cs.freq[i] * exp(ηc[i])
            atrisk += cs.freq[i]
            (event[i] && cs.time[i] == te) && (d += cs.freq[i])
        end
        cumh += d / s0
        push!(base, BaselineRow(time = te, nevents = d, at_risk = atrisk, cum_hazard = cumh,
                                survival = exp(-cumh)))
    end
    nev = sum(cs.freq[i] for i in 1:n if event[i])
    return ProportionalHazardsResult(response = string(y), n = wsum, n_events = nev,
                                     n_censored = wsum - nev, level = level, ties = ties,
                                     effects = effs, effect_labels = String[effect_label(e) for e in effs],
                                     terms = terms, estimate = est, stderr = se, lower = lo, upper = hi,
                                     chisq = cs2, pvalue = pv, zeroed = zeroed, covariance = V,
                                     loglik = fit.loglik, null_loglik = ℓ0, whole_model = whole,
                                     lr_tests = lr, wald_tests = wald, risk_ratios = rr, baseline = base,
                                     iterations = fit.iterations, converged = fit.converged,
                                     retained = retained, rows = rows, warnings = warnings)
end

# ---------------------------------------------------------------------------
# Reliability planning (Sample Size Explorers): demonstration and test plans
# ---------------------------------------------------------------------------
"""
    ReliabilityDemonstration

A reliability demonstration plan. Nonparametric (`method = :nonparametric`):
`reliability` is the lower confidence bound demonstrated when at most
`failures` of `n` units fail (confidence `1 - alpha`). Parametric
(`method = :parametric`, Weibull or Lognormal with known `shape`): the plan
additionally gives the `test_time` per unit needed to demonstrate
`target_reliability` at `demo_time`.
"""
Base.@kwdef struct ReliabilityDemonstration
    method::Symbol
    distribution::Symbol
    n::Int
    failures::Int
    alpha::Float64
    reliability::Float64
    target_reliability::Float64
    demo_time::Float64
    shape::Float64
    test_time::Float64
end

# Observed (Reliability_Nonparametric_Demonstration.jsl): the F-quantile form of
# the exact binomial lower bound.
function _demonstrated_reliability(n::Int, r::Int, α::Float64)
    fq = Distributions.quantile(Distributions.FDist(2 * (n - r), 2 * (r + 1)), α)
    sfq = (n - r) / (r + 1) * fq
    return sfq / (1 + sfq)
end

"""
    reliability_demonstration(n; failures = 0, alpha = 0.1, reliability = nothing,
                              demo_time = 1, distribution = :weibull, shape = nothing)

The reference Reliability Demonstration calculators. Without `reliability`
the nonparametric plan: the reliability demonstrated at confidence
`1 - alpha` when at most `failures` of `n` units fail. With `reliability`
(the reliability to demonstrate at `demo_time`) the parametric plan for a
Weibull (`shape` = β) or Lognormal (`shape` = σ) life: the test time per unit.
Formulas are the Observed ones of the builtin scripts.
"""
function reliability_demonstration(n::Integer; failures::Integer = 0, alpha::Real = 0.1,
                                   reliability = nothing, demo_time::Real = 1.0,
                                   distribution::Symbol = :weibull, shape = nothing)
    n >= 2 || throw(ArgumentError("The sample size must be at least 2, got $n."))
    0 <= failures <= n - 1 || throw(ArgumentError("The number of failures must lie in 0:$(n - 1), got $failures."))
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1), got $alpha."))
    R = _demonstrated_reliability(Int(n), Int(failures), Float64(alpha))
    reliability === nothing && return ReliabilityDemonstration(
        method = :nonparametric, distribution = :none, n = n, failures = failures, alpha = alpha,
        reliability = R, target_reliability = NaN, demo_time = NaN, shape = NaN, test_time = NaN)
    distribution in (:weibull, :lognormal) || throw(ArgumentError(
        "The parametric demonstration supports :weibull and :lognormal, got :$distribution."))
    shape === nothing && throw(ArgumentError("The parametric demonstration needs the shape (Weibull β or Lognormal σ)."))
    0 < reliability < 1 || throw(ArgumentError("The reliability to demonstrate must lie in (0, 1), got $reliability."))
    demo_time > 0 || throw(ArgumentError("demo_time must be positive, got $demo_time."))
    shape > 0 || throw(ArgumentError("shape must be positive, got $shape."))
    lprob = -log(R)
    tt = distribution === :weibull ?
         demo_time * (-lprob / log(reliability))^(1 / shape) :
         demo_time * exp((_nor_quantile(1 - exp(-lprob)) - _nor_quantile(1 - reliability)) / shape)
    return ReliabilityDemonstration(method = :parametric, distribution = distribution, n = n,
                                    failures = failures, alpha = alpha, reliability = R,
                                    target_reliability = reliability, demo_time = demo_time,
                                    shape = shape, test_time = tt)
end

"""
    reliability_demonstration_sample_size(; reliability, failures = 0, alpha = 0.1,
                                          test_time = nothing, demo_time = 1,
                                          distribution = :weibull, shape = nothing, max_n = 200_000)

Smallest sample size whose nonparametric demonstrated reliability reaches
`reliability`, or — when `test_time` is given — whose parametric plan needs at
most `test_time` per unit to demonstrate `reliability` at `demo_time`.
"""
function reliability_demonstration_sample_size(; reliability::Real, failures::Integer = 0,
                                               alpha::Real = 0.1, test_time = nothing,
                                               demo_time::Real = 1.0, distribution::Symbol = :weibull,
                                               shape = nothing, max_n::Integer = 200_000)
    0 < reliability < 1 || throw(ArgumentError("reliability must lie in (0, 1), got $reliability."))
    ok(n) = test_time === nothing ?
            _demonstrated_reliability(n, Int(failures), Float64(alpha)) >= reliability :
            reliability_demonstration(n; failures = failures, alpha = alpha, reliability = reliability,
                                      demo_time = demo_time, distribution = distribution,
                                      shape = shape).test_time <= test_time
    lo = max(2, Int(failures) + 1)
    ok(lo) && return lo
    hi = Int(max_n)
    ok(hi) || throw(ArgumentError("No sample size up to $max_n meets the requirement."))
    while hi - lo > 1
        mid = (lo + hi) ÷ 2
        ok(mid) ? (hi = mid) : (lo = mid)
    end
    return hi
end

# Expected per-unit information of (μ, σ) under Type I censoring at the
# standardized time ρ, with σ² factored out: the uncensored part is the
# integral over z ≤ ρ of the squared score, the censored part the mass S(ρ)
# times the squared score of a censored observation. Matches the closed forms
# of Reliability_Life_Testing.jsl (Lognormal) and the commented derivation of
# Reliability_Life_Reference.jsl (Weibull).
function _expected_information(fam::LifeFamily, ρ::Float64)
    zlo = fam.quantile(1e-13)
    zhi = isfinite(ρ) ? ρ : fam.quantile(1 - 1e-13)
    A11 = A12 = A22 = 0.0
    if zhi > zlo
        nodes, weights = _gl_on(zlo, zhi, 800)
        for (z, w) in zip(nodes, weights)
            f = exp(fam.logf(z))
            d = fam.dlogf(z)
            A11 += w * d^2 * f
            A12 += w * d * (z * d + 1) * f
            A22 += w * (z * d + 1)^2 * f
        end
    end
    if isfinite(ρ)
        S = exp(fam.logsf(ρ))
        h = exp(fam.logf(ρ) - fam.logsf(ρ))
        A11 += S * h^2
        A12 += S * ρ * h^2
        A22 += S * ρ^2 * h^2
    end
    return [A11 A12; A12 A22]
end

"""
    ReliabilityTestPlan

A life test plan (the reference Reliability Test Plan explorer): for `n`
units censored at `censor_time`, with the planning values `location` and
`scale` of `distribution`, the large-sample precision of the estimated
quantile (`response = :quantile` at `probability`) or failure probability
(`response = :probability` at `time`). `sigma_approx` is the standard error
of the standardized estimate (the builtin's `sigapprox`), `precision` the
Observed response for `direction` / `interval_type` (relative widths and
interval ratios for the quantile of a log-location-scale life, probability
widths and ratios for the failure probability), and `lower` / `upper` the
implied interval. `information` is the per-unit expected information.
"""
Base.@kwdef struct ReliabilityTestPlan
    distribution::Symbol
    response::Symbol
    direction::Symbol
    interval_type::Symbol
    n::Int
    level::Float64
    censor_time::Float64
    location::Float64
    scale::Float64
    probability::Float64
    time::Float64
    estimate::Float64
    z::Float64
    sigma_approx::Float64
    precision::Float64
    lower::Float64
    upper::Float64
    expected_fraction_failing::Float64
    information::Matrix{Float64}
end

function _test_plan_setup(distribution::Symbol, location, scale, alpha, beta, censor_time)
    fam = _life_family(distribution)
    if distribution === :weibull && (alpha !== nothing || beta !== nothing)
        (alpha === nothing || beta === nothing) && throw(ArgumentError("Give both the Weibull alpha and beta."))
        location = log(Float64(alpha)); scale = 1 / Float64(beta)
    end
    if fam.fixed_sigma > 0
        location === nothing && throw(ArgumentError("The Exponential plan needs location = log(θ)."))
        scale = fam.fixed_sigma
    end
    (location === nothing || scale === nothing) && throw(ArgumentError("The plan needs location and scale planning values."))
    μ = Float64(location); σ = Float64(scale)
    σ > 0 || throw(ArgumentError("scale must be positive, got $σ."))
    censor_time > 0 || fam.log_scale == false || throw(ArgumentError("censor_time must be positive for $(fam.label)."))
    ρ = fam.log_scale ? (log(Float64(censor_time)) - μ) / σ : (Float64(censor_time) - μ) / σ
    A = _expected_information(fam, ρ)
    Σ = fam.fixed_sigma > 0 ? [1 / A[1, 1];;] : _safe_inverse(A)
    return fam, μ, σ, ρ, A, Σ
end

function _test_plan_eval(fam, μ, σ, ρ, A, Σ, n, response, probability, time, direction, interval_type, level)
    quad(z) = size(Σ, 1) == 1 ? Σ[1, 1] : Σ[1, 1] + 2 * Σ[1, 2] * z + Σ[2, 2] * z^2
    zc = Distributions.quantile(Distributions.Normal(), level)
    z2 = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    if response === :quantile
        zq = fam.quantile(probability)
        s = sqrt(σ^2 * quad(zq) / n)
        est = _life_quantile_time(fam, probability, μ, σ)
        if fam.log_scale
            if direction === :lower
                prec = 1 - exp(-zc * s); lo = est * exp(-zc * s); hi = est
            elseif direction === :upper
                prec = exp(zc * s) - 1; lo = est; hi = est * exp(zc * s)
            else
                prec = interval_type === :ratio ? exp(z2 * s) : exp(z2 * s) - exp(-z2 * s)
                lo = est * exp(-z2 * s); hi = est * exp(z2 * s)
            end
        else
            if direction === :lower
                prec = zc * s; lo = est - zc * s; hi = est
            elseif direction === :upper
                prec = zc * s; lo = est; hi = est + zc * s
            else
                prec = interval_type === :ratio ? NaN : 2 * z2 * s
                lo = est - z2 * s; hi = est + z2 * s
            end
        end
        return est, zq, s, prec, lo, hi
    end
    zt = fam.log_scale ? (log(time) - μ) / σ : (time - μ) / σ
    s = sqrt(quad(zt) / n)
    F = fam.cdf(zt)
    if direction === :lower
        lo = fam.cdf(zt - zc * s); hi = F; prec = F - lo
    elseif direction === :upper
        lo = F; hi = fam.cdf(zt + zc * s); prec = hi - F
    else
        lo = fam.cdf(zt - z2 * s); hi = fam.cdf(zt + z2 * s)
        prec = interval_type === :ratio ? sqrt(hi / lo) : hi - lo
    end
    return F, zt, s, prec, lo, hi
end

"""
    reliability_test_plan(n; distribution = :weibull, location = nothing, scale = nothing,
                          alpha = nothing, beta = nothing, censor_time, response = :quantile,
                          probability = 0.1, time = nothing, direction = :two_sided,
                          interval_type = :ratio, level = 0.95) -> ReliabilityTestPlan

Large-sample precision of a life test of `n` units censored at `censor_time`
(the reference Reliability Test Plan). Planning values are `location` / `scale`
on the working scale, or `alpha` / `beta` for the Weibull. `response` is
`:quantile` (at `probability`) or `:probability` (at `time`); `direction` is
`:lower`, `:upper` or `:two_sided`; `interval_type` (`:ratio` or
`:difference`) applies to two-sided plans.
"""
function reliability_test_plan(n::Integer; distribution::Symbol = :weibull, location = nothing,
                               scale = nothing, alpha = nothing, beta = nothing, censor_time::Real,
                               response::Symbol = :quantile, probability::Real = 0.1, time = nothing,
                               direction::Symbol = :two_sided, interval_type::Symbol = :ratio,
                               level::Real = 0.95)
    level = _check_level(level)
    n >= 2 || throw(ArgumentError("The sample size must be at least 2, got $n."))
    response in (:quantile, :probability) || throw(ArgumentError("response must be :quantile or :probability."))
    direction in (:lower, :upper, :two_sided) || throw(ArgumentError("direction must be :lower, :upper or :two_sided."))
    interval_type in (:ratio, :difference) || throw(ArgumentError("interval_type must be :ratio or :difference."))
    response === :quantile && !(0 < probability < 1) && throw(ArgumentError("probability must lie in (0, 1)."))
    response === :probability && time === nothing && throw(ArgumentError("response = :probability needs a time."))
    fam, μ, σ, ρ, A, Σ = _test_plan_setup(distribution, location, scale, alpha, beta, censor_time)
    t = time === nothing ? NaN : Float64(time)
    est, zv, s, prec, lo, hi = _test_plan_eval(fam, μ, σ, ρ, A, Σ, Int(n), response, Float64(probability),
                                               t, direction, interval_type, level)
    return ReliabilityTestPlan(distribution = fam.key, response = response, direction = direction,
                               interval_type = interval_type, n = n, level = level,
                               censor_time = Float64(censor_time), location = μ, scale = σ,
                               probability = response === :quantile ? Float64(probability) : NaN,
                               time = t, estimate = est, z = zv, sigma_approx = s, precision = prec,
                               lower = lo, upper = hi, expected_fraction_failing = fam.cdf(ρ),
                               information = A)
end

"""
    reliability_test_plan_sample_size(target; kwargs...) -> Int

Smallest `n` whose `reliability_test_plan(n; kwargs...)` precision is at most
`target` (an interval ratio, relative or absolute width, or probability width).
"""
function reliability_test_plan_sample_size(target::Real; max_n::Integer = 10_000_000, kwargs...)
    ok(n) = (p = reliability_test_plan(n; kwargs...).precision; isfinite(p) && p <= target)
    lo = 2
    ok(lo) && return lo
    hi = Int(max_n)
    ok(hi) || throw(ArgumentError("No sample size up to $max_n reaches the precision $target."))
    while hi - lo > 1
        mid = (lo + hi) ÷ 2
        ok(mid) ? (hi = mid) : (lo = mid)
    end
    return hi
end

# ---------------------------------------------------------------------------
# Recurrence Analysis — mean cumulative function (pass 2)
# ---------------------------------------------------------------------------
# Observed grammar: Recurrence Analysis(Y(:Age), Cost(:Cost), Label(:System),
# Grouping(:G), Fit Model(Model Type("Power Nonhomogeneous Poisson Process" |
# "Proportional Intensity Poisson Process" | "Loglinear" | …), Test
# Homogeneity)); report MCF, MCF Std, MCF LCL, MCF UCL, MCF Differences
# Between Groups MCF(A)-MCF(B), Number of recurrences, "Recurrence after end
# of service", "System Labels that did not end service". A cost of zero marks
# the end-of-service age of a system (Inferred from the messages and the
# sample tables; the reference's documentation convention).
"""
    MCFRow

One row of the MCF table: event `age`, systems `at_risk`, number of `events`
and total `cost` at that age, the mean `increment`, the mean cumulative
function `mcf`, its standard error (Nelson / Lawless-Nadeau) and limits.
"""
Base.@kwdef struct MCFRow
    age::Float64
    at_risk::Int
    events::Int
    cost::Float64
    increment::Float64
    mcf::Float64
    stderr::Float64
    lower::Float64
    upper::Float64
end

"""
    MCFGroup

The MCF of one group: `systems` with their `end_ages`, the number of
recurrences and total cost, and the `rows` of the table.
"""
Base.@kwdef struct MCFGroup
    name::String
    systems::Vector{String}
    end_ages::Vector{Float64}
    n_events::Int
    total_cost::Float64
    rows::Vector{MCFRow}
end

Base.@kwdef struct MCFDifferenceRow
    age::Float64
    difference::Float64
    stderr::Float64
    lower::Float64
    upper::Float64
end

"""
    MCFDifference

The reference "MCF Differences Between Groups" MCF(a) − MCF(b) over the union
of the two groups' event ages, with normal limits from the independent
variances.
"""
Base.@kwdef struct MCFDifference
    a::String
    b::String
    rows::Vector{MCFDifferenceRow}
end

"""
    RecurrenceModel

A parametric recurrence model fitted to the pooled event counts (`:homogeneous`
Poisson process, `:power` nonhomogeneous Poisson process λβt^(β−1), or
`:loglinear` exp(γ₀ + γ₁t)), with Wald standard errors and the reference
"Test Homogeneity" likelihood-ratio test against the homogeneous process.
"""
Base.@kwdef struct RecurrenceModel
    model::Symbol
    label::String
    parameters::Vector{String}
    estimate::Vector{Float64}
    stderr::Vector{Float64}
    lower::Vector{Float64} = Float64[]
    upper::Vector{Float64} = Float64[]
    loglik::Float64
    n_events::Int
    exposure::Float64
    homogeneity::Union{Nothing,ChiSqTest}
    lr_tests::Vector{ChiSqTest} = ChiSqTest[]
    n_params::Int = length(estimate)
end

"""
    RecurrenceResult

The Recurrence Analysis report: one `MCFGroup` per level of the grouping
column, the pairwise `differences`, and the optional parametric `model`.
"""
Base.@kwdef struct RecurrenceResult
    response::String
    level::Float64
    groups::Vector{MCFGroup}
    differences::Vector{MCFDifference}
    model::Union{Nothing,RecurrenceModel}
    warnings::Vector{String}
end

# Nelson's MCF with the Lawless-Nadeau variance (independent systems): the
# per-system contributions Σᵢ (cᵢⱼ − c̄ᵢ)/rᵢ are accumulated and squared.
function _mcf_rows(ages::Vector{Float64}, costs::Vector{Float64}, sys::Vector{Int},
                   end_age::Vector{Float64}, level::Float64)
    nsys = length(end_age)
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    rows = MCFRow[]
    mcf = 0.0
    contrib = zeros(nsys)
    for t in sort(unique(ages))
        atrisk = Int[j for j in 1:nsys if end_age[j] >= t]
        r = length(atrisk)
        r == 0 && continue
        cj = zeros(nsys)
        nev = 0
        for i in eachindex(ages)
            ages[i] == t || continue
            cj[sys[i]] += costs[i]
            nev += 1
        end
        total = sum(cj[j] for j in atrisk)
        inc = total / r
        mcf += inc
        for j in atrisk
            contrib[j] += (cj[j] - inc) / r
        end
        se = sqrt(sum(abs2, contrib))
        push!(rows, MCFRow(age = t, at_risk = r, events = nev, cost = total, increment = inc,
                           mcf = mcf, stderr = se, lower = mcf - z * se, upper = mcf + z * se))
    end
    return rows
end

# MCF value and variance at age t (step function; 0 before the first event).
function _mcf_at(rows::Vector{MCFRow}, t::Float64)
    m = 0.0; v = 0.0
    for r in rows
        r.age <= t || break
        m = r.mcf; v = r.stderr^2
    end
    return m, v
end

# Parametric recurrence models on the pooled events with system-level scale
# effects (a multiplicative factor exp(xᵀγ) on the intensity — the reference
# "Proportional Intensity Poisson Process") and shape effects (β or γ₁ varies
# with exp(hᵀδ)); `sysev` maps each event to its system.
function _recurrence_model(model::Symbol, times::Vector{Float64}, sysev::Vector{Int},
                           exposure::Vector{Float64}, level::Float64;
                           Xs::Matrix{Float64} = zeros(length(exposure), 0),
                           Xh::Matrix{Float64} = zeros(length(exposure), 0),
                           scale_terms::Vector{String} = String[], shape_terms::Vector{String} = String[],
                           scale_groups::Vector{Int} = Int[], shape_groups::Vector{Int} = Int[],
                           effect_labels::Vector{String} = String[])
    model in (:homogeneous, :power, :loglinear) || throw(ArgumentError(
        "model must be :homogeneous, :power or :loglinear, got :$model."))
    N = length(times)
    N > 0 || throw(ArgumentError("The recurrence model needs at least one event."))
    J = length(exposure)
    qs = size(Xs, 2); qh = size(Xh, 2)
    (model === :homogeneous && qh > 0) && throw(ArgumentError("The homogeneous process has no shape to model."))
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    E = sum(exposure)
    # θ layout: base parameters, then γ (scale effects), then δ (shape effects)
    nb = model === :homogeneous ? 1 : 2
    function negll(θ, cols_s::Vector{Int}, cols_h::Vector{Int})
        γ = θ[(nb + 1):(nb + length(cols_s))]
        δ = θ[(nb + length(cols_s) + 1):end]
        sfac = Float64[exp(LinearAlgebra.dot(view(Xs, j, cols_s), γ)) for j in 1:J]
        hfac = Float64[exp(LinearAlgebra.dot(view(Xh, j, cols_h), δ)) for j in 1:J]
        ll = 0.0
        if model === :homogeneous
            λn = exp(θ[1])
            for i in 1:N
                ll += θ[1] + log(sfac[sysev[i]])
            end
            ll -= λn * sum(sfac[j] * exposure[j] for j in 1:J)
        elseif model === :power
            λn = exp(θ[1]); βn = exp(θ[2])
            for i in 1:N
                βj = βn * hfac[sysev[i]]
                times[i] > 0 || return 1e300
                ll += θ[1] + log(sfac[sysev[i]]) + log(βj) + (βj - 1) * log(times[i])
            end
            ll -= λn * sum(sfac[j] * exposure[j]^(βn * hfac[j]) for j in 1:J)
        else
            γ0, γ1 = θ[1], θ[2]
            for i in 1:N
                ll += γ0 + log(sfac[sysev[i]]) + (γ1 * hfac[sysev[i]]) * times[i]
            end
            for j in 1:J
                g1 = γ1 * hfac[j]
                cum = abs(g1) < 1e-12 ? exposure[j] : (exp(g1 * exposure[j]) - 1) / g1
                ll -= exp(γ0) * sfac[j] * cum
            end
        end
        return isfinite(ll) ? -ll : 1e300
    end
    λh = N / E
    base0 = model === :homogeneous ? [log(λh)] : [log(λh), 0.0]
    function fitcols(cols_s, cols_h)
        f = θ -> negll(θ, cols_s, cols_h)
        θ0 = vcat(base0, zeros(length(cols_s)), zeros(length(cols_h)))
        θfit, nllfit, _ = _minimize(f, θ0)          # names distinct from the outer θ
        (θ = θfit, nll = nllfit, cov = _safe_inverse(_fd_hessian_f(f, θfit)))
    end
    full = fitcols(collect(1:qs), collect(1:qh))
    θ = full.θ; V = full.cov
    labels = String[]; est = Float64[]; se = Float64[]; lo = Float64[]; hi = Float64[]
    function pushparam(label, value, sev, positive)
        push!(labels, label); push!(est, value); push!(se, sev)
        l, h = _wald_interval(value, sev, z; positive = positive)
        push!(lo, l); push!(hi, h)
    end
    sd(i) = V[i, i] >= 0 ? sqrt(V[i, i]) : NaN
    if model === :homogeneous
        λ = exp(θ[1]); pushparam("Intensity", λ, λ * sd(1), true)
        label = "Homogeneous Poisson Process"
    elseif model === :power
        λ = exp(θ[1]); β = exp(θ[2])
        pushparam("λ", λ, λ * sd(1), true); pushparam("β", β, β * sd(2), true)
        label = qs > 0 ? "Proportional Intensity Poisson Process" : "Power Nonhomogeneous Poisson Process"
    else
        pushparam("γ₀", θ[1], sd(1), false); pushparam("γ₁", θ[2], sd(2), false)
        label = "Loglinear Nonhomogeneous Poisson Process"
    end
    for (a, t) in enumerate(scale_terms)
        pushparam("Scale: " * t, θ[nb + a], sd(nb + a), false)
    end
    for (a, t) in enumerate(shape_terms)
        pushparam("Shape: " * t, θ[nb + qs + a], sd(nb + qs + a), false)
    end
    # homogeneity: the same scale effects with a constant intensity in time
    test = nothing
    if model !== :homogeneous
        fh = θ -> begin
            θb = model === :power ? vcat([θ[1], 0.0], θ[2:(1 + qs)]) : vcat([θ[1], 0.0], θ[2:(1 + qs)])
            negll(θb, collect(1:qs), Int[])
        end
        θh, nllh, _ = _minimize(fh, vcat([log(λh)], zeros(qs)))
        chi = max(0.0, 2 * (nllh - full.nll))
        df = 1 + qh
        test = ChiSqTest(source = model === :power ? "Test Homogeneity (β = 1)" : "Test Homogeneity (γ₁ = 0)",
                         nparm = df, df = df, chisq = chi, p = Distributions.ccdf(Distributions.Chisq(df), chi))
    end
    lr = ChiSqTest[]
    for (ei, lab) in enumerate(effect_labels)
        cs_ = Int[c for c in 1:qs if scale_groups[c] != ei]
        ch_ = Int[c for c in 1:qh if shape_groups[c] != ei]
        df = (qs - length(cs_)) + (qh - length(ch_))
        df > 0 || continue
        red = fitcols(cs_, ch_)
        chi = max(0.0, 2 * (red.nll - full.nll))
        push!(lr, ChiSqTest(source = lab, nparm = df, df = df, chisq = chi,
                            p = Distributions.ccdf(Distributions.Chisq(df), chi)))
    end
    return RecurrenceModel(model = model, label = label, parameters = labels, estimate = est, stderr = se,
                           lower = lo, upper = hi, loglik = -full.nll, n_events = N, exposure = E,
                           homogeneity = test, lr_tests = lr, n_params = length(θ))
end

"""
    recurrence_analysis(dt, y; label, cost = nothing, by = nothing, end_of_service = nothing,
                        level = 0.95, model = nothing) -> RecurrenceResult

The reference Recurrence Analysis: the mean cumulative function (number or
cost of recurrences per system) against age. `y` is the age column, `label`
the system identifier, `cost` the cost of each recurrence (default 1). A row
with cost 0 marks the end-of-service age of its system; `end_of_service` may
instead name a column holding the end age. Systems without an end marker are
taken to end at their last age (with a note), recurrences after the end are
dropped (with a note). `by` groups the systems; pairwise MCF differences are
reported. `model` adds a parametric fit (`:homogeneous`, `:power`,
`:loglinear`) to the pooled event ages with the homogeneity test.
"""
function recurrence_analysis(dt::DataTable, y; label, cost = nothing, by = nothing,
                             end_of_service = nothing, level::Real = 0.95, model = nothing,
                             scale_effects = String[], shape_effects = String[])
    level = _check_level(level)
    yname = Symbol(y); lname = Symbol(label)
    for c in (yname, lname)
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
    end
    cname = cost === nothing ? nothing : Symbol(cost)
    cname === nothing || has_column(dt, cname) || throw(ArgumentError("Unknown cost column $cname."))
    ename = end_of_service === nothing ? nothing : Symbol(end_of_service)
    ename === nothing || has_column(dt, ename) || throw(ArgumentError("Unknown end-of-service column $ename."))
    gname = by === nothing ? nothing : Symbol(by)
    gname === nothing || has_column(dt, gname) || throw(ArgumentError("Unknown grouping column $gname."))
    warnings = String[]
    ages = Float64[]; costs = Float64[]; labels = String[]; ends = Float64[]; grp = String[]
    for i in 1:QFData.n_rows(dt)
        a = _num_or_nothing(column(dt, yname).data[i])
        l = column(dt, lname).data[i]
        (a === nothing || l === missing) && continue
        c = cname === nothing ? 1.0 : _num_or_nothing(column(dt, cname).data[i])
        c === nothing && continue
        e = ename === nothing ? NaN : something(_num_or_nothing(column(dt, ename).data[i]), NaN)
        g = gname === nothing ? "" : string(column(dt, gname).data[i])
        push!(ages, a); push!(costs, c); push!(labels, string(l)); push!(ends, e); push!(grp, g)
    end
    isempty(ages) && throw(ArgumentError("No complete recurrence rows."))
    systems = unique(labels)
    sysidx = Dict(s => i for (i, s) in enumerate(systems))
    nsys = length(systems)
    end_age = fill(NaN, nsys)
    for i in eachindex(ages)
        j = sysidx[labels[i]]
        if ename !== nothing
            isfinite(ends[i]) && (end_age[j] = isnan(end_age[j]) ? ends[i] : max(end_age[j], ends[i]))
        elseif costs[i] == 0
            end_age[j] = isnan(end_age[j]) ? ages[i] : max(end_age[j], ages[i])
        end
    end
    unended = String[]
    for j in 1:nsys
        if isnan(end_age[j])
            end_age[j] = maximum(ages[i] for i in eachindex(ages) if labels[i] == systems[j])
            push!(unended, systems[j])
        end
    end
    isempty(unended) || push!(warnings, "System Labels that did not end service: " * join(unended, ", ") * " (taken to end at their last age).")
    isevent = Bool[costs[i] != 0 for i in eachindex(ages)]
    late = Int[i for i in eachindex(ages) if isevent[i] && ages[i] > end_age[sysidx[labels[i]]]]
    isempty(late) || push!(warnings, "Recurrence after end of service in $(length(late)) row(s); they were dropped.")
    keep = Bool[isevent[i] && !(i in late) for i in eachindex(ages)]
    sysgroup = Dict{String,String}()
    for i in eachindex(ages)
        haskey(sysgroup, labels[i]) || (sysgroup[labels[i]] = grp[i])
    end
    gl = unique(String[sysgroup[s] for s in systems])
    sort!(gl)
    groups = MCFGroup[]
    for g in gl
        gs = String[s for s in systems if sysgroup[s] == g]
        gidx = Dict(s => i for (i, s) in enumerate(gs))
        rows_i = Int[i for i in eachindex(ages) if keep[i] && sysgroup[labels[i]] == g]
        ea = Float64[end_age[sysidx[s]] for s in gs]
        rows = _mcf_rows(ages[rows_i], costs[rows_i], Int[gidx[labels[i]] for i in rows_i], ea, level)
        push!(groups, MCFGroup(name = g, systems = gs, end_ages = ea, n_events = length(rows_i),
                               total_cost = sum(costs[rows_i]; init = 0.0), rows = rows))
    end
    diffs = MCFDifference[]
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    for a in 1:length(groups), b in (a + 1):length(groups)
        ts = sort(unique(vcat([r.age for r in groups[a].rows], [r.age for r in groups[b].rows])))
        drows = MCFDifferenceRow[]
        for t in ts
            ma, va = _mcf_at(groups[a].rows, t)
            mb, vb = _mcf_at(groups[b].rows, t)
            se = sqrt(va + vb)
            push!(drows, MCFDifferenceRow(age = t, difference = ma - mb, stderr = se,
                                          lower = ma - mb - z * se, upper = ma - mb + z * se))
        end
        push!(diffs, MCFDifference(a = groups[a].name, b = groups[b].name, rows = drows))
    end
    fitted = nothing
    if model !== nothing
        times = ages[keep]
        sysev = Int[sysidx[labels[i]] for i in eachindex(ages) if keep[i]]
        seffs = Effect[parse_effect(e) for e in scale_effects]
        heffs = Effect[parse_effect(e) for e in shape_effects]
        alleffs = vcat(seffs, heffs)
        Xs = zeros(nsys, 0); Xh = zeros(nsys, 0)
        sterms = String[]; hterms = String[]; sgroups = Int[]; hgroups = Int[]
        if !isempty(alleffs)
            # one row per system with the covariate values of its first row
            used = unique(vcat([vcat(e.terms, e.nest) for e in alleffs]...))
            firstrow = Dict{String,Int}()
            for i in eachindex(labels)
                haskey(firstrow, labels[i]) || (firstrow[labels[i]] = i)
            end
            rowidx = Int[0 for _ in systems]
            for i in 1:QFData.n_rows(dt)
                l = column(dt, lname).data[i]
                l === missing && continue
                haskey(sysidx, string(l)) || continue
                j = sysidx[string(l)]
                rowidx[j] == 0 && (rowidx[j] = i)
            end
            syscols = Column[Column(String(c), [column(dt, c).data[rowidx[j]] for j in 1:nsys]) for c in used]
            sysdt = DataTable("systems"; columns = syscols)
            for c in used
                set_modeling_type!(sysdt, c, modeling_type(column(dt, c)))
            end
            if !isempty(seffs)
                mf = _model_frame(sysdt, seffs; required = Symbol[], center = false)
                length(mf.rows) == nsys || throw(ArgumentError("Every system needs complete scale-effect values."))
                Xs = mf.X[:, 2:end]; sterms = mf.terms[2:end]
                sgroups = Int[dc.effect for dc in mf.cols]
            end
            if !isempty(heffs)
                mf = _model_frame(sysdt, heffs; required = Symbol[], center = false)
                length(mf.rows) == nsys || throw(ArgumentError("Every system needs complete shape-effect values."))
                Xh = mf.X[:, 2:end]; hterms = mf.terms[2:end]
                hgroups = Int[dc.effect + length(seffs) for dc in mf.cols]
            end
        end
        fitted = _recurrence_model(Symbol(model), times, sysev, end_age, level;
                                   Xs = Xs, Xh = Xh, scale_terms = sterms, shape_terms = hterms,
                                   scale_groups = sgroups, shape_groups = hgroups,
                                   effect_labels = String[effect_label(e) for e in alleffs])
    end
    return RecurrenceResult(response = string(y), level = level, groups = groups, differences = diffs,
                            model = fitted, warnings = warnings)
end

# ---------------------------------------------------------------------------
# Reliability Growth — power-law (Crow-AMSAA) nonhomogeneous Poisson processes
# ---------------------------------------------------------------------------
# Observed grammar: Reliability Growth(Input Format(Time to Event), Time to
# Event(:T) | Time to Event(:Start, :End), Event Count(:Fixes), Phase(:P),
# Crow AMSAA | Crow AMSAA with Modified MLE | Fixed Parameter Crow AMSAA |
# Piecewise Weibull NHPP | Reinitialized Weibull NHPP | Piecewise Weibull NHPP
# Change Point Detection); report Models, lambda / beta estimates with
# Covariance Matrix, Cumulative Events, MTBF, Intensity, Achieved MTBF,
# Reliability Growth Slope, Duane Plot / Cumulative MTBF, Goodness of Fit
# (Cramer von Mises, Chi-Square), Equal Interval / Customized Average MTBF;
# the first row of each phase carries Event Count 0 (its time is the phase
# start). Piecewise Weibull NHPP: "one beta parameter for each phase and one
# lambda parameter" — the cumulative function is continuous at phase changes
# (Inferred form of the continuity). Dates format is deferred.
"""
    GrowthEventRow

One distinct event time of the Reliability Growth data: `events` at that time,
`cumulative_events`, the Duane plot ordinate `cumulative_mtbf` =
time / cumulative events, the fitted cumulative count and the `phase`.
"""
Base.@kwdef struct GrowthEventRow
    time::Float64
    events::Int
    cumulative_events::Int
    cumulative_mtbf::Float64
    fitted_cumulative::Float64
    phase::String
end

"""
    GrowthPhase

One phase of a Reliability Growth fit: its time window, events, and the
power-law parameters `lambda`, `beta` (with Wald standard errors and limits
for `beta`) that apply on that window.
"""
Base.@kwdef struct GrowthPhase
    name::String
    start::Float64
    stop::Float64
    n_events::Int
    lambda::Float64
    beta::Float64
    lambda_stderr::Float64
    beta_stderr::Float64
    beta_lower::Float64
    beta_upper::Float64
end

"""
    GrowthGoodnessOfFit

The Goodness of Fit report: the Cramer-von Mises statistic of MIL-HDBK-189
(exact event times, unbiased β; p-value by seeded parametric bootstrap) or the
Pearson chi-square of the interval counts (`df` = intervals − 2).
"""
Base.@kwdef struct GrowthGoodnessOfFit
    method::String
    statistic::Float64
    p::Float64
    df::Int
end

Base.@kwdef struct AverageMTBFRow
    start::Float64
    stop::Float64
    events::Int
    mtbf::Float64
end

"""
    ReliabilityGrowthResult

The Reliability Growth report for one model: the counts and truncation type,
the fitted `phases` (one for the single-phase models), the single-phase
`lambda` / `beta` with standard errors and limits (NaN for multi-phase
models), `covariance` of (λ, β₁, …), `loglik`, the Achieved MTBF at the end
of the test with limits, `growth_slope` (the Duane slope 1 − β of the last
phase), the per-time `rows`, the Goodness of Fit, the detected
`change_point` (NaN unless requested) and the Average MTBF table.
"""
Base.@kwdef struct ReliabilityGrowthResult
    model::Symbol
    label::String
    n_events::Int
    start_time::Float64
    end_time::Float64
    truncation::Symbol
    phases::Vector{GrowthPhase}
    lambda::Float64
    beta::Float64
    lambda_stderr::Float64
    beta_stderr::Float64
    lambda_lower::Float64
    lambda_upper::Float64
    beta_lower::Float64
    beta_upper::Float64
    covariance::Matrix{Float64}
    loglik::Float64
    achieved_mtbf::Float64
    achieved_mtbf_lower::Float64
    achieved_mtbf_upper::Float64
    growth_slope::Float64
    rows::Vector{GrowthEventRow}
    gof::Union{Nothing,GrowthGoodnessOfFit}
    change_point::Float64
    average_mtbf::Vector{AverageMTBFRow}
    level::Float64
    warnings::Vector{String}
end

# Piecewise power law with a continuous cumulative function: phase k on
# [bounds[k], bounds[k+1]) has Λ(t) = λₖ t^βₖ with λ₁ = λ and
# λₖ = λₖ₋₁ τ^(βₖ₋₁ − βₖ) at the phase start τ = bounds[k].
function _pw_lambdas(λ::Float64, βs::Vector{Float64}, bounds::Vector{Float64})
    λs = zeros(length(βs))
    λs[1] = λ
    for k in 2:length(βs)
        τ = bounds[k]
        λs[k] = τ > 0 ? λs[k - 1] * τ^(βs[k - 1] - βs[k]) : λs[k - 1]
    end
    return λs
end

_pw_phase(t::Float64, bounds::Vector{Float64}) = clamp(searchsortedlast(bounds, t), 1, length(bounds))
_pw_cum(t::Float64, λs, βs, bounds) = (k = _pw_phase(t, bounds); λs[k] * t^βs[k])
_pw_intensity(t::Float64, λs, βs, bounds) = (k = _pw_phase(t, bounds); λs[k] * βs[k] * t^(βs[k] - 1))

# Negative log-likelihood of exact event times with counts on [s, T].
function _growth_negll(θ::Vector{Float64}, times::Vector{Float64}, counts::Vector{Int},
                       bounds::Vector{Float64}, s::Float64, T::Float64;
                       evph::Union{Nothing,Vector{Int}} = nothing)
    λ = exp(θ[1]); βs = exp.(θ[2:end])
    λs = _pw_lambdas(λ, βs, bounds)
    ll = 0.0
    for i in eachindex(times)
        counts[i] > 0 || continue
        k = evph === nothing ? _pw_phase(times[i], bounds) : evph[i]
        it = λs[k] * βs[k] * times[i]^(βs[k] - 1)
        it > 0 || return 1e300
        ll += counts[i] * log(it)
    end
    ll -= _pw_cum(T, λs, βs, bounds) - (s > 0 ? _pw_cum(s, λs, βs, bounds) : 0.0)
    return isfinite(ll) ? -ll : 1e300
end

# Negative log-likelihood of interval counts (single phase).
function _growth_interval_negll(θ::Vector{Float64}, lo::Vector{Float64}, hi::Vector{Float64},
                                counts::Vector{Int})
    λ = exp(θ[1]); β = exp(θ[2])
    ll = 0.0
    for k in eachindex(lo)
        m = λ * (hi[k]^β - lo[k]^β)
        m > 0 || return 1e300
        ll += counts[k] * log(m) - m
    end
    return isfinite(ll) ? -ll : 1e300
end

# Closed-form Crow-AMSAA estimates on [0, T].
function _crow_amsaa_closed(times::Vector{Float64}, counts::Vector{Int}, T::Float64)
    N = sum(counts)
    denom = sum(counts[i] * log(T / times[i]) for i in eachindex(times) if counts[i] > 0 && times[i] > 0; init = 0.0)
    β = denom > 0 ? N / denom : 1.0
    return N / T^β, β
end

# Cramer-von Mises statistic of MIL-HDBK-189 for the power law.
function _cvm_growth(t::Vector{Float64}, T::Float64, β::Float64, M::Int)
    M <= 0 && return NaN
    ts = sort(t)[1:M]
    return 1 / (12M) + sum(((ts[i] / T)^β - (2i - 1) / (2M))^2 for i in 1:M)
end

function _unbiased_factor(N::Int, truncation::Symbol)
    truncation === :time && return N > 1 ? (N - 1) / N : 1.0
    return N > 2 ? (N - 2) / N : 1.0
end

"""
    reliability_growth(dt, time; event_count = nothing, phase = nothing, model = :crow_amsaa,
                       fixed_lambda = nothing, fixed_beta = nothing, level = 0.95, gof = true,
                       bootstrap = 2000, seed = 1, interval_size = nothing,
                       cutpoints = nothing) -> ReliabilityGrowthResult

The reference Reliability Growth platform in Time to Event format. `time` is
the column of cumulative test times (or a `(start, stop)` pair of interval
columns for counts per interval), `event_count` the number of events at that
time (default 1; a leading row with 0 marks the start, a trailing row with 0
a time-truncated end), `phase` the phase column (its first row per phase
carries the phase start). Models: `:crow_amsaa` (MLE), `:crow_amsaa_modified`
(the unbiased β of MIL-HDBK-189), `:fixed_parameter` (with `fixed_lambda` /
`fixed_beta`), `:piecewise` (one β per phase, one λ, continuous cumulative
function), `:reinitialized` (independent power laws restarted at each phase),
`:change_point` (the single change point of a two-phase piecewise fit that
maximizes the likelihood). `interval_size` or `cutpoints` add the Average
MTBF table.
"""
function reliability_growth(dt::DataTable, time; event_count = nothing, phase = nothing,
                            model::Symbol = :crow_amsaa, fixed_lambda = nothing, fixed_beta = nothing,
                            level::Real = 0.95, gof::Bool = true, bootstrap::Integer = 2000,
                            seed::Integer = 1, interval_size = nothing, cutpoints = nothing)
    level = _check_level(level)
    model in (:crow_amsaa, :crow_amsaa_modified, :fixed_parameter, :piecewise, :reinitialized, :change_point) ||
        throw(ArgumentError("Unknown reliability growth model :$model."))
    tnames = time isa Union{Tuple,AbstractVector} ? Symbol[Symbol(v) for v in time] : [Symbol(time)]
    length(tnames) in (1, 2) || throw(ArgumentError("time is one column or a (start, stop) pair."))
    for c in tnames
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
    end
    cname = event_count === nothing ? nothing : Symbol(event_count)
    cname === nothing || has_column(dt, cname) || throw(ArgumentError("Unknown event count column $cname."))
    pname = phase === nothing ? nothing : Symbol(phase)
    pname === nothing || has_column(dt, pname) || throw(ArgumentError("Unknown phase column $pname."))
    interval = length(tnames) == 2
    warnings = String[]
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    # rows
    t1 = Float64[]; t2 = Float64[]; cnt = Int[]; ph = String[]
    for i in 1:QFData.n_rows(dt)
        a = _num_or_nothing(column(dt, tnames[1]).data[i])
        a === nothing && continue
        b = interval ? _num_or_nothing(column(dt, tnames[2]).data[i]) : a
        b === nothing && continue
        c = cname === nothing ? 1.0 : _num_or_nothing(column(dt, cname).data[i])
        c === nothing && continue
        (c >= 0 && isinteger(c)) || throw(ArgumentError("Event counts must be non-negative integers, got $c in row $i."))
        a >= 0 || throw(ArgumentError("Negative time value in row $i."))
        push!(t1, a); push!(t2, b); push!(cnt, Int(c))
        push!(ph, pname === nothing ? "" : string(column(dt, pname).data[i]))
    end
    isempty(t1) && throw(ArgumentError("No complete reliability growth rows."))
    order = sortperm(t1)
    t1 = t1[order]; t2 = t2[order]; cnt = cnt[order]; ph = ph[order]
    N = sum(cnt)
    N > 0 || throw(ArgumentError("The data contain no events."))
    if interval
        all(t2 .>= t1) || throw(ArgumentError("Interval stops must not precede their starts."))
        for k in 2:length(t1)
            t1[k] >= t2[k - 1] - 1e-12 || throw(ArgumentError("Time intervals must be consecutive and cannot overlap. The first problem occurs at row $k."))
        end
        model in (:crow_amsaa, :crow_amsaa_modified, :fixed_parameter) || throw(ArgumentError(
            "Interval-censored counts support the Crow-AMSAA models only; $model is deferred."))
        pname === nothing || push!(warnings, "Phases are ignored for interval data.")
        s0 = t1[1]; T = t2[end]
        truncation = :time
        f = θ -> _growth_interval_negll(θ, t1, t2, cnt)
        mids = (t1 .+ t2) ./ 2
        λ0, β0 = _crow_amsaa_closed(mids, cnt, T)
        if model === :fixed_parameter
            (fixed_lambda === nothing && fixed_beta === nothing) && throw(ArgumentError("fixed_parameter needs fixed_lambda and/or fixed_beta."))
        end
        θ, nll, V, λ, β = _growth_fit_single(f, λ0, β0, model, fixed_lambda, fixed_beta, N, truncation)
        lo_, hi_ = t1, t2
        E = Float64[λ * (hi_[k]^β - lo_[k]^β) for k in eachindex(lo_)]
        chi = sum((cnt .- E) .^ 2 ./ E)
        df = length(cnt) - 2
        gofres = gof ? GrowthGoodnessOfFit(method = "Chi-Square", statistic = chi,
                                           p = df > 0 ? Distributions.ccdf(Distributions.Chisq(df), chi) : NaN,
                                           df = max(df, 0)) : nothing
        rows = GrowthEventRow[]
        cum = 0
        for k in eachindex(t2)
            cum += cnt[k]
            push!(rows, GrowthEventRow(time = t2[k], events = cnt[k], cumulative_events = cum,
                                       cumulative_mtbf = cum > 0 ? t2[k] / cum : NaN,
                                       fitted_cumulative = λ * t2[k]^β, phase = ""))
        end
        return _growth_result(model, N, s0, T, truncation, [("", s0, T, N)], θ, V, λ, β, -nll, rows,
                              gofres, NaN, _average_mtbf(t2, cnt, s0, T, interval_size, cutpoints), level, warnings)
    end
    # exact times: phases and their starts
    phases = String[]
    for p in ph
        p in phases || push!(phases, p)
    end
    starts = Float64[]
    for p in phases
        i = findfirst(==(p), ph)
        push!(starts, t1[i])
        cnt[i] == 0 || push!(warnings, "The first valid row of phase \"$p\" has a nonzero Event Count value; its time is used as the phase start.")
    end
    issorted(starts) || throw(ArgumentError("Phases must be consecutive in time."))
    s0 = starts[1]
    T = t1[end]
    truncation = cnt[end] == 0 ? :time : :failure
    any(i -> cnt[i] > 0 && t1[i] <= 0, eachindex(t1)) && throw(ArgumentError("Events at time 0 are not allowed."))
    evt = Int[i for i in eachindex(t1) if cnt[i] > 0]
    times = t1[evt]; counts = cnt[evt]
    # events belong to the phase their row is labelled with (boundary times included)
    evph = pname === nothing ? Int[_pw_phase(t, starts) for t in times] :
           Int[findfirst(==(ph[i]), phases) for i in evt]
    rows = GrowthEventRow[]
    bounds = copy(starts)
    if model in (:crow_amsaa, :crow_amsaa_modified, :fixed_parameter)
        bounds1 = [s0]
        f = θ -> _growth_negll(θ, times, counts, bounds1, s0, T)
        λ0, β0 = _crow_amsaa_closed(times, counts, T)
        if model === :fixed_parameter
            (fixed_lambda === nothing && fixed_beta === nothing) && throw(ArgumentError("fixed_parameter needs fixed_lambda and/or fixed_beta."))
        end
        θ, nll, V, λ, β = _growth_fit_single(f, λ0, β0, model, fixed_lambda, fixed_beta, N, truncation)
        gofres = nothing
        if gof
            M = truncation === :time ? N : N - 1
            expanded = Float64[]
            for i in eachindex(times), _ in 1:counts[i]
                push!(expanded, times[i])
            end
            βu = model === :crow_amsaa_modified ? β : β * _unbiased_factor(N, truncation)
            stat = _cvm_growth(expanded, T, βu, M)
            p = NaN
            if isfinite(stat) && bootstrap > 0 && M > 1
                rng = Random.MersenneTwister(seed)
                exceed = 0
                for _ in 1:bootstrap
                    u = rand(rng, M)
                    sim = T .* u .^ (1 / βu)
                    βsim = M / sum(log(T / v) for v in sim) * _unbiased_factor(truncation === :time ? M : M + 1, truncation)
                    _cvm_growth(sim, T, βsim, M) >= stat && (exceed += 1)
                end
                p = exceed / bootstrap
            end
            gofres = GrowthGoodnessOfFit(method = "Cramer von Mises", statistic = stat, p = p, df = M)
        end
        cum = 0
        for i in eachindex(times)
            cum += counts[i]
            push!(rows, GrowthEventRow(time = times[i], events = counts[i], cumulative_events = cum,
                                       cumulative_mtbf = times[i] / cum,
                                       fitted_cumulative = λ * times[i]^β - (s0 > 0 ? λ * s0^β : 0.0),
                                       phase = ph[evt[i]]))
        end
        return _growth_result(model, N, s0, T, truncation, [(phases[1], s0, T, N)], θ, V, λ, β, -nll, rows,
                              gofres, NaN, _average_mtbf(times, counts, s0, T, interval_size, cutpoints), level, warnings)
    end
    if model === :change_point
        length(phases) == 1 || throw(ArgumentError("Change point detection needs single-phase data."))
        expanded = Float64[]
        for i in eachindex(times), _ in 1:counts[i]
            push!(expanded, times[i])
        end
        length(expanded) >= 4 || throw(ArgumentError("Change point detection needs at least 4 events."))
        cands = unique(expanded[3:(end - 1)])
        best = (Inf, NaN, Float64[])
        for c in cands
            b2 = [s0, c]
            f = θ -> _growth_negll(θ, times, counts, b2, s0, T)
            λ0, β0 = _crow_amsaa_closed(times, counts, T)
            θ, nll, _ = _minimize(f, [log(λ0), log(β0), log(β0)])
            nll < best[1] && (best = (nll, c, θ))
        end
        isfinite(best[1]) || throw(ArgumentError("No change point could be fitted."))
        bounds = [s0, best[2]]
        phases = ["Before change point", "After change point"]
        ph = String[t < best[2] ? phases[1] : phases[2] for t in t1]
        evph = Int[_pw_phase(t, bounds) for t in times]
    end
    if model === :reinitialized
        # independent power laws on local time per phase
        gp = GrowthPhase[]
        ll = 0.0
        fitted = Dict{Int,Tuple{Float64,Float64}}()
        for (k, p) in enumerate(phases)
            st = starts[k]
            sp = k < length(phases) ? starts[k + 1] : T
            idx = Int[i for i in eachindex(times) if evph[i] == k]
            loc = times[idx] .- st
            nk = sum(counts[idx]; init = 0)
            Tk = sp - st
            if nk == 0 || Tk <= 0
                push!(gp, GrowthPhase(name = p, start = st, stop = sp, n_events = nk, lambda = NaN, beta = NaN,
                                      lambda_stderr = NaN, beta_stderr = NaN, beta_lower = NaN, beta_upper = NaN))
                push!(warnings, "Phase \"$p\" has no events; its parameters are not estimable.")
                continue
            end
            pos = Bool[v > 0 for v in loc]
            all(pos) || throw(ArgumentError("Phase \"$p\" has an event at its start time."))
            fk = θ -> _growth_negll(θ, loc, counts[idx], [0.0], 0.0, Tk)
            λ0, β0 = _crow_amsaa_closed(loc, counts[idx], Tk)
            θk, nllk, _ = _minimize(fk, [log(λ0), log(β0)])
            Vk = _safe_inverse(_fd_hessian_f(fk, θk))
            λk, βk = exp(θk[1]), exp(θk[2])
            seλ = λk * sqrt(max(Vk[1, 1], 0.0)); seβ = βk * sqrt(max(Vk[2, 2], 0.0))
            lo, hi = _wald_interval(βk, seβ, z; positive = true)
            push!(gp, GrowthPhase(name = p, start = st, stop = sp, n_events = nk, lambda = λk, beta = βk,
                                  lambda_stderr = seλ, beta_stderr = seβ, beta_lower = lo, beta_upper = hi))
            fitted[k] = (λk, βk)
            ll -= nllk
        end
        cum = 0
        for i in eachindex(times)
            cum += counts[i]
            k = evph[i]
            fc = haskey(fitted, k) ? fitted[k][1] * (times[i] - starts[k])^fitted[k][2] : NaN
            push!(rows, GrowthEventRow(time = times[i], events = counts[i], cumulative_events = cum,
                                       cumulative_mtbf = times[i] / cum, fitted_cumulative = fc, phase = ph[evt[i]]))
        end
        last = gp[end]
        amt = isfinite(last.beta) ? 1 / (last.lambda * last.beta * (T - last.start)^(last.beta - 1)) : NaN
        return ReliabilityGrowthResult(model = model, label = "Reinitialized Weibull NHPP", n_events = N,
                                       start_time = s0, end_time = T, truncation = truncation, phases = gp,
                                       lambda = NaN, beta = NaN, lambda_stderr = NaN, beta_stderr = NaN,
                                       lambda_lower = NaN, lambda_upper = NaN, beta_lower = NaN, beta_upper = NaN,
                                       covariance = zeros(0, 0), loglik = ll, achieved_mtbf = amt,
                                       achieved_mtbf_lower = NaN, achieved_mtbf_upper = NaN,
                                       growth_slope = isfinite(last.beta) ? 1 - last.beta : NaN, rows = rows,
                                       gof = nothing, change_point = NaN,
                                       average_mtbf = _average_mtbf(times, counts, s0, T, interval_size, cutpoints),
                                       level = level, warnings = warnings)
    end
    # piecewise (also the change-point model): one λ, one β per phase, continuous Λ
    K = length(bounds)
    f = θ -> _growth_negll(θ, times, counts, bounds, s0, T; evph = evph)
    λ0, β0 = _crow_amsaa_closed(times, counts, T)
    θ, nll, conv = _minimize(f, vcat([log(λ0)], fill(log(β0), K)))
    conv || push!(warnings, "The optimizer did not converge.")
    V = _safe_inverse(_fd_hessian_f(f, θ))
    λ = exp(θ[1]); βs = exp.(θ[2:end])
    λs = _pw_lambdas(λ, βs, bounds)
    gp = GrowthPhase[]
    for k in 1:K
        st = bounds[k]; sp = k < K ? bounds[k + 1] : T
        nk = sum(counts[i] for i in eachindex(times) if evph[i] == k; init = 0)
        seβ = βs[k] * sqrt(max(V[k + 1, k + 1], 0.0))
        lo, hi = _wald_interval(βs[k], seβ, z; positive = true)
        push!(gp, GrowthPhase(name = phases[k], start = st, stop = sp, n_events = nk, lambda = λs[k], beta = βs[k],
                              lambda_stderr = k == 1 ? λ * sqrt(max(V[1, 1], 0.0)) : NaN, beta_stderr = seβ,
                              beta_lower = lo, beta_upper = hi))
    end
    cum = 0
    for i in eachindex(times)
        cum += counts[i]
        push!(rows, GrowthEventRow(time = times[i], events = counts[i], cumulative_events = cum,
                                   cumulative_mtbf = times[i] / cum,
                                   fitted_cumulative = _pw_cum(times[i], λs, βs, bounds) - (s0 > 0 ? _pw_cum(s0, λs, βs, bounds) : 0.0),
                                   phase = ph[evt[i]]))
    end
    J = LinearAlgebra.Diagonal(vcat([λ], βs))
    Vn = Matrix(J * V * J')
    gθ = θv -> 1 / _pw_intensity(T, _pw_lambdas(exp(θv[1]), exp.(θv[2:end]), bounds), exp.(θv[2:end]), bounds)
    amt, amt_se = _theta_delta(gθ, θ, V)
    alo, ahi = _wald_interval(amt, amt_se, z; positive = true)
    return ReliabilityGrowthResult(model = model, label = model === :change_point ? "Piecewise Weibull NHPP Change Point Detection" : "Piecewise Weibull NHPP",
                                   n_events = N, start_time = s0, end_time = T, truncation = truncation, phases = gp,
                                   lambda = NaN, beta = NaN, lambda_stderr = NaN, beta_stderr = NaN,
                                   lambda_lower = NaN, lambda_upper = NaN, beta_lower = NaN, beta_upper = NaN,
                                   covariance = Vn, loglik = -nll, achieved_mtbf = amt, achieved_mtbf_lower = alo,
                                   achieved_mtbf_upper = ahi, growth_slope = 1 - βs[end], rows = rows, gof = nothing,
                                   change_point = model === :change_point ? bounds[2] : NaN,
                                   average_mtbf = _average_mtbf(times, counts, s0, T, interval_size, cutpoints),
                                   level = level, warnings = warnings)
end

# Single-phase fit with the model variants; returns θ = (log λ, log β), nll, cov, λ, β.
function _growth_fit_single(f::Function, λ0::Float64, β0::Float64, model::Symbol, fixed_lambda, fixed_beta,
                            N::Int, truncation::Symbol)
    if model === :fixed_parameter
        if fixed_lambda !== nothing && fixed_beta !== nothing
            θ = [log(Float64(fixed_lambda)), log(Float64(fixed_beta))]
            return θ, f(θ), zeros(2, 2), Float64(fixed_lambda), Float64(fixed_beta)
        elseif fixed_beta !== nothing
            lb = log(Float64(fixed_beta))
            g = u -> f([u[1], lb])
            u, nll, _ = _minimize(g, [log(λ0)])
            Vu = _safe_inverse(_fd_hessian_f(g, u))
            V = zeros(2, 2); V[1, 1] = Vu[1, 1]
            return [u[1], lb], nll, V, exp(u[1]), Float64(fixed_beta)
        else
            ll = log(Float64(fixed_lambda))
            g = u -> f([ll, u[1]])
            u, nll, _ = _minimize(g, [log(β0)])
            Vu = _safe_inverse(_fd_hessian_f(g, u))
            V = zeros(2, 2); V[2, 2] = Vu[1, 1]
            return [ll, u[1]], nll, V, Float64(fixed_lambda), exp(u[1])
        end
    end
    θ, nll, _ = _minimize(f, [log(λ0), log(β0)])
    V = _safe_inverse(_fd_hessian_f(f, θ))
    λ, β = exp(θ[1]), exp(θ[2])
    if model === :crow_amsaa_modified
        β *= _unbiased_factor(N, truncation)
        # λ re-solved for the adjusted β keeps the fitted count at the end of the test
        g = u -> f([u[1], log(β)])
        u, nll2, _ = _minimize(g, [log(λ)])
        λ = exp(u[1]); θ = [u[1], log(β)]; nll = nll2
    end
    return θ, nll, V, λ, β
end

function _growth_result(model, N, s0, T, truncation, phase_info, θ, V, λ, β, ll, rows, gofres, cp, avg, level, warnings)
    z = Distributions.quantile(Distributions.Normal(), 1 - (1 - level) / 2)
    seλ = λ * sqrt(max(V[1, 1], 0.0)); seβ = β * sqrt(max(V[2, 2], 0.0))
    λlo, λhi = _wald_interval(λ, seλ, z; positive = true)
    βlo, βhi = _wald_interval(β, seβ, z; positive = true)
    g = θv -> 1 / (exp(θv[1]) * exp(θv[2]) * T^(exp(θv[2]) - 1))
    amt, amt_se = _theta_delta(g, θ, V)
    alo, ahi = _wald_interval(amt, amt_se, z; positive = true)
    name, st, sp, nk = phase_info[1]
    gp = [GrowthPhase(name = name, start = st, stop = sp, n_events = nk, lambda = λ, beta = β, lambda_stderr = seλ,
                      beta_stderr = seβ, beta_lower = βlo, beta_upper = βhi)]
    J = LinearAlgebra.Diagonal([λ, β])
    label = model === :crow_amsaa ? "Crow AMSAA" : model === :crow_amsaa_modified ? "Crow AMSAA with Modified MLE" :
            "Fixed Parameter Crow AMSAA"
    return ReliabilityGrowthResult(model = model, label = label, n_events = N, start_time = s0, end_time = T,
                                   truncation = truncation, phases = gp, lambda = λ, beta = β, lambda_stderr = seλ,
                                   beta_stderr = seβ, lambda_lower = λlo, lambda_upper = λhi, beta_lower = βlo,
                                   beta_upper = βhi, covariance = Matrix(J * V * J'), loglik = ll, achieved_mtbf = amt,
                                   achieved_mtbf_lower = alo, achieved_mtbf_upper = ahi, growth_slope = 1 - β, rows = rows,
                                   gof = gofres, change_point = cp, average_mtbf = avg, level = level, warnings = warnings)
end

function _average_mtbf(times::Vector{Float64}, counts::Vector{Int}, s0::Float64, T::Float64, interval_size, cutpoints)
    (interval_size === nothing && cutpoints === nothing) && return AverageMTBFRow[]
    edges = if cutpoints !== nothing
        sort(unique(vcat(s0, Float64[Float64(c) for c in cutpoints], T)))
    else
        h = Float64(interval_size)
        h > 0 || throw(ArgumentError("interval_size must be positive, got $h."))
        e = collect(s0:h:T)
        (isempty(e) || e[end] < T) && push!(e, T)
        e
    end
    out = AverageMTBFRow[]
    for k in 1:(length(edges) - 1)
        a, b = edges[k], edges[k + 1]
        n = sum(counts[i] for i in eachindex(times) if (k == length(edges) - 1 ? a <= times[i] <= b : a <= times[i] < b); init = 0)
        push!(out, AverageMTBFRow(start = a, stop = b, events = n, mtbf = n > 0 ? (b - a) / n : NaN))
    end
    return out
end

"""
    growth_mtbf(res, t), growth_intensity(res, t), growth_cumulative_events(res, t) -> LifeEstimate

The Reliability Growth profilers for a single-phase Crow-AMSAA result (delta-
method limits on the log scale).
"""
function _growth_profile(res::ReliabilityGrowthResult, t::Real, kind::Symbol)
    isfinite(res.lambda) || throw(ArgumentError("Profilers are available for the single-phase Crow-AMSAA models."))
    θ = [log(res.lambda), log(res.beta)]
    V = zeros(2, 2)
    V[1, 1] = res.lambda > 0 ? res.covariance[1, 1] / res.lambda^2 : 0.0
    V[2, 2] = res.beta > 0 ? res.covariance[2, 2] / res.beta^2 : 0.0
    V[1, 2] = V[2, 1] = res.covariance[1, 2] / (res.lambda * res.beta)
    tt = Float64(t)
    g = kind === :mtbf ? (θv -> 1 / (exp(θv[1]) * exp(θv[2]) * tt^(exp(θv[2]) - 1))) :
        kind === :intensity ? (θv -> exp(θv[1]) * exp(θv[2]) * tt^(exp(θv[2]) - 1)) :
        (θv -> exp(θv[1]) * tt^exp(θv[2]))
    v, se = _theta_delta(g, θ, V)
    lo, hi = _wald_interval(v, se, _zlevel(res.level); positive = true)
    return LifeEstimate(kind = kind, argument = tt, estimate = v, stderr = se, lower = lo, upper = hi)
end
growth_mtbf(res::ReliabilityGrowthResult, t::Real) = _growth_profile(res, t, :mtbf)
growth_intensity(res::ReliabilityGrowthResult, t::Real) = _growth_profile(res, t, :intensity)
growth_cumulative_events(res::ReliabilityGrowthResult, t::Real) = _growth_profile(res, t, :cumulative_events)

# ---------------------------------------------------------------------------
# Degradation — simple linear paths, pseudo failure times, stability test (pass 2)
# ---------------------------------------------------------------------------
# Observed grammar: Degradation(Y(:Y), Time(:T), Label(:Unit), X(:Stress),
# Application(Repeated Measures Degradation | Stability Test | Destructive
# Degradation), Set Upper Spec Limit(u), Set Lower Spec Limit(l), Set
# Censoring Time(c), Inverse Prediction Interval(No Interval | Confidence
# Interval | Prediction Interval), Inverse Prediction Alpha(0.05), Path
# Specifications(Simple Linear(Select X Scale, Select Y Scale, Slope(Different
# | Common), Intercept(Different | Common | Zero))), Use Pooled MSE for
# Nonpoolable Model(0); reports Model Summary (Intercept[Unit=v],
# Slope[Unit=v], StdErr, Sigma, Nparm), Residual Plot, Inverse Prediction,
# Earliest Crossing Time, Generate Pseudo Failure Data; scales Linear, Natural
# Logarithm, Square Root, Square, Reciprocal, Exponential; Stability Test:
# "level of 0.25 has ^INTERCEPT intercepts and ^SLOPE slopes. The model
# suggests the earliest crossing time at ^VALUE with ^PER percent confidence",
# "ICH Guidelines indicate an expiration time of ^X". Nonlinear paths,
# destructive degradation, the stress covariate X and the Bayesian
# repeated-measures models are deferred.
const _DEG_SCALES = Dict{Symbol,Tuple{String,Function,Function}}(
    :linear => ("Linear", x -> x, y -> y),
    :log => ("Natural Logarithm", x -> log(x), y -> exp(y)),
    :sqrt => ("Square Root", x -> sqrt(x), y -> y^2),
    :square => ("Square", x -> x^2, y -> sqrt(y)),
    :reciprocal => ("Reciprocal", x -> 1 / x, y -> 1 / y),
    :exp => ("Exponential", x -> exp(x), y -> log(y)),
)

"""
    degradation_scales() -> Vector{Symbol}

The Y / time scales of the Degradation platform: `:linear`, `:log`, `:sqrt`,
`:square`, `:reciprocal`, `:exp`.
"""
degradation_scales() = [:linear, :log, :sqrt, :square, :reciprocal, :exp]

"""
    DegradationPath

The fitted simple linear path of one unit (on the transformed scales):
intercept and slope with standard errors, the residual `sigma` (per unit for
the nonpoolable model, pooled otherwise), the pseudo failure time `crossing`
(the earliest time the path reaches a specification limit; the censoring time
with `censored = true` when it does not), its inverse-prediction limits, and
the `limit` reached (`:upper`, `:lower`, `:none`).
"""
Base.@kwdef struct DegradationPath
    unit::String
    n::Int
    intercept::Float64
    intercept_stderr::Float64
    slope::Float64
    slope_stderr::Float64
    sigma::Float64
    crossing::Float64
    crossing_lower::Float64
    crossing_upper::Float64
    censored::Bool
    limit::Symbol
end

"""
    StabilityTest

The ICH stability analysis of the Degradation platform: the poolability
tests of the slopes and intercepts at `alpha` (0.25), the selected model
(`n_intercepts`, `n_slopes`), and the `expiration` time — the earliest time
at which the one-sided `confidence` bound on the mean path of any `batch`
reaches a specification limit.
"""
Base.@kwdef struct StabilityTest
    slope_test::EffectTest
    intercept_test::Union{Nothing,EffectTest}
    n_intercepts::Int
    n_slopes::Int
    model::String
    expiration::Float64
    batch::String
    alpha::Float64
    confidence::Float64
    comparisons::Vector{NamedTuple} = NamedTuple[]
    bands::Vector{NamedTuple} = NamedTuple[]
    recommended::String = ""
    joint_test::Union{Nothing,EffectTest} = nothing
end

"""
    DegradationResult

The Degradation report: the per-unit `paths`, the pooled residual `sigma`
with `df_error`, the fitted values and residuals of the used `rows`, and the
`stability` block when `application = :stability`.
"""
Base.@kwdef struct DegradationResult
    response::String
    time::String
    label::String
    application::Symbol
    y_scale::Symbol
    time_scale::Symbol
    intercept::Symbol
    slope::Symbol
    upper_spec::Float64
    lower_spec::Float64
    censoring_time::Float64
    paths::Vector{DegradationPath}
    sigma::Float64
    df_error::Int
    sse::Float64
    nparm::Int
    units::Vector{String}
    fitted::Vector{Float64}
    residuals::Vector{Float64}
    rows::Vector{Int}
    stability::Union{Nothing,StabilityTest}
    interval::Symbol
    alpha::Float64
    warnings::Vector{String}
end

struct _DegFit
    a::Vector{Float64}
    b::Vector{Float64}
    sea::Vector{Float64}
    seb::Vector{Float64}
    sigma::Vector{Float64}
    df::Vector{Int}
    pooled_sigma::Float64
    pooled_df::Int
    sse::Float64
    nparm::Int
    fitted::Vector{Float64}
    resid::Vector{Float64}
    sefun::Function               # (unit, t') -> standard error of the mean
end

# y' = a_j + b_j t' with the reference's intercept / slope options; the
# nonpoolable model (both Different) uses per-unit residual variances unless
# `pooled` (the reference's "Use Pooled MSE for Nonpoolable Model").
function _deg_fit(yt::Vector{Float64}, tt::Vector{Float64}, unit::Vector{Int}, k::Int,
                  icpt::Symbol, slp::Symbol, pooled::Bool)
    n = length(yt)
    if icpt === :different && slp === :different && !pooled
        a = zeros(k); b = fill(NaN, k); sea = fill(NaN, k); seb = fill(NaN, k)
        sg = fill(NaN, k); df = zeros(Int, k); nj = zeros(Int, k)
        sxx = zeros(k); tbar = zeros(k)
        fitted = zeros(n); resid = zeros(n)
        sse = 0.0; dftot = 0
        for j in 1:k
            idx = findall(==(j), unit)
            nj[j] = length(idx)
            nj[j] == 0 && continue
            x = tt[idx]; y = yt[idx]
            xm = mean(x); ym = mean(y)
            sx = sum((x .- xm) .^ 2)
            sxx[j] = sx; tbar[j] = xm
            if nj[j] >= 2 && sx > 0
                b[j] = sum((x .- xm) .* (y .- ym)) / sx
                a[j] = ym - b[j] * xm
            else
                a[j] = ym
            end
            f = a[j] .+ (isnan(b[j]) ? 0.0 : b[j]) .* x
            fitted[idx] = f; resid[idx] = y .- f
            ssej = sum(abs2, y .- f)
            df[j] = max(nj[j] - (isnan(b[j]) ? 1 : 2), 0)
            sg[j] = df[j] > 0 ? sqrt(ssej / df[j]) : NaN
            if !isnan(b[j]) && df[j] > 0
                seb[j] = sg[j] / sqrt(sx)
                sea[j] = sg[j] * sqrt(1 / nj[j] + xm^2 / sx)
            end
            sse += ssej; dftot += df[j]
        end
        sefun = (j, t) -> (isnan(sg[j]) || sxx[j] <= 0) ? NaN :
                          sg[j] * sqrt(1 / nj[j] + (t - tbar[j])^2 / sxx[j])
        return _DegFit(a, b, sea, seb, sg, df, dftot > 0 ? sqrt(sse / dftot) : NaN, dftot, sse,
                       2k, fitted, resid, sefun)
    end
    cols = Vector{Float64}[]
    icols = Int[]; scols = Int[]
    if icpt === :different
        for j in 1:k
            push!(cols, Float64[unit[i] == j ? 1.0 : 0.0 for i in 1:n]); push!(icols, length(cols))
        end
    elseif icpt === :common
        push!(cols, ones(n)); push!(icols, length(cols))
    end
    if slp === :different
        for j in 1:k
            push!(cols, Float64[unit[i] == j ? tt[i] : 0.0 for i in 1:n]); push!(scols, length(cols))
        end
    else
        push!(cols, copy(tt)); push!(scols, length(cols))
    end
    X = reduce(hcat, cols)
    ls = _ls(X, yt)
    p = ls.rank
    df = n - p
    σ = df > 0 ? sqrt(ls.sse / df) : NaN
    pos = Dict(c => i for (i, c) in enumerate(ls.retained))
    varcoef(c) = haskey(pos, c) ? σ^2 * ls.xtx_inv[pos[c], pos[c]] : NaN
    colidx(j) = (icpt === :different ? icols[j] : (icpt === :common ? icols[1] : 0),
                 slp === :different ? scols[j] : scols[1])
    a = zeros(k); b = zeros(k); sea = fill(NaN, k); seb = fill(NaN, k)
    for j in 1:k
        ci, si = colidx(j)
        a[j] = ci == 0 ? 0.0 : ls.beta[ci]
        b[j] = ls.beta[si]
        sea[j] = ci == 0 ? 0.0 : sqrt(max(varcoef(ci), 0.0))
        seb[j] = sqrt(max(varcoef(si), 0.0))
    end
    sefun = (j, t) -> begin
        isnan(σ) && return NaN
        xv = zeros(size(X, 2))
        cj, sj = colidx(j)                  # names distinct from the loop's ci, si, x
        cj == 0 || (xv[cj] = 1.0)
        xv[sj] = t
        xr = xv[ls.retained]
        sqrt(max(σ^2 * (xr' * ls.xtx_inv * xr)[1], 0.0))
    end
    fitted = X * ls.beta
    return _DegFit(a, b, sea, seb, fill(σ, k), fill(df, k), σ, df, ls.sse, p, fitted, yt .- fitted, sefun)
end

# Earliest time in [tmin, tmax] where `path(t)` reaches `limit` (direction +1:
# rising to an upper limit, -1: falling to a lower limit); NaN when it does not.
function _crossing_time(path::Function, limit::Float64, direction::Int, tmin::Float64, tmax::Float64)
    f(t) = direction * (path(t) - limit)
    v0 = f(tmin)
    isfinite(v0) || return NaN
    v0 >= 0 && return tmin
    v1 = f(tmax)
    (isfinite(v1) && v1 >= 0) || return NaN
    lo, hi = tmin, tmax
    for _ in 1:200
        mid = (lo + hi) / 2
        fm = f(mid)
        (isfinite(fm) && fm < 0) ? (lo = mid) : (hi = mid)
        hi - lo <= 1e-13 * max(1.0, abs(hi)) && break
    end
    return (lo + hi) / 2
end

"""
    degradation(dt, y, time; label, upper_spec = nothing, lower_spec = nothing,
                censoring_time = nothing, y_scale = :linear, time_scale = :linear,
                intercept = :different, slope = :different, interval = :none, alpha = 0.05,
                pooled = false, application = :repeated_measures, stability_alpha = 0.25,
                confidence = 0.95) -> DegradationResult

The reference Degradation platform with simple linear paths: for every unit
(`label`) the response is regressed on time on the chosen scales
(`degradation_scales()`), with Different / Common (/ Zero) intercepts and
slopes. With specification limits every path yields a pseudo failure time —
the earliest time at which it reaches a limit — censored at `censoring_time`
(or the unit's last time) when it does not; `interval = :confidence` or
`:prediction` adds inverse-prediction limits at `alpha`. `application =
:stability` adds the ICH stability analysis (poolability tests at
`stability_alpha`, expiration time at the one-sided `confidence` bound).
`pseudo_failure_table` turns the result into a table for `life_distribution`.
"""
function degradation(dt::DataTable, y, time; label, upper_spec = nothing, lower_spec = nothing,
                     censoring_time = nothing, y_scale::Symbol = :linear, time_scale::Symbol = :linear,
                     intercept::Symbol = :different, slope::Symbol = :different,
                     interval::Symbol = :none, alpha::Real = 0.05, pooled::Bool = false,
                     application::Symbol = :repeated_measures, stability_alpha::Real = 0.25,
                     confidence::Real = 0.95, display_model::Symbol = :auto)
    yname = Symbol(y); tname = Symbol(time); lname = Symbol(label)
    for c in (yname, tname, lname)
        has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
    end
    haskey(_DEG_SCALES, y_scale) || throw(ArgumentError("Unknown Y scale :$y_scale; see degradation_scales()."))
    haskey(_DEG_SCALES, time_scale) || throw(ArgumentError("Unknown time scale :$time_scale; see degradation_scales()."))
    intercept in (:different, :common, :zero) || throw(ArgumentError("intercept must be :different, :common or :zero."))
    slope in (:different, :common) || throw(ArgumentError("slope must be :different or :common."))
    interval in (:none, :confidence, :prediction) || throw(ArgumentError("interval must be :none, :confidence or :prediction."))
    application in (:repeated_measures, :stability) || throw(ArgumentError(
        "application must be :repeated_measures or :stability (destructive degradation is deferred)."))
    0 < alpha < 1 || throw(ArgumentError("alpha must lie in (0, 1), got $alpha."))
    (upper_spec === nothing && lower_spec === nothing && application === :stability) &&
        throw(ArgumentError("Please specify Lower or Upper Spec Limits for the stability test."))
    gy = _DEG_SCALES[y_scale][2]; gyinv = _DEG_SCALES[y_scale][3]
    gt = _DEG_SCALES[time_scale][2]
    warnings = String[]
    ys = Float64[]; ts = Float64[]; labs = String[]; rows = Int[]
    for i in 1:QFData.n_rows(dt)
        dt.row_states.excluded[i] && continue
        yv = _num_or_nothing(column(dt, yname).data[i])
        tv = _num_or_nothing(column(dt, tname).data[i])
        lv = column(dt, lname).data[i]
        (yv === nothing || tv === nothing || lv === missing) && continue
        push!(ys, yv); push!(ts, tv); push!(labs, string(lv)); push!(rows, i)
    end
    isempty(rows) && throw(ArgumentError("Data do not have any valid observations."))
    units = sort(unique(labs))
    k = length(units)
    unit = Int[findfirst(==(l), units) for l in labs]
    yt = Float64[Float64(gy(v)) for v in ys]
    tt = Float64[Float64(gt(v)) for v in ts]
    (all(isfinite, yt) && all(isfinite, tt)) || throw(ArgumentError(
        "Scale expression returns missing value for the current range."))
    ul = upper_spec === nothing ? NaN : Float64(upper_spec)
    ll = lower_spec === nothing ? NaN : Float64(lower_spec)
    ct = censoring_time === nothing ? NaN : Float64(censoring_time)
    isfinite(ul) && isfinite(ll) && ll >= ul && throw(ArgumentError("Lower spec must be below upper spec."))
    stab = nothing
    if application === :stability
        fit, stab = _stability_models(yt, tt, ts, unit, units, pooled, stability_alpha, confidence,
                                      ll, ul, ct, gt, gyinv, time_scale, display_model)
        intercept = stab.n_intercepts == 1 ? :common : :different
        slope = stab.n_slopes == 1 ? :common : :different
    else
        fit = _deg_fit(yt, tt, unit, k, intercept, slope, pooled)
    end
    needpos = time_scale in (:log, :reciprocal)
    tmax_all = maximum(ts)
    paths = DegradationPath[]
    for j in 1:k
        idx = findall(==(j), unit)
        tj = ts[idx]
        tmin = needpos ? minimum(v for v in tj if v > 0; init = Inf) : max(0.0, min(0.0, minimum(tj)))
        isfinite(tmin) || (tmin = minimum(tj))
        tmax = isfinite(ct) ? ct : 1e3 * max(tmax_all, 1.0)
        a = fit.a[j]; b = fit.b[j]
        cross = NaN; clo = NaN; chi = NaN; lim = :none
        if isnan(b)
            push!(warnings, "Unit $(units[j]) has too few distinct times for a slope.")
        elseif isfinite(ul) || isfinite(ll)
            path = t -> gyinv(a + b * gt(t))
            q = interval === :none ? NaN :
                Distributions.quantile(Distributions.TDist(max(fit.df[j], 1)), 1 - alpha / 2)
            band = t -> begin
                s = fit.sefun(j, gt(t))
                interval === :prediction && (s = sqrt(s^2 + fit.sigma[j]^2))
                v1 = gyinv(a + b * gt(t) + q * s); v2 = gyinv(a + b * gt(t) - q * s)
                (min(v1, v2), max(v1, v2))
            end
            for (L, dir, name) in ((ul, 1, :upper), (ll, -1, :lower))
                isfinite(L) || continue
                c = _crossing_time(path, L, dir, tmin, tmax)
                isfinite(c) || continue
                if !isfinite(cross) || c < cross
                    cross = c; lim = name
                    if interval !== :none
                        early = t -> dir > 0 ? band(t)[2] : band(t)[1]
                        late = t -> dir > 0 ? band(t)[1] : band(t)[2]
                        clo = _crossing_time(early, L, dir, tmin, tmax)
                        chi = _crossing_time(late, L, dir, tmin, tmax)
                    end
                end
            end
        end
        censored = !isfinite(cross)
        if censored && (isfinite(ul) || isfinite(ll)) && !isnan(b)
            cross = isfinite(ct) ? ct : maximum(tj)
        end
        push!(paths, DegradationPath(unit = units[j], n = length(idx), intercept = a,
                                     intercept_stderr = fit.sea[j], slope = b, slope_stderr = fit.seb[j],
                                     sigma = fit.sigma[j], crossing = cross, crossing_lower = clo,
                                     crossing_upper = chi, censored = censored, limit = lim))
    end
    return DegradationResult(response = string(y), time = string(time), label = string(label),
                             application = application, y_scale = y_scale, time_scale = time_scale,
                             intercept = intercept, slope = slope, upper_spec = ul, lower_spec = ll,
                             censoring_time = ct, paths = paths, sigma = fit.pooled_sigma,
                             df_error = fit.pooled_df, sse = fit.sse, nparm = fit.nparm, units = units,
                             fitted = fit.fitted, residuals = fit.resid, rows = rows, stability = stab,
                             interval = interval, alpha = Float64(alpha), warnings = warnings)
end

function _stability_models(yt, tt, times, unit, units, pooled, alpha, confidence, lower, upper,
                           censor, transform, inverse, scale, display)
    0 < alpha < 1 && 0.5 < confidence < 1 || throw(ArgumentError("Require 0 < alpha < 1 and 0.5 < confidence < 1."))
    count_units = length(units)
    count_units >= 2 || throw(ArgumentError("The stability test needs at least two batches."))
    choices = (:separate, :parallel, :common)
    labels = ("Different intercepts, different slopes", "Different intercepts, common slope", "Common intercept, common slope")
    fits = (_deg_fit(yt, tt, unit, count_units, :different, :different, pooled),
            _deg_fit(yt, tt, unit, count_units, :different, :common, true),
            _deg_fit(yt, tt, unit, count_units, :common, :common, true))
    full, parallel, common = fits
    all(>(0), full.df) && all(isfinite, full.seb) && full.nparm == 2count_units ||
        throw(ArgumentError("Stability requires distinct times and residual degrees of freedom for each batch."))
    function compare(source, larger, smaller)
        degrees = larger.nparm - smaller.nparm
        change = max(0.0, smaller.sse - larger.sse)
        ratio = change == 0 ? 0.0 : change / degrees / (full.sse / full.pooled_df)
        prob = Distributions.ccdf(FDist(degrees, full.pooled_df), ratio)
        EffectTest(source = source, nparm = degrees, df = degrees, ss = change, f = ratio, p = prob)
    end
    slopes = compare("Slopes", full, parallel)
    intercepts = compare("Intercepts", parallel, common)
    joint = compare("Intercepts and slopes", full, common)
    recommended = slopes.p < alpha ? 1 : intercepts.p < alpha ? 2 : 3
    selected = display === :auto ? recommended : findfirst(==(display), choices)
    isnothing(selected) && throw(ArgumentError("Unknown stability model: $display."))
    start = scale in (:log, :reciprocal) ? minimum(filter(>(0), times)) : 0.0
    stop = isfinite(censor) ? censor : 1e3 * max(maximum(times), 1.0)
    stop > start || throw(ArgumentError("Censoring time must be after the start of the time range."))
    function bounds(model, index, time)
        scaled = transform(time)
        center = model.a[index] + model.b[index] * scaled
        delta = quantile(TDist(model.df[index]), confidence) * model.sefun(index, scaled)
        low, high = minmax(inverse(center - delta), inverse(center + delta))
        return low, inverse(center), high
    end
    comparisons = NamedTuple[]
    for (number, model) in enumerate(fits)
        earliest = Inf
        batch = ""
        for index in eachindex(units), (limit, dir, side) in ((upper, 1, 3), (lower, -1, 1))
            isfinite(limit) || continue
            crossing = _crossing_time(time -> bounds(model, index, time)[side], limit, dir, start, stop)
            if crossing < earliest
                earliest = crossing
                batch = units[index]
            end
        end
        push!(comparisons, (; model = labels[number], expiration = isfinite(earliest) ? earliest : NaN,
                             batch, sse = model.sse, df = model.pooled_df))
    end
    result = comparisons[selected]
    horizon = isfinite(result.expiration) ? max(maximum(times), result.expiration * 1.08) : maximum(times)
    grid = collect(range(start, horizon; length = 121))
    bands = NamedTuple[]
    for index in eachindex(units)
        values = [bounds(fits[selected], index, time) for time in grid]
        push!(bands, (; time = grid, low = first.(values), fitted = getindex.(values, 2), high = last.(values)))
    end
    return fits[selected], StabilityTest(slope_test = slopes, intercept_test = intercepts, joint_test = joint,
        n_intercepts = selected == 3 ? 1 : count_units, n_slopes = selected == 1 ? count_units : 1,
        recommended = labels[recommended], model = result.model, expiration = result.expiration,
        batch = result.batch, alpha = alpha, confidence = confidence, comparisons = comparisons, bands = bands)
end

"""
    pseudo_failure_table(res::DegradationResult) -> DataTable

The reference "Generate Pseudo Failure Data": one row per unit with the pseudo
failure time and a censor column (1 = censored), ready for
`life_distribution(table, "Pseudo Failure Time"; censor = "Censor")`.
"""
function pseudo_failure_table(res::DegradationResult)
    (isfinite(res.upper_spec) || isfinite(res.lower_spec)) ||
        throw(ArgumentError("Pseudo failure times need a specification limit."))
    ps = [p for p in res.paths if isfinite(p.crossing)]
    return DataTable("Pseudo Failure Data"; columns = [
        Column(res.label, String[p.unit for p in ps]),
        Column("Pseudo Failure Time", Float64[p.crossing for p in ps]),
        Column("Censor", Int[p.censored ? 1 : 0 for p in ps])])
end

# ---------------------------------------------------------------------------
# Competing Cause (pass 3)
# ---------------------------------------------------------------------------
# Observed grammar: Life Distribution(Y(:Time), Failure Cause(:Cause), Failure
# Distribution by Cause(Weibull), Comparison Criterion(AICc), Fit Model({{"cause",
# Weibull, 0}, …}), Omit Causes…); report Individual Causes, Cause Combination
# (Aggregated), "Failure Cause: ^LABEL Failure Counts: ^COUNT". The Survival
# platform's Competing Causes (Weibull only) is the same analysis.
"""
    CauseFit

One cause of the Competing Cause report: its label, the number of failures it
caused, the `LifeFit` of the lifetimes to that cause (failures from other
causes right censored) and whether it is `omitted` from the aggregated
distribution.
"""
Base.@kwdef struct CauseFit
    cause::String
    n_failed::Int
    fit::LifeFit
    omitted::Bool
end

"""
    CompetingCauseResult

The Competing Cause report: per-cause fits (`causes`), the counts, and the
causes `omitted` by default from the aggregated functions
(`competing_survival`, `competing_probability`, `competing_quantile`,
`competing_hazard`).
"""
Base.@kwdef struct CompetingCauseResult
    response::String
    cause::String
    n::Int
    n_failed::Int
    n_censored::Int
    level::Float64
    criterion::Symbol
    causes::Vector{CauseFit}
    omitted::Vector{String}
    warnings::Vector{String}
end

"""
    competing_cause(dt, y; cause, censor = nothing, censor_code = 1, freq = nothing,
                    distribution = :weibull, omit = String[], level = 0.95,
                    criterion = :aicc, ci_method = :wald) -> CompetingCauseResult

The reference Competing Cause analysis: a life distribution per failure cause,
fitted with the failures from the other causes treated as right censored at
their time (interval or left-censored failures of another cause are right
censored at their lower bound), and the aggregated distribution
S(t) = ∏ Sc(t). `distribution` is one family for every cause, a `Dict` from
cause to family, or `:best` (the reference "Failure Distribution by Cause" by
`criterion` over the base menu). `omit` names causes left out of the
aggregate (the reference "Omit Causes").
"""
function competing_cause(dt::DataTable, y; cause, censor = nothing, censor_code = 1, freq = nothing,
                         distribution = :weibull, omit = String[], level::Real = 0.95,
                         criterion::Symbol = :aicc, ci_method::Symbol = :wald)
    level = _check_level(level)
    cname = Symbol(cause)
    has_column(dt, cname) || throw(ArgumentError("Unknown cause column $cname."))
    cs0 = reliability_data(dt, y; censor = censor, censor_code = censor_code, freq = freq)
    labels = String[string(column(dt, cname).data[i]) for i in cs0.rows]
    fail = Bool[_is_failure(k) for k in cs0.kind]
    uniq = String[]
    for (i, l) in enumerate(labels)
        (fail[i] && !(l in uniq)) && push!(uniq, l)
    end
    sort!(uniq)
    isempty(uniq) && throw(ArgumentError("No failures with a cause."))
    omitset = Set(String[string(o) for o in omit])
    for o in omitset
        o in uniq || throw(ArgumentError("Unknown cause to omit: $o."))
    end
    warnings = String[]
    fits = CauseFit[]
    for c in uniq
        kind = copy(cs0.kind); lower = copy(cs0.lower); upper = copy(cs0.upper); time = copy(cs0.time)
        for i in eachindex(kind)
            if fail[i] && labels[i] != c
                t = isfinite(lower[i]) ? lower[i] : min(time[i], upper[i])
                kind[i] = :right; lower[i] = t; upper[i] = Inf; time[i] = t
            end
        end
        csc = CensoredSample(time, lower, upper, kind, cs0.freq, cs0.rows)
        nf = sum(cs0.freq[i] for i in eachindex(kind) if fail[i] && labels[i] == c; init = 0)
        dist = distribution isa AbstractDict ?
               get(distribution, c, get(distribution, Symbol(c), :weibull)) : distribution
        try
            res = _life_distribution_cs(csc, string(y); distribution = dist === :best ? :all : dist,
                                        level = level, ci_method = ci_method, criterion = criterion)
            push!(fits, CauseFit(cause = c, n_failed = nf, fit = res.fits[1], omitted = c in omitset))
            append!(warnings, String["Cause $c: " * w for w in res.warnings])
        catch err
            err isa ArgumentError || rethrow()
            push!(warnings, "Cause $c was not fitted: $(err.msg)")
        end
    end
    isempty(fits) && throw(ArgumentError("No cause could be fitted."))
    cnt(sel) = sum(cs0.freq[i] for i in eachindex(cs0.kind) if sel(cs0.kind[i]); init = 0)
    return CompetingCauseResult(response = string(y), cause = string(cause), n = sum(cs0.freq),
                                n_failed = cnt(_is_failure), n_censored = cnt(==(:right)), level = level,
                                criterion = criterion, causes = fits, omitted = sort!(collect(omitset)),
                                warnings = warnings)
end

"""
    competing_survival(res, t; omit = res.omitted, level = res.level) -> LifeEstimate
    competing_probability(res, t; omit, level) -> LifeEstimate

Aggregated survival ∏ Sc(t) over the causes not in `omit` (independent causes:
the variance adds on the log scale) and the aggregated failure probability.
"""
function competing_survival(res::CompetingCauseResult, t::Real; omit = res.omitted, level::Real = res.level)
    om = Set(String[string(o) for o in omit])
    S = 1.0
    vlog = 0.0
    for cf in res.causes
        cf.cause in om && continue
        e = life_survival(cf.fit, t)
        S *= e.estimate
        (e.estimate > 0 && isfinite(e.stderr)) && (vlog += (e.stderr / e.estimate)^2)
    end
    se = S * sqrt(vlog)
    lo, hi = _logit_interval(S, se, _zlevel(level))
    return LifeEstimate(kind = :survival, argument = Float64(t), estimate = S, stderr = se, lower = lo, upper = hi)
end

function competing_probability(res::CompetingCauseResult, t::Real; omit = res.omitted, level::Real = res.level)
    e = competing_survival(res, t; omit = omit, level = level)
    return LifeEstimate(kind = :probability, argument = e.argument, estimate = 1 - e.estimate,
                        stderr = e.stderr, lower = 1 - e.upper, upper = 1 - e.lower)
end

"""
    competing_quantile(res, p; omit = res.omitted) -> LifeEstimate

Time by which a fraction `p` has failed from any cause not in `omit`
(bisection on the aggregated failure probability; no limits).
"""
function competing_quantile(res::CompetingCauseResult, p::Real; omit = res.omitted)
    0 < p < 1 || throw(ArgumentError("The probability must lie strictly in (0, 1), got $p."))
    om = Set(String[string(o) for o in omit])
    active = [cf for cf in res.causes if !(cf.cause in om)]
    isempty(active) && throw(ArgumentError("Every cause is omitted."))
    hi = maximum(life_quantile(cf.fit, p).estimate for cf in active if isfinite(life_quantile(cf.fit, p).estimate); init = 1.0)
    lo = 0.0
    F = t -> competing_probability(res, t; omit = omit).estimate
    while F(hi) < p && hi < 1e12
        hi *= 2
    end
    F(hi) >= p || return LifeEstimate(kind = :quantile, argument = Float64(p), estimate = Inf, stderr = NaN, lower = NaN, upper = NaN)
    for _ in 1:200
        mid = (lo + hi) / 2
        F(mid) < p ? (lo = mid) : (hi = mid)
        hi - lo <= 1e-12 * max(1.0, hi) && break
    end
    return LifeEstimate(kind = :quantile, argument = Float64(p), estimate = (lo + hi) / 2, stderr = NaN, lower = NaN, upper = NaN)
end

"""
    competing_hazard(res, t; omit = res.omitted, level = res.level) -> LifeEstimate

Aggregated hazard Σ hc(t) over the causes not in `omit`.
"""
function competing_hazard(res::CompetingCauseResult, t::Real; omit = res.omitted, level::Real = res.level)
    om = Set(String[string(o) for o in omit])
    h = 0.0; v = 0.0
    for cf in res.causes
        cf.cause in om && continue
        e = life_hazard(cf.fit, t)
        h += e.estimate
        isfinite(e.stderr) && (v += e.stderr^2)
    end
    se = sqrt(v)
    lo, hi = _wald_interval(h, se, _zlevel(level); positive = true)
    return LifeEstimate(kind = :hazard, argument = Float64(t), estimate = h, stderr = se, lower = lo, upper = hi)
end

# ---------------------------------------------------------------------------
# Reliability Forecast (pass 3): Nevada and Time to Event formats
# ---------------------------------------------------------------------------
# Observed grammar: Reliability Forecast(Input Format(Nevada), Production
# Count(:Sold Quantity), Timestamp(:Sold Month), Failure Count(:"08/2009"n, …),
# Life Time Unit(Month), Interval Censored Failure(1), Forecast(Risk Set([…]),
# Future Risk Set([…], [timestamps]), Forecast To("02/2011"), Distribution(
# Weibull), Contract(12, Month), Forecast Type(Sequential | Incremental),
# Interval Type(No Interval | Prediction Interval))) and Input Format(Time to
# Event), Time to Event(:Lower, :Upper), Freq(:Freq), Forecast Start(…).
# Convention (Inferred): units produced during a period enter service at its
# start, so a failure during period Q of a unit produced in period P has an age
# in (Q − P, Q − P + 1] (exact at Q − P + 1 when failures are not interval
# censored) and survivors are right censored at cutoff − P + 1. Prediction
# intervals (Monte Carlo) and the Dates format are deferred; `stderr` reflects
# the parameter uncertainty of the expected counts only.
function _period_index(v)
    (v isa Integer) && return Int(v)
    (v isa Real && isinteger(v)) && return Int(v)
    v isa Dates.Date && return Dates.year(v) * 12 + Dates.month(v) - 1
    v isa Dates.DateTime && return Dates.year(v) * 12 + Dates.month(v) - 1
    s = strip(string(v))
    m = match(r"^(\d{1,2})[/-](\d{4})$", s)
    m !== nothing && return parse(Int, m[2]) * 12 + parse(Int, m[1]) - 1
    m = match(r"^(\d{4})[/-](\d{1,2})$", s)
    m !== nothing && return parse(Int, m[1]) * 12 + parse(Int, m[2]) - 1
    m = match(r"^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$", s)
    m !== nothing && return parse(Int, m[3]) * 12 + parse(Int, m[1]) - 1
    m = match(r"^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$", s)
    m !== nothing && return parse(Int, m[1]) * 12 + parse(Int, m[2]) - 1
    throw(ArgumentError("Cannot read the period \"$s\"; use integers, MM/YYYY, YYYY-MM or dates."))
end

_is_month_label(v) = !(v isa Real) && !(v isa Integer)
_month_label(idx::Int) = string(lpad(mod(idx, 12) + 1, 2, '0'), "/", idx ÷ 12)

"""
    ForecastRow

Expected failures in one future `period`: the units at risk from existing
(`existing_risk`) and future (`future_risk`) production at the start of the
period, the `expected` failures, the `cumulative` total since the cutoff and
the delta-method `stderr` of the expected count.
"""
Base.@kwdef struct ForecastRow
    period::Int
    label::String
    existing_risk::Float64
    future_risk::Float64
    expected::Float64
    cumulative::Float64
    stderr::Float64
end

"""
    ReliabilityForecastResult

The Reliability Forecast report: the fitted `life` distribution of the
production / failure data, the cutoff period, the counts, the contract length
(0 = none) and the forecast `rows`.
"""
Base.@kwdef struct ReliabilityForecastResult
    format::Symbol
    distribution::Symbol
    life::LifeDistributionResult
    unit::String
    cutoff::Int
    cutoff_label::String
    n_units::Float64
    n_failed::Float64
    n_at_risk::Float64
    contract_length::Float64
    rows::Vector{ForecastRow}
    warnings::Vector{String}
end

# Expected failures of a cohort of `n` units aged `a` (survivors) during the
# ages (a + k − 1, a + k], conditional on survival to a, within a contract L.
function _cohort_expected(fit::LifeFit, n::Float64, a::Float64, k::Int, L::Float64, μ, σ, p)
    fam = _fit_family(fit)
    cap(x) = isfinite(L) ? min(x, L) : x
    S0 = exp(_mix_logsf(fam, fit.mixture, a, μ, σ, p))
    S0 > 0 || return 0.0
    hi = _mix_cdf(fam, fit.mixture, cap(a + k), μ, σ, p)
    lo = _mix_cdf(fam, fit.mixture, cap(a + k - 1), μ, σ, p)
    return n * max(hi - lo, 0.0) / S0
end

"""
    reliability_forecast(dt; format = :nevada, production, timestamp, failures,
                         time_to_event = nothing, censor = nothing, censor_code = 1, freq = nothing,
                         distribution = :weibull, horizon = 12, contract = nothing,
                         future_production = Float64[], interval_censored = true,
                         level = 0.95, unit = "Month") -> ReliabilityForecastResult

The reference Reliability Forecast. In the Nevada format `production` is the
column of production counts, `timestamp` the production period of each row
and `failures` the failure-count columns named by failure period (integers,
MM/YYYY, YYYY-MM or dates). In the Time to Event format `time_to_event` is the
lifetime column pair (lower, upper) — or one column with `censor` — and
`freq` the counts; right-censored rows are the units at risk. The fitted
`distribution` forecasts the expected failures for `horizon` periods after the
cutoff, within an optional `contract` length, adding `future_production`
(units produced in the successive future periods).
"""
function reliability_forecast(dt::DataTable; format::Symbol = :nevada, production = nothing,
                              timestamp = nothing, failures = nothing, time_to_event = nothing,
                              censor = nothing, censor_code = 1, freq = nothing,
                              distribution::Symbol = :weibull, horizon::Integer = 12,
                              contract = nothing, future_production = Float64[],
                              interval_censored::Bool = true, level::Real = 0.95, unit::String = "Month")
    level = _check_level(level)
    format in (:nevada, :time_to_event) || throw(ArgumentError("format must be :nevada or :time_to_event (Dates is deferred)."))
    horizon >= 1 || throw(ArgumentError("horizon must be at least 1."))
    L = contract === nothing ? Inf : Float64(contract)
    L > 0 || throw(ArgumentError("The contract length must be positive."))
    warnings = String[]
    cohorts = Tuple{Float64,Float64}[]            # (survivors, age at the cutoff)
    local life
    cutoff = 0
    monthly = false
    nunits = 0.0; nfailed = 0.0
    if format === :nevada
        (production === nothing || timestamp === nothing || failures === nothing) &&
            throw(ArgumentError("The Nevada format needs production, timestamp and failures."))
        pname = Symbol(production); tname = Symbol(timestamp)
        fnames = Symbol[Symbol(f) for f in failures]
        for c in vcat(pname, tname, fnames)
            has_column(dt, c) || throw(ArgumentError("Unknown column $c."))
        end
        Q = Int[_period_index(String(f)) for f in fnames]
        monthly = any(f -> occursin(r"[/-]", String(f)), fnames)
        cutoff = maximum(Q)
        lower = Float64[]; upper = Union{Missing,Float64}[]; counts = Int[]
        for i in 1:QFData.n_rows(dt)
            N = _num_or_nothing(column(dt, pname).data[i])
            tv = column(dt, tname).data[i]
            (N === nothing || tv === missing) && continue
            P = _period_index(tv)
            total_fail = 0
            for (j, f) in enumerate(fnames)
                c = _num_or_nothing(column(dt, f).data[i])
                (c === nothing || c == 0) && continue
                (c > 0 && isinteger(c)) || throw(ArgumentError("Failure counts must be non-negative integers (row $i)."))
                if Q[j] < P
                    push!(warnings, "Row $i: failures in period $(fnames[j]) precede the production period; ignored.")
                    continue
                end
                age_hi = Float64(Q[j] - P + 1)
                if interval_censored
                    push!(lower, age_hi - 1); push!(upper, age_hi)
                else
                    push!(lower, age_hi); push!(upper, age_hi)
                end
                push!(counts, Int(c))
                total_fail += Int(c)
            end
            surv = N - total_fail
            surv >= 0 || throw(ArgumentError("Row $i reports more failures than units produced."))
            nunits += N; nfailed += total_fail
            age = Float64(cutoff - P + 1)
            if surv > 0
                push!(lower, age); push!(upper, missing); push!(counts, Int(surv))
                push!(cohorts, (Float64(surv), age))
            end
        end
        isempty(counts) && throw(ArgumentError("No usable production rows."))
        tbl = DataTable("Nevada life data"; columns = [Column("Lower", lower), Column("Upper", upper),
                                                       Column("Freq", counts)])
        life = life_distribution(tbl, (:Lower, :Upper); freq = :Freq, distribution = distribution, level = level)
    else
        time_to_event === nothing && throw(ArgumentError("The Time to Event format needs the time_to_event column(s)."))
        life = life_distribution(dt, time_to_event; censor = censor, censor_code = censor_code, freq = freq,
                                 distribution = distribution, level = level)
        cs = reliability_data(dt, time_to_event; censor = censor, censor_code = censor_code, freq = freq)
        for i in eachindex(cs.kind)
            nunits += cs.freq[i]
            if cs.kind[i] === :right
                push!(cohorts, (Float64(cs.freq[i]), cs.lower[i]))
            else
                nfailed += cs.freq[i]
            end
        end
    end
    fit = life.fits[1]
    fut = Float64[Float64(v) for v in future_production]
    rows = ForecastRow[]
    cum = 0.0
    for k in 1:Int(horizon)
        g = (μ, σ, p) -> begin
            total = 0.0
            for (n, a) in cohorts
                total += _cohort_expected(fit, n, a, k, L, μ, σ, p)
            end
            for (m, nf) in enumerate(fut)
                m <= k || continue
                total += _cohort_expected(fit, nf, 0.0, k - m + 1, L, μ, σ, p)
            end
            total
        end
        expct, se = _life_delta(fit, g)
        cum += expct
        existing = sum(n for (n, _) in cohorts; init = 0.0)
        future = sum(fut[m] for m in 1:min(k, length(fut)); init = 0.0)
        per = cutoff + k
        push!(rows, ForecastRow(period = per, label = monthly ? _month_label(per) : string(per),
                                existing_risk = existing, future_risk = future, expected = expct,
                                cumulative = cum, stderr = se))
    end
    return ReliabilityForecastResult(format = format, distribution = fit.family, life = life, unit = unit,
                                     cutoff = cutoff, cutoff_label = monthly ? _month_label(cutoff) : string(cutoff),
                                     n_units = nunits, n_failed = nfailed,
                                     n_at_risk = sum(n for (n, _) in cohorts; init = 0.0),
                                     contract_length = isfinite(L) ? L : 0.0, rows = rows, warnings = warnings)
end
