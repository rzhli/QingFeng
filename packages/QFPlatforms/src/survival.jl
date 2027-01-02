# ---------------------------------------------------------------------------
# Survival family (P3 §9): Survival (product-limit), Life Distribution, Fit
# Life by X, Recurrence Analysis, Reliability Growth, Degradation and
# Reliability Forecast on the P2 reliability kernels.
#
# Observed launch grammar (sample tables): `Survival( Y( :days ), Censor(
# :Censor ), Grouping( :Group ), Survival Plot( 1 ) )`; `Life Distribution(
# Y( :Time ), Censor( :censor ), Censor Code( 1 ), <<Fit Lognormal,
# Confidence Interval Method( Wald ), <<Set Scale( Nonparametric ), Interval
# Type( Simultaneous ) )` and the competing-cause form `Failure Cause(
# :Causes ), Failure Distribution by Cause( Weibull ), Comparison Criterion(
# AICc )`; `Fit Life by X( Distribution( Weibull ), Relationship( Arrhenius
# Celsius ), Nested Model Tests( Regression ), Y( :Time ), X( :Temp ), Censor(
# :censor ), Censor Code( 1 ), Freq( :Count ), <<Fit Weibull, <<Time
# Acceleration Baseline( 150 ) )` with `Y( :HoursL, :HoursU )` for intervals;
# `Recurrence Analysis( Y( :Age ), Cost( :Cost ), Label( :EngineID ),
# Grouping( :System ID ), Fit Model( Scale Effects( … ), Model Type( … ), Run
# Model ) )`; `Reliability Growth( Input Format( Time to Event ), Time to
# Event( :Hours ) | Time to Event( :Interval Start, :Interval End ), Event
# Count( :Fixes ), Phase( :Design Phase ), Crow AMSAA | Piecewise Weibull
# NHPP | Reinitialized Weibull NHPP | Piecewise Weibull NHPP Change Point
# Detection )`; `Degradation( Y( :Crack Size ), Time( :Cycles ), Label( :Unit
# ), Application( Repeated Measures Degradation | Stability Test ), Set Upper
# Spec Limit( . ), Inverse Prediction Interval( … ), Path Specifications(
# Simple Linear( … ) ) )`; `Reliability Forecast( Input Format( Nevada ),
# Production Count( :Volume ), Timestamp( :Time ), Failure Count( … ), Life
# Time Unit( Month ), Forecast( Distribution, Forecast To, Contract( 12,
# Month ) ) )`. Report titles from the string table (spec §12): Product-Limit
# Survival Fit, Summary (Number Failed / Censored, Biased), Quantiles (Median
# Time, 25% / 75% Failures), Tests Between Groups (Log-Rank, Wilcoxon),
# Survival / Failure / SurvStdErr / At Risk; Nonparametric Estimate, Turnbull
# Estimate, Parametric Estimate - <dist>, Covariance Matrix, Model
# Comparisons (-2Loglikelihood, AICc, BIC, Number of Parameters), Distribution
# / Quantile / Hazard / Density Profiler, Statistics, MTTF; <dist> Results,
# Nested Model Tests, Acceleration Factor; MCF, MCF Std, MCF LCL / UCL, MCF
# Differences Between Groups MCF(A)-MCF(B), Test Homogeneity; Observed Data,
# Models, Achieved MTBF, Reliability Growth Slope, Goodness of Fit, Average
# MTBF; Model Summary (Intercept[Unit=v], Slope[Unit=v], Sigma, Nparm),
# Inverse Prediction, the ICH stability sentences; Existing Risk / Future
# Risk. Inferred where silent: the table layouts standing in for the graphs.
# ---------------------------------------------------------------------------

const _LIFE_LABELS = Dict(:lognormal => "Lognormal", :weibull => "Weibull", :loglogistic => "Loglogistic",
                          :frechet => "Frechet", :exponential => "Exponential", :normal => "Normal",
                          :sev => "SEV", :logistic => "Logistic", :lev => "LEV")
const _LIFE_MODELS = Dict(:no_effect => "No Effect", :regression => "Regression", :location => "Location",
                          :location_and_scale => "Location and Scale")
const _GROWTH_NAMES = Dict(:crow_amsaa => "Crow AMSAA", :crow_amsaa_modified => "Crow AMSAA with Modified MLE",
                           :fixed_parameter => "Fixed Parameter Crow AMSAA", :piecewise => "Piecewise Weibull NHPP",
                           :reinitialized => "Reinitialized Weibull NHPP",
                           :change_point => "Piecewise Weibull NHPP Change Point Detection")
const _DEG_SCALE_NAMES = Dict(:linear => "Linear", :log => "Natural Logarithm", :sqrt => "Square Root",
                              :square => "Square", :reciprocal => "Reciprocal", :exp => "Exponential")
const _DEG_APPLICATIONS = Dict(:repeated_measures => "Repeated Measures Degradation", :stability => "Stability Test")
const _DEG_INTERVALS = Dict(:none => "No Interval", :confidence => "Confidence Interval",
                            :prediction => "Prediction Interval")

_life_label(d::Symbol) = get(_LIFE_LABELS, d, titlecase(replace(String(d), "_" => " ")))

function _censor_parts(opts::Dict{Symbol,Any})
    parts = String[]
    haskey(opts, :censor) && push!(parts, "Censor( :$(Symbol(opts[:censor])) )")
    haskey(opts, :censor) && push!(parts, "Censor Code( $(_cc_num(get(opts, :censor_code, 1))) )")
    return parts
end

_censor_kw(opts::Dict{Symbol,Any}) = (censor = haskey(opts, :censor) ? Symbol(opts[:censor]) : nothing,
                                      censor_code = get(opts, :censor_code, 1))

_param_table(params, pct::String) =
    TableNode(["Parameter", "Estimate", "Std Error", "Lower $pct%", "Upper $pct%"],
              Any[Any[p.parameter, _val(p.estimate), _val(p.stderr), _val(p.lower), _val(p.upper)] for p in params])

_criteria_table(fit) = TableNode(["Criterion", "Value"],
    Any[Any["-2Loglikelihood", _val(fit.neg2loglik)], Any["AICc", _val(fit.aicc)], Any["BIC", _val(fit.bic)],
        Any["Number of Parameters", fit.n_params]])

function _life_fit_nodes(fit, pct::String; profilers::Bool = true)
    kids = ReportNode[_param_table(fit.parameters, pct)]
    if size(fit.covariance, 1) == length(fit.covariance_names) && !isempty(fit.covariance_names)
        push!(kids, OutlineNode("Covariance Matrix", _mv_matrix_table(Symbol.(fit.covariance_names), fit.covariance)))
    end
    push!(kids, _criteria_table(fit))
    if isfinite(fit.mttf)
        push!(kids, TableNode(["", "Estimate", "Std Error"], Any[Any["MTTF", fit.mttf, _val(fit.mttf_stderr)]]))
    end
    if profilers
        pk = ReportNode[]
        for (kind, title) in ((:distribution, "Distribution Profiler"), (:quantile, "Quantile Profiler"),
                              (:hazard, "Hazard Profiler"), (:density, "Density Profiler"))
            prof = try
                QFStats.life_profiler(fit; kind = kind)
            catch err
                err isa ArgumentError || rethrow()
                nothing
            end
            prof === nothing && continue
            push!(pk, OutlineNode(title, PlotNode(PlotSpec(:life_profiler;
                data = Dict("argument" => prof.argument, "estimate" => prof.estimate, "lower" => prof.lower,
                            "upper" => prof.upper),
                options = Dict("kind" => String(kind), "label" => prof.label, "distribution" => fit.label)))))
        end
        isempty(pk) || push!(kids, OutlineNode("Profilers", pk))
    end
    return kids
end

_warning_nodes(ws) = ReportNode[TextNode(w) for w in ws]

# Survival ---------------------------------------------------------------------

function _survival_kids(sub::DataTable, y::Symbol, grouping, freq, opts::Dict{Symbol,Any}, level::Float64)
    ck = _censor_kw(opts)
    res = QFStats.product_limit(sub, y; censor = ck.censor, censor_code = ck.censor_code, freq = freq,
                                  by = grouping, level = level,
                                  interval_type = get(opts, :show_simultaneous_ci, false) ? :simultaneous : :pointwise)
    pct = _mv_pct(level)
    kids = ReportNode[]
    if get(opts, :survival_plot, true)
        push!(kids, PlotNode(PlotSpec(:survival_plot;
            data = Dict("groups" => [g.name for g in res.groups],
                        "time" => [Float64[r.time for r in g.rows] for g in res.groups],
                        "survival" => [Float64[r.survival for r in g.rows] for g in res.groups]),
            options = Dict("confidence_intervals" => get(opts, :show_confid_interval, false)))))
    end
    push!(kids, OutlineNode("Summary", TableNode(["Group", "Number Failed", "Number Censored", "Mean", "Std Error", "Biased"],
        Any[Any[g.name, g.n_failed, g.n_censored, _val(g.mean), _val(g.mean_stderr), g.mean_biased ? "Yes" : ""]
            for g in res.groups])))
    push!(kids, OutlineNode("Quantiles", TableNode(["Group", "Median Time", "Lower $pct%", "Upper $pct%",
                                                   "25% Failures", "75% Failures"],
        Any[Any[g.name, _val(g.median), _val(g.median_lower), _val(g.median_upper), _val(g.q25), _val(g.q75)]
            for g in res.groups])))
    if !isempty(res.tests)
        push!(kids, OutlineNode("Tests Between Groups", TableNode(["Test", "ChiSquare", "DF", "Prob>ChiSq"],
            Any[Any[t.test, _val(t.chisq), t.df, _val(t.p)] for t in res.tests])))
    end
    if get(opts, :show_table, true)
        ci = get(opts, :show_confid_interval, false) || get(opts, :show_simultaneous_ci, false)
        cols = ["Time", "Survival", "Failure", "SurvStdErr", "At Risk", "Failed", "Censored"]
        ci && append!(cols, ["Lower $pct%", "Upper $pct%"])
        for g in res.groups
            rows = Vector{Any}[]
            for r in g.rows
                row = Any[r.time, _val(r.survival), _val(r.failure), _val(r.stderr), r.at_risk, r.nevents, r.ncensored]
                if ci
                    sim = get(opts, :show_simultaneous_ci, false)
                    append!(row, Any[_val(sim ? r.s_low : r.ci_low), _val(sim ? r.s_high : r.ci_high)])
                end
                push!(rows, row)
            end
            push!(kids, OutlineNode(g.name, TableNode(cols, rows)))
        end
    end
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:Survival}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    length(roles.y) == 1 || throw(ArgumentError("Survival needs exactly one Y (time) column."))
    length(roles.x) <= 1 || throw(ArgumentError("Survival takes at most one X (Grouping) column."))
    length(roles.freq) <= 1 || throw(ArgumentError("Survival takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    y = roles.y[1]
    grouping = isempty(roles.x) ? nothing : roles.x[1]
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    root = _mv_by_root("Product-Limit Survival Fit", dt, roles, sub -> _survival_kids(sub, y, grouping, freq, opts, lvl))
    parts = String[_role_call(:Y, [y])]
    append!(parts, _censor_parts(opts))
    grouping === nothing || push!(parts, "Grouping( :$grouping )")
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    push!(parts, "Survival Plot( $(get(opts, :survival_plot, true) ? 1 : 0) )")
    get(opts, :show_confid_interval, false) && push!(parts, "Show Confid Interval( 1 )")
    get(opts, :show_simultaneous_ci, false) && push!(parts, "Show Simultaneous CI( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:Survival, Dict(:Y => roles.y, :X => roles.x, :Freq => roles.freq, :By => roles.by), root;
                          script = [string("Survival( ", join(parts, ", "), " );")])
end

# Life Distribution --------------------------------------------------------------

_life_y(ys::Vector{Symbol}) = length(ys) == 2 ? ys : ys[1]

function _lifedist_kids(sub::DataTable, ys::Vector{Symbol}, freq, opts::Dict{Symbol,Any}, level::Float64,
                        capture::Ref{Any})
    ck = _censor_kw(opts)
    pct = _mv_pct(level)
    dist = get(opts, :distribution, :weibull)
    if haskey(opts, :cause)
        cc = QFStats.competing_cause(sub, _life_y(ys); cause = Symbol(opts[:cause]), censor = ck.censor,
                                       censor_code = ck.censor_code, freq = freq, distribution = dist,
                                       omit = String[string(o) for o in get(opts, :omit, String[])], level = level,
                                       criterion = get(opts, :criterion, :aicc), ci_method = get(opts, :ci_method, :wald))
        capture[] = cc
        kids = ReportNode[OutlineNode("Statistics", TableNode(["", "Value"],
            Any[Any["Observations", cc.n], Any["Failures", cc.n_failed], Any["Censored", cc.n_censored]]))]
        push!(kids, OutlineNode("Cause Combination", TableNode(["Cause", "Failure Counts", "Distribution", "Omitted"],
            Any[Any[c.cause, c.n_failed, c.fit.label, c.omitted ? "Yes" : ""] for c in cc.causes])))
        push!(kids, OutlineNode("Individual Causes", ReportNode[
            OutlineNode(c.cause, _life_fit_nodes(c.fit, pct; profilers = false)) for c in cc.causes]))
        append!(kids, _warning_nodes(cc.warnings))
        return kids
    end
    fixed = Dict{Symbol,Float64}(Symbol(k) => Float64(v) for (k, v) in get(opts, :fixed, Dict{Symbol,Float64}()))
    res = QFStats.life_distribution(sub, _life_y(ys); censor = ck.censor, censor_code = ck.censor_code, freq = freq,
                                      distribution = dist, fixed = fixed, level = level,
                                      ci_method = get(opts, :ci_method, :wald), criterion = get(opts, :criterion, :aicc),
                                      interval_type = get(opts, :interval_type, :pointwise))
    capture[] = res
    kids = ReportNode[OutlineNode("Statistics", TableNode(["", "Value"],
        Any[Any["Observations", res.n], Any["Failures", res.n_failed], Any["Right Censored", res.n_censored],
            Any["Left Censored", res.n_left], Any["Interval Censored", res.n_interval]]))]
    if !isempty(res.turnbull)
        push!(kids, OutlineNode("Turnbull Estimate", TableNode(["Start", "Stop", "Probability", "Failure", "Survival", "Std Error"],
            Any[Any[_val(r.start), _val(r.stop), _val(r.probability), _val(r.failure), _val(r.survival), _val(r.stderr)]
                for r in res.turnbull])))
    elseif !isempty(res.nonparametric)
        push!(kids, OutlineNode("Nonparametric Estimate",
            TableNode(["Time", "Survival", "Failure", "SurvStdErr", "At Risk", "Lower $pct%", "Upper $pct%"],
                      Any[Any[r.time, _val(r.survival), _val(r.failure), _val(r.stderr), r.at_risk, _val(r.ci_low), _val(r.ci_high)]
                          for r in res.nonparametric])))
    end
    if !isempty(res.comparison)
        push!(kids, OutlineNode("Model Comparisons", TableNode(["Distribution", "Number of Parameters", "-2Loglikelihood", "AICc", "BIC"],
            Any[Any[c.label, c.n_params, _val(c.neg2loglik), _val(c.aicc), _val(c.bic)] for c in res.comparison])))
    end
    for fit in res.fits
        push!(kids, OutlineNode("Parametric Estimate - $(fit.label)",
                                _life_fit_nodes(fit, pct; profilers = get(opts, :profilers, true))))
    end
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:LifeDistribution}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    1 <= length(roles.y) <= 2 || throw(ArgumentError("Life Distribution needs one Y column, or two for interval censoring."))
    length(roles.freq) <= 1 || throw(ArgumentError("Life Distribution takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Life Distribution", dt, roles, sub -> _lifedist_kids(sub, roles.y, freq, opts, lvl, capture))
    parts = String[_role_call(:Y, roles.y)]
    append!(parts, _censor_parts(opts))
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    dist = get(opts, :distribution, :weibull)
    if haskey(opts, :cause)
        push!(parts, "Failure Cause( :$(Symbol(opts[:cause])) )",
              "Failure Distribution by Cause( $(_life_label(Symbol(dist))) )",
              "Comparison Criterion( $(uppercase(String(get(opts, :criterion, :aicc))) == "AICC" ? "AICc" : uppercase(String(get(opts, :criterion, :aicc)))) )")
    else
        res = capture[]
        if dist in (:all, :all_zi, :all_ds)
            push!(parts, "<<Fit All")
        elseif res !== nothing
            append!(parts, ["<<Fit $(fit.label)" for fit in res.fits])
        end
        push!(parts, "Confidence Interval Method( $(get(opts, :ci_method, :wald) === :likelihood ? "Likelihood" : "Wald") )")
        push!(parts, "<<Set Scale( Nonparametric )")
        push!(parts, "Interval Type( $(get(opts, :interval_type, :pointwise) === :simultaneous ? "Simultaneous" : "Pointwise") )")
    end
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:LifeDistribution, Dict(:Y => roles.y, :Freq => roles.freq, :By => roles.by, :result => capture[]),
                          root; script = [string("Life Distribution( ", join(parts, ", "), " );")])
end

# Fit Life by X ------------------------------------------------------------------

function _lifebyx_kids(sub::DataTable, ys::Vector{Symbol}, x::Symbol, freq, opts::Dict{Symbol,Any}, level::Float64,
                       capture::Ref{Any})
    ck = _censor_kw(opts)
    pct = _mv_pct(level)
    res = QFStats.fit_life_by_x(sub, _life_y(ys), x; censor = ck.censor, censor_code = ck.censor_code, freq = freq,
                                  distribution = get(opts, :distribution, :weibull),
                                  relationship = get(opts, :relationship, :linear), lambda = get(opts, :lambda, 0.0),
                                  transform = get(opts, :transform, nothing), model = get(opts, :model, :regression),
                                  loglinear_sigma = get(opts, :loglinear_sigma, false), level = level)
    capture[] = res
    label = _life_label(res.distribution)
    rk = ReportNode[TextNode("Relationship: $(res.relationship_label); Model: $(_LIFE_MODELS[res.model])" *
                             (res.loglinear_sigma ? "; Loglinear Sigma" : ""))]
    push!(rk, OutlineNode("Statistics", TableNode(["Statistic", "Value"],
        Any[Any["Observations", res.n], Any["Failures", res.n_failed], Any["Censored", res.n_censored],
            Any["-2Loglikelihood", _val(res.neg2loglik)], Any["AICc", _val(res.aicc)], Any["BIC", _val(res.bic)]])))
    push!(rk, OutlineNode("Estimates", _param_table(res.estimates, pct)))
    if size(res.covariance, 1) == length(res.estimates)
        push!(rk, OutlineNode("Covariance Matrix",
                              _mv_matrix_table(Symbol[Symbol(p.parameter) for p in res.estimates], res.covariance)))
    end
    if !isempty(res.nested_models)
        push!(rk, OutlineNode("Nested Model Tests", ReportNode[
            TableNode(["Model", "Nparm", "-LogLikelihood"], Any[Any[m.model, m.nparm, _val(m.neg_loglik)] for m in res.nested_models]),
            _chisq_table(res.nested_tests, "ChiSquare")]))
    end
    if haskey(opts, :baseline)
        b = Float64(opts[:baseline])
        rows = Vector{Any}[]
        for lv in res.levels
            af = try
                QFStats.acceleration_factor(res, b, lv; level = level)
            catch err
                err isa ArgumentError || rethrow()
                nothing
            end
            af === nothing && continue
            push!(rows, Any[lv, _val(af.estimate), _val(af.lower), _val(af.upper)])
        end
        push!(rk, OutlineNode("Acceleration Factor", TableNode([String(x), "Acceleration Factor", "Lower $pct%", "Upper $pct%"], rows;
                                                              meta = Dict("baseline" => b))))
    end
    if haskey(opts, :quantile_probability)
        p = Float64(opts[:quantile_probability])
        rows = Vector{Any}[]
        for lv in res.levels
            q = QFStats.life_by_x_quantile(res, lv, p; level = level)
            push!(rows, Any[lv, _val(q.estimate), _val(q.stderr), _val(q.lower), _val(q.upper)])
        end
        push!(rk, OutlineNode("Quantile Estimates", TableNode([String(x), "Quantile", "Std Error", "Lower $pct%", "Upper $pct%"], rows;
                                                             meta = Dict("probability" => p))))
    end
    kids = ReportNode[PlotNode(PlotSpec(:life_by_x_scatter; data = Dict("levels" => res.levels),
                                        options = Dict("distribution" => label, "relationship" => res.relationship_label,
                                                       "x" => String(x), "y" => String(ys[1]),
                                                       "censor" => haskey(opts, :censor) ? String(opts[:censor]) : ""))),
                      OutlineNode("$label Results", rk)]
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:FitLifeByX}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    1 <= length(roles.y) <= 2 || throw(ArgumentError("Fit Life by X needs one Y column, or two for interval censoring."))
    length(roles.x) == 1 || throw(ArgumentError("Fit Life by X needs exactly one X column."))
    length(roles.freq) <= 1 || throw(ArgumentError("Fit Life by X takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    x = roles.x[1]
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Fit Life by X", dt, roles, sub -> _lifebyx_kids(sub, roles.y, x, freq, opts, lvl, capture))
    res = capture[]
    dist = res === nothing ? Symbol(get(opts, :distribution, :weibull)) : res.distribution
    rel = res === nothing ? String(get(opts, :relationship, :linear)) : res.relationship_label
    parts = String["Distribution( $(_life_label(dist)) )", "Relationship( $rel )",
                   "Nested Model Tests( $(_LIFE_MODELS[get(opts, :model, :regression)]) )",
                   _role_call(:Y, roles.y), _role_call(:X, [x])]
    append!(parts, _censor_parts(opts))
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    push!(parts, "<<Fit $(_life_label(dist))")
    haskey(opts, :baseline) && push!(parts, "<<Time Acceleration Baseline( $(_cc_num(opts[:baseline])) )")
    haskey(opts, :quantile_probability) && push!(parts, "<<Add Quantile( $(_cc_num(opts[:quantile_probability])) )")
    get(opts, :loglinear_sigma, false) && push!(parts, "Loglinear Sigma( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:FitLifeByX, Dict(:Y => roles.y, :X => roles.x, :Freq => roles.freq, :By => roles.by, :result => res),
                          root; script = [string("Fit Life by X( ", join(parts, ", "), " );")])
end

# Recurrence Analysis -------------------------------------------------------------

function _recurrence_kids(sub::DataTable, y::Symbol, grouping, opts::Dict{Symbol,Any}, level::Float64, capture::Ref{Any})
    haskey(opts, :label) || throw(ArgumentError("Recurrence Analysis needs options[:label] (the system label column)."))
    pct = _mv_pct(level)
    res = QFStats.recurrence_analysis(sub, y; label = Symbol(opts[:label]),
                                        cost = haskey(opts, :cost) ? Symbol(opts[:cost]) : nothing, by = grouping,
                                        end_of_service = get(opts, :end_of_service, nothing), level = level,
                                        model = get(opts, :model, nothing),
                                        scale_effects = String[string(e) for e in get(opts, :scale_effects, String[])],
                                        shape_effects = String[string(e) for e in get(opts, :shape_effects, String[])])
    capture[] = res
    kids = ReportNode[]
    for g in res.groups
        rows = Vector{Any}[Any[r.age, r.at_risk, r.events, _val(r.cost), _val(r.mcf), _val(r.stderr), _val(r.lower), _val(r.upper)]
                           for r in g.rows]
        push!(kids, OutlineNode(length(res.groups) == 1 ? "MCF" : "MCF: $(g.name)", ReportNode[
            TextNode("Systems: $(length(g.systems)); Number of recurrences: $(g.n_events); Total cost: $(g.total_cost)"),
            PlotNode(PlotSpec(:mcf_plot; data = Dict("age" => [r.age for r in g.rows], "mcf" => [r.mcf for r in g.rows],
                                                     "lower" => [r.lower for r in g.rows], "upper" => [r.upper for r in g.rows]),
                              options = Dict("group" => g.name))),
            TableNode(["Age", "At Risk", "Events", "Cost", "MCF", "MCF Std", "MCF LCL", "MCF UCL"], rows)]))
    end
    if !isempty(res.differences)
        push!(kids, OutlineNode("MCF Differences Between Groups", ReportNode[
            OutlineNode("MCF($(d.a))-MCF($(d.b))",
                        TableNode(["Age", "MCF($(d.a))-MCF($(d.b))", "Std Error", "Lower $pct%", "Upper $pct%"],
                                  Any[Any[r.age, _val(r.difference), _val(r.stderr), _val(r.lower), _val(r.upper)] for r in d.rows]))
            for d in res.differences]))
    end
    if res.model !== nothing
        m = res.model
        mk = ReportNode[TextNode(m.label),
                        TableNode(["Parameter", "Estimate", "Std Error", "Lower $pct%", "Upper $pct%"],
                                  Any[Any[m.parameters[i], _val(m.estimate[i]), _val(m.stderr[i]),
                                          isempty(m.lower) ? missing : _val(m.lower[i]),
                                          isempty(m.upper) ? missing : _val(m.upper[i])] for i in eachindex(m.parameters)]),
                        TableNode(["", "Value"], Any[Any["-LogLikelihood", _val(-m.loglik)], Any["Events", m.n_events],
                                                     Any["Exposure", _val(m.exposure)]])]
        m.homogeneity === nothing || push!(mk, OutlineNode("Test Homogeneity", _chisq_table([m.homogeneity], "ChiSquare")))
        isempty(m.lr_tests) || push!(mk, OutlineNode("Effect Likelihood Ratio Tests", _chisq_table(m.lr_tests, "L-R ChiSquare")))
        push!(kids, OutlineNode("Fit Model", mk))
    end
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:Recurrence}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) == 1 || throw(ArgumentError("Recurrence Analysis needs exactly one Y (age) column."))
    length(roles.x) <= 1 || throw(ArgumentError("Recurrence Analysis takes at most one X (Grouping) column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    y = roles.y[1]
    grouping = isempty(roles.x) ? nothing : roles.x[1]
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Recurrence Analysis", dt, roles, sub -> _recurrence_kids(sub, y, grouping, opts, lvl, capture))
    parts = String[_role_call(:Y, [y])]
    haskey(opts, :label) && push!(parts, "Label( :$(Symbol(opts[:label])) )")
    haskey(opts, :cost) && push!(parts, "Cost( :$(Symbol(opts[:cost])) )")
    grouping === nothing || push!(parts, "Grouping( :$grouping )")
    res = capture[]
    if res !== nothing && res.model !== nothing
        fm = String["Model Type( \"$(res.model.label)\" )"]
        se = get(opts, :scale_effects, String[]); sh = get(opts, :shape_effects, String[])
        isempty(se) || push!(fm, "Scale Effects( " * join([":" * string(e) for e in se], ", ") * " )")
        isempty(sh) || push!(fm, "Shape Effects( " * join([":" * string(e) for e in sh], ", ") * " )")
        push!(fm, "Run Model")
        push!(parts, "Fit Model( " * join(fm, ", ") * " )")
    end
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:Recurrence, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :result => res), root;
                          script = [string("Recurrence Analysis( ", join(parts, ", "), " );")])
end

# Reliability Growth ---------------------------------------------------------------

function _growth_kids(sub::DataTable, ys::Vector{Symbol}, opts::Dict{Symbol,Any}, level::Float64, capture::Ref{Any})
    pct = _mv_pct(level)
    model = Symbol(get(opts, :model, :crow_amsaa))
    haskey(_GROWTH_NAMES, model) || throw(ArgumentError("model must be one of " * join(string.(sort!(collect(keys(_GROWTH_NAMES)))), ", ") * "."))
    res = QFStats.reliability_growth(sub, _life_y(ys); event_count = haskey(opts, :event_count) ? Symbol(opts[:event_count]) : nothing,
                                       phase = haskey(opts, :phase) ? Symbol(opts[:phase]) : nothing, model = model,
                                       fixed_lambda = get(opts, :fixed_lambda, nothing), fixed_beta = get(opts, :fixed_beta, nothing),
                                       level = level, gof = get(opts, :gof, true), bootstrap = Int(get(opts, :bootstrap, 2000)),
                                       seed = Int(get(opts, :seed, 1)), interval_size = get(opts, :interval_size, nothing),
                                       cutpoints = get(opts, :cutpoints, nothing))
    capture[] = res
    obs = TableNode(["Time", "Event Count", "Cumulative Events", "Cumulative MTBF", "Fitted Cumulative Events", "Phase"],
                    Any[Any[r.time, r.events, r.cumulative_events, _val(r.cumulative_mtbf), _val(r.fitted_cumulative), r.phase]
                        for r in res.rows])
    kids = ReportNode[OutlineNode("Observed Data", ReportNode[obs,
        PlotNode(PlotSpec(:cumulative_events_plot; data = Dict("time" => [r.time for r in res.rows],
                                                              "cumulative" => [r.cumulative_events for r in res.rows],
                                                              "fitted" => [r.fitted_cumulative for r in res.rows]))),
        PlotNode(PlotSpec(:mtbf_plot; data = Dict("time" => [r.time for r in res.rows],
                                                  "cumulative_mtbf" => [r.cumulative_mtbf for r in res.rows])))])]
    mk = ReportNode[TableNode(["Parameter", "Estimate", "Std Error", "Lower $pct%", "Upper $pct%"],
                              Any[Any["lambda", _val(res.lambda), _val(res.lambda_stderr), _val(res.lambda_lower), _val(res.lambda_upper)],
                                  Any["beta", _val(res.beta), _val(res.beta_stderr), _val(res.beta_lower), _val(res.beta_upper)]])]
    if length(res.phases) > 1
        push!(mk, OutlineNode("Phases", TableNode(["Phase", "Start", "Stop", "Events", "lambda", "beta", "beta Std Error", "beta Lower", "beta Upper"],
            Any[Any[p.name, p.start, p.stop, p.n_events, _val(p.lambda), _val(p.beta), _val(p.beta_stderr), _val(p.beta_lower), _val(p.beta_upper)]
                for p in res.phases])))
    end
    size(res.covariance) == (2, 2) && push!(mk, OutlineNode("Covariance Matrix", _mv_matrix_table([:lambda, :beta], res.covariance)))
    push!(mk, TableNode(["", "Estimate", "Lower $pct%", "Upper $pct%"],
                        Any[Any["Achieved MTBF", _val(res.achieved_mtbf), _val(res.achieved_mtbf_lower), _val(res.achieved_mtbf_upper)]]))
    push!(mk, TableNode(["", "Value"], Any[Any["Reliability Growth Slope", _val(res.growth_slope)],
                                           Any["Number of Events", res.n_events], Any["Start Time", res.start_time],
                                           Any["End Time", res.end_time], Any["Truncation", String(res.truncation)]]))
    if res.gof !== nothing
        push!(mk, OutlineNode("Goodness of Fit", TableNode(["Method", "Statistic", "DF", "Prob"],
            Any[Any[res.gof.method, _val(res.gof.statistic), res.gof.df, _val(res.gof.p)]])))
    end
    isfinite(res.change_point) && push!(mk, TextNode("Change point at $(res.change_point)"))
    if !isempty(res.average_mtbf)
        push!(mk, OutlineNode("Average MTBF", TableNode(["Start", "Stop", "Events", "MTBF"],
            Any[Any[r.start, r.stop, r.events, _val(r.mtbf)] for r in res.average_mtbf])))
    end
    push!(kids, OutlineNode("Models", OutlineNode(res.label, mk)))
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:ReliabilityGrowth}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    1 <= length(roles.y) <= 2 || throw(ArgumentError("Reliability Growth needs one Y (time) column, or two for interval start / end."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Reliability Growth", dt, roles, sub -> _growth_kids(sub, roles.y, opts, lvl, capture))
    model = Symbol(get(opts, :model, :crow_amsaa))
    parts = String["Input Format( Time to Event )", "Time to Event( " * join([":$y" for y in roles.y], ", ") * " )"]
    haskey(opts, :event_count) && push!(parts, "Event Count( :$(Symbol(opts[:event_count])) )")
    haskey(opts, :phase) && push!(parts, "Phase( :$(Symbol(opts[:phase])) )")
    push!(parts, _GROWTH_NAMES[model])
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:ReliabilityGrowth, Dict(:Y => roles.y, :By => roles.by, :result => capture[]), root;
                          script = [string("Reliability Growth( ", join(parts, ", "), " );")])
end

# Degradation ------------------------------------------------------------------------

function _degradation_kids(sub::DataTable, y::Symbol, time::Symbol, opts::Dict{Symbol,Any}, level::Float64, capture::Ref{Any})
    haskey(opts, :label) || throw(ArgumentError("Degradation needs options[:label] (the unit label column)."))
    res = QFStats.degradation(sub, y, time; label = Symbol(opts[:label]), upper_spec = get(opts, :upper_spec, nothing),
                                lower_spec = get(opts, :lower_spec, nothing), censoring_time = get(opts, :censoring_time, nothing),
                                y_scale = get(opts, :y_scale, :linear), time_scale = get(opts, :time_scale, :linear),
                                intercept = get(opts, :intercept, :different), slope = get(opts, :slope, :different),
                                interval = get(opts, :interval, :none), alpha = get(opts, :alpha, 0.05),
                                pooled = get(opts, :pooled, false), application = get(opts, :application, :repeated_measures),
                                stability_alpha = get(opts, :stability_alpha, 0.25), confidence = get(opts, :confidence, level),
                                display_model = get(opts, :display_model, :auto))
    capture[] = res
    rows = Vector{Any}[]
    for p in res.paths
        push!(rows, Any["Intercept[$(res.label)=$(p.unit)]", _val(p.intercept), _val(p.intercept_stderr)])
        push!(rows, Any["Slope[$(res.label)=$(p.unit)]", _val(p.slope), _val(p.slope_stderr)])
    end
    push!(rows, Any["Sigma", _val(res.sigma), missing], Any["Nparm", res.nparm, missing])
    details = Dict{String,Any}("units" => res.units, "fitted" => res.fitted, "rows" => res.rows,
        "times" => column(sub, time).data[res.rows], "observed" => column(sub, y).data[res.rows],
        "labels" => string.(column(sub, Symbol(res.label)).data[res.rows]))
    axes = Dict{String,Any}("upper_spec" => res.upper_spec, "lower_spec" => res.lower_spec,
        "y_scale" => String(res.y_scale), "time_scale" => String(res.time_scale),
        "y" => res.response, "time" => res.time, "label" => res.label)
    if res.stability !== nothing
        details["bands"] = res.stability.bands
        axes["expiration"] = res.stability.expiration
        axes["confidence"] = res.stability.confidence
    end
    kids = ReportNode[PlotNode(PlotSpec(:degradation_plot; data = details, options = axes)),
                      OutlineNode("Model Summary", TableNode(["Parameter", "Estimate", "Std Error"], rows;
                                                             meta = Dict("sse" => res.sse, "df_error" => res.df_error)))]
    if isfinite(res.upper_spec) || isfinite(res.lower_spec)
        push!(kids, OutlineNode("Inverse Prediction", TableNode(["Unit", "Crossing Time", "Lower", "Upper", "Censored", "Limit"],
            Any[Any[p.unit, _val(p.crossing), _val(p.crossing_lower), _val(p.crossing_upper), p.censored ? "Yes" : "", String(p.limit)]
                for p in res.paths])))
    end
    if res.stability !== nothing
        st = res.stability
        crossing = isfinite(st.expiration) ? string(round(st.expiration; digits = 5)) : "not reached"
        sk = ReportNode[TextNode("Recommended at α = $(st.alpha): $(st.recommended). Display: $(st.model)."),
            TextNode("Earliest crossing ($(_cc_num(100 * st.confidence))% one-sided confidence): $crossing " * st.batch),
            TableNode(["Display", "Model", "Earliest Crossing Time", "Batch", "SSE", "Error DF"],
                [Any[model.model == st.model ? "●" : "", model.model, _val(model.expiration), model.batch,
                     model.sse, model.df] for model in st.comparisons]),
            OutlineNode("Model Comparisons", _effect_test_table([st.joint_test, st.intercept_test, st.slope_test]))]
        insert!(kids, 2, OutlineNode("Stability Test", sk))
        push!(kids, OutlineNode("Residuals by Time", PlotNode(PlotSpec(:degradation_plot;
            data = merge(details, Dict("residuals" => res.residuals)), options = axes))))
    end
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:Degradation}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    length(roles.y) == 1 || throw(ArgumentError("Degradation needs exactly one Y column."))
    length(roles.x) == 1 || throw(ArgumentError("Degradation needs exactly one X (Time) column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    y = roles.y[1]; time = roles.x[1]
    isempty(roles.group) || (opts[:label] = only(roles.group))
    haskey(opts, :label) && length(unique([y, time, Symbol(opts[:label])])) != 3 &&
        throw(ArgumentError("Response, time and batch must be distinct columns."))
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Degradation", dt, roles, sub -> _degradation_kids(sub, y, time, opts, lvl, capture))
    app = get(opts, :application, :repeated_measures)
    parts = String[_script_slot(:Y, [y]), _script_slot(:Time, [time]), _script_slot(:Label, [opts[:label]])]
    push!(parts, "Application( $(get(_DEG_APPLICATIONS, app, String(app))) )")
    haskey(opts, :upper_spec) && push!(parts, "Set Upper Spec Limit( $(_cc_num(opts[:upper_spec])) )")
    haskey(opts, :lower_spec) && push!(parts, "Set Lower Spec Limit( $(_cc_num(opts[:lower_spec])) )")
    haskey(opts, :censoring_time) && push!(parts, "Set Censoring Time( $(_cc_num(opts[:censoring_time])) )")
    push!(parts, "Inverse Prediction Interval( $(_DEG_INTERVALS[get(opts, :interval, :none)]) )")
    push!(parts, "Inverse Prediction Alpha( $(_cc_num(get(opts, :alpha, 0.05))) )")
    push!(parts, "Path Specifications( Simple Linear( Select X Scale( \"$(_DEG_SCALE_NAMES[get(opts, :time_scale, :linear)])\" ), " *
                 "Select Y Scale( \"$(_DEG_SCALE_NAMES[get(opts, :y_scale, :linear)])\" ), " *
                 "Slope( $(titlecase(String(get(opts, :slope, :different)))) ), " *
                 "Intercept( $(titlecase(String(get(opts, :intercept, :different)))) ) ) )")
    push!(parts, "Use Pooled MSE for Nonpoolable Model( $(get(opts, :pooled, false) ? 1 : 0) )")
    if app === :stability
        push!(parts, "Stability Alpha( $(get(opts, :stability_alpha, 0.25)) )", "Confidence( $(get(opts, :confidence, lvl)) )",
              "Display Model( $(_script_literal(get(opts, :display_model, :auto))) )")
    end
    isempty(roles.by) || push!(parts, _script_slot(:By, roles.by))
    return AnalysisReport(:Degradation, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :result => capture[]), root;
                          script = [string("Degradation( ", join(parts, ", "), " );")])
end

# Reliability Forecast ----------------------------------------------------------------

function _forecast_kids(sub::DataTable, ys::Vector{Symbol}, freq, opts::Dict{Symbol,Any}, level::Float64, capture::Ref{Any})
    pct = _mv_pct(level)
    format = Symbol(get(opts, :format, :nevada))
    ck = _censor_kw(opts)
    common = (distribution = Symbol(get(opts, :distribution, :weibull)), horizon = Int(get(opts, :horizon, 12)),
              contract = get(opts, :contract, nothing), future_production = Float64[Float64(v) for v in get(opts, :future_production, Float64[])],
              level = level, unit = String(get(opts, :unit, "Month")))
    res = if format === :nevada
        (haskey(opts, :production) && haskey(opts, :timestamp)) ||
            throw(ArgumentError("The Nevada format needs options[:production] and options[:timestamp] columns; the Y role holds the failure count columns."))
        QFStats.reliability_forecast(sub; format = :nevada, production = String(opts[:production]),
                                       timestamp = String(opts[:timestamp]), failures = String[String(y) for y in ys],
                                       interval_censored = get(opts, :interval_censored, true), common...)
    else
        QFStats.reliability_forecast(sub; format = :time_to_event, time_to_event = _life_y(ys), censor = ck.censor,
                                       censor_code = ck.censor_code, freq = freq, common...)
    end
    capture[] = res
    kids = ReportNode[OutlineNode("Observed Data", TableNode(["", "Value"],
        Any[Any["Units", _val(res.n_units)], Any["Failed", _val(res.n_failed)], Any["At Risk", _val(res.n_at_risk)],
            Any["Cutoff", res.cutoff_label], Any["Life Time Unit", res.unit]]))]
    if !isempty(res.life.fits)
        fit = res.life.fits[1]
        push!(kids, OutlineNode("Life Distribution", OutlineNode("Parametric Estimate - $(fit.label)",
                                                                 _life_fit_nodes(fit, pct; profilers = false))))
    end
    frows = Vector{Any}[Any[r.period, r.label, _val(r.existing_risk), _val(r.future_risk), _val(r.expected), _val(r.cumulative), _val(r.stderr)]
                        for r in res.rows]
    push!(kids, OutlineNode("Forecast", ReportNode[
        PlotNode(PlotSpec(:forecast_plot; data = Dict("period" => [r.period for r in res.rows], "expected" => [r.expected for r in res.rows],
                                                      "cumulative" => [r.cumulative for r in res.rows]))),
        TableNode(["Period", "Label", "Existing Risk", "Future Risk", "Expected Failures", "Cumulative", "Std Error"], frows;
                  meta = Dict("contract_length" => res.contract_length))]))
    append!(kids, _warning_nodes(res.warnings))
    return kids
end

function _run(::Val{:ReliabilityForecast}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    isempty(roles.y) && throw(ArgumentError("Reliability Forecast needs Y columns (failure counts for the Nevada format, the time to event otherwise)."))
    length(roles.freq) <= 1 || throw(ArgumentError("Reliability Forecast takes at most one Freq column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    capture = Ref{Any}(nothing)
    root = _mv_by_root("Reliability Forecast", dt, roles, sub -> _forecast_kids(sub, roles.y, freq, opts, lvl, capture))
    format = Symbol(get(opts, :format, :nevada))
    parts = String[]
    if format === :nevada
        push!(parts, "Input Format( Nevada )")
        haskey(opts, :production) && push!(parts, "Production Count( :$(Symbol(opts[:production])) )")
        haskey(opts, :timestamp) && push!(parts, "Timestamp( :$(Symbol(opts[:timestamp])) )")
        push!(parts, "Failure Count( " * join([":$y" for y in roles.y], ", ") * " )")
        push!(parts, "Interval Censored Failure( $(get(opts, :interval_censored, true) ? 1 : 0) )")
    else
        push!(parts, "Input Format( Time to Event )", "Time to Event( " * join([":$y" for y in roles.y], ", ") * " )")
        append!(parts, _censor_parts(opts))
        isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    end
    push!(parts, "Life Time Unit( $(String(get(opts, :unit, "Month"))) )")
    fc = String["Distribution( $(_life_label(Symbol(get(opts, :distribution, :weibull)))) )",
                "Forecast To( $(Int(get(opts, :horizon, 12))) )"]
    haskey(opts, :contract) && push!(fc, "Contract( $(_cc_num(opts[:contract])), $(String(get(opts, :unit, "Month"))) )")
    push!(parts, "Forecast( " * join(fc, ", ") * " )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return AnalysisReport(:ReliabilityForecast, Dict(:Y => roles.y, :Freq => roles.freq, :By => roles.by, :result => capture[]),
                          root; script = [string("Reliability Forecast( ", join(parts, ", "), " );")])
end

# Cumulative Damage, Fatigue Model, Repeated Measures & Destructive Degradation

function _run(::Val{:CumulativeDamage}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    rep = _run(Val(:FitLifeByX), dt, roles; options = options)
    return AnalysisReport(:CumulativeDamage, rep.input,
                          OutlineNode("Cumulative Damage", rep.root.children);
                          script = [string("Cumulative Damage( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:FatigueModel}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Fatigue Model requires one Cycles-to-Failure (Y) and one Stress (X) column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Fatigue Model X and Y columns must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = [i for i in 1:n_rows(sub) if let x = column(sub, roles.x[1]).data[i], y = column(sub, roles.y[1]).data[i]
                    x isa Real && y isa Real && isfinite(x) && isfinite(y) && x > 0 && y > 0 end]
        length(keep) >= 3 || throw(ArgumentError("Fatigue Model requires at least 3 positive (Stress, Cycles) rows."))
        s_val = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        n_val = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        log_dt = DataTable("LogSN"; columns = [Column("logS", log10.(s_val)), Column("logN", log10.(n_val))])
        fit = QFStats.fit_linear(log_dt, :logN, [:logS])
        a, b = fit.estimate[1], fit.estimate[2]
        gx = collect(range(minimum(s_val), maximum(s_val); length = 80))
        gy = Float64[10.0^(a + b * log10(v)) for v in gx]
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => s_val, "y" => n_val, "gx" => gx,
                        "curve_names" => String["Basquin S-N Curve"], "curves" => Vector{Float64}[gy]),
            options = Dict("xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
                           "title" => "Fatigue S-N Model: log10(N) = $(round(a; digits=3)) + $(round(b; digits=3))*log10(S)")))
        tab = TableNode(["Parameter", "Estimate"], Any[
            Any["Intercept (log10 C)", a], Any["Basquin Slope (-m)", b],
            Any["R-Square (log-log)", fit.r2], Any["RMSE (log10 N)", fit.rmse], Any["Observations (N)", length(keep)],
        ])
        kids = ReportNode[plot, OutlineNode("Basquin S-N Fit", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Fatigue Model " * suffix, kids))
    end
    return AnalysisReport(:FatigueModel, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Fatigue Model", children);
                          script = [string("Fatigue Model( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:RepeatedMeasuresDegradation}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    if !haskey(opts, :label) && !isempty(roles.group)
        opts[:label] = roles.group[1]
    end
    opts[:application] = :repeated_measures
    rep = _run(Val(:Degradation), dt, RoleSpec(y = roles.y, x = roles.x, by = roles.by); options = opts)
    return AnalysisReport(:RepeatedMeasuresDegradation, rep.input,
                          OutlineNode("Repeated Measures Degradation", rep.root.children);
                          script = [string("Repeated Measures Degradation( ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:DestructiveDegradation}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Destructive Degradation requires one continuous Y and one Time (X) column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Destructive Degradation X and Y columns must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.x[1], roles.y[1]])
        length(keep) >= 3 || throw(ArgumentError("Destructive Degradation requires at least 3 complete rows."))
        t_val = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        y_val = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        fit = QFStats.fit_linear(sub, roles.y[1], [roles.x[1]])
        a, b = fit.estimate[1], fit.estimate[2]
        res_dist = Distributions.fit_mle(Distributions.Normal, y_val .- (a .+ b .* t_val))
        gx = collect(range(minimum(t_val), maximum(t_val); length = 80))
        gy = a .+ b .* gx
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => t_val, "y" => y_val, "gx" => gx,
                        "curve_names" => String["Mean Path", "+2σ", "-2σ"],
                        "curves" => Vector{Float64}[gy, gy .+ 2 * res_dist.σ, gy .- 2 * res_dist.σ]),
            options = Dict("xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
                           "title" => "Destructive Degradation: $(roles.y[1]) vs $(roles.x[1])")))
        tab = TableNode(["Parameter", "Estimate"], Any[
            Any["Intercept (μ0)", a], Any["Degradation Rate (Slope)", b],
            Any["Residual Sigma (Normal MLE)", res_dist.σ],
            Any["R-Square", fit.r2], Any["Observations (N)", length(keep)],
        ])
        kids = ReportNode[plot, OutlineNode("Destructive Degradation Fit", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Destructive Degradation " * suffix, kids))
    end
    return AnalysisReport(:DestructiveDegradation, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Destructive Degradation", children);
                          script = [string("Destructive Degradation( ", join(roles_script(roles), ", "), " );")])
end
