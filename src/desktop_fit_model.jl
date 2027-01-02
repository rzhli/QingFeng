const _DESKTOP_FIT_MODEL_RECALL = Ref{Any}(nothing)

# Optional report sections a saved script can switch on; they travel with the
# launcher setup so Relaunch and effect removal keep the same report.
const _DESKTOP_FIT_REPORT_OPTIONS = (
    (:vif, "Show VIF"), (:parameter_power, "Parameter Power"),
    (:correlation_of_estimates, "Correlation of Estimates"), (:durbin_watson, "Durbin Watson Test"),
    (:uncoded_estimates, "Uncoded Estimates"))

function _desktop_fit_report_options(raw)
    raw === nothing && return Dict{String,Any}()
    raw isa AbstractDict || throw(ArgumentError("Report options must be an object."))
    out = Dict{String,Any}()
    for (key, _) in _DESKTOP_FIT_REPORT_OPTIONS
        value = get(raw, String(key), false)
        value isa Bool || throw(ArgumentError("Report option $(key) must be true or false."))
        value && (out[String(key)] = true)
    end
    return out
end

# Restore the displayed analysis, rather than a potentially unrelated table setup.
# Also supports Stepwise "Make Model" action, opening the Fit Model launcher
# pre-populated with the Stepwise-selected effects under Standard Least Squares.
function _desktop_fit_report_setup(request)
    report = LAST_REPORT[]
    report !== nothing && report.platform === :FitModel ||
        throw(ArgumentError("The current report is not a Fit Model report."))
    pers = get(report.input, :personality, nothing)
    if pers === :stepwise
        sel = String.(get(report.input, :selected_effects, String[]))
        isempty(sel) && throw(ArgumentError("Stepwise selected an intercept-only model with no effects to make a model."))
        parsed = QFStats.parse_effect.(sel)
        opts = get(report.input, :options, Dict{Symbol,Any}())
        return Dict("personality" => "standard_least_squares",
            "y" => String.(report.input[:Y]),
            "by" => String.(get(report.input, :By, Symbol[])),
            "effects" => [String.(e.terms) for e in parsed],
            "effect_attributes" => [String.(e.attributes) for e in parsed],
            "center_polynomials" => get(opts, :center_polynomials, true),
            "emphasis" => "effect_leverage",
            "press" => true,
            "confidence_intervals" => get(opts, :confidence_intervals, true),
            "level" => get(report.input, :level, 0.95),
            "language" => get(opts, :language, "en"),
            "report_options" => Dict{String,Any}())
    end
    pers === :standard_least_squares ||
        throw(ArgumentError("The current report is not a Standard Least Squares fit."))
    ys = String.(report.input[:Y])
    response = _desktop_string(request,"response";default=first(ys))
    response in ys || throw(ArgumentError("The response is no longer in the current report."))
    input = get(get(report.input,:response_models,Dict()),response,report.input)
    parsed = QFStats.parse_effect.(input[:effects])
    settings = get(input, :options, Dict{Symbol,Any}())
    if haskey(settings, :random_effect)
        return Dict("y" => String.(input[:Y]), "effects" => [String.(effect.terms) for effect in parsed],
            "effect_attributes" => [String.(effect.attributes) for effect in parsed], "by" => String[],
            "random_effect" => string(settings[:random_effect]), "unbounded" => get(settings, :unbounded, true),
            "no_intercept" => get(settings, :no_intercept, false), "level" => input[:level])
    end
    any(e->!isempty(e.nest) || any(a->a != :rs,e.attributes),parsed) &&
        throw(ArgumentError("This model uses effect attributes not supported in this launcher."))
    opts = get(input,:options,Dict{Symbol,Any}())
    any(k->!(k in (:center_polynomials,:press,:confidence_intervals,:language,:not_drawn,:emphasis)) &&
        !(k in first.(_DESKTOP_FIT_REPORT_OPTIONS)) &&
        !(opts[k] === false || opts[k] === nothing),keys(opts)) &&
        throw(ArgumentError("This report has additional options not yet supported in the model launcher."))
    return Dict("y"=>[response],"by"=>String.(get(report.input,:By,Symbol[])),
        "effects"=>[String.(e.terms) for e in parsed],
        "effect_attributes"=>[String.(e.attributes) for e in parsed],
        "center_polynomials"=>get(opts,:center_polynomials,true),
        "emphasis"=>string(get(opts,:emphasis,:effect_leverage)),
        "press"=>get(opts,:press,false),"confidence_intervals"=>get(opts,:confidence_intervals,false),
        "level"=>get(input,:level,.95),"language"=>get(opts,:language,"en"),
        "report_options"=>Dict{String,Any}(String(k)=>true for (k,_) in _DESKTOP_FIT_REPORT_OPTIONS if get(opts,k,false) === true))
end

function _desktop_merge_fit_response(old, new, response)
    replacements = OutlineNode[]
    function collect_response(node)
        node isa OutlineNode || return
        if get(node.meta,"response",nothing) == response
            push!(replacements,node)
        else
            foreach(collect_response,node.children)
        end
    end
    collect_response(new.root)
    index = Ref(0)
    function replace_response(node)
        node isa OutlineNode || return node
        if get(node.meta,"response",nothing) == response
            index[] += 1
            return replacements[index[]]
        end
        children = replace_response.(node.children)
        all(a === b for (a,b) in zip(children,node.children)) && return node
        return OutlineNode(node.text,children;meta=node.meta)
    end
    root = replace_response(old.root)
    input = copy(old.input)
    models = copy(get(input,:response_models,Dict{String,Any}()))
    models[response] = new.input
    input[:response_models] = models
    return AnalysisReport(:FitModel,input,root;script=vcat(old.script,new.script))
end

const _DESKTOP_FIT_PERSONALITIES = Dict{String,Symbol}(
    "standard_least_squares" => :standard_least_squares,
    "stepwise" => :stepwise,
    "manova" => :manova,
    "nominal_logistic" => :nominal_logistic,
    "ordinal_logistic" => :ordinal_logistic,
    "generalized_linear_model" => :generalized_linear_model,
    "parametric_survival" => :parametric_survival,
    "proportional_hazard" => :proportional_hazard,
)

const _DESKTOP_SURVIVAL_DISTS = Set(("weibull", "lognormal", "exponential", "frechet",
                                     "loglogistic", "normal", "sev", "logistic", "lev"))
const _DESKTOP_GLM_DISTS = Set(("normal", "binomial", "poisson", "exponential"))
const _DESKTOP_GLM_LINKS = Set(("auto", "identity", "logit", "log", "probit", "reciprocal", "power", "cloglog"))

function _desktop_fit_model_script(setup)
    colref(name) = ":" * script_string(name) * "n"
    personality = get(setup, "personality", "standard_least_squares")
    pname = get(QFPlatforms._PERSONALITIES, Symbol(personality), "Standard Least Squares")
    if haskey(setup, "random_effect")
        effects = [join(colref.(terms), " * ") * ("mixture" in setup["effect_attributes"][index] ? " & Mixture" : "")
                   for (index, terms) in enumerate(setup["effects"])]
        parts = ["Y( " * join(colref.(setup["y"]), ", ") * " )", "Effects( " * join(effects, ", ") * " )",
                 "Random Effects( $(colref(setup["random_effect"])) )", "Method( \"REML\" )",
                 "No Intercept( $(Int(setup["no_intercept"])) )", "NoBounds( $(Int(setup["unbounded"])) )",
                 "Set Alpha Level( $(1 - setup["level"]) )", "Run"]
        return "Fit Model( " * join(parts, ", ") * " );"
    end
    parts = ["Y( " * join(colref.(setup["y"]),", ") * " )",
        "Effects( " * join([join(colref.(terms)," * ") *
            ("rs" in get(setup,"effect_attributes",[String[] for _ in setup["effects"]])[i] ? " & RS" : "")
            for (i,terms) in enumerate(setup["effects"])],", ") * " )",
        "Personality( \"" * pname * "\" )"]
    if personality == "standard_least_squares"
        push!(parts, "Center Polynomials( " * (setup["center_polynomials"] ? "1" : "0") * " )")
        push!(parts, "Set Alpha Level( " * string(1-setup["level"]) * " )")
    else
        censor = get(setup, "censor", "")
        isempty(censor) || push!(parts, "Censor( " * colref(censor) * " )")
        if personality == "parametric_survival"
            dist = get(QFPlatforms._SURVIVAL_NAMES, Symbol(get(setup, "distribution", "weibull")), "Weibull")
            push!(parts, "Distribution( " * dist * " )")
        elseif personality == "generalized_linear_model"
            gdist = get(QFPlatforms._GLM_NAMES, Symbol(get(setup, "glm_distribution", "normal")), "Normal")
            push!(parts, "GLM Distribution( \"" * gdist * "\" )")
            lnk = get(setup, "link", "auto")
            lnk == "auto" || push!(parts, "Link Function( \"" * get(QFPlatforms._LINK_NAMES, Symbol(lnk), lnk) * "\" )")
        end
        freq = get(setup, "freq", String[])
        isempty(freq) || push!(parts, "Freq( " * join(colref.(freq), ", ") * " )")
        get(setup, "center_polynomials", true) || push!(parts, "Center Polynomials( 0 )")
        push!(parts, "Set Alpha Level( " * string(1-setup["level"]) * " )")
    end
    isempty(setup["by"]) || push!(parts,"By( " * join(colref.(setup["by"]),", ") * " )")
    if personality == "standard_least_squares"
        extra = get(setup,"report_options",Dict{String,Any}())
        sections = [name * "( 1 )" for (k,name) in _DESKTOP_FIT_REPORT_OPTIONS if get(extra,String(k),false) === true]
        push!(parts,"Run( Press( " * (setup["press"] ? "1" : "0") * " ), Confidence Intervals( " * (setup["confidence_intervals"] ? "1" : "0") * " )" *
            (isempty(sections) ? "" : ", " * colref(first(setup["y"])) * " << { " * join(sections,", ") * " }") * " )")
    else
        runopts = String[]
        get(setup, "wald_tests", false) && push!(runopts, "Wald Tests( 1 )")
        get(setup, "likelihood_ratio_tests", true) || push!(runopts, "Likelihood Ratio Tests( 0 )")
        push!(parts, isempty(runopts) ? "Run" : "Run( " * join(runopts, ", ") * " )")
    end
    "Fit Model( " * join(parts,", ") * " );"
end

# Structured effects keep column names separate from model-expression syntax.
# Compute the entire report before publishing settings or recording a script.
# Helpers for interactive SLS Profiler, Contour Profiler, Optimization & Save Columns
function _desktop_active_sls_fits(table::DataTable)
    report = LAST_REPORT[]
    report !== nothing && report.platform === :FitModel &&
        get(report.input, :personality, nothing) === :standard_least_squares ||
        throw(ArgumentError("The current report is not a Standard Least Squares fit."))
    haskey(get(report.input, :options, Dict()), :random_effect) &&
        throw(ArgumentError("Use the prediction profiler in the REML report instead of a fixed-effects refit."))
    ys = Symbol.(report.input[:Y])
    fits = QFStats.FitModelResult[]
    for y in ys
        rinput = get(get(report.input, :response_models, Dict()), String(y), report.input)
        opts = get(rinput, :options, Dict{Symbol,Any}())
        effs = String.(rinput[:effects])
        lvl = Float64(get(rinput, :level, 0.95))
        push!(fits, QFStats.fit_model(table, y, effs; level = lvl,
                                        center_polynomials = get(opts, :center_polynomials, true)))
    end
    return fits
end

function _default_response_limit(table::DataTable, fit::QFStats.FitModelResult)
    col = column(table, fit.response)
    rl = get_property(col, ResponseLimits)
    vals = fit.fitted .+ fit.residuals
    lo_d, hi_d = isempty(vals) ? (0.0, 1.0) : extrema(vals)
    lo_d == hi_d && (hi_d = lo_d + 1.0)
    if rl !== nothing
        gs = replace(lowercase(strip(rl.goal)), " " => "_")
        g = gs == "minimize" ? :minimize : gs == "match_target" ? :match_target : gs == "none" ? :none : :maximize
        lo = rl.lower === nothing ? lo_d : Float64(rl.lower)
        hi = rl.upper === nothing ? hi_d : Float64(rl.upper)
        lo >= hi && (hi = lo + 1.0)
        mid = rl.middle === nothing ? (lo + hi) / 2 : Float64(rl.middle)
        imp = rl.importance === nothing ? 1.0 : Float64(rl.importance)
        ld = rl.low_d === nothing ? 0.0183 : Float64(rl.low_d)
        md = rl.mid_d === nothing ? 0.5 : Float64(rl.mid_d)
        hd = rl.high_d === nothing ? 0.9819 : Float64(rl.high_d)
        return (goal = g, lower = lo, middle = mid, upper = hi, importance = imp,
                low_d = ld, mid_d = md, high_d = hd)
    end
    return (goal = :maximize, lower = lo_d, middle = (lo_d + hi_d) / 2, upper = hi_d, importance = 1.0,
            low_d = 0.0183, mid_d = 0.5, high_d = 0.9819)
end

function _parse_response_limits(request, table::DataTable, fits::Vector{QFStats.FitModelResult})
    raw = get(request, "response_limits", nothing)
    out = NamedTuple{(:goal, :lower, :middle, :upper, :importance, :low_d, :mid_d, :high_d),
                     Tuple{Symbol,Float64,Float64,Float64,Float64,Float64,Float64,Float64}}[]
    for (i, fit) in enumerate(fits)
        def = _default_response_limit(table, fit)
        if raw isa AbstractVector && i <= length(raw) && raw[i] isa AbstractDict
            it = raw[i]
            g = Symbol(lowercase(strip(string(get(it, "goal", string(def.goal))))))
            g in (:maximize, :minimize, :match_target, :none) || (g = def.goal)
            lo = Float64(get(it, "lower", def.lower))
            hi = Float64(get(it, "upper", def.upper))
            lo < hi || (hi = lo + 1e-6)
            mid = clamp(Float64(get(it, "middle", (lo + hi) / 2)), lo, hi)
            imp = max(0.0, Float64(get(it, "importance", def.importance)))
            ld = clamp(Float64(get(it, "low_d", def.low_d)), 0.0, 1.0)
            md = clamp(Float64(get(it, "mid_d", def.mid_d)), 0.0, 1.0)
            hd = clamp(Float64(get(it, "high_d", def.high_d)), 0.0, 1.0)
            push!(out, (goal = g, lower = lo, middle = mid, upper = hi, importance = imp,
                        low_d = ld, mid_d = md, high_d = hd))
        else
            push!(out, def)
        end
    end
    return out
end

function _build_sls_profile_payload(table::DataTable, fits::Vector{QFStats.FitModelResult},
                                    cur::Dict{Symbol,Any}, limits,
                                    x_factor_name::AbstractString, y_factor_name::AbstractString;
                                    feasible::Bool = true,
                                    factor_ranges::Dict{Symbol,Tuple{Float64,Float64}} = Dict{Symbol,Tuple{Float64,Float64}}(),
                                    x_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                    y_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                    include_importance::Bool = false)
    factors = QFStats.profile_factors(fits; dt = table)
    for f in factors
        if !haskey(cur, f.name)
            cur[f.name] = f.continuous ? f.mean : f.levels[1]
        elseif f.continuous
            cur[f.name] = Float64(cur[f.name])
        else
            s = string(cur[f.name])
            cur[f.name] = s in f.levels ? s : f.levels[1]
        end
    end
    f_out = Dict{String,Any}[]
    for f in factors
        push!(f_out, Dict{String,Any}(
            "name" => String(f.name),
            "continuous" => f.continuous,
            "low" => f.continuous ? f.low : 0.0,
            "high" => f.continuous ? f.high : 0.0,
            "current" => f.continuous ? Float64(cur[f.name]) : string(cur[f.name]),
            "levels" => f.levels,
        ))
    end

    r_out = Dict{String,Any}[]
    ds = Float64[]
    for (i, fit) in enumerate(fits)
        pred, se = QFStats.predict_at(fit, cur; dt = table)
        q = fit.df_error > 0 ? QFStats.Distributions.quantile(QFStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
        half = (isfinite(q) && isfinite(se)) ? q * se : 0.0
        lim = limits[i]
        dval = QFStats.desirability(pred, lim.goal; lower = lim.lower, middle = lim.middle, upper = lim.upper,
                                      low_d = lim.low_d, mid_d = lim.mid_d, high_d = lim.high_d, smooth = true)
        push!(ds, dval)
        col = column(table, fit.response)
        uprop = get_property(col, Units)
        units = uprop !== nothing ? uprop.text : ""
        rlprop = get_property(col, ResponseLimits)
        spec_lo = (rlprop !== nothing && rlprop.lower !== nothing && isfinite(Float64(rlprop.lower))) ? Float64(rlprop.lower) : nothing
        spec_hi = (rlprop !== nothing && rlprop.upper !== nothing && isfinite(Float64(rlprop.upper))) ? Float64(rlprop.upper) : nothing
        push!(r_out, Dict{String,Any}(
            "name" => String(fit.response),
            "units" => units,
            "current_y" => isfinite(pred) ? pred : 0.0,
            "se" => isfinite(se) ? se : 0.0,
            "ci_low" => isfinite(pred) ? pred - half : 0.0,
            "ci_high" => isfinite(pred) ? pred + half : 0.0,
            "goal" => String(lim.goal),
            "lower" => lim.lower,
            "middle" => lim.middle,
            "upper" => lim.upper,
            "low_d" => lim.low_d,
            "mid_d" => lim.mid_d,
            "high_d" => lim.high_d,
            "spec_lower" => spec_lo,
            "spec_upper" => spec_hi,
            "importance" => lim.importance,
            "desirability" => isfinite(dval) ? dval : 0.0,
        ))
    end
    overall = QFStats.overall_desirability(ds, Float64[l.importance for l in limits])

    # Prediction Profiler curves: responses × factors (21 pts per continuous factor)
    curves = Vector{Any}()
    trial = copy(cur)
    for fit in fits
        q = fit.df_error > 0 ? QFStats.Distributions.quantile(QFStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
        rcurves = Dict{String,Any}[]
        for f in factors
            orig_val = trial[f.name]
            if f.continuous
                rlo, rhi = get(factor_ranges, f.name, (f.low, f.high))
                (isfinite(rlo) && isfinite(rhi) && rhi > rlo) || ((rlo, rhi) = (f.low, f.high))
                xs = collect(range(rlo, rhi; length = 21))
                ys = Vector{Float64}(undef, 21)
                lo = Vector{Float64}(undef, 21)
                hi = Vector{Float64}(undef, 21)
                for (k, xv) in enumerate(xs)
                    trial[f.name] = xv
                    pr, se = QFStats.predict_at(fit, trial; dt = table)
                    h = (isfinite(q) && isfinite(se)) ? q * se : 0.0
                    p = isfinite(pr) ? pr : 0.0
                    ys[k] = p; lo[k] = p - h; hi[k] = p + h
                end
                push!(rcurves, Dict{String,Any}("xs" => xs, "ys" => ys, "ci_low" => lo, "ci_high" => hi))
            else
                xs = collect(1.0:length(f.levels))
                ys = Float64[]; lo = Float64[]; hi = Float64[]
                for lv in f.levels
                    trial[f.name] = lv
                    pr, se = QFStats.predict_at(fit, trial; dt = table)
                    h = (isfinite(q) && isfinite(se)) ? q * se : 0.0
                    p = isfinite(pr) ? pr : 0.0
                    push!(ys, p); push!(lo, p - h); push!(hi, p + h)
                end
                push!(rcurves, Dict{String,Any}("xs" => xs, "ys" => ys, "ci_low" => lo, "ci_high" => hi))
            end
            trial[f.name] = orig_val
        end
        push!(curves, rcurves)
    end

    # Contour Profiler 2D grid (29×29) across selected two continuous factors
    cont_factors = [f for f in factors if f.continuous]
    contour_payload = Dict{String,Any}("available" => false)
    if length(cont_factors) >= 2
        xf = let idx = findfirst(f -> String(f.name) == x_factor_name, cont_factors)
            idx === nothing ? cont_factors[1] : cont_factors[idx]
        end
        yf = let idx = findfirst(f -> String(f.name) == y_factor_name && f.name != xf.name, cont_factors)
            idx === nothing ? first(f for f in cont_factors if f.name != xf.name) : cont_factors[idx]
        end
        xlo, xhi = x_range === nothing ? (xf.low, xf.high) : x_range
        (isfinite(xlo) && isfinite(xhi) && xhi > xlo) || ((xlo, xhi) = (xf.low, xf.high))
        ylo, yhi = y_range === nothing ? (yf.low, yf.high) : y_range
        (isfinite(ylo) && isfinite(yhi) && yhi > ylo) || ((ylo, yhi) = (yf.low, yf.high))
        n_grid = 29
        gxs = collect(range(xlo, xhi; length = n_grid))
        gys = collect(range(ylo, yhi; length = n_grid))
        grids = Vector{Vector{Float64}}()
        ox, oy = trial[xf.name], trial[yf.name]
        for fit in fits
            vals = Vector{Float64}(undef, n_grid * n_grid)
            k = 1
            for yv in gys
                trial[yf.name] = yv
                for xv in gxs
                    trial[xf.name] = xv
                    pr, _ = QFStats.predict_at(fit, trial; dt = table)
                    vals[k] = isfinite(pr) ? pr : 0.0
                    k += 1
                end
            end
            push!(grids, vals)
        end
        trial[xf.name] = ox; trial[yf.name] = oy
        contour_payload = Dict{String,Any}(
            "available" => true,
            "x_factor" => String(xf.name),
            "y_factor" => String(yf.name),
            "nx" => n_grid,
            "ny" => n_grid,
            "xs" => gxs,
            "ys" => gys,
            "grids" => grids,
        )
    end

    out = Dict{String,Any}(
        "factors" => f_out,
        "responses" => r_out,
        "overall_desirability" => isfinite(overall) ? overall : 0.0,
        "feasible" => feasible,
        "curves" => curves,
        "contour" => contour_payload,
    )
    if include_importance
        vi = QFStats.variable_importance(fits; dt = table, n_samples = 2048)
        # Marginal Model Plots: E_{X_{-j}}[y_r(x_j, X_{-j})] and SD over uniform inputs
        m_n = length(fits)
        d_n = length(factors)
        rng_m = QFData.Random.MersenneTwister(20261220)
        M_draw = 48
        A_m = Matrix{Any}(undef, M_draw, d_n)
        for (j, f) in enumerate(factors)
            if f.continuous
                span = f.high - f.low
                for i in 1:M_draw; A_m[i, j] = f.low + rand(rng_m) * span; end
            else
                nl = length(f.levels)
                for i in 1:M_draw; A_m[i, j] = f.levels[rand(rng_m, 1:nl)]; end
            end
        end
        marg_xs = Vector{Vector{Float64}}(undef, d_n)
        marg_means = [Vector{Vector{Float64}}(undef, d_n) for _ in 1:m_n]
        marg_sds = [Vector{Vector{Float64}}(undef, d_n) for _ in 1:m_n]
        sdict_m = Dict{Symbol,Any}()
        for (j, f) in enumerate(factors)
            grid_vals = f.continuous ? collect(range(f.low, f.high; length = 21)) : collect(1.0:length(f.levels))
            marg_xs[j] = grid_vals
            ng = length(grid_vals)
            m_arr = [Vector{Float64}(undef, ng) for _ in 1:m_n]
            s_arr = [Vector{Float64}(undef, ng) for _ in 1:m_n]
            for g in 1:ng
                sums = zeros(Float64, m_n)
                sq_sums = zeros(Float64, m_n)
                cnts = zeros(Int, m_n)
                for i in 1:M_draw
                    for k in 1:d_n
                        sdict_m[factors[k].name] = (k == j) ? (f.continuous ? grid_vals[g] : f.levels[g]) : A_m[i, k]
                    end
                    for r in 1:m_n
                        pr, _ = QFStats.predict_at(fits[r], sdict_m; dt = table)
                        if isfinite(pr)
                            sums[r] += pr
                            sq_sums[r] += pr * pr
                            cnts[r] += 1
                        end
                    end
                end
                for r in 1:m_n
                    if cnts[r] > 0
                        mu = sums[r] / cnts[r]
                        v = max(sq_sums[r] / cnts[r] - mu * mu, 0.0)
                        m_arr[r][g] = mu
                        s_arr[r][g] = sqrt(v)
                    else
                        m_arr[r][g] = 0.0
                        s_arr[r][g] = 0.0
                    end
                end
            end
            for r in 1:m_n
                marg_means[r][j] = m_arr[r]
                marg_sds[r][j] = s_arr[r]
            end
        end
        vi_out = Dict{String,Any}(
            "factors" => String.(vi.factors),
            "responses" => String.(vi.responses),
            "overall_main" => vi.overall_main,
            "overall_total" => vi.overall_total,
            "main" => [vec(vi.main[r, :]) for r in 1:length(vi.responses)],
            "total" => [vec(vi.total[r, :]) for r in 1:length(vi.responses)],
            "marginal" => Dict{String,Any}(
                "xs" => marg_xs,
                "means" => marg_means,
                "sds" => marg_sds,
            ),
        )
        _attach_marginal_table_data!(vi_out, table, String.(vi.factors), String.(vi.responses))
        out["variable_importance"] = vi_out
    end
    return out
end

function _attach_marginal_table_data!(vi::Dict{String,Any}, table::DataTable,
                                      fnames::Vector{String}, ynames::Vector{String})
    marg = get(vi, "marginal", nothing)
    marg isa Dict{String,Any} || return vi
    nr = n_rows(table)
    rs = table.row_states
    data_xs = Vector{Vector{Float64}}(undef, length(fnames))
    for (j, fn) in enumerate(fnames)
        v = fill(NaN, nr)
        if has_column(table, fn)
            col = column(table, fn)
            if col.modeling_type === :Continuous && col.data_type === :Numeric
                @inbounds for i in 1:nr
                    val = col.data[i]
                    val isa Real && isfinite(val) && (v[i] = Float64(val))
                end
            else
                lvls = String[]
                lmap = Dict{String,Int}()
                for val in col.data
                    ismissing(val) && continue
                    s = string(val)
                    if !haskey(lmap, s)
                        push!(lvls, s)
                        lmap[s] = length(lvls)
                    end
                end
                @inbounds for i in 1:nr
                    val = col.data[i]
                    ismissing(val) || (v[i] = Float64(get(lmap, string(val), 0)))
                end
            end
        end
        data_xs[j] = v
    end
    data_ys = Vector{Vector{Float64}}(undef, length(ynames))
    for (r, yn) in enumerate(ynames)
        v = fill(NaN, nr)
        if has_column(table, yn)
            col = column(table, yn)
            @inbounds for i in 1:nr
                val = col.data[i]
                val isa Real && isfinite(val) && (v[i] = Float64(val))
            end
        end
        data_ys[r] = v
    end
    marg["data_xs"] = data_xs
    marg["data_ys"] = data_ys
    marg["data_colors"] = Int[Int(rs.color[i]) for i in 1:nr]
    marg["data_markers"] = Int[Int(rs.marker[i]) for i in 1:nr]
    marg["data_hidden"] = Bool[Bool(rs.hidden[i]) for i in 1:nr]
    return vi
end

function _parse_opt_constraints(request)
    bounds = Dict{Symbol,Tuple{Float64,Float64}}()
    raw_b = get(request, "bounds", nothing)
    if raw_b isa AbstractDict
        for (k, v) in raw_b
            if v isa AbstractVector && length(v) == 2
                lo, hi = Float64(v[1]), Float64(v[2])
                lo <= hi && (bounds[Symbol(k)] = (lo, hi))
            end
        end
    end
    locked = Set{Symbol}()
    raw_l = get(request, "locked", nothing)
    if raw_l isa AbstractVector
        for k in raw_l; push!(locked, Symbol(k)); end
    end
    lcons = Tuple{Dict{Symbol,Float64},Float64}[]
    eq_cons = Tuple{Dict{Symbol,Float64},Float64}[]
    raw_c = get(request, "linear_constraints", nothing)
    if raw_c isa AbstractVector
        for item in raw_c
            item isa AbstractDict || continue
            coeffs = Dict{Symbol,Float64}()
            rc = get(item, "coeffs", nothing)
            if rc isa AbstractDict
                for (k, v) in rc
                    fv = Float64(v)
                    fv != 0.0 && (coeffs[Symbol(k)] = fv)
                end
            end
            rhs = Float64(get(item, "rhs", 0.0))
            isempty(coeffs) && continue
            sense = lowercase(strip(string(get(item, "sense", "le"))))
            if sense in ("eq", "=", "==")
                push!(eq_cons, (coeffs, rhs))
            elseif sense in ("ge", ">=", "≥")
                neg = Dict{Symbol,Float64}(k => -v for (k, v) in coeffs)
                push!(lcons, (neg, -rhs))
            else
                push!(lcons, (coeffs, rhs))
            end
        end
    end
    raw_ec = get(request, "equality_constraints", nothing)
    if raw_ec isa AbstractVector
        for item in raw_ec
            item isa AbstractDict || continue
            coeffs = Dict{Symbol,Float64}()
            rc = get(item, "coeffs", nothing)
            if rc isa AbstractDict
                for (k, v) in rc
                    fv = Float64(v)
                    fv != 0.0 && (coeffs[Symbol(k)] = fv)
                end
            end
            rhs = Float64(get(item, "rhs", 0.0))
            isempty(coeffs) || push!(eq_cons, (coeffs, rhs))
        end
    end
    eq_groups = Vector{Symbol}[]
    raw_eg = get(request, "equal_groups", nothing)
    if raw_eg isa AbstractVector
        for grp in raw_eg
            grp isa AbstractVector || continue
            syms = unique(Symbol[Symbol(strip(string(x))) for x in grp if !isempty(strip(string(x)))])
            length(syms) >= 2 && push!(eq_groups, syms)
        end
    end
    return (bounds = bounds, locked = locked, lcons = lcons, eq_cons = eq_cons, eq_groups = eq_groups)
end

function _infer_validation_group(table::DataTable, r::Int, fits::Vector{QFStats.FitModelResult})
    # Detect phase-locked (static) vs phase-dependent runs when factor names share numbered prefixes (e.g. T1,T2,T3)
    factors = QFStats.profile_factors(fits; dt = table)
    groups = Dict{String,Vector{Symbol}}()
    for f in factors
        f.continuous || continue
        m = match(r"^([A-Za-z_]+)(\d+)$", String(f.name))
        m === nothing && continue
        push!(get!(groups, m.captures[1], Symbol[]), f.name)
    end
    multi = [cols for cols in values(groups) if length(cols) >= 2]
    if !isempty(multi)
        all_equal = true
        for cols in multi
            vals = Float64[]
            for c in cols
                v = column(table, c).data[r]
                v isa Real && isfinite(v) && push!(vals, Float64(v))
            end
            if length(vals) >= 2 && (maximum(vals) - minimum(vals)) > 1e-6
                all_equal = false
                break
            end
        end
        return all_equal ? "Static" : "Phase-Dependent"
    end
    if has_column(table, :Type)
        v = column(table, :Type).data[r]
        v !== missing && return string(v)
    end
    return "Validation"
end

function _desktop_fit_model(request, operation)
    table = _desktop_current_table(request)
    generation = _DESKTOP_TABLE_GENERATION[]
    if operation == "fit_model_stepwise_to_sls"
        report = LAST_REPORT[]
        report !== nothing && report.platform === :FitModel &&
            get(report.input, :personality, nothing) === :stepwise ||
            throw(ArgumentError("The current report is not a Stepwise fit."))
        sel = String.(get(report.input, :selected_effects, String[]))
        isempty(sel) && throw(ArgumentError("Stepwise selected an intercept-only model with no effects to fit in Standard Least Squares."))
        parsed_sel = QFStats.parse_effect.(sel)
        old_opts = get(report.input, :options, Dict{Symbol,Any}())
        setup = Dict{String,Any}(
            "table_generation" => generation,
            "personality" => "standard_least_squares",
            "y" => String.(report.input[:Y]),
            "by" => String.(get(report.input, :By, Symbol[])),
            "effects" => [String.(e.terms) for e in parsed_sel],
            "effect_attributes" => [String.(e.attributes) for e in parsed_sel],
            "center_polynomials" => get(old_opts, :center_polynomials, true),
            "press" => true,
            "confidence_intervals" => get(old_opts, :confidence_intervals, true),
            "level" => Float64(get(report.input, :level, 0.95)),
            "language" => _desktop_string(request, "language"; default = string(get(old_opts, :language, "en"))),
            "emphasis" => _desktop_string(request, "emphasis"; default = "effect_leverage"),
            "save_setup" => false,
        )
        res = _desktop_fit_model(setup, "fit_model_run")
        res["converted_from_stepwise"] = true
        return res
    end
    if operation == "fit_model_validation"
        fits = _desktop_active_sls_fits(table)
        lvl = _doe_number(request, "level"; default = fits[1].level)
        isfinite(lvl) && 0 < lvl < 1 || throw(ArgumentError("Confidence level must be between zero and one."))
        scope = lowercase(strip(_desktop_string(request, "scope"; default = "validation")))
        raw_rows = get(request, "rows", nothing)
        row_idxs = if raw_rows isa AbstractVector && !isempty(raw_rows)
            Int[Int(r) for r in raw_rows]
        elseif scope == "excluded"
            used_set = Set(fits[1].rows)
            Int[r for r in 1:n_rows(table) if table.row_states.excluded[r] && !(r in used_set)]
        else
            nothing
        end
        unseen_str = lowercase(strip(_desktop_string(request, "unseen_nominal"; default = "zero")))
        unseen_nom = unseen_str == "nan" ? :nan : :zero
        overrides = Dict{Symbol,Any}()
        raw_ov = get(request, "nominal_overrides", nothing)
        if raw_ov isa AbstractDict
            for (k, v) in raw_ov
                s = strip(string(v))
                !isempty(s) && s != "(auto)" && (overrides[Symbol(k)] = s)
            end
        end
        val = QFStats.validate_fits(fits, table; rows = row_idxs, level = lvl,
                                    unseen_nominal = unseen_nom, nominal_overrides = overrides)
        id_col = has_column(table, :Bioreactor) ? column(table, :Bioreactor).data : nothing
        row_meta = Dict{String,Any}[]
        row_labels = Dict{Int,String}()
        row_groups = Dict{Int,String}()
        factors = QFStats.profile_factors(fits; dt = table)
        for r in val.rows
            lbl = id_col === nothing ? "Row $r" : "Bio $(id_col[r])"
            grp = _infer_validation_group(table, r, fits)
            row_labels[r] = lbl
            row_groups[r] = grp
            fmap = Dict{String,Any}()
            for f in factors
                v = column(table, f.name).data[r]
                fmap[String(f.name)] = v === missing ? "" : (v isa Real ? Float64(v) : string(v))
            end
            push!(row_meta, Dict{String,Any}("row" => r, "label" => lbl, "group" => grp, "settings" => fmap))
        end
        resp_out = Dict{String,Any}[]
        for (fit, vr) in zip(fits, val.results)
            col = column(table, fit.response)
            uprop = get_property(col, Units)
            units = uprop !== nothing ? uprop.text : ""
            ents = Dict{String,Any}[]
            for e in vr.entries
                push!(ents, Dict{String,Any}(
                    "row" => e.row,
                    "label" => get(row_labels, e.row, "Row $(e.row)"),
                    "group" => get(row_groups, e.row, "Validation"),
                    "actual" => isfinite(e.actual) ? e.actual : nothing,
                    "predicted" => isfinite(e.predicted) ? e.predicted : nothing,
                    "residual" => isfinite(e.residual) ? e.residual : nothing,
                    "se_mean" => isfinite(e.se_mean) ? e.se_mean : nothing,
                    "se_pred" => isfinite(e.se_pred) ? e.se_pred : nothing,
                    "ci_low" => isfinite(e.ci_low) ? e.ci_low : nothing,
                    "ci_high" => isfinite(e.ci_high) ? e.ci_high : nothing,
                    "pi_low" => isfinite(e.pi_low) ? e.pi_low : nothing,
                    "pi_high" => isfinite(e.pi_high) ? e.pi_high : nothing,
                    "in_ci" => e.in_ci,
                    "in_pi" => e.in_pi,
                ))
            end
            push!(resp_out, Dict{String,Any}(
                "name" => String(vr.response),
                "units" => units,
                "n" => vr.n,
                "rmsep" => isfinite(vr.rmsep) ? vr.rmsep : nothing,
                "mae" => isfinite(vr.mae) ? vr.mae : nothing,
                "bias" => isfinite(vr.bias) ? vr.bias : nothing,
                "ci_coverage" => isfinite(vr.ci_coverage) ? vr.ci_coverage : nothing,
                "pi_coverage" => isfinite(vr.pi_coverage) ? vr.pi_coverage : nothing,
                "entries" => ents,
            ))
        end
        nom_cols = Dict{String,Any}[]
        seen_nom = Set{Symbol}()
        for fit in fits, c in fit.design.used
            info = fit.design.infos[c]
            (!info.continuous && !(c in seen_nom)) || continue
            push!(seen_nom, c)
            push!(nom_cols, Dict{String,Any}("name" => String(c), "levels" => copy(info.levels)))
        end
        # Table 2 style block-invariant group difference Δ(Phase-Dependent - Static) ± 95% PI
        pd_rows = Int[r for r in val.rows if get(row_groups, r, "") == "Phase-Dependent"]
        st_rows = Int[r for r in val.rows if get(row_groups, r, "") == "Static"]
        group_diff = Dict{String,Any}[]
        if !isempty(pd_rows) && !isempty(st_rows)
            for (fit, vr) in zip(fits, val.results)
                function _group_settings(grows::Vector{Int})
                    s = Dict{Symbol,Any}()
                    for c in fit.design.used
                        if haskey(overrides, c)
                            s[c] = overrides[c]
                        elseif fit.design.infos[c].continuous
                            vs = Float64[Float64(column(table, c).data[r]) for r in grows
                                         if column(table, c).data[r] isa Real && isfinite(column(table, c).data[r])]
                            s[c] = isempty(vs) ? NaN : sum(vs) / length(vs)
                        else
                            s[c] = column(table, c).data[grows[1]]
                        end
                    end
                    return s
                end
                diff_pred = QFStats.predict_difference(fit, _group_settings(pd_rows), _group_settings(st_rows);
                    dt = table, n_a = length(pd_rows), n_b = length(st_rows),
                    level = lvl, unseen_nominal = unseen_nom)
                ycol = column(table, fit.response).data
                pd_ys = Float64[Float64(ycol[r]) for r in pd_rows if ycol[r] isa Real && isfinite(ycol[r])]
                st_ys = Float64[Float64(ycol[r]) for r in st_rows if ycol[r] isa Real && isfinite(ycol[r])]
                obs_pd = isempty(pd_ys) ? NaN : sum(pd_ys) / length(pd_ys)
                obs_st = isempty(st_ys) ? NaN : sum(st_ys) / length(st_ys)
                obs_delta = (isfinite(obs_pd) && isfinite(obs_st)) ? (obs_pd - obs_st) : NaN
                in_pi = isfinite(obs_delta) && isfinite(diff_pred.pi_low) && isfinite(diff_pred.pi_high) &&
                        (diff_pred.pi_low <= obs_delta <= diff_pred.pi_high)
                push!(group_diff, Dict{String,Any}(
                    "name" => String(fit.response),
                    "obs_pd_mean" => isfinite(obs_pd) ? obs_pd : nothing,
                    "obs_static_mean" => isfinite(obs_st) ? obs_st : nothing,
                    "obs_delta" => isfinite(obs_delta) ? obs_delta : nothing,
                    "pred_delta" => isfinite(diff_pred.delta) ? diff_pred.delta : nothing,
                    "pi_half" => isfinite(diff_pred.pi_half) ? diff_pred.pi_half : nothing,
                    "pi_low" => isfinite(diff_pred.pi_low) ? diff_pred.pi_low : nothing,
                    "pi_high" => isfinite(diff_pred.pi_high) ? diff_pred.pi_high : nothing,
                    "in_pi" => in_pi,
                ))
            end
        end
        return Dict{String,Any}(
            "level" => lvl,
            "scope" => scope,
            "rows" => row_meta,
            "responses" => resp_out,
            "nominal_columns" => nom_cols,
            "group_diff" => group_diff,
        )
    end
    if operation == "fit_model_profile" || operation == "fit_model_optimize" || operation == "fit_model_compare_opt"
        if LAST_REPORT[] !== nothing && get(LAST_REPORT[].input, :mode, nothing) === :formula_profiler
            return _desktop_formula_profiler_op(request, operation, table, LAST_REPORT[])
        end
        fits = _desktop_active_sls_fits(table)
        limits = _parse_response_limits(request, table, fits)
        cur = Dict{Symbol,Any}()
        raw_cur = get(request, "current_x", nothing)
        if raw_cur isa AbstractDict
            for (k, v) in raw_cur
                cur[Symbol(k)] = v
            end
        end
        xf = strip(_desktop_string(request, "x_factor"; default = "", empty = true))
        yf = strip(_desktop_string(request, "y_factor"; default = "", empty = true))
        factor_ranges = Dict{Symbol,Tuple{Float64,Float64}}()
        raw_fr = get(request, "factor_ranges", nothing)
        if raw_fr isa AbstractDict
            for (k, v) in raw_fr
                if v isa AbstractVector && length(v) == 2
                    lo, hi = Float64(v[1]), Float64(v[2])
                    (isfinite(lo) && isfinite(hi) && hi > lo) && (factor_ranges[Symbol(k)] = (lo, hi))
                end
            end
        end
        function _opt_range(key::String)
            v = get(request, key, nothing)
            if v isa AbstractVector && length(v) == 2
                lo, hi = Float64(v[1]), Float64(v[2])
                (isfinite(lo) && isfinite(hi) && hi > lo) && return (lo, hi)
            end
            return nothing
        end
        x_range = _opt_range("x_range")
        y_range = _opt_range("y_range")
        if operation == "fit_model_optimize" || operation == "fit_model_compare_opt"
            cons = _parse_opt_constraints(request)
            trips = _desktop_integer(request, "trips"; default = 20, min = 1, max = 200)
            max_iter = _desktop_integer(request, "max_iter"; default = 250, min = 10, max = 5000)
            tol = _doe_number(request, "tol"; default = 1e-5)
            if operation == "fit_model_compare_opt"
                opt_free = QFStats.maximize_desirability(fits, limits;
                    start = isempty(cur) ? nothing : cur, dt = table,
                    bounds = isempty(cons.bounds) ? nothing : cons.bounds,
                    locked = cons.locked, linear_constraints = cons.lcons,
                    trips = trips, max_iter = max_iter, tol = tol)
                opt_const = QFStats.maximize_desirability(fits, limits;
                    start = isempty(cur) ? nothing : cur, dt = table,
                    bounds = isempty(cons.bounds) ? nothing : cons.bounds,
                    locked = cons.locked, linear_constraints = cons.lcons,
                    equal_groups = cons.eq_groups, equality_constraints = cons.eq_cons,
                    trips = trips, max_iter = max_iter, tol = tol)
                factors = QFStats.profile_factors(fits; dt = table)
                fac_rows = Dict{String,Any}[]
                for f in factors
                    push!(fac_rows, Dict{String,Any}(
                        "name" => String(f.name),
                        "continuous" => f.continuous,
                        "unconstrained" => f.continuous ? Float64(opt_free.settings[f.name]) : string(opt_free.settings[f.name]),
                        "constrained" => f.continuous ? Float64(opt_const.settings[f.name]) : string(opt_const.settings[f.name]),
                    ))
                end
                resp_rows = Dict{String,Any}[]
                for (i, fit) in enumerate(fits)
                    pf = opt_free.predicted[i]
                    pc = opt_const.predicted[i]
                    push!(resp_rows, Dict{String,Any}(
                        "name" => String(fit.response),
                        "goal" => String(limits[i].goal),
                        "unconstrained" => isfinite(pf) ? pf : 0.0,
                        "constrained" => isfinite(pc) ? pc : 0.0,
                        "delta" => (isfinite(pf) && isfinite(pc)) ? (pf - pc) : 0.0,
                        "unconstrained_d" => isfinite(opt_free.desirabilities[i]) ? opt_free.desirabilities[i] : 0.0,
                        "constrained_d" => isfinite(opt_const.desirabilities[i]) ? opt_const.desirabilities[i] : 0.0,
                    ))
                end
                return Dict{String,Any}(
                    "equal_groups" => [String.(g) for g in opt_const.equal_groups],
                    "unconstrained_overall" => isfinite(opt_free.overall) ? opt_free.overall : 0.0,
                    "constrained_overall" => isfinite(opt_const.overall) ? opt_const.overall : 0.0,
                    "gain_overall" => (isfinite(opt_free.overall) && isfinite(opt_const.overall)) ? (opt_free.overall - opt_const.overall) : 0.0,
                    "unconstrained_feasible" => opt_free.feasible,
                    "constrained_feasible" => opt_const.feasible,
                    "factors" => fac_rows,
                    "responses" => resp_rows,
                )
            end
            opt = QFStats.maximize_desirability(fits, limits;
                start = isempty(cur) ? nothing : cur, dt = table,
                bounds = isempty(cons.bounds) ? nothing : cons.bounds,
                locked = cons.locked, linear_constraints = cons.lcons,
                equal_groups = cons.eq_groups, equality_constraints = cons.eq_cons,
                trips = trips, max_iter = max_iter, tol = tol)
            include_imp = _desktop_boolean(request, "include_importance"; default = false)
            return _build_sls_profile_payload(table, fits, copy(opt.settings), limits, xf, yf;
                feasible = opt.feasible, factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                include_importance = include_imp)
        else
            include_imp = _desktop_boolean(request, "include_importance"; default = false)
            is_default_req = isempty(cur) && raw_fr === nothing && x_range === nothing && y_range === nothing &&
                             get(request, "response_limits", nothing) === nothing
            if is_default_req && LAST_REPORT[] !== nothing
                ckey = hash((:sls_profile, objectid(LAST_REPORT[]), _DESKTOP_DATA_VERSION[], include_imp, xf, yf,
                             table.row_states.excluded))
                cached = get(_DESKTOP_PROFILER_CACHE, ckey, nothing)
                cached !== nothing && return cached
                payload = _build_sls_profile_payload(table, fits, cur, limits, xf, yf;
                    factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                    include_importance = include_imp)
                length(_DESKTOP_PROFILER_CACHE) >= 24 && empty!(_DESKTOP_PROFILER_CACHE)
                _DESKTOP_PROFILER_CACHE[ckey] = payload
                return payload
            end
            return _build_sls_profile_payload(table, fits, cur, limits, xf, yf;
                factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                include_importance = include_imp)
        end
    end

    if operation == "fit_model_save_column"
        fits = _desktop_active_sls_fits(table)
        resp_name = strip(_desktop_string(request, "response"; default = "", empty = true))
        kind = lowercase(strip(_desktop_string(request, "kind")))
        targets = isempty(resp_name) ? fits : filter(f -> String(f.response) == resp_name, fits)
        isempty(targets) && throw(ArgumentError("Response '$resp_name' not found in current fit."))
        get(table.metadata, "locked", false) && throw(ArgumentError("The data table is locked."))
        created = String[]
        nr = n_rows(table)
        function unique_col(base::String)
            nm = base; k = 2
            while has_column(table, nm); nm = "$(base) $(k)"; k += 1; end
            return nm
        end
        for fit in targets
            rname = String(fit.response)
            if kind == "prediction_formula"
                fsrc = QFStats.prediction_formula(fit, table)
                cname = unique_col("Pred Formula $(rname)")
                col = Column(cname, Vector{Union{Missing,Float64}}(missing, nr);
                             data_type = :Numeric, modeling_type = :Continuous,
                             properties = ColumnProperty[Formula(fsrc)])
                add_column!(table, col)
                push!(created, cname)
            elseif kind in ("residuals", "studentized_residuals", "hats", "cooks_d")
                vals = Vector{Union{Missing,Float64}}(missing, nr)
                src_v = kind == "residuals" ? fit.residuals :
                        kind == "studentized_residuals" ? (isempty(fit.externally_studentized) ? fit.studentized : fit.externally_studentized) :
                        kind == "hats" ? fit.leverage : fit.cooks_d
                for (k, ri) in enumerate(fit.rows)
                    k <= length(src_v) && isfinite(src_v[k]) && (vals[ri] = src_v[k])
                end
                prefix = kind == "residuals" ? "Residual" :
                         kind == "studentized_residuals" ? "Studentized Resid" :
                         kind == "hats" ? "Hats" : "Cook's D Influence"
                cname = unique_col("$(prefix) $(rname)")
                add_column!(table, Column(cname, vals; data_type = :Numeric, modeling_type = :Continuous))
                push!(created, cname)
            elseif kind in ("mean_ci", "indiv_ci", "pred_var")
                q = fit.df_error > 0 ? QFStats.Distributions.quantile(QFStats.Distributions.TDist(fit.df_error), 1 - (1 - fit.level) / 2) : NaN
                lo_v = Vector{Union{Missing,Float64}}(missing, nr)
                hi_v = Vector{Union{Missing,Float64}}(missing, nr)
                pv_v = Vector{Union{Missing,Float64}}(missing, nr)
                for (k, ri) in enumerate(fit.rows)
                    h_i = fit.leverage[k]
                    var_mean = isfinite(fit.ms_error) ? fit.ms_error * max(h_i, 0.0) : NaN
                    var_ind = isfinite(fit.ms_error) ? fit.ms_error * (1.0 + max(h_i, 0.0)) : NaN
                    isfinite(var_mean) && (pv_v[ri] = var_mean)
                    if isfinite(q)
                        se_use = kind == "mean_ci" ? sqrt(max(var_mean, 0.0)) : sqrt(max(var_ind, 0.0))
                        lo_v[ri] = fit.fitted[k] - q * se_use
                        hi_v[ri] = fit.fitted[k] + q * se_use
                    end
                end
                if kind == "pred_var"
                    cname = unique_col("Pred Var $(rname)")
                    add_column!(table, Column(cname, pv_v; data_type = :Numeric, modeling_type = :Continuous))
                    push!(created, cname)
                else
                    tag = kind == "mean_ci" ? "Mean" : "Indiv"
                    c1 = unique_col("Lower 95% $(tag) $(rname)")
                    c2 = unique_col("Upper 95% $(tag) $(rname)")
                    add_column!(table, Column(c1, lo_v; data_type = :Numeric, modeling_type = :Continuous))
                    add_column!(table, Column(c2, hi_v; data_type = :Numeric, modeling_type = :Continuous))
                    push!(created, c1, c2)
                end
            else
                throw(ArgumentError("Unsupported Save Columns kind '$kind'."))
            end
        end
        kind == "prediction_formula" && refresh_formulas!(table)
        return Dict{String,Any}("saved_columns" => created, "count" => length(created))
    end

    if operation == "fit_model_edit_effects"
        previous = LAST_REPORT[]
        previous !== nothing && previous.platform === :FitModel &&
            get(previous.input, :personality, nothing) === :standard_least_squares ||
            throw(ArgumentError("The current report is not a Standard Least Squares fit."))
        resp = String(strip(_desktop_string(request, "response"; default = "", empty = true)))
        raw_effs = get(request, "effects", nothing)
        raw_effs isa AbstractVector && !isempty(raw_effs) ||
            throw(ArgumentError("Model needs at least one effect."))
        if isempty(resp)
            setup = _desktop_fit_report_setup(Dict("response" => String(first(previous.input[:Y]))))
            setup["y"] = String.(previous.input[:Y])
            setup["effects"] = [String.(e) for e in raw_effs]
            setup["effect_attributes"] = [String[] for _ in raw_effs]
            setup["table_generation"] = generation
            setup["save_setup"] = false
            return _desktop_fit_model(setup, "fit_model_run")
        else
            setup = _desktop_fit_report_setup(Dict("response" => resp))
            setup["effects"] = [String.(e) for e in raw_effs]
            setup["effect_attributes"] = [String[] for _ in raw_effs]
            setup["table_generation"] = generation
            setup["save_setup"] = false
            res = _desktop_fit_model(setup, "fit_model_run")
            if length(previous.input[:Y]) > 1
                LAST_REPORT[] = _desktop_merge_fit_response(previous, LAST_REPORT[], resp)
            end
            return res
        end
    end

    if operation == "fit_model_delete"
        previous = LAST_REPORT[]
        resp = String(strip(_desktop_string(request, "response"; default = "", empty = true)))
        if isempty(resp) && previous !== nothing && length(get(previous.input, :Y, Symbol[])) > 1
            setup = _desktop_fit_report_setup(Dict("response" => String(first(previous.input[:Y]))))
            indices = get(request, "effect_indices", nothing)
            indices isa AbstractVector && !isempty(indices) && all(i -> i isa Integer && !(i isa Bool) &&
                1 <= i <= length(setup["effects"]), indices) || throw(ArgumentError("Choose existing effects in the current report."))
            setup["y"] = String.(previous.input[:Y])
            setup["effect_attributes"] = [a for (i, a) in enumerate(setup["effect_attributes"]) if !(i in indices)]
            setup["effects"] = [e for (i, e) in enumerate(setup["effects"]) if !(i in indices)]
            isempty(setup["effects"]) && throw(ArgumentError("Keep at least one model effect."))
            setup["table_generation"] = generation
            setup["save_setup"] = false
            return _desktop_fit_model(setup, "fit_model_run")
        end
        setup = _desktop_fit_report_setup(request)
        indices = get(request,"effect_indices",nothing)
        indices isa AbstractVector && !isempty(indices) && all(i->i isa Integer && !(i isa Bool) &&
            1<=i<=length(setup["effects"]),indices) || throw(ArgumentError("Choose existing effects in the current report."))
        setup["effect_attributes"] = [a for (i,a) in enumerate(setup["effect_attributes"]) if !(i in indices)]
        setup["effects"] = [e for (i,e) in enumerate(setup["effects"]) if !(i in indices)]
        isempty(setup["effects"]) && throw(ArgumentError("Keep at least one model effect."))
        setup["table_generation"] = generation
        setup["save_setup"] = false
        result = _desktop_fit_model(setup,"fit_model_run")
        if length(previous.input[:Y])>1 && !haskey(setup, "random_effect")
            LAST_REPORT[] = _desktop_merge_fit_response(previous,LAST_REPORT[],only(setup["y"]))
        end
        return result
    end
    if operation == "fit_model_source"
        recall = _DESKTOP_FIT_MODEL_RECALL[]
        recalled = recall !== nothing && recall[1] === table ? recall[2] : nothing
        if recalled !== nothing
            needed = vcat(recalled["y"], recalled["by"], get(recalled, "freq", String[]),
                          reduce(vcat, recalled["effects"]; init = String[]))
            censor_name = get(recalled, "censor", "")
            isempty(censor_name) || push!(needed, censor_name)
            haskey(recalled, "random_effect") && push!(needed, recalled["random_effect"])
            all(name -> has_column(table, name), needed) || (recalled = nothing)
        end
        return Dict("table_generation"=>generation,
            "columns"=>[Dict("name"=>c.name, "continuous"=>c.data_type === :Numeric && c.modeling_type === :Continuous,
                "numeric"=>c.data_type === :Numeric,
                "formula"=>has_property(c,Formula), "mixture"=>QFStats._mixture_column(table, c.name))
                for c in table.columns if !get(get(get(table.metadata,"desktop_columns",Dict()),c.name,Dict()),"excluded",false)],
            "locked"=>get(table.metadata,"locked",false),
            "recall_setup"=>recalled,
            "saved_setup"=>get(request,"from_report",false) === true ? _desktop_fit_report_setup(request) :
                get(table.metadata,"desktop_fit_model",nothing))
    end
    personality_str = lowercase(strip(_desktop_string(request, "personality"; default = "standard_least_squares")))
    haskey(_DESKTOP_FIT_PERSONALITIES, personality_str) ||
        throw(ArgumentError("Unsupported Fit Model personality '$personality_str'."))
    personality = _DESKTOP_FIT_PERSONALITIES[personality_str]
    random_effect = strip(_desktop_string(request, "random_effect"; default = "", empty = true))
    ys = _desktop_names(request,"y")
    isempty(ys) && throw(ArgumentError("Choose at least one response column."))
    by = _desktop_names(request,"by";default=String[])
    freq = _desktop_names(request,"freq";default=String[])
    if !isempty(random_effect)
        personality === :standard_least_squares && isempty(by) && isempty(freq) ||
            throw(ArgumentError("Use Standard Least Squares without By or Freq for a random intercept."))
        column(table, random_effect)
        random_effect in ys && throw(ArgumentError("The random effect cannot also be a response."))
    end
    length(freq) <= 1 || throw(ArgumentError("Fit Model accepts at most one Freq column."))
    censor = strip(_desktop_string(request,"censor";default="",empty=true))
    foreach(name->column(table,name),vcat(ys,by,freq))
    isempty(censor) || column(table,censor)
    if personality in (:standard_least_squares, :manova)
        all(name->column(table,name).data_type === :Numeric && column(table,name).modeling_type === :Continuous,ys) ||
            throw(ArgumentError("$(QFPlatforms._PERSONALITIES[personality]) requires continuous numeric responses."))
        personality === :manova && length(ys) < 2 &&
            throw(ArgumentError("Manova requires at least two continuous response columns."))
        isempty(freq) || throw(ArgumentError("$(QFPlatforms._PERSONALITIES[personality]) does not accept a Freq column."))
    else
        length(ys) == 1 || throw(ArgumentError("$(QFPlatforms._PERSONALITIES[personality]) accepts exactly one response column."))
        ycol = column(table, first(ys))
        if personality in (:parametric_survival, :proportional_hazard, :stepwise)
            ycol.data_type === :Numeric && ycol.modeling_type === :Continuous ||
                throw(ArgumentError("$(QFPlatforms._PERSONALITIES[personality]) requires a continuous numeric response."))
        elseif personality === :generalized_linear_model
            ycol.data_type === :Numeric ||
                throw(ArgumentError("Generalized Linear Model requires a numeric response."))
        end
    end
    isempty(freq) || column(table, first(freq)).data_type === :Numeric ||
        throw(ArgumentError("Freq requires a numeric column."))
    raw = get(request,"effects",nothing)
    raw isa AbstractVector && 1 <= length(raw) <= 256 || throw(ArgumentError("Choose 1–256 model effects."))
    order = Dict(c.name=>i for (i,c) in enumerate(table.columns))
    effects = Vector{String}[]
    attributes = Vector{String}[]
    rawattrs = get(request,"effect_attributes",[String[] for _ in raw])
    rawattrs isa AbstractVector && length(rawattrs)==length(raw) || throw(ArgumentError("Effect attributes must match effects."))
    for (index,effect) in enumerate(raw)
        effect isa AbstractVector && 1 <= length(effect) <= 10 && all(x->x isa AbstractString,effect) ||
            throw(ArgumentError("Each effect must contain one to ten column names."))
        terms = String.(effect)
        foreach(name->column(table,name),terms)
        any(name->name in ys,terms) && throw(ArgumentError("A response cannot also be a model effect."))
        for name in unique(terms)
            if count(==(name),terms)>1
                c = column(table,name)
                c.data_type === :Numeric && c.modeling_type === :Continuous ||
                    throw(ArgumentError("Polynomial terms require continuous numeric columns."))
            end
        end
        sort!(terms;by=name->order[name])
        attrs = rawattrs[index]
        attrs isa AbstractVector && all(attr -> attr == "rs" || (!isempty(random_effect) && attr == "mixture"), attrs) ||
            throw(ArgumentError("Unsupported effect attributes for this model."))
        random_effect in terms && throw(ArgumentError("The random grouping variable cannot also be a fixed effect."))
        if !(terms in effects)
            push!(effects,terms); push!(attributes,String.(unique(attrs)))
        end
    end
    any(name->name in by,ys) && throw(ArgumentError("A response cannot also be a By column."))
    any(name->name in by,Iterators.flatten(effects)) &&
        throw(ArgumentError("A By column cannot also be a model effect."))
    center = _desktop_boolean(request,"center_polynomials";default=true)
    press = _desktop_boolean(request,"press";default=true)
    intervals = _desktop_boolean(request,"confidence_intervals";default=true)
    level = _doe_number(request,"level";default=.95)
    isfinite(level) && 0 < level < 1 || throw(ArgumentError("Confidence level must be between zero and one."))
    save_setup = operation == "fit_model_save" || _desktop_boolean(request,"save_setup";default=true)
    save_setup && get(table.metadata,"locked",false) &&
        throw(ArgumentError("The data table is locked. Turn off Save Setup to analyze it."))
    # Always quote column names, including names containing *, [, commas or quotes.
    strings = [join([":" * script_string(name) * "n" for name in terms]," * ") *
        ("rs" in attributes[i] ? " & RS" : "mixture" in attributes[i] ? " & Mixture" : "") for (i,terms) in enumerate(effects)]
    language = _desktop_string(request,"language";default="en")
    language in ("en","zh-CN") || throw(ArgumentError("Unsupported report language."))
    options = Dict{Symbol,Any}(:center_polynomials=>center,:confidence_intervals=>intervals,:language=>language)
    setup = Dict{String,Any}("y"=>ys,"by"=>by,"effects"=>effects,"center_polynomials"=>center,
        "press"=>press,"confidence_intervals"=>intervals,"level"=>level,"effect_attributes"=>attributes)
    if personality === :standard_least_squares
        if !isempty(random_effect)
            setup["random_effect"] = String(random_effect)
            options[:random_effect] = Symbol(random_effect)
            for (key, default) in (("no_intercept", false), ("unbounded", true))
                setup[key] = options[Symbol(key)] = _desktop_boolean(request, key; default)
            end
        end
        options[:press] = press
        emphasis = lowercase(strip(_desktop_string(request, "emphasis"; default = "effect_leverage")))
        emphasis in ("effect_leverage", "effect_screening", "minimal_report") ||
            throw(ArgumentError("Emphasis must be effect_leverage, effect_screening, or minimal_report."))
        options[:emphasis] = Symbol(emphasis)
        setup["emphasis"] = emphasis
        extra = _desktop_fit_report_options(get(request,"report_options",nothing))
        foreach(k->options[Symbol(k)] = true,keys(extra))
        isempty(extra) || (setup["report_options"] = extra)
    else
        setup["personality"] = personality_str
        isempty(freq) || (setup["freq"] = freq)
        lr_tests = _desktop_boolean(request,"likelihood_ratio_tests";default=true)
        wald_tests = _desktop_boolean(request,"wald_tests";default=false)
        options[:likelihood_ratio_tests] = lr_tests
        options[:wald_tests] = wald_tests
        setup["likelihood_ratio_tests"] = lr_tests
        setup["wald_tests"] = wald_tests
        if personality in (:parametric_survival, :proportional_hazard)
            if !isempty(censor)
                options[:censor] = Symbol(censor)
                setup["censor"] = censor
            end
            raw_cc = get(request, "censor_code", 1)
            if raw_cc isa AbstractString
                s = strip(raw_cc)
                if !isempty(s)
                    parsed = tryparse(Int, s)
                    censor_code = parsed !== nothing ? parsed : (tryparse(Float64, s) !== nothing ? parse(Float64, s) : s)
                else
                    censor_code = 1
                end
            else
                censor_code = raw_cc
            end
            options[:censor_code] = censor_code
            setup["censor_code"] = censor_code
            if personality === :parametric_survival
                dist = lowercase(strip(_desktop_string(request,"distribution";default="weibull")))
                dist in _DESKTOP_SURVIVAL_DISTS || throw(ArgumentError("Unknown survival distribution '$dist'."))
                options[:distribution] = Symbol(dist)
                setup["distribution"] = dist
            else
                ties = lowercase(strip(_desktop_string(request,"ties";default="breslow")))
                ties in ("breslow", "efron") || throw(ArgumentError("Ties method must be 'breslow' or 'efron'."))
                options[:ties] = Symbol(ties)
                setup["ties"] = ties
                rr = _desktop_boolean(request,"risk_ratios";default=true)
                bs = _desktop_boolean(request,"baseline_survival";default=false)
                options[:risk_ratios] = rr
                options[:baseline_survival] = bs
                setup["risk_ratios"] = rr
                setup["baseline_survival"] = bs
            end
        elseif personality in (:nominal_logistic, :ordinal_logistic)
            or_flag = _desktop_boolean(request,"odds_ratios";default=true)
            options[:odds_ratios] = or_flag
            setup["odds_ratios"] = or_flag
        elseif personality === :stepwise
            dir = lowercase(strip(_desktop_string(request, "direction"; default = "forward")))
            dir in ("forward", "backward", "mixed", "pruned_forward") ||
                throw(ArgumentError("Stepwise direction must be forward, backward, mixed or pruned_forward."))
            crit = lowercase(strip(_desktop_string(request, "criterion"; default = "pvalue")))
            crit in ("pvalue", "aicc", "bic") ||
                throw(ArgumentError("Stepwise criterion must be pvalue, aicc or bic."))
            raw_rule = get(request, "rule", nothing)
            raw_her = get(request, "heredity", nothing)
            rule = if raw_rule !== nothing && !isempty(strip(string(raw_rule)))
                lowercase(strip(string(raw_rule)))
            elseif raw_her !== nothing && lowercase(strip(string(raw_her))) == "strong"
                "combine"
            else
                "no_rules"
            end
            rule in ("combine", "restrict", "no_rules", "whole_effects") ||
                throw(ArgumentError("Stepwise rule must be combine, restrict, no_rules or whole_effects."))
            pe = _doe_number(request, "p_enter"; default = 0.25)
            pl = _doe_number(request, "p_leave"; default = 0.10)
            options[:direction] = Symbol(dir); options[:criterion] = Symbol(crit)
            options[:rule] = Symbol(rule)
            options[:p_enter] = pe; options[:p_leave] = pl
            setup["direction"] = dir; setup["criterion"] = crit
            setup["rule"] = rule
            setup["p_enter"] = pe; setup["p_leave"] = pl
        elseif personality === :generalized_linear_model
            gdist = lowercase(strip(_desktop_string(request,"glm_distribution";default="normal")))
            gdist in _DESKTOP_GLM_DISTS || throw(ArgumentError("Unknown GLM distribution '$gdist'."))
            lnk = lowercase(strip(_desktop_string(request,"link";default="auto")))
            lnk in _DESKTOP_GLM_LINKS || throw(ArgumentError("Unknown GLM link '$lnk'."))
            od = _desktop_boolean(request,"overdispersion";default=false)
            options[:glm_distribution] = Symbol(gdist)
            options[:link] = Symbol(lnk)
            options[:overdispersion] = od
            setup["glm_distribution"] = gdist
            setup["link"] = lnk
            setup["overdispersion"] = od
        end
    end
    # Save a model specification without fitting; a failed fit never publishes a setup.
    report = operation == "fit_model_save" ? nothing : run_platform(:FitModel,table,
        RoleSpec(y=Symbol.(ys),by=Symbol.(by),freq=Symbol.(freq)); effects=strings,
        personality=personality,level,options)
    script = _desktop_fit_model_script(setup)
    index = findfirst(s->s.name=="Model",table.table_scripts)
    changed = save_setup && (get(table.metadata,"desktop_fit_model",nothing) != setup ||
        index === nothing || table.table_scripts[index].source != script)
    if changed
        table.metadata["desktop_fit_model"] = setup
        model = TableScript("Model",script)
        index === nothing ? push!(table.table_scripts,model) : (table.table_scripts[index]=model)
    end
    if report !== nothing
        # Keep replay options identical to the interactive report.
        report = AnalysisReport(report.platform,report.input,report.root;script=personality === :standard_least_squares ? [script] : report.script)
        _record_report!(SESSION[],report)
        _DESKTOP_FIT_MODEL_RECALL[] = (table,deepcopy(setup))
    end
    return Dict("table_generation"=>generation,"setup_saved"=>changed,"changed"=>changed,"effects"=>effects)
end

# ---------------------------------------------------------------------------
# Standalone Formula Profiler scripts: Profiler(Y(:Pred Formula ...), ...)
# ---------------------------------------------------------------------------

function _fp_ast_num(x)
    x isa Real && return Float64(x)
    if x isa Expr && x.head === :call && length(x.args) == 2 && x.args[1] === :minus
        v = _fp_ast_num(x.args[2])
        return v === nothing ? nothing : -v
    end
    return nothing
end

function _fp_ast_flag(call)
    call isa Expr && call.head === :call || return true
    length(call.args) < 2 && return true
    v = _fp_ast_num(call.args[2])
    return v === nothing ? true : v != 0.0
end

function _fp_collect_cols!(out::Vector{String}, seen::Set{String}, e)
    e isa Expr || return
    if e.head === :col && !isempty(e.args)
        name = String(e.args[1])
        if !(name in seen)
            push!(seen, name)
            push!(out, name)
        end
        return
    end
    for a in e.args
        _fp_collect_cols!(out, seen, a)
    end
end

function _fp_formula_text(table::DataTable, colname::AbstractString)
    has_column(table, colname) || return nothing
    col = column(table, colname)
    prop = get_property(col, Formula)
    prop !== nothing && return string(prop.expr)
    return _desktop_imported_formula_text(table, colname)
end

function _desktop_formula_profiler_from_script(table::Union{Nothing,DataTable}, source::AbstractString)
    table === nothing && return nothing
    s = strip(source)
    startswith(lowercase(s), "profiler(") || return nothing
    expr = try
        QFScript.parse_script(s)
    catch
        return nothing
    end
    stmt = (expr isa Expr && expr.head === :block && !isempty(expr.args)) ? expr.args[1] : expr
    stmt isa Expr && stmt.head === :call && !isempty(stmt.args) && stmt.args[1] === :profiler || return nothing

    ys = String[]
    limits = Dict{String,NamedTuple{(:goal, :lower, :middle, :upper, :importance, :low_d, :mid_d, :high_d),
                                    Tuple{Symbol,Float64,Float64,Float64,Float64,Float64,Float64,Float64}}}()
    factor_order = String[]
    settings = Dict{Symbol,Any}()
    factor_ranges = Dict{Symbol,Tuple{Float64,Float64}}()
    factor_show = Dict{Symbol,Bool}()
    factor_lock = Dict{Symbol,Bool}()
    term_value_seen = Set{String}()
    show_importance = false
    show_optimization = false
    use_se_formula = true

    function parse_limits_list(yname::String, lst)
        items = (lst isa Expr && lst.head === :list) ? lst.args : Any[lst]
        lo = NaN; mid = NaN; hi = NaN
        ld = NaN; md = NaN; hd = NaN
        goal = :maximize; imp = 1.0
        for it in items
            it isa Expr && it.head === :call && !isempty(it.args) || continue
            h = it.args[1]
            if h === :lower && length(it.args) >= 2
                v = _fp_ast_num(it.args[2]); v === nothing || (lo = v)
                if length(it.args) >= 3
                    d = _fp_ast_num(it.args[3]); d === nothing || (ld = clamp(d, 0.0, 1.0))
                end
            elseif h === :middle && length(it.args) >= 2
                v = _fp_ast_num(it.args[2]); v === nothing || (mid = v)
                if length(it.args) >= 3
                    d = _fp_ast_num(it.args[3]); d === nothing || (md = clamp(d, 0.0, 1.0))
                end
            elseif h === :upper && length(it.args) >= 2
                v = _fp_ast_num(it.args[2]); v === nothing || (hi = v)
                if length(it.args) >= 3
                    d = _fp_ast_num(it.args[3]); d === nothing || (hd = clamp(d, 0.0, 1.0))
                end
            elseif h === :goal && length(it.args) >= 2
                gs = replace(lowercase(strip(string(it.args[2]))), " " => "_")
                goal = gs == "minimize" ? :minimize : gs == "match_target" ? :match_target : gs == "none" ? :none : :maximize
            elseif h === :importance && length(it.args) >= 2
                v = _fp_ast_num(it.args[2]); v === nothing || (imp = max(0.0, v))
            end
        end
        if isfinite(lo) && isfinite(hi)
            lo < hi || (hi = lo + 1.0)
            isfinite(mid) || (mid = (lo + hi) / 2)
            def1, def2, def3 = QFStats._default_desirability_points(goal)
            limits[yname] = (goal = goal, lower = lo, middle = clamp(mid, lo, hi), upper = hi,
                             importance = imp,
                             low_d = isfinite(ld) ? ld : def1,
                             mid_d = isfinite(md) ? md : def2,
                             high_d = isfinite(hd) ? hd : def3)
        end
    end

    function walk_opts(args)
        for a in args
            a isa Expr || continue
            if a.head === :call && !isempty(a.args)
                h = a.args[1]
                if h === :y
                    for y in a.args[2:end]
                        y isa Expr && y.head === :col && push!(ys, String(y.args[1]))
                    end
                elseif h === :profiler
                    walk_opts(a.args[2:end])
                elseif h === :independentuniforminputs
                    show_importance = _fp_ast_flag(a)
                elseif h === :optimizationcontrolpanel
                    show_optimization = _fp_ast_flag(a)
                elseif h === :useseformula
                    use_se_formula = _fp_ast_flag(a)
                elseif h === :reorderxvariables
                    for x in a.args[2:end]
                        x isa Expr && x.head === :col && push!(factor_order, String(x.args[1]))
                    end
                elseif h === :termvalue
                    for tv in a.args[2:end]
                        tv isa Expr && tv.head === :apply && length(tv.args) >= 2 || continue
                        col = tv.args[1]
                        col isa Expr && col.head === :col || continue
                        cname = String(col.args[1])
                        fname = Symbol(cname)
                        push!(term_value_seen, cname)
                        v = _fp_ast_num(tv.args[2])
                        if v !== nothing
                            settings[fname] = v
                        elseif tv.args[2] isa AbstractString
                            settings[fname] = String(tv.args[2])
                        end
                        rlo = NaN; rhi = NaN
                        for opt in tv.args[3:end]
                            opt isa Expr && opt.head === :call && length(opt.args) >= 2 || continue
                            if opt.args[1] === :min
                                mv = _fp_ast_num(opt.args[2]); mv === nothing || (rlo = mv)
                            elseif opt.args[1] === :max
                                mv = _fp_ast_num(opt.args[2]); mv === nothing || (rhi = mv)
                            elseif opt.args[1] === :show
                                factor_show[fname] = _fp_ast_flag(opt)
                            elseif opt.args[1] === :lock
                                factor_lock[fname] = _fp_ast_flag(opt)
                            end
                        end
                        if isfinite(rlo) || isfinite(rhi)
                            factor_ranges[fname] = (rlo, rhi)
                        end
                    end
                end
            elseif a.head === :send && length(a.args) == 2
                lhs, rhs = a.args[1], a.args[2]
                if lhs isa Expr && lhs.head === :col && rhs isa Expr && rhs.head === :call &&
                   !isempty(rhs.args) && rhs.args[1] === :responselimits && length(rhs.args) >= 2
                    parse_limits_list(String(lhs.args[1]), rhs.args[2])
                end
            end
        end
    end

    walk_opts(stmt.args[2:end])
    isempty(ys) && return nothing

    formulas = Dict{String,String}()
    asts = Dict{String,Any}()
    used_cols = String[]
    used_seen = Set{String}()
    for y in ys
        ftext = _fp_formula_text(table, y)
        ftext === nothing && return nothing
        ast = try
            QFData.parse_formula(ftext)
        catch
            return nothing
        end
        formulas[y] = ftext
        asts[y] = ast
        _fp_collect_cols!(used_cols, used_seen, ast)
    end
    isempty(used_cols) && return nothing

    # Identify blocking/random categorical factors omitted from explicit Term Value(...) so they
    # evaluate at their population-marginal neutral branch (0 in Match/Design Nom) instead of
    # appearing as an active Profiler column.
    marginal_factors = Set{Symbol}()
    if !isempty(term_value_seen)
        for f in used_cols
            has_column(table, f) || continue
            if !(f in term_value_seen)
                col = column(table, f)
                if !(col.modeling_type === :Continuous && col.data_type === :Numeric)
                    push!(marginal_factors, Symbol(f))
                end
            end
        end
    end

    # Order factors: Reorder X Variables first (keeping only active columns present in table & used),
    # then remaining active used columns in table order.
    ordered_factors = String[]
    for f in factor_order
        if f in used_seen && !(Symbol(f) in marginal_factors) && has_column(table, f) && !(f in ordered_factors)
            push!(ordered_factors, f)
        end
    end
    for f in used_cols
        if !(Symbol(f) in marginal_factors) && has_column(table, f) && !(f in ordered_factors)
            push!(ordered_factors, f)
        end
    end
    isempty(ordered_factors) && return nothing

    return (
        ys = ys,
        formulas = formulas,
        asts = asts,
        factors = ordered_factors,
        marginal_factors = marginal_factors,
        factor_show = factor_show,
        factor_lock = factor_lock,
        use_se_formula = use_se_formula,
        limits = limits,
        settings = settings,
        factor_ranges = factor_ranges,
        show_importance = show_importance,
        show_optimization = show_optimization,
        source = String(source),
    )
end

function _fp_factor_specs(table::DataTable, fnames::Vector{String},
                          script_ranges::Dict{Symbol,Tuple{Float64,Float64}})
    out = NamedTuple{(:name, :continuous, :low, :high, :mean, :levels),
                     Tuple{Symbol,Bool,Float64,Float64,Float64,Vector{String}}}[]
    for fn in fnames
        has_column(table, fn) || continue
        col = column(table, fn)
        sym = Symbol(fn)
        if col.modeling_type === :Continuous && col.data_type === :Numeric
            vals = Float64[Float64(v) for v in col.data if v isa Real && isfinite(v)]
            lo, hi = isempty(vals) ? (-1.0, 1.0) : extrema(vals)
            mean_v = isempty(vals) ? 0.0 : sum(vals) / length(vals)
            if haskey(script_ranges, sym)
                rlo, rhi = script_ranges[sym]
                isfinite(rlo) && (lo = rlo)
                isfinite(rhi) && (hi = rhi)
            end
            lo < hi || (hi = lo + 1.0)
            push!(out, (name = sym, continuous = true, low = lo, high = hi, mean = clamp(mean_v, lo, hi), levels = String[]))
        else
            lvls = String[]
            seen = Set{String}()
            for v in col.data
                ismissing(v) && continue
                sv = string(v)
                if !(sv in seen)
                    push!(seen, sv)
                    push!(lvls, sv)
                end
            end
            isempty(lvls) && push!(lvls, "")
            push!(out, (name = sym, continuous = false, low = 0.0, high = 0.0, mean = 0.0, levels = lvls))
        end
    end
    return out
end

function _fp_default_limit(table::DataTable, yname::String,
                           saved::Dict{String,NamedTuple{(:goal, :lower, :middle, :upper, :importance, :low_d, :mid_d, :high_d),
                                                         Tuple{Symbol,Float64,Float64,Float64,Float64,Float64,Float64,Float64}}})
    haskey(saved, yname) && return saved[yname]
    col = column(table, yname)
    rl = get_property(col, ResponseLimits)
    vals = Float64[Float64(v) for v in col.data if v isa Real && isfinite(v)]
    lo_d, hi_d = isempty(vals) ? (0.0, 1.0) : extrema(vals)
    lo_d < hi_d || (hi_d = lo_d + 1.0)
    if rl !== nothing
        gs = replace(lowercase(strip(rl.goal)), " " => "_")
        g = gs == "minimize" ? :minimize : gs == "match_target" ? :match_target : gs == "none" ? :none : :maximize
        lo = rl.lower === nothing ? lo_d : Float64(rl.lower)
        hi = rl.upper === nothing ? hi_d : Float64(rl.upper)
        lo < hi || (hi = lo + 1.0)
        mid = rl.middle === nothing ? (lo + hi) / 2 : clamp(Float64(rl.middle), lo, hi)
        imp = rl.importance === nothing ? 1.0 : max(0.0, Float64(rl.importance))
        def1, def2, def3 = QFStats._default_desirability_points(g)
        ld = rl.low_d === nothing ? def1 : Float64(rl.low_d)
        md = rl.mid_d === nothing ? def2 : Float64(rl.mid_d)
        hd = rl.high_d === nothing ? def3 : Float64(rl.high_d)
        return (goal = g, lower = lo, middle = mid, upper = hi, importance = imp, low_d = ld, mid_d = md, high_d = hd)
    end
    return (goal = :maximize, lower = lo_d, middle = (lo_d + hi_d) / 2, upper = hi_d, importance = 1.0,
            low_d = 0.0183, mid_d = 0.5, high_d = 0.9819)
end

struct _FormulaEvalCtx
    dt::DataTable
    env::QFData.FormulaEnv
    cols::Dict{Symbol,AbstractVector}
end

function _make_formula_eval_ctx(factors; marginal_factors::AbstractSet{Symbol} = Set{Symbol}())
    cols = Column[]
    cmap = Dict{Symbol,AbstractVector}()
    for f in factors
        if f.continuous
            v = Union{Missing,Float64}[f.mean]
            push!(cols, Column(String(f.name), v; data_type = :Numeric, modeling_type = :Continuous))
            cmap[f.name] = v
        else
            v = Union{Missing,String}[f.levels[1]]
            push!(cols, Column(String(f.name), v; data_type = :Character, modeling_type = :Nominal))
            cmap[f.name] = v
        end
    end
    for mf in marginal_factors
        haskey(cmap, mf) && continue
        v = Union{Missing,String}[missing]
        push!(cols, Column(String(mf), v; data_type = :Character, modeling_type = :Nominal))
        cmap[mf] = v
    end
    dt = DataTable("_fp_eval"; columns = cols)
    env = QFData.FormulaEnv(dt)
    return _FormulaEvalCtx(dt, env, cmap)
end

function _fp_eval_all!(ectx::_FormulaEvalCtx, asts::Vector{Any}, settings::Dict{Symbol,Any}, out::Vector{Float64})
    for (sym, vec) in ectx.cols
        val = get(settings, sym, missing)
        if vec isa Vector{Union{Missing,Float64}}
            vec[1] = val isa Real ? Float64(val) : missing
        else
            vec[1] = val === missing ? missing : string(val)
        end
    end
    ectx.env.row = 1
    empty!(ectx.env.cache)
    @inbounds for i in eachindex(asts)
        v = try
            QFData.evaluate(asts[i], ectx.env)
        catch
            NaN
        end
        out[i] = (v isa Real && isfinite(v)) ? Float64(v) : NaN
    end
    return out
end

function _desktop_formula_profiler_run(table::DataTable, spec)
    factors = _fp_factor_specs(table, spec.factors, spec.factor_ranges)
    f_rows = Vector{Any}[]
    for f in factors
        val = get(spec.settings, f.name, f.continuous ? f.mean : f.levels[1])
        rng = f.continuous ? "$(round(f.low; digits=4)) .. $(round(f.high; digits=4))" : join(f.levels, ", ")
        push!(f_rows, Any[String(f.name), f.continuous ? "Continuous" : "Nominal", rng,
                          val isa Real ? round(Float64(val); digits=4) : string(val)])
    end
    r_rows = Vector{Any}[]
    for y in spec.ys
        lim = _fp_default_limit(table, y, spec.limits)
        push!(r_rows, Any[y, String(lim.goal), round(lim.lower; digits=4), round(lim.middle; digits=4),
                          round(lim.upper; digits=4), round(lim.importance; digits=3)])
    end
    root = OutlineNode("Prediction Profiler", [
        OutlineNode("Formula Responses", [
            TableNode(["Response", "Goal", "Lower", "Middle", "Upper", "Importance"], r_rows),
        ]),
        OutlineNode("Input Factors", [
            TableNode(["Factor", "Type", "Range / Levels", "Initial Setting"], f_rows),
        ]),
    ]; meta = Dict{String,Any}(
        "layout" => "formula_profiler",
        "auto_open_profiler" => true,
        "auto_open_importance" => spec.show_importance,
        "auto_open_optimization" => spec.show_optimization,
    ))
    input = Dict{Symbol,Any}(
        :mode => :formula_profiler,
        :Y => copy(spec.ys),
        :formulas => spec.formulas,
        :asts => spec.asts,
        :factors => spec.factors,
        :marginal_factors => spec.marginal_factors,
        :factor_show => spec.factor_show,
        :factor_lock => spec.factor_lock,
        :use_se_formula => spec.use_se_formula,
        :limits => spec.limits,
        :settings => spec.settings,
        :factor_ranges => spec.factor_ranges,
        :show_importance => spec.show_importance,
        :show_optimization => spec.show_optimization,
    )
    report = AnalysisReport(:Profiler, input, root; script = [spec.source])
    _record_report!(SESSION[], report)
    return "Opened Prediction Profiler for $(length(spec.ys)) formula response(s)."
end

const _DESKTOP_PROFILER_CACHE = Dict{UInt64,Dict{String,Any}}()

# ---------------------------------------------------------------------------
# Fast RPN bytecode compiler/evaluator for numeric & Match prediction formulas
# ---------------------------------------------------------------------------

const _FP_OP_CONST     = UInt8(1)
const _FP_OP_VAR       = UInt8(2)
const _FP_OP_ADD       = UInt8(3)
const _FP_OP_SUB       = UInt8(4)
const _FP_OP_MUL       = UInt8(5)
const _FP_OP_DIV       = UInt8(6)
const _FP_OP_POW       = UInt8(7)
const _FP_OP_NEG       = UInt8(8)
const _FP_OP_EXP       = UInt8(9)
const _FP_OP_LOG       = UInt8(10)
const _FP_OP_LOG10     = UInt8(11)
const _FP_OP_SQRT      = UInt8(12)
const _FP_OP_ABS       = UInt8(13)
const _FP_OP_SIN       = UInt8(14)
const _FP_OP_COS       = UInt8(15)
const _FP_OP_TAN       = UInt8(16)
const _FP_OP_MATCH_LUT = UInt8(17)

struct _CompiledFormula
    ops::Vector{UInt8}
    args::Vector{Int32}
    consts::Vector{Float64}
    lut_cols::Vector{Int32}
    luts::Vector{Vector{Float64}}
    lut_defs::Vector{Float64}
    max_stack::Int
end

struct _CompiledFormulaSet
    fnames::Vector{Symbol}
    continuous::Vector{Bool}
    level_maps::Vector{Dict{String,Int}}
    formulas::Vector{_CompiledFormula}
    stack::Vector{Float64}
    x::Vector{Float64}
end

function _fp_const_num(e)
    e === missing && return NaN
    v = _fp_ast_num(e)
    v !== nothing && return v
    if e isa Symbol
        e === :pi && return Float64(pi)
        e === :e && return Float64(MathConstants.e)
    end
    return nothing
end

function _fp_compile_emit!(ops::Vector{UInt8}, args::Vector{Int32}, consts::Vector{Float64},
                           lut_cols::Vector{Int32}, luts::Vector{Vector{Float64}}, lut_defs::Vector{Float64},
                           col_map::Dict{String,Int}, factors, e,
                           marginal_factors::AbstractSet{Symbol} = Set{Symbol}())::Bool
    if e === missing
        push!(consts, NaN)
        push!(ops, _FP_OP_CONST); push!(args, Int32(length(consts)))
        return true
    elseif e isa Real
        push!(consts, Float64(e))
        push!(ops, _FP_OP_CONST); push!(args, Int32(length(consts)))
        return true
    elseif e isa Symbol
        if e === :pi
            push!(consts, Float64(pi))
            push!(ops, _FP_OP_CONST); push!(args, Int32(length(consts)))
            return true
        elseif e === :e
            push!(consts, Float64(MathConstants.e))
            push!(ops, _FP_OP_CONST); push!(args, Int32(length(consts)))
            return true
        end
        return false
    elseif !(e isa Expr)
        return false
    end
    h = e.head
    if h === :col && length(e.args) == 1
        idx = get(col_map, String(e.args[1]), 0)
        idx == 0 && return false
        factors[idx].continuous || return false
        push!(ops, _FP_OP_VAR); push!(args, Int32(idx))
        return true
    elseif h === :block && length(e.args) == 1
        return _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, e.args[1], marginal_factors)
    elseif h === :call && !isempty(e.args)
        fn = e.args[1]
        cargs = @view e.args[2:end]
        na = length(cargs)
        if fn === :add && na >= 2
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            for k in 2:na
                _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[k], marginal_factors) || return false
                push!(ops, _FP_OP_ADD); push!(args, Int32(0))
            end
            return true
        elseif fn === :subtract && na == 2
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[2], marginal_factors) || return false
            push!(ops, _FP_OP_SUB); push!(args, Int32(0))
            return true
        elseif fn === :multiply && na >= 2
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            for k in 2:na
                _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[k], marginal_factors) || return false
                push!(ops, _FP_OP_MUL); push!(args, Int32(0))
            end
            return true
        elseif fn === :divide && na == 2
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[2], marginal_factors) || return false
            push!(ops, _FP_OP_DIV); push!(args, Int32(0))
            return true
        elseif fn === :power && na == 2
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[2], marginal_factors) || return false
            push!(ops, _FP_OP_POW); push!(args, Int32(0))
            return true
        elseif na == 1
            op = fn === :minus ? _FP_OP_NEG :
                 fn === :exp ? _FP_OP_EXP :
                 fn === :log ? _FP_OP_LOG :
                 fn === :log10 ? _FP_OP_LOG10 :
                 fn === :sqrt ? _FP_OP_SQRT :
                 fn === :abs ? _FP_OP_ABS :
                 fn === :sin ? _FP_OP_SIN :
                 fn === :cos ? _FP_OP_COS :
                 fn === :tan ? _FP_OP_TAN : UInt8(0)
            op == UInt8(0) && return false
            _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, cargs[1], marginal_factors) || return false
            push!(ops, op); push!(args, Int32(0))
            return true
        elseif (fn === :match || fn === :matchmz) && na >= 3
            key_expr = cargs[1]
            (key_expr isa Expr && key_expr.head === :col && length(key_expr.args) == 1) || return false
            kname = String(key_expr.args[1])
            has_default = iseven(na)
            def_val = if has_default
                dv = _fp_const_num(cargs[na])
                dv === nothing && return false
                dv
            else
                NaN
            end
            idx = get(col_map, kname, 0)
            if idx == 0
                # Marginalized blocking/random factor: evaluate at neutral/default branch (0)
                if Symbol(kname) in marginal_factors
                    push!(consts, isfinite(def_val) ? def_val : 0.0)
                    push!(ops, _FP_OP_CONST); push!(args, Int32(length(consts)))
                    return true
                end
                return false
            end
            fac = factors[idx]
            fac.continuous && return false
            lut = fill(def_val, length(fac.levels))
            matched = falses(length(fac.levels))
            pair_end = has_default ? (na - 1) : na
            i = 2
            while i + 1 <= pair_end
                kv = cargs[i]
                kstr = kv isa AbstractString ? String(kv) :
                       kv isa Real ? string(kv) : return false
                vv = _fp_const_num(cargs[i + 1])
                vv === nothing && return false
                for (li, lv) in enumerate(fac.levels)
                    if !matched[li] && lv == kstr
                        lut[li] = vv
                        matched[li] = true
                    end
                end
                i += 2
            end
            push!(lut_cols, Int32(idx))
            push!(luts, lut)
            push!(lut_defs, def_val)
            push!(ops, _FP_OP_MATCH_LUT); push!(args, Int32(length(luts)))
            return true
        end
    end
    return false
end

function _compile_formula(ast, col_map::Dict{String,Int}, factors;
                          marginal_factors::AbstractSet{Symbol} = Set{Symbol}())::Union{Nothing,_CompiledFormula}
    ops = UInt8[]
    args = Int32[]
    consts = Float64[]
    lut_cols = Int32[]
    luts = Vector{Float64}[]
    lut_defs = Float64[]
    ok = _fp_compile_emit!(ops, args, consts, lut_cols, luts, lut_defs, col_map, factors, ast, marginal_factors)
    ok || return nothing
    # Compute exact stack high-water mark so evaluation never resizes
    sp = 0
    max_sp = 0
    for op in ops
        if op == _FP_OP_CONST || op == _FP_OP_VAR || op == _FP_OP_MATCH_LUT
            sp += 1
        elseif op <= _FP_OP_POW
            sp -= 1
        end
        sp < 1 && return nothing
        sp > max_sp && (max_sp = sp)
    end
    sp == 1 || return nothing
    return _CompiledFormula(ops, args, consts, lut_cols, luts, lut_defs, max_sp)
end

function _try_compile_formula_set(factors, asts::Vector{Any};
                                  marginal_factors::AbstractSet{Symbol} = Set{Symbol}())::Union{Nothing,_CompiledFormulaSet}
    d = length(factors)
    fnames = Vector{Symbol}(undef, d)
    continuous = Vector{Bool}(undef, d)
    level_maps = Vector{Dict{String,Int}}(undef, d)
    col_map = Dict{String,Int}()
    for (j, f) in enumerate(factors)
        fnames[j] = f.name
        continuous[j] = f.continuous
        col_map[String(f.name)] = j
        lm = Dict{String,Int}()
        if !f.continuous
            for (li, lv) in enumerate(f.levels)
                lm[lv] = li
            end
        end
        level_maps[j] = lm
    end
    formulas = Vector{_CompiledFormula}(undef, length(asts))
    max_sp = 1
    for (i, ast) in enumerate(asts)
        cf = _compile_formula(ast, col_map, factors; marginal_factors = marginal_factors)
        cf === nothing && return nothing
        formulas[i] = cf
        cf.max_stack > max_sp && (max_sp = cf.max_stack)
    end
    return _CompiledFormulaSet(fnames, continuous, level_maps, formulas, Vector{Float64}(undef, max_sp), Vector{Float64}(undef, d))
end

struct _CompiledSEFormula
    t_crit::Float64
    cov_scaled::Matrix{Float64}
    terms::Vector{_CompiledFormula}
    xbuf::Vector{Float64}
    stack::Vector{Float64}
end

function _fp_const_compiled(val::Float64)
    return _CompiledFormula(UInt8[_FP_OP_CONST], Int32[1], Float64[val], Int32[], Vector{Float64}[], Float64[], 1)
end

function _fp_split_top_commas(s::AbstractString)
    parts = String[]
    depth = 0
    in_str = false
    buf = IOBuffer()
    for ch in s
        if ch == '"'
            in_str = !in_str
            write(buf, ch)
        elseif !in_str
            if ch == '(' || ch == '[' || ch == '{'
                depth += 1
                write(buf, ch)
            elseif ch == ')' || ch == ']' || ch == '}'
                depth -= 1
                write(buf, ch)
            elseif ch == ',' && depth == 0
                t = strip(String(take!(buf)))
                isempty(t) || push!(parts, t)
            else
                write(buf, ch)
            end
        else
            write(buf, ch)
        end
    end
    t = strip(String(take!(buf)))
    isempty(t) || push!(parts, t)
    return parts
end

function _fp_find_mean_ci_formula(table::DataTable, yname::AbstractString)
    norm_key(s) = replace(lowercase(strip(String(s))), r"\s+" => "")
    s_raw = strip(String(yname))
    sfx = replace(s_raw, r"^Pred\s+Formula\s+"i => "")
    target_lo = norm_key("Lower 95% Mean " * sfx)
    target_hi = norm_key("Upper 95% Mean " * sfx)
    for col in table.columns
        nk = norm_key(col.name)
        if nk == target_lo || nk == target_hi
            prop = get_property(col, Formula)
            prop !== nothing && return string(prop.expr)
        end
    end
    imap = _desktop_imported_formula_map(table)
    for (k, v) in imap
        nk = norm_key(k)
        if nk == target_lo || nk == target_hi
            return v
        end
    end
    return nothing
end

function _fp_compile_se_formula(table::DataTable, yname::AbstractString,
                                col_map::Dict{String,Int}, factors,
                                marginal_factors::AbstractSet{Symbol})::Union{Nothing,_CompiledSEFormula}
    fstr = _fp_find_mean_ci_formula(table, yname)
    fstr === nothing && return nothing
    m = match(
        r"t\s+Quantile\(\s*1\s*-\s*([0-9.eE+-]+)\s*/\s*2\s*,\s*([0-9]+)\s*\)\)\s*\*\s*Sqrt\(\s*Vec\s+Quadratic\(\s*\[(.*?)\]\s*,\s*Matrix\(\s*\{\{(.*?)\}\}\s*\)\s*\)\s*\*\s*([0-9.eE+-]+)\s*\)"s,
        fstr,
    )
    m === nothing && return nothing
    alpha = tryparse(Float64, m.captures[1])
    df = tryparse(Int, m.captures[2])
    sigma2 = tryparse(Float64, m.captures[5])
    (alpha === nothing || df === nothing || df < 1 || sigma2 === nothing || !(sigma2 >= 0.0)) && return nothing
    t_crit = QFStats.Distributions.quantile(QFStats.Distributions.TDist(df), 1.0 - alpha / 2.0)

    row_strs = split(m.captures[3], ',')
    rows = Vector{Vector{Float64}}()
    for rs in row_strs
        toks = split(strip(rs))
        isempty(toks) && continue
        rv = Float64[]
        for tok in toks
            v = tryparse(Float64, tok)
            v === nothing && return nothing
            push!(rv, v)
        end
        push!(rows, rv)
    end
    p = length(rows)
    p == 0 && return nothing
    all(r -> length(r) == p, rows) || return nothing
    cov_scaled = Matrix{Float64}(undef, p, p)
    @inbounds for i in 1:p, j in 1:p
        cov_scaled[i, j] = rows[i][j] * sigma2
    end

    raw_terms = _fp_split_top_commas(m.captures[4])
    terms = _CompiledFormula[]
    max_sp = 1
    for rt in raw_terms
        if startswith(rt, "Design Nom(")
            dm = match(r"^Design\s+Nom\(\s*:([^,\s]+)\s*,\s*\{(.*)\}\s*\)$"s, rt)
            dm === nothing && return nothing
            cname = strip(dm.captures[1])
            lvls = String[strip(strip(lv), '"') for lv in _fp_split_top_commas(dm.captures[2])]
            nlev = length(lvls)
            nlev >= 2 || continue
            cidx = get(col_map, cname, 0)
            if cidx == 0
                if Symbol(cname) in marginal_factors
                    for _ in 1:(nlev - 1)
                        push!(terms, _fp_const_compiled(0.0))
                    end
                    continue
                end
                return nothing
            end
            fac = factors[cidx]
            fac.continuous && return nothing
            for k in 1:(nlev - 1)
                lut = zeros(Float64, length(fac.levels))
                for (li, flv) in enumerate(fac.levels)
                    if flv == lvls[k]
                        lut[li] = 1.0
                    elseif flv == lvls[nlev]
                        lut[li] = -1.0
                    end
                end
                push!(terms, _CompiledFormula(UInt8[_FP_OP_MATCH_LUT], Int32[1], Float64[], Int32[cidx], Vector{Float64}[lut], Float64[0.0], 1))
            end
        else
            m_hdp = match(r"^H\s+Direct\s+Product\((.*)\)$"s, rt)
            rewritten = if m_hdp !== nothing
                hparts = _fp_split_top_commas(m_hdp.captures[1])
                length(hparts) == 2 ? "((" * hparts[1] * ") * (" * hparts[2] * "))" : rt
            else
                rt
            end
            ast = try
                QFData.parse_formula(rewritten)
            catch
                return nothing
            end
            cf = _compile_formula(ast, col_map, factors; marginal_factors = marginal_factors)
            cf === nothing && return nothing
            push!(terms, cf)
            cf.max_stack > max_sp && (max_sp = cf.max_stack)
        end
    end
    length(terms) == p || return nothing
    return _CompiledSEFormula(t_crit, cov_scaled, terms, Vector{Float64}(undef, p), Vector{Float64}(undef, max_sp))
end

function _fp_compile_se_set(table::DataTable, ys::Vector{String}, factors,
                            marginal_factors::AbstractSet{Symbol})
    col_map = Dict{String,Int}(String(f.name) => j for (j, f) in enumerate(factors))
    return Union{Nothing,_CompiledSEFormula}[
        _fp_compile_se_formula(table, y, col_map, factors, marginal_factors) for y in ys
    ]
end

@inline function _eval_compiled_se(se::_CompiledSEFormula, x::Vector{Float64})::Tuple{Float64,Float64}
    terms = se.terms
    xbuf = se.xbuf
    stack = se.stack
    p = length(terms)
    @inbounds for i in 1:p
        xbuf[i] = _eval_compiled(terms[i], x, stack)
    end
    C = se.cov_scaled
    q = 0.0
    @inbounds for j in 1:p
        xj = xbuf[j]
        xj == 0.0 && continue
        s = 0.0
        for i in 1:p
            s += xbuf[i] * C[i, j]
        end
        q += s * xj
    end
    sv = sqrt(max(q, 0.0))
    return (sv, se.t_crit * sv)
end

@inline function _eval_compiled(cf::_CompiledFormula, x::Vector{Float64}, stack::Vector{Float64})::Float64
    ops = cf.ops
    args = cf.args
    consts = cf.consts
    sp = 0
    @inbounds for k in eachindex(ops)
        op = ops[k]
        if op == _FP_OP_CONST
            sp += 1
            stack[sp] = consts[args[k]]
        elseif op == _FP_OP_VAR
            sp += 1
            stack[sp] = x[args[k]]
        elseif op == _FP_OP_ADD
            b = stack[sp]; sp -= 1
            stack[sp] += b
        elseif op == _FP_OP_SUB
            b = stack[sp]; sp -= 1
            stack[sp] -= b
        elseif op == _FP_OP_MUL
            b = stack[sp]; sp -= 1
            stack[sp] *= b
        elseif op == _FP_OP_DIV
            b = stack[sp]; sp -= 1
            stack[sp] = b == 0.0 ? NaN : stack[sp] / b
        elseif op == _FP_OP_POW
            b = stack[sp]; sp -= 1
            a = stack[sp]
            stack[sp] = (a < 0.0 && !isinteger(b)) ? NaN : a^b
        elseif op == _FP_OP_NEG
            stack[sp] = -stack[sp]
        elseif op == _FP_OP_EXP
            stack[sp] = exp(stack[sp])
        elseif op == _FP_OP_LOG
            a = stack[sp]
            stack[sp] = a > 0.0 ? log(a) : NaN
        elseif op == _FP_OP_LOG10
            a = stack[sp]
            stack[sp] = a > 0.0 ? log10(a) : NaN
        elseif op == _FP_OP_SQRT
            a = stack[sp]
            stack[sp] = a >= 0.0 ? sqrt(a) : NaN
        elseif op == _FP_OP_ABS
            stack[sp] = abs(stack[sp])
        elseif op == _FP_OP_SIN
            stack[sp] = sin(stack[sp])
        elseif op == _FP_OP_COS
            stack[sp] = cos(stack[sp])
        elseif op == _FP_OP_TAN
            stack[sp] = tan(stack[sp])
        elseif op == _FP_OP_MATCH_LUT
            lid = args[k]
            li = unsafe_trunc(Int, x[cf.lut_cols[lid]])
            lut = cf.luts[lid]
            sp += 1
            stack[sp] = (1 <= li <= length(lut)) ? lut[li] : cf.lut_defs[lid]
        end
    end
    @inbounds v = stack[1]
    return isfinite(v) ? v : NaN
end

function _fp_fill_x!(cset::_CompiledFormulaSet, settings::Dict{Symbol,Any})
    x = cset.x
    fnames = cset.fnames
    cont = cset.continuous
    lmaps = cset.level_maps
    @inbounds for j in eachindex(fnames)
        val = get(settings, fnames[j], missing)
        if cont[j]
            x[j] = val isa Real ? Float64(val) : NaN
        else
            x[j] = val === missing ? 0.0 : Float64(get(lmaps[j], string(val), 0))
        end
    end
    return x
end

function _fp_eval_compiled_x!(cset::_CompiledFormulaSet, out::Vector{Float64})
    x = cset.x
    stack = cset.stack
    formulas = cset.formulas
    @inbounds for i in eachindex(formulas)
        out[i] = _eval_compiled(formulas[i], x, stack)
    end
    return out
end

function _fp_eval_compiled!(cset::_CompiledFormulaSet, settings::Dict{Symbol,Any}, out::Vector{Float64})
    _fp_fill_x!(cset, settings)
    return _fp_eval_compiled_x!(cset, out)
end

function _fp_variable_importance_compiled(cset::_CompiledFormulaSet, factors, ys::Vector{String},
                                          N::Int, seed::Int;
                                          n_report_factors::Int = length(factors))
    d = length(factors)
    d_rep = clamp(n_report_factors, 0, d)
    m = length(ys)
    main_mat = zeros(Float64, m, d_rep)
    total_mat = zeros(Float64, m, d_rep)
    M_tot = max(4096, N)
    M_q = 256
    bases = Int[QFStats._halton_base(j) for j in 1:d]
    A = Matrix{Float64}(undef, M_tot, d)
    @inbounds for j in 1:d
        f = factors[j]
        b = bases[j]
        if f.continuous
            lo = f.low
            span = f.high - lo
            for i in 1:M_tot
                A[i, j] = lo + QFStats._halton_u(i, b) * span
            end
        else
            nl = length(f.levels)
            for i in 1:M_tot
                A[i, j] = Float64(clamp(floor(Int, QFStats._halton_u(i, b) * nl) + 1, 1, nl))
            end
        end
    end
    x = cset.x
    stack = cset.stack
    formulas = cset.formulas
    sums_tot = zeros(Float64, m)
    sq_tot = zeros(Float64, m)
    cnt_tot = zeros(Int, m)
    @inbounds for i in 1:M_tot
        for j in 1:d; x[j] = A[i, j]; end
        for r in 1:m
            v = _eval_compiled(formulas[r], x, stack)
            if isfinite(v)
                sums_tot[r] += v
                sq_tot[r] += v * v
                cnt_tot[r] += 1
            end
        end
    end
    vars = Vector{Float64}(undef, m)
    @inbounds for r in 1:m
        if cnt_tot[r] >= 2
            mu = sums_tot[r] / cnt_tot[r]
            vars[r] = max(sq_tot[r] / cnt_tot[r] - mu * mu, 0.0)
        else
            vars[r] = 0.0
        end
    end

    # Exact 8-point Gauss-Legendre (or exact level enumeration) + Halton QMC Sobol indices:
    # Main Effect = Var_{X_j}(E_{X_{-j}}[Y | X_j]) / Var(Y)
    # Total Effect = E_{X_{-j}}[Var_{X_j}(Y | X_{-j})] / Var(Y)
    @inbounds for j in 1:d_rep
        f = factors[j]
        if f.continuous
            mid = 0.5 * (f.low + f.high)
            half = 0.5 * (f.high - f.low)
            nodes = Float64[mid + half * u for u in QFStats._GL8_NODES]
            weights = Float64[w for w in QFStats._GL8_WEIGHTS]
        else
            nl = length(f.levels)
            nodes = Float64[Float64(lv) for lv in 1:nl]
            weights = fill(1.0 / nl, nl)
        end
        nq = length(nodes)
        cond_sums = zeros(Float64, nq, m)
        v_tot_acc = zeros(Float64, m)
        ys_q = Matrix{Float64}(undef, nq, m)
        for i in 1:M_q
            for k in 1:d
                k == j || (x[k] = A[i, k])
            end
            for q in 1:nq
                x[j] = nodes[q]
                for r in 1:m
                    v = _eval_compiled(formulas[r], x, stack)
                    ys_q[q, r] = v
                    cond_sums[q, r] += v
                end
            end
            for r in 1:m
                ym = 0.0
                for q in 1:nq
                    ym += weights[q] * ys_q[q, r]
                end
                vv = 0.0
                for q in 1:nq
                    dv = ys_q[q, r] - ym
                    vv += weights[q] * dv * dv
                end
                v_tot_acc[r] += vv
            end
        end
        invMq = 1.0 / M_q
        for r in 1:m
            V = vars[r]
            (isfinite(V) && V > 1e-18) || continue
            cm_bar = 0.0
            for q in 1:nq
                cm_bar += weights[q] * (cond_sums[q, r] * invMq)
            end
            v_main = 0.0
            for q in 1:nq
                dm = cond_sums[q, r] * invMq - cm_bar
                v_main += weights[q] * dm * dm
            end
            v_tot = v_tot_acc[r] * invMq
            st_v = clamp(v_tot / V, 0.0, 1.0)
            sm = clamp(v_main / V, 0.0, st_v)
            main_mat[r, j] = sm
            total_mat[r, j] = st_v
        end
    end
    overall_main = Float64[sum(@view(main_mat[:, j])) / m for j in 1:d_rep]
    overall_total = Float64[sum(@view(total_mat[:, j])) / m for j in 1:d_rep]
    # Marginal Model Plots: E_{X_{-j}}[y_r(x_j, X_{-j})] & SD across Halton draws from A
    M_draw = min(M_q, 96)
    marg_xs = Vector{Vector{Float64}}(undef, d_rep)
    marg_means = [Vector{Vector{Float64}}(undef, d_rep) for _ in 1:m]
    marg_sds = [Vector{Vector{Float64}}(undef, d_rep) for _ in 1:m]
    sums_m = Vector{Float64}(undef, m)
    sq_m = Vector{Float64}(undef, m)
    @inbounds for j in 1:d_rep
        f = factors[j]
        grid_vals = f.continuous ? collect(range(f.low, f.high; length = 25)) : collect(1.0:length(f.levels))
        marg_xs[j] = grid_vals
        ng = length(grid_vals)
        m_arr = [Vector{Float64}(undef, ng) for _ in 1:m]
        s_arr = [Vector{Float64}(undef, ng) for _ in 1:m]
        for g in 1:ng
            fill!(sums_m, 0.0)
            fill!(sq_m, 0.0)
            gv = grid_vals[g]
            for i in 1:M_draw
                for k in 1:d
                    x[k] = (k == j) ? gv : A[i, k]
                end
                for r in 1:m
                    v = _eval_compiled(formulas[r], x, stack)
                    if isfinite(v)
                        sums_m[r] += v
                        sq_m[r] += v * v
                    end
                end
            end
            invM = 1.0 / M_draw
            for r in 1:m
                mu = sums_m[r] * invM
                m_arr[r][g] = mu
                s_arr[r][g] = sqrt(max(sq_m[r] * invM - mu * mu, 0.0))
            end
        end
        for r in 1:m
            marg_means[r][j] = m_arr[r]
            marg_sds[r][j] = s_arr[r]
        end
    end
    return Dict{String,Any}(
        "factors" => String[String(factors[j].name) for j in 1:d_rep],
        "responses" => copy(ys),
        "overall_main" => overall_main,
        "overall_total" => overall_total,
        "main" => [vec(main_mat[r, :]) for r in 1:m],
        "total" => [vec(total_mat[r, :]) for r in 1:m],
        "marginal" => Dict{String,Any}(
            "xs" => marg_xs,
            "means" => marg_means,
            "sds" => marg_sds,
        ),
    )
end

function _fp_variable_importance(factors, ys::Vector{String}, asts::Vector{Any};
                                 n_samples::Integer = 2048, seed::Integer = 20261216,
                                 compiled::Union{Nothing,_CompiledFormulaSet} = nothing,
                                 marginal_factors::AbstractSet{Symbol} = Set{Symbol}(),
                                 n_report_factors::Int = length(factors))
    d = length(factors)
    m = length(ys)
    N = max(256, Int(n_samples))
    if d == 0 || m == 0
        return Dict{String,Any}(
            "factors" => String[String(f.name) for f in factors],
            "responses" => copy(ys),
            "overall_main" => Float64[],
            "overall_total" => Float64[],
            "main" => Vector{Float64}[],
            "total" => Vector{Float64}[],
        )
    end
    cset = compiled === nothing ? _try_compile_formula_set(factors, asts; marginal_factors = marginal_factors) : compiled
    if cset !== nothing
        return _fp_variable_importance_compiled(cset, factors, ys, max(N, 8192), Int(seed);
            n_report_factors = n_report_factors)
    end
    main_mat = zeros(Float64, m, d)
    total_mat = zeros(Float64, m, d)
    rng = QFData.Random.MersenneTwister(Int(seed))
    A = Matrix{Any}(undef, N, d)
    B = Matrix{Any}(undef, N, d)
    for (j, f) in enumerate(factors)
        if f.continuous
            span = f.high - f.low
            for i in 1:N
                A[i, j] = f.low + rand(rng) * span
                B[i, j] = f.low + rand(rng) * span
            end
        else
            nl = length(f.levels)
            for i in 1:N
                A[i, j] = f.levels[rand(rng, 1:nl)]
                B[i, j] = f.levels[rand(rng, 1:nl)]
            end
        end
    end
    ectx = _make_formula_eval_ctx(factors; marginal_factors = marginal_factors)
    fnames = Symbol[f.name for f in factors]
    sdict = Dict{Symbol,Any}()
    buf = Vector{Float64}(undef, m)
    fA = Matrix{Float64}(undef, N, m)
    fB = Matrix{Float64}(undef, N, m)
    for i in 1:N
        for j in 1:d; sdict[fnames[j]] = A[i, j]; end
        _fp_eval_all!(ectx, asts, sdict, buf)
        for r in 1:m; fA[i, r] = buf[r]; end
        for j in 1:d; sdict[fnames[j]] = B[i, j]; end
        _fp_eval_all!(ectx, asts, sdict, buf)
        for r in 1:m; fB[i, r] = buf[r]; end
    end
    vars = Float64[QFStats.Statistics.var(vcat(@view(fA[:, r]), @view(fB[:, r]))) for r in 1:m]
    fAB = Matrix{Float64}(undef, N, m)
    for j in 1:d
        for i in 1:N
            for k in 1:d
                sdict[fnames[k]] = (k == j) ? B[i, k] : A[i, k]
            end
            _fp_eval_all!(ectx, asts, sdict, buf)
            for r in 1:m; fAB[i, r] = buf[r]; end
        end
        for r in 1:m
            V = vars[r]
            (isfinite(V) && V > 1e-18) || continue
            s1 = 0.0; st = 0.0
            @inbounds for i in 1:N
                s1 += fB[i, r] * (fAB[i, r] - fA[i, r])
                diff = fA[i, r] - fAB[i, r]
                st += diff * diff
            end
            sm = clamp((s1 / N) / V, 0.0, 1.0)
            st_v = clamp((0.5 * st / N) / V, 0.0, 1.0)
            st_v < sm && (st_v = sm)
            main_mat[r, j] = sm
            total_mat[r, j] = st_v
        end
    end
    overall_main = Float64[sum(@view(main_mat[:, j])) / m for j in 1:d]
    overall_total = Float64[sum(@view(total_mat[:, j])) / m for j in 1:d]
    return Dict{String,Any}(
        "factors" => String[String(f.name) for f in factors],
        "responses" => copy(ys),
        "overall_main" => overall_main,
        "overall_total" => overall_total,
        "main" => [vec(main_mat[r, :]) for r in 1:m],
        "total" => [vec(total_mat[r, :]) for r in 1:m],
    )
end

function _fp_optimize(factors, asts::Vector{Any}, limits, start::Dict{Symbol,Any}, cons;
                      trips::Int = 20, max_iter::Int = 250, tol::Float64 = 1e-5,
                      use_equalities::Bool = true,
                      compiled::Union{Nothing,_CompiledFormulaSet} = nothing,
                      marginal_factors::AbstractSet{Symbol} = Set{Symbol}())
    cset = compiled === nothing ? _try_compile_formula_set(factors, asts; marginal_factors = marginal_factors) : compiled
    ectx = cset === nothing ? _make_formula_eval_ctx(factors; marginal_factors = marginal_factors) : nothing
    @inline function eval_settings!(s::Dict{Symbol,Any}, out::Vector{Float64})
        if cset !== nothing
            _fp_eval_compiled!(cset, s, out)
        else
            _fp_eval_all!(ectx, asts, s, out)
        end
    end
    m = length(asts)
    preds = Vector{Float64}(undef, m)
    ds = Vector{Float64}(undef, m)
    imps = Float64[l.importance for l in limits]

    # Map free continuous factors with optional equality grouping
    eq_groups = use_equalities ? cons.eq_groups : Vector{Symbol}[]
    group_rep = Dict{Symbol,Symbol}()
    for g in eq_groups
        isempty(g) && continue
        rep = g[1]
        for s in g; group_rep[s] = rep; end
    end
    cont = [f for f in factors if f.continuous]
    free_reps = Symbol[]
    rep_bounds = Tuple{Float64,Float64}[]
    for f in cont
        f.name in cons.locked && continue
        rep = get(group_rep, f.name, f.name)
        rep in free_reps && continue
        members = [g.name for g in cont if get(group_rep, g.name, g.name) == rep]
        any(nm -> nm in cons.locked, members) && continue
        lo = -Inf; hi = Inf
        for nm in members
            ff = first(x for x in cont if x.name == nm)
            blo, bhi = get(cons.bounds, nm, (ff.low, ff.high))
            lo = max(lo, blo); hi = min(hi, bhi)
        end
        lo <= hi || ((lo, hi) = (f.low, f.high))
        push!(free_reps, rep)
        push!(rep_bounds, (lo, hi))
    end

    trial = copy(start)
    for f in factors
        if !haskey(trial, f.name)
            trial[f.name] = f.continuous ? f.mean : f.levels[1]
        end
    end

    function apply_vec!(x::AbstractVector{Float64})
        @inbounds for (k, rep) in enumerate(free_reps)
            lo, hi = rep_bounds[k]
            v = clamp(x[k], lo, hi)
            for f in cont
                get(group_rep, f.name, f.name) == rep && (trial[f.name] = v)
            end
        end
    end

    function eval_obj(x::AbstractVector{Float64})
        apply_vec!(x)
        pen = 0.0
        for (coeffs, rhs) in cons.lcons
            s = sum(Float64(trial[k]) * c for (k, c) in coeffs if haskey(trial, k) && trial[k] isa Real; init = 0.0)
            s > rhs && (pen += 100.0 * (s - rhs)^2 + 10.0 * (s - rhs))
        end
        if use_equalities
            for (coeffs, rhs) in cons.eq_cons
                s = sum(Float64(trial[k]) * c for (k, c) in coeffs if haskey(trial, k) && trial[k] isa Real; init = 0.0)
                pen += 100.0 * (s - rhs)^2
            end
        end
        eval_settings!(trial, preds)
        for i in 1:m
            lim = limits[i]
            ds[i] = isfinite(preds[i]) ? QFStats.desirability(preds[i], lim.goal;
                lower = lim.lower, middle = lim.middle, upper = lim.upper,
                low_d = lim.low_d, mid_d = lim.mid_d, high_d = lim.high_d, smooth = true) : 0.0
        end
        ov = QFStats.overall_desirability(ds, imps)
        return -(isfinite(ov) ? ov : 0.0) + pen
    end

    best_settings = copy(trial)
    eval_settings!(best_settings, preds)
    best_preds = copy(preds)
    best_ds = Float64[isfinite(preds[i]) ? QFStats.desirability(preds[i], limits[i].goal;
        lower = limits[i].lower, middle = limits[i].middle, upper = limits[i].upper,
        low_d = limits[i].low_d, mid_d = limits[i].mid_d, high_d = limits[i].high_d, smooth = true) : 0.0 for i in 1:m]
    best_ov = QFStats.overall_desirability(best_ds, imps)

    nfree = length(free_reps)
    if nfree > 0
        rng = QFData.Random.MersenneTwister(20261218)
        x0 = Float64[clamp(Float64(get(trial, rep, 0.0)), rep_bounds[k][1], rep_bounds[k][2]) for (k, rep) in enumerate(free_reps)]
        best_val = eval_obj(x0)
        best_x = copy(x0)
        for t in 1:trips
            init = if t == 1
                copy(x0)
            else
                Float64[rep_bounds[k][1] + rand(rng) * (rep_bounds[k][2] - rep_bounds[k][1]) for k in 1:nfree]
            end
            res = QFStats.Optim.optimize(eval_obj, init, QFStats.Optim.NelderMead(),
                QFStats.Optim.Options(iterations = max_iter, f_abstol = tol, x_abstol = tol))
            cand = Float64[clamp(res.minimizer[k], rep_bounds[k][1], rep_bounds[k][2]) for k in 1:nfree]
            v = eval_obj(cand)
            if isfinite(v) && v < best_val
                best_val = v
                best_x = cand
            end
        end
        apply_vec!(best_x)
        best_settings = copy(trial)
        eval_settings!(best_settings, best_preds)
        for i in 1:m
            best_ds[i] = isfinite(best_preds[i]) ? QFStats.desirability(best_preds[i], limits[i].goal;
                lower = limits[i].lower, middle = limits[i].middle, upper = limits[i].upper,
                low_d = limits[i].low_d, mid_d = limits[i].mid_d, high_d = limits[i].high_d, smooth = true) : 0.0
        end
        best_ov = QFStats.overall_desirability(best_ds, imps)
    end
    feasible = true
    for (coeffs, rhs) in cons.lcons
        s = sum(Float64(best_settings[k]) * c for (k, c) in coeffs if haskey(best_settings, k) && best_settings[k] isa Real; init = 0.0)
        s > rhs + 1e-5 && (feasible = false)
    end
    return (settings = best_settings, predicted = best_preds, desirabilities = best_ds,
            overall = best_ov, feasible = feasible, equal_groups = eq_groups)
end

function _build_formula_profile_payload(table::DataTable, factors, ys::Vector{String}, asts::Vector{Any},
                                        cur::Dict{Symbol,Any}, limits,
                                        x_factor_name::AbstractString, y_factor_name::AbstractString;
                                        feasible::Bool = true,
                                        factor_ranges::Dict{Symbol,Tuple{Float64,Float64}} = Dict{Symbol,Tuple{Float64,Float64}}(),
                                        x_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                        y_range::Union{Nothing,Tuple{Float64,Float64}} = nothing,
                                        include_importance::Bool = false,
                                        compiled::Union{Nothing,_CompiledFormulaSet} = nothing,
                                        marginal_factors::AbstractSet{Symbol} = Set{Symbol}(),
                                        factor_show::Dict{Symbol,Bool} = Dict{Symbol,Bool}(),
                                        factor_lock::Dict{Symbol,Bool} = Dict{Symbol,Bool}(),
                                        use_se_formula::Bool = true)
    for f in factors
        if !haskey(cur, f.name)
            cur[f.name] = f.continuous ? f.mean : f.levels[1]
        elseif f.continuous
            cur[f.name] = Float64(cur[f.name])
        else
            s = string(cur[f.name])
            cur[f.name] = s in f.levels ? s : f.levels[1]
        end
    end
    f_out = Dict{String,Any}[
        Dict{String,Any}(
            "name" => String(f.name),
            "continuous" => f.continuous,
            "low" => f.continuous ? f.low : 0.0,
            "high" => f.continuous ? f.high : 0.0,
            "current" => f.continuous ? Float64(cur[f.name]) : string(cur[f.name]),
            "levels" => f.levels,
            "show" => get(factor_show, f.name, true),
            "locked" => get(factor_lock, f.name, false),
        ) for f in factors
    ]
    cset = compiled === nothing ? _try_compile_formula_set(factors, asts; marginal_factors = marginal_factors) : compiled
    ectx = cset === nothing ? _make_formula_eval_ctx(factors; marginal_factors = marginal_factors) : nothing
    se_set = (use_se_formula && cset !== nothing) ? _fp_compile_se_set(table, ys, factors, marginal_factors) :
             Union{Nothing,_CompiledSEFormula}[nothing for _ in ys]
    @inline function eval_settings!(s::Dict{Symbol,Any}, out::Vector{Float64})
        if cset !== nothing
            _fp_eval_compiled!(cset, s, out)
        else
            _fp_eval_all!(ectx, asts, s, out)
        end
    end
    m = length(ys)
    preds = Vector{Float64}(undef, m)
    eval_settings!(cur, preds)

    r_out = Dict{String,Any}[]
    ds = Float64[]
    for (i, yname) in enumerate(ys)
        pred = isfinite(preds[i]) ? preds[i] : 0.0
        se_val = 0.0
        ci_half = 0.0
        if cset !== nothing && se_set[i] !== nothing
            se_val, ci_half = _eval_compiled_se(se_set[i], cset.x)
            isfinite(se_val) || (se_val = 0.0)
            isfinite(ci_half) || (ci_half = 0.0)
        end
        lim = limits[i]
        dval = QFStats.desirability(pred, lim.goal; lower = lim.lower, middle = lim.middle, upper = lim.upper,
                                    low_d = lim.low_d, mid_d = lim.mid_d, high_d = lim.high_d, smooth = true)
        push!(ds, dval)
        col = column(table, yname)
        uprop = get_property(col, Units)
        units = uprop !== nothing ? uprop.text : ""
        push!(r_out, Dict{String,Any}(
            "name" => yname,
            "units" => units,
            "current_y" => pred,
            "se" => se_val,
            "ci_low" => pred - ci_half,
            "ci_high" => pred + ci_half,
            "goal" => String(lim.goal),
            "lower" => lim.lower,
            "middle" => lim.middle,
            "upper" => lim.upper,
            "low_d" => lim.low_d,
            "mid_d" => lim.mid_d,
            "high_d" => lim.high_d,
            "spec_lower" => lim.lower,
            "spec_upper" => lim.upper,
            "importance" => lim.importance,
            "desirability" => isfinite(dval) ? dval : 0.0,
        ))
    end
    overall = QFStats.overall_desirability(ds, Float64[l.importance for l in limits])

    curves = [Dict{String,Any}[] for _ in 1:m]
    trial = copy(cur)
    buf = Vector{Float64}(undef, m)
    for (fi, f) in enumerate(factors)
        orig_val = trial[f.name]
        if cset !== nothing
            _fp_fill_x!(cset, trial)
        end
        if f.continuous
            rlo, rhi = get(factor_ranges, f.name, (f.low, f.high))
            (isfinite(rlo) && isfinite(rhi) && rhi > rlo) || ((rlo, rhi) = (f.low, f.high))
            xs = collect(range(rlo, rhi; length = 21))
            y_mats = [Vector{Float64}(undef, 21) for _ in 1:m]
            lo_mats = [Vector{Float64}(undef, 21) for _ in 1:m]
            hi_mats = [Vector{Float64}(undef, 21) for _ in 1:m]
            for (k, xv) in enumerate(xs)
                if cset !== nothing
                    cset.x[fi] = xv
                    _fp_eval_compiled_x!(cset, buf)
                else
                    trial[f.name] = xv
                    _fp_eval_all!(ectx, asts, trial, buf)
                end
                for r in 1:m
                    yv = isfinite(buf[r]) ? buf[r] : 0.0
                    y_mats[r][k] = yv
                    if cset !== nothing && se_set[r] !== nothing
                        _, hw = _eval_compiled_se(se_set[r], cset.x)
                        isfinite(hw) || (hw = 0.0)
                        lo_mats[r][k] = yv - hw
                        hi_mats[r][k] = yv + hw
                    else
                        lo_mats[r][k] = yv
                        hi_mats[r][k] = yv
                    end
                end
            end
            for r in 1:m
                push!(curves[r], Dict{String,Any}("xs" => xs, "ys" => y_mats[r], "ci_low" => lo_mats[r], "ci_high" => hi_mats[r]))
            end
        else
            xs = collect(1.0:length(f.levels))
            y_mats = [Float64[] for _ in 1:m]
            lo_mats = [Float64[] for _ in 1:m]
            hi_mats = [Float64[] for _ in 1:m]
            for (li, lv) in enumerate(f.levels)
                if cset !== nothing
                    cset.x[fi] = Float64(li)
                    _fp_eval_compiled_x!(cset, buf)
                else
                    trial[f.name] = lv
                    _fp_eval_all!(ectx, asts, trial, buf)
                end
                for r in 1:m
                    yv = isfinite(buf[r]) ? buf[r] : 0.0
                    push!(y_mats[r], yv)
                    if cset !== nothing && se_set[r] !== nothing
                        _, hw = _eval_compiled_se(se_set[r], cset.x)
                        isfinite(hw) || (hw = 0.0)
                        push!(lo_mats[r], yv - hw)
                        push!(hi_mats[r], yv + hw)
                    else
                        push!(lo_mats[r], yv)
                        push!(hi_mats[r], yv)
                    end
                end
            end
            for r in 1:m
                push!(curves[r], Dict{String,Any}("xs" => xs, "ys" => y_mats[r], "ci_low" => lo_mats[r], "ci_high" => hi_mats[r]))
            end
        end
        trial[f.name] = orig_val
    end

    cont_factors = [f for f in factors if f.continuous]
    contour_payload = Dict{String,Any}("available" => false)
    if length(cont_factors) >= 2
        xf = let idx = findfirst(f -> String(f.name) == x_factor_name, cont_factors)
            idx === nothing ? cont_factors[1] : cont_factors[idx]
        end
        yf = let idx = findfirst(f -> String(f.name) == y_factor_name && f.name != xf.name, cont_factors)
            idx === nothing ? first(f for f in cont_factors if f.name != xf.name) : cont_factors[idx]
        end
        xlo, xhi = x_range === nothing ? (xf.low, xf.high) : x_range
        (isfinite(xlo) && isfinite(xhi) && xhi > xlo) || ((xlo, xhi) = (xf.low, xf.high))
        ylo, yhi = y_range === nothing ? (yf.low, yf.high) : y_range
        (isfinite(ylo) && isfinite(yhi) && yhi > ylo) || ((ylo, yhi) = (yf.low, yf.high))
        n_grid = 29
        gxs = collect(range(xlo, xhi; length = n_grid))
        gys = collect(range(ylo, yhi; length = n_grid))
        grids = [Vector{Float64}(undef, n_grid * n_grid) for _ in 1:m]
        ox, oy = trial[xf.name], trial[yf.name]
        xfi = findfirst(f -> f.name == xf.name, factors)
        yfi = findfirst(f -> f.name == yf.name, factors)
        if cset !== nothing
            _fp_fill_x!(cset, trial)
        end
        k = 1
        for yv in gys
            if cset !== nothing
                cset.x[yfi] = yv
            else
                trial[yf.name] = yv
            end
            for xv in gxs
                if cset !== nothing
                    cset.x[xfi] = xv
                    _fp_eval_compiled_x!(cset, buf)
                else
                    trial[xf.name] = xv
                    _fp_eval_all!(ectx, asts, trial, buf)
                end
                for r in 1:m
                    grids[r][k] = isfinite(buf[r]) ? buf[r] : 0.0
                end
                k += 1
            end
        end
        trial[xf.name] = ox; trial[yf.name] = oy
        contour_payload = Dict{String,Any}(
            "available" => true,
            "x_factor" => String(xf.name),
            "y_factor" => String(yf.name),
            "nx" => n_grid,
            "ny" => n_grid,
            "xs" => gxs,
            "ys" => gys,
            "grids" => grids,
        )
    end

    out = Dict{String,Any}(
        "factors" => f_out,
        "responses" => r_out,
        "overall_desirability" => isfinite(overall) ? overall : 0.0,
        "feasible" => feasible,
        "curves" => curves,
        "contour" => contour_payload,
    )
    if include_importance
        # Include marginalized blocking/random factors (e.g. Block) as independent uniform inputs
        # when computing total output variance Var(Y) so Sobol indices for responses containing
        # block terms match the full-model variance decomposition while reporting only active factors.
        vi_out = if !isempty(marginal_factors)
            extra = _fp_factor_specs(table, String[String(s) for s in marginal_factors], Dict{Symbol,Tuple{Float64,Float64}}())
            vi_factors = vcat(factors, extra)
            vi_cset = _try_compile_formula_set(vi_factors, asts)
            _fp_variable_importance(vi_factors, ys, asts;
                compiled = vi_cset, n_report_factors = length(factors))
        else
            _fp_variable_importance(factors, ys, asts;
                compiled = cset, marginal_factors = marginal_factors)
        end
        _attach_marginal_table_data!(vi_out, table, String[String(f.name) for f in factors], ys)
        out["variable_importance"] = vi_out
    end
    return out
end

function _desktop_formula_profiler_op(request, operation::String, table::DataTable, report::AnalysisReport)
    inp = report.input
    ys = String.(inp[:Y])
    asts_map = inp[:asts]
    asts = Any[asts_map[y] for y in ys]
    saved_limits = inp[:limits]
    script_ranges = inp[:factor_ranges]
    marginal_factors = get(inp, :marginal_factors, Set{Symbol}())
    factor_show = get(inp, :factor_show, Dict{Symbol,Bool}())
    factor_lock = get(inp, :factor_lock, Dict{Symbol,Bool}())
    use_se_formula = get(inp, :use_se_formula, true)
    factors = _fp_factor_specs(table, String.(inp[:factors]), script_ranges)

    raw_limits = get(request, "response_limits", nothing)
    limits = NamedTuple{(:goal, :lower, :middle, :upper, :importance, :low_d, :mid_d, :high_d),
                        Tuple{Symbol,Float64,Float64,Float64,Float64,Float64,Float64,Float64}}[]
    for (i, y) in enumerate(ys)
        def = _fp_default_limit(table, y, saved_limits)
        if raw_limits isa AbstractVector && i <= length(raw_limits) && raw_limits[i] isa AbstractDict
            it = raw_limits[i]
            g = Symbol(lowercase(strip(string(get(it, "goal", string(def.goal))))))
            g in (:maximize, :minimize, :match_target, :none) || (g = def.goal)
            lo = Float64(get(it, "lower", def.lower))
            hi = Float64(get(it, "upper", def.upper))
            lo < hi || (hi = lo + 1e-6)
            mid = clamp(Float64(get(it, "middle", (lo + hi) / 2)), lo, hi)
            imp = max(0.0, Float64(get(it, "importance", def.importance)))
            ld = clamp(Float64(get(it, "low_d", def.low_d)), 0.0, 1.0)
            md = clamp(Float64(get(it, "mid_d", def.mid_d)), 0.0, 1.0)
            hd = clamp(Float64(get(it, "high_d", def.high_d)), 0.0, 1.0)
            push!(limits, (goal = g, lower = lo, middle = mid, upper = hi, importance = imp, low_d = ld, mid_d = md, high_d = hd))
        else
            push!(limits, def)
        end
    end

    cur = copy(inp[:settings])
    raw_cur = get(request, "current_x", nothing)
    if raw_cur isa AbstractDict && !isempty(raw_cur)
        for (k, v) in raw_cur
            cur[Symbol(k)] = v
        end
    end
    xf = strip(_desktop_string(request, "x_factor"; default = "", empty = true))
    yf = strip(_desktop_string(request, "y_factor"; default = "", empty = true))
    factor_ranges = Dict{Symbol,Tuple{Float64,Float64}}()
    raw_fr = get(request, "factor_ranges", nothing)
    if raw_fr isa AbstractDict
        for (k, v) in raw_fr
            if v isa AbstractVector && length(v) == 2
                lo, hi = Float64(v[1]), Float64(v[2])
                (isfinite(lo) && isfinite(hi) && hi > lo) && (factor_ranges[Symbol(k)] = (lo, hi))
            end
        end
    end
    function _opt_range(key::String)
        v = get(request, key, nothing)
        if v isa AbstractVector && length(v) == 2
            lo, hi = Float64(v[1]), Float64(v[2])
            (isfinite(lo) && isfinite(hi) && hi > lo) && return (lo, hi)
        end
        return nothing
    end
    x_range = _opt_range("x_range")
    y_range = _opt_range("y_range")

    if operation == "fit_model_optimize" || operation == "fit_model_compare_opt"
        cons = _parse_opt_constraints(request)
        trips = _desktop_integer(request, "trips"; default = 20, min = 1, max = 200)
        max_iter = _desktop_integer(request, "max_iter"; default = 250, min = 10, max = 5000)
        tol = _doe_number(request, "tol"; default = 1e-5)
        if operation == "fit_model_compare_opt"
            opt_free = _fp_optimize(factors, asts, limits, cur, cons;
                trips = trips, max_iter = max_iter, tol = tol, use_equalities = false,
                marginal_factors = marginal_factors)
            opt_const = _fp_optimize(factors, asts, limits, cur, cons;
                trips = trips, max_iter = max_iter, tol = tol, use_equalities = true,
                marginal_factors = marginal_factors)
            fac_rows = Dict{String,Any}[
                Dict{String,Any}(
                    "name" => String(f.name),
                    "continuous" => f.continuous,
                    "unconstrained" => f.continuous ? Float64(opt_free.settings[f.name]) : string(opt_free.settings[f.name]),
                    "constrained" => f.continuous ? Float64(opt_const.settings[f.name]) : string(opt_const.settings[f.name]),
                ) for f in factors
            ]
            resp_rows = Dict{String,Any}[
                Dict{String,Any}(
                    "name" => ys[i],
                    "goal" => String(limits[i].goal),
                    "unconstrained" => isfinite(opt_free.predicted[i]) ? opt_free.predicted[i] : 0.0,
                    "constrained" => isfinite(opt_const.predicted[i]) ? opt_const.predicted[i] : 0.0,
                    "delta" => (isfinite(opt_free.predicted[i]) && isfinite(opt_const.predicted[i])) ? (opt_free.predicted[i] - opt_const.predicted[i]) : 0.0,
                    "unconstrained_d" => isfinite(opt_free.desirabilities[i]) ? opt_free.desirabilities[i] : 0.0,
                    "constrained_d" => isfinite(opt_const.desirabilities[i]) ? opt_const.desirabilities[i] : 0.0,
                ) for i in eachindex(ys)
            ]
            return Dict{String,Any}(
                "equal_groups" => [String.(g) for g in opt_const.equal_groups],
                "unconstrained_overall" => isfinite(opt_free.overall) ? opt_free.overall : 0.0,
                "constrained_overall" => isfinite(opt_const.overall) ? opt_const.overall : 0.0,
                "gain_overall" => (isfinite(opt_free.overall) && isfinite(opt_const.overall)) ? (opt_free.overall - opt_const.overall) : 0.0,
                "unconstrained_feasible" => opt_free.feasible,
                "constrained_feasible" => opt_const.feasible,
                "factors" => fac_rows,
                "responses" => resp_rows,
            )
        end
        opt = _fp_optimize(factors, asts, limits, cur, cons;
            trips = trips, max_iter = max_iter, tol = tol, use_equalities = true,
            marginal_factors = marginal_factors)
        include_imp = _desktop_boolean(request, "include_importance"; default = false)
        return _build_formula_profile_payload(table, factors, ys, asts, copy(opt.settings), limits, xf, yf;
            feasible = opt.feasible, factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
            include_importance = include_imp, marginal_factors = marginal_factors,
            factor_show = factor_show, factor_lock = factor_lock, use_se_formula = use_se_formula)
    else
        include_imp = _desktop_boolean(request, "include_importance"; default = false)
        is_default_req = (raw_cur === nothing || (raw_cur isa AbstractDict && isempty(raw_cur))) &&
                         raw_limits === nothing && raw_fr === nothing && x_range === nothing && y_range === nothing
        if is_default_req
            ckey = hash((:fp_profile, objectid(report), _DESKTOP_DATA_VERSION[], include_imp, xf, yf,
                         table.row_states.excluded))
            cached = get(_DESKTOP_PROFILER_CACHE, ckey, nothing)
            cached !== nothing && return cached
            payload = _build_formula_profile_payload(table, factors, ys, asts, cur, limits, xf, yf;
                factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
                include_importance = include_imp, marginal_factors = marginal_factors,
                factor_show = factor_show, factor_lock = factor_lock, use_se_formula = use_se_formula)
            length(_DESKTOP_PROFILER_CACHE) >= 24 && empty!(_DESKTOP_PROFILER_CACHE)
            _DESKTOP_PROFILER_CACHE[ckey] = payload
            return payload
        end
        return _build_formula_profile_payload(table, factors, ys, asts, cur, limits, xf, yf;
            factor_ranges = factor_ranges, x_range = x_range, y_range = y_range,
            include_importance = include_imp, marginal_factors = marginal_factors,
            factor_show = factor_show, factor_lock = factor_lock, use_se_formula = use_se_formula)
    end
end
