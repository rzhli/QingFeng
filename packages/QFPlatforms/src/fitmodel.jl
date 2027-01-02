# ---------------------------------------------------------------------------
# Fit Model platform — personalities Standard Least Squares, Nominal Logistic,
# Ordinal Logistic, Generalized Linear Model, Parametric Survival and
# Proportional Hazard.
#
# Observed (string table, sample-table scripts): `Fit Model( Y( :y ),
# Effects( :a, :b, :a * :b, :x & RS ), Personality( "Standard Least Squares" |
# "Nominal Logistic" | "Ordinal Logistic" | "Generalized Linear Model" |
# "Parametric Survival" | "Proportional Hazard" ), Censor( :c ), Distribution(
# Weibull ), GLM Distribution( "Poisson" ), Link Function( "Log" ), Freq( :f ),
# Center Polynomials( 0 ), No Intercept, Run( Likelihood Ratio Tests( 1 ),
# Wald Tests( 0 ) ) )`; report titles Response <y>, Summary of Fit, Analysis
# of Variance, Lack Of Fit, Parameter Estimates (Zeroed / Biased flags),
# Effect Tests, Effect Summary (LogWorth, FDR LogWorth), Sequential (Type 1)
# Tests, Expanded Estimates, Effect Details with Least Squares Means Table
# (Least Sq Mean, Std Error, Mean) and LSMeans Differences Student's t /
# Tukey HSD, Press; Nominal / Ordinal Logistic Fit for <y>, Whole Model Test,
# Effect Likelihood Ratio Tests, Effect Wald Tests, Odds Ratios (Unit, Range);
# Generalized Linear Model Fit, Goodness Of Fit Statistic, Overdispersion;
# Parametric Survival Fit; Proportional Hazards Fit, Risk Ratios, Baseline
# Survival at mean. Generalized Regression, Mixed Model, Manova, Stepwise,
# Partial Least Squares, Loglinear Variance and Response Screening are not
# implemented. SLS reports carry inline Actual by Predicted / Residual by
# Predicted / effect leverage plots for the graphics and desktop layers.
# ---------------------------------------------------------------------------

const _PERSONALITIES = Dict{Symbol,String}(
    :standard_least_squares => "Standard Least Squares", :nominal_logistic => "Nominal Logistic",
    :ordinal_logistic => "Ordinal Logistic", :generalized_linear_model => "Generalized Linear Model",
    :parametric_survival => "Parametric Survival", :proportional_hazard => "Proportional Hazard",
    :stepwise => "Stepwise", :manova => "Manova")

const _SURVIVAL_NAMES = Dict{Symbol,String}(
    :weibull => "Weibull", :lognormal => "Lognormal", :exponential => "Exponential", :frechet => "Frechet",
    :loglogistic => "Loglogistic", :normal => "Normal", :sev => "SEV", :logistic => "Logistic", :lev => "LEV")
const _GLM_NAMES = Dict{Symbol,String}(:normal => "Normal", :binomial => "Binomial", :poisson => "Poisson",
                                       :exponential => "Exponential")
const _LINK_NAMES = Dict{Symbol,String}(:identity => "Identity", :logit => "Logit", :log => "Log", :probit => "Probit",
                                        :reciprocal => "Reciprocal", :power => "Power", :cloglog => "Complementary Log-Log")

# Script form of an effect: `:a * :b`, `:b[ :a ]`, `:x & RS`.
function _effect_column_script(name)
    s = String(name)
    return occursin(r"[*&\[\],\"\\]", s) ? ":\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"") * "\"n" : ":" * s
end

function _effect_script(e::Effect)
    s = join(_effect_column_script.(e.terms), " * ")
    isempty(e.nest) || (s *= "[ " * join(_effect_column_script.(e.nest), ", ") * " ]")
    for a in e.attributes
        s *= a === :rs ? " & RS" : a === :random ? " & Random" : a === :mixture ? " & Mixture" : ""
    end
    return s
end

_chisq_table(tests, statname::String) =
    TableNode(["Source", "Nparm", "DF", statname, "Prob>ChiSq"],
              Any[Any[t.source, t.nparm, t.df, t.chisq, t.p] for t in tests])

# The four tables of a means comparison (shared with Fit Y by X).
function _comparison_nodes(mc)
    q = TableNode(["Confidence Quantile", "Alpha"], Any[Any[mc.quantile, mc.alpha]];
                  meta = Dict("quantile_name" => mc.quantile_name))
    lsd = TableNode(vcat(["Abs(Dif)-LSD"], mc.levels[mc.order]),
                    Any[vcat(Any[mc.levels[mc.order[i]]], Any[mc.threshold[mc.order[i], mc.order[j]] for j in eachindex(mc.order)])
                        for i in eachindex(mc.order)])
    letters = TableNode(["Level", "", "Mean"],
                        Any[Any[mc.levels[mc.order[i]], mc.letters[mc.order[i]], mc.means[mc.order[i]]] for i in eachindex(mc.order)])
    ordered = sort(mc.comparisons; by = c -> -abs(c.difference))
    diffs = TableNode(["Level", "- Level", "Difference", "Std Err Dif", "Lower CL", "Upper CL", "p-Value"],
                      Any[Any[mc.levels[c.i], mc.levels[c.j], c.difference, c.se, c.lower, c.upper, c.pvalue] for c in ordered])
    return ReportNode[q, OutlineNode("LSD Threshold Matrix", lsd), OutlineNode("Connecting Letters Report", letters),
                      OutlineNode("Ordered Differences Report", diffs)]
end

# Summary of Fit, Lack Of Fit, Analysis of Variance and Parameter Estimates of a
# least-squares fit (shared with the Bivariate fits).
function _sls_core_nodes(res, level::Float64; intervals::Bool = false, vif::Bool = false,
                         parameter_power::Bool = false, uncoded::Bool = false)
    pct = @sprintf("%g", 100level)
    nodes = ReportNode[OutlineNode("Summary of Fit", TableNode(["Statistic", "Value"],
        Any[Any["RSquare", res.rsquare], Any["RSquare Adj", res.adj_rsquare], Any["Root Mean Square Error", res.rmse],
            Any["Mean of Response", res.mean_response], Any["Observations (or Sum Wgts)", res.n],
            Any["AICc", res.aicc], Any["BIC", res.bic]];
        meta = Dict("presentation" => "fit_summary")))]
    push!(nodes, OutlineNode("Analysis of Variance", TableNode(
        ["Source", "DF", "Sum of Squares", "Mean Square", "F Ratio", "Prob > F"],
        Any[Any["Model", res.df_model, res.ss_model, res.ms_model, res.f, res.p],
            Any["Error", res.df_error, res.ss_error, res.ms_error, missing, missing],
            Any["C. Total", res.df_total, res.ss_total, missing, missing, missing]])))
    if res.lack_of_fit !== nothing
        l = res.lack_of_fit
        push!(nodes, OutlineNode("Lack Of Fit", TableNode(
            ["Source", "DF", "Sum of Squares", "Mean Square", "F Ratio", "Prob > F"],
            Any[Any["Lack Of Fit", l.df_lof, l.ss_lof, l.ms_lof, l.f, l.p],
                Any["Pure Error", l.df_pure, l.ss_pure, l.ms_pure, missing, missing],
                Any["Total Error", l.df_total, l.ss_total, missing, missing, missing]];
            meta = Dict("max_rsq" => l.max_rsq))))
    end
    show_uncoded = uncoded && length(res.uncoded_estimate) == length(res.terms)
    cols = ["Term", "Estimate", "Std Error", "t Ratio", "Prob>|t|"]
    intervals && append!(cols, ["Lower $(pct)%", "Upper $(pct)%"])
    vif && push!(cols, "VIF")
    show_uncoded && push!(cols, "Uncoded Estimate")
    parameter_power && append!(cols, ["LSV0.05", "LSN0.05", "AdjPower0.05"])
    shown(x) = isnan(x) ? missing : x
    rows = Any[]
    for i in eachindex(res.terms)
        term = res.zeroed[i] ? res.terms[i] * " Zeroed" : res.terms[i]
        r = Any[term, res.estimate[i], res.stderr[i], res.tstat[i], res.pvalue[i]]
        intervals && append!(r, Any[res.ci_low[i], res.ci_high[i]])
        vif && push!(r, shown(res.vif[i]))
        show_uncoded && push!(r, shown(res.uncoded_estimate[i]))
        parameter_power && append!(r, Any[shown(res.lsv[i]), shown(res.lsn[i]), shown(res.adj_power[i])])
        push!(rows, r)
    end
    push!(nodes, OutlineNode("Parameter Estimates", TableNode(cols, rows; meta = Dict("zeroed" => res.zeroed))))
    return nodes
end

_effect_test_table(tests) = TableNode(["Source", "Nparm", "DF", "Sum of Squares", "F Ratio", "Prob > F"],
                                      Any[Any[t.source, t.nparm, t.df, t.ss, t.f, t.p] for t in tests])

# Standard Least Squares ---------------------------------------------------------------------

# The leverage confidence curves combine the mean's one-parameter interval
# with the tested effect's F interval. For a one-parameter effect sqrt(F(1,dfe))
# equals the two-sided t quantile. In the whole-model plot the slope component
# uses the entire model df, while the uncertainty at the mean stays t*RMSE/√n.
function _sls_plot_data(res, x, y; center_x, slope, ss_x, df, p)
    xmin, xmax = extrema(x)
    pad = max((xmax - xmin) * 0.08, eps(max(abs(xmin), abs(xmax), 1.0)) * 16)
    curve_x = collect(range(xmin - pad, xmax + pad; length = 121))
    curve_y = res.mean_response .+ slope .* (curve_x .- center_x)
    critical = df > 0 && res.df_error > 0 ? sqrt(df * quantile(FDist(df, res.df_error), res.level)) : NaN
    mean_critical = res.df_error > 0 ? quantile(TDist(res.df_error), (1 + res.level) / 2) : NaN
    half = ss_x > 0 && isfinite(critical) ?
        sqrt.(res.ms_error .* (mean_critical^2 / res.n .+ critical^2 .* (curve_x .- center_x).^2 ./ ss_x)) :
        fill(NaN, length(curve_x))
    return Dict{String,Any}("x" => x, "actual" => y, "rows" => res.rows,
        "curve_x" => curve_x, "curve_y" => curve_y,
        "lower" => curve_y .- half, "upper" => curve_y .+ half,
        "mean_response" => res.mean_response, "center_x" => center_x,
        "slope" => slope, "ss_x" => ss_x, "df" => df, "df_error" => res.df_error,
        "level" => res.level, "p" => p)
end

function _sls_row_styles!(data, dt, rows)
    data["hidden"] = collect(dt.row_states.hidden[rows])
    data["colors"] = Int.(dt.row_states.color[rows])
    data["markers"] = Int.(dt.row_states.marker[rows])
    return data
end

function _sls_report_with_fit(dt::DataTable, y::Symbol, effects::Vector{String}, opts::Dict{Symbol,Any}, level::Float64)
    res = QFStats.fit_model(dt, y, effects; level = level, center_polynomials = get(opts, :center_polynomials, true))
    actual = res.fitted .+ res.residuals
    uprop = get_property(column(dt, y), Units)
    units = uprop !== nothing ? uprop.text : ""
    y_disp = isempty(units) ? string(y) : "$(y) ($(units))"
    common = Dict{String,Any}("y" => y_disp, "compact_report" => true, "language" => get(opts, :language, "en"))
    adata = _sls_plot_data(res, res.fitted, actual; center_x = res.mean_response,
        slope = 1.0, ss_x = sum(abs2, res.fitted .- res.mean_response), df = res.df_model, p = res.p)
    adata["fitted"] = res.fitted
    adata["rmse"] = res.rmse
    adata["rsquare"] = res.rsquare
    _sls_row_styles!(adata, dt, res.rows)
    effect_indices = [r.effect_index for r in res.effect_summary]
    effect_terms = [String.(res.effects[i].terms) for i in effect_indices]
    emphasis = Symbol(lowercase(string(get(opts, :emphasis, :effect_leverage))))
    has_coding = any(c -> res.design.infos[c].continuous && get_property(column(dt, c), Coding) !== nothing, res.design.used)
    show_uncoded = get(opts, :uncoded_estimates, has_coding)
    kids = ReportNode[OutlineNode("Effect Summary", TableNode(["Source", "LogWorth", "FDR LogWorth", "PValue", "FDR PValue"],
        Any[Any[r.source, r.logworth, r.fdr_logworth, r.pvalue, r.fdr_pvalue] for r in res.effect_summary];
        meta = Dict("presentation" => "effect_summary", "effect_terms" => effect_terms,
                    "effect_indices" => effect_indices, "response" => string(y)))),
        OutlineNode("Actual by Predicted Plot", PlotNode(PlotSpec(:actual_by_predicted; data = adata, options = common)))]
    append!(kids, _sls_core_nodes(res, level; intervals = get(opts, :confidence_intervals, false),
                                  vif = get(opts, :vif, false), parameter_power = get(opts, :parameter_power, false),
                                  uncoded = show_uncoded))
    push!(kids, OutlineNode("Effect Tests", _effect_test_table(res.effect_tests)))
    if emphasis !== :minimal_report
        rdata = _sls_row_styles!(Dict{String,Any}("fitted" => res.fitted, "residuals" => res.residuals), dt, res.rows)
        push!(kids, OutlineNode("Residual by Predicted Plot", PlotNode(PlotSpec(:residual_by_predicted; data = rdata, options = common))))
        if get(opts, :residual_by_row, false)
            rrdata = _sls_row_styles!(Dict{String,Any}("rows" => res.rows, "residuals" => res.residuals), dt, res.rows)
            push!(kids, OutlineNode("Residual by Row Plot", PlotNode(PlotSpec(:residual_by_row; data = rrdata, options = common))))
        end
        if get(opts, :studentized_residuals, true) && res.df_error > 1 && !isempty(res.externally_studentized)
            alpha = 1.0 - level
            td = TDist(res.df_error - 1)
            indiv_lim = quantile(td, 1.0 - alpha / 2)
            bonf_lim = quantile(td, 1.0 - alpha / (2 * max(res.n, 1)))
            sdata = _sls_row_styles!(Dict{String,Any}(
                "rows" => res.rows, "values" => res.externally_studentized,
                "indiv_limit" => indiv_lim, "bonferroni_limit" => bonf_lim), dt, res.rows)
            zh = get(opts, :language, "en") == "zh-CN"
            cap = zh ? "具有 95% 联合限值的外部学生化残差 (Bonferroni) 以红色显示，单值的限值以绿色显示。" :
                       "Externally studentized residuals with 95% simultaneous limits (Bonferroni) in red, individual limits in green."
            push!(kids, OutlineNode("Studentized Residuals", ReportNode[
                PlotNode(PlotSpec(:studentized_residuals; data = sdata, options = common)),
                TextNode(cap),
            ]))
        end
    end
    if res.response_surface !== nothing
        rs = res.response_surface
        k = length(rs.factors)
        fnames = String[string(f) for f in rs.factors]
        coef_cols = vcat(["Coef"], fnames, [string(y)])
        coef_rows = Any[]
        for i in 1:k
            r = Any[fnames[i]]
            for j in 1:k
                push!(r, j < i ? missing : rs.quadratic[i, j])
            end
            push!(r, rs.linear[i])
            push!(coef_rows, r)
        end
        rs_children = ReportNode[
            TableNode(coef_cols, coef_rows; meta = Dict("presentation" => "rs_coef")),
        ]
        sol_children = ReportNode[]
        if rs.singular
            push!(sol_children, TextNode("Solution is singular (degenerate response surface)."))
        else
            push!(sol_children, TableNode(["Variable", "Critical Value"],
                Any[Any[fnames[i], rs.critical_values[i]] for i in 1:k]))
            push!(sol_children, TextNode("Solution is a $(rs.solution_type)"))
            rs.outside_range && push!(sol_children, TextNode("Critical values outside data range"))
            push!(sol_children, TextNode(@sprintf("Predicted Value at Solution   %.5f", rs.predicted_at_solution)))
        end
        push!(rs_children, OutlineNode("Solution", sol_children))
        ev_cols = vcat(["Eigenvalues and Eigenvectors"], ["EV$j" for j in 1:k])
        ev_rows = Any[vcat(Any["Eigenvalue"], Any[rs.eigenvalues[j] for j in 1:k])]
        for i in 1:k
            push!(ev_rows, vcat(Any[fnames[i]], Any[rs.eigenvectors[i, j] for j in 1:k]))
        end
        push!(rs_children, OutlineNode("Canonical Curvature", TableNode(ev_cols, ev_rows;
            meta = Dict("presentation" => "canonical_curvature"))))
        push!(kids, OutlineNode("Response Surface", rs_children))
    end
    if get(opts, :correlation_of_estimates, false)
        keep = findall(!, res.zeroed)
        cov = res.design.cov
        sd = Float64[sqrt(max(cov[j, j], 0.0)) for j in keep]
        push!(kids, OutlineNode("Correlation of Estimates", TableNode(vcat(["Corr"], res.terms[keep]),
            Any[vcat(Any[res.terms[j]], Any[cov[j, k] / (sd[a] * sd[b]) for (b, k) in enumerate(keep)])
                for (a, j) in enumerate(keep)];
            meta = Dict("presentation" => "corr_matrix"))))
    end
    if emphasis !== :minimal_report && get(opts, :residual_normal_quantile, false) && length(res.residuals) >= 3
        ord = sortperm(res.residuals)
        n_r = length(ord)
        r_sorted = Float64[res.residuals[i] for i in ord]
        rows_sorted = Int[res.rows[i] for i in ord]
        nd = Normal()
        probs = Float64[(i - 0.5) / n_r for i in 1:n_r]
        zs = Float64[quantile(nd, p) for p in probs]
        mu_r = mean(r_sorted)
        sd_r = std(r_sorted; corrected = true)
        tick_probs = [0.01, 0.02, 0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.95, 0.98, 0.99]
        tick_z = Float64[quantile(nd, p) for p in tick_probs]
        tick_labels = String[@sprintf("%g", p) for p in tick_probs]
        cx = collect(range(first(tick_z), last(tick_z); length = 121))
        cy = mu_r .+ sd_r .* cx
        # Pointwise 95% normal quantile confidence envelope (order-statistic SE)
        half = Float64[]
        zcrit = quantile(nd, 0.975)
        for zval in cx
            pv = cdf(nd, zval)
            fv = pdf(nd, zval)
            se_z = fv > 1e-9 ? sqrt(pv * (1.0 - pv) / n_r) / fv : NaN
            push!(half, isfinite(se_z) ? zcrit * sd_r * se_z : NaN)
        end
        nqdata = _sls_row_styles!(Dict{String,Any}(
            "quantiles" => zs,
            "residuals" => r_sorted,
            "curve_x" => cx,
            "curve_y" => cy,
            "lower" => cy .- half,
            "upper" => cy .+ half,
            "tick_z" => tick_z,
            "tick_labels" => tick_labels,
        ), dt, rows_sorted)
        push!(kids, OutlineNode("Residual Normal Quantile Plot", PlotNode(PlotSpec(:residual_normal_quantile; data = nqdata, options = common))))
    end
    get(opts, :sequential_tests, false) && push!(kids, OutlineNode("Sequential (Type 1) Tests", _effect_test_table(res.sequential_tests)))
    get(opts, :expanded_estimates, false) && push!(kids, OutlineNode("Expanded Estimates", TableNode(
        ["Term", "Estimate", "Std Error", "t Ratio", "Prob>|t|"],
        Any[Any[e.term, e.estimate, e.stderr, e.tstat, e.pvalue] for e in res.expanded])))
    if get(opts, :press, false)
        press_rsq = (isfinite(res.press) && res.ss_total > 0) ? 1.0 - res.press / res.ss_total : NaN
        push!(kids, OutlineNode("Press", TableNode(
            ["Residual", "SSE", "RMSE", "RSquare"],
            Any[
                Any["Press", res.press, res.press_rmse, press_rsq],
                Any["Ordinary", res.ss_error, res.rmse, res.rsquare],
            ])))
    end
    get(opts, :durbin_watson, false) && push!(kids, OutlineNode("Durbin-Watson", TableNode(
        ["Durbin-Watson", "Number of Obs.", "AutoCorrelation", "Prob<DW"],
        Any[Any[res.durbin_watson, res.n, res.autocorrelation, isfinite(res.durbin_watson_p) ? res.durbin_watson_p : missing]])))
    if get(opts, :validation_comparison, false)
        vrows = get(opts, :validation_rows, nothing)
        vover = get(opts, :nominal_overrides, Dict{Symbol,Any}())
        v = QFStats.validate_fit(res, dt; rows = vrows, level = level, nominal_overrides = vover)
        if !isempty(v.entries)
            pct = @sprintf("%g", 100 * v.level)
            id_col = has_column(dt, :Bioreactor) ? column(dt, :Bioreactor).data : nothing
            v_tbl_rows = Any[]
            for e in v.entries
                row_lbl = id_col === nothing ? string(e.row) : string(id_col[e.row])
                push!(v_tbl_rows, Any[
                    row_lbl, _val(e.actual), _val(e.predicted), _val(e.residual),
                    _val(e.ci_low), _val(e.ci_high), _val(e.pi_low), _val(e.pi_high),
                    e.in_ci ? "Yes" : "No", e.in_pi ? "Yes" : "No",
                ])
            end
            sum_tbl = TableNode(["Statistic", "Value"], Any[
                Any["Validation Runs (N)", v.n],
                Any["RMSEP", _val(v.rmsep)],
                Any["MAE", _val(v.mae)],
                Any["Mean Bias", _val(v.bias)],
                Any["$(pct)% CI Coverage", _val(v.ci_coverage)],
                Any["$(pct)% PI Coverage", _val(v.pi_coverage)],
            ])
            id_hdr = id_col === nothing ? "Row" : "Bioreactor"
            detail_tbl = TableNode(
                [id_hdr, "Actual", "Predicted", "Residual",
                 "Lower $(pct)% CI", "Upper $(pct)% CI",
                 "Lower $(pct)% PI", "Upper $(pct)% PI",
                 "In CI", "In PI"], v_tbl_rows)
            push!(kids, OutlineNode("Validation Set Comparison", ReportNode[detail_tbl, sum_tbl]))
        end
    end
    lsm = get(opts, :lsmeans, false)
    if lsm !== false
        wanted = lsm === true ? [lab for (i, lab) in enumerate(res.effect_labels)
                                 if all(!res.design.infos[t].continuous for t in res.effects[i].terms)] :
                 String[string(l) for l in (lsm isa AbstractVector ? lsm : [lsm])]
        details = ReportNode[]
        diffm = get(opts, :lsmeans_differences, nothing)
        for lab in wanted
            t = QFStats.lsmeans(res, lab)
            dk = ReportNode[OutlineNode("Least Squares Means Table", TableNode(["Level", "Least Sq Mean", "Std Error", "Mean"],
                Any[Any[t.levels[i], t.lsmean[i], t.stderr[i], t.mean[i]] for i in eachindex(t.levels)]))]
            if diffm !== nothing
                m = Symbol(diffm)
                mc = QFStats.lsmeans_differences(res, lab; method = m, alpha = 1 - level)
                push!(dk, OutlineNode(m === :tukey ? "LSMeans Differences Tukey HSD" : "LSMeans Differences Student's t",
                                      _comparison_nodes(mc)))
            end
            push!(details, OutlineNode(lab, dk))
        end
        isempty(details) || push!(kids, OutlineNode("Effect Details", details))
    end
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    pending = get(opts, :not_drawn, String[])
    isempty(pending) || push!(kids, TextNode("Requested by the script but not drawn yet: " * join(pending, ", ") * "."))
    response_kids = ReportNode[OutlineNode("Whole Model", kids; meta = Dict("layout" => "whole_model"))]
    if emphasis === :effect_leverage
        ymin, ymax = extrema(actual)
        ypad = max((ymax - ymin) * .05, .05)
        for lev in res.effect_leverage
            pdata = _sls_plot_data(res, lev.x, lev.y; center_x = lev.center_x,
                slope = lev.slope, ss_x = lev.ss_x, df = lev.df, p = lev.p)
            _sls_row_styles!(pdata, dt, res.rows)
            popts = merge(common, Dict("effect" => lev.source, "ylimits" => [ymin - ypad, ymax + ypad]))
            push!(response_kids, OutlineNode(lev.source,
                OutlineNode("Leverage Plot", PlotNode(PlotSpec(:effect_leverage; data = pdata, options = popts)));
                meta = Dict("layout" => "fit_effect", "effect" => lev.source)))
        end
    end
    rmeta = Dict{String,Any}("layout" => "fit_response", "response" => string(y))
    get(opts, :response_closed, false) && (rmeta["default_open"] = false)
    return OutlineNode("Response $y", response_kids; meta = rmeta), res
end

_sls_report(dt::DataTable, y::Symbol, effects::Vector{String}, opts::Dict{Symbol,Any}, level::Float64) =
    _sls_report_with_fit(dt, y, effects, opts, level)[1]

# Logistic personalities -----------------------------------------------------------------------
function _logistic_personality_report(dt::DataTable, y::Symbol, effects::Vector{String}, personality::Symbol,
                                      freq, opts::Dict{Symbol,Any}, level::Float64)
    res = QFStats.fit_logistic(dt, y, effects; personality = personality === :nominal_logistic ? :nominal : :ordinal,
                                 freq = freq, level = level, center_polynomials = get(opts, :center_polynomials, true))
    pct = @sprintf("%g", 100level)
    kids = ReportNode[OutlineNode("Whole Model Test", ReportNode[
        TableNode(["Model", "-LogLikelihood", "DF", "ChiSquare", "Prob>ChiSq"],
                  Any[Any["Difference", res.neg_ll_reduced - res.neg_ll_full, res.df, res.chisq, res.p],
                      Any["Full", res.neg_ll_full, missing, missing, missing],
                      Any["Reduced", res.neg_ll_reduced, missing, missing, missing]]),
        TableNode(["Statistic", "Value"], Any[Any["RSquare (U)", res.rsquare_u], Any["AICc", res.aicc], Any["BIC", res.bic],
                                              Any["Observations (or Sum Wgts)", res.n]])])]
    if res.lack_of_fit !== nothing
        l = res.lack_of_fit
        push!(kids, OutlineNode("Lack Of Fit", TableNode(["Source", "DF", "-LogLikelihood", "ChiSquare", "Prob>ChiSq"],
            Any[Any["Lack Of Fit", l.df, l.neg_ll_lof, l.chisq, l.p], Any["Saturated", missing, l.neg_ll_saturated, missing, missing],
                Any["Fitted", missing, l.neg_ll_fitted, missing, missing]])))
    end
    intervals = get(opts, :confidence_intervals, false)
    cols = ["Term", "Estimate", "Std Error", "ChiSquare", "Prob>ChiSq"]
    intervals && append!(cols, ["Lower $(pct)%", "Upper $(pct)%"])
    rows = Any[]
    for p in res.parameters
        r = Any[(isempty(p.block) ? "" : p.block * ": ") * p.term, p.estimate, p.stderr, p.chisq, p.pvalue]
        intervals && append!(r, Any[p.lower, p.upper])
        push!(rows, r)
    end
    push!(kids, OutlineNode("Parameter Estimates", TableNode(cols, rows)))
    get(opts, :likelihood_ratio_tests, true) && push!(kids, OutlineNode("Effect Likelihood Ratio Tests", _chisq_table(res.lr_tests, "L-R ChiSquare")))
    get(opts, :wald_tests, false) && push!(kids, OutlineNode("Effect Wald Tests", _chisq_table(res.wald_tests, "Wald ChiSquare")))
    if get(opts, :odds_ratios, true) && !isempty(res.odds_ratios)
        unit = TableNode(["Term", "Odds Ratio", "Lower $(pct)%", "Upper $(pct)%"],
                         Any[Any[o.term, o.unit, o.unit_lower, o.unit_upper] for o in res.odds_ratios])
        rng = TableNode(["Term", "Odds Ratio", "Lower $(pct)%", "Upper $(pct)%"],
                        Any[Any[o.term, o.range, o.range_lower, o.range_upper] for o in res.odds_ratios])
        push!(kids, OutlineNode("Odds Ratios", ReportNode[OutlineNode("Unit Odds Ratios", unit), OutlineNode("Range Odds Ratios", rng)]))
    end
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    return OutlineNode((personality === :nominal_logistic ? "Nominal" : "Ordinal") * " Logistic Fit for $y", kids)
end

# Generalized Linear Model -----------------------------------------------------------------------
function _glm_report(dt::DataTable, y::Symbol, effects::Vector{String}, freq, opts::Dict{Symbol,Any}, level::Float64)
    dist = Symbol(get(opts, :glm_distribution, :normal))
    link = Symbol(get(opts, :link, :auto))
    kw = Dict{Symbol,Any}(:distribution => dist, :link => link, :level => level,
                          :overdispersion => get(opts, :overdispersion, false))
    freq === nothing || (kw[:freq] = freq)
    haskey(opts, :offset) && (kw[:offset] = opts[:offset])
    haskey(opts, :power) && (kw[:power] = opts[:power])
    res = QFStats.fit_glm(dt, y, effects; kw...)
    pct = @sprintf("%g", 100level)
    kids = ReportNode[TextNode(@sprintf("Response: %s   Distribution: %s   Link: %s   Observations (or Sum Wgts): %g",
                                        string(y), get(_GLM_NAMES, res.distribution, string(res.distribution)),
                                        get(_LINK_NAMES, res.link, string(res.link)), res.n))]
    whole = ReportNode[TableNode(["Model", "-LogLikelihood", "L-R ChiSquare", "DF", "Prob>ChiSq"],
        Any[Any["Difference", res.neg_ll_reduced - res.neg_ll_full, res.whole_chisq, res.whole_df, res.whole_p],
            Any["Full", res.neg_ll_full, missing, missing, missing], Any["Reduced", res.neg_ll_reduced, missing, missing, missing]]),
        OutlineNode("Goodness Of Fit Statistic", TableNode(["", "ChiSquare", "DF", "Prob>ChiSq"],
            Any[Any["Pearson", res.pearson, res.df_gof, res.p_pearson], Any["Deviance", res.deviance, res.df_gof, res.p_deviance]])),
        TableNode(["Statistic", "Value"], Any[Any["AICc", res.aicc], Any["BIC", res.bic],
                                              Any["Overdispersion", res.overdispersion ? res.dispersion : 1.0]])]
    push!(kids, OutlineNode("Whole Model Test", whole))
    push!(kids, OutlineNode("Effect Tests", _chisq_table(res.effect_tests, "L-R ChiSquare")))
    push!(kids, OutlineNode("Parameter Estimates", TableNode(
        ["Term", "Estimate", "Std Error", "ChiSquare", "Prob>ChiSq", "Lower CL", "Upper CL"],
        Any[Any[res.terms[i], res.estimate[i], res.stderr[i], res.chisq[i], res.pvalue[i], res.lower[i], res.upper[i]]
            for i in eachindex(res.terms)])))
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    return OutlineNode("Generalized Linear Model Fit", kids), res
end

# Parametric Survival -------------------------------------------------------------------------------
function _parametric_survival_report(dt::DataTable, y, effects::Vector{String}, freq, opts::Dict{Symbol,Any}, level::Float64)
    dist = Symbol(get(opts, :distribution, :weibull))
    res = QFStats.fit_parametric_survival(dt, y, effects; censor = get(opts, :censor, nothing),
                                            censor_code = get(opts, :censor_code, 1), freq = freq,
                                            distribution = dist, level = level,
                                            center_polynomials = get(opts, :center_polynomials, false))
    pct = @sprintf("%g", 100level)
    kids = ReportNode[TextNode(@sprintf("Distribution: %s   Observations: %d   Failed: %d   Censored: %d",
                                        get(_SURVIVAL_NAMES, res.distribution, string(res.distribution)), res.n, res.n_failed, res.n_censored))]
    red = res.loglik - res.whole_model.chisq / 2
    push!(kids, OutlineNode("Whole Model Test", TableNode(["Model", "-LogLikelihood", "DF", "ChiSquare", "Prob>ChiSq"],
        Any[Any["Difference", -red - (-res.loglik), res.whole_model.df, res.whole_model.chisq, res.whole_model.p],
            Any["Full", -res.loglik, missing, missing, missing], Any["Reduced", -red, missing, missing, missing]])))
    rows = Any[Any[res.zeroed[i] ? res.terms[i] * " Zeroed" : res.terms[i], res.estimate[i], res.stderr[i], res.lower[i], res.upper[i],
                   res.chisq[i], res.pvalue[i]] for i in eachindex(res.terms)]
    push!(rows, Any["Scale", res.sigma, res.sigma_stderr, res.sigma_lower, res.sigma_upper, missing, missing])
    push!(kids, OutlineNode("Parameter Estimates", TableNode(["Term", "Estimate", "Std Error", "Lower $(pct)%", "Upper $(pct)%", "ChiSquare", "Prob>ChiSq"], rows)))
    get(opts, :likelihood_ratio_tests, true) && push!(kids, OutlineNode("Effect Likelihood Ratio Tests", _chisq_table(res.lr_tests, "L-R ChiSquare")))
    get(opts, :wald_tests, false) && push!(kids, OutlineNode("Effect Wald Tests", _chisq_table(res.wald_tests, "Wald ChiSquare")))
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    return OutlineNode("Parametric Survival Fit", kids), res
end

# Proportional Hazard ---------------------------------------------------------------------------------
function _proportional_hazard_report(dt::DataTable, y, effects::Vector{String}, freq, opts::Dict{Symbol,Any}, level::Float64)
    res = QFStats.fit_proportional_hazards(dt, y, effects; censor = get(opts, :censor, nothing),
                                             censor_code = get(opts, :censor_code, 1), freq = freq,
                                             ties = Symbol(get(opts, :ties, :breslow)), level = level,
                                             center_polynomials = get(opts, :center_polynomials, false))
    pct = @sprintf("%g", 100level)
    kids = ReportNode[OutlineNode("Whole Model Test", ReportNode[
        TableNode(["Model", "-LogLikelihood", "ChiSquare", "DF", "Prob>Chisq"],
                  Any[Any["Difference", -res.null_loglik - (-res.loglik), res.whole_model.chisq, res.whole_model.df, res.whole_model.p],
                      Any["Full", -res.loglik, missing, missing, missing], Any["Reduced", -res.null_loglik, missing, missing, missing]]),
        TableNode(["Number of Events", "Number of Censorings", "Total Number"], Any[Any[res.n_events, res.n_censored, res.n]])])]
    push!(kids, OutlineNode("Parameter Estimates", TableNode(
        ["Term", "Estimate", "Std Error", "Lower $(pct)%", "Upper $(pct)%", "ChiSquare", "Prob>ChiSq"],
        Any[Any[res.zeroed[i] ? res.terms[i] * " Zeroed" : res.terms[i], res.estimate[i], res.stderr[i], res.lower[i], res.upper[i],
                res.chisq[i], res.pvalue[i]] for i in eachindex(res.terms)])))
    get(opts, :likelihood_ratio_tests, true) && push!(kids, OutlineNode("Effect Likelihood Ratio Tests", _chisq_table(res.lr_tests, "L-R ChiSquare")))
    get(opts, :wald_tests, false) && push!(kids, OutlineNode("Effect Wald Tests", _chisq_table(res.wald_tests, "Wald ChiSquare")))
    if get(opts, :risk_ratios, true) && !isempty(res.risk_ratios)
        rk = ReportNode[]
        units = [r for r in res.risk_ratios if r.kind === :unit]
        ranges = [r for r in res.risk_ratios if r.kind === :range]
        isempty(units) || push!(rk, OutlineNode("Unit Risk Ratios", TableNode(["Term", "Risk Ratio", "Lower $(pct)%", "Upper $(pct)%"],
            Any[Any[r.effect, r.ratio, r.lower, r.upper] for r in units])))
        isempty(ranges) || push!(rk, OutlineNode("Range Risk Ratios", TableNode(["Term", "Risk Ratio", "Lower $(pct)%", "Upper $(pct)%"],
            Any[Any[r.effect, r.ratio, r.lower, r.upper] for r in ranges])))
        for eff in unique(r.effect for r in res.risk_ratios if r.kind === :levels)
            push!(rk, OutlineNode("Risk Ratios for $eff", TableNode(["Level1/Level2", "Risk Ratio", "Lower $(pct)%", "Upper $(pct)%"],
                Any[Any[r.label, r.ratio, r.lower, r.upper] for r in res.risk_ratios if r.kind === :levels && r.effect == eff])))
        end
        push!(kids, OutlineNode("Risk Ratios", rk))
    end
    get(opts, :baseline_survival, false) && push!(kids, OutlineNode("Baseline Survival at mean", TableNode(
        ["Time", "Survival", "Cum Hazard", "At Risk", "Events"],
        Any[Any[b.time, b.survival, b.cum_hazard, b.at_risk, b.nevents] for b in res.baseline])))
    append!(kids, ReportNode[TextNode("Warning: " * w) for w in res.warnings])
    return OutlineNode("Proportional Hazards Fit", kids), res
end

"""
    _run(::Val{:FitModel}, dt, roles; personality = :standard_least_squares, effects = nothing,
         level = 0.95, options = Dict()) -> AnalysisReport

The reference Fit Model platform. `Y` is the response (several for Standard
Least Squares — one Response outline each), the effects come from `X`
(symbols such as `Symbol("a*b")`) or `effects` (strings in the Fit Model
grammar: `"a"`, `"a*b"`, `"b[a]"`, `"x & RS"`). `personality` is one of
`:standard_least_squares`, `:nominal_logistic`, `:ordinal_logistic`,
`:generalized_linear_model` (`options[:glm_distribution]`, `:link`,
`:offset`, `:overdispersion`), `:parametric_survival` (`options[:censor]`,
`:censor_code`, `:distribution`) and `:proportional_hazard` (`options[:censor]`,
`:ties`, `:baseline_survival`). Common options: `:center_polynomials`,
`:confidence_intervals`, `:likelihood_ratio_tests`, `:wald_tests`; least
squares adds `:sequential_tests`, `:expanded_estimates`, `:press`,
`:lsmeans` (true or effect labels) and `:lsmeans_differences` (`:student` or
`:tukey`); logistic adds `:odds_ratios`; proportional hazards `:risk_ratios`.
`By` gives one report per group, `Freq` is passed to the kernels.
"""
function _run(::Val{:FitModel}, dt::DataTable, roles::RoleSpec; personality::Symbol = :standard_least_squares,
              effects = nothing, level::Real = 0.95, options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    haskey(_PERSONALITIES, personality) || throw(ArgumentError(
        "Unknown personality :$personality; available: " * join(string.(sort!(collect(keys(_PERSONALITIES)))), ", ") * "."))
    isempty(roles.y) && throw(ArgumentError("Fit Model needs a Y column."))
    effs = effects === nothing ? String[String(x) for x in roles.x] : String[string(e) for e in effects]
    isempty(effs) && throw(ArgumentError("Fit Model needs at least one effect."))
    parsed = Effect[parse_effect(e) for e in effs]
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    length(roles.freq) <= 1 || throw(ArgumentError("Fit Model takes at most one Freq column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    if haskey(opts, :random_effect)
        personality === :standard_least_squares || throw(ArgumentError("Random Effects require Standard Least Squares with REML."))
        return _random_intercept_report(dt, roles, effs, parsed, opts, level)
    end
    (get(opts, :no_intercept, false) || haskey(opts, :unbounded) || haskey(opts, :method)) &&
        throw(ArgumentError("These model options require a random intercept."))
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    lvl = Float64(level)
    personality in (:standard_least_squares, :manova) || length(roles.y) == 1 ||
        throw(ArgumentError("The $(_PERSONALITIES[personality]) personality takes one Y column."))
    personality === :manova && length(roles.y) < 2 &&
        throw(ArgumentError("Manova requires at least two continuous Y columns."))
    (personality in (:parametric_survival, :proportional_hazard) && !haskey(opts, :censor)) &&
        (opts[:censor] = nothing)
    children = ReportNode[]
    extras = String[]
    for (suffix, sub) in by_groups(dt, roles.by)
        nodes = ReportNode[]
        if personality === :standard_least_squares
            freq === nothing || throw(ArgumentError("Standard Least Squares does not take Freq yet."))
            sls_fits = QFStats.FitModelResult[]
            for y in roles.y
                node, fit_res = _sls_report_with_fit(sub, y, effs, opts, lvl)
                push!(sls_fits, fit_res)
                push!(nodes, node)
            end
            if length(sls_fits) > 1
                comb = QFStats.combined_effect_summary(sls_fits)
                comb_idx = [r.effect_index for r in comb]
                comb_terms = [String.(sls_fits[1].effects[i].terms) for i in comb_idx]
                pushfirst!(nodes, OutlineNode("Effect Summary", TableNode(
                    ["Source", "LogWorth", "FDR LogWorth", "PValue", "FDR PValue"],
                    Any[Any[r.source, r.logworth, r.fdr_logworth, r.pvalue, r.fdr_pvalue] for r in comb];
                    meta = Dict("presentation" => "effect_summary", "multi_response" => true,
                                "effect_terms" => comb_terms, "effect_indices" => comb_idx, "response" => ""))))
            end
        elseif personality === :stepwise
            dir = Symbol(get(opts, :direction, :forward))
            crit = Symbol(get(opts, :criterion, :pvalue))
            rule_raw = get(opts, :rule, nothing)
            her_raw = get(opts, :heredity, nothing)
            rule = rule_raw !== nothing ? Symbol(rule_raw) :
                   (her_raw !== nothing && Symbol(her_raw) === :strong ? :combine : :no_rules)
            pe = Float64(get(opts, :p_enter, 0.25))
            pl = Float64(get(opts, :p_leave, 0.10))
            sw = QFStats.stepwise_fit(sub, roles.y[1], effs; direction = dir, criterion = crit,
                                        rule = rule, p_enter = pe, p_leave = pl,
                                        center_polynomials = get(opts, :center_polynomials, true), level = lvl)
            opts[:selected_effects] = copy(sw.selected)
            opts[:rule] = sw.rule
            dir_disp = dir === :pruned_forward ? "Pruned Forward" :
                       dir === :backward ? "Backward" :
                       dir === :mixed ? "Mixed" : "Forward"
            crit_disp = crit === :aicc ? "Minimum AICc" :
                        crit === :bic ? "Minimum BIC" : "P-value Threshold"
            rule_disp = sw.rule === :combine ? "Combine" :
                        sw.rule === :restrict ? "Restrict" :
                        sw.rule === :whole_effects ? "Whole Effects" : "No Rules"
            hist_rows = Any[Any[h.step, h.effect, h.action, _val(h.pvalue), _val(h.rsquare), _val(h.aicc), _val(h.bic)]
                            for h in sw.history]
            skids = ReportNode[
                TextNode("Direction: $(dir_disp)   Stopping Rule: $(crit_disp)   Rules: $(rule_disp)   Selected Effects ($(length(sw.selected))): " *
                         (isempty(sw.selected) ? "(Intercept Only)" : join(sw.selected, ", "))),
                OutlineNode("Step History", isempty(hist_rows) ? TextNode("No steps taken.") :
                    TableNode(["Step", "Parameter", "Action", "Sig Prob", "RSquare", "AICc", "BIC"], hist_rows)),
            ]
            if sw.fit !== nothing
                append!(skids, _sls_core_nodes(sw.fit, lvl; intervals = get(opts, :confidence_intervals, true)))
            end
            sel_terms = [String.(parse_effect(e).terms) for e in sw.selected]
            push!(nodes, OutlineNode("Stepwise Fit for $(roles.y[1])", skids;
                meta = Dict("layout" => "stepwise_fit", "response" => string(roles.y[1]),
                            "selected_effects" => sel_terms,
                            "direction" => string(dir), "criterion" => string(crit),
                            "rule" => string(sw.rule), "heredity" => string(sw.heredity))))
        elseif personality === :manova
            mv = QFStats.manova_fit(sub, roles.y, effs; center_polynomials = get(opts, :center_polynomials, true))
            mkids = ReportNode[
                TextNode("Responses: $(join(mv.responses, ", "))   Observations: $(mv.n)   Error DF: $(mv.df_error)"),
                OutlineNode("Whole Model Multivariate Tests", TableNode(
                    ["Test", "Value", "Approx. F", "Num DF", "Den DF", "Prob > F"],
                    Any[Any[t.test, _val(t.value), _val(t.f), t.num_df, t.den_df, _val(t.p)] for t in mv.whole_tests])),
            ]
            for eff in mv.effect_tests
                push!(mkids, OutlineNode("Effect: $(eff.source) (DF = $(eff.df))", TableNode(
                    ["Test", "Value", "Approx. F", "Num DF", "Den DF", "Prob > F"],
                    Any[Any[t.test, _val(t.value), _val(t.f), t.num_df, t.den_df, _val(t.p)] for t in eff.tests])))
            end
            push!(nodes, OutlineNode("MANOVA Fit", mkids))
        elseif personality in (:nominal_logistic, :ordinal_logistic)
            push!(nodes, _logistic_personality_report(sub, roles.y[1], effs, personality, freq, opts, lvl))
        elseif personality === :generalized_linear_model
            node, res = _glm_report(sub, roles.y[1], effs, freq, opts, lvl)
            extras = String["GLM Distribution( \"" * get(_GLM_NAMES, res.distribution, string(res.distribution)) * "\" )",
                            "Link Function( \"" * get(_LINK_NAMES, res.link, string(res.link)) * "\" )"]
            push!(nodes, node)
        elseif personality === :parametric_survival
            node, res = _parametric_survival_report(sub, roles.y[1], effs, freq, opts, lvl)
            extras = String["Distribution( " * get(_SURVIVAL_NAMES, res.distribution, string(res.distribution)) * " )"]
            opts[:censor] === nothing || push!(extras, "Censor( :" * String(Symbol(opts[:censor])) * " )")
            push!(nodes, node)
        else
            node, res = _proportional_hazard_report(sub, roles.y[1], effs, freq, opts, lvl)
            opts[:censor] === nothing || push!(extras, "Censor( :" * String(Symbol(opts[:censor])) * " )")
            push!(nodes, node)
        end
        if isempty(suffix)
            append!(children, nodes)
        else
            push!(children, OutlineNode("Fit Model " * suffix, nodes))
        end
    end
    parts = String[_role_call(:Y, roles.y), "Effects( " * join(_effect_script.(parsed), ", ") * " )",
                   "Personality( \"" * _PERSONALITIES[personality] * "\" )"]
    append!(parts, extras)
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    get(opts, :center_polynomials, true) || push!(parts, "Center Polynomials( 0 )")
    runopts = String[]
    get(opts, :wald_tests, false) && push!(runopts, "Wald Tests( 1 )")
    get(opts, :likelihood_ratio_tests, true) || push!(runopts, "Likelihood Ratio Tests( 0 )")
    push!(parts, isempty(runopts) ? "Run" : "Run( " * join(runopts, ", ") * " )")
    statements = [string("Fit Model( ", join(parts, ", "), " );")]
    input_dict = Dict{Symbol,Any}(:Y => roles.y, :effects => effs, :personality => personality,
                                  :By => roles.by, :Freq => roles.freq, :level => lvl, :options => opts)
    if personality === :stepwise && haskey(opts, :selected_effects)
        input_dict[:selected_effects] = opts[:selected_effects]
    end
    root_node = if personality === :standard_least_squares
        OutlineNode("Fit Group", children; meta = Dict("layout" => "fit_group"))
    elseif personality === :stepwise
        sel = String.(get(opts, :selected_effects, String[]))
        OutlineNode("Fit Model", children; meta = Dict(
            "layout" => "stepwise_report",
            "response" => string(roles.y[1]),
            "selected_effects" => [String.(parse_effect(e).terms) for e in sel],
            "can_make_model" => !isempty(sel),
        ))
    else
        OutlineNode("Fit Model", children)
    end
    return AnalysisReport(:FitModel, input_dict, root_node; script = statements)
end

"""
    stepwise_to_sls(dt, report; options = Dict()) -> AnalysisReport

Generate a full Standard Least Squares Fit Model report directly from a completed
Stepwise `AnalysisReport` using its selected effects.
"""
function stepwise_to_sls(dt::DataTable, report::AnalysisReport; options::AbstractDict = Dict{Symbol,Any}())
    report.platform === :FitModel && get(report.input, :personality, nothing) === :stepwise ||
        throw(ArgumentError("stepwise_to_sls requires a FitModel Stepwise report."))
    sel = String.(get(report.input, :selected_effects, String[]))
    isempty(sel) && throw(ArgumentError("Stepwise selected an intercept-only model (no effects to fit in Standard Least Squares)."))
    ys = Symbol.(report.input[:Y])
    by = Symbol.(get(report.input, :By, Symbol[]))
    lvl = Float64(get(report.input, :level, 0.95))
    old_opts = get(report.input, :options, Dict{Symbol,Any}())
    sls_opts = Dict{Symbol,Any}(
        :center_polynomials => get(old_opts, :center_polynomials, true),
        :confidence_intervals => get(old_opts, :confidence_intervals, true),
        :press => get(old_opts, :press, true),
        :language => get(old_opts, :language, "en"),
    )
    for (k, v) in options
        sls_opts[Symbol(k)] = v
    end
    return run_platform(:FitModel, dt, RoleSpec(y = ys, by = by);
                        personality = :standard_least_squares, effects = sel,
                        level = lvl, options = sls_opts)
end
