function _fit_curve_script(roles, options = nothing)
    parts = [_script_slot(:Y, roles.y), _script_slot(:X, roles.x)]
    isempty(roles.by) || push!(parts, _script_slot(:By, roles.by))
    if !isnothing(options)
        ratio = "Equivalence with Ratios( 1, Set Decision Lines( $(options.lower_ratio), $(options.upper_ratio) ), Set Alpha Level( $(options.alpha) ) )"
        push!(parts, _script_slot(:Group, roles.group),
              "Fit Logistic 4P( Equivalence Test( Reference Group( $(_script_literal(options.reference)) ), " *
              join(fill(ratio, 3), ", ") * " ), Test Parallelism( 1 ) )")
    end
    return "Fit Curve( " * join(parts, ", ") * " );"
end

function _run_profiler(design, models, responses; targets = nothing, optimum = nothing, level = nothing)
    point = isnothing(optimum) ? first(design.points) : optimum.point
    terms = QFStats._run_terms(design, point)
    meta = Dict{String,Any}("presentation" => "run_profiler", "factors" => string.(design.factors),
        "low" => design.low, "high" => design.high, "origin" => design.origin, "scale" => design.scale,
        "terms" => [term .- 1 for term in design.terms], "mixture" => design.mixture .- 1,
        "responses" => string.(responses), "beta" => [model.beta for model in models], "point" => point)
    if !isnothing(level)
        meta["covariance"] = [model.covariance for model in models]
        meta["critical"] = [quantile(TDist(model.degrees), (1 + level) / 2) for model in models]
    end
    if !isnothing(optimum)
        meta["targets"] = [[target.lower, target.middle, target.upper, something(target.low_d, 0.0183),
                            something(target.mid_d, 0.9819), something(target.high_d, 0.0183),
                            something(target.importance, 1.0)] for target in targets]
    end
    nodes = ReportNode[TableNode(["Factor", isnothing(optimum) ? "Initial Setting" : "Optimized Setting"], [Any[string(name), value] for (name, value) in zip(design.factors, point)]),
        TableNode(["Response", "Predicted"], [Any[string(name), sum(model.beta .* terms)] for (name, model) in zip(responses, models)]; meta)]
    isnothing(optimum) || push!(nodes, TextNode("Joint desirability at optimized settings: $(round(optimum.score; digits = 6)) (local search, factor bounds and mixture sum only)."))
    return OutlineNode("Prediction Profiler", nodes)
end

function _random_intercept_report(dt, roles, effs, parsed, options, level)
    check_roles!(dt, roles)
    group = Symbol(options[:random_effect])
    get(options, :method, :reml) === :reml || throw(ArgumentError("Only REML is supported for random intercepts."))
    no_intercept, unbounded = get(options, :no_intercept, false), get(options, :unbounded, true)
    all(name -> _is_continuous(dt, name), roles.y) || throw(ArgumentError("REML requires continuous responses."))
    result = QFStats.fit_random_intercept(dt, roles.y, parsed, group; no_intercept, unbounded)
    nodes = ReportNode[TextNode("Random intercept: $group · $(length(result.names)) groups × $(first(result.models).repeats) observations. Omitted $(result.omitted) groups without design settings.")]
    isempty(result.design.mixture) || push!(nodes, TextNode("Mixture effects use lower-bound pseudocomponents. The components must sum to one."))
    for (response, model) in zip(roles.y, result.models)
        critical = quantile(TDist(model.degrees), (1 + level) / 2)
        estimates = [Any[label, model.beta[index], model.errors[index], model.degrees, _val(model.tests[index]),
                         _val(model.probabilities[index]), model.beta[index] - critical * model.errors[index],
                         model.beta[index] + critical * model.errors[index]] for (index, label) in enumerate(result.design.labels)]
        total = model.component + model.residual
        parts = ReportNode[OutlineNode("Parameter Estimates", TableNode(["Term", "Estimate", "Std Error", "DFDen", "t Ratio", "Prob>|t|", "Lower", "Upper"], estimates)),
            OutlineNode("REML Variance Component Estimates", TableNode(["Random Effect", "Variance Component", "Pct of Total"],
                [Any[string(group), model.component, _val(100 * model.component / total)],
                 Any["Residual", model.residual, _val(100 * model.residual / total)], Any["Total", total, missing]]))]
        model.boundary && push!(parts, TextNode("The random intercept variance is constrained to zero."))
        push!(nodes, OutlineNode("Response $response", parts))
    end
    push!(nodes, _run_profiler(result.design, result.models, roles.y; targets = result.targets, optimum = result.optimum, level))
    parts = [_script_slot(:Y, roles.y), "Effects( " * join(_effect_script.(parsed), ", ") * " )",
             _script_slot("Random Effects", [group]), "No Intercept( $(Int(no_intercept)) )", "NoBounds( $(Int(unbounded)) )",
             "Personality( \"Standard Least Squares\" )", "Method( \"REML\" )", "Set Alpha Level( $(1 - level) )", "Run"]
    return AnalysisReport(:FitModel, Dict{Symbol,Any}(:Y => roles.y, :effects => effs, :personality => :standard_least_squares,
        :level => level, :options => options, :result => result), OutlineNode("Fit Model · REML", nodes);
        script = ["Fit Model( " * join(parts, ", ") * " );"])
end

function _profile_curve_report(dt, roles, options)
    check_roles!(dt, roles; allow_group = true)
    length(roles.group) == 1 || throw(ArgumentError("Row format requires one Group column."))
    all(name -> _is_continuous(dt, name), roles.y) || throw(ArgumentError("Fit Curve requires continuous responses."))
    mode = options[:mode]
    times = Float64.(get(options, :times, Float64[]))
    if isempty(times)
        for name in roles.y
            suffix = match(r"(\d+(?:\.\d+)?)$", string(name))
            if isnothing(suffix) && mode === :f2
                times = Float64.(eachindex(roles.y))
                break
            end
            isnothing(suffix) && throw(ArgumentError("Enter time points or use a numeric suffix on each Y column."))
            push!(times, parse(Float64, suffix.match))
        end
    end
    alpha, samples, seed = get(options, :alpha, 0.1), get(options, :samples, 2500), get(options, :seed, 1)
    reference = get(options, :reference, "")
    result = QFStats.fit_profiles(dt, roles.y, roles.x, only(roles.group); times, mode, reference, samples, seed, alpha)
    grid, curves = times, result.profiles
    if mode === :weibull
        grid = collect(range(0, last(times); length = 150))
        curves = map(result.growth) do fit
            asymptote, scale, shape = fit.estimates
            -asymptote .* expm1.(-((grid ./ scale) .^ shape))
        end
    end
    plot = PlotNode(PlotSpec(:fit_curve_plot; data = Dict{String,Any}("x" => repeat(times, length(result.names)),
        "y" => reduce(vcat, result.profiles), "groups" => repeat(result.names; inner = length(times)),
        "curve_names" => result.names, "gx" => grid, "curves" => curves),
        options = Dict("xlabel" => "Time", "ylabel" => "Mean response", "title" => mode === :f2 ? "Group Profiles" : "Weibull Growth")))
    nodes = ReportNode[plot, OutlineNode("Group Means", TableNode(["Group"; string.(roles.y)],
        [Any[name, profile...] for (name, profile) in zip(result.names, result.profiles)]))]
    parts = ["Data Format( Row )", _script_slot(:Y, roles.y), _script_slot(:Group, roles.group), "Times( " * join(times, ", ") * " )"]
    isempty(roles.x) || push!(parts, _script_slot(:Z, roles.x))
    args = String[]
    if mode === :f2
        reference = first(result.names)
        push!(nodes, OutlineNode("F2 Analysis · $reference", ReportNode[
            TextNode("Whole-profile bootstrap · $(Int(samples)) samples · seed $(Int(seed)) · $(100 * (1 - alpha))% percentile intervals"),
            TableNode(["Group", "F2", "Lower", "Upper"], [Any[name, item.score, item.low, item.high] for (name, item) in zip(result.names[2:end], result.similarity)])]))
        append!(args, ["Alpha( $alpha )", "Reference Level( $(_script_literal(reference)) )", "Bootstrap Samples( $(Int(samples)) )", "Random Seed( $(Int(seed)) )"])
    else
        push!(nodes, OutlineNode("Weibull Growth · Group Means", TableNode(["Group", "Asymptote", "Scale", "Shape", "SSE"],
            [Any[name, fit.estimates..., fit.sse] for (name, fit) in zip(result.names, result.growth)])))
    end
    if !isempty(result.curves)
        push!(args, "Curve DOE Analysis( 1 )")
        design = result.design
        summary = [Any[item.name, join(design.labels[item.fit.selected], ", "), item.fit.aicc, item.fit.rmse] for item in result.curves]
        push!(nodes, OutlineNode("Curve DOE Analysis", ReportNode[
            TextNode("Forward selection by AICc (constant omitted) · $(length(design.points)) groups with design settings."),
            TableNode(["Response", "Selected Terms", "AICc", "RMSE"], summary),
            _run_profiler(design, [item.fit for item in result.curves], [item.name for item in result.curves])]))
    end
    push!(parts, (mode === :f2 ? "F2 Analysis" : "Fit Weibull Growth") * "( " * join(args, ", ") * " )")
    return AnalysisReport(:FitCurve, Dict{Symbol,Any}(:Y => roles.y, :Z => roles.x, :Group => roles.group, :result => result),
        OutlineNode("Fit Curve", nodes); script = ["Fit Curve( " * join(parts, ", ") * " );"])
end

function _assay_report(dt, roles, options)
    response, dose, group = only(roles.y), only(roles.x), only(roles.group)
    length(unique([response, dose, group])) == 3 || throw(ArgumentError("Assign three distinct columns."))
    settings = (reference = get(options, :reference, ""), lower_ratio = get(options, :lower_ratio, 0.8),
                upper_ratio = get(options, :upper_ratio, 1.25), alpha = get(options, :alpha, 0.05))
    sections = ReportNode[]
    results = NamedTuple[]
    for (suffix, sub) in by_groups(dt, roles.by)
        labels = column(sub, group).data
        rows = filter(row -> !sub.row_states.excluded[row] && !ismissing(labels[row]), _graph_finite_rows(sub, [dose, response]))
        doses = Float64.(column(sub, dose).data[rows])
        observed = Float64.(column(sub, response).data[rows])
        groups = string.(labels[rows])
        result = QFStats.bioassay(doses, observed, groups; settings...)
        push!(results, result)
        grid = collect(range(extrema(doses)...; length = 150))
        function curve_plot(parallel)
            curves = map(eachindex(result.levels)) do index
                params = parallel ? result.parallel.parameters : result.separate[index].parameters
                QFStats._logistic4.(grid, params[1], params[parallel ? 3 + index : 4], params[2], params[3])
            end
            PlotNode(PlotSpec(:fit_curve_plot; data = Dict{String,Any}("x" => doses, "y" => observed, "groups" => groups,
                "gx" => grid, "curve_names" => result.levels, "curves" => curves), options = Dict("xlabel" => string(dose),
                "ylabel" => string(response), "title" => parallel ? "Parallel Logistic 4P" : "Logistic 4P")))
        end
        summary = [Any[label, fit.parameters[1], fit.parameters[4], fit.parameters[2], fit.parameters[3], fit.sse]
                   for (label, fit) in zip(result.levels, result.separate)]
        params = result.parallel.parameters
        nodes = ReportNode[TextNode("c + (d − c) / (1 + exp(−a(x − b))) · X = log10(dose)"), curve_plot(false),
            OutlineNode("Group Summary", TableNode(["Group", "Growth Rate", "Inflection Point", "Lower Asymptote", "Upper Asymptote", "SSE"], summary)),
            OutlineNode("Equivalence Test Results vs $(result.reference)", ReportNode[
                TextNode("Ratio limits $(result.lower_ratio) to $(result.upper_ratio) · $(round(100 * (1 - 2 * result.alpha); digits = 3))% log-delta intervals"),
                TableNode(["Group", "Parameter", "Ratio", "Lower", "Upper", "Equivalent"],
                    [Any[item.group, item.parameter, _val(item.ratio), _val(item.low), _val(item.high),
                         ismissing(item.equivalent) ? "Undefined" : item.equivalent ? "Yes" : "No"] for item in result.equivalence])]),
            OutlineNode("Parallelism Test", ReportNode[
                TableNode(["Num DF", "Den DF", "F Ratio", "Prob > F", "Parallel SSE"],
                    [Any[result.numerator, result.denominator, result.statistic, result.probability, result.parallel.sse]]),
                TextNode(result.probability < result.alpha ? "Parallelism rejected: do not interpret relative potencies as a common shift." :
                         "Parallelism not rejected. This does not establish equivalence."),
                TableNode(["Common growth rate", "Lower", "Upper"], [params[1:3]]),
                TableNode(["Group", "Inflection Point", "Std Error"], [Any[item.group, item.midpoint, item.midpoint_se] for item in result.potencies]),
                curve_plot(true)]),
            OutlineNode("Relative Potency versus $(result.reference)", TableNode(["Group", "Potency", "Relative Potency", "Std Error", "Lower", "Upper"],
                [Any[item.group, item.potency, item.relative, item.stderr, item.low, item.high] for item in result.potencies]))]
        push!(sections, OutlineNode(strip("Logistic 4P " * suffix), nodes))
    end
    return AnalysisReport(:FitCurve, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by, :results => results),
                          OutlineNode("Fit Curve", sections); script = [_fit_curve_script(roles, settings)])
end
