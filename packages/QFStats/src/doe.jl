# ---------------------------------------------------------------------------
# Design of experiments — construction and evaluation (P2 item 9, pass 1)
#
# Observed script grammar (Samples): DOE(Full Factorial Design | Screening
# Design | Response Surface Design | Custom Design | Evaluate Design, {
#   Add Response(Maximize | Minimize | Match Target | None, "Y", lo, hi, importance),
#   Add Factor(Continuous, lo, hi, "X", changes) / Add Factor(Continuous, {lo, hi}, "X", 0)
#   / Add Factor(Categorical, {"a", "b"}, "X", 0) / Add Factor(Blocking, runs, "B"),
#   Add Term({i, 0}) (intercept), Add Term({i, 1}), Add Term({i, 1}, {j, 1}), Add Term({i, 2}),
#   Add Alias Term(...), Set Random Seed(n), Number of Starts(k), Set Sample Size(n),
#   Optimality Criterion(Make D-Optimal Design | Make I-Optimal Design), Make Design(choice),
#   Center Points(n), Replicates(r), Set Axial Choice(k), Set Run Order(Randomize | Sort Left
#   to Right | Keep the Same), Simulate Responses(0), Save X Matrix(0), Make Table }).
# Tables carry a "Pattern" column ("++−−−"), factor columns with Coding, and
# the "DOE Dialog" / "Model" / "Evaluate Design" scripts. Evaluate Design
# reports Design Diagnostics (D / G / A Efficiency, Average Variance of
# Prediction), Power Analysis (Anticipated Coefficient, Anticipated RMSE,
# Significance Level), Estimation Efficiency (Fractional Increase in CI
# Length, Relative Std Error of Estimate), Alias Matrix, Color Map On
# Correlations, Confounding Pattern / Aliasing of Effects.
# The 8-run 2^(5-2) reference design has the pattern set
# {++−−−, −++−+, +−+−−, −+−+−, −−++−, −−−−+, +++++, +−−++} ⇒ generators
# D = ABC, E = BC (Observed); the rest of the generator catalog is the
# standard minimum-aberration one (Inferred), as are the Plackett-Burman
# generating rows, the Box-Behnken blocks, the axial-value formulas and the
# coordinate-exchange details.
# ---------------------------------------------------------------------------

# Specifications ------------------------------------------------------------------

"""
    DOEFactor

A design factor: `:continuous` (low/high, optional explicit `levels`),
`:categorical` (levels), `:blocking` (runs per block in `block_size`) or
`:discrete_numeric` (numeric levels). `changes` is `:easy`, `:hard` or
`:very_hard` (0 / 1 / 2 in the reference scripts).
"""
Base.@kwdef struct DOEFactor
    name::String
    kind::Symbol
    low::Float64 = -1.0
    high::Float64 = 1.0
    levels::Vector{String} = String[]
    block_size::Int = 0
    changes::Symbol = :easy
end

continuous_factor(name, low::Real, high::Real; changes::Symbol = :easy) =
    DOEFactor(name = string(name), kind = :continuous, low = Float64(low), high = Float64(high), changes = changes)
function continuous_factor(name, levels::AbstractVector{<:Real}; changes::Symbol = :easy)
    length(levels) >= 2 || throw(ArgumentError("A continuous factor needs at least 2 levels."))
    lv = sort(Float64.(levels))
    return DOEFactor(name = string(name), kind = :continuous, low = lv[1], high = lv[end],
                     levels = string.(lv), changes = changes)
end
categorical_factor(name, levels; changes::Symbol = :easy) =
    (length(levels) >= 2 || throw(ArgumentError("A categorical factor needs at least 2 levels."));
     DOEFactor(name = string(name), kind = :categorical, levels = String[string(l) for l in levels], changes = changes))
blocking_factor(name, runs_per_block::Integer) =
    (runs_per_block >= 1 || throw(ArgumentError("runs per block must be positive."));
     DOEFactor(name = string(name), kind = :blocking, block_size = Int(runs_per_block)))
discrete_numeric_factor(name, values::AbstractVector{<:Real}) =
    (length(values) >= 2 || throw(ArgumentError("A discrete numeric factor needs at least 2 values."));
     DOEFactor(name = string(name), kind = :discrete_numeric, low = Float64(minimum(values)),
               high = Float64(maximum(values)), levels = string.(sort(Float64.(values)))))
function mixture_factor(name, low::Real = 0.0, high::Real = 1.0; changes::Symbol = :easy)
    (isfinite(low) && isfinite(high) && 0.0 <= low < high <= 1.0 + 1e-9) ||
        throw(ArgumentError("Mixture factor bounds must satisfy 0 <= low < high <= 1."))
    return DOEFactor(name = string(name), kind = :mixture, low = Float64(low), high = Float64(high), changes = changes)
end
constant_factor(name, value = 0.0) =
    DOEFactor(name = string(name), kind = :constant, low = value isa Real ? Float64(value) : NaN,
              high = value isa Real ? Float64(value) : NaN, levels = [string(value)])
uncontrolled_factor(name, low::Real = -1.0, high::Real = 1.0) =
    DOEFactor(name = string(name), kind = :uncontrolled, low = Float64(low), high = Float64(high))

_nlevels(f::DOEFactor) = f.kind in (:continuous, :mixture) ? max(2, length(f.levels)) :
                         f.kind in (:blocking, :constant, :uncontrolled) ? max(length(f.levels), 0) : length(f.levels)
_is_cont(f::DOEFactor) = f.kind in (:continuous, :mixture)
_is_nominal(f::DOEFactor) = f.kind in (:categorical, :blocking, :discrete_numeric)
_is_passive(f::DOEFactor) = f.kind in (:constant, :uncontrolled)

"""
    DOEResponse / doe_response(name; goal = :maximize, lower, upper, importance)
"""
Base.@kwdef struct DOEResponse
    name::String
    goal::Symbol = :maximize
    lower::Float64 = NaN
    upper::Float64 = NaN
    importance::Float64 = NaN
end
function doe_response(name; goal::Symbol = :maximize, lower::Real = NaN, upper::Real = NaN, importance::Real = NaN)
    goal in (:maximize, :minimize, :match_target, :none) || throw(ArgumentError("goal must be :maximize, :minimize, :match_target or :none."))
    return DOEResponse(name = string(name), goal = goal, lower = Float64(lower), upper = Float64(upper), importance = Float64(importance))
end

"""
    ModelTerm

`factors[i]` raised to `powers[i]`, multiplied; the intercept is
`ModelTerm([1], [0])` (the reference's `Add Term({1, 0})`).
"""
struct ModelTerm
    factors::Vector{Int}
    powers::Vector{Int}
    scheffe::Bool
end
ModelTerm(factors, powers) = ModelTerm(factors, powers, false)
scheffe_cubic(first::Integer, second::Integer) = ModelTerm([first, second], [1, 1], true)
function _scheffe_value(term, row)
    first, second = term.factors
    return row[first] * row[second] * (row[first] - row[second])
end
intercept_term() = ModelTerm([1], [0])
main_effect(i::Integer) = ModelTerm([Int(i)], [1])
interaction(i::Integer, j::Integer) = ModelTerm([Int(i), Int(j)], [1, 1])
quadratic(i::Integer) = ModelTerm([Int(i)], [2])
_is_intercept(t::ModelTerm) = all(==(0), t.powers)

"""
    main_effects_model(k) / interactions_model(k) / rsm_model(k, factors)

Term lists: intercept + main effects; + all two-factor interactions; + squares
of the continuous factors (response surface).
"""
main_effects_model(k::Integer) = vcat([intercept_term()], [main_effect(i) for i in 1:k])
interactions_model(k::Integer) = vcat(main_effects_model(k), [interaction(i, j) for i in 1:k for j in (i + 1):k])
rsm_model(factors::AbstractVector{DOEFactor}) =
    vcat(interactions_model(length(factors)), [quadratic(i) for i in eachindex(factors) if factors[i].kind === :continuous])

function term_label(t::ModelTerm, factors::AbstractVector{DOEFactor})
    _is_intercept(t) && return "Intercept"
    if t.scheffe
        first, second = (factors[index].name for index in t.factors)
        return "$first*$second*($first-$second)"
    end
    parts = String[]
    for (f, p) in zip(t.factors, t.powers)
        for _ in 1:p
            push!(parts, factors[f].name)
        end
    end
    return join(parts, "*")
end

# Coding ------------------------------------------------------------------------------------

# coded value(s) of one factor setting: continuous → scalar in [-1, 1];
# mixture → natural proportion in [low, high]; nominal → effect-coded vector
_code_cont(f::DOEFactor, v::Real) = f.kind === :mixture ? Float64(v) : (f.high == f.low ? 0.0 : 2 * (v - f.low) / (f.high - f.low) - 1)
_decode_cont(f::DOEFactor, c::Real) = f.kind === :mixture ? Float64(c) : (f.low + (c + 1) / 2 * (f.high - f.low))

function _effect_code(k::Int, level::Int)
    v = zeros(k - 1)
    level == k ? (v .= -1.0) : (v[level] = 1.0)
    return v
end

# A design row is stored as a vector of "settings": Float64 coded value for
# continuous factors, Int level index for nominal ones.
function _term_value(t::ModelTerm, factors, row::Vector{Float64})
    _is_intercept(t) && return [1.0]
    t.scheffe && return [_scheffe_value(t, row)]
    v = [1.0]
    for (fi, p) in zip(t.factors, t.powers)
        f = factors[fi]
        if _is_cont(f)
            v .*= row[fi]^p
        else
            p == 1 || throw(ArgumentError("Nominal factor $(f.name) cannot carry a power other than 1."))
            code = _effect_code(_nlevels(f), Int(row[fi]))
            v = [a * b for a in v for b in code]
        end
    end
    return v
end

function _term_names(t::ModelTerm, factors)
    _is_intercept(t) && return ["Intercept"]
    if t.scheffe
        length(unique(t.factors)) == 2 && length(t.factors) == 2 &&
            all(index -> factors[index].kind === :mixture, t.factors) ||
            throw(ArgumentError("Scheffe Cubic requires two different mixture factors."))
        return [term_label(t, factors)]
    end
    names = [""]
    for (fi, p) in zip(t.factors, t.powers)
        f = factors[fi]
        piece = _is_cont(f) ? [join(fill(f.name, p), "*")] :
                              ["$(f.name)[$(f.levels[l])]" for l in 1:_nlevels(f) - 1]
        names = [isempty(a) ? b : a * "*" * b for a in names for b in piece]
    end
    return names
end

"""
    model_matrix(rows, factors, terms) -> (X, names)

Coded model matrix of a design (`rows` as returned in `DesignResult.rows`).
"""
function _term_width(t::ModelTerm, factors)
    _is_intercept(t) && return 1
    w = 1
    for (fi, p) in zip(t.factors, t.powers)
        f = factors[fi]
        if !_is_cont(f)
            p == 1 || throw(ArgumentError("Nominal factor $(f.name) cannot carry a power other than 1."))
            w *= _nlevels(f) - 1
        end
    end
    return w
end

function _write_term_value!(out::AbstractVector{Float64}, offset::Int, t::ModelTerm,
                            factors, row::Vector{Float64},
                            buf1::Vector{Float64}, buf2::Vector{Float64})
    if _is_intercept(t)
        @inbounds out[offset] = 1.0
        return offset + 1
    elseif t.scheffe
        out[offset] = _scheffe_value(t, row)
        return offset + 1
    end
    len = 1
    @inbounds buf1[1] = 1.0
    for (fi, p) in zip(t.factors, t.powers)
        f = factors[fi]
        if _is_cont(f)
            val = @inbounds row[fi]^p
            @inbounds for j in 1:len
                buf1[j] *= val
            end
        else
            p == 1 || throw(ArgumentError("Nominal factor $(f.name) cannot carry a power other than 1."))
            k = _nlevels(f)
            lvl = Int(@inbounds row[fi])
            m = k - 1
            if length(buf2) < len * m
                resize!(buf2, len * m)
            end
            idx = 0
            @inbounds for j in 1:len
                aj = buf1[j]
                if lvl == k
                    for _ in 1:m
                        idx += 1
                        buf2[idx] = -aj
                    end
                else
                    for c in 1:m
                        idx += 1
                        buf2[idx] = (c == lvl) ? aj : 0.0
                    end
                end
            end
            len = idx
            if length(buf1) < len
                resize!(buf1, len)
            end
            @inbounds for j in 1:len
                buf1[j] = buf2[j]
            end
        end
    end
    @inbounds for j in 1:len
        out[offset + j - 1] = buf1[j]
    end
    return offset + len
end

function _fill_model_row!(X::Matrix{Float64}, r::Int, factors, terms::AbstractVector{ModelTerm},
                          row::Vector{Float64}, rowbuf::Vector{Float64},
                          buf1::Vector{Float64}, buf2::Vector{Float64})
    off = 1
    for t in terms
        off = _write_term_value!(rowbuf, off, t, factors, row, buf1, buf2)
    end
    @inbounds for j in eachindex(rowbuf)
        X[r, j] = rowbuf[j]
    end
    return nothing
end

function model_matrix(rows::Vector{Vector{Float64}}, factors, terms::AbstractVector{ModelTerm})
    names = String[]
    for t in terms
        append!(names, _term_names(t, factors))
    end
    ncols = length(names)
    X = Matrix{Float64}(undef, length(rows), ncols)
    rowbuf = Vector{Float64}(undef, ncols)
    buf1 = Vector{Float64}(undef, max(ncols, 8))
    buf2 = Vector{Float64}(undef, max(ncols, 8))
    for (i, r) in enumerate(rows)
        _fill_model_row!(X, i, factors, terms, r, rowbuf, buf1, buf2)
    end
    return X, names
end

# Results and tables ---------------------------------------------------------------------------

"""
    DesignResult

A constructed design: `rows` (coded settings), `patterns`, the `table` with
the factor columns in natural units, a "Pattern" column, the empty response
columns and the "DOE Dialog" / "Model" table scripts; `terms` is the model
the design was built for; `info` holds type-specific details (resolution,
generators, aliasing, axial value, efficiencies …).
"""
Base.@kwdef struct DesignResult
    kind::Symbol
    label::String
    factors::Vector{DOEFactor}
    responses::Vector{DOEResponse}
    terms::Vector{ModelTerm}
    rows::Vector{Vector{Float64}}
    patterns::Vector{String}
    table::DataTable
    script::String
    model_script::String
    info::Dict{Symbol,Any}
end

const _PAT_MINUS = "−"

function _pattern(factors, row::Vector{Float64}; axial = NaN)
    io = IOBuffer()
    for (i, f) in enumerate(factors)
        if f.kind === :mixture
            print(io, round(row[i]; digits = 2))
        elseif f.kind === :continuous
            c = row[i]
            s = c == -1 ? _PAT_MINUS : c == 1 ? "+" : c == 0 ? "0" :
                (!isnan(axial) && isapprox(abs(c), axial; atol = 1e-9)) ? (c < 0 ? "a" : "A") :
                string(round(c; digits = 2))
            print(io, s)
        elseif f.kind === :constant
            print(io, "C")
        elseif f.kind === :uncontrolled
            print(io, "U")
        else
            print(io, Int(row[i]))
        end
    end
    return String(take!(io))
end

function _natural(f::DOEFactor, c::Float64)
    f.kind === :mixture && return c
    f.kind === :continuous && return _decode_cont(f, c)
    f.kind === :blocking && return Int(c)
    f.kind === :constant && return isempty(f.levels) ? f.low : (isnan(f.low) ? f.levels[1] : f.low)
    f.kind === :uncontrolled && return missing
    f.kind === :discrete_numeric && return parse(Float64, f.levels[Int(c)])
    return f.levels[Int(c)]
end

function _run_permutation(rows, order::Symbol, seed)
    order in (:randomize, :sort_left_to_right, :sort_right_to_left, :keep_the_same) ||
        throw(ArgumentError("run_order must be :randomize, :sort_left_to_right, :sort_right_to_left or :keep_the_same."))
    return if order === :randomize
        rng = seed === nothing ? Random.default_rng() : Random.MersenneTwister(seed)
        Random.randperm(rng, length(rows))
    elseif order === :sort_left_to_right
        sortperm(rows)
    elseif order === :sort_right_to_left
        sortperm(rows; by = reverse)
    else
        collect(eachindex(rows))
    end
end

function _run_order!(rows::Vector{Vector{Float64}}, patterns::Vector{String}, order::Symbol, seed)
    perm = _run_permutation(rows, order, seed)
    return rows[perm], patterns[perm]
end

function _design_column_groups!(table::DataTable)
    design = get(table.metadata, "doe", nothing)
    design isa AbstractDict || return
    haskey(table.metadata, "desktop_column_groups") && return
    names = Set(column_names(table))
    for (key, label) in (("factors", "Factors"), ("responses", "Responses"))
        entries = get(design, key, nothing)
        entries isa AbstractVector || continue
        members = String[entry["name"] for entry in entries if entry isa AbstractDict && get(entry, "name", nothing) in names]
        QFData._add_column_group!(table.metadata, label, members)
    end
end

function _design_table(name::String, factors, responses, rows, patterns, script, model_script)
    cols = Column[]
    push!(cols, Column("Pattern", patterns))
    for (i, f) in enumerate(factors)
        vals = Any[_natural(f, r[i]) for r in rows]
        if f.kind === :mixture
            props = ColumnProperty[DesignRole("Mixture"), Coding(f.low, f.high)]
            c = Column(f.name, Float64[Float64(v) for v in vals]; properties = props)
        elseif f.kind === :continuous
            props = ColumnProperty[DesignRole("Continuous")]
            c = Column(f.name, Float64[Float64(v) for v in vals]; properties = props)
        elseif f.kind === :discrete_numeric
            props = ColumnProperty[DesignRole("Discrete Numeric")]
            c = Column(f.name, Float64[Float64(v) for v in vals]; properties = props)
        elseif f.kind === :blocking
            props = ColumnProperty[DesignRole("Blocking")]
            c = Column(f.name, Int[Int(v) for v in vals]; properties = props)
        elseif f.kind === :constant
            props = ColumnProperty[DesignRole("Constant")]
            if !isnan(f.low)
                c = Column(f.name, fill(f.low, length(rows)); properties = props)
            else
                c = Column(f.name, fill(isempty(f.levels) ? "" : f.levels[1], length(rows)); properties = props)
            end
        elseif f.kind === :uncontrolled
            props = ColumnProperty[DesignRole("Uncontrolled")]
            c = Column(f.name, Vector{Union{Missing,Float64}}(missing, length(rows)); properties = props)
        else
            props = ColumnProperty[DesignRole("Categorical")]
            c = Column(f.name, String[String(v) for v in vals]; properties = props)
        end
        push!(cols, c)
    end
    for r in responses
        rprops = ColumnProperty[]
        gmap = Dict(:maximize => "Maximize", :minimize => "Minimize", :match_target => "Match Target", :none => "None")
        if isfinite(r.lower) && isfinite(r.upper) && r.lower < r.upper
            push!(rprops, ResponseLimits(goal = get(gmap, r.goal, "Maximize"),
                                         lower = r.lower, middle = 0.5 * (r.lower + r.upper), upper = r.upper,
                                         importance = isfinite(r.importance) ? r.importance : nothing))
        end
        push!(cols, Column(r.name, Vector{Union{Missing,Float64}}(missing, length(rows)); properties = rprops))
    end
    dt = DataTable(name; columns = cols)
    for f in factors
        # The design matrix effect-codes discrete numeric levels, just as it
        # does categorical levels. Preserve that model when a saved DOE script
        # recreates the table and its Fit Model script is later run.
        f.kind in (:blocking, :discrete_numeric) && set_modeling_type!(dt, f.name, :Nominal)
    end
    push!(dt.table_scripts, TableScript("DOE Dialog", script))
    push!(dt.table_scripts, TableScript("Model", model_script))
    dt.metadata["doe"] = Dict{String,Any}(
        "factors" => [Dict("name" => f.name, "kind" => string(f.kind),
                           "low" => isnan(f.low) ? nothing : f.low,
                           "high" => isnan(f.high) ? nothing : f.high,
                           "levels" => f.levels, "block_size" => f.block_size,
                           "changes" => string(f.changes)) for f in factors],
        "responses" => [Dict("name" => r.name, "goal" => string(r.goal), "lower" => r.lower,
                             "upper" => r.upper, "importance" => r.importance) for r in responses])
    _design_column_groups!(dt)
    return dt
end

# Script generation (the observed grammar) --------------------------------------------------------

_goal_name(g::Symbol) = Dict(:maximize => "Maximize", :minimize => "Minimize", :match_target => "Match Target", :none => "None")[g]
_num(x) = isnan(x) ? "." : (isinteger(x) ? string(Int(x)) : string(x))
_changes_code(c::Symbol) = c === :easy ? 0 : c === :hard ? 1 : 2

function _response_script(r::DOEResponse)
    return "Add Response($(_goal_name(r.goal)), \"$(r.name)\", $(_num(r.lower)), $(_num(r.upper)), $(_num(r.importance)))"
end
function _factor_script(f::DOEFactor; list_levels::Bool = false)
    if f.kind === :continuous
        if list_levels || length(f.levels) > 2
            lv = isempty(f.levels) ? [_num(f.low), _num(f.high)] : f.levels
            return "Add Factor(Continuous, {" * join(lv, ", ") * "}, \"$(f.name)\", $(_changes_code(f.changes)))"
        end
        return "Add Factor(Continuous, $(_num(f.low)), $(_num(f.high)), \"$(f.name)\", $(_changes_code(f.changes)))"
    elseif f.kind === :categorical
        return "Add Factor(Categorical, {" * join(["\"$l\"" for l in f.levels], ", ") * "}, \"$(f.name)\", $(_changes_code(f.changes)))"
    elseif f.kind === :blocking
        return "Add Factor(Blocking, $(f.block_size), \"$(f.name)\")"
    elseif f.kind === :mixture
        return "Add Factor(Mixture, $(_num(f.low)), $(_num(f.high)), \"$(f.name)\", $(_changes_code(f.changes)))"
    elseif f.kind === :constant
        vstr = isnan(f.low) ? "\"$(isempty(f.levels) ? "" : f.levels[1])\"" : _num(f.low)
        return "Add Factor(Constant, $vstr, \"$(f.name)\")"
    elseif f.kind === :uncontrolled
        return "Add Factor(Uncontrolled, $(_num(f.low)), $(_num(f.high)), \"$(f.name)\")"
    end
    return "Add Factor(Discrete Numeric, {" * join(f.levels, ", ") * "}, \"$(f.name)\", $(_changes_code(f.changes)))"
end
function _term_script(term::ModelTerm, directive = "Add Term")
    args = term.scheffe ? "Scheffe Cubic($(join(term.factors, ", ")))" :
        join(["{$factor, $power}" for (factor, power) in zip(term.factors, term.powers)], ", ")
    return "$directive($args)"
end
_order_name(o::Symbol) = Dict(:randomize => "Randomize", :sort_left_to_right => "Sort Left to Right",
                              :sort_right_to_left => "Sort Right to Left", :keep_the_same => "Keep the Same")[o]

function _doe_script(kind::String, responses, factors, directives::Vector{String}; list_levels = false)
    parts = vcat([_response_script(r) for r in responses], [_factor_script(f; list_levels = list_levels) for f in factors], directives)
    return "DOE($kind, {" * join(parts, ", ") * "})"
end

function model_script(factors, terms::AbstractVector{ModelTerm}, responses; rs::Bool = false)
    effects = String[]
    has_intercept = any(_is_intercept, terms)
    for t in terms
        _is_intercept(t) && continue
        parts = String[]
        for (f, p) in zip(t.factors, t.powers), _ in 1:p
            push!(parts, QFData._colref(factors[f].name))
        end
        e = join(parts, " * ")
        t.scheffe && (e *= " * ($(parts[1]) - $(parts[2]))")
        if length(parts) == 1
            f1 = factors[t.factors[1]]
            rs && f1.kind === :continuous && (e *= " & RS")
            f1.kind === :mixture && (e *= " & Mixture")
        end
        push!(effects, e)
    end
    ys = join([QFData._colref(r.name) for r in responses], ", ")
    no_int = has_intercept ? "" : ", No Intercept(1)"
    return "Fit Model(Effects(" * join(effects, ", ") * "), Y(" * ys * ")" * no_int * ", Personality(\"Standard Least Squares\"))"
end

"""
    design_script(kind, responses, factors, terms; directives = String[]) -> String

The `DOE(<kind>, { … })` statement of the reference grammar (the "DOE Dialog" script): the response
and factor definitions, the model terms (`Add Term`), any directives, then `Make Table`.
"""
function design_script(kind::AbstractString, responses, factors, terms::AbstractVector{ModelTerm};
                       directives::AbstractVector{<:AbstractString} = String[])
    return _doe_script(String(kind), responses, factors,
                       vcat(String[_term_script(t) for t in terms], String[String(d) for d in directives],
                            ["Make Table"]))
end

"""
    code_value(f::DOEFactor, v) -> Float64

The coded setting of a natural value: [−1, 1] for continuous factors (low → −1, high → 1), the level
index for categorical and discrete numeric factors, the block number for blocking factors.
"""
function code_value(f::DOEFactor, v)
    if _is_cont(f)
        v isa Real || throw(ArgumentError("Factor $(f.name) needs a numeric value, got $(repr(v))."))
        return _code_cont(f, Float64(v))
    elseif f.kind === :blocking
        return Float64(v)
    end
    i = f.kind === :discrete_numeric ? findfirst(l -> parse(Float64, l) == Float64(v), f.levels) :
        findfirst(==(string(v)), f.levels)
    i === nothing && throw(ArgumentError("$(repr(v)) is not a level of factor $(f.name)."))
    return Float64(i)
end

# Full factorial --------------------------------------------------------------------------------------

function _factor_settings(f::DOEFactor)
    if _is_cont(f)
        isempty(f.levels) && return [-1.0, 1.0]
        return Float64[_code_cont(f, parse(Float64, l)) for l in f.levels]
    end
    return Float64.(1:_nlevels(f))
end

"""
    full_factorial_design(factors; responses = [], center_points = 0, replicates = 0,
                          run_order = :randomize, seed = nothing, name = "Full Factorial") -> DesignResult

Every combination of the factor levels (continuous factors at low / high or
their explicit levels), `center_points` runs at the centre of the continuous
factors (per combination of the nominal levels), `replicates` extra copies of
the whole design, and the run order of the reference (`Set Run Order`).
"""
function _cartesian_rows(sets::Vector{Vector{Float64}})
    k = length(sets)
    k == 0 && return [Float64[]]
    n = 1
    for s in sets
        n *= length(s)
    end
    rows = Vector{Vector{Float64}}(undef, n)
    idx = 0
    cur = Vector{Float64}(undef, k)
    function _fill(d::Int)
        if d > k
            idx += 1
            rows[idx] = copy(cur)
            return
        end
        for v in sets[d]
            cur[d] = v
            _fill(d + 1)
        end
    end
    _fill(1)
    return rows
end

function full_factorial_design(factors::AbstractVector{DOEFactor}; responses = DOEResponse[],
                               center_points::Integer = 0, replicates::Integer = 0,
                               run_order::Symbol = :randomize, seed = nothing, name::String = "Full Factorial")
    isempty(factors) && throw(ArgumentError("At least one factor is needed."))
    any(f -> f.kind === :blocking, factors) && throw(ArgumentError("Blocking factors belong to the custom design."))
    sets = Vector{Float64}[_factor_settings(f) for f in factors]
    base = _cartesian_rows(sets)
    sort!(base)                                      # leftmost factor slowest (Sort Left to Right)
    rows = copy(base)
    if center_points > 0
        conts = [i for i in eachindex(factors) if _is_cont(factors[i])]
        isempty(conts) && throw(ArgumentError("Center points need a continuous factor."))
        noms = [i for i in eachindex(factors) if !_is_cont(factors[i])]
        nomsets = Vector{Float64}[Float64.(1:_nlevels(factors[i])) for i in noms]
        for combo in _cartesian_rows(nomsets), _ in 1:center_points
            r = zeros(length(factors))
            for (k, i) in enumerate(noms)
                r[i] = combo[k]
            end
            push!(rows, r)
        end
    end
    for _ in 1:replicates
        append!(rows, copy(base))
    end
    patterns = [_pattern(factors, r) for r in rows]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Make Design")
    center_points > 0 && push!(directives, "Center Points($center_points)")
    replicates > 0 && push!(directives, "Replicates($replicates)")
    push!(directives, "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Full Factorial Design", responses, factors, directives; list_levels = true)
    terms = interactions_model(length(factors))
    ms = model_script(factors, terms, responses)
    dt = _design_table(name, factors, responses, rows, patterns, script, ms)
    return DesignResult(kind = :full_factorial, label = join(string.(_nlevels.(factors)), "x") * " Factorial",
                        factors = collect(factors), responses = collect(responses), terms = terms, rows = rows,
                        patterns = patterns, table = dt, script = script, model_script = ms,
                        info = Dict{Symbol,Any}(:runs => length(rows), :center_points => center_points,
                                                :replicates => replicates))
end

# Screening designs ----------------------------------------------------------------------------------------

# Generator catalog: runs => (k => [words of the extra factors, as base-factor index sets]).
# Base factors are 1..m (m = log2 runs); extra factors get the listed words in order.
const _FF_GENERATORS = Dict{Int,Dict{Int,Vector{Vector{Int}}}}(
    8 => Dict(4 => [[1, 2, 3]], 5 => [[1, 2, 3], [2, 3]], 6 => [[1, 2, 3], [2, 3], [1, 3]],
              7 => [[1, 2, 3], [2, 3], [1, 3], [1, 2]]),
    16 => Dict(5 => [[1, 2, 3, 4]], 6 => [[1, 2, 3], [2, 3, 4]], 7 => [[1, 2, 3], [2, 3, 4], [1, 3, 4]],
               8 => [[2, 3, 4], [1, 3, 4], [1, 2, 3], [1, 2, 4]],
               9 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4]],
               10 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2]],
               11 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2], [1, 3]],
               12 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2], [1, 3], [1, 4]],
               13 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2], [1, 3], [1, 4], [2, 3]],
               14 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2], [1, 3], [1, 4], [2, 3], [2, 4]],
               15 => [[1, 2, 3], [2, 3, 4], [1, 3, 4], [1, 2, 4], [1, 2, 3, 4], [1, 2], [1, 3], [1, 4], [2, 3], [2, 4], [3, 4]]),
    32 => Dict(6 => [[1, 2, 3, 4, 5]], 7 => [[1, 2, 3, 4], [1, 2, 4, 5]], 8 => [[1, 2, 3], [1, 2, 4], [2, 3, 4, 5]],
               9 => [[2, 3, 4, 5], [1, 3, 4, 5], [1, 2, 4, 5], [1, 2, 3, 5]],
               10 => [[1, 2, 3, 4], [1, 2, 3, 5], [1, 2, 4, 5], [1, 3, 4, 5], [2, 3, 4, 5]],
               11 => [[1, 2, 3], [2, 3, 4], [3, 4, 5], [1, 3, 4], [1, 4, 5], [2, 4, 5]]),
    64 => Dict(7 => [[1, 2, 3, 4, 5, 6]], 8 => [[1, 2, 3, 4], [1, 2, 5, 6]], 9 => [[1, 2, 3, 4], [1, 3, 5, 6], [3, 4, 5, 6]],
               10 => [[2, 3, 4, 6], [1, 3, 4, 6], [1, 2, 4, 5], [1, 2, 3, 5, 6]],
               11 => [[3, 4, 5], [1, 2, 3, 4], [1, 2, 6], [2, 4, 5, 6], [1, 4, 5, 6]]))

const _PB_ROWS = Dict{Int,Vector{Int}}(
    12 => [1, 1, -1, 1, 1, 1, -1, -1, -1, 1, -1],
    20 => [1, 1, -1, -1, 1, 1, 1, 1, -1, 1, -1, 1, -1, -1, -1, -1, 1, 1, -1],
    24 => [1, 1, 1, 1, 1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1, -1, 1, -1, -1, -1, -1])

Base.@kwdef struct ScreeningChoice
    index::Int
    runs::Int
    type::String
    resolution::Union{Int,Nothing}
end

"""
    screening_designs(k) -> Vector{ScreeningChoice}

The reference Screening Design list for `k` two-level factors: fractional
factorials (ascending runs, with resolution), Plackett-Burman designs, then
the full factorial — `Make Design(index)` picks one.
"""
function screening_designs(k::Integer)
    k >= 2 || throw(ArgumentError("Screening designs need at least 2 factors."))
    out = ScreeningChoice[]
    for runs in (8, 16, 32, 64)
        runs > 2^k - 1 && break
        haskey(_FF_GENERATORS, runs) && haskey(_FF_GENERATORS[runs], k) || continue
        gens = _FF_GENERATORS[runs][k]
        push!(out, ScreeningChoice(index = 0, runs = runs, type = "Fractional Factorial", resolution = _resolution(gens, Int(log2(runs)))))
    end
    for runs in (12, 20, 24)                      # the smallest Plackett-Burman design that fits
        k <= runs - 1 || continue
        runs > 2^k && continue
        push!(out, ScreeningChoice(index = 0, runs = runs, type = "Plackett-Burman", resolution = 3))
        break
    end
    push!(out, ScreeningChoice(index = 0, runs = 2^k, type = "Full Factorial", resolution = nothing))
    return [ScreeningChoice(index = i, runs = c.runs, type = c.type, resolution = c.resolution) for (i, c) in enumerate(out)]
end

# defining relation: all products of generator words (each word = base indices ∪ the extra factor)
function _defining_words(gens::Vector{Vector{Int}}, m::Int)
    words = Vector{Int}[]
    g = length(gens)
    for mask in 1:(2^g - 1)
        w = Set{Int}()
        for j in 1:g
            (mask >> (j - 1)) & 1 == 1 || continue
            for f in vcat(gens[j], m + j)
                f in w ? delete!(w, f) : push!(w, f)
            end
        end
        push!(words, sort!(collect(w)))
    end
    return words
end
_resolution(gens, m) = minimum(length, _defining_words(gens, m))

"""
    aliasing(gens, m, k) -> Vector{Pair{String,Vector{String}}}

Aliases (up to two-factor interactions) of every main effect and two-factor
interaction given the generator words, as factor-letter labels.
"""
function _aliasing(gens::Vector{Vector{Int}}, m::Int, k::Int, names)
    words = _defining_words(gens, m)
    effects = vcat([[i] for i in 1:k], [[i, j] for i in 1:k for j in (i + 1):k])
    lab(e) = join(names[e], "*")
    out = Pair{String,Vector{String}}[]
    for e in effects
        al = String[]
        for w in words
            s = symdiff(Set(e), Set(w))
            (1 <= length(s) <= 2) && push!(al, lab(sort!(collect(s))))
        end
        push!(out, lab(e) => sort!(unique(al)))
    end
    return out
end

"""
    screening_design(factors; choice = 1, responses, run_order, seed, name) -> DesignResult

Two-level screening design `choice` from `screening_designs(k)`: a
fractional factorial from the generator catalog (with resolution, defining
relation and aliasing in `info`), a Plackett-Burman design, or the full
factorial.
"""
function screening_design(factors::AbstractVector{DOEFactor}; choice::Integer = 1, responses = DOEResponse[],
                          run_order::Symbol = :randomize, seed = nothing, name::String = "Screening Design")
    k = length(factors)
    all(f -> _is_cont(f) || _nlevels(f) == 2, factors) ||
        throw(ArgumentError("Screening designs need two-level factors."))
    choices = screening_designs(k)
    1 <= choice <= length(choices) || throw(ArgumentError("choice must lie in 1:$(length(choices))."))
    c = choices[choice]
    info = Dict{Symbol,Any}(:runs => c.runs, :type => c.type, :resolution => c.resolution, :choice => choice)
    rows = Vector{Float64}[]
    if c.type == "Full Factorial"
        for combo in Iterators.product(fill([-1.0, 1.0], k)...)
            push!(rows, collect(Float64, combo))
        end
        sort!(rows)
    elseif c.type == "Fractional Factorial"
        m = Int(log2(c.runs))
        gens = _FF_GENERATORS[c.runs][k]
        for combo in Iterators.product(fill([-1.0, 1.0], m)...)
            base = collect(Float64, combo)
            r = copy(base)
            for g in gens
                push!(r, prod(base[g]))
            end
            push!(rows, r)
        end
        sort!(rows)
        names = [f.name for f in factors]
        info[:generators] = [names[m + j] * " = " * join(names[g], "*") for (j, g) in enumerate(gens)]
        info[:defining_relation] = [join(names[w], "*") for w in _defining_words(gens, m)]
        info[:aliasing] = _aliasing(gens, m, k, names)
    else
        gen = _PB_ROWS[c.runs]
        n1 = c.runs - 1
        for s in 0:(n1 - 1)
            push!(rows, Float64[gen[mod(j - 1 - s, n1) + 1] for j in 1:k])
        end
        push!(rows, fill(-1.0, k))
    end
    # nominal two-level factors: map -1/+1 to level 1/2
    for r in rows, (i, f) in enumerate(factors)
        _is_cont(f) || (r[i] = r[i] < 0 ? 1.0 : 2.0)
    end
    patterns = [_pattern(factors, r) for r in rows]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Make Design($choice)", "Simulate Responses(0)", "Save X Matrix(0)",
          "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Screening Design", responses, factors, directives)
    terms = main_effects_model(k)
    ms = model_script(factors, terms, responses)
    dt = _design_table(name, factors, responses, rows, patterns, script, ms)
    return DesignResult(kind = :screening, label = c.type, factors = collect(factors), responses = collect(responses),
                        terms = terms, rows = rows, patterns = patterns, table = dt, script = script,
                        model_script = ms, info = info)
end

# Response surface designs ------------------------------------------------------------------------------------

const _BBD_TRIPLES = Dict(6 => [[1, 2, 4], [2, 3, 5], [3, 4, 6], [4, 5, 1], [5, 6, 2], [6, 1, 3]],
                          7 => [[1, 2, 4], [2, 3, 5], [3, 4, 6], [4, 5, 7], [5, 6, 1], [6, 7, 2], [7, 1, 3]])
const _UNIFORM_PRECISION_CP = Dict(2 => 5, 3 => 6, 4 => 7, 5 => 10, 6 => 15, 7 => 21, 8 => 28)

"""
    response_surface_design(factors; type = :ccd, axial = :rotatable, inscribe = false,
                            center_points = 3, responses, run_order, seed, name) -> DesignResult

Central composite (axial `:rotatable`, `:orthogonal`, `:on_face` or
`:uniform_precision`, optionally inscribed) or Box-Behnken (`type =
:box_behnken`, 3–7 factors) design for continuous factors; the model is the
full quadratic (`rsm_model`). Patterns mark axial runs with `a` / `A`.
"""
function response_surface_design(factors::AbstractVector{DOEFactor}; type::Symbol = :ccd, axial::Symbol = :rotatable,
                                 inscribe::Bool = false, center_points::Integer = 3, responses = DOEResponse[],
                                 run_order::Symbol = :randomize, seed = nothing, name::String = "Response Surface")
    all(_is_cont, factors) || throw(ArgumentError("Response surface designs need continuous factors."))
    k = length(factors)
    k >= 2 || throw(ArgumentError("Response surface designs need at least 2 factors."))
    rows = Vector{Float64}[]
    info = Dict{Symbol,Any}(:type => type)
    alpha = NaN
    if type === :ccd
        axial in (:rotatable, :orthogonal, :on_face, :uniform_precision) ||
            throw(ArgumentError("axial must be :rotatable, :orthogonal, :on_face or :uniform_precision."))
        nf = 2^k
        cp = axial === :uniform_precision ? get(_UNIFORM_PRECISION_CP, k, center_points) : Int(center_points)
        alpha = axial === :on_face ? 1.0 :
                axial === :orthogonal ? sqrt((sqrt(nf * (nf + 2k + cp)) - nf) / 2) : nf^(1 / 4)
        for combo in Iterators.product(fill([-1.0, 1.0], k)...)
            push!(rows, collect(Float64, combo))
        end
        sort!(rows)
        for i in 1:k, s in (-1.0, 1.0)
            r = zeros(k); r[i] = s * alpha
            push!(rows, r)
        end
        for _ in 1:cp
            push!(rows, zeros(k))
        end
        if inscribe
            rows = [r ./ alpha for r in rows]
        end
        info[:axial] = axial; info[:axial_value] = alpha; info[:inscribe] = inscribe; info[:center_points] = cp
        label = "Central Composite Design"
    elseif type === :box_behnken
        3 <= k <= 7 || throw(ArgumentError("Box-Behnken designs are available for 3 to 7 factors."))
        blocks = k <= 5 ? [[i, j] for i in 1:k for j in (i + 1):k] : _BBD_TRIPLES[k]
        for b in blocks
            for combo in Iterators.product(fill([-1.0, 1.0], length(b))...)
                r = zeros(k)
                for (t, i) in enumerate(b)
                    r[i] = combo[t]
                end
                push!(rows, r)
            end
        end
        for _ in 1:center_points
            push!(rows, zeros(k))
        end
        info[:center_points] = Int(center_points)
        label = "Box-Behnken"
    else
        throw(ArgumentError("type must be :ccd or :box_behnken."))
    end
    pat_alpha = inscribe ? 1.0 : alpha
    patterns = [_pattern(factors, r; axial = pat_alpha) for r in rows]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Make Design(1)")
    type === :ccd && push!(directives, "Set Axial Choice($(findfirst(==(axial), (:rotatable, :orthogonal, :on_face, :uniform_precision))))")
    push!(directives, "Center Points($(info[:center_points]))", "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Response Surface Design", responses, factors, directives)
    terms = rsm_model(collect(factors))
    ms = model_script(factors, terms, responses; rs = true)
    dt = _design_table(name, factors, responses, rows, patterns, script, ms)
    info[:runs] = length(rows)
    return DesignResult(kind = :response_surface, label = label, factors = collect(factors), responses = collect(responses),
                        terms = terms, rows = rows, patterns = patterns, table = dt, script = script,
                        model_script = ms, info = info)
end

# Custom (optimal) designs ----------------------------------------------------------------------------------

# candidate settings per factor for coordinate exchange and for the design region
function _candidates(f::DOEFactor; grid::Int = 5)
    f.kind === :mixture && return collect(range(f.low, f.high; length = grid))
    f.kind === :continuous && return collect(range(-1.0, 1.0; length = grid))
    _is_passive(f) && return [0.0]
    return Float64.(1:max(1, _nlevels(f)))
end

function _mixture_simplex_points(lo::Vector{Float64}, hi::Vector{Float64}, n_random::Int;
                                 rng = Random.MersenneTwister(1))
    m = length(lo)
    pts = Vector{Float64}[]
    if m <= 12
        verts = _extreme_vertices(lo, hi)
        append!(pts, verts)
        if !isempty(verts)
            push!(pts, sum(verts) ./ length(verts))
            nv = min(length(verts), 24)
            for i in 1:nv, j in (i + 1):nv
                push!(pts, 0.5 .* (verts[i] .+ verts[j]))
            end
        end
    end
    if n_random > 0
        A = ones(Float64, 1, m)
        b = [1.0]
        M = random_linearly_constrained_uniform(n_random, A, b, lo, hi, 1, 0, 0;
                                                warmup = 40, stride = 15,
                                                seed = rand(rng, 1:1_000_000))
        for r in 1:size(M, 1)
            push!(pts, collect(@view M[r, :]))
        end
    end
    return pts
end

function _region_rows(factors; grid::Int = 5, max_points::Int = 4096, rng = Random.MersenneTwister(1))
    k = length(factors)
    mix_idx = [i for i in eachindex(factors) if factors[i].kind === :mixture]
    blocks = [i for i in eachindex(factors) if factors[i].kind === :blocking]
    if !isempty(mix_idx)
        lo = Float64[factors[i].low for i in mix_idx]
        hi = Float64[factors[i].high for i in mix_idx]
        other_idx = [i for i in eachindex(factors) if !(factors[i].kind in (:blocking, :constant, :uncontrolled, :mixture))]
        sets = [_candidates(factors[i]; grid = grid) for i in other_idx]
        m = length(mix_idx)
        M = random_linearly_constrained_uniform(max_points, ones(Float64, 1, m), [1.0], lo, hi, 1, 0, 0;
                                                warmup = 40, stride = 15, seed = rand(rng, 1:1_000_000))
        rows = Vector{Vector{Float64}}(undef, max_points)
        for r in 1:max_points
            row = zeros(Float64, k)
            for (t, i) in enumerate(mix_idx)
                row[i] = M[r, t]
            end
            for (t, i) in enumerate(other_idx)
                row[i] = rand(rng, sets[t])
            end
            for i in blocks
                row[i] = 1.0
            end
            rows[r] = row
        end
        return rows
    end
    idx = [i for i in eachindex(factors) if !(factors[i].kind in (:blocking, :constant, :uncontrolled))]
    sets = [_candidates(factors[i]; grid = grid) for i in idx]
    total = isempty(sets) ? 1 : prod(length.(sets))
    rows = Vector{Float64}[]
    if total <= max_points
        for combo in (isempty(sets) ? ((),) : Iterators.product(sets...))
            r = zeros(k)
            for (t, i) in enumerate(idx)
                r[i] = combo[t]
            end
            for i in blocks
                r[i] = 1.0
            end
            push!(rows, r)
        end
    else
        for _ in 1:max_points
            r = zeros(k)
            for (t, i) in enumerate(idx)
                r[i] = rand(rng, sets[t])
            end
            for i in blocks
                r[i] = 1.0
            end
            push!(rows, r)
        end
    end
    return rows
end

function _xtx_logdet!(M::Matrix{Float64}, X::Matrix{Float64})
    LinearAlgebra.mul!(M, X', X)
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(M); check = false)
    LinearAlgebra.issuccess(F) || return -Inf
    s = 0.0
    @inbounds for i in 1:size(M, 1)
        s += log(M[i, i])
    end
    return 2.0 * s
end

_xtx_logdet(X::Matrix{Float64}) = _xtx_logdet!(Matrix{Float64}(undef, size(X, 2), size(X, 2)), X)

function _i_criterion!(Mbuf::Matrix{Float64}, Ibuf::Matrix{Float64}, X::Matrix{Float64}, M::Matrix{Float64})
    LinearAlgebra.mul!(Mbuf, X', X)
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Mbuf); check = false)
    LinearAlgebra.issuccess(F) || return Inf
    copyto!(Ibuf, M)
    LinearAlgebra.ldiv!(F, Ibuf)
    return LinearAlgebra.tr(Ibuf)
end

_i_criterion(X::Matrix{Float64}, M::Matrix{Float64}) =
    _i_criterion!(Matrix{Float64}(undef, size(X, 2), size(X, 2)),
                  Matrix{Float64}(undef, size(M, 1), size(M, 2)), X, M)

function _bayesian_logdet!(Mbuf::Matrix{Float64}, X::Matrix{Float64}, prior::LinearAlgebra.Diagonal{Float64,Vector{Float64}})
    LinearAlgebra.mul!(Mbuf, X', X)
    d = prior.diag
    @inbounds for i in eachindex(d)
        Mbuf[i, i] += d[i]
    end
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Mbuf); check = false)
    LinearAlgebra.issuccess(F) || return -Inf
    s = 0.0
    @inbounds for i in 1:size(Mbuf, 1)
        s += log(Mbuf[i, i])
    end
    return 2.0 * s
end

function _bayesian_logdet(X, prior)
    F = LinearAlgebra.cholesky(LinearAlgebra.Symmetric(X'X + prior); check = false)
    LinearAlgebra.issuccess(F) || return -Inf
    return 2sum(log, LinearAlgebra.diag(F.U))
end

function _bayesian_i_criterion!(Mbuf::Matrix{Float64}, Ibuf::Matrix{Float64},
                                X::Matrix{Float64}, M::Matrix{Float64},
                                prior::LinearAlgebra.Diagonal{Float64,Vector{Float64}})
    LinearAlgebra.mul!(Mbuf, X', X)
    d = prior.diag
    @inbounds for i in eachindex(d)
        Mbuf[i, i] += d[i]
    end
    F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Mbuf); check = false)
    LinearAlgebra.issuccess(F) || return Inf
    copyto!(Ibuf, M)
    LinearAlgebra.ldiv!(F, Ibuf)
    return LinearAlgebra.tr(Ibuf)
end

function _optimal_rows(factors, terms; runs::Integer, criterion::Symbol = :d,
                       starts::Integer = 10, seed = nothing, grid::Integer = 5,
                       alias_terms::AbstractVector{ModelTerm} = ModelTerm[],
                       possible_terms::AbstractVector{ModelTerm} = ModelTerm[],
                       prior_precision::Float64 = 1.0,
                       fixed_rows::Vector{Vector{Float64}} = Vector{Float64}[],
                       candidate_rows = nothing, region_rows = nothing,
                       feasible = nothing, coordinate_candidates = nothing)
    criterion in (:d, :i, :a, :alias, :bayesian_d, :bayesian_i) ||
        throw(ArgumentError("criterion must be :d, :i, :a, :alias, :bayesian_d or :bayesian_i."))
    is_bayes = criterion in (:bayesian_d, :bayesian_i) || !isempty(possible_terms)
    (isempty(terms) && (!is_bayes || isempty(possible_terms))) &&
        throw(ArgumentError("The model needs at least one term."))
    k = length(factors)
    mix_idx = [i for i in 1:k if factors[i].kind === :mixture]
    has_mixture = !isempty(mix_idx)
    if has_mixture
        length(mix_idx) >= 2 || throw(ArgumentError("A mixture design requires at least two mixture factors."))
        lo_sum = sum(factors[i].low for i in mix_idx)
        hi_sum = sum(factors[i].high for i in mix_idx)
        (lo_sum <= 1.0 + 1e-8 && hi_sum >= 1.0 - 1e-8) ||
            throw(ArgumentError("Mixture factor bounds are infeasible: sum(low) must be <= 1 and sum(high) must be >= 1."))
    elseif !is_bayes
        any(_is_intercept, terms) || throw(ArgumentError("Include the intercept term (Add Term({1, 0}))."))
    end
    starts >= 1 || throw(ArgumentError("starts must be positive."))
    runs > length(fixed_rows) || throw(ArgumentError("Specify at least one new run."))
    rng = seed === nothing ? Random.MersenneTwister() : Random.MersenneTwister(seed)
    cands = [_candidates(f; grid = grid) for f in factors]
    blocks = [i for i in 1:k if factors[i].kind === :blocking]
    passive = [i for i in 1:k if _is_passive(factors[i])]
    free = [i for i in 1:k if !(factors[i].kind in (:blocking, :constant, :uncontrolled))]
    non_mix_free = [i for i in free if factors[i].kind !== :mixture]
    # block assignment: consecutive runs per block
    function block_level(i, run)
        return Float64(fld(run - 1, factors[i].block_size) + 1)
    end
    for i in blocks
        nb = cld(Int(runs), factors[i].block_size)
        cands[i] = Float64.(1:nb)
    end
    # factor objects for coding need nominal level counts for blocks: patch levels
    facs = DOEFactor[f.kind === :blocking ?
                     DOEFactor(name = f.name, kind = :blocking, block_size = f.block_size,
                               levels = string.(1:cld(Int(runs), f.block_size))) : f for f in factors]
    p = sum(length(_term_names(t, facs)) for t in terms; init = 0)
    search_terms = is_bayes ? vcat(terms, possible_terms) : terms
    q = sum(length(_term_names(t, facs)) for t in search_terms; init = 0) - p
    prior = LinearAlgebra.Diagonal(vcat(zeros(p), fill(Float64(prior_precision), q)))
    runs >= p || throw(ArgumentError("runs ($runs) must be at least the number of necessary model parameters ($p)."))
    if candidate_rows !== nothing
        isempty(candidate_rows) && throw(ArgumentError("The constrained candidate region is empty."))
        all(row -> length(row) == k && all(isfinite, row), candidate_rows) ||
            throw(ArgumentError("Each candidate row must contain one finite coded value per factor."))
        feasible === nothing || all(feasible, candidate_rows) || throw(ArgumentError("A candidate run violates the factor constraints."))
    end
    feasible === nothing || all(feasible, fixed_rows) || throw(ArgumentError("A fixed run violates the factor constraints."))
    mix_pool = Vector{Float64}[]
    if has_mixture && candidate_rows === nothing
        lo_m = Float64[facs[i].low for i in mix_idx]
        hi_m = Float64[facs[i].high for i in mix_idx]
        mix_pool = _mixture_simplex_points(lo_m, hi_m, 160; rng = rng)
        isempty(mix_pool) && throw(ArgumentError("The mixture simplex region is empty."))
    end
    ncols_search = p + q
    Mreg = zeros(ncols_search, ncols_search)
    if criterion === :i || criterion === :bayesian_i
        reg = region_rows === nothing ? _region_rows(facs; grid = grid, rng = rng) : region_rows
        Xr, _ = model_matrix(reg, facs, search_terms)
        Mreg = Xr' * Xr ./ size(Xr, 1)
    elseif criterion === :a
        Mreg[LinearAlgebra.diagind(Mreg)] .= 1.0
    end
    Mbuf = Matrix{Float64}(undef, ncols_search, ncols_search)
    Ibuf = Matrix{Float64}(undef, ncols_search, ncols_search)
    Mmain = Matrix{Float64}(undef, max(p, 1), max(p, 1))
    rowbuf = Vector{Float64}(undef, ncols_search)
    buf1 = Vector{Float64}(undef, max(ncols_search, 8))
    buf2 = Vector{Float64}(undef, max(ncols_search, 8))
    reference = nothing
    if criterion === :alias
        isempty(alias_terms) && throw(ArgumentError("Alias optimality requires at least one alias term."))
        _, reference = _optimal_rows(factors, terms; runs, criterion = is_bayes ? :bayesian_d : :d,
            starts, seed, grid, possible_terms, prior_precision, fixed_rows, candidate_rows, region_rows,
            feasible, coordinate_candidates)
        baseline, _ = model_matrix(reference, facs, search_terms)
        limit = _bayesian_logdet!(Mbuf, baseline, prior) + ncols_search * log(0.95)
        aliases, _ = model_matrix(reference, facs, alias_terms)
        alias_row = zeros(size(aliases, 2))
        bias = zeros(ncols_search, size(aliases, 2))
    end
    function score(matrix, settings)
        if criterion === :alias
            LinearAlgebra.mul!(Mbuf, matrix', matrix)
            for index in eachindex(prior.diag)
                Mbuf[index, index] += prior.diag[index]
            end
            factorization = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Mbuf); check = false)
            LinearAlgebra.issuccess(factorization) || return -Inf
            determinant = 2sum(log, LinearAlgebra.diag(factorization.U))
            determinant < limit && return determinant - limit
            for index in eachindex(settings)
                _fill_model_row!(aliases, index, facs, alias_terms, settings[index], alias_row, buf1, buf2)
            end
            LinearAlgebra.mul!(bias, matrix', aliases)
            LinearAlgebra.ldiv!(factorization, bias)
            return inv(1.0 + sum(abs2, bias))
        elseif criterion in (:d, :bayesian_d)
            return is_bayes ? _bayesian_logdet!(Mbuf, matrix, prior) : _xtx_logdet!(Mbuf, matrix)
        end
        return is_bayes ? -_bayesian_i_criterion!(Mbuf, Ibuf, matrix, Mreg, prior) : -_i_criterion!(Mbuf, Ibuf, matrix, Mreg)
    end
    # Prepare bounded pool of candidate rows for fast mixture/constrained row exchange
    cand_pool = if has_mixture && candidate_rows !== nothing
        nc = length(candidate_rows)
        nc <= 200 ? candidate_rows : candidate_rows[Random.randperm(rng, nc)[1:200]]
    else
        nothing
    end
    function _make_start_row(r::Int)
        if candidate_rows !== nothing
            row = copy(rand(rng, candidate_rows))
            for i in blocks
                row[i] = block_level(i, r)
            end
            for i in passive
                row[i] = 0.0
            end
            return row
        elseif has_mixture
            row = zeros(Float64, k)
            mp = rand(rng, mix_pool)
            for (t, i) in enumerate(mix_idx)
                row[i] = mp[t]
            end
            for i in non_mix_free
                row[i] = rand(rng, cands[i])
            end
            for i in blocks
                row[i] = block_level(i, r)
            end
            return row
        else
            return Float64[i in blocks ? block_level(i, r) : i in passive ? 0.0 : rand(rng, cands[i]) for i in 1:k]
        end
    end
    function _try_mixture_moves!(X::Matrix{Float64}, rows::Vector{Vector{Float64}}, r::Int,
                                 obj_fn, cur::Float64)
        best_s = cur
        improved_here = false
        row_r = rows[r]
        orig = copy(row_r)
        best_row = copy(row_r)
        # 1. Pool exchange (either full free row from constrained cand_pool or mixture subvector from mix_pool)
        if cand_pool !== nothing
            for cand in cand_pool
                for i in free
                    row_r[i] = cand[i]
                end
                feasible === nothing || feasible(row_r) || continue
                _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
                s = obj_fn()
                if s > best_s + 1e-10
                    best_s = s
                    copyto!(best_row, row_r)
                    improved_here = true
                end
            end
            copyto!(row_r, best_row)
            _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
        elseif !isempty(mix_pool)
            for mp in mix_pool
                for (t, i) in enumerate(mix_idx)
                    row_r[i] = mp[t]
                end
                feasible === nothing || feasible(row_r) || continue
                _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
                s = obj_fn()
                if s > best_s + 1e-10
                    best_s = s
                    copyto!(best_row, row_r)
                    improved_here = true
                end
            end
            copyto!(row_r, best_row)
            _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
        end
        # 2. Pairwise simplex exchange along (a, b) keeping x_a + x_b constant
        nm = length(mix_idx)
        for ia in 1:nm, ib in (ia + 1):nm
            a = mix_idx[ia]; b = mix_idx[ib]
            xa0 = row_r[a]; xb0 = row_r[b]
            s_ab = xa0 + xb0
            lo_a = max(facs[a].low, s_ab - facs[b].high)
            hi_a = min(facs[a].high, s_ab - facs[b].low)
            hi_a > lo_a + 1e-12 || continue
            best_a = xa0
            for v in range(lo_a, hi_a; length = grid)
                row_r[a] = v
                row_r[b] = s_ab - v
                feasible === nothing || feasible(row_r) || continue
                _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
                s = obj_fn()
                if s > best_s + 1e-10
                    best_s = s
                    best_a = v
                    improved_here = true
                end
            end
            row_r[a] = best_a
            row_r[b] = s_ab - best_a
            _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
        end
        if !improved_here
            copyto!(row_r, orig)
            _fill_model_row!(X, r, facs, search_terms, row_r, rowbuf, buf1, buf2)
        end
        return best_s, improved_here
    end
    best_rows = Vector{Float64}[]
    best_score = -Inf
    for start in 1:starts
        rows = if start == 1 && reference !== nothing
            deepcopy(reference)
        else
            added = [_make_start_row(r) for r in length(fixed_rows)+1:runs]
            vcat(deepcopy(fixed_rows), added)
        end
        X, _ = model_matrix(rows, facs, search_terms)
        # A singular old design may need several coordinates to change before
        # it estimates the expanded model. Use a ridge objective only to find
        # a full-rank starting design, then optimize the unregularized criterion.
        main_X = @view X[:, 1:p]
        if p > 0 && LinearAlgebra.rank(main_X) < p
            function ridge_score()
                LinearAlgebra.mul!(Mmain, main_X', main_X)
                @inbounds for d in 1:p
                    Mmain[d, d] += 1e-8
                end
                F = LinearAlgebra.cholesky!(LinearAlgebra.Symmetric(Mmain); check = false)
                LinearAlgebra.issuccess(F) || return -Inf
                s = 0.0
                @inbounds for d in 1:p
                    s += log(Mmain[d, d])
                end
                return 2.0 * s
            end
            for _ in 1:5
                for r in length(fixed_rows)+1:runs
                    if has_mixture
                        _try_mixture_moves!(X, rows, r, ridge_score, ridge_score())
                    end
                    for i in non_mix_free
                        bestv, bests = rows[r][i], ridge_score()
                        values = coordinate_candidates === nothing ? cands[i] : coordinate_candidates(rows[r], i, cands[i])
                        for v in values
                            rows[r][i] = v
                            feasible === nothing || feasible(rows[r]) || continue
                            _fill_model_row!(X, r, facs, search_terms, rows[r], rowbuf, buf1, buf2)
                            s = ridge_score()
                            s > bests + 1e-10 && ((bestv, bests) = (v, s))
                        end
                        rows[r][i] = bestv
                        _fill_model_row!(X, r, facs, search_terms, rows[r], rowbuf, buf1, buf2)
                    end
                end
                LinearAlgebra.rank(main_X) == p && break
            end
            LinearAlgebra.rank(main_X) == p || continue
        end
        cur = score(X, rows)
        improved = true
        passes = 0
        while improved && passes < 50
            improved = false
            passes += 1
            for r in length(fixed_rows)+1:runs
                if has_mixture
                    cur_new, imp_m = _try_mixture_moves!(X, rows, r, () -> score(X, rows), cur)
                    if imp_m
                        cur = cur_new
                        improved = true
                    end
                end
                for i in non_mix_free
                    orig = rows[r][i]
                    bestv, bests = orig, cur
                    values = coordinate_candidates === nothing ? cands[i] : coordinate_candidates(rows[r], i, cands[i])
                    for v in values
                        v == orig && continue
                        rows[r][i] = v
                        feasible === nothing || feasible(rows[r]) || continue
                        _fill_model_row!(X, r, facs, search_terms, rows[r], rowbuf, buf1, buf2)
                        s = score(X, rows)
                        if s > bests + 1e-10
                            bestv, bests = v, s
                        end
                    end
                    rows[r][i] = bestv
                    _fill_model_row!(X, r, facs, search_terms, rows[r], rowbuf, buf1, buf2)
                    if bests > cur + 1e-10
                        cur = bests
                        improved = true
                    end
                end
            end
        end
        if cur > best_score
            best_score = cur
            best_rows = deepcopy(rows)
        end
    end
    isfinite(best_score) || throw(ArgumentError("No non-singular design was found; add runs or simplify the model."))
    return facs, best_rows
end

"""
    custom_design(factors, terms; runs, responses, criterion = :d, starts = 10, seed = nothing,
                  alias_terms = ModelTerm[], run_order = :keep_the_same, grid = 5, name) -> DesignResult

Coordinate-exchange optimal design for the model `terms`: D-optimal
(`criterion = :d`, maximizes |X'X|) or I-optimal (`:i`, minimizes the
average prediction variance over the design region). A-optimality (`:a`) minimizes
the trace of the coefficient covariance. Alias optimality (`:alias`) minimizes
the squared Frobenius norm of the alias matrix while retaining at least 95% of
the D efficiency of a reference search. Bayesian D (`:bayesian_d`)
maximizes |X'X + K| with `terms` required and `alias_terms` as possible effects;
K has zero precision for required coefficients and unit precision for possible
coefficients in the coded basis (relative to error variance). The prior supports
more possible coefficients than runs while required effects remain estimable.
Uses `starts` random starts from `seed`; blocking factors are assigned in order
with their runs per block. `info` carries ordinary required-model diagnostics
from `evaluate_design`; these are not Bayesian efficiencies.

For a constrained region, `candidate_rows` supplies feasible coded starting
points, `feasible(row)` validates every exchange, and
`coordinate_candidates(row, i, defaults)` can add the region's boundary
intersections. `region_rows` supplies the integration region for I-optimality
and later evaluations; it must represent the intended region's measure.
`fixed_rows` are included in `runs` and never exchanged.
"""
function custom_design(factors::AbstractVector{DOEFactor}, terms::AbstractVector{ModelTerm}; runs::Integer,
                       responses = DOEResponse[], criterion::Symbol = :d, starts::Integer = 10, seed = nothing,
                       alias_terms::AbstractVector{ModelTerm} = ModelTerm[],
                       possible_terms::AbstractVector{ModelTerm} = ModelTerm[],
                       prior_precision::Float64 = 1.0,
                       run_order::Symbol = :keep_the_same,
                       grid::Integer = 5, name::String = "Custom Design",
                       fixed_rows::Vector{Vector{Float64}} = Vector{Float64}[],
                       candidate_rows = nothing, region_rows = nothing,
                       feasible = nothing, coordinate_candidates = nothing)
    eff_possible = isempty(possible_terms) && criterion === :bayesian_d ? alias_terms : possible_terms
    eff_criterion = isempty(possible_terms) ? criterion :
        criterion === :i ? :bayesian_i : criterion === :d ? :bayesian_d : criterion
    facs, rows = _optimal_rows(factors, terms; runs, criterion = eff_criterion, starts, seed, grid,
        alias_terms, possible_terms = eff_possible, prior_precision = prior_precision,
        fixed_rows, candidate_rows, region_rows, feasible, coordinate_candidates)
    patterns = [_pattern(facs, r) for r in rows]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Number of Starts($starts)")
    append!(directives, [_term_script(t) for t in terms])
    append!(directives, [_term_script(term, "Add Potential Term") for term in possible_terms])
    append!(directives, [_term_script(term, "Add Alias Term") for term in alias_terms])
    crit_label = eff_criterion === :bayesian_d ? "Bayesian D" :
                 eff_criterion === :bayesian_i ? "Bayesian I" :
                 eff_criterion === :alias ? "Alias" : uppercase(string(eff_criterion))
    push!(directives, "Set Sample Size($runs)",
          "Optimality Criterion(Make $(crit_label)-Optimal Design)", "Make Design",
          "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Custom Design", responses, factors, directives)
    all_model_terms = vcat(collect(terms), collect(possible_terms))
    ms = model_script(facs, all_model_terms, responses)
    dt = _design_table(name, facs, responses, rows, patterns, script, ms)
    ev = evaluate_design(rows, facs, terms; alias_terms = alias_terms, possible_terms = possible_terms,
                         prior_precision = prior_precision, grid = grid, region_rows)
    info = Dict{Symbol,Any}(:runs => Int(runs), :criterion => eff_criterion, :starts => Int(starts),
                            :d_efficiency => ev.d_efficiency, :a_efficiency => ev.a_efficiency,
                            :g_efficiency => ev.g_efficiency, :average_variance => ev.average_variance,
                            :possible_terms => collect(possible_terms),
                            :prior_precision => prior_precision)
    region_rows === nothing || (info[:region_rows] = deepcopy(region_rows))
    return DesignResult(kind = :custom, label = "Custom Design", factors = facs, responses = collect(responses),
                        terms = collect(terms), rows = rows, patterns = patterns, table = dt, script = script,
                        model_script = ms, info = info)
end

# Evaluate Design ---------------------------------------------------------------------------------------------

"""
    DesignEvaluation / evaluate_design(rows_or_design, factors, terms; alias_terms, coefficient = 1,
                                      rmse = 1, alpha = 0.05, grid = 5)

The reference Evaluate Design diagnostics for a coded design: D / A / G
efficiency, average variance of prediction over the design region, per-term
power (anticipated coefficient and RMSE, significance level), relative
standard errors of the estimates and the fractional increase in confidence
interval length, the correlation matrix of the model (and alias) columns and
the alias matrix.

`coefficients` optionally supplies one anticipated coefficient per expanded
model parameter, overriding the common scalar `coefficient`. `region_rows`
and optional `g_region_rows` replace the independent factor grid for region
averages and maximum prediction variance respectively.
"""
Base.@kwdef struct DesignEvaluation
    runs::Int
    parameters::Int
    d_efficiency::Float64
    a_efficiency::Float64
    g_efficiency::Float64
    average_variance::Float64
    term_names::Vector{String}
    power::Vector{Float64}
    relative_std_error::Vector{Float64}
    fractional_ci_increase::Vector{Float64}
    correlation_names::Vector{String}
    correlation::Matrix{Float64}
    alias_names::Vector{String}
    alias_matrix::Matrix{Float64}
end

function evaluate_design(rows::Vector{Vector{Float64}}, factors, terms::AbstractVector{ModelTerm};
                         alias_terms::AbstractVector{ModelTerm} = ModelTerm[],
                         possible_terms::AbstractVector{ModelTerm} = ModelTerm[],
                         prior_precision::Float64 = 1.0,
                         coefficient::Real = 1,
                         rmse::Real = 1, alpha::Real = 0.05, grid::Integer = 5, region_rows = nothing,
                         g_region_rows = nothing, coefficients = nothing)
    all_terms = vcat(collect(terms), collect(possible_terms))
    X_req, names_req = model_matrix(rows, factors, terms)
    p_req = size(X_req, 2)
    X, names = isempty(possible_terms) ? (X_req, names_req) : model_matrix(rows, factors, all_terms)
    n, p = size(X)
    q = p - p_req
    anticipated = coefficients === nothing ? fill(Float64(coefficient), p) : coefficients
    anticipated isa AbstractVector && length(anticipated) == p || throw(ArgumentError("Supply one anticipated coefficient per model parameter."))
    all(v -> v isa Real && !(v isa Bool) && isfinite(v), anticipated) || throw(ArgumentError("Anticipated coefficients must be finite numbers."))
    n >= p_req || throw(ArgumentError("The design has $n runs for $p_req necessary parameters."))
    XtX = X' * X
    if q > 0
        for j in (p_req + 1):p
            XtX[j, j] += prior_precision
        end
    end
    F = LinearAlgebra.cholesky(LinearAlgebra.Symmetric(XtX); check = false)
    LinearAlgebra.issuccess(F) || throw(ArgumentError("The design is singular for this model."))
    V = LinearAlgebra.inv(F)
    logdet = 2 * sum(log, LinearAlgebra.diag(F.U))
    d_eff = 100 * exp(logdet / p) / n
    a_eff = 100 * p / (n * LinearAlgebra.tr(V))
    reg = region_rows === nothing ? _region_rows(factors; grid = grid) : region_rows
    isempty(reg) && throw(ArgumentError("The evaluation region must contain at least one feasible point."))
    Xr, _ = model_matrix(reg, factors, all_terms)
    pv = Float64[x' * V * x for x in eachrow(Xr)]
    gp = if g_region_rows === nothing
        maximum(pv)
    else
        Xg, _ = model_matrix(g_region_rows, factors, all_terms)
        maximum(x' * V * x for x in eachrow(Xg))
    end
    g_eff = 100 * sqrt(p / n) / sqrt(gp)
    avg_var = n * mean(pv)
    ν = n - p
    tcrit = ν >= 1 ? Distributions.quantile(Distributions.TDist(ν), 1 - alpha / 2) : NaN
    power = Float64[]
    rse = Float64[]
    fici = Float64[]
    for j in 1:p
        se = sqrt(max(V[j, j], 0.0))
        push!(rse, se)
        push!(fici, sqrt(n) * se - 1)
        if ν >= 1 && se > 0
            δ = anticipated[j] / (rmse * se)
            nt = Distributions.NoncentralT(ν, δ)
            push!(power, Distributions.ccdf(nt, tcrit) + Distributions.cdf(nt, -tcrit))
        else
            push!(power, NaN)                      # saturated/supersaturated design: no residual degrees of freedom
        end
    end
    Z = zeros(n, 0); anames = String[]
    if !isempty(alias_terms)
        Z, anames = model_matrix(rows, factors, alias_terms)
    end
    A = isempty(anames) ? zeros(p, 0) : V * (X' * Z)
    allX = hcat(X, Z)
    allnames = vcat(names, anames)
    keep = [j for j in eachindex(allnames) if allnames[j] != "Intercept"]
    C = allX[:, keep]
    cor = zeros(length(keep), length(keep))
    for a in eachindex(keep), b in eachindex(keep)
        x = C[:, a]; y = C[:, b]
        sx = std(x); sy = std(y)
        cor[a, b] = (sx > 0 && sy > 0) ? Statistics.cor(x, y) : (a == b ? 1.0 : 0.0)
    end
    return DesignEvaluation(runs = n, parameters = p, d_efficiency = d_eff, a_efficiency = a_eff,
                            g_efficiency = g_eff, average_variance = avg_var, term_names = names, power = power,
                            relative_std_error = rse, fractional_ci_increase = fici,
                            correlation_names = allnames[keep], correlation = cor, alias_names = anames,
                            alias_matrix = A)
end

evaluate_design(d::DesignResult; terms = d.terms,
                possible_terms = get(d.info, :possible_terms, ModelTerm[]),
                prior_precision = get(d.info, :prior_precision, 1.0),
                region_rows = get(d.info, :region_rows, nothing),
                g_region_rows = get(d.info, :g_region_rows, nothing), kw...) =
    evaluate_design(d.rows, d.factors, terms; possible_terms, prior_precision, region_rows, g_region_rows, kw...)

# ============================================================================
# Pass 2: Definitive Screening, Mixture, Space Filling
# ============================================================================

# Definitive screening -----------------------------------------------------------------------------------------

_isprime(n::Int) = n > 1 && all(n % d != 0 for d in 2:isqrt(n))

# Paley conference matrix for an odd prime p: symmetric for p ≡ 1 (mod 4),
# skew-symmetric for p ≡ 3 (mod 4). Both satisfy C'C = pI.
function _paley_conference(n::Int)
    p = n - 1
    (_isprime(p) && isodd(p)) || return nothing
    sq = Set((x * x) % p for x in 1:(p - 1))
    χ(a) = (a = mod(a, p); a == 0 ? 0 : (a in sq ? 1 : -1))
    C = zeros(Int, n, n)
    C[1, 2:end] .= 1
    C[2:end, 1] .= p % 4 == 1 ? 1 : -1
    for i in 1:p, j in 1:p
        C[i + 1, j + 1] = χ(i - j)
    end
    return C
end

# Near-conference matrix (zero diagonal, ±1 elsewhere) minimizing the squared
# off-diagonal inner products by coordinate exchange from random starts.
function _near_conference(n::Int, rng::Random.AbstractRNG; starts::Int = 10)
    best = zeros(Int, n, n)
    bestv = Inf
    for _ in 1:starts
        C = rand(rng, (-1, 1), n, n)
        for i in 1:n
            C[i, i] = 0
        end
        G = C' * C
        offdiag(G) = sum(abs2, G[i, j] for i in 1:n for j in (i + 1):n; init = 0)
        cur = offdiag(G)
        improved = true
        passes = 0
        while improved && passes < 200
            improved = false
            passes += 1
            for i in 1:n, j in 1:n
                i == j && continue
                C[i, j] = -C[i, j]
                G = C' * C
                v = offdiag(G)
                if v < cur
                    cur = v
                    improved = true
                else
                    C[i, j] = -C[i, j]
                end
            end
        end
        if cur < bestv
            bestv = cur
            best = copy(C)
        end
        bestv == 0 && break
    end
    return best, bestv
end

"""
    definitive_screening_design(factors; extra_runs = 0, responses, seed, run_order = :keep_the_same,
                                starts = 10, name) -> DesignResult

Definitive screening design for continuous factors: fold-over pairs of the
rows of a conference matrix plus a centre run (2m+1 runs for m = k + extra
runs, m rounded up to even). Conference matrices come from the Paley
construction when the order is an odd prime plus one (exactly orthogonal
main effects; main effects are orthogonal to all second-order terms)
and from a near-conference search otherwise (`info[:orthogonal]` says which).
"""
function definitive_screening_design(factors::AbstractVector{DOEFactor}; extra_runs::Integer = 0,
                                     responses = DOEResponse[], seed = nothing, run_order::Symbol = :keep_the_same,
                                     starts::Integer = 10, name::String = "Definitive Screening Design")
    all(_is_cont, factors) || throw(ArgumentError("Definitive screening designs here take continuous factors (two-level categorical factors are deferred)."))
    k = length(factors)
    2 <= k <= 30 || throw(ArgumentError("Definitive screening designs need 2–30 factors."))
    extra_runs >= 0 || throw(ArgumentError("extra_runs must be non-negative."))
    k + extra_runs <= 40 || throw(ArgumentError("Conference order is limited to 40."))
    1 <= starts <= 50 || throw(ArgumentError("Specify 1–50 search starts."))
    m = k + Int(extra_runs)
    nc = isodd(m) ? m + 1 : m
    rng = seed === nothing ? Random.MersenneTwister() : Random.MersenneTwister(seed)
    C = nc == 2 ? [0 1; 1 0] : _paley_conference(nc)
    exact = C !== nothing
    if C === nothing
        C, _ = _near_conference(nc, rng; starts = Int(starts))
    end
    G = C' * C
    orthogonal = all(G[i, j] == 0 for i in 1:nc for j in 1:nc if i != j)
    rows = Vector{Float64}[]
    for i in 1:nc
        push!(rows, Float64.(C[i, 1:k]))
    end
    for i in 1:nc
        push!(rows, -Float64.(C[i, 1:k]))
    end
    push!(rows, zeros(k))
    patterns = [_pattern(factors, r) for r in rows]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    push!(directives, "Show Blocking Options(0, 0)", "Number of Extra Runs($(Int(extra_runs)))")
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Make Design", "Simulate Responses(0)", "Save X Matrix(0)",
          "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Definitive Screening Design", responses, factors, directives)
    terms = vcat(main_effects_model(k), [quadratic(i) for i in 1:k])
    ms = model_script(factors, terms, responses)
    dt = _design_table(name, factors, responses, rows, patterns, script, ms)
    info = Dict{Symbol,Any}(:runs => length(rows), :conference_order => nc, :extra_runs => Int(extra_runs),
                            :orthogonal => orthogonal, :construction => exact ? "Paley" : "search",
                            :note => orthogonal ? "No aliasing among main effects, or between main effects and second-order terms. Second-order terms can be mutually aliased." :
                                                  "Near-orthogonal search result; exact main-effect orthogonality was not achieved.")
    return DesignResult(kind = :definitive_screening, label = "Definitive Screening Design", factors = collect(factors),
                        responses = collect(responses), terms = terms, rows = rows, patterns = patterns, table = dt,
                        script = script, model_script = ms, info = info)
end

# Mixture designs --------------------------------------------------------------------------------------------------

function _compositions(k::Int, m::Int)
    out = Vector{Int}[]
    function rec(i, remaining, cur)
        if i == k
            push!(out, vcat(cur, remaining)); return
        end
        for j in 0:remaining
            rec(i + 1, remaining - j, vcat(cur, j))
        end
    end
    rec(1, m, Int[])
    return out
end

# vertices of {x : lo ≤ x ≤ hi, Σx = 1} (XVERT: every factor but one at a bound)
function _extreme_vertices(lo::Vector{Float64}, hi::Vector{Float64})
    k = length(lo)
    verts = Vector{Float64}[]
    for free in 1:k
        others = [i for i in 1:k if i != free]
        for combo in Iterators.product(fill((0, 1), k - 1)...)
            x = zeros(k)
            for (t, i) in enumerate(others)
                x[i] = combo[t] == 0 ? lo[i] : hi[i]
            end
            x[free] = 1 - sum(x[others])
            (lo[free] - 1e-12 <= x[free] <= hi[free] + 1e-12) || continue
            x[free] = clamp(x[free], lo[free], hi[free])
            any(v -> all(isapprox.(v, x; atol = 1e-9)), verts) || push!(verts, x)
        end
    end
    return verts
end

"""
    mixture_design(factors; type = :simplex_centroid, degree = k, levels = 3, responses,
                   run_order = :keep_the_same, seed, name) -> DesignResult

Mixture designs on the simplex (factor low / high are proportion bounds):
`:simplex_centroid` (centroids of every subset of up to `degree` components),
`:simplex_lattice` ({k, `levels`}: proportions j / levels), or
`:extreme_vertices` (vertices of the bounded region plus the overall
centroid). The model script is the Scheffé form (`:X & RS & Mixture`, no
intercept) with the pairwise products. At least three components (reference
rule).
"""
function mixture_design(factors::AbstractVector{DOEFactor}; type::Symbol = :simplex_centroid, degree::Integer = length(factors),
                        levels::Integer = 3, responses = DOEResponse[], run_order::Symbol = :keep_the_same, seed = nothing,
                        name::String = "Mixture Design")
    k = length(factors)
    k >= 3 || throw(ArgumentError("Please supply at least three factors."))
    all(_is_cont, factors) || throw(ArgumentError("Mixture components must be continuous factors."))
    lo = Float64[f.low for f in factors]
    hi = Float64[f.high for f in factors]
    all(0 .<= lo .< hi .<= 1) || throw(ArgumentError("Component bounds must satisfy 0 ≤ low < high ≤ 1."))
    props = Vector{Float64}[]
    if type === :simplex_centroid
        1 <= degree <= k || throw(ArgumentError("degree must lie in 1:$k."))
        for s in 1:degree, S in _combinations(k, s)
            x = zeros(k)
            x[S] .= 1 / s
            push!(props, x)
        end
        label = "Simplex Centroid"
    elseif type === :simplex_lattice
        levels >= 1 || throw(ArgumentError("levels must be positive."))
        for c in _compositions(k, Int(levels))
            push!(props, Float64.(c) ./ levels)
        end
        label = "Simplex Lattice"
    elseif type === :extreme_vertices
        degree == 1 || degree == k || throw(ArgumentError("Extreme vertices with face centroids (degree > 1) are deferred."))
        props = _extreme_vertices(lo, hi)
        isempty(props) && throw(ArgumentError("Inconsistent constraints."))
        push!(props, sum(props) ./ length(props))
        label = "Extreme Vertices"
    else
        throw(ArgumentError("type must be :simplex_centroid, :simplex_lattice or :extreme_vertices."))
    end
    if type !== :extreme_vertices
        all(p -> all(lo .- 1e-12 .<= p .<= hi .+ 1e-12), props) ||
            throw(ArgumentError("The $label points leave the component bounds; use :extreme_vertices."))
    end
    # coded rows: proportions mapped onto [0, 1] bounds so the table shows proportions
    facs01 = DOEFactor[DOEFactor(name = f.name, kind = :continuous, low = 0.0, high = 1.0, changes = f.changes) for f in factors]
    rows = Vector{Float64}[2 .* p .- 1 for p in props]
    patterns = String[join(string.(round.(p; digits = 3)), "/") for p in props]
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    typedir = type === :simplex_centroid ? "Simplex Centroid($(Int(degree)))" :
              type === :simplex_lattice ? "Simplex Lattice($(Int(levels)))" : "Extreme Vertices($(Int(degree)))"
    push!(directives, "Mixture Design Type($typedir)", "Set Run Order($(_order_name(run_order)))", "Make Table")
    parts = vcat([_response_script(r) for r in responses],
                 ["Change Factor Settings($i, $(_num(f.low)), $(_num(f.high)), \"$(f.name)\")" for (i, f) in enumerate(factors)],
                 directives)
    script = "DOE(Mixture Design, {" * join(parts, ", ") * "})"
    terms = vcat([main_effect(i) for i in 1:k], [interaction(i, j) for i in 1:k for j in (i + 1):k])
    effects = vcat([":" * f.name * " & RS & Mixture" for f in factors],
                   [":" * factors[i].name * " * :" * factors[j].name for i in 1:k for j in (i + 1):k])
    ms = "Fit Model(Effects(" * join(effects, ", ") * "), Y(" * join([":" * r.name for r in responses], ", ") *
         "), No Intercept(1), Personality(\"Standard Least Squares\"))"
    dt = _design_table(name, facs01, responses, rows, patterns, script, ms)
    info = Dict{Symbol,Any}(:runs => length(rows), :type => type, :degree => Int(degree), :levels => Int(levels),
                            :proportions => props)
    return DesignResult(kind = :mixture, label = label, factors = collect(factors), responses = collect(responses),
                        terms = terms, rows = rows, patterns = patterns, table = dt, script = script,
                        model_script = ms, info = info)
end

# Space-filling designs ------------------------------------------------------------------------------------------------

function _min_distance(rows::Vector{Vector{Float64}})
    best2 = Inf
    n = length(rows)
    @inbounds for i in 1:n
        ri = rows[i]
        for j in (i + 1):n
            rj = rows[j]
            s = 0.0
            for m in eachindex(ri, rj)
                d = ri[m] - rj[m]
                s += d * d
            end
            s < best2 && (best2 = s)
        end
    end
    return sqrt(best2)
end

function _lhs(k::Int, n::Int, rng)
    lv = n == 1 ? [0.0] : collect(range(-1.0, 1.0; length = n))
    cols = [lv[Random.randperm(rng, n)] for _ in 1:k]
    return [Float64[cols[j][i] for j in 1:k] for i in 1:n]
end

function _maximin_lhs(k::Int, n::Int, rng; starts::Int = 50)
    best = _lhs(k, n, rng)
    bestd = _min_distance(best)
    for _ in 2:starts
        cand = _lhs(k, n, rng)
        d = _min_distance(cand)
        if d > bestd
            best, bestd = cand, d
        end
    end
    return best
end

# centered L2 discrepancy of points in [-1, 1]^k (Hickernell), squared
function _cl2_discrepancy2(rows::Vector{Vector{Float64}})
    n = length(rows)
    k = length(rows[1])
    u = [(r .+ 1) ./ 2 for r in rows]
    s1 = 0.0
    for i in 1:n
        s1 += prod(1 + 0.5 * abs(u[i][j] - 0.5) - 0.5 * (u[i][j] - 0.5)^2 for j in 1:k)
    end
    s2 = 0.0
    for i in 1:n, l in 1:n
        s2 += prod(1 + 0.5 * abs(u[i][j] - 0.5) + 0.5 * abs(u[l][j] - 0.5) - 0.5 * abs(u[i][j] - u[l][j]) for j in 1:k)
    end
    return (13 / 12)^k - 2 / n * s1 + s2 / n^2
end

function _exchange(rows::Vector{Vector{Float64}}, objective::Function; grid::Int = 41, passes::Int = 20, maximize::Bool = true)
    lv = collect(range(-1.0, 1.0; length = grid))
    cur = objective(rows)
    better(a, b) = maximize ? a > b + 1e-12 : a < b - 1e-12
    for _ in 1:passes
        improved = false
        for r in eachindex(rows), j in eachindex(rows[r])
            orig = rows[r][j]
            bestv, bests = orig, cur
            for v in lv
                rows[r][j] = v
                s = objective(rows)
                if better(s, bests)
                    bestv, bests = v, s
                end
            end
            rows[r][j] = bestv
            if better(bests, cur)
                cur = bests
                improved = true
            end
        end
        improved || break
    end
    return rows
end

function _kmeans_centroids(points::Vector{Vector{Float64}}, n::Int, rng; iters::Int = 60)
    cents = [copy(points[i]) for i in Random.randperm(rng, length(points))[1:n]]
    assign = zeros(Int, length(points))
    for _ in 1:iters
        for (i, p) in enumerate(points)
            assign[i] = argmin([sum(abs2, p .- c) for c in cents])
        end
        moved = false
        for c in 1:n
            idx = findall(==(c), assign)
            isempty(idx) && continue
            new = sum(points[idx]) ./ length(idx)
            if !isapprox(new, cents[c]; atol = 1e-12)
                cents[c] = new
                moved = true
            end
        end
        moved || break
    end
    return cents
end

const _SF_NAMES = Dict(:latin_hypercube => "Latin Hypercube", :sphere_packing => "Sphere Packing", :uniform => "Uniform",
                       :fast_flexible_filling => "Fast Flexible Filling")

"""
    space_filling_design(factors; type = :latin_hypercube, runs, responses, seed, run_order = :keep_the_same, name)

Space-filling designs for continuous factors: a maximin Latin hypercube
(levels evenly spaced across each range), sphere packing (maximizes the
minimum inter-point distance), uniform (minimizes the centred L2
discrepancy) or fast flexible filling (centroids of a clustered random
sample). Reproducible through `seed`.
"""
function space_filling_design(factors::AbstractVector{DOEFactor}; type::Symbol = :latin_hypercube, runs::Integer,
                              responses = DOEResponse[], seed = nothing, run_order::Symbol = :keep_the_same,
                              name::String = "Space Filling Design")
    haskey(_SF_NAMES, type) || throw(ArgumentError("type must be one of $(join(sort!(collect(keys(_SF_NAMES))), ", "))."))
    all(_is_cont, factors) || throw(ArgumentError("Space-filling designs here take continuous factors."))
    k = length(factors)
    k >= 1 || throw(ArgumentError("At least one factor is needed."))
    runs >= 2 || throw(ArgumentError("runs must be at least 2."))
    rng = seed === nothing ? Random.MersenneTwister() : Random.MersenneTwister(seed)
    n = Int(runs)
    if type === :latin_hypercube
        rows = _maximin_lhs(k, n, rng)
    elseif type === :sphere_packing
        rows = _exchange(_maximin_lhs(k, n, rng), _min_distance; maximize = true)
    elseif type === :uniform
        rows = _exchange(_maximin_lhs(k, n, rng), _cl2_discrepancy2; maximize = false)
    else
        pts = [2 .* rand(rng, k) .- 1 for _ in 1:max(2000, 50n)]
        rows = _kmeans_centroids(pts, n, rng)
    end
    patterns = fill("", n)
    rows, patterns = _run_order!(rows, patterns, run_order, seed)
    directives = String[]
    seed === nothing || push!(directives, "Set Random Seed($seed)")
    push!(directives, "Space Filling Design Type($(_SF_NAMES[type]), $n)", "Set Run Order($(_order_name(run_order)))", "Make Table")
    script = _doe_script("Space Filling Design", responses, factors, directives)
    terms = rsm_model(collect(factors))
    ms = model_script(factors, terms, responses; rs = true)
    dt = _design_table(name, factors, responses, rows, patterns, script, ms)
    info = Dict{Symbol,Any}(:runs => n, :type => type, :min_distance => _min_distance(rows),
                            :discrepancy => sqrt(max(_cl2_discrepancy2(rows), 0.0)))
    return DesignResult(kind = :space_filling, label = _SF_NAMES[type] * " Design", factors = collect(factors),
                        responses = collect(responses), terms = terms, rows = rows, patterns = patterns, table = dt,
                        script = script, model_script = ms, info = info)
end
