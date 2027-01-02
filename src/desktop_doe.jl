# Typed Custom Design requests. Preview state is independent of the active table.
const _DESKTOP_DESIGN = Ref{Any}(nothing)
const _DESKTOP_DESIGN_ID = Ref(0)

function _doe_number(d, key; default = nothing, optional = false)
    v = get(d, key, default)
    if optional && (v === nothing || v isa AbstractString && strip(v) in ("", "."))
        return NaN
    end
    v isa AbstractString && (v = tryparse(Float64, strip(v)))
    v isa Real && !(v isa Bool) && isfinite(v) || throw(ArgumentError("$key must be a finite number."))
    return Float64(v)
end

function _spec_factors_for_runs(factors::Vector{QFStats.DOEFactor}, runs::Int)
    return QFStats.DOEFactor[f.kind === :blocking ?
        QFStats.DOEFactor(name = f.name, kind = :blocking, block_size = f.block_size,
                          levels = string.(1:max(1, cld(runs, f.block_size)))) : f for f in factors]
end

function _count_parameters(factors::Vector{QFStats.DOEFactor}, terms::Vector{QFStats.ModelTerm}, runs::Int)
    facs = _spec_factors_for_runs(factors, runs)
    return sum(length(QFStats._term_names(t, facs)) for t in terms; init = 0)
end

function _desktop_design_spec(request)
    rawf = get(request, "factors", nothing)
    rawf isa AbstractVector && 1 <= length(rawf) <= 30 || throw(ArgumentError("Specify 1–30 factors."))
    factors = QFStats.DOEFactor[]
    for raw in rawf
        raw isa AbstractDict || throw(ArgumentError("Each factor must be an object."))
        name = _desktop_string(raw, "name")
        kind = _desktop_string(raw, "kind")
        _desktop_string(raw, "changes"; default = "easy") == "easy" ||
            throw(ArgumentError("Hard-to-change factors require a split-plot engine and are not supported yet."))
        if kind == "continuous"
            lo = _doe_number(raw, "low"); hi = _doe_number(raw, "high")
            lo < hi || throw(ArgumentError("$name: low must be less than high."))
            push!(factors, QFStats.continuous_factor(name, lo, hi))
        elseif kind == "mixture"
            lo = _doe_number(raw, "low"; default = 0.0); hi = _doe_number(raw, "high"; default = 1.0)
            0.0 <= lo < hi <= 1.0 + 1e-9 || throw(ArgumentError("$name: mixture bounds must satisfy 0 ≤ low < high ≤ 1."))
            push!(factors, QFStats.mixture_factor(name, lo, hi))
        elseif kind == "blocking"
            bs_raw = get(raw, "block_size", nothing)
            if bs_raw === nothing || (bs_raw isa AbstractString && isempty(strip(bs_raw)))
                bs_raw = get(raw, "low", nothing)
            end
            if bs_raw === nothing || (bs_raw isa AbstractString && isempty(strip(bs_raw)))
                lv_raw = get(raw, "levels", Any[])
                bs_raw = (lv_raw isa AbstractVector && !isempty(lv_raw)) ? lv_raw[1] : 4
            end
            bs_num = _doe_number(Dict("runs per block" => bs_raw), "runs per block")
            (isinteger(bs_num) && 1 <= bs_num <= 2000) || throw(ArgumentError("$name: runs per block must be an integer between 1 and 2000."))
            push!(factors, QFStats.blocking_factor(name, Int(bs_num)))
        elseif kind == "constant"
            val_raw = get(raw, "low", nothing)
            if val_raw === nothing || (val_raw isa AbstractString && isempty(strip(val_raw)))
                lv_raw = get(raw, "levels", Any[])
                val_raw = (lv_raw isa AbstractVector && !isempty(lv_raw)) ? lv_raw[1] : "0"
            end
            parsed = val_raw isa Real && !(val_raw isa Bool) ? Float64(val_raw) :
                     val_raw isa AbstractString ? tryparse(Float64, strip(val_raw)) : nothing
            if parsed !== nothing && isfinite(parsed)
                push!(factors, QFStats.constant_factor(name, parsed))
            else
                push!(factors, QFStats.constant_factor(name, string(val_raw)))
            end
        elseif kind == "uncontrolled"
            lo = _doe_number(raw, "low"; default = -1.0, optional = true)
            hi = _doe_number(raw, "high"; default = 1.0, optional = true)
            isnan(lo) && (lo = -1.0); isnan(hi) && (hi = 1.0)
            push!(factors, QFStats.uncontrolled_factor(name, lo, hi))
        elseif kind in ("categorical", "discrete_numeric")
            lv = _desktop_names(raw, "levels")
            2 <= length(lv) <= 20 || throw(ArgumentError("$name needs 2–20 distinct levels."))
            if kind == "categorical"
                push!(factors, QFStats.categorical_factor(name, lv))
            else
                values = [_doe_number(Dict("level" => s), "level") for s in lv]
                allunique(values) || throw(ArgumentError("$name has repeated numeric levels."))
                push!(factors, QFStats.discrete_numeric_factor(name, values))
            end
        else
            throw(ArgumentError("Unsupported factor kind '$kind'."))
        end
    end
    mix_idx = findall(f -> f.kind === :mixture, factors)
    has_mixture = !isempty(mix_idx)
    if has_mixture
        length(mix_idx) >= 2 || throw(ArgumentError("A mixture design requires at least two mixture factors."))
        lo_sum = sum(factors[i].low for i in mix_idx)
        hi_sum = sum(factors[i].high for i in mix_idx)
        (lo_sum <= 1.0 + 1e-8 && hi_sum >= 1.0 - 1e-8) ||
            throw(ArgumentError("Mixture factor bounds are infeasible: sum(low) must be ≤ 1 and sum(high) must be ≥ 1."))
    end
    rawr = get(request, "responses", Any[])
    rawr isa AbstractVector && length(rawr) <= 50 || throw(ArgumentError("Specify at most 50 responses."))
    responses = QFStats.DOEResponse[]
    target_limits = Dict{String,ResponseLimits}()
    for raw in rawr
        raw isa AbstractDict || throw(ArgumentError("Each response must be an object."))
        name = _desktop_string(raw, "name")
        goal = Symbol(_desktop_string(raw, "goal"; default = "maximize"))
        lo = _doe_number(raw, "lower"; optional = true); hi = _doe_number(raw, "upper"; optional = true)
        imp = _doe_number(raw, "importance"; optional = true)
        isnan(lo) || isnan(hi) || lo < hi || throw(ArgumentError("$name: lower limit must be less than upper limit."))
        isnan(imp) || imp > 0 || throw(ArgumentError("$name: importance must be positive."))
        if goal === :match_target
            middle, low_d, mid_d, high_d = map(("middle", "low_d", "mid_d", "high_d")) do key
                value = _doe_number(raw, key; optional = true)
                isnan(value) ? nothing : value
            end
            if !all(isnothing, (middle, low_d, mid_d, high_d))
                middle = something(middle, (lo + hi) / 2)
                lo < middle < hi || throw(ArgumentError("$name: enter lower < target < upper."))
                target_limits[name] = ResponseLimits(goal = "Match Target", lower = lo, middle = middle, upper = hi,
                    importance = isnan(imp) ? nothing : imp, low_d = low_d, mid_d = mid_d, high_d = high_d)
            end
        end
        for key in ("detection_lower", "detection_upper")
            _doe_number(raw, key; optional = true)
        end
        push!(responses, QFStats.doe_response(name; goal, lower = lo, upper = hi, importance = imp))
    end
    names = vcat([f.name for f in factors], [r.name for r in responses])
    allunique(names) || throw(ArgumentError("Factor and response names must be unique."))
    block_size = _desktop_integer(request, "random_block_size"; default = 0, min = 0, max = 2000)
    block_size == 1 && throw(ArgumentError("Random blocks need at least two runs per block."))
    block_size > 0 && "Random Block" in names && throw(ArgumentError("Random Block is a reserved output column name."))
    any(n -> n in ("Pattern", "Run Order"), names) && throw(ArgumentError("Pattern and Run Order are reserved output column names."))
    function terms_from(key, fallback)
        rawterms = get(request, key, fallback)
        rawterms isa AbstractVector && length(rawterms) <= 100 || throw(ArgumentError("$key must contain at most 100 terms."))
        parsed_terms = QFStats.ModelTerm[]
        for raw in rawterms
            if raw isa AbstractDict && haskey(raw, "scheffe")
                pair = raw["scheffe"]
                pair isa AbstractVector && length(pair) == 2 &&
                    all(index -> index isa Integer && !(index isa Bool) && index in mix_idx, pair) && pair[1] < pair[2] ||
                    throw(ArgumentError("Scheffe Cubic requires an ordered pair of different mixture factors."))
                any(term -> term.scheffe && term.factors == pair, parsed_terms) ||
                    push!(parsed_terms, QFStats.scheffe_cubic(pair...))
                continue
            end
            raw isa AbstractVector && length(raw) == length(factors) || throw(ArgumentError("Each term must have one power per factor."))
            all(v -> v isa Integer && !(v isa Bool) && 0 <= v <= 4, raw) || throw(ArgumentError("Term powers must be integers from 0 to 4."))
            idx = findall(>(0), raw)
            for i in idx
                QFStats._is_passive(factors[i]) && throw(ArgumentError("$(factors[i].name): constant and uncontrolled factors cannot appear in model terms."))
                factors[i].kind == :continuous || raw[i] == 1 || throw(ArgumentError("Only continuous factors support polynomial powers."))
            end
            term = isempty(idx) ? QFStats.intercept_term() : QFStats.ModelTerm(idx, Int.(raw[idx]))
            any(t -> !t.scheffe && t.factors == term.factors && t.powers == term.powers, parsed_terms) || push!(parsed_terms, term)
        end
        return parsed_terms
    end
    k = length(factors)
    active_idx = [i for i in 1:k if !QFStats._is_passive(factors[i])]
    defaults = has_mixture ?
        [[Int(j == i) for j in 1:k] for i in active_idx] :
        vcat([zeros(Int, k)], [[Int(j == i) for j in 1:k] for i in active_idx])
    all_terms = terms_from("terms", defaults)
    isempty(all_terms) && throw(ArgumentError("Include at least one term in the model."))
    has_intercept = any(t -> all(==(0), t.powers), all_terms)
    if !has_mixture
        has_intercept || throw(ArgumentError("The model requires an intercept."))
    elseif has_intercept
        # Check if all mixture main effects are also present (collinear with intercept)
        all_mix_main = all(m -> any(t -> t.factors == [m] && t.powers == [1], all_terms), mix_idx)
        all_mix_main && throw(ArgumentError("A mixture model with all mixture main effects cannot also include an intercept; remove the intercept term."))
    end
    raw_est = get(request, "term_estimability", nothing)
    terms = QFStats.ModelTerm[]
    possible_terms = QFStats.ModelTerm[]
    if raw_est === nothing
        append!(terms, all_terms)
    else
        raw_est isa AbstractVector && length(raw_est) == length(all_terms) ||
            throw(ArgumentError("term_estimability must have one entry per model term."))
        for (t, est) in zip(all_terms, raw_est)
            e = lowercase(strip(string(est)))
            if e == "if_possible"
                push!(possible_terms, t)
            elseif e == "necessary" || isempty(e)
                push!(terms, t)
            else
                throw(ArgumentError("Unsupported term estimability '$est' (expected 'necessary' or 'if_possible')."))
            end
        end
    end
    aliases = terms_from("alias_terms", Any[])
    # Determine minimum runs (from necessary terms) and recommended runs (from full model)
    min_runs = 1
    while min_runs <= 2000 && min_runs < _count_parameters(factors, terms, min_runs)
        min_runs += 1
    end
    min_runs <= 2000 || throw(ArgumentError("Model requires more than 2000 runs."))
    total_params_est = _count_parameters(factors, all_terms, max(min_runs, 1))
    rec_runs = has_mixture ? 2 * cld(total_params_est + 2, 2) : max(total_params_est + 2, 2 * max(1, length(active_idx)) + 2)
    block_factors = [f for f in factors if f.kind === :blocking]
    if length(block_factors) == 1 && block_factors[1].block_size > 1
        bs = block_factors[1].block_size
        rec_runs = max(2 * bs, cld(rec_runs, bs) * bs)
    end
    while rec_runs <= 2000 && rec_runs < _count_parameters(factors, terms, rec_runs)
        rec_runs += 1
    end
    parameters = _count_parameters(factors, all_terms, min_runs)
    parameters <= 100 || throw(ArgumentError("This desktop builder currently supports at most 100 model parameters."))
    return (; factors, responses, target_limits, terms, possible_terms, all_terms, aliases, parameters, min_runs, rec_runs, has_mixture, mix_idx, block_size)
end

function _desktop_disallowed_predicate(source, factors)
    length(source) <= 4096 || throw(ArgumentError("The disallowed expression is too long."))
    allowed = (:and, :or, :not, :equal, :notequal, :less, :greater, :lessorequal, :greaterorequal,
        :add, :subtract, :minus, :multiply, :divide, :power, :abs)
    columns = Dict{Symbol,Int}()
    function bind(node)
        node isa Union{Float64,AbstractString} && return node
        node isa Expr || throw(ArgumentError("Reference a factor with :Name."))
        if node.head === :col
            name = only(node.args)
            index = findfirst(factor -> factor.name == name, factors)
            index !== nothing && factors[index].kind in (:continuous, :mixture, :discrete_numeric, :categorical) ||
                throw(ArgumentError("Unknown or unsupported factor :$name."))
            columns[Symbol(name)] = index
            return Symbol(name)
        end
        node.head === :call && node.args[1] in allowed || throw(ArgumentError("Use only comparisons, arithmetic, Abs, &, | and ! in a disallowed expression."))
        return Expr(:call, node.args[1], map(bind, node.args[2:end])...)
    end
    expression = bind(QFData.parse_formula(source))
    isempty(columns) && throw(ArgumentError("A disallowed expression must reference a factor."))
    environment = QFData.FormulaEnv(DataTable("Candidate"))
    return function (row)
        for (name, index) in columns
            environment.scopes[1][name] = QFStats._natural(factors[index], row[index])
        end
        value = QFData.evaluate(expression, environment)
        value isa Real && isfinite(value) || throw(ArgumentError("The disallowed expression must yield a finite numeric condition."))
        return !iszero(value)
    end
end

# Constraints are expressed in natural factor units; only the model matrix is
# coded. A null in a forbidden combination means any setting of that factor.
function _desktop_design_constraints(request, factors)
    k = length(factors)
    predicate = haskey(request, "disallowed_script") ?
        _desktop_disallowed_predicate(_desktop_string(request, "disallowed_script"), factors) : nothing
    rawlinear = get(request, "linear_constraints", Any[])
    rawlinear isa AbstractVector && length(rawlinear) <= 50 || throw(ArgumentError("Specify at most 50 linear constraints."))
    linear = Any[]
    for raw in rawlinear
        raw isa AbstractDict || throw(ArgumentError("Each linear constraint must be an object."))
        rawc = get(raw, "coefficients", nothing)
        rawc isa AbstractVector && length(rawc) == k || throw(ArgumentError("Each linear constraint needs one coefficient per factor."))
        c = [_doe_number(Dict("constraint coefficient" => v), "constraint coefficient") for v in rawc]
        any(!iszero, c) || throw(ArgumentError("A linear constraint needs at least one nonzero coefficient."))
        for (i, f) in enumerate(factors)
            !(f.kind in (:continuous, :mixture, :discrete_numeric)) && !iszero(c[i]) &&
                throw(ArgumentError("$(f.name): $(f.kind) factors cannot have nonzero linear-constraint coefficients."))
        end
        relation = _desktop_string(raw, "relation"; default = "le")
        relation in ("le", "ge") || throw(ArgumentError("Constraint relation must be le or ge."))
        bound = _doe_number(raw, "bound")
        # Normalize to ≤ for feasibility and coordinate interval calculations.
        relation == "ge" && (c = -c; bound = -bound)
        scale = abs(bound) + sum(abs(c[i]) * max(abs(f.low), abs(f.high)) for (i, f) in enumerate(factors) if f.kind in (:continuous, :mixture, :discrete_numeric); init = 0.0)
        isfinite(scale) || throw(ArgumentError("Constraint coefficients or factor ranges are too large."))
        push!(linear, (; coefficients = c, bound, tolerance = 1e-10 * max(1.0, scale)))
    end
    rawforbidden = get(request, "disallowed_combinations", Any[])
    rawforbidden isa AbstractVector && length(rawforbidden) <= 100 || throw(ArgumentError("Specify at most 100 forbidden combinations."))
    forbidden = Vector{Union{Nothing,Float64}}[]
    for raw in rawforbidden
        raw isa AbstractDict || throw(ArgumentError("Each forbidden combination must be an object."))
        levels = get(raw, "levels", nothing)
        levels isa AbstractVector && length(levels) == k || throw(ArgumentError("Each forbidden combination needs one setting per factor; use null for any setting."))
        coded = Union{Nothing,Float64}[]
        for (i, f) in enumerate(factors)
            value = levels[i]
            if value === nothing
                push!(coded, nothing)
            elseif f.kind == :categorical
                value isa AbstractString || throw(ArgumentError("$(f.name): a forbidden categorical level must be text."))
                idx = findfirst(==(value), f.levels)
                idx === nothing && throw(ArgumentError("$(f.name): unknown forbidden level '$value'."))
                push!(coded, Float64(idx))
            elseif f.kind in (:blocking, :constant, :uncontrolled)
                push!(coded, nothing)
            else
                number = _doe_number(Dict("forbidden level" => value), "forbidden level")
                if f.kind == :continuous
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): forbidden setting is outside the factor range."))
                    push!(coded, QFStats._code_cont(f, number))
                elseif f.kind == :mixture
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): forbidden setting is outside the mixture range."))
                    push!(coded, number)
                else
                    idx = findfirst(==(number), parse.(Float64, f.levels))
                    idx === nothing && throw(ArgumentError("$(f.name): unknown forbidden numeric level '$value'."))
                    push!(coded, Float64(idx))
                end
            end
        end
        any(!isnothing, coded) || throw(ArgumentError("A forbidden combination must specify at least one factor setting."))
        push!(forbidden, coded)
    end
    mix_idx = findall(f -> f.kind === :mixture, factors)
    natural(row, i) = Float64(QFStats._natural(factors[i], row[i]))
    total(c, row) = sum(c.coefficients[i] * natural(row, i) for i in 1:k if !iszero(c.coefficients[i]); init = 0.0)
    function feasible(row)
        if !isempty(mix_idx)
            s = sum(row[i] for i in mix_idx)
            abs(s - 1.0) <= 1e-6 || return false
            all(i -> factors[i].low - 1e-8 <= row[i] <= factors[i].high + 1e-8, mix_idx) || return false
        end
        all(c -> total(c, row) <= c.bound + c.tolerance, linear) || return false
        predicate !== nothing && predicate(row) && return false
        return !any(settings -> all(settings[i] === nothing || isapprox(row[i], settings[i]; atol = 1e-10, rtol = 0) for i in 1:k), forbidden)
    end
    # Adding the intersections with linear boundaries lets the optimizer choose
    # feasible boundary points that are absent from its usual five-level grid.
    function coordinate_candidates(row, i, defaults)
        f = factors[i]
        f.kind == :continuous || return defaults
        lo, hi = -1.0, 1.0
        for c in linear
            a = c.coefficients[i] * (f.high - f.low) / 2
            iszero(a) && continue
            boundary = (c.bound - total(c, row)) / a + row[i]
            a > 0 ? (hi = min(hi, boundary)) : (lo = max(lo, boundary))
        end
        lo <= hi + 1e-10 || return [row[i]]
        lo = clamp(lo, -1.0, 1.0); hi = clamp(hi, -1.0, 1.0)
        return unique(vcat(row[i], lo, hi, (lo + hi) / 2, [v for v in defaults if lo <= v <= hi]))
    end
    return (; active = !isempty(linear) || !isempty(forbidden) || predicate !== nothing, linear, forbidden, feasible, coordinate_candidates)
end

function _desktop_constrained_region(factors, constraints)
    mix_idx = findall(f -> f.kind === :mixture, factors)
    has_mixture = !isempty(mix_idx)
    (constraints.active || has_mixture) || return nothing
    rng = QFStats.Random.MersenneTwister(321)
    k = length(factors)
    if has_mixture
        # Use Hit-and-Run sampler over all continuous + mixture factors with
        # simplex equality sum(x_mix) = 1 and any continuous/mixture linear inequalities.
        cm_idx = [i for i in 1:k if factors[i].kind in (:continuous, :mixture)]
        cm_pos = Dict(i => pos for (pos, i) in enumerate(cm_idx))
        d = length(cm_idx)
        L = Float64[factors[i].low for i in cm_idx]
        U = Float64[factors[i].high for i in cm_idx]
        A_rows = Vector{Vector{Float64}}()
        b_vals = Float64[]
        # Equality 1: sum of mixture factors == 1
        eq_row = zeros(Float64, d)
        for i in mix_idx
            eq_row[cm_pos[i]] = 1.0
        end
        push!(A_rows, eq_row)
        push!(b_vals, 1.0)
        nle = 0
        for c in constraints.linear
            # Include linear inequalities that only reference continuous/mixture factors
            if all(i -> iszero(c.coefficients[i]) || haskey(cm_pos, i), 1:k)
                row_in = zeros(Float64, d)
                for i in cm_idx
                    row_in[cm_pos[i]] = c.coefficients[i]
                end
                push!(A_rows, row_in)
                push!(b_vals, c.bound)
                nle += 1
            end
        end
        Amat = zeros(Float64, length(A_rows), d)
        for r in eachindex(A_rows), j in 1:d
            Amat[r, j] = A_rows[r][j]
        end
        n_draw = constraints.active ? 6144 : 2048
        M = QFStats.random_linearly_constrained_uniform(n_draw, Amat, b_vals, L, U, 1, nle, 0;
                                                        warmup = 60, stride = 20, seed = 321)
        region = Vector{Float64}[]
        for r in 1:size(M, 1)
            length(region) >= 2048 && break
            row = zeros(Float64, k)
            for (pos, i) in enumerate(cm_idx)
                f = factors[i]
                row[i] = f.kind === :continuous ? QFStats._code_cont(f, M[r, pos]) : M[r, pos]
            end
            for i in 1:k
                f = factors[i]
                if f.kind in (:categorical, :discrete_numeric)
                    row[i] = Float64(rand(rng, 1:length(f.levels)))
                elseif f.kind === :blocking
                    row[i] = 1.0
                end
            end
            constraints.feasible(row) && push!(region, row)
        end
        length(region) >= 64 || throw(ArgumentError("The feasible mixture region is empty or too narrow. Relax the constraints or adjust factor bounds."))
        # Build candidate pool: mixture extreme vertices + edge midpoints + interior points
        candidates = deepcopy(region[1:min(256, length(region))])
        lo_m = Float64[factors[i].low for i in mix_idx]
        hi_m = Float64[factors[i].high for i in mix_idx]
        mix_pts = QFStats._mixture_simplex_points(lo_m, hi_m, 64; rng = rng)
        non_mix = [i for i in 1:k if !(factors[i].kind in (:mixture, :blocking, :constant, :uncontrolled))]
        for mp in mix_pts
            for _ in 1:2
                row = zeros(Float64, k)
                for (t, i) in enumerate(mix_idx)
                    row[i] = mp[t]
                end
                for i in non_mix
                    f = factors[i]
                    row[i] = f.kind === :continuous ? rand(rng, (-1.0, 0.0, 1.0)) : Float64(rand(rng, 1:length(f.levels)))
                end
                for i in 1:k
                    factors[i].kind === :blocking && (row[i] = 1.0)
                end
                constraints.feasible(row) && push!(candidates, row)
            end
        end
        unique!(candidates)
        return (; rows = region, candidates)
    end
    # Rejection sampling of the independent uniform factor region gives equal
    # density on the feasible region, including mixed nominal/numeric designs.
    # A very narrow region fails explicitly instead of evaluating the box.
    region = Vector{Float64}[]
    attempts = 0
    while length(region) < 2048 && attempts < 500_000
        row = Float64[f.kind == :continuous ? 2rand(rng)-1 :
                      f.kind == :blocking ? 1.0 :
                      QFStats._is_passive(f) ? 0.0 :
                      rand(rng, 1:length(f.levels)) for f in factors]
        constraints.feasible(row) && push!(region, row)
        attempts += 1
    end
    length(region) == 2048 || throw(ArgumentError("The feasible region is empty or too narrow for the supported uniform-region sampler. Relax the constraints or use tighter factor ranges."))
    candidates = filter(constraints.feasible, QFStats._region_rows(factors))
    append!(candidates, deepcopy(region[1:256]))
    # Walk to each coordinate's extrema from feasible interior rows. Every
    # candidate and every subsequent coordinate-exchange step is checked.
    defaults = [QFStats._candidates(f) for f in factors]
    for initial in region[1:64], reversed in (false, true)
        row = copy(initial)
        indices = reversed ? reverse(eachindex(factors)) : eachindex(factors)
        for i in indices
            (factors[i].kind === :blocking || QFStats._is_passive(factors[i])) && continue
            options = constraints.coordinate_candidates(row, i, defaults[i])
            for v in options
                candidate = copy(row); candidate[i] = v
                constraints.feasible(candidate) && push!(candidates, candidate)
            end
            boundary = copy(row); boundary[i] = reversed ? minimum(options) : maximum(options)
            constraints.feasible(boundary) && (row = boundary)
        end
    end
    unique!(candidates)
    return (; rows = region, candidates)
end

function _desktop_design_extend(res, runs, center_points, replicates, region)
    rows = reduce(vcat, [deepcopy(res.rows) for _ in 0:replicates])
    patterns = [QFStats._pattern(res.factors, r) for r in rows]
    script = replace(res.script, "Set Sample Size($(runs + center_points))" => "Set Sample Size($runs)")
    if center_points > 0 || replicates > 0
        script = replace(script, "Make Design, " => "Center Points($center_points), Replicates($replicates), Make Design, ")
    end
    table = QFStats._design_table(res.table.name, res.factors, res.responses, rows, patterns, script, res.model_script)
    info = copy(res.info)
    merge!(info, Dict(:runs => length(rows), :base_runs => runs, :center_points => center_points, :replicates => replicates))
    if region !== nothing
        info[:region_rows] = region.rows
        info[:g_region_rows] = vcat(region.rows, region.candidates)
        info[:region_method] = "uniform feasible-region sample (2048 points); G efficiency uses feasible boundary candidates too"
    end
    return QFStats.DesignResult(; kind = res.kind, label = res.label, factors = res.factors,
        responses = res.responses, terms = res.terms, rows, patterns, table, script,
        model_script = res.model_script, info)
end

function _desktop_design_simulate!(table, rows, saved, request)
    simulate = _desktop_boolean(request, "simulate_responses"; default = false)
    simulate || return Dict{String,Any}("simulate_responses" => false)
    res = saved.result
    isempty(res.responses) && throw(ArgumentError("Add at least one response before simulating responses."))
    sim_terms = vcat(res.terms, get(res.info, :possible_terms, QFStats.ModelTerm[]))
    X, labels = QFStats.model_matrix(rows, res.factors, sim_terms)
    raw = get(request, "simulation_coefficients", nothing)
    raw isa AbstractVector && length(raw) == length(labels) || throw(ArgumentError("Simulation needs $(length(labels)) coefficients, in the displayed model-parameter order."))
    coefficients = [_doe_number(Dict("simulation coefficient" => v), "simulation coefficient") for v in raw]
    rmse = _doe_number(request, "simulation_rmse"; default = 1)
    rmse >= 0 || throw(ArgumentError("Simulation RMSE must be non-negative."))
    seed = _desktop_integer(request, "simulation_seed"; default = saved.seed)
    distribution = _desktop_string(request, "simulation_distribution"; default = "normal")
    distribution in ("normal", "binomial", "poisson") ||
        throw(ArgumentError("Simulation distribution must be normal, binomial or poisson."))
    trials = _desktop_integer(request, "simulation_trials"; default = 1, min = 1, max = 1_000_000)
    rng = QFStats.Random.MersenneTwister(seed)
    linear = X * coefficients
    all(isfinite, linear) || throw(ArgumentError("Simulation produced non-finite model values. Reduce the coefficients."))
    # Inferred: the reference's formula builder is not readable, so the
    # canonical links are used (logit for binomial, log for Poisson).
    means = distribution == "binomial" ? trials ./ (1 .+ exp.(-linear)) :
            distribution == "poisson" ? exp.(linear) : linear
    all(isfinite, means) || throw(ArgumentError("Simulation produced non-finite model values. Reduce the coefficients."))
    for response in res.responses
        values = if distribution == "binomial"
            Float64[rand(rng, QFStats.Distributions.Binomial(trials, m / trials)) for m in means]
        elseif distribution == "poisson"
            Float64[m == 0 ? 0.0 : rand(rng, QFStats.Distributions.Poisson(m)) for m in means]
        else
            means + rmse * randn(rng, length(rows))
        end
        all(isfinite, values) || throw(ArgumentError("Simulation produced non-finite responses. Reduce the coefficients or RMSE."))
        column(table, response.name).data .= values
        # Binomial counts are stored with their number of trials.
        distribution == "binomial" &&
            add_column!(table, Column(response.name * " N Trials", fill(trials, length(rows))))
    end
    return Dict{String,Any}("simulate_responses" => true, "simulation_seed" => seed,
        "simulation_coefficients" => coefficients, "simulation_rmse" => rmse,
        "simulation_terms" => labels, "simulation_coding" => "DOE effect coding",
        "simulation_distribution" => distribution, "simulation_trials" => trials,
        "simulation_expected_values" => means,
        "simulated_responses" => [r.name for r in res.responses])
end

function _desktop_design_explore(request)
    choices = get(request, "choices", nothing)
    choices isa AbstractVector && 1 <= length(choices) <= 32 || throw(ArgumentError("Explore between 1 and 32 designs at a time."))
    base = Dict{String,Any}(key => value for (key, value) in request if key ∉ ("choices", "coefficients", "profile_values"))
    base["op"] = "custom_design_preview"
    base["run_choice"] = "user"
    results = map(choices) do choice
        choice isa AbstractDict && all(key -> key in ("criterion", "runs", "center_points", "replicates", "starts"), keys(choice)) ||
            throw(ArgumentError("Invalid Design Explorer options."))
        result = Dict{String,Any}("choice" => choice)
        try
            preview = _desktop_custom_design(merge(base, choice), "custom_design_preview"; state = Ref{Any}(nothing), idref = Ref(0))
            result["diagnostics"] = preview["diagnostics"]
            result["runs"] = preview["runs"]
        catch error
            error isa ArgumentError || rethrow()
            result["error"] = sprint(showerror, error)
        end
        return result
    end
    return Dict("results" => results)
end

function _sample_design_runs(table, samples, references, model)
    samples == 1 && references == 0 && return table
    runs = n_rows(table)
    total = (runs + references) * samples
    total <= 100_000 && total * (n_cols(table) + 2) <= 5_000_000 ||
        throw(ArgumentError("Reduce the sample count to at most 100000 rows and 5 million cells."))
    any(name -> has_column(table, name), ("Run ID", "Sample ID")) &&
        throw(ArgumentError("Reserve Run ID and Sample ID for within-run sampling."))
    ids = vcat(["R" * lpad(index, 2, '0') for index in 1:references], ["A" * lpad(index, 2, '0') for index in 1:runs])
    columns = Column[Column("Run ID", repeat(ids; inner = samples); modeling_type = :Nominal),
                     Column("Sample ID", repeat(collect(1:samples), length(ids)); modeling_type = :Nominal)]
    for source in table.columns
        data = repeat(source.data; inner = samples)
        references > 0 && (data = vcat(fill(missing, references * samples), data))
        push!(columns, Column(source.name, data, source.modeling_type, source.data_type, source.properties))
    end
    result = DataTable(table.name; columns, table_variables = table.table_variables,
                       table_scripts = table.table_scripts, metadata = table.metadata)
    terms = vcat(model.terms, get(model.info, :possible_terms, QFStats.ModelTerm[]))
    fixed = filter(!QFStats._is_intercept, terms)
    if samples > 1 && !haskey(model.info, :random_blocks) && !isempty(model.responses) && !isempty(fixed) && runs > length(terms) &&
       all(factor -> factor.kind in (:mixture, :continuous), model.factors) &&
       all(term -> !term.scheffe && sum(term.powers) <= 10, fixed)
        effects = [[model.factors[index].name for (index, power) in zip(term.factors, term.powers) for _ in 1:power] for term in fixed]
        attributes = [length(effect) == 1 && QFStats._mixture_column(result, only(effect)) ? ["mixture"] : String[] for effect in effects]
        setup = Dict{String,Any}("y" => [response.name for response in model.responses], "by" => String[],
            "effects" => effects, "effect_attributes" => attributes, "random_effect" => "Run ID",
            "no_intercept" => length(terms) == length(fixed), "unbounded" => true, "level" => 0.95,
            "emphasis" => "minimal_report")
        result.metadata["desktop_fit_model"] = setup
        push!(result.table_scripts, TableScript("Random Intercept (REML)", _desktop_fit_model_script(setup)))
    end
    return result
end

function _desktop_custom_design(request, operation; state = _DESKTOP_DESIGN, idref = _DESKTOP_DESIGN_ID)
    operation == "custom_design_explore" && return _desktop_design_explore(request)
    if operation == "custom_design_table"
        id = _desktop_integer(request, "preview_id"; min = 1)
        saved = state[]
        saved !== nothing && saved.id == id || throw(ArgumentError("The design preview has changed; make the design again."))
        order = Symbol(_desktop_string(request, "run_order"; default = "randomize"))
        save_x = _desktop_boolean(request, "save_x"; default = false)
        include_order = _desktop_boolean(request, "include_order"; default = false)
        samples = _desktop_integer(request, "samples_per_run"; default = 1, min = 1, max = 1000)
        references = _desktop_integer(request, "reference_runs"; default = 0, max = 100)
        (samples > 1 || references > 0) && _desktop_boolean(request, "simulate_responses"; default = false) &&
            throw(ArgumentError("Run-level simulation cannot supply independent within-run measurements."))
        res = saved.result
        permutation = QFStats._run_permutation(res.rows, order, saved.seed)
        rows, patterns = res.rows[permutation], res.patterns[permutation]
        script = replace(res.script, "Set Run Order(Keep the Same)" => "Set Run Order($(QFStats._order_name(order)))")
        table = QFStats._design_table(res.table.name, res.factors, res.responses, rows, patterns, script, res.model_script)
        if haskey(res.info, :random_blocks)
            add_column!(table, Column("Random Block", res.info[:random_blocks][permutation]; modeling_type = :Nominal))
        end
        # Kernel responses use NaN for unspecified limits; native metadata is
        # strict JSON. Preserve absence as null so the generated table saves.
        for response in table.metadata["doe"]["responses"], key in ("lower", "upper", "importance")
            isfinite(response[key]) || (response[key] = nothing)
        end
        for (name, limits) in saved.target_limits
            set_property!(table, name, limits)
        end
        for f in res.factors
            f.kind == :discrete_numeric && set_modeling_type!(table, f.name, :Nominal)
            f.kind == :continuous && set_property!(table, f.name, Coding(f.low, f.high))
        end
        if save_x
            x_terms = vcat(res.terms, get(res.info, :possible_terms, QFStats.ModelTerm[]))
            X, labels = QFStats.model_matrix(rows, res.factors, x_terms)
            for j in eachindex(labels)
                base = "X Matrix: " * labels[j]; name = base; suffix = 2
                while has_column(table, name)
                    name = "$base ($suffix)"; suffix += 1
                end
                add_column!(table, Column(name, X[:, j]))
            end
        end
        include_order && add_column!(table, Column("Run Order", collect(1:length(rows))))
        table.metadata["custom_design_spec"] = deepcopy(saved.request)
        simulation = _desktop_design_simulate!(table, rows, saved, request)
        table = _sample_design_runs(table, samples, references, res)
        table.metadata["custom_design_output"] = merge(Dict{String,Any}("run_order" => string(order), "save_x" => save_x,
            "include_order" => include_order, "base_runs" => get(res.info, :base_runs, length(rows)),
            "center_points" => get(res.info, :center_points, 0), "replicates" => get(res.info, :replicates, 0),
            "samples_per_run" => samples, "reference_runs" => references, "total_runs" => length(rows)), simulation)
        SESSION[] = Session(table, table.name, [script])
        _DESKTOP_OFFSET[] = 0
        _desktop_clear_report!()
        samples == 1 && references == 0 && return "Created Custom Design: $(length(rows)) runs."
        return "Created Custom Design: $(length(rows)) design runs, $references reference runs, $(n_rows(table)) rows."
    end
    evaluating = operation == "custom_design_evaluate"
    expected_supplied = haskey(request, "expected_responses")
    raw_expected = get(request, "expected_responses", nothing)
    expected_supplied && !evaluating && throw(ArgumentError("Expected responses can only be edited for an existing design preview."))
    expected_supplied && (haskey(request, "coefficients") || haskey(request, "coefficient")) &&
        throw(ArgumentError("Update either anticipated coefficients or expected responses in one request, not both."))
    previous = state[]
    if evaluating
        id = _desktop_integer(request, "preview_id"; min = 1)
        previous !== nothing && previous.id == id || throw(ArgumentError("The design preview has changed."))
        updates = Dict{String,Any}(key => request[key] for key in ("coefficient", "coefficients", "rmse", "alpha", "profile_values") if haskey(request, key))
        # Retain per-parameter edits for profile-only updates while preserving
        # the original scalar command's explicit "set every coefficient" role.
        haskey(request, "coefficient") && !haskey(request, "coefficients") && (updates["coefficients"] = nothing)
        request = merge(previous.request, updates)
    end
    spec = _desktop_design_spec(request)
    constraints = _desktop_design_constraints(request, spec.factors)
    center_points = _desktop_integer(request, "center_points"; default = 0, min = 0, max = 2000)
    replicates = _desktop_integer(request, "replicates"; default = 0, min = 0, max = 1999)
    if center_points > 0
        all(f -> f.kind == :continuous, spec.factors) || throw(ArgumentError("Center points currently require all factors to be continuous."))
        constraints.feasible(zeros(length(spec.factors))) || throw(ArgumentError("The factor midpoints violate a constraint; center points cannot be added."))
    end
    if operation == "custom_design_spec"
        return Dict("parameters" => spec.parameters, "minimum_runs" => spec.min_runs,
            "recommended_runs" => spec.rec_runs)
    end
    runs = _desktop_integer(request, "runs"; min = spec.min_runs, max = 2000)
    (runs + center_points) * (replicates + 1) <= 2000 || throw(ArgumentError("The total (base runs + center points) × (extra replicates + 1) must not exceed 2000."))
    starts = _desktop_integer(request, "starts"; default = 10, min = 1, max = 50)
    seed = _desktop_integer(request, "seed"; default = 12345)
    criterion = Symbol(_desktop_string(request, "criterion"; default = "d"))
    actual_req_params = _count_parameters(spec.factors, spec.terms, runs + center_points)
    actual_params = _count_parameters(spec.factors, spec.all_terms, runs + center_points)
    _count_parameters(spec.factors, spec.aliases, runs + center_points) <= 512 ||
        throw(ArgumentError("Reduce the alias terms to at most 512 expanded columns."))
    runs + center_points >= actual_req_params || throw(ArgumentError("runs ($(runs + center_points)) must be at least the number of necessary model parameters ($actual_req_params)."))
    coefficient = _doe_number(request, "coefficient"; default = 1)
    rawcoefficients = get(request, "coefficients", nothing)
    coefficients = if rawcoefficients === nothing
        fill(coefficient, actual_params)
    else
        rawcoefficients isa AbstractVector && length(rawcoefficients) == actual_params || throw(ArgumentError("Power analysis needs one coefficient per expanded model parameter."))
        [_doe_number(Dict("anticipated coefficient" => v), "anticipated coefficient") for v in rawcoefficients]
    end
    rmse = _doe_number(request, "rmse"; default = 1)
    alpha = _doe_number(request, "alpha"; default = 0.05)
    rmse > 0 && 0 < alpha < 1 || throw(ArgumentError("RMSE must be positive and significance level must be between 0 and 1."))
    started = time()
    has_feasible = constraints.active || spec.has_mixture
    res = if evaluating
        previous.result
    else
        region = _desktop_constrained_region(spec.factors, constraints)
        base = QFStats.custom_design(spec.factors, spec.terms; runs = runs + center_points, responses = spec.responses,
            criterion, starts, seed, alias_terms = spec.aliases, possible_terms = spec.possible_terms,
            run_order = :keep_the_same,
            fixed_rows = [zeros(length(spec.factors)) for _ in 1:center_points],
            candidate_rows = region === nothing ? nothing : region.candidates,
            region_rows = region === nothing ? nothing : region.rows,
            feasible = has_feasible ? constraints.feasible : nothing,
            coordinate_candidates = constraints.active ? constraints.coordinate_candidates : nothing)
        extended = _desktop_design_extend(base, runs, center_points, replicates, region)
        if spec.block_size > 0
            indices = QFStats.Random.randperm(QFStats.Random.MersenneTwister(seed), length(extended.rows))
            extended.info[:random_blocks] = cld.(indices, spec.block_size)
        end
        extended
    end
    eval_terms = vcat(res.terms, get(res.info, :possible_terms, QFStats.ModelTerm[]))
    X, _ = QFStats.model_matrix(res.rows, res.factors, eval_terms)
    if expected_supplied
        raw_expected isa AbstractVector && length(raw_expected) == length(res.rows) ||
            throw(ArgumentError("Supply one expected response per design run ($(length(res.rows)) values)."))
        expected = [_doe_number(Dict("expected response" => value), "expected response") for value in raw_expected]
        # The design remains fixed. Responses outside the model's column space
        # are projected onto it by ordinary least squares, in DOE effect coding.
        coefficients = X \ expected
        all(isfinite, coefficients) || throw(ArgumentError("Expected responses produced non-finite coefficients. Reduce their magnitude."))
    end
    expected_responses = X * coefficients
    all(isfinite, expected_responses) || throw(ArgumentError("The anticipated model produced non-finite expected responses. Reduce the coefficients."))
    ev = QFStats.evaluate_design(res; alias_terms = spec.aliases, coefficient, coefficients, rmse, alpha)
    variance = _desktop_design_variance(res; feasible = has_feasible ? constraints.feasible : nothing,
        coordinate_candidates = constraints.active ? constraints.coordinate_candidates : nothing,
        profile_values = get(request, "profile_values", nothing))
    evaluating || (idref[] += 1)
    seconds = evaluating ? previous.seconds : time() - started
    saved_request = merge(request, Dict{String,Any}("coefficients" => copy(coefficients)))
    state[] = (id = idref[], result = res, seed, seconds, request = deepcopy(saved_request), target_limits = spec.target_limits)
    preview = _desktop_design_preview(res, idref[], seconds, ev, variance)
    if haskey(res.info, :random_blocks)
        push!(preview["columns"], "Random Block")
        for (row, block) in zip(preview["rows"], res.info[:random_blocks])
            push!(row, string(block))
        end
    end
    preview["coefficients"] = coefficients
    preview["expected_responses"] = expected_responses
    return preview
end

function _desktop_design_preview(res, id, seconds, ev, variance)
    finite(v) = isfinite(v) ? v : nothing
    fmt_cell(f, v) = begin
        nat = QFStats._natural(f, v)
        ismissing(nat) && return "."
        if nat isa Float64
            return string(round(nat; sigdigits = 8))
        end
        return string(nat)
    end
    return Dict("preview_id" => id, "parameters" => ev.parameters, "runs" => length(res.rows),
        "base_runs" => get(res.info, :base_runs, length(res.rows)),
        "center_points" => get(res.info, :center_points, 0), "replicates" => get(res.info, :replicates, 0),
        "region_method" => get(res.info, :region_method, "exact independent uniform-region moments"),
        "columns" => [f.name for f in res.factors],
        "rows" => [[fmt_cell(f, row[j]) for (j,f) in enumerate(res.factors)] for row in res.rows],
        "diagnostics" => Dict("d_efficiency" => ev.d_efficiency, "a_efficiency" => ev.a_efficiency,
            "g_efficiency" => ev.g_efficiency, "average_variance" => variance["average"],
            "alias_norm" => sqrt(sum(abs2, ev.alias_matrix)),
            "seconds" => seconds),
        "variance_profiles" => variance["profiles"], "fds" => variance["fds"],
        "profile_values" => variance["profile_values"], "profile_variance" => variance["profile_variance"],
        "terms" => ev.term_names, "power" => finite.(ev.power), "relative_std_error" => ev.relative_std_error,
        "fractional_ci_increase" => ev.fractional_ci_increase, "correlation_names" => ev.correlation_names,
        "correlation" => [collect(row) for row in eachrow(ev.correlation)],
        "alias_names" => ev.alias_names, "alias_matrix" => [collect(row) for row in eachrow(ev.alias_matrix)])
end

# Exact uniform-region moment matrix for supported independent factors. This
# avoids displaying the kernel's grid-scaled average as an unscaled average.
function _desktop_design_variance(res; feasible = nothing, profile_values = nothing, coordinate_candidates = nothing)
    factors = res.factors; k = length(factors)
    mix_idx = findall(f -> f.kind === :mixture, factors)
    has_mixture = !isempty(mix_idx)
    possible_terms = get(res.info, :possible_terms, QFStats.ModelTerm[])
    prior_precision = Float64(get(res.info, :prior_precision, 1.0))
    all_terms = vcat(res.terms, possible_terms)
    X_req, _ = QFStats.model_matrix(res.rows, factors, res.terms)
    p_req = size(X_req, 2)
    X, _ = isempty(possible_terms) ? (X_req, String[]) : QFStats.model_matrix(res.rows, factors, all_terms)
    XtX = X' * X
    if !isempty(possible_terms)
        for j in (p_req + 1):size(XtX, 1)
            XtX[j, j] += prior_precision
        end
    end
    V = QFStats.LinearAlgebra.inv(QFStats.LinearAlgebra.Symmetric(XtX))
    variance(row) = begin
        x = reduce(vcat, (QFStats._term_value(term, factors, row) for term in all_terms))
        QFStats.LinearAlgebra.dot(x, V * x)
    end
    region = get(res.info, :region_rows, nothing)
    center = Float64[f.kind == :continuous ? 0.0 :
                     f.kind == :mixture ? 0.5 * (f.low + f.high) :
                     QFStats._is_passive(f) ? 0.0 : 1.0 for f in factors]
    if has_mixture && region !== nothing && !isempty(region)
        for i in mix_idx
            center[i] = sum(row[i] for row in region) / length(region)
        end
    end
    if profile_values !== nothing
        profile_values isa AbstractVector && length(profile_values) == k || throw(ArgumentError("The variance profiler needs one setting per factor."))
        for (i, f) in enumerate(factors)
            raw = profile_values[i]
            if QFStats._is_passive(f)
                center[i] = 0.0
            elseif f.kind == :categorical
                raw isa AbstractString || throw(ArgumentError("$(f.name): choose a categorical profile level."))
                idx = findfirst(==(raw), f.levels)
                idx === nothing && throw(ArgumentError("$(f.name): unknown profile level '$raw'."))
                center[i] = Float64(idx)
            elseif f.kind == :blocking
                idx = findfirst(==(string(raw)), f.levels)
                idx === nothing && throw(ArgumentError("$(f.name): unknown block level '$raw'."))
                center[i] = Float64(idx)
            else
                number = _doe_number(Dict("profile value" => raw), "profile value")
                if f.kind == :continuous
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): profile value is outside the factor range."))
                    center[i] = QFStats._code_cont(f, number)
                elseif f.kind == :mixture
                    f.low <= number <= f.high || throw(ArgumentError("$(f.name): profile value is outside the mixture range."))
                    center[i] = number
                else
                    idx = findfirst(==(number), parse.(Float64, f.levels))
                    idx === nothing && throw(ArgumentError("$(f.name): unknown numeric profile level '$raw'."))
                    center[i] = Float64(idx)
                end
            end
        end
        feasible === nothing || feasible(center) || throw(ArgumentError("The variance-profiler settings violate a factor constraint."))
    elseif feasible !== nothing && !feasible(center) && region !== nothing && !isempty(region)
        center = copy(region[argmin([sum(abs2, row .- center) for row in region])])
    end
    profiles = Any[]
    fixed_strings = [ismissing(QFStats._natural(f, center[j])) ? "" : string(QFStats._natural(f, center[j])) for (j, f) in enumerate(factors)]
    for (i, f) in enumerate(factors)
        if f.kind == :continuous
            coded = collect(range(-1.0, 1.0; length = 101))
            if feasible !== nothing
                if coordinate_candidates !== nothing
                    bounds = coordinate_candidates(center, i, [-1.0, 1.0])
                    coded = collect(range(minimum(bounds), maximum(bounds); length = 101))
                end
                coded = sort!(unique(vcat(coded, center[i])))
                filter!(v -> feasible([j == i ? v : center[j] for j in 1:k]), coded)
            end
            isempty(coded) && continue
            values = [variance([j == i ? v : center[j] for j in 1:k]) for v in coded]
            push!(profiles, Dict("name" => f.name, "x" => QFStats._decode_cont.(Ref(f), coded), "y" => values,
                "fixed_settings" => fixed_strings))
        elseif f.kind == :mixture
            # Cox direction profile: scale other mixture components proportionally to keep sum == 1
            s_other = 1.0 - center[i]
            s_other > 1e-12 || continue
            xs = Float64[]
            ys = Float64[]
            for v in sort!(unique(vcat(collect(range(f.low, f.high; length = 101)), center[i])))
                row = copy(center)
                row[i] = v
                scale = (1.0 - v) / s_other
                for j in mix_idx
                    j == i && continue
                    row[j] = center[j] * scale
                end
                (feasible === nothing || feasible(row)) || continue
                push!(xs, v)
                push!(ys, variance(row))
            end
            length(xs) >= 2 || continue
            push!(profiles, Dict("name" => f.name, "x" => xs, "y" => ys, "fixed_settings" => fixed_strings))
        end
    end
    # Reproducible FDS sample. It describes the continuous region rather than
    # over-weighting its boundary with a coarse equally spaced grid.
    rng = QFStats.Random.MersenneTwister(321)
    if region === nothing
        region = has_mixture ? QFStats._region_rows(factors; max_points = 2048, rng = rng) :
            [Float64[f.kind == :continuous ? 2rand(rng)-1 :
                     QFStats._is_passive(f) ? 0.0 :
                     rand(rng, 1:max(1, length(f.levels))) for f in factors] for _ in 1:2048]
    end
    quantiles = sort!(variance.(region))
    keep = unique(round.(Int, range(1, length(quantiles); length = 101)))
    average = if feasible !== nothing || has_mixture || !isempty(possible_terms)
        sum(quantiles) / length(quantiles)
    else
        bases = Vector{Int}[]
        for term in res.terms
            expanded = [zeros(Int, k)]
            for (fi, power) in zip(term.factors, term.powers)
                power == 0 && continue
                if factors[fi].kind == :continuous
                    for b in expanded; b[fi] = power; end
                else
                    expanded = [vcat(b[1:fi-1], level, b[fi+1:end]) for b in expanded for level in 1:max(0, length(factors[fi].levels)-1)]
                end
            end
            append!(bases, expanded)
        end
        p = length(bases)
        moments = ones(p, p)
        for a in 1:p, b in 1:p, i in 1:k
            x = bases[a][i]; y = bases[b][i]
            moment = if factors[i].kind == :continuous
                isodd(x+y) ? 0.0 : 1/(x+y+1)
            elseif x == 0 && y == 0
                1.0
            elseif x == 0 || y == 0
                0.0
            else
                (x == y ? 2.0 : 1.0) / max(1, length(factors[i].levels))
            end
            moments[a,b] *= moment
        end
        QFStats.LinearAlgebra.tr(V * moments)
    end
    return Dict("average" => average, "profiles" => profiles,
        "profile_values" => fixed_strings,
        "profile_variance" => variance(center),
        "fds" => Dict("x" => (keep .- 1) ./ max(1, length(quantiles) - 1), "y" => quantiles[keep]))
end
