# ---------------------------------------------------------------------------
# Profiler support (P3 Profiler / Contour Profiler): predictions with standard
# errors at arbitrary factor settings for Fit Model (Standard Least Squares)
# fits, the desirability functions and the desirability maximization.
#
# Observed in the reference: "Prediction Profiler — the change in predicted
# response as you vary one factor at a time, holding the other factors at
# their current values", Desirability Functions, Maximize Desirability,
# Maximization Options, Set Desirabilities, Save Desirabilities, Response
# Limits (Goal Maximize | Minimize | Match Target | None, Lower, Middle,
# Upper, Importance), Confidence Intervals, Default N Levels, Maximize and
# Remember / Remembered Settings, Contour Profiler (Factor, Current X,
# Contour, Current Y, Lo Limit, Hi Limit, Horizontal Factor, Vertical Factor,
# "Cannot contour, need two or more continuous factors"). Inferred: the
# piecewise-linear desirability through the default values 0.0183 / 0.5 /
# 0.9819 at Lower / Middle / Upper and the coordinate-wise grid maximization.
# ---------------------------------------------------------------------------

"""
    profile_factors(fit) -> Vector{NamedTuple}

The factors a Fit Model fit uses: `name`, `continuous`, the data `low` / `high` and `mean` for
continuous factors, the `levels` for nominal ones.
"""
function profile_factors(fit::FitModelResult; dt::Union{Nothing,DataTable} = nothing)
    d = fit.design
    out = NamedTuple{(:name, :continuous, :low, :high, :mean, :levels),
                     Tuple{Symbol,Bool,Float64,Float64,Float64,Vector{String}}}[]
    for c in d.used
        info = d.infos[c]
        if info.continuous
            if dt !== nothing && has_column(dt, c)
                col = column(dt, c)
                cd = get_property(col, Coding)
                raw = Float64[Float64(col.data[i]) for i in fit.rows if col.data[i] isa Real && isfinite(col.data[i])]
                lo = cd !== nothing ? min(cd.low, isempty(raw) ? cd.low : minimum(raw)) : minimum(raw)
                hi = cd !== nothing ? max(cd.high, isempty(raw) ? cd.high : maximum(raw)) : maximum(raw)
                mn = isempty(raw) ? (lo + hi) / 2 : mean(raw)
                push!(out, (name = c, continuous = true, low = lo, high = hi, mean = mn, levels = String[]))
            else
                v = Float64[Float64(x) for x in d.values[c] if x isa Real && isfinite(x)]
                push!(out, (name = c, continuous = true, low = minimum(v), high = maximum(v), mean = info.mean,
                            levels = String[]))
            end
        else
            push!(out, (name = c, continuous = false, low = NaN, high = NaN, mean = NaN, levels = copy(info.levels)))
        end
    end
    return out
end

"""
    predict_at(fit, settings; dt = nothing, unseen_nominal = :nan) -> (predicted, se)

The prediction and its standard error √(x' Cov x) at one factor setting (`settings` maps every
column the model uses to a value). When `dt` is supplied, continuous factors carrying a `Coding`
property are accepted on their natural scale and coded automatically.
When `unseen_nominal == :zero`, an unseen nominal level (such as a new validation block) is
evaluated at the neutral population-average effect coding (0.0) instead of returning `NaN`.
"""
function predict_at(fit::FitModelResult, settings::AbstractDict;
                    dt::Union{Nothing,DataTable} = nothing,
                    unseen_nominal::Symbol = :nan)
    unseen_nominal in (:nan, :zero) ||
        throw(ArgumentError("unseen_nominal must be :nan or :zero."))
    d = fit.design
    p = length(d.beta)
    x = zeros(p)
    x[1] = 1.0
    for (j, dc) in enumerate(d.columns)
        v = 1.0
        for pc in dc.pieces
            haskey(settings, pc.col) || throw(ArgumentError("No setting for factor $(pc.col)."))
            raw = settings[pc.col]
            info = d.infos[pc.col]
            (raw === missing || (info.continuous && !(raw isa Real && isfinite(raw)))) &&
                return (NaN, NaN)
            val = (info.continuous && dt !== nothing && has_column(dt, pc.col)) ?
                  _coded(column(dt, pc.col), Float64(raw)) : raw
            pv = _piece_value(pc, info, val)
            if isnan(pv) && !info.continuous && unseen_nominal === :zero
                pv = 0.0
            end
            v *= pv
        end
        isnan(v) && return (NaN, NaN)
        x[j + 1] = v
    end
    pred = LinearAlgebra.dot(x, d.beta)
    C = d.cov
    se2 = 0.0
    for a in 1:p, b in 1:p
        (x[a] == 0 || x[b] == 0) && continue
        c = C[a, b]
        isnan(c) && continue
        se2 += x[a] * c * x[b]
    end
    return (pred, sqrt(max(se2, 0.0)))
end

function _default_desirability_points(goal::Symbol)
    if goal === :minimize
        return (0.9819, 0.5, 0.0183)
    elseif goal === :match_target
        return (0.0183, 0.9819, 0.0183)
    else
        return (0.0183, 0.5, 0.9819)
    end
end

@inline function _hermite_cubic(t::Float64, y0::Float64, y1::Float64, m0::Float64, m1::Float64, h::Float64)
    t2 = t * t
    t3 = t2 * t
    return (2.0 * t3 - 3.0 * t2 + 1.0) * y0 +
           (t3 - 2.0 * t2 + t) * h * m0 +
           (-2.0 * t3 + 3.0 * t2) * y1 +
           (t3 - t2) * h * m1
end

"""
    desirability(value, goal; lower, middle = (lower + upper) / 2, upper,
                 low_d = nothing, mid_d = nothing, high_d = nothing,
                 smooth = false) -> Float64

The desirability of a response value under the Response Limits goal (`:maximize`, `:minimize`,
`:match_target`, `:none`). Control point desirabilities `(low_d, mid_d, high_d)` correspond to
`(lower, middle, upper)` directly; omitted values take goal-appropriate defaults
(`0.0183 / 0.5 / 0.9819` for `:maximize`, `0.9819 / 0.5 / 0.0183` for `:minimize`,
`0.0183 / 0.9819 / 0.0183` for `:match_target`). When `smooth = true`, uses monotone cubic
Hermite interpolation with exponential tails for `:maximize`/`:minimize` and a Gaussian bell
curve for `:match_target`.
"""
function desirability(v::Real, goal::Symbol; lower::Real, upper::Real, middle::Real = (lower + upper) / 2,
                      low_d::Union{Nothing,Real} = nothing, mid_d::Union{Nothing,Real} = nothing,
                      high_d::Union{Nothing,Real} = nothing, smooth::Bool = false)
    goal === :none && return 1.0
    goal in (:maximize, :minimize, :match_target) ||
        throw(ArgumentError("goal must be :maximize, :minimize, :match_target or :none."))
    lower < upper || throw(ArgumentError("lower must be below upper."))
    isfinite(v) || return NaN
    def1, def2, def3 = _default_desirability_points(goal)
    d1 = clamp(low_d === nothing ? def1 : Float64(low_d), 0.0, 1.0)
    d2 = clamp(mid_d === nothing ? def2 : Float64(mid_d), 0.0, 1.0)
    d3 = clamp(high_d === nothing ? def3 : Float64(high_d), 0.0, 1.0)
    # Guard against callers passing maximize-ordered (low_d < high_d) defaults for :minimize
    if goal === :minimize && d1 < d3
        d1, d3 = d3, d1
    elseif goal === :maximize && d1 > d3
        d1, d3 = d3, d1
    end
    x1, x2, x3 = Float64(lower), clamp(Float64(middle), Float64(lower), Float64(upper)), Float64(upper)
    fv = Float64(v)
    if smooth
        if goal === :match_target
            peak = max(d2, 1e-12)
            if fv <= x2
                span = max(x2 - x1, 1e-12)
                t = (x2 - fv) / span
                base = clamp(max(d1, 1e-12) / peak, 1e-12, 1.0)
                return clamp(peak * (base^(t * t)), 0.0, 1.0)
            else
                span = max(x3 - x2, 1e-12)
                t = (fv - x2) / span
                base = clamp(max(d3, 1e-12) / peak, 1e-12, 1.0)
                return clamp(peak * (base^(t * t)), 0.0, 1.0)
            end
        else
            h1 = max(x2 - x1, 1e-12)
            h2 = max(x3 - x2, 1e-12)
            s1 = (d2 - d1) / h1
            s2 = (d3 - d2) / h2
            m2 = (s1 * s2 > 0.0) ? (2.0 * s1 * s2 / (s1 + s2)) : 0.0
            if fv <= x1
                if goal === :maximize
                    rate = max(s1, 0.0) / max(d1, 1e-6)
                    return clamp(d1 * exp(clamp(rate * (fv - x1), -40.0, 0.0)), 0.0, 1.0)
                else
                    rate = max(-s1, 0.0) / max(1.0 - d1, 1e-6)
                    return clamp(1.0 - (1.0 - d1) * exp(clamp(rate * (fv - x1), -40.0, 0.0)), 0.0, 1.0)
                end
            elseif fv >= x3
                if goal === :maximize
                    rate = max(s2, 0.0) / max(1.0 - d3, 1e-6)
                    return clamp(1.0 - (1.0 - d3) * exp(clamp(-rate * (fv - x3), -40.0, 0.0)), 0.0, 1.0)
                else
                    rate = max(-s2, 0.0) / max(d3, 1e-6)
                    return clamp(d3 * exp(clamp(-rate * (fv - x3), -40.0, 0.0)), 0.0, 1.0)
                end
            elseif fv <= x2
                return clamp(_hermite_cubic((fv - x1) / h1, d1, d2, s1, m2, h1), 0.0, 1.0)
            else
                return clamp(_hermite_cubic((fv - x2) / h2, d2, d3, m2, s2, h2), 0.0, 1.0)
            end
        end
    end
    fv <= x1 && return d1
    fv >= x3 && return d3
    if fv <= x2
        return x2 > x1 ? d1 + (d2 - d1) * (fv - x1) / (x2 - x1) : d2
    end
    return x3 > x2 ? d2 + (d3 - d2) * (fv - x2) / (x3 - x2) : d3
end

"""
    overall_desirability(ds, importances = ones) -> Float64

The geometric mean of the response desirabilities weighted by their importances.
"""
function overall_desirability(ds::AbstractVector, importances::AbstractVector = ones(length(ds)))
    length(ds) == length(importances) || throw(ArgumentError("One importance per desirability."))
    keep = Int[i for i in eachindex(ds) if isfinite(ds[i]) && importances[i] > 0]
    isempty(keep) && return NaN
    w = sum(importances[keep])
    return exp(sum(importances[i] * log(max(ds[i], 1e-300)) for i in keep) / w)
end

"""
    response_limits(goal; lower, upper, middle = (lower + upper) / 2, importance = 1)

One response's limits for the desirability functions (the Response Limits property).
"""
function response_limits(goal::Symbol; lower::Real, upper::Real, middle::Real = (lower + upper) / 2,
                         importance::Real = 1,
                         low_d::Union{Nothing,Real} = nothing,
                         mid_d::Union{Nothing,Real} = nothing,
                         high_d::Union{Nothing,Real} = nothing)
    def1, def2, def3 = _default_desirability_points(goal)
    return (goal = goal, lower = Float64(lower), middle = Float64(middle), upper = Float64(upper),
            importance = Float64(importance),
            low_d = low_d === nothing ? def1 : Float64(low_d),
            mid_d = mid_d === nothing ? def2 : Float64(mid_d),
            high_d = high_d === nothing ? def3 : Float64(high_d))
end

_lim_d(lim, key::Symbol) = hasproperty(lim, key) ? getproperty(lim, key) : nothing

function _profile_union(fits; dt::Union{Nothing,DataTable} = nothing)
    out = NamedTuple{(:name, :continuous, :low, :high, :mean, :levels),
                     Tuple{Symbol,Bool,Float64,Float64,Float64,Vector{String}}}[]
    for fit in fits, f in profile_factors(fit; dt = dt)
        idx = findfirst(g -> g.name == f.name, out)
        if idx === nothing
            push!(out, f)
        elseif !f.continuous && !out[idx].continuous
            common = String[l for l in out[idx].levels if l in f.levels]
            if !isempty(common)
                g = out[idx]
                out[idx] = (name = g.name, continuous = false, low = NaN, high = NaN, mean = NaN, levels = common)
            end
        end
    end
    return out
end

"""
    maximize_desirability(fits, limits; start = nothing, levels = 11, sweeps = 20,
                          dt = nothing, bounds = nothing, locked = Set{Symbol}(),
                          linear_constraints = (), equal_groups = (),
                          equality_constraints = (),
                          trips = 1, max_iter = 250, tol = 1e-5)

Maximize overall desirability across `fits`. Supports optional natural-scale `dt`,
custom per-factor `bounds`, `locked` factors, `linear_constraints` (`(coeffs::Dict{Symbol,Float64}, rhs::Float64)`
representing `∑ a_i x_i <= rhs`), `equal_groups` (collections of factor symbols forced to share one
identical value, e.g. `[[:T1, :T2, :T3], [:DO1, :DO2, :DO3]]` for static vs phase-dependent
optimization on the same model), `equality_constraints` (`(coeffs, rhs)` for `∑ a_i x_i == rhs`),
and multi-start `Optim.NelderMead()` refinement when `trips > 1` or constraints are active.
"""
function maximize_desirability(fits::AbstractVector{FitModelResult}, limits::AbstractVector;
                               start::Union{Nothing,AbstractDict} = nothing, levels::Integer = 11,
                               sweeps::Integer = 20, dt::Union{Nothing,DataTable} = nothing,
                               bounds::Union{Nothing,AbstractDict} = nothing,
                               locked::AbstractSet{Symbol} = Set{Symbol}(),
                               linear_constraints = (),
                               equal_groups = (),
                               equality_constraints = (),
                               trips::Integer = 1, max_iter::Integer = 250, tol::Real = 1e-5)
    length(fits) == length(limits) || throw(ArgumentError("One response limit per fit."))
    factors = _profile_union(fits; dt = dt)
    factor_by_name = Dict(f.name => f for f in factors)
    lo_map = Dict{Symbol,Float64}()
    hi_map = Dict{Symbol,Float64}()
    for f in factors
        f.continuous || continue
        if bounds !== nothing && haskey(bounds, f.name)
            b = bounds[f.name]
            lo_map[f.name] = Float64(b[1]); hi_map[f.name] = Float64(b[2])
        else
            lo_map[f.name] = f.low; hi_map[f.name] = f.high
        end
    end

    # Parse equal_groups + auto-promote simple pairwise equalities (a*x_i - a*x_j == 0)
    raw_groups = Vector{Symbol}[]
    for grp in equal_groups
        syms = unique(Symbol[Symbol(x) for x in grp])
        length(syms) >= 2 || continue
        for s in syms
            haskey(factor_by_name, s) || throw(ArgumentError("Unknown factor :$s in equal_groups."))
        end
        push!(raw_groups, syms)
    end
    gen_eq_cons = Tuple{Dict{Symbol,Float64},Float64}[]
    for con in equality_constraints
        coeffs = Dict{Symbol,Float64}(Symbol(k) => Float64(v) for (k, v) in con[1] if Float64(v) != 0.0)
        rhs = Float64(con[2])
        isempty(coeffs) && continue
        ks = collect(keys(coeffs))
        if length(ks) == 2 && abs(rhs) <= 1e-12 &&
           abs(coeffs[ks[1]] + coeffs[ks[2]]) <= 1e-12 * max(abs(coeffs[ks[1]]), 1.0) &&
           haskey(factor_by_name, ks[1]) && haskey(factor_by_name, ks[2]) &&
           factor_by_name[ks[1]].continuous && factor_by_name[ks[2]].continuous
            push!(raw_groups, [ks[1], ks[2]])
        else
            push!(gen_eq_cons, (coeffs, rhs))
        end
    end

    # Merge overlapping equality groups (connected components)
    parent_map = Dict{Symbol,Symbol}(f.name => f.name for f in factors)
    function uf_find(x::Symbol)
        while parent_map[x] != x
            parent_map[x] = parent_map[parent_map[x]]
            x = parent_map[x]
        end
        return x
    end
    function uf_union!(a::Symbol, b::Symbol)
        ra, rb = uf_find(a), uf_find(b)
        ra == rb || (parent_map[rb] = ra)
    end
    for grp in raw_groups
        for k in 2:length(grp)
            uf_union!(grp[1], grp[k])
        end
    end
    grouped_members = Dict{Symbol,Vector{Symbol}}()
    for f in factors
        r = uf_find(f.name)
        push!(get!(grouped_members, r, Symbol[]), f.name)
    end
    merged_groups = Vector{Symbol}[v for v in values(grouped_members) if length(v) >= 2]
    for grp in merged_groups
        c0 = factor_by_name[grp[1]].continuous
        all(s -> factor_by_name[s].continuous == c0, grp) ||
            throw(ArgumentError("Equality group $(grp) cannot mix continuous and categorical factors."))
    end

    # Build decision groups (one per equality class, preserving factor order)
    seen_roots = Set{Symbol}()
    cont_groups = NamedTuple{(:members, :low, :high, :locked),Tuple{Vector{Symbol},Float64,Float64,Bool}}[]
    nom_groups = NamedTuple{(:members, :levels, :locked),Tuple{Vector{Symbol},Vector{String},Bool}}[]
    for f in factors
        r = uf_find(f.name)
        r in seen_roots && continue
        push!(seen_roots, r)
        members = grouped_members[r]
        is_locked = any(m -> m in locked, members)
        if f.continuous
            glo = maximum(lo_map[m] for m in members)
            ghi = minimum(hi_map[m] for m in members)
            glo <= ghi + 1e-12 || throw(ArgumentError("Equality group $(members) has empty bound intersection [$glo, $ghi]."))
            ghi < glo && (ghi = glo)
            push!(cont_groups, (members = members, low = glo, high = ghi, locked = is_locked))
        else
            common_lvls = copy(factor_by_name[members[1]].levels)
            for m in members[2:end]
                common_lvls = String[lv for lv in common_lvls if lv in factor_by_name[m].levels]
            end
            isempty(common_lvls) && throw(ArgumentError("Categorical equality group $(members) has no shared levels."))
            push!(nom_groups, (members = members, levels = common_lvls, locked = is_locked))
        end
    end

    function feasible(settings)
        for con in linear_constraints
            coeffs, rhs = con[1], Float64(con[2])
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            lhs <= rhs + 1e-9 || return false
        end
        for (coeffs, rhs) in gen_eq_cons
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            abs(lhs - rhs) <= 1e-4 || return false
        end
        for grp in merged_groups
            if factor_by_name[grp[1]].continuous
                v0 = Float64(settings[grp[1]])
                for m in grp[2:end]
                    abs(Float64(settings[m]) - v0) <= 1e-7 || return false
                end
            else
                v0 = string(settings[grp[1]])
                for m in grp[2:end]
                    string(settings[m]) == v0 || return false
                end
            end
        end
        return true
    end
    function constraint_penalty(settings)
        pen = 0.0
        for con in linear_constraints
            coeffs, rhs = con[1], Float64(con[2])
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            lhs > rhs && (pen += (lhs - rhs)^2)
        end
        for (coeffs, rhs) in gen_eq_cons
            lhs = 0.0
            for (k, a) in coeffs
                v = get(settings, k, 0.0)
                v isa Real && (lhs += Float64(a) * Float64(v))
            end
            diff = lhs - rhs
            abs(diff) > 1e-9 && (pen += diff * diff)
        end
        return pen
    end
    function objective(settings)
        ds = Float64[]
        for (fit, lim) in zip(fits, limits)
            pred, _ = predict_at(fit, settings; dt = dt)
            dval = desirability(pred, lim.goal; lower = lim.lower, middle = lim.middle, upper = lim.upper,
                                low_d = _lim_d(lim, :low_d),
                                mid_d = _lim_d(lim, :mid_d),
                                high_d = _lim_d(lim, :high_d))
            (!isfinite(dval) && lim.importance > 0) && return -1e6
            push!(ds, dval)
        end
        val = overall_desirability(ds, Float64[lim.importance for lim in limits])
        pen = constraint_penalty(settings)
        return pen > 0 ? (isfinite(val) ? val - 10.0 * (1.0 + pen) : -1e6) : val
    end
    base = Dict{Symbol,Any}()
    for g in cont_groups
        # If any member is locked, prefer its start value; else average available starts or means
        locked_ms = [m for m in g.members if m in locked]
        v = if !isempty(locked_ms) && start !== nothing && haskey(start, locked_ms[1])
            Float64(start[locked_ms[1]])
        elseif start !== nothing
            svs = Float64[Float64(start[m]) for m in g.members if haskey(start, m)]
            isempty(svs) ? mean(factor_by_name[m].mean for m in g.members) : mean(svs)
        else
            mean(factor_by_name[m].mean for m in g.members)
        end
        vc = clamp(v, g.low, g.high)
        for m in g.members
            base[m] = vc
        end
    end
    for g in nom_groups
        locked_ms = [m for m in g.members if m in locked]
        v = if !isempty(locked_ms) && start !== nothing && haskey(start, locked_ms[1])
            string(start[locked_ms[1]])
        elseif start !== nothing && haskey(start, g.members[1])
            string(start[g.members[1]])
        else
            g.levels[1]
        end
        vc = v in g.levels ? v : g.levels[1]
        for m in g.members
            base[m] = vc
        end
    end
    free_cont_groups = [g for g in cont_groups if !g.locked && g.high > g.low]
    free_nom_groups = [g for g in nom_groups if !g.locked]

    best_cur = copy(base)
    best = objective(best_cur)
    rng = Random.MersenneTwister(20261212)
    n_trips = max(1, Int(trips))
    has_constraints = !isempty(linear_constraints) || !isempty(gen_eq_cons) || !isempty(merged_groups)

    for trip in 1:n_trips
        cur = copy(base)
        if trip > 1
            for g in free_cont_groups
                val = g.low + rand(rng) * (g.high - g.low)
                for m in g.members; cur[m] = val; end
            end
            for g in free_nom_groups
                lv = g.levels[rand(rng, 1:length(g.levels))]
                for m in g.members; cur[m] = lv; end
            end
        end
        cur_val = objective(cur)
        # Coordinate sweeps over decision groups (handles nominal & quick coarse continuous search)
        for _ in 1:sweeps
            improved = false
            for g in free_cont_groups
                pts = collect(range(g.low, g.high; length = Int(levels)))
                for val in pts
                    trial = copy(cur)
                    for m in g.members; trial[m] = val; end
                    v = objective(trial)
                    if isfinite(v) && (!isfinite(cur_val) || v > cur_val + 1e-12)
                        cur_val = v; cur = trial; improved = true
                    end
                end
            end
            for g in free_nom_groups
                for lv in g.levels
                    trial = copy(cur)
                    for m in g.members; trial[m] = lv; end
                    v = objective(trial)
                    if isfinite(v) && (!isfinite(cur_val) || v > cur_val + 1e-12)
                        cur_val = v; cur = trial; improved = true
                    end
                end
            end
            improved || break
        end
        # Continuous refinement via Optim.NelderMead() when multi-start or constraints active
        if !isempty(free_cont_groups) && (n_trips > 1 || has_constraints)
            x0 = Float64[(cur[g.members[1]] - g.low) / (g.high - g.low) for g in free_cont_groups]
            function neg_obj(u)
                trial = copy(cur)
                box_pen = 0.0
                for (k, g) in enumerate(free_cont_groups)
                    uk = clamp(u[k], 0.0, 1.0)
                    box_pen += (u[k] - uk)^2
                    val = g.low + uk * (g.high - g.low)
                    for m in g.members; trial[m] = val; end
                end
                v = objective(trial)
                return -(isfinite(v) ? v : -1e6) + 100.0 * box_pen
            end
            res_opt = Optim.optimize(neg_obj, x0, Optim.NelderMead(),
                                     Optim.Options(iterations = Int(max_iter), f_abstol = Float64(tol)))
            u_best = Optim.minimizer(res_opt)
            trial = copy(cur)
            for (k, g) in enumerate(free_cont_groups)
                uk = clamp(u_best[k], 0.0, 1.0)
                val = g.low + uk * (g.high - g.low)
                for m in g.members; trial[m] = val; end
            end
            v_opt = objective(trial)
            if isfinite(v_opt) && (!isfinite(cur_val) || v_opt > cur_val)
                cur = trial; cur_val = v_opt
            end
        end
        if isfinite(cur_val) && (!isfinite(best) || cur_val > best)
            best = cur_val; best_cur = cur
        end
    end

    preds = Float64[predict_at(fit, best_cur; dt = dt)[1] for fit in fits]
    ds = Float64[desirability(preds[i], limits[i].goal; lower = limits[i].lower, middle = limits[i].middle,
                              upper = limits[i].upper,
                              low_d = _lim_d(limits[i], :low_d),
                              mid_d = _lim_d(limits[i], :mid_d),
                              high_d = _lim_d(limits[i], :high_d)) for i in eachindex(fits)]
    overall = overall_desirability(ds, Float64[lim.importance for lim in limits])
    return (settings = best_cur, predicted = preds, desirabilities = ds, overall = overall,
            feasible = feasible(best_cur), equal_groups = merged_groups)
end

profile_factors(fits::AbstractVector{<:FitModelResult}; dt::Union{Nothing,DataTable} = nothing) =
    _profile_union(fits; dt = dt)

const _GL8_NODES = (-0.9602898564975363, -0.7966664774136267, -0.5255324099163290, -0.1834346424956498,
                     0.1834346424956498,  0.5255324099163290,  0.7966664774136267,  0.9602898564975363)
const _GL8_WEIGHTS = (0.05061426814518815, 0.11119051722668725, 0.15685332293894365, 0.1813418916891810,
                      0.1813418916891810,  0.15685332293894365, 0.11119051722668725, 0.05061426814518815)
const _HALTON_PRIMES = (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71,
                        73, 79, 83, 89, 97, 101, 103, 107, 109, 113, 127, 131, 137, 139, 149, 151)

@inline function _halton_u(n::Int, base::Int)::Float64
    f = 1.0
    r = 0.0
    k = n
    while k > 0
        f /= base
        r += f * (k % base)
        k ÷= base
    end
    return r
end

function _halton_base(j::Int)::Int
    j <= length(_HALTON_PRIMES) && return _HALTON_PRIMES[j]
    # Generate subsequent primes deterministically for very high-dimensional models
    cand = _HALTON_PRIMES[end] + 2
    count = length(_HALTON_PRIMES)
    while true
        is_p = true
        lim = isqrt(cand)
        d = 3
        while d <= lim
            if cand % d == 0
                is_p = false
                break
            end
            d += 2
        end
        if is_p
            count += 1
            count == j && return cand
        end
        cand += 2
    end
end

"""
    variable_importance(fits; dt = nothing, n_samples = 2048, seed = 20261216)

Assess Variable Importance under Independent Uniform Inputs (Gauss-Legendre + Halton QMC
Sobol Main Effect `Var(E[Y|X_j])/Var(Y)` and Total Effect `E[Var(Y|X_{-j})]/Var(Y)`)
for one or more SLS fits. Returns `(factors, responses, overall_main, overall_total, main, total)`.
"""
function variable_importance(fits::AbstractVector{<:FitModelResult};
                             dt::Union{Nothing,DataTable} = nothing,
                             n_samples::Integer = 2048,
                             seed::Integer = 20261216)
    factors = _profile_union(fits; dt = dt)
    d = length(factors)
    m = length(fits)
    M_tot = max(512, Int(n_samples))
    M_q = clamp(M_tot ÷ 8, 128, 384)
    main_mat = zeros(Float64, m, d)
    total_mat = zeros(Float64, m, d)
    if d == 0 || m == 0
        return (factors = Symbol[f.name for f in factors],
                responses = Symbol[fit.response for fit in fits],
                overall_main = Float64[], overall_total = Float64[],
                main = main_mat, total = total_mat)
    end
    bases = Int[_halton_base(j) for j in 1:d]
    # Draw Halton QMC samples in column-major layout (M_tot × d)
    pts_tot = Matrix{Any}(undef, M_tot, d)
    for j in 1:d
        f = factors[j]
        b = bases[j]
        if f.continuous
            lo = f.low
            span = f.high - lo
            for i in 1:M_tot
                pts_tot[i, j] = lo + _halton_u(i, b) * span
            end
        else
            nl = length(f.levels)
            for i in 1:M_tot
                idx = clamp(floor(Int, _halton_u(i, b) * nl) + 1, 1, nl)
                pts_tot[i, j] = f.levels[idx]
            end
        end
    end
    fnames = Symbol[f.name for f in factors]
    sdict = Dict{Symbol,Any}()
    f_tot = Vector{Float64}(undef, M_tot)
    for (r, fit) in enumerate(fits)
        used = Set(fit.design.used)
        n_fin = 0
        sum_y = 0.0
        for i in 1:M_tot
            for j in 1:d; sdict[fnames[j]] = pts_tot[i, j]; end
            v = predict_at(fit, sdict; dt = dt)[1]
            f_tot[i] = v
            if isfinite(v)
                sum_y += v
                n_fin += 1
            end
        end
        n_fin >= 2 || continue
        mu = sum_y / n_fin
        V = 0.0
        for i in 1:M_tot
            v = f_tot[i]
            isfinite(v) && (V += (v - mu)^2)
        end
        V /= n_fin
        (isfinite(V) && V > 1e-18) || continue

        for j in 1:d
            fnames[j] in used || continue
            f = factors[j]
            if f.continuous
                mid = 0.5 * (f.low + f.high)
                half = 0.5 * (f.high - f.low)
                nodes = Any[mid + half * u for u in _GL8_NODES]
                weights = Float64[w for w in _GL8_WEIGHTS]
            else
                nl = length(f.levels)
                nodes = Any[lv for lv in f.levels]
                weights = fill(1.0 / nl, nl)
            end
            nq = length(nodes)
            cond_sums = zeros(Float64, nq)
            cond_cnts = zeros(Int, nq)
            ys_q = Vector{Float64}(undef, nq)
            v_tot_sum = 0.0
            v_tot_cnt = 0
            for i in 1:M_q
                for k in 1:d
                    k == j || (sdict[fnames[k]] = pts_tot[i, k])
                end
                all_ok = true
                ym = 0.0
                for q in 1:nq
                    sdict[fnames[j]] = nodes[q]
                    v = predict_at(fit, sdict; dt = dt)[1]
                    ys_q[q] = v
                    if isfinite(v)
                        cond_sums[q] += v
                        cond_cnts[q] += 1
                        ym += weights[q] * v
                    else
                        all_ok = false
                    end
                end
                if all_ok
                    vv = 0.0
                    for q in 1:nq
                        dv = ys_q[q] - ym
                        vv += weights[q] * dv * dv
                    end
                    v_tot_sum += vv
                    v_tot_cnt += 1
                end
            end
            cm_bar = 0.0
            w_ok = 0.0
            for q in 1:nq
                if cond_cnts[q] > 0
                    cm_bar += weights[q] * (cond_sums[q] / cond_cnts[q])
                    w_ok += weights[q]
                end
            end
            v_main = 0.0
            if w_ok > 0.0
                cm_bar /= w_ok
                for q in 1:nq
                    if cond_cnts[q] > 0
                        dm = (cond_sums[q] / cond_cnts[q]) - cm_bar
                        v_main += (weights[q] / w_ok) * dm * dm
                    end
                end
            end
            v_tot = v_tot_cnt > 0 ? (v_tot_sum / v_tot_cnt) : 0.0
            s_tot = clamp(v_tot / V, 0.0, 1.0)
            s_main = clamp(v_main / V, 0.0, s_tot)
            main_mat[r, j] = s_main
            total_mat[r, j] = s_tot
        end
    end
    overall_main = Float64[mean(view(main_mat, :, j)) for j in 1:d]
    overall_total = Float64[mean(view(total_mat, :, j)) for j in 1:d]
    return (factors = fnames,
            responses = Symbol[fit.response for fit in fits],
            overall_main = overall_main,
            overall_total = overall_total,
            main = main_mat,
            total = total_mat)
end

# ---------------------------------------------------------------------------
# Independent Validation Set Comparison (Actual vs Predicted, 95% CI / PI, Residuals)
# ---------------------------------------------------------------------------

function _default_validation_rows(dt::DataTable, used_rows::AbstractVector{Int})
    used_set = Set(used_rows)
    excl = dt.row_states.excluded
    # 1. Prefer rows explicitly labeled "Validation" in a Block / Type / Validation column
    for col in dt.columns
        cname = lowercase(strip(col.name))
        cname in ("type", "block", "validation") || continue
        matched_excl = Int[]
        matched_any = Int[]
        for r in 1:n_rows(dt)
            r in used_set && continue
            v = col.data[r]
            v === missing && continue
            if lowercase(strip(string(v))) == "validation"
                push!(matched_any, r)
                excl[r] && push!(matched_excl, r)
            end
        end
        !isempty(matched_excl) && return matched_excl
        !isempty(matched_any) && return matched_any
    end
    # 2. Fallback: all excluded rows not used in the model fit
    return Int[r for r in 1:n_rows(dt) if excl[r] && !(r in used_set)]
end

"""
    validate_fit(fit, dt; rows = nothing, level = fit.level,
                 unseen_nominal = :zero, nominal_overrides = Dict())

Evaluate an SLS `FitModelResult` against independent validation runs in `dt`.
Computes for each validation row: actual observed response, model prediction,
residual (`actual - predicted`), mean standard error, individual prediction standard error
`√(MSE + SE_mean²)`, two-sided `level` Confidence Interval (Mean CI), and
`level` Prediction Interval (Indiv PI), together with aggregate RMSEP, MAE, Mean Bias,
and CI / PI coverage rates.
"""
function validate_fit(fit::FitModelResult, dt::DataTable;
                      rows::Union{Nothing,AbstractVector{<:Integer}} = nothing,
                      level::Real = fit.level,
                      unseen_nominal::Symbol = :zero,
                      nominal_overrides::AbstractDict = Dict{Symbol,Any}())
    lvl = _check_level(level)
    nr = n_rows(dt)
    row_idxs = rows === nothing ? _default_validation_rows(dt, fit.rows) : Int[Int(r) for r in rows]
    for r in row_idxs
        (1 <= r <= nr) || throw(ArgumentError("Validation row index $r out of range 1:$nr."))
    end
    overrides = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in nominal_overrides)
    ycol = column(dt, fit.response)
    q = fit.df_error > 0 ? Distributions.quantile(Distributions.TDist(fit.df_error), 1 - (1 - lvl) / 2) : NaN

    entries = NamedTuple[]
    resids = Float64[]
    ci_hits = 0
    pi_hits = 0
    for r in row_idxs
        settings = Dict{Symbol,Any}()
        for c in fit.design.used
            settings[c] = haskey(overrides, c) ? overrides[c] : column(dt, c).data[r]
        end
        pred, se_mean = predict_at(fit, settings; dt = dt, unseen_nominal = unseen_nominal)
        se_pred = (isfinite(fit.ms_error) && isfinite(se_mean)) ? sqrt(max(fit.ms_error, 0.0) + se_mean^2) : NaN
        ci_lo = (isfinite(pred) && isfinite(q) && isfinite(se_mean)) ? pred - q * se_mean : NaN
        ci_hi = (isfinite(pred) && isfinite(q) && isfinite(se_mean)) ? pred + q * se_mean : NaN
        pi_lo = (isfinite(pred) && isfinite(q) && isfinite(se_pred)) ? pred - q * se_pred : NaN
        pi_hi = (isfinite(pred) && isfinite(q) && isfinite(se_pred)) ? pred + q * se_pred : NaN
        raw_y = ycol.data[r]
        act = (raw_y isa Real && isfinite(raw_y)) ? Float64(raw_y) : NaN
        res = (isfinite(act) && isfinite(pred)) ? act - pred : NaN
        in_ci = isfinite(act) && isfinite(ci_lo) && isfinite(ci_hi) && (ci_lo <= act <= ci_hi)
        in_pi = isfinite(act) && isfinite(pi_lo) && isfinite(pi_hi) && (pi_lo <= act <= pi_hi)
        if isfinite(res)
            push!(resids, res)
            in_ci && (ci_hits += 1)
            in_pi && (pi_hits += 1)
        end
        push!(entries, (row = r, actual = act, predicted = pred, residual = res,
                        se_mean = se_mean, se_pred = se_pred,
                        ci_low = ci_lo, ci_high = ci_hi,
                        pi_low = pi_lo, pi_high = pi_hi,
                        in_ci = in_ci, in_pi = in_pi))
    end
    nv = length(resids)
    rmsep = nv > 0 ? sqrt(mean(r -> r * r, resids)) : NaN
    mae = nv > 0 ? mean(abs, resids) : NaN
    bias = nv > 0 ? mean(resids) : NaN
    ci_cov = nv > 0 ? ci_hits / nv : NaN
    pi_cov = nv > 0 ? pi_hits / nv : NaN
    return (response = fit.response, level = lvl, rows = row_idxs, entries = entries,
            n = nv, rmsep = rmsep, mae = mae, bias = bias,
            ci_coverage = ci_cov, pi_coverage = pi_cov)
end

"""
    predict_difference(fit, settings_a, settings_b; dt = nothing,
                       n_a = 1, n_b = 1, level = fit.level, unseen_nominal = :zero)

Predict the block-invariant mean difference `Δ = ŷ(settings_a) - ŷ(settings_b)`
together with its two-sided `level` Confidence Interval (`SE_mean = √((x_a - x_b)' Cov (x_a - x_b))`)
and `level` Prediction Interval for the difference of two independent validation group means
of sizes `n_a` and `n_b` (`SE_PI = √(MSE * (1/n_a + 1/n_b) + SE_mean²)`).
Any fixed block effect shared between `settings_a` and `settings_b` cancels identically.
"""
function predict_difference(fit::FitModelResult, settings_a::AbstractDict, settings_b::AbstractDict;
                            dt::Union{Nothing,DataTable} = nothing,
                            n_a::Integer = 1, n_b::Integer = 1,
                            level::Real = fit.level,
                            unseen_nominal::Symbol = :zero)
    lvl = _check_level(level)
    (n_a >= 1 && n_b >= 1) || throw(ArgumentError("n_a and n_b must be >= 1."))
    unseen_nominal in (:nan, :zero) || throw(ArgumentError("unseen_nominal must be :nan or :zero."))
    d = fit.design
    p = length(d.beta)
    function _xvec(settings)
        x = zeros(p)
        x[1] = 1.0
        for (j, dc) in enumerate(d.columns)
            v = 1.0
            for pc in dc.pieces
                haskey(settings, pc.col) || throw(ArgumentError("No setting for factor $(pc.col)."))
                raw = settings[pc.col]
                info = d.infos[pc.col]
                (raw === missing || (info.continuous && !(raw isa Real && isfinite(raw)))) && return fill(NaN, p)
                val = (info.continuous && dt !== nothing && has_column(dt, pc.col)) ?
                      _coded(column(dt, pc.col), Float64(raw)) : raw
                pv = _piece_value(pc, info, val)
                if isnan(pv) && !info.continuous && unseen_nominal === :zero
                    pv = 0.0
                end
                v *= pv
            end
            isnan(v) && return fill(NaN, p)
            x[j + 1] = v
        end
        return x
    end
    xa = _xvec(settings_a)
    xb = _xvec(settings_b)
    if any(isnan, xa) || any(isnan, xb)
        return (delta = NaN, se_mean = NaN, se_pred = NaN,
                ci_half = NaN, pi_half = NaN,
                ci_low = NaN, ci_high = NaN, pi_low = NaN, pi_high = NaN, level = lvl)
    end
    dx = xa .- xb
    delta = LinearAlgebra.dot(dx, d.beta)
    C = d.cov
    var_mean = 0.0
    for a in 1:p, b in 1:p
        (dx[a] == 0 || dx[b] == 0) && continue
        c = C[a, b]
        isnan(c) && continue
        var_mean += dx[a] * c * dx[b]
    end
    se_mean = sqrt(max(var_mean, 0.0))
    se_pred = isfinite(fit.ms_error) ? sqrt(max(fit.ms_error, 0.0) * (1.0 / n_a + 1.0 / n_b) + max(var_mean, 0.0)) : NaN
    q = fit.df_error > 0 ? Distributions.quantile(Distributions.TDist(fit.df_error), 1 - (1 - lvl) / 2) : NaN
    ci_half = (isfinite(q) && isfinite(se_mean)) ? q * se_mean : NaN
    pi_half = (isfinite(q) && isfinite(se_pred)) ? q * se_pred : NaN
    return (delta = delta, se_mean = se_mean, se_pred = se_pred,
            ci_half = ci_half, pi_half = pi_half,
            ci_low = delta - ci_half, ci_high = delta + ci_half,
            pi_low = delta - pi_half, pi_high = delta + pi_half,
            level = lvl)
end

"""
    validate_fits(fits, dt; rows = nothing, level = nothing,
                  unseen_nominal = :zero, nominal_overrides = Dict())

Run `validate_fit` across a vector of SLS `FitModelResult`s on the same validation rows.
"""
function validate_fits(fits::AbstractVector{<:FitModelResult}, dt::DataTable;
                       rows::Union{Nothing,AbstractVector{<:Integer}} = nothing,
                       level::Union{Nothing,Real} = nothing,
                       unseen_nominal::Symbol = :zero,
                       nominal_overrides::AbstractDict = Dict{Symbol,Any}())
    isempty(fits) && throw(ArgumentError("validate_fits requires at least one FitModelResult."))
    row_idxs = rows === nothing ? _default_validation_rows(dt, fits[1].rows) : Int[Int(r) for r in rows]
    results = [validate_fit(fit, dt; rows = row_idxs,
                            level = level === nothing ? fit.level : level,
                            unseen_nominal = unseen_nominal,
                            nominal_overrides = nominal_overrides) for fit in fits]
    return (rows = row_idxs, results = results)
end
