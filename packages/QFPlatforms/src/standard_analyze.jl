# ---------------------------------------------------------------------------
# Priority 2B Standard Analyze platforms:
#   :Tabulate, :ExploreOutliers, :ExploreMissingValues, :MSA,
#   :VariabilityGauge, :TimeSeries, :FitCurve.
#
# All computation runs in Julia using existing dependencies (Statistics,
# Distributions, QFData, QFStats). Each returns an AnalysisReport with
# tables and PlotSpec nodes rendered by QFGraph.
# ---------------------------------------------------------------------------

# 1. Tabulate -----------------------------------------------------------------

function _tabulate_stat(stat::Symbol, vals::Vector{Float64}, total_n::Int)
    stat === :n && return Float64(length(vals))
    stat === :pct_total && return total_n > 0 ? 100.0 * length(vals) / total_n : NaN
    isempty(vals) && return NaN
    stat === :mean && return mean(vals)
    stat === :std && return length(vals) > 1 ? std(vals) : NaN
    stat === :min && return minimum(vals)
    stat === :max && return maximum(vals)
    stat === :sum && return sum(vals)
    stat === :median && return median(vals)
    throw(ArgumentError("Unsupported Tabulate statistic ':$stat'."))
end

function _run(::Val{:Tabulate}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    (isempty(roles.y) && isempty(roles.x) && isempty(roles.group)) &&
        throw(ArgumentError("Tabulate needs at least one Analysis (Y) or Grouping (X / Column) column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    stat = haskey(opts, :stat) ? Symbol(lowercase(string(opts[:stat]))) : (isempty(roles.y) ? :n : :mean)
    stat_label = get(Dict(:mean => "Mean", :std => "Std Dev", :min => "Min", :max => "Max",
                          :sum => "Sum", :median => "Median", :n => "N", :pct_total => "% of Total"), stat, string(stat))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        total_n = QFData.n_rows(sub)
        row_groups = isempty(roles.x) ? [("", collect(1:total_n))] : begin
            keys_ = unique([Tuple(column(sub, c).data[i] for c in roles.x) for i in 1:total_n])
            keys_ = try sort(keys_) catch; sort(keys_; by = string) end
            [(join((string(k) for k in key), " / "),
              Int[i for i in 1:total_n if all(isequal(column(sub, roles.x[j]).data[i], key[j]) for j in eachindex(roles.x))])
             for key in keys_]
        end
        col_group = isempty(roles.group) ? nothing : roles.group[1]
        col_levels = col_group === nothing ? Any[nothing] : _level_order(sub, col_group, column(sub, col_group).data)
        headers = isempty(roles.x) ? String[] : String[join(String.(roles.x), " / ")]
        if isempty(roles.y)
            if col_group === nothing
                push!(headers, "N", "% of Total")
            else
                for lv in col_levels
                    push!(headers, "$(lv) (N)")
                end
                push!(headers, "Total")
            end
        else
            for y in roles.y, lv in col_levels
                push!(headers, lv === nothing ? "$(stat_label)($(y))" : "$(lv): $(stat_label)($(y))")
            end
        end
        rows_out = Vector{Any}[]
        for (rlabel, ridx) in row_groups
            row = isempty(roles.x) ? Any[] : Any[rlabel]
            if isempty(roles.y)
                if col_group === nothing
                    push!(row, length(ridx), total_n > 0 ? 100.0 * length(ridx) / total_n : NaN)
                else
                    gv = column(sub, col_group).data
                    for lv in col_levels
                        push!(row, count(i -> isequal(gv[i], lv), ridx))
                    end
                    push!(row, length(ridx))
                end
            else
                for y in roles.y
                    yv = column(sub, y).data
                    for lv in col_levels
                        idx = lv === nothing ? ridx : begin
                            gv = column(sub, col_group).data
                            Int[i for i in ridx if isequal(gv[i], lv)]
                        end
                        vals = Float64[Float64(yv[i]) for i in idx if yv[i] isa Real && isfinite(yv[i])]
                        push!(row, _val(_tabulate_stat(stat, vals, total_n)))
                    end
                end
            end
            push!(rows_out, row)
        end
        node = TableNode(headers, rows_out)
        push!(children, isempty(suffix) ? node : OutlineNode("Tabulate " * suffix, [node]))
    end
    return AnalysisReport(:Tabulate, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by),
                          OutlineNode("Tabulate", children);
                          script = [string("Tabulate( ", join(roles_script(roles), ", "), " );")])
end

# 2. Explore Outliers ---------------------------------------------------------

function _run(::Val{:ExploreOutliers}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Explore Outliers requires at least one continuous Y column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Explore Outliers requires continuous numeric Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    tail_q = Float64(get(opts, :tail_quantile, 0.1))
    q_mult = Float64(get(opts, :q, 3.0))
    k_mad = Float64(get(opts, :k_mad, 3.0))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        qr_rows = Vector{Any}[]
        rob_rows = Vector{Any}[]
        flagged_rows = Vector{Any}[]
        for y in roles.y
            raw = column(sub, y).data
            fin = Float64[Float64(v) for v in raw if v isa Real && isfinite(v)]
            length(fin) >= 2 || continue
            ql = Statistics.quantile(fin, tail_q)
            qh = Statistics.quantile(fin, 1.0 - tail_q)
            span = qh - ql
            lo = ql - q_mult * span
            hi = qh + q_mult * span
            n_lo = count(<(lo), fin); n_hi = count(>(hi), fin)
            push!(qr_rows, Any[String(y), length(fin), ql, qh, lo, hi, n_lo, n_hi, n_lo + n_hi])
            med = median(fin)
            mad = median(abs.(fin .- med)) * 1.4826
            rlo = med - k_mad * mad; rhi = med + k_mad * mad
            nr = mad > 0 ? count(v -> v < rlo || v > rhi, fin) : 0
            push!(rob_rows, Any[String(y), med, mad, rlo, rhi, nr])
            for (i, v) in enumerate(raw)
                if v isa Real && isfinite(v) && (v < lo || v > hi)
                    push!(flagged_rows, Any[i, String(y), Float64(v), v < lo ? "Low" : "High"])
                end
            end
        end
        kids = ReportNode[
            OutlineNode("Quantile Range Outliers", TableNode(
                ["Column", "N", "Q($(tail_q))", "Q($(1 - tail_q))", "Low Threshold", "High Threshold", "N Low", "N High", "Total Outliers"],
                qr_rows)),
            OutlineNode("Robust Fit Outliers (Median / MAD)", TableNode(
                ["Column", "Median", "Robust SD (MAD)", "Low Limit", "High Limit", "N Outliers"],
                rob_rows)),
        ]
        isempty(flagged_rows) || push!(kids, OutlineNode("Flagged Rows (Quantile Range)",
            TableNode(["Row", "Column", "Value", "Direction"], flagged_rows[1:min(end, 200)])))
        if length(roles.y) >= 2
            try
                od = QFStats.outlier_distances(sub, roles.y)
                if !isempty(od.mahalanobis)
                    push!(kids, OutlineNode("Multivariate Mahalanobis Distances", PlotNode(PlotSpec(:outlier_distances;
                        data = Dict("rows" => od.rows, "distances" => od.mahalanobis),
                        options = Dict("ucl" => od.mahalanobis_ucl)))))
                end
            catch
            end
        end
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Explore Outliers " * suffix, kids))
    end
    return AnalysisReport(:ExploreOutliers, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Explore Outliers", children);
                          script = [string("Explore Outliers( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 3. Explore Missing Values ---------------------------------------------------

function _run(::Val{:ExploreMissingValues}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Explore Missing Values requires at least one Y column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        n = QFData.n_rows(sub)
        col_rows = Vector{Any}[]
        miss_counts = Float64[]
        col_labels = String[]
        for y in roles.y
            nm = count(ismissing, column(sub, y).data)
            push!(col_labels, String(y)); push!(miss_counts, Float64(nm))
            push!(col_rows, Any[String(y), nm, n > 0 ? 100.0 * nm / n : 0.0, n - nm])
        end
        row_miss = [count(y -> ismissing(column(sub, y).data[i]), roles.y) for i in 1:n]
        row_dist = Any[Any[k, count(==(k), row_miss)] for k in sort!(unique(row_miss))]
        pat = QFData.missing_data_pattern(sub, String.(roles.y))
        pat_rows = Any[Any[column(pat, c).data[i] for c in column_names(pat)] for i in 1:QFData.n_rows(pat)]
        kids = ReportNode[
            PlotNode(PlotSpec(:bar_chart; data = Dict("levels" => col_labels, "counts" => miss_counts),
                              options = Dict("column" => "Missing Count per Column"))),
            OutlineNode("Missing Columns", TableNode(["Column", "Number Missing", "% Missing", "Valid N"], col_rows)),
            OutlineNode("Missing Cells per Row", TableNode(["Missing Columns in Row", "Row Count"], row_dist)),
            OutlineNode("Missing Data Patterns", TableNode(column_names(pat), pat_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Explore Missing Values " * suffix, kids))
    end
    return AnalysisReport(:ExploreMissingValues, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Explore Missing Values", children);
                          script = [string("Explore Missing Values( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 4. Measurement Systems Analysis (MSA / Gauge R&R) ---------------------------

function _msa_anova_components(y::Vector{Float64}, parts::Vector{String}, ops::Union{Nothing,Vector{String}})
    N = length(y)
    grand = mean(y)
    uparts = unique(parts); np = length(uparts)
    np >= 2 || throw(ArgumentError("MSA requires at least 2 distinct Parts."))
    if ops === nothing || length(unique(ops)) < 2
        # One-way random effects (Part + Repeatability)
        n_per = N / np
        ss_p = sum(let idx = findall(==(p), parts); length(idx) * (mean(y[idx]) - grand)^2 end for p in uparts)
        ss_e = sum(let idx = findall(==(p), parts); m = mean(y[idx]); sum((y[i] - m)^2 for i in idx) end for p in uparts)
        df_p = np - 1; df_e = max(1, N - np)
        ms_p = ss_p / df_p; ms_e = ss_e / df_e
        v_rep = max(0.0, ms_e)
        v_part = max(0.0, (ms_p - ms_e) / max(n_per, 1.0))
        v_op = 0.0; v_int = 0.0
        anova = Any[Any["Part", df_p, ss_p, ms_p], Any["Repeatability (Within)", df_e, ss_e, ms_e],
                    Any["Total", N - 1, ss_p + ss_e, missing]]
        return (v_rep = v_rep, v_op = v_op, v_int = v_int, v_part = v_part, anova = anova)
    else
        uops = unique(ops); no = length(uops)
        n_rep = N / (np * no)
        ss_p = sum(let idx = findall(==(p), parts); length(idx) * (mean(y[idx]) - grand)^2 end for p in uparts)
        ss_o = sum(let idx = findall(==(o), ops); length(idx) * (mean(y[idx]) - grand)^2 end for o in uops)
        ss_cells = 0.0; ss_e = 0.0
        ncells = 0
        for p in uparts, o in uops
            idx = [i for i in 1:N if parts[i] == p && ops[i] == o]
            isempty(idx) && continue
            ncells += 1
            m = mean(y[idx])
            ss_cells += length(idx) * (m - grand)^2
            ss_e += sum((y[i] - m)^2 for i in idx)
        end
        ss_int = max(0.0, ss_cells - ss_p - ss_o)
        df_p = np - 1; df_o = no - 1
        df_int = max(1, ncells - np - no + 1)
        df_e = max(1, N - ncells)
        ms_p = ss_p / df_p; ms_o = ss_o / df_o
        ms_int = ss_int / df_int; ms_e = ss_e / df_e
        v_rep = max(0.0, ms_e)
        v_int = max(0.0, (ms_int - ms_e) / max(n_rep, 1.0))
        v_op = max(0.0, (ms_o - ms_int) / max(np * n_rep, 1.0))
        v_part = max(0.0, (ms_p - ms_int) / max(no * n_rep, 1.0))
        anova = Any[
            Any["Part", df_p, ss_p, ms_p],
            Any["Operator", df_o, ss_o, ms_o],
            Any["Part * Operator", df_int, ss_int, ms_int],
            Any["Repeatability", df_e, ss_e, ms_e],
            Any["Total", N - 1, ss_p + ss_o + ss_int + ss_e, missing],
        ]
        return (v_rep = v_rep, v_op = v_op, v_int = v_int, v_part = v_part, anova = anova)
    end
end

function _run(::Val{:MSA}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Measurement Systems Analysis requires one continuous Y (Response) and one X (Part) column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("MSA Y column must be continuous numeric."))
    op_col = isempty(roles.group) ? nothing : roles.group[1]
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        yv = column(sub, roles.y[1]).data
        pv = column(sub, roles.x[1]).data
        ov = op_col === nothing ? nothing : column(sub, op_col).data
        keep = [i for i in 1:QFData.n_rows(sub)
                if yv[i] isa Real && isfinite(yv[i]) && !ismissing(pv[i]) && (ov === nothing || !ismissing(ov[i]))]
        length(keep) >= 4 || throw(ArgumentError("MSA requires at least 4 complete measurements."))
        y = Float64[Float64(yv[i]) for i in keep]
        parts = String[string(pv[i]) for i in keep]
        ops = ov === nothing ? nothing : String[string(ov[i]) for i in keep]
        c = _msa_anova_components(y, parts, ops)
        v_reprod = c.v_op + c.v_int
        v_grr = c.v_rep + v_reprod
        v_tot = v_grr + c.v_part
        s_grr = sqrt(v_grr); s_part = sqrt(c.v_part); s_tot = sqrt(v_tot)
        pct(v) = v_tot > 0 ? 100.0 * v / v_tot : 0.0
        pcts(s) = s_tot > 0 ? 100.0 * s / s_tot : 0.0
        ndc = s_grr > 0 ? floor(Int, 1.41 * (s_part / s_grr)) : 0
        icc = v_tot > 0 ? c.v_part / v_tot : NaN
        vc_rows = Any[
            Any["Gauge R&R", v_grr, pct(v_grr), s_grr, 6s_grr, pcts(s_grr)],
            Any["  Repeatability", c.v_rep, pct(c.v_rep), sqrt(c.v_rep), 6sqrt(c.v_rep), pcts(sqrt(c.v_rep))],
            Any["  Reproducibility", v_reprod, pct(v_reprod), sqrt(v_reprod), 6sqrt(v_reprod), pcts(sqrt(v_reprod))],
            Any["    Operator", c.v_op, pct(c.v_op), sqrt(c.v_op), 6sqrt(c.v_op), pcts(sqrt(c.v_op))],
            Any["    Part * Operator", c.v_int, pct(c.v_int), sqrt(c.v_int), 6sqrt(c.v_int), pcts(sqrt(c.v_int))],
            Any["Part-to-Part", c.v_part, pct(c.v_part), s_part, 6s_part, pcts(s_part)],
            Any["Total Variation", v_tot, 100.0, s_tot, 6s_tot, 100.0],
        ]
        emp_rows = Any[
            Any["Intraclass Correlation (ICC)", _val(icc)],
            Any["Probable Error (0.6745 * σ_GRR)", 0.6745 * s_grr],
            Any["Number of Distinct Categories (NDC)", ndc],
        ]
        cell_labels = ops === nothing ? parts : [ops[i] * " / " * parts[i] for i in eachindex(parts)]
        plot = PlotNode(PlotSpec(:variability_chart;
            data = Dict{String,Any}("groups" => cell_labels, "values" => y),
            options = Dict{String,Any}("ylabel" => String(roles.y[1]),
                                       "xlabel" => op_col === nothing ? String(roles.x[1]) : "$(op_col) / $(roles.x[1])",
                                       "title" => "MSA Variability Chart: $(roles.y[1])")))
        kids = ReportNode[
            plot,
            OutlineNode("Variance Components & Gauge R&R",
                TableNode(["Component", "Var Component", "% of Total", "Std Dev", "Study Var (6σ)", "% Study Var"], vc_rows)),
            OutlineNode("EMP / Wheeler Summary", TableNode(["Metric", "Value"], emp_rows)),
            OutlineNode("Analysis of Variance", TableNode(["Source", "DF", "Sum of Squares", "Mean Square"], c.anova)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("MSA " * suffix, kids))
    end
    return AnalysisReport(:MSA, Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by),
                          OutlineNode("Measurement Systems Analysis", children);
                          script = [string("EMP Measurement Systems Analysis( ", join(roles_script(roles), ", "), " );")])
end

# 5. Variability / Attribute Gauge Chart --------------------------------------

function _run(::Val{:VariabilityGauge}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && !isempty(roles.x)) ||
        throw(ArgumentError("Variability Gauge Chart requires one continuous Y column and at least one X grouping column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Variability Gauge Y column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        yv = column(sub, roles.y[1]).data
        n = QFData.n_rows(sub)
        keep = [i for i in 1:n if yv[i] isa Real && isfinite(yv[i]) && all(c -> !ismissing(column(sub, c).data[i]), roles.x)]
        length(keep) >= 2 || throw(ArgumentError("Variability Gauge needs at least 2 complete rows."))
        y = Float64[Float64(yv[i]) for i in keep]
        cell_labels = String[join([string(column(sub, c).data[i]) for c in roles.x], " / ") for i in keep]
        ucells = unique(cell_labels)
        cell_rows = Vector{Any}[]
        sds = Float64[]
        for cl in ucells
            vals = Float64[y[k] for k in eachindex(cell_labels) if cell_labels[k] == cl]
            s = length(vals) > 1 ? std(vals) : 0.0
            push!(sds, s)
            push!(cell_rows, Any[cl, length(vals), mean(vals), s, maximum(vals) - minimum(vals)])
        end
        plot = PlotNode(PlotSpec(:variability_chart;
            data = Dict{String,Any}("groups" => cell_labels, "values" => y),
            options = Dict{String,Any}("ylabel" => String(roles.y[1]),
                                       "xlabel" => join(String.(roles.x), " / "),
                                       "title" => "Variability Chart for $(roles.y[1])")))
        sd_plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict{String,Any}("levels" => ucells, "counts" => sds),
            options = Dict{String,Any}("column" => "Std Dev by " * join(String.(roles.x), " / "))))
        kids = ReportNode[
            plot,
            OutlineNode("Std Dev Chart", [sd_plot]),
            OutlineNode("Variability Summary", TableNode(["Group", "N", "Mean", "Std Dev", "Range"], cell_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Variability Gauge " * suffix, kids))
    end
    return AnalysisReport(:VariabilityGauge, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Variability Gauge Chart", children);
                          script = [string("Variability Chart( ", join(roles_script(roles), ", "), " );")])
end

# 6. Time Series (delegates ACF/PACF to StatsBase via QFStats) --------------

function _ses_fit(y::Vector{Float64})
    res = QFStats.holt_forecast(y; horizon = 1)
    ses = only(filter(m -> m.name == "Simple Exponential Smoothing", res.comparison))
    return ses.l, ses.rmse
end

function _run(::Val{:TimeSeries}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) == 1 || throw(ArgumentError("Time Series requires one continuous Y column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Time Series Y column must be continuous numeric."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    horizon = Int(get(opts, :horizon, 10))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        raw = column(sub, roles.y[1]).data
        y = Float64[Float64(v) for v in raw if v isa Real && isfinite(v)]
        n = length(y)
        n >= 6 || throw(ArgumentError("Time Series requires at least 6 finite observations."))
        max_lag = min(25, max(1, n ÷ 3))
        ap = QFStats.ts_acf_pacf(y, max_lag)
        acf, pacf = ap.acf, ap.pacf
        acf_rows = Vector{Any}[]
        q_sum = 0.0
        for k in 1:max_lag
            q_sum += acf[k]^2 / (n - k)
            lb_q = n * (n + 2) * q_sum
            lb_p = Distributions.ccdf(Distributions.Chisq(k), lb_q)
            push!(acf_rows, Any[k, acf[k], pacf[k], lb_q, lb_p])
        end
        lvl_ses, rmse_ses = _ses_fit(y)
        μ = mean(y); φ1 = acf[1]
        fc_ar1 = Float64[]
        cur = y[end]
        for _ in 1:horizon
            cur = μ + φ1 * (cur - μ)
            push!(fc_ar1, cur)
        end
        fc_rows = Any[Any[n + h, fc_ar1[h], lvl_ses] for h in 1:horizon]
        ts_plot = PlotNode(PlotSpec(:time_series_plot;
            data = Dict{String,Any}("t" => collect(1.0:n), "y" => y,
                                    "ft" => collect(Float64(n + 1):Float64(n + horizon)),
                                    "fy" => fc_ar1),
            options = Dict{String,Any}("ylabel" => String(roles.y[1]), "title" => "Time Series: $(roles.y[1])")))
        acf_plot = PlotNode(PlotSpec(:acf_plot;
            data = Dict{String,Any}("lags" => collect(1:max_lag), "acf" => acf, "band" => 2.0 / sqrt(n)),
            options = Dict{String,Any}("title" => "Autocorrelation (ACF): $(roles.y[1])")))
        kids = ReportNode[
            ts_plot,
            OutlineNode("Time Series Basic Diagnostics", TableNode(["Statistic", "Value"], Any[
                Any["Rows (N)", n], Any["Mean", μ], Any["Std Dev", std(y)],
                Any["AR(1) Coefficient (φ1)", φ1],
                Any["SES Level", lvl_ses], Any["SES RMSE", rmse_ses],
            ])),
            OutlineNode("Autocorrelations & Ljung-Box Q", ReportNode[
                acf_plot,
                TableNode(["Lag", "Autocorr (ACF)", "Partial (PACF)", "Ljung-Box Q", "Prob > Q"], acf_rows),
            ]),
            OutlineNode("Forecast ($(horizon) steps)", TableNode(["Step", "AR(1) Forecast", "SES Forecast"], fc_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Time Series " * suffix, kids))
    end
    return AnalysisReport(:TimeSeries, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Time Series", children);
                          script = [string("Time Series( ", join(roles_script(roles), ", "), " );")])
end

# 7. Fit Curve (delegates to QFStats.fit_curve_models via Optim) ------------

function _run(::Val{:FitCurve}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    length(roles.group) <= 1 || throw(ArgumentError("Fit Curve takes one Group column."))
    haskey(options, :mode) && return _profile_curve_report(dt, roles, options)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Fit Curve requires one continuous Y column and one continuous X column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Fit Curve requires continuous numeric X and Y columns."))
    isempty(roles.group) || return _assay_report(dt, roles, options)
    isempty(options) || throw(ArgumentError("Assign a Group column for Logistic 4P."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.x[1], roles.y[1]])
        length(keep) >= 3 || throw(ArgumentError("Fit Curve requires at least 3 complete numeric rows."))
        x = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        y = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        models = QFStats.fit_curve_models(x, y)
        gx = collect(range(minimum(x), maximum(x); length = 120))
        curves = Dict{String,Vector{Float64}}(m.name => Float64[m.pred(t) for t in gx] for m in models)
        comp_rows = Any[Any[m.name, m.m.aicc, m.m.bic, m.m.sse, m.m.mse, m.m.rmse, _val(m.m.r2)] for m in models]
        best = models[1]
        best_rows = Any[Any[nm, val] for (nm, val) in best.params]
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict{String,Any}("x" => x, "y" => y, "gx" => gx,
                                    "curve_names" => String[m.name for m in models],
                                    "curves" => Vector{Float64}[curves[m.name] for m in models]),
            options = Dict{String,Any}("xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
                                       "title" => "Fit Curve: $(roles.y[1]) by $(roles.x[1])")))
        kids = ReportNode[
            plot,
            OutlineNode("Model Comparison (sorted by AICc)",
                TableNode(["Model", "AICc", "BIC", "SSE", "MSE", "RMSE", "R-Square"], comp_rows)),
            OutlineNode("Best Model: $(best.name)", TableNode(["Parameter", "Estimate"], best_rows)),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Fit Curve " * suffix, kids))
    end
    return AnalysisReport(:FitCurve, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Fit Curve", children);
                          script = [_fit_curve_script(roles)])
end
