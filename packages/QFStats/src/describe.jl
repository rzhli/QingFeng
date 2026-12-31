# ---------------------------------------------------------------------------
# Descriptive statistics: summary table, quantiles, moments, confidence intervals
#
# Definitions follow the reference Distribution platform. Its string table
# (Observed) names the statistics: Mean, Std Dev, Std Err Mean, Upper/Lower
# 95% Mean, N, Sum, Variance, Skewness, Kurtosis, CV, N Missing, N Zero,
# N Unique, Uncorrected SS, Corrected SS, Autocorrelation, Minimum, Maximum,
# Median, Mode, Trimmed Mean, Geometric Mean, Range, Interquartile Range,
# Median Absolute Deviation, Sum Wgt; quantile rows 100.0% … 0.0%. The
# formulas (Inferred from its documented statistical details):
#   * quantiles interpolate at rank (n+1)p and clamp to the extremes
#     (Hyndman–Fan type 6);
#   * skewness / kurtosis are the bias-corrected G1 / G2 estimators;
#   * CV is 100·std/mean, a percentage;
#   * the mean interval uses Student t, the std-dev interval chi-square.
# Robust Mean / Robust Std Dev (Huber M-estimates) are deferred.
# ---------------------------------------------------------------------------

"""
Default quantile probabilities of the reference Distribution report, in its
display order (maximum first).
"""
const DEFAULT_QUANTILE_PROBS = [1.0, 0.995, 0.975, 0.9, 0.75, 0.5, 0.25, 0.1,
                                0.025, 0.005, 0.0]

# Helpers ----------------------------------------------------------------------

# Finite numeric values in row order; everything else counts as missing.
_finite(values::AbstractVector) =
    Float64[Float64(v) for v in values if v isa Real && isfinite(v)]
_n_missing(values::AbstractVector) = count(v -> !(v isa Real && isfinite(v)), values)

function _numeric_values(dt::DataTable, name::Symbol)
    data = column(dt, name).data
    return Float64[x for x in skipmissing(data) if x isa Real]
end

function _check_level(level)
    0 < level < 1 || throw(ArgumentError(
        "The confidence level must lie strictly between 0 and 1, got $level."))
    return Float64(level)
end

# ---------------------------------------------------------------------------
# Quantiles
# ---------------------------------------------------------------------------

"""
    quantile_ref(values, p) -> Float64

The reference quantile definition: rank `(n+1)p`, linear interpolation between
neighbouring order statistics, clamped to the minimum and maximum (Hyndman–Fan
type 6). `values` must contain finite numbers only; `NaN` for an empty vector.
"""
function quantile_ref(values::AbstractVector{<:Real}, p::Real)
    0 <= p <= 1 || throw(ArgumentError("Quantile probability must lie in [0, 1], got $p."))
    isempty(values) && return NaN
    return Float64(Statistics.quantile(values, p; alpha = 0, beta = 0))
end

"""
    QuantileResult

`probs` and `values` in request order; `labels` are the report row labels
(`"97.5%"`), `names` the conventional annotations (`"maximum"`, `"quartile"`,
`"median"`, `"minimum"`, or `""`); `n` is the number of values used.
"""
struct QuantileResult
    probs::Vector{Float64}
    values::Vector{Float64}
    labels::Vector{String}
    names::Vector{String}
    n::Int
end

_quantile_label(p::Real) = @sprintf("%.1f%%", 100p)

function _quantile_name(p::Real)
    p == 1 && return "maximum"
    p == 0 && return "minimum"
    p == 0.5 && return "median"
    (p == 0.25 || p == 0.75) && return "quartile"
    return ""
end

"""
    quantiles(values; probs = DEFAULT_QUANTILE_PROBS) -> QuantileResult
    quantiles(dt, name; probs = DEFAULT_QUANTILE_PROBS) -> QuantileResult

Reference-definition quantiles of a numeric vector or table column. Missing and
non-finite values are skipped.
"""
function quantiles(values::AbstractVector; probs = DEFAULT_QUANTILE_PROBS)
    ps = Float64[Float64(p) for p in probs]
    all(p -> 0 <= p <= 1, ps) ||
        throw(ArgumentError("Quantile probabilities must lie in [0, 1]."))
    x = sort!(_finite(values))
    vals = isempty(x) ? fill(NaN, length(ps)) : Float64[quantile_ref(x, p) for p in ps]
    return QuantileResult(ps, vals, [_quantile_label(p) for p in ps],
                          [_quantile_name(p) for p in ps], length(x))
end

quantiles(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    quantiles(column(dt, Symbol(name)).data; kw...)

# ---------------------------------------------------------------------------
# Summary table (one row per variable)
# ---------------------------------------------------------------------------

"""
    DescriptiveResult

One row per variable. `nrows` is the number of rows in the source table
(including missing values); `n` and `n_missing` are per column. Quartiles use
the reference quantile definition (`quantile_ref`).
"""
struct DescriptiveResult
    variables::Vector{Symbol}
    n::Vector{Int}
    n_missing::Vector{Int}
    mean::Vector{Float64}
    std::Vector{Float64}
    min::Vector{Float64}
    q1::Vector{Float64}
    median::Vector{Float64}
    q3::Vector{Float64}
    max::Vector{Float64}
    nrows::Int
end

"""
    describe_numeric(dt, cols = numeric_columns(dt)) -> DescriptiveResult

Summary statistics for continuous columns. Missing values are skipped per
column and counted in `n_missing`.
"""
function describe_numeric(dt::DataTable,
                          cols::AbstractVector{Symbol} = QFData.numeric_columns(dt))
    isempty(cols) && throw(ArgumentError("No numeric columns to describe."))
    variables = Symbol[]
    n = Int[]
    n_missing = Int[]
    μ = Float64[]
    σ = Float64[]
    lo = Float64[]
    q1 = Float64[]
    med = Float64[]
    q3 = Float64[]
    hi = Float64[]
    for c in cols
        values = sort!(_numeric_values(dt, c))
        push!(variables, c)
        push!(n, length(values))
        push!(n_missing, count(ismissing, column(dt, c).data))
        if isempty(values)
            push!(μ, NaN); push!(σ, NaN); push!(lo, NaN)
            push!(q1, NaN); push!(med, NaN); push!(q3, NaN)
            push!(hi, NaN)
        else
            push!(μ, mean(values))
            push!(σ, length(values) > 1 ? std(values) : NaN)
            push!(lo, values[1])
            push!(q1, quantile_ref(values, 0.25))
            push!(med, quantile_ref(values, 0.5))
            push!(q3, quantile_ref(values, 0.75))
            push!(hi, values[end])
        end
    end
    return DescriptiveResult(variables, n, n_missing, μ, σ, lo, q1, med, q3, hi,
                             QFData.n_rows(dt))
end

# ---------------------------------------------------------------------------
# Moments / Summary Statistics
# ---------------------------------------------------------------------------

"""
    Moments

The reference "Summary Statistics" set for one variable, computed from the
finite non-missing values. `skewness` and `kurtosis` are the bias-corrected
G1 / G2 estimators (`kurtosis` is excess kurtosis, normal = 0); `cv` is
`100·std/mean`; `ci_low`/`ci_high` bound the mean at confidence `level`;
`mode` is the most frequent value (smallest on ties); `trimmed_mean` drops
the fraction `trim` from each tail; `mad` is the unscaled median absolute
deviation; `autocorrelation` is the lag-1 autocorrelation in row order;
`sum_wgt` equals `n` until weights arrive. Fields that need more observations
than are present hold `NaN`.
"""
Base.@kwdef struct Moments
    n::Int
    n_missing::Int
    sum::Float64
    mean::Float64
    std::Float64
    variance::Float64
    se_mean::Float64
    ci_low::Float64
    ci_high::Float64
    min::Float64
    max::Float64
    skewness::Float64
    kurtosis::Float64
    cv::Float64
    level::Float64
    median::Float64
    mode::Float64
    range::Float64
    iqr::Float64
    mad::Float64
    geometric_mean::Float64
    trimmed_mean::Float64
    trim::Float64
    uncorrected_ss::Float64
    corrected_ss::Float64
    autocorrelation::Float64
    n_zero::Int
    n_unique::Int
    sum_wgt::Float64
end

function _empty_moments(n_missing, level, trim)
    return Moments(n = 0, n_missing = n_missing, sum = NaN, mean = NaN, std = NaN,
                   variance = NaN, se_mean = NaN, ci_low = NaN, ci_high = NaN,
                   min = NaN, max = NaN, skewness = NaN, kurtosis = NaN, cv = NaN,
                   level = level, median = NaN, mode = NaN, range = NaN, iqr = NaN,
                   mad = NaN, geometric_mean = NaN, trimmed_mean = NaN, trim = trim,
                   uncorrected_ss = NaN, corrected_ss = NaN, autocorrelation = NaN,
                   n_zero = 0, n_unique = 0, sum_wgt = 0.0)
end

# Most frequent value of a sorted vector (smallest on ties) via StatsBase.mode.
_mode(sorted::AbstractVector{Float64}) = Float64(StatsBase.mode(sorted))

# Mean after dropping floor(n·trim) values from each tail via StatsBase.trim.
function _trimmed_mean(sorted::AbstractVector{Float64}, trim::Real)
    k = floor(Int, length(sorted) * trim)
    length(sorted) - 2k <= 0 && return NaN
    return Float64(mean(StatsBase.trim(sorted; count = k)))
end

"""
    moments(values; level = 0.95, trim = 0.25) -> Moments
    moments(dt, name; level = 0.95, trim = 0.25) -> Moments

Summary statistics of a numeric vector or table column. Missing and non-finite
values are skipped and counted in `n_missing`.
"""
function moments(values::AbstractVector; level::Real = 0.95, trim::Real = 0.25)
    level = _check_level(level)
    0 <= trim < 0.5 || throw(ArgumentError("trim must lie in [0, 0.5), got $trim."))
    xr = _finite(values)                   # row order, for autocorrelation
    n = length(xr)
    nmiss = _n_missing(values)
    n == 0 && return _empty_moments(nmiss, level, Float64(trim))
    x = sort(xr)

    m = mean(x)
    css = sum(xi -> (xi - m)^2, x)
    uss = sum(abs2, x)
    var = n > 1 ? css / (n - 1) : NaN
    s = n > 1 ? sqrt(var) : NaN
    se = n > 1 ? s / sqrt(n) : NaN
    ci_low = ci_high = NaN
    if n > 1
        tcrit = Distributions.quantile(Distributions.TDist(n - 1), 1 - (1 - level) / 2)
        ci_low = m - tcrit * se
        ci_high = m + tcrit * se
    end

    skew = NaN
    if n >= 3
        m2 = css / n
        m3 = sum(xi -> (xi - m)^3, x) / n
        skew = m2 > 0 ? sqrt(n * (n - 1)) / (n - 2) * m3 / m2^(3 / 2) : NaN
    end
    kurt = NaN
    if n >= 4
        m2 = css / n
        m4 = sum(xi -> (xi - m)^4, x) / n
        kurt = m2 > 0 ? (n - 1) / ((n - 2) * (n - 3)) * ((n + 1) * (m4 / m2^2 - 3) + 6) : NaN
    end

    med = quantile_ref(x, 0.5)
    q1 = quantile_ref(x, 0.25)
    q3 = quantile_ref(x, 0.75)
    ac = (n > 2 && css > 0) ? Float64(StatsBase.autocor(xr, [1])[1]) : NaN

    return Moments(
        n = n, n_missing = nmiss, sum = sum(x), mean = m, std = s, variance = var,
        se_mean = se, ci_low = ci_low, ci_high = ci_high, min = x[1], max = x[end],
        skewness = skew, kurtosis = kurt,
        cv = (n > 1 && m != 0) ? 100 * s / m : NaN,
        level = level, median = med, mode = _mode(x), range = x[end] - x[1],
        iqr = q3 - q1, mad = Float64(StatsBase.mad(x; center = med, normalize = false)),
        geometric_mean = all(>(0), x) ? Float64(StatsBase.geomean(x)) : NaN,
        trimmed_mean = _trimmed_mean(x, trim), trim = Float64(trim),
        uncorrected_ss = uss, corrected_ss = css, autocorrelation = ac,
        n_zero = count(==(0), x), n_unique = length(unique(x)), sum_wgt = Float64(n))
end

moments(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    moments(column(dt, Symbol(name)).data; kw...)

# ---------------------------------------------------------------------------
# Confidence intervals for the mean and the standard deviation
# ---------------------------------------------------------------------------

"""
    ConfidenceIntervals

Two-sided intervals at confidence `level`. The mean interval uses Student t
(or the normal distribution when `known_sigma` is given); the standard
deviation interval uses chi-square and is `NaN` with a known sigma.
"""
struct ConfidenceIntervals
    level::Float64
    n::Int
    mean::Float64
    mean_low::Float64
    mean_high::Float64
    std::Float64
    std_low::Float64
    std_high::Float64
    known_sigma::Union{Nothing,Float64}
end

"""
    confidence_intervals(values; level = 0.95, sigma = nothing) -> ConfidenceIntervals
    confidence_intervals(dt, name; level = 0.95, sigma = nothing) -> ConfidenceIntervals

The reference "Confidence Interval" option: intervals for the mean and the
standard deviation. Pass `sigma` to use a known standard deviation (z-based
mean interval).
"""
function confidence_intervals(values::AbstractVector; level::Real = 0.95, sigma = nothing)
    level = _check_level(level)
    sigma === nothing || sigma > 0 ||
        throw(ArgumentError("A known sigma must be positive, got $sigma."))
    x = _finite(values)
    n = length(x)
    α = 1 - level
    n == 0 && return ConfidenceIntervals(level, 0, NaN, NaN, NaN, NaN, NaN, NaN,
                                         sigma === nothing ? nothing : Float64(sigma))
    m = mean(x)
    s = n > 1 ? std(x) : NaN
    if sigma === nothing
        n > 1 || return ConfidenceIntervals(level, n, m, NaN, NaN, NaN, NaN, NaN, nothing)
        tcrit = Distributions.quantile(Distributions.TDist(n - 1), 1 - α / 2)
        se = s / sqrt(n)
        chi = Distributions.Chisq(n - 1)
        s_low = s * sqrt((n - 1) / Distributions.quantile(chi, 1 - α / 2))
        s_high = s * sqrt((n - 1) / Distributions.quantile(chi, α / 2))
        return ConfidenceIntervals(level, n, m, m - tcrit * se, m + tcrit * se,
                                   s, s_low, s_high, nothing)
    end
    z = Distributions.quantile(Distributions.Normal(), 1 - α / 2)
    se = Float64(sigma) / sqrt(n)
    return ConfidenceIntervals(level, n, m, m - z * se, m + z * se, s, NaN, NaN,
                               Float64(sigma))
end

confidence_intervals(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    confidence_intervals(column(dt, Symbol(name)).data; kw...)

# ---------------------------------------------------------------------------
# Tolerance intervals, prediction intervals, process capability
#
# The Distribution platform's "Tolerance Interval", "Prediction Interval" and
# "Capability Analysis" options. Observed labels: Proportion, Lower TI, Upper
# TI, One-Sided Tolerance Interval; Future N, Lower PI, Upper PI, One-Sided
# Prediction Interval; CP, CPK, CPL, CPU, Cpm, Z Bench, Z LSL, Z USL, Percent,
# PPM, Sigma Quality, Lower Spec Limit, Upper Spec Limit, Target, "Problem
# computing noncentrality parameter. Confidence limit for CPL set to missing."
# (so CPL / CPU limits use the noncentral t). Methods are Inferred: Howe's
# two-sided normal tolerance factor, the noncentral-t one-sided factor,
# normal-theory prediction intervals, the chi-square Cp interval, Bissell's
# Cpk approximation and Sigma Quality = Z Bench + 1.5.
# ---------------------------------------------------------------------------
"""
    ToleranceInterval

Normal tolerance interval containing at least `proportion` of the population
with confidence `level`; `sides = 2` gives `lower`/`upper` from Howe's factor,
`sides = 1` the two one-sided bounds (each at `level`) from the noncentral t.
"""
Base.@kwdef struct ToleranceInterval
    n::Int
    mean::Float64
    std::Float64
    proportion::Float64
    level::Float64
    sides::Int
    factor::Float64
    lower::Float64
    upper::Float64
end

"""
    tolerance_interval(values; proportion = 0.9, level = 0.95, sides = 2) -> ToleranceInterval
    tolerance_interval(dt, name; kw...) -> ToleranceInterval
"""
function tolerance_interval(values::AbstractVector; proportion::Real = 0.9, level::Real = 0.95,
                            sides::Integer = 2)
    level = _check_level(level)
    0 < proportion < 1 || throw(ArgumentError("proportion must lie in (0, 1), got $proportion."))
    sides in (1, 2) || throw(ArgumentError("sides must be 1 or 2."))
    x = _finite(values)
    n = length(x)
    n >= 2 || throw(ArgumentError("A tolerance interval needs at least 2 values, got $n."))
    m = mean(x); s = std(x)
    if sides == 2
        z = Distributions.quantile(Distributions.Normal(), (1 + proportion) / 2)
        χ = Distributions.quantile(Distributions.Chisq(n - 1), 1 - level)
        k = sqrt((n - 1) * (1 + 1 / n) * z^2 / χ)
    else
        δ = Distributions.quantile(Distributions.Normal(), proportion) * sqrt(n)
        k = Distributions.quantile(Distributions.NoncentralT(n - 1, δ), level) / sqrt(n)
    end
    return ToleranceInterval(n = n, mean = m, std = s, proportion = Float64(proportion), level = level,
                             sides = Int(sides), factor = k, lower = m - k * s, upper = m + k * s)
end
tolerance_interval(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    tolerance_interval(column(dt, Symbol(name)).data; kw...)

"""
    PredictionInterval

Normal-theory prediction interval for the mean of `future_n` future
observations (`lower`, `upper`; a single observation when `future_n = 1`) and
for their standard deviation (`std_lower`, `std_upper`; NaN when `future_n = 1`).
"""
Base.@kwdef struct PredictionInterval
    n::Int
    mean::Float64
    std::Float64
    future_n::Int
    level::Float64
    sides::Int
    lower::Float64
    upper::Float64
    std_lower::Float64
    std_upper::Float64
end

"""
    prediction_interval(values; future_n = 1, level = 0.95, sides = 2) -> PredictionInterval
    prediction_interval(dt, name; kw...) -> PredictionInterval
"""
function prediction_interval(values::AbstractVector; future_n::Integer = 1, level::Real = 0.95,
                             sides::Integer = 2)
    level = _check_level(level)
    future_n >= 1 || throw(ArgumentError("future_n must be at least 1."))
    sides in (1, 2) || throw(ArgumentError("sides must be 1 or 2."))
    x = _finite(values)
    n = length(x)
    n >= 2 || throw(ArgumentError("A prediction interval needs at least 2 values, got $n."))
    m = mean(x); s = std(x)
    α = 1 - level
    q = Distributions.quantile(Distributions.TDist(n - 1), sides == 2 ? 1 - α / 2 : 1 - α)
    half = q * s * sqrt(1 / future_n + 1 / n)
    slo = shi = NaN
    if future_n >= 2
        f = Distributions.FDist(future_n - 1, n - 1)
        if sides == 2
            slo = s * sqrt(Distributions.quantile(f, α / 2)); shi = s * sqrt(Distributions.quantile(f, 1 - α / 2))
        else
            slo = s * sqrt(Distributions.quantile(f, α)); shi = s * sqrt(Distributions.quantile(f, 1 - α))
        end
    end
    return PredictionInterval(n = n, mean = m, std = s, future_n = Int(future_n), level = level, sides = Int(sides),
                              lower = m - half, upper = m + half, std_lower = slo, std_upper = shi)
end
prediction_interval(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    prediction_interval(column(dt, Symbol(name)).data; kw...)

"""
    ProcessCapability

The Capability Analysis report for a normal process: indices CP, CPK, CPL,
CPU, Cpm with limits (chi-square for CP, Bissell for CPK, noncentral t for
CPL / CPU), Z LSL, Z USL, Z Bench, expected and actual percent / PPM outside
the specification limits and the Sigma Quality (Z Bench + 1.5). Indices that
need a missing limit are NaN.
"""
Base.@kwdef struct ProcessCapability
    n::Int
    mean::Float64
    std::Float64
    lsl::Float64
    usl::Float64
    target::Float64
    cp::Float64
    cpk::Float64
    cpl::Float64
    cpu::Float64
    cpm::Float64
    cp_lower::Float64
    cp_upper::Float64
    cpk_lower::Float64
    cpk_upper::Float64
    cpl_lower::Float64
    cpl_upper::Float64
    cpu_lower::Float64
    cpu_upper::Float64
    z_lsl::Float64
    z_usl::Float64
    z_bench::Float64
    pct_below::Float64
    pct_above::Float64
    pct_total::Float64
    ppm_below::Float64
    ppm_above::Float64
    ppm_total::Float64
    actual_pct_below::Float64
    actual_pct_above::Float64
    actual_pct_total::Float64
    sigma_quality::Float64
    level::Float64
end

# δ such that P(T_{df, δ} ≤ t) = prob (the cdf is decreasing in δ).
function _nct_delta(t::Float64, df::Real, prob::Float64)
    f(δ) = Distributions.cdf(Distributions.NoncentralT(df, δ), t) - prob
    lo = t - 1.0; hi = t + 1.0
    tries = 0
    while f(lo) < 0 && tries < 60
        lo -= 2.0^(tries ÷ 4 + 1); tries += 1
    end
    tries = 0
    while f(hi) > 0 && tries < 60
        hi += 2.0^(tries ÷ 4 + 1); tries += 1
    end
    (f(lo) >= 0 && f(hi) <= 0) || return NaN
    for _ in 1:200
        mid = (lo + hi) / 2
        f(mid) > 0 ? (lo = mid) : (hi = mid)
        hi - lo < 1e-10 * max(1.0, abs(mid)) && break
    end
    return (lo + hi) / 2
end

"""
    process_capability(values; lsl = nothing, usl = nothing, target = nothing, sigma = nothing,
                       level = 0.95, sigma_df = nothing) -> ProcessCapability
    process_capability(dt, name; kw...) -> ProcessCapability

Capability of a normal process against the specification limits; `sigma`
replaces the sample standard deviation. `sigma_df` supplies the effective
degrees of freedom for intervals based on an estimated process sigma.
"""
function process_capability(values::AbstractVector; lsl = nothing, usl = nothing, target = nothing,
                            sigma = nothing, level::Real = 0.95, sigma_df = nothing)
    level = _check_level(level)
    (lsl === nothing && usl === nothing) && throw(ArgumentError("Capability analysis needs a lower or an upper specification limit."))
    x = _finite(values)
    n = length(x)
    n >= 2 || throw(ArgumentError("Capability analysis needs at least 2 values, got $n."))
    m = mean(x)
    s = sigma === nothing ? std(x) : Float64(sigma)
    s > 0 || throw(ArgumentError("The standard deviation must be positive."))
    L = lsl === nothing ? NaN : Float64(lsl)
    U = usl === nothing ? NaN : Float64(usl)
    (isfinite(L) && isfinite(U) && L >= U) && throw(ArgumentError("The lower specification limit must be below the upper one."))
    T = target === nothing ? ((isfinite(L) && isfinite(U)) ? (L + U) / 2 : NaN) : Float64(target)
    α = 1 - level
    z = Distributions.quantile(Distributions.Normal(), 1 - α / 2)
    cpl = isfinite(L) ? (m - L) / (3s) : NaN
    cpu = isfinite(U) ? (U - m) / (3s) : NaN
    cp = (isfinite(L) && isfinite(U)) ? (U - L) / (6s) : NaN
    cpk = isfinite(cpl) && isfinite(cpu) ? min(cpl, cpu) : (isfinite(cpl) ? cpl : cpu)
    cpm = (isfinite(cp) && isfinite(T)) ? (U - L) / (6 * sqrt(s^2 + (m - T)^2)) : NaN
    df = sigma_df === nothing ? n - 1 : Float64(sigma_df)
    isfinite(df) && df > 0 || throw(ArgumentError("Sigma degrees of freedom must be positive."))
    cp_lo = isfinite(cp) ? cp * sqrt(Distributions.quantile(Distributions.Chisq(df), α / 2) / df) : NaN
    cp_hi = isfinite(cp) ? cp * sqrt(Distributions.quantile(Distributions.Chisq(df), 1 - α / 2) / df) : NaN
    half = isfinite(cpk) ? z * sqrt(1 / (9n) + cpk^2 / (2df)) : NaN
    cpk_lo = cpk - half; cpk_hi = cpk + half
    function nct_limits(c)
        isfinite(c) || return (NaN, NaN)
        t = 3 * sqrt(n) * c
        (_nct_delta(t, df, 1 - α / 2) / (3 * sqrt(n)), _nct_delta(t, df, α / 2) / (3 * sqrt(n)))
    end
    cpl_lo, cpl_hi = nct_limits(cpl)
    cpu_lo, cpu_hi = nct_limits(cpu)
    zl = isfinite(L) ? (m - L) / s : NaN
    zu = isfinite(U) ? (U - m) / s : NaN
    pb = isfinite(zl) ? Distributions.cdf(Distributions.Normal(), -zl) : 0.0
    pa = isfinite(zu) ? Distributions.cdf(Distributions.Normal(), -zu) : 0.0
    pt = pb + pa
    zbench = pt > 0 ? Distributions.quantile(Distributions.Normal(), 1 - pt) : Inf
    ab = isfinite(L) ? count(<(L), x) / n : 0.0
    aa = isfinite(U) ? count(>(U), x) / n : 0.0
    return ProcessCapability(n = n, mean = m, std = s, lsl = L, usl = U, target = T, cp = cp, cpk = cpk,
                             cpl = cpl, cpu = cpu, cpm = cpm, cp_lower = cp_lo, cp_upper = cp_hi,
                             cpk_lower = cpk_lo, cpk_upper = cpk_hi, cpl_lower = cpl_lo, cpl_upper = cpl_hi,
                             cpu_lower = cpu_lo, cpu_upper = cpu_hi, z_lsl = zl, z_usl = zu, z_bench = zbench,
                             pct_below = 100pb, pct_above = 100pa, pct_total = 100pt,
                             ppm_below = 1e6 * pb, ppm_above = 1e6 * pa, ppm_total = 1e6 * pt,
                             actual_pct_below = 100ab, actual_pct_above = 100aa, actual_pct_total = 100 * (ab + aa),
                             sigma_quality = zbench + 1.5, level = level)
end
process_capability(dt::DataTable, name::Union{Symbol,AbstractString}; kw...) =
    process_capability(column(dt, Symbol(name)).data; kw...)
