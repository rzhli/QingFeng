# ---------------------------------------------------------------------------
# Control charts and Pareto (P3 Control Chart / Pareto platforms)
#
# Observed in the reference: Control Chart( Chart Col( :y, XBar, R ), Sample
# Size( n ), K Sigma( 3 ) ), Chart Col( :y, XBar( Box Plots ) ), Chart Col(
# :y, NP( Avg( p ) ) ); the chart types XBar / R / S / Individual Measurement
# (IR) / Moving Range / Median Moving Range / P / NP / C / U / UWMA / EWMA /
# CUSUM / Levey Jennings / Run Chart / Presummarize (Individual or Moving
# Range on Group Means / Group Std Devs); the sigma sources "average of
# ranges", "average of unbiased standard deviations", "overall standard
# deviation (Levey Jennings)"; Range Span, Moving Average Span, Weight, H,
# Shift, Delta, Head Start, Two Sided, Data Units; Tests 1–8 (texts in the
# string table) and the Westgard Rules 1 2S, 1 3S, 2 2S, R 4S, 4 1S, 10 X;
# OC Curve formulas in Resources/Builtins/OCCurve-XBar/P/NP/C/U.jsl ("an
# equal limit is conforming"); Pareto Plot( Cause, X, Freq, Per Unit
# Analysis( Constant Sample Size ) ). The constants d2 / d3 / c4 / d4 are
# computed from the normal range distribution (standard, Inferred).
# ---------------------------------------------------------------------------

# Constants -------------------------------------------------------------------

const _CC_RANGE = Dict{Int,NTuple{2,Float64}}()      # n => (d2, d3)
const _CC_MEDIAN_RANGE = Dict{Int,Float64}()         # n => d4 (median of the range)

_trapz(f::AbstractVector, h::Real) = h * (sum(f) - (f[1] + f[end]) / 2)

# c4(n) = √(2/(n−1)) Γ(n/2) / Γ((n−1)/2), by the gamma-ratio recurrence.
function _c4(n::Integer)
    n >= 2 || return NaN
    g = 1 / sqrt(pi)
    for m in 2:(n - 1)
        g = (m - 1) / (2g)
    end
    return sqrt(2 / (n - 1)) * g
end

# d2 = E[R], d3 = √Var(R) of the range of n standard normals (Tippett).
function _range_constants(n::Integer)
    n >= 2 || throw(ArgumentError("Range constants need a span of at least 2."))
    n == 2 && return (2 / sqrt(pi), sqrt(2 - 4 / pi))
    haskey(_CC_RANGE, Int(n)) && return _CC_RANGE[Int(n)]
    h = 0.005
    xs = collect(-7.0:h:7.0)
    m = length(xs)
    Φ = Float64[Distributions.cdf(Distributions.Normal(), x) for x in xs]
    d2 = _trapz(Float64[1 - Φ[i]^n - (1 - Φ[i])^n for i in 1:m], h)
    q = Float64[(1 - Φ[j])^n for j in 1:m]
    outer = zeros(m)
    for i in 2:m
        px = Φ[i]^n
        s = 0.0
        for j in 1:i
            w = (j == 1 || j == i) ? 0.5 : 1.0
            s += w * (1 - px - q[j] + (Φ[i] - Φ[j])^n)
        end
        outer[i] = s * h
    end
    er2 = 2 * _trapz(outer, h)
    d3 = sqrt(max(er2 - d2^2, 0.0))
    _CC_RANGE[Int(n)] = (d2, d3)
    return _CC_RANGE[Int(n)]
end

# d4(n): median of the range distribution (for the Median Moving Range sigma).
function _median_range(n::Integer)
    n >= 2 || throw(ArgumentError("The median range needs a span of at least 2."))
    haskey(_CC_MEDIAN_RANGE, Int(n)) && return _CC_MEDIAN_RANGE[Int(n)]
    h = 0.005
    xs = collect(-7.0:h:7.0)
    φ = Float64[Distributions.pdf(Distributions.Normal(), x) for x in xs]
    Φ = Float64[Distributions.cdf(Distributions.Normal(), x) for x in xs]
    cdfR(w) = n * _trapz(Float64[φ[i] * (Distributions.cdf(Distributions.Normal(), xs[i] + w) - Φ[i])^(n - 1)
                                 for i in eachindex(xs)], h)
    lo, hi = 0.0, 12.0
    for _ in 1:50
        mid = (lo + hi) / 2
        cdfR(mid) < 0.5 ? (lo = mid) : (hi = mid)
    end
    _CC_MEDIAN_RANGE[Int(n)] = (lo + hi) / 2
    return _CC_MEDIAN_RANGE[Int(n)]
end

"""
    control_constants(n) -> (d2, d3, c4, d4)

The control chart constants for subgroup size (or range span) `n`: d2 = E[R], d3 = √Var(R),
c4 = E[s]/σ and d4 = the median of the range, all for normal data.
"""
function control_constants(n::Integer)
    d2, d3 = _range_constants(n)
    return (d2 = d2, d3 = d3, c4 = _c4(n), d4 = _median_range(n))
end

# Data preparation -------------------------------------------------------------

# Subgroups in order of first appearance; without `groups`, consecutive chunks of `sample_size`.
function _subgroup_data(values::AbstractVector, groups, sample_size)
    if groups === nothing
        m = sample_size === nothing ? 1 : Int(sample_size)
        m >= 1 || throw(ArgumentError("sample_size must be at least 1."))
        vals = Float64[v for v in values if v isa Real && isfinite(v)]
        isempty(vals) && throw(ArgumentError("No data to chart."))
        labels = Any[]; data = Vector{Float64}[]
        for (i, start) in enumerate(1:m:length(vals))
            push!(labels, i)
            push!(data, vals[start:min(start + m - 1, length(vals))])
        end
        return labels, data
    end
    length(groups) == length(values) || throw(ArgumentError("groups must have one entry per value."))
    labels = Any[]; data = Vector{Float64}[]; index = Dict{Any,Int}()
    for i in eachindex(values)
        g = groups[i]; v = values[i]
        (g === missing || !(v isa Real) || !isfinite(v)) && continue
        j = get(index, g, 0)
        if j == 0
            push!(labels, g); push!(data, Float64[])
            j = length(labels); index[g] = j
        end
        push!(data[j], Float64(v))
    end
    isempty(labels) && throw(ArgumentError("No data to chart."))
    return labels, data
end

"""
    moving_range(x; span = 2) -> Vector{Float64}

Range of each window of `span` consecutive values (NaN for the first `span − 1`).
"""
function moving_range(x::AbstractVector; span::Integer = 2)
    span >= 2 || throw(ArgumentError("span must be at least 2."))
    n = length(x)
    out = fill(NaN, n)
    for i in span:n
        w = view(x, (i - span + 1):i)
        all(isfinite, w) && (out[i] = maximum(w) - minimum(w))
    end
    return out
end

function _individual_sigma(values, span, median_range, sigma, source, ranges = nothing)
    if sigma !== nothing
        sigma > 0 || throw(ArgumentError("sigma must be positive."))
        return Float64(sigma), "specified"
    elseif source === :overall
        length(values) >= 2 || throw(ArgumentError("The overall sigma needs at least two values."))
        return std(values), "overall standard deviation (Levey Jennings)"
    end
    source === :range || throw(ArgumentError("Individual sigma_from must be :range or :overall."))
    finite = filter(isfinite, ranges === nothing ? moving_range(values; span) : ranges)
    isempty(finite) && throw(ArgumentError("Moving ranges need at least $(span) values."))
    if median_range
        return Statistics.median!(finite) / _median_range(span), "median moving range"
    end
    return mean(finite) / _range_constants(span)[1], "average moving range"
end

# Process sigma from subgroups: average of ranges / average of unbiased std devs / overall
# (Levey Jennings); individual data use the (median) moving range of `range_span`.
function _process_sigma(data::Vector{Vector{Float64}}; sigma = nothing, from::Symbol = :range,
                        range_span::Integer = 2, median_range::Bool = false)
    if sigma !== nothing
        s = Float64(sigma)
        s > 0 || throw(ArgumentError("sigma must be positive."))
        return s, "specified"
    end
    sizes = length.(data)
    if from === :range
        if all(==(1), sizes)
            return _individual_sigma(reduce(vcat, data), range_span, median_range, sigma, from)
        end
        rs = Float64[(maximum(d) - minimum(d)) / _range_constants(length(d))[1] for d in data if length(d) >= 2]
        isempty(rs) && throw(ArgumentError("The range-based sigma needs a subgroup with at least two values."))
        return mean(rs), "average of ranges"
    elseif from === :std
        ss = Float64[std(d) / _c4(length(d)) for d in data if length(d) >= 2]
        isempty(ss) && throw(ArgumentError("The standard-deviation sigma needs a subgroup with at least two values."))
        return mean(ss), "average of unbiased standard deviations"
    elseif from === :overall
        x = reduce(vcat, data)
        length(x) >= 2 || throw(ArgumentError("The overall sigma needs at least two values."))
        return std(x), "overall standard deviation (Levey Jennings)"
    end
    throw(ArgumentError("sigma_from must be :range, :std or :overall."))
end

# Tests ----------------------------------------------------------------------------

const _WE_TESTS = Dict(
    1 => "One point beyond Zone A",
    2 => "Nine points in a row in a single (upper or lower) side of Zone C or beyond",
    3 => "Six points in a row steadily increasing or decreasing",
    4 => "Fourteen points in a row alternating up and down",
    5 => "Two out of three points in a row in Zone A or beyond",
    6 => "Four out of five points in a row in Zone B or beyond",
    7 => "Fifteen points in a row in Zone C, above and below the center line",
    8 => "Eight points in a row on both sides of the center line with none in Zones C")

const _WESTGARD = Dict(:r1_2s => "Rule 1 2S", :r1_3s => "Rule 1 3S", :r2_2s => "Rule 2 2S",
                       :r_4s => "Rule R 4S", :r4_1s => "Rule 4 1S", :r10_x => "Rule 10 X")

const TestHit = NamedTuple{(:test, :index),Tuple{Int,Int}}
const RuleHit = NamedTuple{(:rule, :index),Tuple{Symbol,Int}}

"""
    test_description(test::Integer) / test_description(rule::Symbol)

The reference wording of Western Electric test `1`–`8` or Westgard rule `:r1_2s` … `:r10_x`.
"""
test_description(t::Integer) = _WE_TESTS[Int(t)]
test_description(r::Symbol) = _WESTGARD[r]

_zscores(statistic, center, sigma) =
    Float64[(isfinite(statistic[i]) && isfinite(sigma[i]) && sigma[i] > 0) ?
            (statistic[i] - center[i]) / sigma[i] : NaN for i in eachindex(statistic)]

"""
    western_electric(statistic, center, sigma; tests = 1:8) -> Vector{(test, index)}

The reference's Tests 1–8 on the standardized distances (statistic − center) / sigma; a test is
reported at the point that completes the pattern.
"""
function western_electric(statistic::AbstractVector, center::AbstractVector, sigma::AbstractVector;
                          tests = 1:8)
    z = _zscores(statistic, center, sigma)
    n = length(z)
    out = TestHit[]
    win(i, w) = view(z, (i - w + 1):i)
    for t in tests
        1 <= t <= 8 || throw(ArgumentError("Tests are numbered 1 to 8."))
        for i in 1:n
            isfinite(z[i]) || continue
            hit = if t == 1
                abs(z[i]) > 3
            elseif t == 2
                i >= 9 && all(isfinite, win(i, 9)) && (all(>(0), win(i, 9)) || all(<(0), win(i, 9)))
            elseif t == 3
                i >= 6 && all(isfinite, win(i, 6)) &&
                    (all(z[j] > z[j - 1] for j in (i - 4):i) || all(z[j] < z[j - 1] for j in (i - 4):i))
            elseif t == 4
                i >= 14 && all(isfinite, win(i, 14)) &&
                    all((z[j] - z[j - 1]) * (z[j - 1] - z[j - 2]) < 0 for j in (i - 11):i)
            elseif t == 5
                i >= 3 && all(isfinite, win(i, 3)) &&
                    ((z[i] > 2 && count(>(2), win(i, 3)) >= 2) || (z[i] < -2 && count(<(-2), win(i, 3)) >= 2))
            elseif t == 6
                i >= 5 && all(isfinite, win(i, 5)) &&
                    ((z[i] > 1 && count(>(1), win(i, 5)) >= 4) || (z[i] < -1 && count(<(-1), win(i, 5)) >= 4))
            elseif t == 7
                i >= 15 && all(isfinite, win(i, 15)) && all(v -> abs(v) < 1, win(i, 15))
            else
                i >= 8 && all(isfinite, win(i, 8)) && all(v -> abs(v) > 1, win(i, 8)) &&
                    any(>(0), win(i, 8)) && any(<(0), win(i, 8))
            end
            hit && push!(out, (test = Int(t), index = i))
        end
    end
    return out
end

"""
    westgard_rules(statistic, center, sigma; rules = [:r1_2s, :r1_3s, :r2_2s, :r_4s, :r4_1s, :r10_x])

The Westgard rules on the standardized distances: 1 2S (one beyond 2σ), 1 3S (one beyond 3σ),
2 2S (two consecutive beyond 2σ on one side), R 4S (two consecutive on opposite sides beyond 2σ),
4 1S (four consecutive beyond 1σ on one side), 10 X (ten consecutive on one side of the center).
Inferred: the standard definitions.
"""
function westgard_rules(statistic::AbstractVector, center::AbstractVector, sigma::AbstractVector;
                        rules = [:r1_2s, :r1_3s, :r2_2s, :r_4s, :r4_1s, :r10_x])
    z = _zscores(statistic, center, sigma)
    n = length(z)
    out = RuleHit[]
    win(i, w) = view(z, (i - w + 1):i)
    for r in rules
        haskey(_WESTGARD, r) || throw(ArgumentError("Unknown Westgard rule $r."))
        for i in 1:n
            isfinite(z[i]) || continue
            hit = if r === :r1_2s
                abs(z[i]) > 2
            elseif r === :r1_3s
                abs(z[i]) > 3
            elseif r === :r2_2s
                i >= 2 && all(isfinite, win(i, 2)) && ((z[i] > 2 && z[i - 1] > 2) || (z[i] < -2 && z[i - 1] < -2))
            elseif r === :r_4s
                i >= 2 && all(isfinite, win(i, 2)) && ((z[i] > 2 && z[i - 1] < -2) || (z[i] < -2 && z[i - 1] > 2))
            elseif r === :r4_1s
                i >= 4 && all(isfinite, win(i, 4)) && (all(>(1), win(i, 4)) || all(<(-1), win(i, 4)))
            else
                i >= 10 && all(isfinite, win(i, 10)) && (all(>(0), win(i, 10)) || all(<(0), win(i, 10)))
            end
            hit && push!(out, (rule = r, index = i))
        end
    end
    return out
end

function _run_tests(statistic, center, sigma, tests, westgard)
    t = (tests === nothing || tests === false) ? Int[] : tests === true ? collect(1:8) : Int[Int(v) for v in tests]
    w = (westgard === nothing || westgard === false) ? Symbol[] :
        westgard === true ? [:r1_2s, :r1_3s, :r2_2s, :r_4s, :r4_1s, :r10_x] : Symbol[Symbol(v) for v in westgard]
    th = isempty(t) ? TestHit[] : western_electric(statistic, center, sigma; tests = t)
    wh = isempty(w) ? RuleHit[] : westgard_rules(statistic, center, sigma; rules = w)
    return th, wh
end

# Shewhart variables charts -----------------------------------------------------------

"""
    ShewhartChart

One variables chart: `kind` (:xbar, :r, :s, :im, :mr, :uwma, :ewma, :levey_jennings, :run), the
sample `labels` and `sizes`, the plotted `statistic`, the `center`, `lcl` and `ucl` per sample
(NaN where undefined), `stat_sigma` (the standard error of the plotted statistic, the zone
width), the process `sigma` with its `sigma_source`, the center value `mean`, the `k` sigma
multiplier and the test results (`tests`: Western Electric hits, `westgard`: rule hits).
"""
Base.@kwdef struct ShewhartChart
    kind::Symbol
    labels::Vector{Any}
    sizes::Vector{Int}
    statistic::Vector{Float64}
    center::Vector{Float64}
    lcl::Vector{Float64}
    ucl::Vector{Float64}
    stat_sigma::Vector{Float64}
    sigma::Float64
    sigma_source::String
    mean::Float64
    k::Float64
    tests::Vector{TestHit} = TestHit[]
    westgard::Vector{RuleHit} = RuleHit[]
end

_grand_mean(data) = sum(sum.(data)) / sum(length.(data))

function _finish(kind, labels, sizes, stat, center, lcl, ucl, ss, σ, src, μ, k, tests, westgard)
    th, wh = _run_tests(stat, center, ss, tests, westgard)
    return ShewhartChart(kind = kind, labels = labels, sizes = sizes, statistic = stat, center = center,
                         lcl = lcl, ucl = ucl, stat_sigma = ss, sigma = σ, sigma_source = src, mean = μ,
                         k = Float64(k), tests = th, westgard = wh)
end

"""
    xbar_chart(values, groups = nothing; sample_size, k = 3, sigma, sigma_from = :range, center,
               tests, westgard)

XBar chart of the subgroup means: center = the overall mean (or `center`), limits
center ± k σ̂/√nᵢ with σ̂ from the average of ranges (`:range`), the average of unbiased
standard deviations (`:std`), the overall standard deviation (`:overall`) or `sigma`.
Subgroups come from `groups` (order of first appearance) or consecutive chunks of
`sample_size`. `tests` / `westgard` take `true`, a list or nothing.
"""
function xbar_chart(values::AbstractVector, groups = nothing; sample_size = nothing, k::Real = 3,
                    sigma = nothing, sigma_from::Symbol = :range, center = nothing, tests = nothing,
                    westgard = nothing)
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    means = mean.(data)
    μ = center === nothing ? _grand_mean(data) : Float64(center)
    ss = σ ./ sqrt.(sizes)
    N = length(data)
    return _finish(:xbar, labels, sizes, means, fill(μ, N), μ .- k .* ss, μ .+ k .* ss, ss, σ, src, μ, k,
                   tests, westgard)
end

"""
    r_chart(values, groups = nothing; sample_size, k = 3, sigma, sigma_from = :range, tests, westgard)

R chart: statistic Rᵢ, center d2(nᵢ) σ̂, limits center ± k d3(nᵢ) σ̂ (lower limit clipped at 0).
"""
function r_chart(values::AbstractVector, groups = nothing; sample_size = nothing, k::Real = 3, sigma = nothing,
                 sigma_from::Symbol = :range, tests = nothing, westgard = nothing)
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    stat = Float64[n >= 2 ? maximum(d) - minimum(d) : NaN for (d, n) in zip(data, sizes)]
    d2 = Float64[n >= 2 ? _range_constants(n)[1] : NaN for n in sizes]
    d3 = Float64[n >= 2 ? _range_constants(n)[2] : NaN for n in sizes]
    center = d2 .* σ
    ss = d3 .* σ
    return _finish(:r, labels, sizes, stat, center, max.(center .- k .* ss, 0.0), center .+ k .* ss, ss, σ, src,
                   mean(filter(isfinite, center)), k, tests, westgard)
end

"""
    s_chart(values, groups = nothing; sample_size, k = 3, sigma, sigma_from = :std, tests, westgard)

S chart: statistic sᵢ, center c4(nᵢ) σ̂, limits center ± k σ̂ √(1 − c4²) (lower limit clipped at 0).
"""
function s_chart(values::AbstractVector, groups = nothing; sample_size = nothing, k::Real = 3, sigma = nothing,
                 sigma_from::Symbol = :std, tests = nothing, westgard = nothing)
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    stat = Float64[n >= 2 ? std(d) : NaN for (d, n) in zip(data, sizes)]
    c4 = Float64[n >= 2 ? _c4(n) : NaN for n in sizes]
    center = c4 .* σ
    ss = σ .* sqrt.(max.(1 .- c4 .^ 2, 0.0))
    return _finish(:s, labels, sizes, stat, center, max.(center .- k .* ss, 0.0), center .+ k .* ss, ss, σ, src,
                   mean(filter(isfinite, center)), k, tests, westgard)
end

"""
    individual_chart(values; labels, k = 3, sigma, sigma_from = :range, range_span = 2, median_moving_range = false, center,
                     tests, westgard)

Individual Measurement chart: limits center ± k σ̂ with σ̂ = the average moving range of
`range_span` / d2 (or the median moving range / d4). `sigma_from = :overall` uses the sample standard deviation.
"""
function individual_chart(values::AbstractVector; labels = nothing, k::Real = 3, sigma = nothing, sigma_from::Symbol = :range,
                          range_span::Integer = 2, median_moving_range::Bool = false, center = nothing,
                          tests = nothing, westgard = nothing)
    x = Float64[v for v in values if v isa Real && isfinite(v)]
    isempty(x) && throw(ArgumentError("No data to chart."))
    lab = labels === nothing ? Any[i for i in eachindex(x)] : Any[l for l in labels]
    length(lab) == length(x) || throw(ArgumentError("labels must have one entry per charted value."))
    σ, src = _individual_sigma(x, range_span, median_moving_range, sigma, sigma_from)
    μ = center === nothing ? mean(x) : Float64(center)
    n = length(x)
    ss = fill(σ, n)
    return _finish(:im, lab, fill(1, n), x, fill(μ, n), fill(μ - k * σ, n), fill(μ + k * σ, n), ss, σ, src, μ, k,
                   tests, westgard)
end

"""
    moving_range_chart(values; labels, k = 3, sigma, sigma_from = :range, range_span = 2, median_moving_range = false, tests,
                       westgard)

Moving Range chart: statistic MRᵢ over `range_span` values, center d2 σ̂, limits center ± k d3 σ̂
(lower limit clipped at 0).
"""
function moving_range_chart(values::AbstractVector; labels = nothing, k::Real = 3, sigma = nothing, sigma_from::Symbol = :range,
                            range_span::Integer = 2, median_moving_range::Bool = false, tests = nothing,
                            westgard = nothing)
    x = Float64[v for v in values if v isa Real && isfinite(v)]
    isempty(x) && throw(ArgumentError("No data to chart."))
    lab = labels === nothing ? Any[i for i in eachindex(x)] : Any[l for l in labels]
    length(lab) == length(x) || throw(ArgumentError("labels must have one entry per charted value."))
    mr = moving_range(x; span = range_span)
    σ, src = _individual_sigma(x, range_span, median_moving_range, sigma, sigma_from, mr)
    d2, d3 = _range_constants(range_span)
    n = length(x)
    center = fill(d2 * σ, n)
    ss = fill(d3 * σ, n)
    return _finish(:mr, lab, fill(1, n), mr, center, max.(center .- k .* ss, 0.0), center .+ k .* ss, ss, σ, src,
                   d2 * σ, k, tests, westgard)
end

"""
    uwma_chart(values, groups = nothing; sample_size, span = 3, k = 3, sigma, sigma_from = :range, center,
               tests, westgard)

Uniformly weighted moving average of the last `span` subgroup means; the standard error of the
average over its window is σ̂ √(Σ 1/nⱼ) / w.
"""
function uwma_chart(values::AbstractVector, groups = nothing; sample_size = nothing, span::Integer = 3,
                    k::Real = 3, sigma = nothing, sigma_from::Symbol = :range, center = nothing,
                    tests = nothing, westgard = nothing)
    span >= 1 || throw(ArgumentError("span must be at least 1."))
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    means = mean.(data)
    μ = center === nothing ? _grand_mean(data) : Float64(center)
    N = length(data)
    stat = zeros(N); ss = zeros(N)
    for i in 1:N
        lo = max(1, i - span + 1)
        w = i - lo + 1
        stat[i] = mean(means[lo:i])
        ss[i] = σ * sqrt(sum(1 / sizes[j] for j in lo:i)) / w
    end
    return _finish(:uwma, labels, sizes, stat, fill(μ, N), μ .- k .* ss, μ .+ k .* ss, ss, σ, src, μ, k, tests,
                   westgard)
end

"""
    ewma_chart(values, groups = nothing; sample_size, weight = 0.2, k = 3, sigma, sigma_from = :range,
               center, tests, westgard)

Exponentially weighted moving average zᵢ = λ x̄ᵢ + (1 − λ) zᵢ₋₁ from z₀ = center, with the exact
variance recursion Var(zᵢ) = λ² σ̂²/nᵢ + (1 − λ)² Var(zᵢ₋₁).
"""
function ewma_chart(values::AbstractVector, groups = nothing; sample_size = nothing, weight::Real = 0.2,
                    k::Real = 3, sigma = nothing, sigma_from::Symbol = :range, center = nothing,
                    tests = nothing, westgard = nothing)
    0 < weight <= 1 || throw(ArgumentError("weight must lie in (0, 1]."))
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    means = mean.(data)
    μ = center === nothing ? _grand_mean(data) : Float64(center)
    N = length(data)
    λ = Float64(weight)
    stat = zeros(N); ss = zeros(N)
    z = μ; v = 0.0
    for i in 1:N
        z = λ * means[i] + (1 - λ) * z
        v = λ^2 * σ^2 / sizes[i] + (1 - λ)^2 * v
        stat[i] = z; ss[i] = sqrt(v)
    end
    return _finish(:ewma, labels, sizes, stat, fill(μ, N), μ .- k .* ss, μ .+ k .* ss, ss, σ, src, μ, k, tests,
                   westgard)
end

"""
    levey_jennings_chart(values, groups = nothing; sample_size, k = 3, center, tests, westgard)

Levey Jennings chart: the subgroup means with limits center ± k s/√nᵢ, s the overall standard
deviation of the data.
"""
function levey_jennings_chart(values::AbstractVector, groups = nothing; sample_size = nothing, k::Real = 3,
                              center = nothing, tests = nothing, westgard = nothing)
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; from = :overall)
    sizes = length.(data)
    means = mean.(data)
    μ = center === nothing ? _grand_mean(data) : Float64(center)
    ss = σ ./ sqrt.(sizes)
    N = length(data)
    return _finish(:levey_jennings, labels, sizes, means, fill(μ, N), μ .- k .* ss, μ .+ k .* ss, ss, σ, src, μ,
                   k, tests, westgard)
end

"""
    run_chart(values, groups = nothing; sample_size, center)

Run chart: the subgroup means (or values) about the overall mean, without limits.
"""
function run_chart(values::AbstractVector, groups = nothing; sample_size = nothing, center = nothing)
    labels, data = _subgroup_data(values, groups, sample_size)
    sizes = length.(data)
    means = mean.(data)
    μ = center === nothing ? _grand_mean(data) : Float64(center)
    N = length(data)
    return ShewhartChart(kind = :run, labels = labels, sizes = sizes, statistic = means, center = fill(μ, N),
                         lcl = fill(NaN, N), ucl = fill(NaN, N), stat_sigma = fill(NaN, N), sigma = NaN,
                         sigma_source = "none", mean = μ, k = NaN)
end

"""
    presummarize_chart(values, groups; on = :means, chart = :im, k = 3, sigma, range_span = 2,
                       median_moving_range = false, tests, westgard)

The Presummarize charts: an Individual Measurement (`:im`) or Moving Range (`:mr`) chart on the
subgroup means (`on = :means`) or standard deviations (`on = :std_devs`).
"""
function presummarize_chart(values::AbstractVector, groups; on::Symbol = :means, chart::Symbol = :im,
                            k::Real = 3, sigma = nothing, range_span::Integer = 2,
                            median_moving_range::Bool = false, tests = nothing, westgard = nothing)
    labels, data = _subgroup_data(values, groups, nothing)
    summary = if on === :means
        mean.(data)
    elseif on === :std_devs
        keep = [length(d) >= 2 for d in data]
        labels = labels[keep]
        Float64[std(d) for d in data[keep]]
    else
        throw(ArgumentError("on must be :means or :std_devs."))
    end
    length(summary) >= 2 || throw(ArgumentError("Presummarize needs at least two subgroups."))
    if chart === :im
        c = individual_chart(summary; labels = labels, k = k, sigma = sigma, range_span = range_span,
                             median_moving_range = median_moving_range, tests = tests, westgard = westgard)
    elseif chart === :mr
        c = moving_range_chart(summary; labels = labels, k = k, sigma = sigma, range_span = range_span,
                               median_moving_range = median_moving_range, tests = tests, westgard = westgard)
    else
        throw(ArgumentError("chart must be :im or :mr."))
    end
    return c
end

# CUSUM --------------------------------------------------------------------------------

"""
    CUSUMChart / cusum_chart(values, groups = nothing; sample_size, h = 5, shift = 1, k = shift / 2,
                              head_start = 0, two_sided = true, data_units = false, target, sigma,
                              sigma_from = :range)

Tabular CUSUM of the standardized subgroup means zᵢ = (x̄ᵢ − target) √nᵢ / σ̂:
S⁺ᵢ = max(0, S⁺ᵢ₋₁ + zᵢ − k), S⁻ᵢ = max(0, S⁻ᵢ₋₁ − zᵢ − k) from `head_start`, signalling when a sum
exceeds the decision interval `h` (`k` = half the `shift` to detect, in sigma units). With
`data_units` and a constant subgroup size the sums, `h` and `k` are reported in data units.
"""
Base.@kwdef struct CUSUMChart
    labels::Vector{Any}
    sizes::Vector{Int}
    statistic::Vector{Float64}
    high::Vector{Float64}
    low::Vector{Float64}
    h::Float64
    k::Float64
    shift::Float64
    head_start::Float64
    two_sided::Bool
    data_units::Bool
    scale::Float64
    target::Float64
    sigma::Float64
    sigma_source::String
    signals::Vector{Int}
end

function cusum_chart(values::AbstractVector, groups = nothing; sample_size = nothing, h::Real = 5.0,
                     shift::Real = 1.0, k::Real = shift / 2, head_start::Real = 0.0, two_sided::Bool = true,
                     data_units::Bool = false, target = nothing, sigma = nothing, sigma_from::Symbol = :range)
    h > 0 || throw(ArgumentError("h must be positive."))
    k >= 0 || throw(ArgumentError("k must be non-negative."))
    labels, data = _subgroup_data(values, groups, sample_size)
    σ, src = _process_sigma(data; sigma = sigma, from = sigma_from)
    sizes = length.(data)
    means = mean.(data)
    μ0 = target === nothing ? _grand_mean(data) : Float64(target)
    N = length(data)
    z = Float64[(means[i] - μ0) * sqrt(sizes[i]) / σ for i in 1:N]
    hi = zeros(N); lo = zeros(N)
    sp = Float64(head_start); sm = Float64(head_start)
    for i in 1:N
        sp = max(0.0, sp + z[i] - k)
        sm = max(0.0, sm - z[i] - k)
        hi[i] = sp; lo[i] = sm
    end
    two_sided || (lo = Float64[])
    scale = 1.0
    if data_units
        allequal(sizes) || throw(ArgumentError("Data units need a constant sample size."))
        scale = σ / sqrt(sizes[1])
    end
    signals = Int[i for i in 1:N if hi[i] > h || (two_sided && lo[i] > h)]
    return CUSUMChart(labels = labels, sizes = sizes, statistic = z .* scale, high = hi .* scale, low = lo .* scale,
                      h = h * scale, k = k * scale, shift = Float64(shift), head_start = head_start * scale,
                      two_sided = two_sided, data_units = data_units, scale = scale, target = μ0, sigma = σ,
                      sigma_source = src, signals = signals)
end

# Attribute charts ---------------------------------------------------------------------

"""
    AttributeChart

P / NP / C / U chart: `counts` and `sizes` per sample, the plotted `statistic`, the `center`,
`lcl`, `ucl` and `stat_sigma` per sample, the `average` (p̄, ū or c̄) and the test results.
"""
Base.@kwdef struct AttributeChart
    kind::Symbol
    labels::Vector{Any}
    sizes::Vector{Float64}
    counts::Vector{Float64}
    statistic::Vector{Float64}
    center::Vector{Float64}
    lcl::Vector{Float64}
    ucl::Vector{Float64}
    stat_sigma::Vector{Float64}
    average::Float64
    k::Float64
    tests::Vector{TestHit} = TestHit[]
    westgard::Vector{RuleHit} = RuleHit[]
end

function _attribute_data(counts, sizes, labels)
    n = length(counts)
    sz = sizes isa Real ? fill(Float64(sizes), n) : Float64[s === missing ? NaN : Float64(s) for s in sizes]
    length(sz) == n || throw(ArgumentError("sizes must be a number or one entry per sample."))
    lab = labels === nothing ? Any[i for i in 1:n] : Any[l for l in labels]
    keep = Int[i for i in 1:n if counts[i] isa Real && isfinite(counts[i]) && isfinite(sz[i]) && sz[i] > 0]
    isempty(keep) && throw(ArgumentError("No data to chart."))
    return Float64[counts[i] for i in keep], sz[keep], lab[keep]
end

function _attribute_finish(kind, lab, sz, x, stat, center, lcl, ucl, ss, avg, k, tests, westgard)
    th, wh = _run_tests(stat, center, ss, tests, westgard)
    return AttributeChart(kind = kind, labels = lab, sizes = sz, counts = x, statistic = stat, center = center,
                          lcl = lcl, ucl = ucl, stat_sigma = ss, average = avg, k = Float64(k), tests = th,
                          westgard = wh)
end

"""
    p_chart(counts, sizes; labels, k = 3, center, tests, westgard)

P chart of the proportions xᵢ/nᵢ (counts given as proportions are multiplied by nᵢ): center
p̄ = Σxᵢ/Σnᵢ (or `center`), limits p̄ ± k √(p̄(1 − p̄)/nᵢ) clipped to [0, 1].
"""
function p_chart(counts::AbstractVector, sizes; labels = nothing, k::Real = 3, center = nothing, tests = nothing,
                 westgard = nothing)
    x, sz, lab = _attribute_data(counts, sizes, labels)
    any(v -> !isinteger(v), x) && (x = x .* sz)                 # proportions were given
    all(0 .<= x .<= sz) || throw(ArgumentError("P chart counts must lie between 0 and the sample size."))
    p̄ = center === nothing ? sum(x) / sum(sz) : Float64(center)
    0 <= p̄ <= 1 || throw(ArgumentError("The P chart average must lie in [0, 1]."))
    stat = x ./ sz
    ss = sqrt.(p̄ * (1 - p̄) ./ sz)
    N = length(x)
    return _attribute_finish(:p, lab, sz, x, stat, fill(p̄, N), max.(p̄ .- k .* ss, 0.0), min.(p̄ .+ k .* ss, 1.0),
                             ss, p̄, k, tests, westgard)
end

"""
    np_chart(counts, sizes; labels, k = 3, center, tests, westgard)

NP chart of the counts: center nᵢ p̄ (with `center` the average count: p̄ = center / n̄), limits
nᵢ p̄ ± k √(nᵢ p̄ (1 − p̄)) clipped to [0, nᵢ].
"""
function np_chart(counts::AbstractVector, sizes; labels = nothing, k::Real = 3, center = nothing, tests = nothing,
                  westgard = nothing)
    x, sz, lab = _attribute_data(counts, sizes, labels)
    all(0 .<= x .<= sz) || throw(ArgumentError("NP chart counts must lie between 0 and the sample size."))
    p̄ = center === nothing ? sum(x) / sum(sz) : Float64(center) / mean(sz)
    0 <= p̄ <= 1 || throw(ArgumentError("The NP chart average must lie between 0 and the sample size."))
    cen = sz .* p̄
    ss = sqrt.(sz .* p̄ .* (1 - p̄))
    return _attribute_finish(:np, lab, sz, x, x, cen, max.(cen .- k .* ss, 0.0), min.(cen .+ k .* ss, sz), ss,
                             mean(cen), k, tests, westgard)
end

"""
    c_chart(counts; labels, k = 3, center, tests, westgard)

C chart of the counts: center c̄ (or `center`), limits c̄ ± k √c̄ (lower limit clipped at 0).
"""
function c_chart(counts::AbstractVector; labels = nothing, k::Real = 3, center = nothing, tests = nothing,
                 westgard = nothing)
    x, sz, lab = _attribute_data(counts, 1.0, labels)
    all(>=(0), x) || throw(ArgumentError("C chart counts must be non-negative."))
    c̄ = center === nothing ? mean(x) : Float64(center)
    c̄ >= 0 || throw(ArgumentError("The C chart average must be non-negative."))
    N = length(x)
    ss = fill(sqrt(c̄), N)
    return _attribute_finish(:c, lab, fill(NaN, N), x, x, fill(c̄, N), fill(max(c̄ - k * sqrt(c̄), 0.0), N),
                             fill(c̄ + k * sqrt(c̄), N), ss, c̄, k, tests, westgard)
end

"""
    u_chart(counts, sizes; labels, k = 3, center, tests, westgard)

U chart of the counts per unit xᵢ/nᵢ: center ū = Σxᵢ/Σnᵢ (or `center`), limits ū ± k √(ū/nᵢ)
(lower limit clipped at 0).
"""
function u_chart(counts::AbstractVector, sizes; labels = nothing, k::Real = 3, center = nothing, tests = nothing,
                 westgard = nothing)
    x, sz, lab = _attribute_data(counts, sizes, labels)
    all(>=(0), x) || throw(ArgumentError("U chart counts must be non-negative."))
    ū = center === nothing ? sum(x) / sum(sz) : Float64(center)
    ū >= 0 || throw(ArgumentError("The U chart average must be non-negative."))
    stat = x ./ sz
    ss = sqrt.(ū ./ sz)
    N = length(x)
    return _attribute_finish(:u, lab, sz, x, stat, fill(ū, N), max.(ū .- k .* ss, 0.0), ū .+ k .* ss, ss, ū, k,
                             tests, westgard)
end

# OC curves ------------------------------------------------------------------------------

_bincdf(p, n, kk) = kk < 0 ? 0.0 : p <= 0 ? 1.0 : p >= 1 ? (kk >= n ? 1.0 : 0.0) :
                    Distributions.cdf(Distributions.Binomial(Int(n), p), Int(kk))
_poiscdf(λ, kk) = kk < 0 ? 0.0 : λ <= 0 ? 1.0 : Distributions.cdf(Distributions.Poisson(λ), Int(kk))

"""
    oc_curve(kind; lcl, ucl, n = 1, sigma = 1, center = 0, points = 201, xrange) -> (kind, x, beta, detection, xlabel)

Operating characteristic curve as in the reference builtins: for `:xbar` the probability that a
subgroup mean stays inside the limits when the process mean is x, β = Φ((UCL − x)/(σ/√n)) −
Φ((LCL − x)/(σ/√n)); for `:p`, `:np`, `:c` and `:u` the binomial / Poisson probability of staying
inside with an equal limit counted as conforming (floor(UCL), ceil(LCL) − 1). `detection` = 1 − β.
"""
function oc_curve(kind::Symbol; lcl::Real, ucl::Real, n::Real = 1, sigma::Real = 1.0, center::Real = 0.0,
                  points::Integer = 201, xrange = nothing)
    lcl <= ucl || throw(ArgumentError("lcl must not exceed ucl."))
    grid(a, b) = collect(range(a, b; length = Int(points)))
    if kind === :xbar
        xs = xrange === nothing ? grid(center - 4sigma, center + 4sigma) : grid(xrange[1], xrange[2])
        se = sigma / sqrt(n)
        β = Float64[Distributions.cdf(Distributions.Normal(), (ucl - x) / se) -
                    Distributions.cdf(Distributions.Normal(), (lcl - x) / se) for x in xs]
        return (kind = kind, x = xs, beta = β, detection = 1 .- β, xlabel = "Process Mean")
    elseif kind === :p
        xs = xrange === nothing ? grid(0.0, 1.0) : grid(xrange[1], xrange[2])
        β = Float64[_bincdf(p, n, floor(n * ucl)) - _bincdf(p, n, ceil(n * lcl) - 1) for p in xs]
        return (kind = kind, x = xs, beta = β, detection = 1 .- β, xlabel = "Proportion")
    elseif kind === :np
        xs = xrange === nothing ? grid(0.0, Float64(n)) : grid(xrange[1], xrange[2])
        β = Float64[_bincdf(s / n, n, floor(ucl)) - _bincdf(s / n, n, ceil(lcl) - 1) for s in xs]
        return (kind = kind, x = xs, beta = β, detection = 1 .- β, xlabel = "Process Mean")
    elseif kind === :c
        xs = xrange === nothing ? grid(0.0, max(2ucl, 1.0)) : grid(xrange[1], xrange[2])
        β = Float64[_poiscdf(λ, floor(ucl)) - _poiscdf(λ, ceil(lcl) - 1) for λ in xs]
        return (kind = kind, x = xs, beta = β, detection = 1 .- β, xlabel = "Process Mean")
    elseif kind === :u
        xs = xrange === nothing ? grid(0.0, max(2ucl, 1.0)) : grid(xrange[1], xrange[2])
        β = Float64[_poiscdf(n * u, floor(n * ucl + 1e-8)) - _poiscdf(n * u, ceil(n * lcl - 1e-8) - 1) for u in xs]
        return (kind = kind, x = xs, beta = β, detection = 1 .- β, xlabel = "Process Mean")
    end
    throw(ArgumentError("OC curves exist for :xbar, :p, :np, :c and :u."))
end

# Pareto -----------------------------------------------------------------------------------

"""
    ParetoResult / pareto_counts(causes; freq, sample_size)

Counts per cause in descending order (ties by first appearance), with Percent, Cum Percent and,
when the constant `sample_size` of the Per Unit Analysis is given, the rate per unit.
"""
Base.@kwdef struct ParetoResult
    causes::Vector{String}
    counts::Vector{Float64}
    percent::Vector{Float64}
    cum_percent::Vector{Float64}
    total::Float64
    sample_size::Float64
    per_unit::Vector{Float64}
end

function pareto_counts(causes::AbstractVector; freq = nothing, sample_size = nothing)
    freq === nothing || length(freq) == length(causes) ||
        throw(ArgumentError("freq must have one entry per cause value."))
    names = String[]; counts = Float64[]; index = Dict{String,Int}()
    for i in eachindex(causes)
        c = causes[i]
        c === missing && continue
        f = freq === nothing ? 1.0 : freq[i]
        (f === missing || !(f isa Real) || !isfinite(f)) && continue
        f >= 0 || throw(ArgumentError("Frequencies must be non-negative."))
        key = string(c)
        j = get(index, key, 0)
        if j == 0
            push!(names, key); push!(counts, 0.0)
            j = length(names); index[key] = j
        end
        counts[j] += Float64(f)
    end
    isempty(names) && throw(ArgumentError("No cause values."))
    order = sortperm(counts; rev = true, alg = Base.Sort.MergeSort)
    names = names[order]; counts = counts[order]
    total = sum(counts)
    pct = total > 0 ? 100 .* counts ./ total : fill(NaN, length(counts))
    ss = sample_size === nothing ? NaN : Float64(sample_size)
    (isnan(ss) || ss > 0) || throw(ArgumentError("sample_size must be positive."))
    per = isnan(ss) ? fill(NaN, length(counts)) : counts ./ ss
    return ParetoResult(causes = names, counts = counts, percent = pct, cum_percent = cumsum(pct), total = total,
                        sample_size = ss, per_unit = per)
end
