# ---------------------------------------------------------------------------
# DOE platform (P3 §6): the design builders and Evaluate Design on the P2
# kernels (`doe.jl`).
#
# Observed: DOE(Custom Design | Full Factorial Design | Screening Design |
# Response Surface Design | Definitive Screening Design | Mixture Design |
# Space Filling Design | Evaluate Design, { Add Response(…), Add Factor(…),
# Add Term(…), Add Alias Term(…), Set Random Seed, Number of Starts, Set
# Sample Size, Optimality Criterion(…), Make Design(choice), Center Points,
# Replicates, Set Axial Choice, Number of Extra Runs, Set Run Order(…), Make
# Table }); window titles = the design names; Evaluate Design vocabulary
# Design Diagnostics (D / G / A Efficiency, Average Variance of Prediction),
# Power Analysis (Anticipated Coefficient, Anticipated RMSE, Significance
# Level, Power), Estimation Efficiency (Fractional Increase in CI Length,
# Relative Std Error of Estimates), Alias Matrix, Color Map on Correlations,
# Aliasing of Effects / Confounding Pattern. The design tables carry
# "Pattern", the factor columns and the "DOE Dialog" / "Model" scripts (the
# kernel builds them). Inferred: factor definitions read from table columns
# (continuous → low / high from the values, nominal → the observed levels)
# when `options[:factors]` is not given.
# ---------------------------------------------------------------------------

const _DOE_KINDS = Dict(:full_factorial => "Full Factorial Design", :screening => "Screening Design",
                        :response_surface => "Response Surface Design", :custom => "Custom Design",
                        :definitive_screening => "Definitive Screening Design", :mixture => "Mixture Design",
                        :space_filling => "Space Filling Design", :evaluate => "Evaluate Design")

function _doe_factors(dt::DataTable, xs::Vector{Symbol}, opts::Dict{Symbol,Any}; exclude = Symbol[])
    if haskey(opts, :factors)
        fs = QFStats.DOEFactor[f for f in opts[:factors]]
        isempty(fs) && throw(ArgumentError("options[:factors] is empty."))
        return fs
    end
    cols = isempty(xs) ? Symbol[Symbol(c) for c in QFData.column_names(dt)
                                if Symbol(c) !== :Pattern && !(Symbol(c) in exclude)] : xs
    factors = QFStats.DOEFactor[]
    for c in cols
        data = column(dt, c).data
        get(opts, :design, nothing) === :evaluate && (data = data[.!dt.row_states.excluded])
        if _is_continuous(dt, c)
            v = Float64[x for x in data if x isa Real && isfinite(x)]
            if isempty(v)
                isempty(xs) && continue                       # an empty response column of a design table
                throw(ArgumentError("Factor column $c has no values."))
            end
            lo, hi = extrema(v)
            lo < hi || throw(ArgumentError("Factor column $c needs at least two distinct values."))
            push!(factors, QFStats.continuous_factor(String(c), lo, hi))
        else
            levels = String[]
            for x in data
                x === missing && continue
                s = string(x)
                s in levels || push!(levels, s)
            end
            length(levels) >= 2 || throw(ArgumentError("Factor column $c needs at least two levels."))
            push!(factors, QFStats.categorical_factor(String(c), levels))
        end
    end
    isempty(factors) && throw(ArgumentError("No factor columns found; pass X columns or options[:factors]."))
    return factors
end

function _doe_terms(spec, factors)
    k = length(factors)
    (spec === nothing || spec === :main_effects) && return QFStats.main_effects_model(k)
    spec === :interactions && return QFStats.interactions_model(k)
    spec === :rsm && return QFStats.rsm_model(factors)
    spec isa Symbol && throw(ArgumentError("terms must be :main_effects, :interactions, :rsm or a vector of ModelTerm."))
    return QFStats.ModelTerm[t for t in spec]
end

_doe_responses(roles::RoleSpec, opts::Dict{Symbol,Any}) =
    haskey(opts, :responses) ? QFStats.DOEResponse[r for r in opts[:responses]] :
    QFStats.DOEResponse[QFStats.doe_response(String(y)) for y in roles.y]

function _doe_build(dt::DataTable, roles::RoleSpec, opts::Dict{Symbol,Any}, design::Symbol)
    factors = _doe_factors(dt, roles.x, opts; exclude = roles.y)
    responses = _doe_responses(roles, opts)
    terms = _doe_terms(get(opts, :terms, nothing), factors)
    seed = get(opts, :seed, nothing)
    name = String(get(opts, :name, _DOE_KINDS[design]))
    k = length(factors)
    if design === :full_factorial
        return QFStats.full_factorial_design(factors; responses = responses,
                                               center_points = Int(get(opts, :center_points, 0)),
                                               replicates = Int(get(opts, :replicates, 0)),
                                               run_order = get(opts, :run_order, :randomize), seed = seed, name = name)
    elseif design === :screening
        return QFStats.screening_design(factors; choice = Int(get(opts, :choice, 1)), responses = responses,
                                          run_order = get(opts, :run_order, :randomize), seed = seed, name = name)
    elseif design === :response_surface
        return QFStats.response_surface_design(factors; type = get(opts, :type, :ccd),
                                                 axial = get(opts, :axial, :rotatable),
                                                 inscribe = get(opts, :inscribe, false),
                                                 center_points = Int(get(opts, :center_points, 3)),
                                                 responses = responses, run_order = get(opts, :run_order, :randomize),
                                                 seed = seed, name = name)
    elseif design === :custom
        haskey(opts, :runs) || throw(ArgumentError("Custom Design needs options[:runs] (Set Sample Size)."))
        return QFStats.custom_design(factors, terms; runs = Int(opts[:runs]), responses = responses,
                                       criterion = get(opts, :criterion, :d), starts = Int(get(opts, :starts, 10)),
                                       seed = seed,
                                       alias_terms = QFStats.ModelTerm[t for t in get(opts, :alias_terms, QFStats.ModelTerm[])],
                                       possible_terms = QFStats.ModelTerm[term for term in get(opts, :possible_terms, QFStats.ModelTerm[])],
                                       run_order = get(opts, :run_order, :keep_the_same),
                                       grid = Int(get(opts, :grid, 5)), name = name)
    elseif design === :definitive_screening
        return QFStats.definitive_screening_design(factors; extra_runs = Int(get(opts, :extra_runs, 0)),
                                                     responses = responses, seed = seed,
                                                     run_order = get(opts, :run_order, :keep_the_same),
                                                     starts = Int(get(opts, :starts, 10)), name = name)
    elseif design === :mixture
        return QFStats.mixture_design(factors; type = get(opts, :type, :simplex_centroid),
                                        degree = Int(get(opts, :degree, k)), levels = Int(get(opts, :levels, 3)),
                                        responses = responses, run_order = get(opts, :run_order, :keep_the_same),
                                        seed = seed, name = name)
    elseif design === :space_filling
        haskey(opts, :runs) || throw(ArgumentError("Space Filling Design needs options[:runs]."))
        return QFStats.space_filling_design(factors; type = get(opts, :type, :latin_hypercube),
                                              runs = Int(opts[:runs]), responses = responses, seed = seed,
                                              run_order = get(opts, :run_order, :keep_the_same), name = name)
    end
    throw(ArgumentError("Unknown design $design."))
end

function _doe_rows(dt::DataTable, factors)
    cols = [column(dt, Symbol(f.name)).data for f in factors]
    rows = Vector{Float64}[]
    for i in 1:QFData.n_rows(dt)
        dt.row_states.excluded[i] && continue
        any(c -> c[i] === missing, cols) && continue
        push!(rows, Float64[QFStats.code_value(f, cols[j][i]) for (j, f) in enumerate(factors)])
    end
    isempty(rows) && throw(ArgumentError("The design table has no complete factor rows."))
    return rows
end

function _evaluate_nodes(de::QFStats.DesignEvaluation, coefficient::Float64)
    kids = ReportNode[]
    push!(kids, OutlineNode("Design Diagnostics", TableNode(["Diagnostic", "Value"],
        Any[Any["D Efficiency", de.d_efficiency], Any["G Efficiency", de.g_efficiency],
            Any["A Efficiency", de.a_efficiency], Any["Average Variance of Prediction", de.average_variance],
            Any["Runs", de.runs], Any["Parameters", de.parameters]])))
    push!(kids, OutlineNode("Power Analysis", TableNode(["Term", "Anticipated Coefficient", "Power"],
        Any[Any[de.term_names[i], coefficient, _val(de.power[i])] for i in eachindex(de.term_names)])))
    push!(kids, OutlineNode("Estimation Efficiency",
        TableNode(["Term", "Relative Std Error of Estimates", "Fractional Increase in CI Length"],
                  Any[Any[de.term_names[i], de.relative_std_error[i], de.fractional_ci_increase[i]]
                      for i in eachindex(de.term_names)])))
    if !isempty(de.alias_names)
        push!(kids, OutlineNode("Alias Matrix", TableNode(vcat(["Term"], de.alias_names),
            Any[Any[de.term_names[i], Any[de.alias_matrix[i, j] for j in eachindex(de.alias_names)]...]
                for i in eachindex(de.term_names)]; meta = Dict("matrix" => de.alias_matrix))))
    end
    push!(kids, OutlineNode("Color Map on Correlations", ReportNode[
        PlotNode(PlotSpec(:color_map_correlations;
                          data = Dict("names" => de.correlation_names, "matrix" => de.correlation))),
        TableNode(vcat(["Term"], de.correlation_names),
                  Any[Any[de.correlation_names[i], Any[de.correlation[i, j] for j in eachindex(de.correlation_names)]...]
                      for i in eachindex(de.correlation_names)]; meta = Dict("matrix" => de.correlation))]))
    return kids
end

function _doe_design_nodes(res::QFStats.DesignResult, opts::Dict{Symbol,Any})
    tab = res.table
    names = Symbol[Symbol(c) for c in QFData.column_names(tab)]
    rows = Vector{Any}[Any[column(tab, c).data[i] for c in names] for i in 1:QFData.n_rows(tab)]
    _, tnames = QFStats.model_matrix(res.rows, res.factors, res.terms)
    kids = ReportNode[TextNode("Runs: $(length(res.rows)); model terms: " * join(tnames, ", "))]
    info = res.info
    haskey(info, :resolution) && push!(kids, TextNode("Resolution: $(info[:resolution])"))
    haskey(info, :generators) && push!(kids, TextNode("Generators: " * join(string.(info[:generators]), ", ")))
    haskey(info, :defining_relation) &&
        push!(kids, TextNode("Defining relation: I = " * join(string.(info[:defining_relation]), " = ")))
    haskey(info, :axial_value) && push!(kids, TextNode("Axial value: $(info[:axial_value])"))
    if haskey(info, :orthogonal)
        push!(kids, TextNode(info[:orthogonal] ? "No aliasing between any main effects or two-factor interactions" :
                             "Near-orthogonal conference matrix from the search"))
    end
    if haskey(info, :aliasing)
        al = info[:aliasing]
        lines = al isa AbstractVector ? String[string(a) for a in al] : String[string(al)]
        push!(kids, OutlineNode("Aliasing of Effects", TableNode(["Alias"], Any[Any[l] for l in lines])))
    end
    push!(kids, OutlineNode("Design", TableNode(String.(names), rows;
                                                meta = Dict("rows" => res.rows, "patterns" => res.patterns))))
    if get(opts, :evaluate, true)
        de = try
            QFStats.evaluate_design(res; coefficient = Float64(get(opts, :coefficient, 1)),
                                      rmse = Float64(get(opts, :rmse, 1)), alpha = Float64(get(opts, :alpha, 0.05)),
                                      grid = Int(get(opts, :grid, 5)))
        catch err
            err isa ArgumentError || rethrow()
            nothing
        end
        if de === nothing
            push!(kids, TextNode("Design Diagnostics are not available: the model is singular for this design."))
        else
            append!(kids, _evaluate_nodes(de, Float64(get(opts, :coefficient, 1))))
        end
    end
    return kids
end

function _doe_evaluate(dt::DataTable, roles::RoleSpec, opts::Dict{Symbol,Any})
    factors = _doe_factors(dt, roles.x, opts; exclude = roles.y)
    terms = _doe_terms(get(opts, :terms, nothing), factors)
    alias_terms = QFStats.ModelTerm[t for t in get(opts, :alias_terms, QFStats.ModelTerm[])]
    rows = _doe_rows(dt, factors)
    coef = Float64(get(opts, :coefficient, 1))
    rmse = Float64(get(opts, :rmse, 1))
    alpha = Float64(get(opts, :alpha, 0.05))
    de = QFStats.evaluate_design(rows, factors, terms; alias_terms = alias_terms, coefficient = coef, rmse = rmse,
                                   alpha = alpha, grid = Int(get(opts, :grid, 5)))
    kids = ReportNode[TextNode("Runs: $(de.runs); parameters: $(de.parameters); anticipated RMSE: $rmse; " *
                               "significance level: $alpha")]
    append!(kids, _evaluate_nodes(de, coef))
    directives = String["Add Alias Term(" * join(["{$f, $p}" for (f, p) in zip(t.factors, t.powers)], ", ") * ")"
                        for t in alias_terms]
    script = [QFStats.design_script("Evaluate Design", _doe_responses(roles, opts), factors, terms;
                                      directives = directives)]
    return AnalysisReport(:DOE, Dict(:Y => roles.y, :X => roles.x, :design => :evaluate, :factors => factors,
                                     :terms => terms, :evaluation => de),
                          OutlineNode("Evaluate Design", kids); script = script)
end

"""
    _run(::Val{:DOE}, dt, roles; options) -> AnalysisReport

`options[:design]` picks the builder (`:full_factorial`, `:screening`, `:response_surface`,
`:custom`, `:definitive_screening`, `:mixture`, `:space_filling`) or `:evaluate`. Factors come from
`options[:factors]` or the X columns of `dt`; responses from `options[:responses]` or the Y names.
The constructed design table is returned in `input[:table]` and the two table scripts ("DOE Dialog",
"Model") in `script`.
"""
function _run(::Val{:DOE}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles)
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    design = Symbol(get(opts, :design, :custom))
    haskey(_DOE_KINDS, design) || throw(ArgumentError("design must be one of " *
                                                       join(string.(sort!(collect(keys(_DOE_KINDS)))), ", ") * "."))
    design === :evaluate && return _doe_evaluate(dt, roles, opts)
    res = _doe_build(dt, roles, opts, design)
    kids = _doe_design_nodes(res, opts)
    return AnalysisReport(:DOE, Dict(:Y => roles.y, :X => roles.x, :design => design, :kind => res.kind,
                                     :table => res.table, :factors => res.factors, :terms => res.terms,
                                     :rows => res.rows, :info => res.info),
                          OutlineNode(_DOE_KINDS[design], kids); script = [res.script, res.model_script])
end

function _run(::Val{:FitTwoLevelScreening}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) >= 2) ||
        throw(ArgumentError("Fit Two Level Screening requires one continuous Y column and at least two X factors."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Screening Y column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = QFStats.lenth_screening(sub, roles.y[1], roles.x)
        rows = Any[Any[c.term, c.contrast, c.t_ratio, _val(c.p_individual), _val(c.p_simultaneous)]
                   for c in res.contrasts]
        top = res.contrasts[1:min(end, 15)]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[c.term for c in top], "counts" => Float64[abs(c.t_ratio) for c in top]),
            options = Dict("column" => "Lenth |t-Ratio| (PSE = $(round(res.pse; sigdigits=4)))")))
        tab = TableNode(["Term", "Contrast", "Lenth t-Ratio", "Individual p-Value", "Simultaneous p-Value"], rows)
        kids = ReportNode[plot, TextNode("Lenth PSE = $(round(res.pse; sigdigits=5))   DF = $(round(res.df; digits=2))   N = $(res.n)"),
                          OutlineNode("Contrasts", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Two Level Screening " * suffix, kids))
    end
    return AnalysisReport(:FitTwoLevelScreening, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Fit Two Level Screening", children);
                          script = [string("Screening( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:FitGroupOrthogonal}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) >= 2) ||
        throw(ArgumentError("Fit Group Orthogonal Supersaturated requires one continuous Y column and at least two X factors."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("GO-SSD response column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = QFStats.go_ssd_fit(sub, roles.y[1], roles.x)
        g_rows = Any[Any[g.group, g.factors, g.df, g.ss, g.f_ratio, _val(g.p_value)] for g in res.groups]
        f_rows = Any[Any[f.term, f.estimate, _val(f.t_ratio), _val(f.p_value)] for f in res.factors]
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[g.group for g in res.groups], "counts" => Float64[g.f_ratio for g in res.groups]),
            options = Dict("column" => "Group F-Ratios (GO-SSD Stage 1)")))
        kids = ReportNode[
            plot,
            TextNode("Error MSE = $(round(res.mse; sigdigits=5))   Error DF = $(res.df_error)   N = $(res.n)"),
            OutlineNode("Stage 1: Group Significance", TableNode(["Group", "Factors", "DF", "SS", "F Ratio", "Prob > F"], g_rows)),
            OutlineNode("Stage 2: Active Factor Estimates", TableNode(["Term", "Estimate", "t Ratio", "Prob > |t|"], f_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("GO-SSD " * suffix, kids))
    end
    return AnalysisReport(:FitGroupOrthogonal, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Fit Group Orthogonal Supersaturated", children);
                          script = [string("Fit Group Orthogonal Supersaturated( ", join(roles_script(roles), ", "), " );")])
end
