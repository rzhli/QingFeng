# ---------------------------------------------------------------------------
# Renderers: one `_draw!(fig, ::Val{kind}, spec, data)` per plot kind emitted
# by the platforms. Tables, not figures, carry the numbers in the reports; the
# figures mirror the reference's graphs (histogram with outlier box plot,
# normal quantile plot, mosaic, scatterplot matrix with density ellipses,
# control charts with limits and violations, Pareto bars with the cumulative
# curve, dendrogram, partition tree, profilers, survival / MCF / growth /
# degradation / forecast plots).
# ---------------------------------------------------------------------------

const _KINDS = Symbol[
    :histogram, :outlier_box_plot, :normal_quantile_plot, :cdf_plot, :fitted_density, :bar_chart, :mosaic_plot,
    :mosaic, :scatter, :density_ellipse, :oneway_plot, :logistic_plot, :actual_by_predicted, :residual_by_predicted, :residual_by_row, :studentized_residuals, :residual_normal_quantile, :effect_leverage,
    :scatterplot_matrix, :outlier_distances, :score_plot, :loading_plot, :scree_plot, :factor_loading_plot,
    :canonical_plot, :dendrogram, :cluster_biplot, :root_mean_press_plot, :vip_plot, :control_chart, :cusum,
    :oc_curve, :pareto, :capability_histogram, :matched_pairs, :color_map_correlations, :partition_tree, :prediction_profiler, :contour_profiler,
    :survival_plot, :life_profiler, :life_by_x_scatter, :mcf_plot, :cumulative_events_plot, :mtbf_plot,
    :degradation_plot, :forecast_plot, :design_fds, :design_leverage,
    :graph_builder, :bubble_plot, :parallel_plot, :cell_plot,
    :scatterplot_3d, :contour_plot, :ternary_plot, :surface_plot, :mixture_profiler,
    :variability_chart, :time_series_plot, :acf_plot, :fit_curve_plot]

_labels(v) = String[string(x) for x in v]

# Distribution ------------------------------------------------------------------

function _draw!(fig, ::Val{:histogram}, spec, data)
    v = _floats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "column", "")), ylabel = "Count")
    isempty(v) || hist!(ax, v; bins = _bins(length(v)), color = (_color(1), 0.8), strokewidth = 1, strokecolor = :black)
    return ax
end

function _draw!(fig, ::Val{:outlier_box_plot}, spec, data)
    v = _floats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "column", "")))
    hideydecorations!(ax)
    isempty(v) || boxplot!(ax, fill(1.0, length(v)), v; orientation = :horizontal, show_outliers = true,
                           color = (_color(1), 0.6), width = 0.6)
    return ax
end

function _draw!(fig, ::Val{:normal_quantile_plot}, spec, data)
    v = _floats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = "Normal Quantile", ylabel = string(_opt(spec, "column", "")))
    length(v) >= 2 && qqnorm!(ax, v; qqline = :fitrobust, markersize = 6)
    return ax
end

function _draw!(fig, ::Val{:cdf_plot}, spec, data)
    v = _floats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "column", "")), ylabel = "Cum Prob")
    isempty(v) || ecdfplot!(ax, v; color = _color(1))
    return ax
end

function _draw!(fig, ::Val{:fitted_density}, spec, data)
    v = _floats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "column", "")), ylabel = "Density",
              title = string(_opt(spec, "label", _opt(spec, "family", ""))))
    isempty(v) || hist!(ax, v; bins = _bins(length(v)), normalization = :pdf, color = (_color(1), 0.5),
                        strokewidth = 1, strokecolor = :black)
    if haskey(spec.data, "curve_x") && haskey(spec.data, "curve_y")
        cx = _nanfloats(spec.data["curve_x"]); cy = _nanfloats(spec.data["curve_y"])
        lines!(ax, cx, cy; color = :red, linewidth = 2)
    end
    return ax
end

function _draw!(fig, ::Val{:bar_chart}, spec, data)
    levels = _labels(_dat(spec, "levels")); counts = _nanfloats(_dat(spec, "counts"))
    k = length(levels)
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "column", "")), ylabel = "Count",
              xticks = (collect(1:k), levels), xticklabelrotation = k > 6 ? π / 4 : 0.0)
    k == 0 || barplot!(ax, 1:k, counts; color = _color(1), strokewidth = 1, strokecolor = :black)
    return ax
end

function _mosaic_column!(ax, x0, w, props, colors)
    y0 = 0.0
    for (i, p) in enumerate(props)
        p > 0 && poly!(ax, Rect2f(x0, y0, w, p); color = colors[i], strokewidth = 1, strokecolor = :white)
        y0 += p
    end
end

function _draw!(fig, ::Val{:mosaic_plot}, spec, data)
    levels = _labels(_dat(spec, "levels")); counts = _nanfloats(_dat(spec, "counts"))
    tot = sum(counts)
    ax = Axis(fig[1, 1]; ylabel = "Proportion", xlabel = string(_opt(spec, "column", "")))
    hidexdecorations!(ax; label = false)
    props = tot > 0 ? counts ./ tot : zeros(length(counts))
    _mosaic_column!(ax, 0.0, 1.0, props, [_color(i) for i in eachindex(levels)])
    y0 = 0.0
    for (i, p) in enumerate(props)
        p > 0.02 && text!(ax, 0.5, y0 + p / 2; text = levels[i], align = (:center, :center), fontsize = 11)
        y0 += p
    end
    xlims!(ax, 0, 1); ylims!(ax, 0, 1)
    return ax
end

function _draw!(fig, ::Val{:mosaic}, spec, data)
    xl = _labels(_dat(spec, "x_levels")); yl = _labels(_dat(spec, "y_levels"))
    M = Matrix{Float64}(_dat(spec, "counts"))
    size(M) == (length(yl), length(xl)) || (M = permutedims(M))
    size(M) == (length(yl), length(xl)) || throw(ArgumentError("mosaic counts do not match the level counts."))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "x", "")), ylabel = string(_opt(spec, "y", "")))
    coltot = vec(sum(M; dims = 1)); tot = sum(coltot)
    x0 = 0.0
    centers = Float64[]
    for j in eachindex(xl)
        w = tot > 0 ? coltot[j] / tot : 1 / length(xl)
        props = coltot[j] > 0 ? M[:, j] ./ coltot[j] : zeros(length(yl))
        _mosaic_column!(ax, x0, w, props, [_color(i) for i in eachindex(yl)])
        push!(centers, x0 + w / 2)
        x0 += w
    end
    ax.xticks = (centers, xl)
    ylims!(ax, 0, 1); xlims!(ax, 0, 1)
    Legend(fig[1, 2], [PolyElement(color = _color(i)) for i in eachindex(yl)], yl, string(_opt(spec, "y", "")))
    return ax
end

# Fit Y by X / Fit Model -----------------------------------------------------------

function _draw!(fig, ::Val{:scatter}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "x", "")), ylabel = string(_opt(spec, "y", "")))
    scatter!(ax, x, y; color = _color(1), markersize = 7)
    return ax
end

function _ellipse(x::Vector{Float64}, y::Vector{Float64}, p::Real)
    n = length(x)
    n >= 3 || return Float64[], Float64[]
    μ = [mean(x), mean(y)]
    S = cov(hcat(x, y))
    E = eigen(Symmetric(S))
    c = sqrt(-2 * log(1 - p))
    θ = range(0, 2π; length = 100)
    pts = [μ .+ E.vectors * (c .* sqrt.(max.(E.values, 0.0)) .* [cos(t), sin(t)]) for t in θ]
    return Float64[q[1] for q in pts], Float64[q[2] for q in pts]
end

function _draw!(fig, ::Val{:density_ellipse}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y"))
    p = Float64(_opt(spec, "probability", 0.95))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "x", "")), ylabel = string(_opt(spec, "y", "")),
              title = "Density Ellipse P = $(p)")
    scatter!(ax, x, y; color = _color(1), markersize = 7)
    keep = [i for i in eachindex(x) if isfinite(x[i]) && isfinite(y[i])]
    ex, ey = _ellipse(x[keep], y[keep], p)
    isempty(ex) || lines!(ax, ex, ey; color = :red, linewidth = 2)
    return ax
end

function _draw!(fig, ::Val{:oneway_plot}, spec, data)
    levels = _labels(_dat(spec, "levels")); groups = _dat(spec, "groups")
    k = length(levels)
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "x", "")), ylabel = string(_opt(spec, "y", "")),
              xticks = (collect(1:k), levels))
    allv = Float64[]
    for (i, g) in enumerate(groups)
        v = _floats(g)
        append!(allv, v)
        isempty(v) && continue
        if _opt(spec, "box_plots", false)
            boxplot!(ax, fill(Float64(i), length(v)), v; width = 0.5, color = (_color(i), 0.4), show_outliers = true)
        end
        scatter!(ax, fill(Float64(i), length(v)) .+ 0.08 .* (rand(length(v)) .- 0.5), v; color = _color(i), markersize = 6)
        m = mean(v)
        lines!(ax, [i - 0.3, i + 0.3], [m, m]; color = :black, linewidth = 2)
    end
    isempty(allv) || hlines!(ax, [mean(allv)]; color = :gray, linestyle = :dash)
    return ax
end

function _draw!(fig, ::Val{:logistic_plot}, spec, data)
    levels = _labels(_dat(spec, "levels"))
    ax = Axis(fig[1, 1]; xlabel = string(_dat(spec, "x")), ylabel = string(_opt(spec, "y", "")), limits = (nothing, (0, 1)))
    haskey(spec.data, "x_values") || throw(NeedsData("needs x_values and probabilities in the spec"))
    xv = _nanfloats(spec.data["x_values"]); P = Matrix{Float64}(spec.data["probabilities"])
    actual = _labels(spec.data["actual"])
    order = sortperm(xv)
    L = length(levels)
    cum = cumsum(P[order, :]; dims = 2)
    for k in 1:(L - 1)
        lines!(ax, xv[order], cum[:, k]; color = :black, linewidth = 1.5)
    end
    for (k, lv) in enumerate(levels)
        idx = [i for i in eachindex(actual) if actual[i] == lv]
        isempty(idx) && continue
        scatter!(ax, xv[idx], fill((k - 0.5) / L, length(idx)); color = _color(k), markersize = 6, label = lv)
    end
    axislegend(ax; position = :rt)
    return ax
end

_sls_zh(spec) = startswith(lowercase(string(_opt(spec, "language", "en"))), "zh")
_sls_p(p) = p isa Real && isfinite(p) ? (p < .0001 ? "<.0001" : "=" * string(round(p; digits = 4))) : "=—"

function _sls_scatter!(ax, spec, x, y)
    hidden = get(spec.data, "hidden", falses(length(x)))
    colors = get(spec.data, "colors", zeros(Int, length(x)))
    markers = get(spec.data, "markers", zeros(Int, length(x)))
    # These slots use QingFeng's row-state palette (the same as the data grid),
    # not raw uninterpreted codes in an imported row-state block.
    palette = ["#4b75b1", "#d6463d", "#3a945f", "#ab64be", "#e0972b", "#3aa5b0",
               "#cf6b99", "#817748", "#646464", "#414b96", "#9b394d", "#488685"]
    shapes = [:circle, :rect, :utriangle, :diamond, :cross, :xcross, :circle, :rect]
    groups = Dict{Tuple{Int,Int},Vector{Int}}()
    for i in eachindex(x)
        (!hidden[i] && isfinite(x[i]) && isfinite(y[i])) || continue
        push!(get!(groups, (Int(colors[i]), Int(markers[i])), Int[]), i)
    end
    for ((c, m), idx) in sort!(collect(groups); by = first)
        color = c == 0 ? :black : palette[mod1(c, length(palette))]
        shape = m == 0 ? :circle : m == 9 ? :star8 : shapes[mod1(m, length(shapes))]
        hollow = m in (7, 8)
        scatter!(ax, x[idx], y[idx]; color = hollow ? :transparent : color,
            marker = shape, markersize = m == 0 ? 5 : m == 9 ? 11 : 8,
            strokecolor = color, strokewidth = hollow ? 1 : 0)
    end
end

function _sls_curves!(ax, spec)
    if haskey(spec.data, "curve_x")
        x = _nanfloats(spec.data["curve_x"])
        y = _nanfloats(spec.data["curve_y"])
        lower = _nanfloats(spec.data["lower"])
        upper = _nanfloats(spec.data["upper"])
        band!(ax, x, lower, upper; color = (:red, .13))
        lines!(ax, x, lower; color = (:red, .40), linewidth = .8)
        lines!(ax, x, upper; color = (:red, .40), linewidth = .8)
        lines!(ax, x, y; color = :red, linewidth = 1.6)
    end
    if haskey(spec.data, "mean_response")
        hlines!(ax, [spec.data["mean_response"]]; color = "#4169ff", linewidth = 1.1)
    end
end

function _draw!(fig, ::Val{:actual_by_predicted}, spec, data)
    fitted = _nanfloats(_dat(spec, "fitted"))
    y = string(_opt(spec, "y", ""))
    # Inline actual values are essential for By reports: rows are local to
    # their fitted subgroup, whereas render_report may receive the full table.
    actual = haskey(spec.data, "actual") ? _nanfloats(spec.data["actual"]) :
        _nanfloats(_column(data, y)[_dat(spec, "rows")])
    zh = _sls_zh(spec)
    xlabel = "$y " * (zh ? "预测值" : "Predicted")
    if haskey(spec.data, "rmse")
        xlabel *= " RMSE=" * string(round(spec.data["rmse"]; digits = 4)) *
            " RSq=" * string(round(spec.data["rsquare"]; digits = 2)) *
            "\n" * (zh ? "p值" : "PValue") * _sls_p(get(spec.data, "p", NaN))
    end
    ax = Axis(fig[1, 1]; xlabel = xlabel, ylabel = "$y " * (zh ? "实际值" : "Actual"),
        title = _opt(spec, "compact_report", false) ? "" : "Actual by Predicted Plot",
        xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
        xgridvisible = false, ygridvisible = false)
    _sls_curves!(ax, spec)
    _sls_scatter!(ax, spec, fitted, actual)
    lo = min(minimum(filter(isfinite, fitted); init = Inf), minimum(filter(isfinite, actual); init = Inf))
    hi = max(maximum(filter(isfinite, fitted); init = -Inf), maximum(filter(isfinite, actual); init = -Inf))
    if isfinite(lo) && isfinite(hi)
        haskey(spec.data, "curve_x") || lines!(ax, [lo, hi], [lo, hi]; color = :red)
        pad = max((hi - lo) * .04, .05)
        xlims!(ax, lo - pad, hi + pad); ylims!(ax, lo - pad, hi + pad)
    end
    return ax
end

function _draw!(fig, ::Val{:effect_leverage}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "actual"))
    response = string(_opt(spec, "y", "")); effect = string(_opt(spec, "effect", ""))
    zh = _sls_zh(spec)
    ax = Axis(fig[1, 1]; xlabel = "$effect " * (zh ? "杠杆率" : "Leverage") * ", P" * _sls_p(get(spec.data, "p", NaN)),
        ylabel = "$response " * (zh ? "杠杆残差" : "Leverage Residual"),
        xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
        xticks = LinearTicks(7),
        xgridvisible = false, ygridvisible = false)
    _sls_curves!(ax, spec)
    _sls_scatter!(ax, spec, x, y)
    if haskey(spec.data, "curve_x")
        cx = _nanfloats(spec.data["curve_x"])
        xlims!(ax, first(cx), last(cx))
    end
    haskey(spec.options, "ylimits") && ylims!(ax, spec.options["ylimits"]...)
    return ax
end

function _draw!(fig, ::Val{:residual_by_predicted}, spec, data)
    fitted = _nanfloats(_dat(spec, "fitted")); resid = _nanfloats(_dat(spec, "residuals"))
    y = string(_opt(spec, "y", ""))
    zh = _sls_zh(spec)
    ax = Axis(fig[1, 1]; xlabel = "$y " * (zh ? "预测值" : "Predicted"), ylabel = "$y " * (zh ? "残差" : "Residual"),
        title = _opt(spec, "compact_report", false) ? "" : "Residual by Predicted Plot",
        xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
        xgridvisible = false, ygridvisible = false)
    hlines!(ax, [0.0]; color = RGBf(0.26, 0.50, 0.88), linestyle = :solid, linewidth = 1.2)
    _sls_scatter!(ax, spec, fitted, resid)
    return ax
end

function _draw!(fig, ::Val{:residual_by_row}, spec, data)
    rows = Float64.(collect(_dat(spec, "rows")))
    resid = _nanfloats(_dat(spec, "residuals"))
    zh = _sls_zh(spec)
    ax = Axis(fig[1, 1];
        xlabel = zh ? "行号" : "Row Number",
        ylabel = zh ? "残差" : "Residual",
        title = _opt(spec, "compact_report", false) ? "" : "Residual by Row Plot",
        xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
        xgridvisible = false, ygridvisible = false)
    hlines!(ax, [0.0]; color = RGBf(0.26, 0.50, 0.88), linestyle = :solid, linewidth = 1.2)
    _sls_scatter!(ax, spec, rows, resid)
    return ax
end

function _draw!(fig, ::Val{:studentized_residuals}, spec, data)
    rows = Float64.(collect(_dat(spec, "rows")))
    vals = _nanfloats(_dat(spec, "values"))
    bonf = Float64(get(spec.data, "bonferroni_limit", NaN))
    indiv = Float64(get(spec.data, "indiv_limit", NaN))
    zh = _sls_zh(spec)
    ax = Axis(fig[1, 1];
        xlabel = zh ? "行号" : "Row Number",
        ylabel = zh ? "学生化残差" : "Studentized Residual",
        title = _opt(spec, "compact_report", false) ? "" : "Studentized Residuals",
        xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
        xgridvisible = false, ygridvisible = false)
    hlines!(ax, [0.0]; color = RGBf(0.26, 0.50, 0.88), linestyle = :solid, linewidth = 1.0)
    if isfinite(indiv)
        hlines!(ax, [-indiv, indiv]; color = RGBf(0.18, 0.62, 0.32), linestyle = :solid, linewidth = 1.1)
    end
    if isfinite(bonf)
        hlines!(ax, [-bonf, bonf]; color = RGBf(0.85, 0.22, 0.28), linestyle = :solid, linewidth = 1.1)
    end
    _sls_scatter!(ax, spec, rows, vals)
    lim = max(isfinite(bonf) ? bonf : 0.0, isfinite(indiv) ? indiv : 0.0,
              maximum(abs, filter(isfinite, vals); init = 2.0)) * 1.15
    ylims!(ax, -lim, lim)
    return ax
end

function _draw!(fig, ::Val{:residual_normal_quantile}, spec, data)
    z = _nanfloats(_dat(spec, "quantiles"))
    r = _nanfloats(_dat(spec, "residuals"))
    y = string(_opt(spec, "y", ""))
    zh = _sls_zh(spec)
    tick_z = haskey(spec.data, "tick_z") ? _nanfloats(spec.data["tick_z"]) : Float64[]
    tick_lbls = haskey(spec.data, "tick_labels") ? _labels(spec.data["tick_labels"]) : String[]
    ax = if !isempty(tick_z) && length(tick_z) == length(tick_lbls)
        Axis(fig[1, 1];
            xlabel = zh ? "正态分位数" : "Normal Quantile",
            ylabel = "$y " * (zh ? "残差" : "Residual"),
            title = _opt(spec, "compact_report", false) ? "" : "Residual Normal Quantile Plot",
            xticks = (tick_z, tick_lbls), xticklabelrotation = π / 2,
            xlabelsize = 13, ylabelsize = 13, xticklabelsize = 10, yticklabelsize = 12,
            xgridvisible = false, ygridvisible = false)
    else
        Axis(fig[1, 1];
            xlabel = zh ? "正态分位数" : "Normal Quantile",
            ylabel = "$y " * (zh ? "残差" : "Residual"),
            title = _opt(spec, "compact_report", false) ? "" : "Residual Normal Quantile Plot",
            xlabelsize = 13, ylabelsize = 13, xticklabelsize = 12, yticklabelsize = 12,
            xgridvisible = false, ygridvisible = false)
    end
    if haskey(spec.data, "curve_x") && haskey(spec.data, "curve_y")
        cx = _nanfloats(spec.data["curve_x"])
        cy = _nanfloats(spec.data["curve_y"])
        lines!(ax, cx, cy; color = RGBf(0.84, 0.25, 0.30), linewidth = 1.3)
        if haskey(spec.data, "lower") && haskey(spec.data, "upper")
            lo = _nanfloats(spec.data["lower"])
            hi = _nanfloats(spec.data["upper"])
            lines!(ax, cx, lo; color = RGBf(0.84, 0.25, 0.30), linestyle = :dash, linewidth = 1.0)
            lines!(ax, cx, hi; color = RGBf(0.84, 0.25, 0.30), linestyle = :dash, linewidth = 1.0)
        end
    end
    _sls_scatter!(ax, spec, z, r)
    if !isempty(tick_z)
        xlims!(ax, first(tick_z) - 0.15, last(tick_z) + 0.15)
    end
    return ax
end

# Multivariate -------------------------------------------------------------------

function _draw!(fig, ::Val{:scatterplot_matrix}, spec, data)
    cols = _labels(_dat(spec, "columns"))
    k = length(cols)
    vals = [_nanfloats(_column(data, c)) for c in cols]
    ellipses = _opt(spec, "density_ellipses", false)
    p = Float64(_opt(spec, "level", 0.95))
    axes = Matrix{Any}(undef, k, k)
    for i in 1:k, j in 1:k
        ax = Axis(fig[i, j])
        axes[i, j] = ax
        if i == j
            hidedecorations!(ax); hidespines!(ax)
            text!(ax, 0.5, 0.5; text = cols[i], align = (:center, :center), fontsize = 12)
            xlims!(ax, 0, 1); ylims!(ax, 0, 1)
        else
            scatter!(ax, vals[j], vals[i]; color = _color(1), markersize = 4)
            if ellipses
                keep = [r for r in eachindex(vals[j]) if isfinite(vals[j][r]) && isfinite(vals[i][r])]
                ex, ey = _ellipse(vals[j][keep], vals[i][keep], p)
                isempty(ex) || lines!(ax, ex, ey; color = :red)
            end
            i == k || hidexdecorations!(ax; grid = false)
            j == 1 || hideydecorations!(ax; grid = false)
        end
    end
    return axes
end

function _draw!(fig, ::Val{:outlier_distances}, spec, data)
    rows = _nanfloats(_dat(spec, "rows")); d = _nanfloats(_dat(spec, "distances"))
    ax = Axis(fig[1, 1]; xlabel = "Row", ylabel = "Distance")
    scatterlines!(ax, rows, d; color = _color(1), markersize = 5)
    ucl = _opt(spec, "ucl", NaN)
    (ucl isa Real && isfinite(ucl)) && hlines!(ax, [Float64(ucl)]; color = :red, linestyle = :dash, label = "UCL")
    return ax
end

_two_columns(M) = (A = Matrix{Float64}(M); size(A, 2) >= 2 ? (A[:, 1], A[:, 2]) : (A[:, 1], zeros(size(A, 1))))

function _draw!(fig, ::Val{:score_plot}, spec, data)
    x, y = _two_columns(_dat(spec, "scores"))
    names = _labels(_opt(spec, "columns", ["Prin1", "Prin2"]))
    ax = Axis(fig[1, 1]; xlabel = get(names, 1, "1"), ylabel = get(names, 2, "2"), title = "Score Plot")
    scatter!(ax, x, y; color = _color(1), markersize = 6)
    hlines!(ax, [0.0]; color = :gray, linestyle = :dash); vlines!(ax, [0.0]; color = :gray, linestyle = :dash)
    return ax
end

function _loadings!(fig, spec, key::String, varkey::String, title::String)
    x, y = _two_columns(_dat(spec, key))
    names = _labels(_opt(spec, varkey, ["v$i" for i in eachindex(x)]))
    ax = Axis(fig[1, 1]; title = title, aspect = DataAspect())
    θ = range(0, 2π; length = 200)
    lines!(ax, cos.(θ), sin.(θ); color = :gray, linestyle = :dot)
    for i in eachindex(x)
        lines!(ax, [0.0, x[i]], [0.0, y[i]]; color = _color(1))
        text!(ax, x[i], y[i]; text = get(names, i, string(i)), align = (:left, :bottom), fontsize = 10)
    end
    lim = max(1.1, maximum(abs, vcat(x, y); init = 1.0) * 1.1)
    xlims!(ax, -lim, lim); ylims!(ax, -lim, lim)
    return ax
end

_draw!(fig, ::Val{:loading_plot}, spec, data) = _loadings!(fig, spec, "loadings", "variables", "Loading Plot")
_draw!(fig, ::Val{:factor_loading_plot}, spec, data) = _loadings!(fig, spec, "loadings", "variables", "Factor Loading Plot")

function _draw!(fig, ::Val{:scree_plot}, spec, data)
    ev = _nanfloats(_dat(spec, "eigenvalues"))
    ax = Axis(fig[1, 1]; xlabel = "Number of Components", ylabel = "Eigenvalue", title = "Scree Plot")
    scatterlines!(ax, 1:length(ev), ev; color = _color(1))
    hlines!(ax, [1.0]; color = :gray, linestyle = :dash)
    return ax
end

function _groups!(ax, x, y, groups)
    names = unique(groups)
    for (i, g) in enumerate(names)
        idx = [r for r in eachindex(groups) if groups[r] == g]
        scatter!(ax, x[idx], y[idx]; color = _color(i), markersize = 6, label = string(g))
    end
    isempty(names) || axislegend(ax; position = :rt)
end

function _draw!(fig, ::Val{:canonical_plot}, spec, data)
    x, y = _two_columns(_dat(spec, "scores"))
    groups = _labels(_dat(spec, "groups"))
    ax = Axis(fig[1, 1]; xlabel = "Canonical1", ylabel = "Canonical2", title = "Canonical Plot")
    _groups!(ax, x, y, groups)
    return ax
end

function _draw!(fig, ::Val{:cluster_biplot}, spec, data)
    x, y = _two_columns(_dat(spec, "scores"))
    clusters = _labels(_dat(spec, "clusters"))
    ax = Axis(fig[1, 1]; xlabel = "Prin1", ylabel = "Prin2", title = "Biplot")
    _groups!(ax, x, y, clusters)
    return ax
end

# Dendrogram: merges in the Clustering.jl convention (negative = leaf, positive = earlier merge).
function _draw!(fig, ::Val{:dendrogram}, spec, data)
    merges = Matrix{Int}(_dat(spec, "merges")); heights = _nanfloats(_dat(spec, "heights"))
    labels = _labels(_opt(spec, "labels", get(spec.data, "labels", String[])))
    nsteps = size(merges, 1)
    n = nsteps + 1
    order = Int[]
    function visit(id)
        if id < 0
            push!(order, -id)
        else
            visit(merges[id, 1]); visit(merges[id, 2])
        end
    end
    nsteps >= 1 ? visit(nsteps) : push!(order, 1)
    xpos = zeros(n)
    for (k, leaf) in enumerate(order)
        xpos[leaf] = k
    end
    cx = zeros(nsteps); ch = zeros(nsteps)
    coord(id) = id < 0 ? (xpos[-id], 0.0) : (cx[id], ch[id])
    ax = Axis(fig[1, 1]; ylabel = "Distance", title = "Dendrogram",
              xticks = (collect(1:n), length(labels) == n ? labels[order] : string.(order)),
              xticklabelrotation = n > 12 ? π / 2 : 0.0)
    for s in 1:nsteps
        (xa, ha) = coord(merges[s, 1]); (xb, hb) = coord(merges[s, 2])
        h = heights[s]
        cx[s] = (xa + xb) / 2; ch[s] = h
        lines!(ax, [xa, xa, xb, xb], [ha, h, h, hb]; color = :black)
    end
    k = _opt(spec, "nclusters", 0)
    if k isa Integer && 1 < k <= nsteps
        cut = (heights[nsteps - k + 1] + heights[nsteps - k + 2 > nsteps ? nsteps : nsteps - k + 2]) / 2
        hlines!(ax, [cut]; color = :red, linestyle = :dash)
    end
    return ax
end

function _draw!(fig, ::Val{:root_mean_press_plot}, spec, data)
    f = _nanfloats(_dat(spec, "factors")); v = _nanfloats(_dat(spec, "values"))
    ax = Axis(fig[1, 1]; xlabel = "Number of Factors", ylabel = "Root Mean PRESS")
    scatterlines!(ax, f, v; color = _color(1))
    return ax
end

function _draw!(fig, ::Val{:vip_plot}, spec, data)
    names = _labels(_dat(spec, "predictors")); v = _nanfloats(_dat(spec, "vip"))
    k = length(names)
    ax = Axis(fig[1, 1]; ylabel = "VIP", xticks = (collect(1:k), names), xticklabelrotation = k > 6 ? π / 4 : 0.0)
    k == 0 || barplot!(ax, 1:k, v; color = _color(1))
    hlines!(ax, [0.8]; color = :red, linestyle = :dash)
    return ax
end

# Control charts / Pareto ---------------------------------------------------------------

function _draw!(fig, ::Val{:control_chart}, spec, data)
    stat = _nanfloats(_dat(spec, "statistic")); center = _nanfloats(_dat(spec, "center"))
    lcl = _nanfloats(_dat(spec, "lcl")); ucl = _nanfloats(_dat(spec, "ucl"))
    labels = _labels(_dat(spec, "labels"))
    n = length(stat)
    idx = collect(1.0:n)
    markers = get(spec.data, "row_markers", Int[])
    colors = get(spec.data, "row_colors", Int[])
    individual = length(markers) == length(colors) == n && n > 0
    ax = Axis(fig[1, 1]; xlabel = individual ? "Subgroup" : "Sample", ylabel = string(_opt(spec, "ylabel", "")),
              xgridvisible = _opt(spec, "show_grid", true), ygridvisible = _opt(spec, "show_grid", true),
              title = individual ? "" : string(_opt(spec, "kind", "")) * " Chart")
    n <= 30 && length(labels) == n && (ax.xticks = (idx, labels))
    connect = _opt(spec, "connect_line", true)
    points = _opt(spec, "show_points", true)
    if _opt(spec, "zones", false) || _opt(spec, "shade_zones", false)
        sigma = _nanfloats(_dat(spec, "sigma"))
        for side in (-1, 1), zone in 1:3
            edge = center .+ (side * zone) .* sigma
            if _opt(spec, "shade_zones", false)
                inner = center .+ (side * (zone - 1)) .* sigma
                band!(ax, idx, min.(inner, edge), max.(inner, edge); color = ((:seagreen, :gold, :crimson)[zone], 0.09))
            end
            zone < 3 && _opt(spec, "zones", false) && lines!(ax, idx, edge; color = :gray, linestyle = :dot)
        end
    end
    if individual
        connect && lines!(ax, idx, stat; color = :gray)
        shapes = [marker == 3 ? :utriangle : :circle for marker in markers]
        strokes = [color == 2 ? :crimson : color in (0, 3) ? :seagreen : :steelblue for color in colors]
        points && scatter!(ax, idx, stat; marker = shapes, color = :white, strokecolor = strokes, strokewidth = 1, markersize = 7)
    else
        connect && lines!(ax, idx, stat; color = _color(1))
        points && scatter!(ax, idx, stat; color = _color(1), markersize = 6)
    end
    _opt(spec, "show_center", true) && lines!(ax, idx, center; color = :green, label = "Avg")
    _opt(spec, "show_lower", true) && lines!(ax, idx, lcl; color = :red, linestyle = individual ? :solid : :dash, label = "LCL")
    _opt(spec, "show_upper", true) && lines!(ax, idx, ucl; color = :red, linestyle = individual ? :solid : :dash, label = "UCL")
    reference = _opt(spec, "extra_limit", nothing)
    reference isa Real && isfinite(reference) && hlines!(ax, [reference]; color = :steelblue)
    show_specs = false
    for (key, label) in (("lsl", "LSL"), ("usl", "USL"), ("target", "Target"))
        limit = _opt(spec, key, nothing)
        limit isa Real && isfinite(limit) || continue
        hlines!(ax, [Float64(limit)]; color = :darkorange, linestyle = :dot, linewidth = 2, label)
        show_specs = true
    end
    show_specs && axislegend(ax; position = :rt)
    viol = [Int(v) for v in get(spec.data, "violations", Int[]) if 1 <= v <= n]
    points && !isempty(viol) && scatter!(ax, idx[viol], stat[viol]; color = :red, markersize = 10, marker = :xcross)
    phases = get(spec.data, "phase", Any[])
    if length(phases) == n
        for i in 2:n
            phases[i] == phases[i - 1] || vlines!(ax, [i - 0.5]; color = :gray, linestyle = :dot)
        end
    end
    return ax
end

function _draw!(fig, ::Val{:cusum}, spec, data)
    high = _nanfloats(_dat(spec, "high")); low = _nanfloats(_dat(spec, "low"))
    h = Float64(_dat(spec, "h"))
    n = length(high)
    idx = collect(1.0:n)
    ax = Axis(fig[1, 1]; xlabel = "Sample", ylabel = string(_opt(spec, "ylabel", "Cumulative Sum")), title = "CUSUM Chart")
    draw = _opt(spec, "show_points", true) ? (_opt(spec, "connect_line", true) ? scatterlines! : scatter!) : lines!
    draw(ax, idx, high; color = _color(1), label = "S+")
    if _opt(spec, "two_sided", true) && length(low) == n && any(isfinite, low)
        draw(ax, idx, -low; color = _color(2), label = "S-")
        hlines!(ax, [-h]; color = :red, linestyle = :dash)
    end
    hlines!(ax, [h]; color = :red, linestyle = :dash, label = "H")
    axislegend(ax; position = :lt)
    return ax
end

function _draw!(fig, ::Val{:oc_curve}, spec, data)
    x = _nanfloats(_dat(spec, "x")); d = _nanfloats(_dat(spec, "detection"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "Process Mean")),
              ylabel = string(_opt(spec, "ylabel", "Probability of Detection")), title = "OC Curve",
              limits = (nothing, (0, 1.02)))
    lines!(ax, x, d; color = _color(1), linewidth = 2)
    return ax
end

function _draw!(fig, ::Val{:capability_histogram}, spec, data)
    v = _floats(_dat(spec, "values"))
    col = string(_opt(spec, "column", ""))
    density = !isempty(v) && haskey(spec.options, "within_sigma") && haskey(spec.options, "overall_sigma")
    ax = Axis(fig[1, 1]; xlabel = col, ylabel = density ? "Density" : "Count", title = "Capability: " * col)
    isempty(v) || hist!(ax, v; bins = get(spec.data, "edges", _bins(length(v))), normalization = density ? :pdf : :none,
                        color = (:seagreen, 0.32), strokewidth = 1, strokecolor = :gray)
    lsl = _opt(spec, "lsl", NaN)
    target = _opt(spec, "target", NaN)
    usl = _opt(spec, "usl", NaN)
    has_leg = false
    if density
        center = mean(v)
        for (key, label, style, color) in (("overall_sigma", "Overall", :dot, :black), ("within_sigma", "Within", :solid, :royalblue))
            sigma = spec.options[key]
            grid = range(center - 3.5sigma, center + 3.5sigma; length = 201)
            curve = [exp(-0.5 * ((point - center) / sigma)^2) / (sigma * sqrt(2pi)) for point in grid]
            lines!(ax, grid, curve; color, linestyle = style, linewidth = 2, label)
        end
        has_leg = true
    end
    if lsl isa Real && isfinite(lsl)
        vlines!(ax, [Float64(lsl)]; color = :red, linestyle = :dash, linewidth = 2, label = "LSL")
        has_leg = true
    end
    if target isa Real && isfinite(target)
        vlines!(ax, [Float64(target)]; color = :green, linestyle = :solid, linewidth = 2, label = "Target")
        has_leg = true
    end
    if usl isa Real && isfinite(usl)
        vlines!(ax, [Float64(usl)]; color = :red, linestyle = :dash, linewidth = 2, label = "USL")
        has_leg = true
    end
    has_leg && axislegend(ax; position = :rt)
    return ax
end

function _draw!(fig, ::Val{:matched_pairs}, spec, data)
    m = _nanfloats(_dat(spec, "mean")); d = _nanfloats(_dat(spec, "diff"))
    xname = string(_opt(spec, "x", "Y1")); yname = string(_opt(spec, "y", "Y2"))
    ax = Axis(fig[1, 1]; xlabel = "Mean($(xname), $(yname))",
              ylabel = "Difference: $(yname) - $(xname)", title = "Matched Pairs")
    scatter!(ax, m, d; color = _color(1), markersize = 6)
    hlines!(ax, [0.0]; color = :gray, linestyle = :dot)
    md = get(spec.data, "mean_diff", NaN)
    lo = get(spec.data, "ci_low", NaN)
    hi = get(spec.data, "ci_high", NaN)
    (md isa Real && isfinite(md)) && hlines!(ax, [Float64(md)]; color = :red, linewidth = 2, label = "Mean Diff")
    if lo isa Real && hi isa Real && isfinite(lo) && isfinite(hi)
        hlines!(ax, [Float64(lo), Float64(hi)]; color = :red, linestyle = :dash, label = "CI")
    end
    axislegend(ax; position = :rt)
    return ax
end

function _right_axis!(fig, ax, ylabel)
    ax2 = Axis(fig[1, 1]; yaxisposition = :right, ylabel = ylabel)
    hidespines!(ax2)
    hidexdecorations!(ax2)
    linkxaxes!(ax, ax2)
    return ax2
end

function _draw!(fig, ::Val{:pareto}, spec, data)
    causes = _labels(_dat(spec, "causes")); counts = _nanfloats(_dat(spec, "counts"))
    cum = _nanfloats(_dat(spec, "cum_percent"))
    k = length(causes)
    ax = Axis(fig[1, 1]; ylabel = _opt(spec, "percent_scale", false) ? "Percent" : "Count",
              xticks = (collect(1:k), causes), xticklabelrotation = k > 6 ? π / 4 : 0.0, title = "Pareto Plot")
    tot = sum(counts)
    heights = _opt(spec, "percent_scale", false) && tot > 0 ? 100 .* counts ./ tot : counts
    k == 0 || barplot!(ax, 1:k, heights; color = _color(1), strokewidth = 1, strokecolor = :black)
    if _opt(spec, "cum_percent_curve", true) && k > 0
        ax2 = _right_axis!(fig, ax, "Cum Percent")
        scatterlines!(ax2, 1:k, cum; color = :red)
        ylims!(ax2, 0, 105)
    end
    return ax
end

# DOE -----------------------------------------------------------------------------------

function _draw!(fig, ::Val{:design_fds}, spec, data)
    ax = Axis(fig[1, 1]; xlabel=string(_opt(spec, "xlabel", "Fraction of Design Space")),
        ylabel=string(_opt(spec, "ylabel", "Relative prediction variance")))
    lines!(ax, _floats(_dat(spec, "x")), _floats(_dat(spec, "y")); color=_color(1))
    vlines!(ax, [.8]; color=:gray, linestyle=:dash)
    return ax
end

function _draw!(fig, ::Val{:design_leverage}, spec, data)
    ax = Axis(fig[1, 1]; xlabel=string(_opt(spec, "xlabel", "Original table row")),
        ylabel=string(_opt(spec, "ylabel", "Leverage")))
    scatter!(ax, _floats(_dat(spec, "x")), _floats(_dat(spec, "y")); color=_color(1))
    return ax
end

function _draw!(fig, ::Val{:color_map_correlations}, spec, data)
    names = _labels(_dat(spec, "names")); M = Matrix{Float64}(_dat(spec, "matrix"))
    n = length(names)
    ax = Axis(fig[1, 1]; xticks = (collect(1:n), names), yticks = (collect(1:n), names),
              xticklabelrotation = π / 2, title = "Color Map on Correlations", aspect = DataAspect())
    ax.yreversed = true
    hm = heatmap!(ax, 1:n, 1:n, permutedims(abs.(M)); colormap = :Blues, colorrange = (0, 1))
    Colorbar(fig[1, 2], hm; label = "|Correlation|")
    return ax
end

# Partition -------------------------------------------------------------------------------

function _draw!(fig, ::Val{:partition_tree}, spec, data)
    ids = Int.(_dat(spec, "id")); parents = Int.(_dat(spec, "parent"))
    labels = _labels(_dat(spec, "label")); counts = _dat(spec, "count")
    means = _nanfloats(_dat(spec, "mean")); probs = get(spec.data, "probs", nothing)
    levels = _labels(_opt(spec, "levels", String[]))
    n = length(ids)
    children = Dict{Int,Vector{Int}}()
    for (i, p) in enumerate(parents)
        p == 0 || push!(get!(children, p, Int[]), ids[i])
    end
    depth = zeros(Int, n)
    for i in 1:n
        d = 0; p = parents[i]
        while p != 0
            d += 1; p = parents[p]
        end
        depth[i] = d
    end
    xpos = zeros(n)
    counter = Ref(0)
    function place(id)
        kids = get(children, id, Int[])
        if isempty(kids)
            counter[] += 1
            xpos[id] = counter[]
        else
            foreach(place, kids)
            xpos[id] = mean(xpos[kids])
        end
    end
    roots = [ids[i] for i in 1:n if parents[i] == 0]
    foreach(place, roots)
    ax = Axis(fig[1, 1]; title = "Decision Tree")
    hidedecorations!(ax); hidespines!(ax)
    for i in 1:n
        p = parents[i]
        p == 0 || lines!(ax, [xpos[p], xpos[i]], [-depth[p], -depth[i]]; color = :gray)
    end
    for i in 1:n
        txt = labels[i] * "\nCount " * string(counts[i])
        if isfinite(means[i])
            txt *= "\nMean " * string(round(means[i]; sigdigits = 4))
        elseif probs !== nothing && !isempty(levels) && length(probs[i]) == length(levels)
            txt *= "\n" * join([levels[k] * " " * string(round(probs[i][k]; digits = 3)) for k in eachindex(levels)], "\n")
        end
        text!(ax, xpos[i], -depth[i]; text = txt, align = (:center, :center), fontsize = 9)
    end
    xlims!(ax, 0.3, max(counter[], 1) + 0.7)
    ylims!(ax, -(maximum(depth; init = 0) + 0.6), 0.6)
    return ax
end

# Profilers --------------------------------------------------------------------------------

function _draw!(fig, ::Val{:prediction_profiler}, spec, data)
    factors = sort!(collect(keys(spec.data)))
    response = string(_opt(spec, "response", ""))
    current = _opt(spec, "current", Dict{Symbol,Any}())
    axes = Any[]
    for (j, f) in enumerate(factors)
        d = spec.data[f]
        grid = d["grid"]; pred = _nanfloats(d["predicted"])
        lo = _nanfloats(get(d, "lower", Float64[])); hi = _nanfloats(get(d, "upper", Float64[]))
        ax = Axis(fig[1, j]; xlabel = f, ylabel = j == 1 ? response : "")
        if all(x -> x isa Real, grid)
            x = _nanfloats(grid)
            if length(lo) == length(x) && any(isfinite, lo)
                keep = [i for i in eachindex(x) if isfinite(lo[i]) && isfinite(hi[i])]
                isempty(keep) || band!(ax, x[keep], lo[keep], hi[keep]; color = (_color(1), 0.2))
            end
            lines!(ax, x, pred; color = _color(1), linewidth = 2)
            cur = get(current, Symbol(f), get(current, f, nothing))
            cur isa Real && vlines!(ax, [Float64(cur)]; color = :red, linestyle = :dash)
        else
            lv = _labels(grid)
            ax.xticks = (collect(1:length(lv)), lv)
            scatterlines!(ax, 1:length(lv), pred; color = _color(1))
            if length(lo) == length(lv) && any(isfinite, lo)
                rangebars!(ax, 1:length(lv), lo, hi; color = (_color(1), 0.6))
            end
        end
        j == 1 || hideydecorations!(ax; grid = false)
        push!(axes, ax)
    end
    length(axes) >= 2 && linkyaxes!(axes...)
    return axes
end

function _draw!(fig, ::Val{:contour_profiler}, spec, data)
    hx = _nanfloats(_dat(spec, "hgrid")); vy = _nanfloats(_dat(spec, "vgrid"))
    surfaces = _dat(spec, "surfaces")
    contours = _opt(spec, "contours", Dict{String,Any}())
    ax = Axis(fig[1, 1]; xlabel = string(_dat(spec, "horizontal")), ylabel = string(_dat(spec, "vertical")),
              title = "Contour Profiler")
    names = sort!(collect(keys(surfaces)))
    isempty(names) && return ax
    Z1 = Matrix{Float64}(surfaces[names[1]])
    cf = contourf!(ax, hx, vy, Z1; levels = 12, colormap = :viridis)
    Colorbar(fig[1, 2], cf; label = names[1])
    for (i, nm) in enumerate(names)
        c = get(contours, nm, nothing)
        c isa Real && isfinite(c) || continue
        contour!(ax, hx, vy, Matrix{Float64}(surfaces[nm]); levels = [Float64(c)], color = _color(i + 1), linewidth = 2)
    end
    return ax
end

# Survival family ----------------------------------------------------------------------------

function _draw!(fig, ::Val{:survival_plot}, spec, data)
    groups = _labels(_dat(spec, "groups")); times = _dat(spec, "time"); surv = _dat(spec, "survival")
    ax = Axis(fig[1, 1]; xlabel = "Time", ylabel = "Surviving", title = "Survival Plot", limits = (nothing, (0, 1.02)))
    for (i, g) in enumerate(groups)
        t = vcat(0.0, _nanfloats(times[i])); s = vcat(1.0, _nanfloats(surv[i]))
        stairs!(ax, t, s; step = :post, color = _color(i), label = g)
    end
    isempty(groups) || axislegend(ax; position = :rt)
    return ax
end

function _band_lines!(ax, x, est, lo, hi; color = _color(1))
    keep = [i for i in eachindex(x) if isfinite(x[i]) && isfinite(est[i])]
    isempty(keep) && return
    if length(lo) == length(x)
        k2 = [i for i in keep if isfinite(lo[i]) && isfinite(hi[i])]
        isempty(k2) || band!(ax, x[k2], lo[k2], hi[k2]; color = (color, 0.2))
    end
    lines!(ax, x[keep], est[keep]; color = color, linewidth = 2)
end

function _draw!(fig, ::Val{:life_profiler}, spec, data)
    x = _nanfloats(_dat(spec, "argument")); est = _nanfloats(_dat(spec, "estimate"))
    lo = _nanfloats(get(spec.data, "lower", Float64[])); hi = _nanfloats(get(spec.data, "upper", Float64[]))
    kind = string(_opt(spec, "kind", "distribution"))
    labels = Dict("distribution" => ("Time", "Probability"), "quantile" => ("Probability", "Time"),
                  "hazard" => ("Time", "Hazard"), "density" => ("Time", "Density"))
    xl, yl = get(labels, kind, ("x", "y"))
    ax = Axis(fig[1, 1]; xlabel = xl, ylabel = yl, title = string(_opt(spec, "label", kind)) * " — " *
                                                          string(_opt(spec, "distribution", "")))
    _band_lines!(ax, x, est, lo, hi)
    return ax
end

function _draw!(fig, ::Val{:life_by_x_scatter}, spec, data)
    xname = string(_opt(spec, "x", "")); yname = string(_opt(spec, "y", ""))
    (isempty(xname) || isempty(yname)) && throw(NeedsData("needs the x and y column names in the spec"))
    x = _nanfloats(_column(data, xname)); y = _nanfloats(_column(data, yname))
    cname = string(_opt(spec, "censor", ""))
    censored = isempty(cname) ? falses(length(x)) : [v isa Real && v != 0 for v in _column(data, cname)]
    ax = Axis(fig[1, 1]; xlabel = xname, ylabel = yname, title = "Scatterplot")
    obs = .!censored
    any(obs) && scatter!(ax, x[obs], y[obs]; color = _color(1), markersize = 7, label = "Failures")
    any(censored) && scatter!(ax, x[censored], y[censored]; color = :white, strokecolor = _color(1), strokewidth = 1.5,
                              markersize = 8, label = "Censored")
    axislegend(ax; position = :rt)
    return ax
end

function _draw!(fig, ::Val{:mcf_plot}, spec, data)
    age = _nanfloats(_dat(spec, "age")); mcf = _nanfloats(_dat(spec, "mcf"))
    lo = _nanfloats(get(spec.data, "lower", Float64[])); hi = _nanfloats(get(spec.data, "upper", Float64[]))
    ax = Axis(fig[1, 1]; xlabel = "Age", ylabel = "MCF", title = "MCF Plot" * (haskey(spec.options, "group") ? ": " * string(spec.options["group"]) : ""))
    if length(lo) == length(age)
        keep = [i for i in eachindex(age) if isfinite(lo[i]) && isfinite(hi[i])]
        isempty(keep) || band!(ax, age[keep], lo[keep], hi[keep]; color = (_color(1), 0.2))
    end
    stairs!(ax, age, mcf; step = :post, color = _color(1), linewidth = 2)
    return ax
end

function _draw!(fig, ::Val{:cumulative_events_plot}, spec, data)
    t = _nanfloats(_dat(spec, "time")); c = _nanfloats(_dat(spec, "cumulative"))
    f = _nanfloats(get(spec.data, "fitted", Float64[]))
    ax = Axis(fig[1, 1]; xlabel = "Time", ylabel = "Cumulative Events", title = "Cumulative Events Plot")
    stairs!(ax, t, c; step = :post, color = _color(1), label = "Observed")
    length(f) == length(t) && any(isfinite, f) && lines!(ax, t, f; color = :red, label = "Fitted")
    axislegend(ax; position = :lt)
    return ax
end

function _draw!(fig, ::Val{:mtbf_plot}, spec, data)
    t = _nanfloats(_dat(spec, "time")); m = _nanfloats(_dat(spec, "cumulative_mtbf"))
    ax = Axis(fig[1, 1]; xlabel = "Time", ylabel = "Cumulative MTBF", title = "MTBF Plot")
    keep = [i for i in eachindex(t) if isfinite(m[i])]
    isempty(keep) || scatterlines!(ax, t[keep], m[keep]; color = _color(1))
    return ax
end

function _draw!(fig, ::Val{:degradation_plot}, spec, data)
    yname = string(_opt(spec, "y", "")); tname = string(_opt(spec, "time", "")); lname = string(_opt(spec, "label", ""))
    if haskey(spec.data, "bands")
        residual = haskey(spec.data, "residuals")
        values = _nanfloats(_dat(spec, residual ? "residuals" : "observed"))
        times = _nanfloats(_dat(spec, "times"))
        labels = _dat(spec, "labels")
        percent = round(100 * _opt(spec, "confidence", 0.95); digits = 2)
        ax = Axis(fig[1, 1]; xlabel = tname, ylabel = residual ? "Residual" : yname,
                  title = residual ? "Residuals by Time" : "Stability · $percent% one-sided bounds")
        for (index, unit) in enumerate(_dat(spec, "units"))
            keep = labels .== unit
            color = _color(index)
            scatter!(ax, times[keep], values[keep]; color, markersize = 7, label = unit)
            residual && continue
            bounds = _dat(spec, "bands")[index]
            band!(ax, bounds.time, bounds.low, bounds.high; color = (color, 0.15))
            lines!(ax, bounds.time, bounds.fitted; color, linewidth = 2)
        end
        if residual
            hlines!(ax, [0.0]; color = :grey, linestyle = :dash)
        else
            limits = filter(isfinite, [_opt(spec, "upper_spec", NaN), _opt(spec, "lower_spec", NaN)])
            isempty(limits) || hlines!(ax, limits; color = :red, linestyle = :dash)
            expiration = _opt(spec, "expiration", NaN)
            isfinite(expiration) && vlines!(ax, [expiration]; color = :black, linestyle = :dot)
        end
        axislegend(ax; position = :rt)
        return ax
    end
    (isempty(yname) || isempty(tname) || isempty(lname)) && throw(NeedsData("needs the y, time and label column names in the spec"))
    y = _nanfloats(_column(data, yname)); t = _nanfloats(_column(data, tname)); u = _labels(_column(data, lname))
    rows = Int.(_dat(spec, "rows")); fitted = _nanfloats(_dat(spec, "fitted"))
    ax = Axis(fig[1, 1]; xlabel = tname, ylabel = yname, title = "Degradation")
    units = unique(u[rows])
    for (i, unit) in enumerate(units)
        idx = [r for r in rows if u[r] == unit]
        scatter!(ax, t[idx], y[idx]; color = _color(i), markersize = 6, label = unit)
        pos = [k for (k, r) in enumerate(rows) if u[r] == unit]
        if length(fitted) == length(rows) && !isempty(pos)
            o = sortperm(t[rows[pos]])
            lines!(ax, t[rows[pos]][o], fitted[pos][o]; color = _color(i))
        end
    end
    for key in ("upper_spec", "lower_spec")
        v = _opt(spec, key, NaN)
        (v isa Real && isfinite(v)) && hlines!(ax, [Float64(v)]; color = :red, linestyle = :dash)
    end
    length(units) <= 12 && !isempty(units) && axislegend(ax; position = :rt)
    return ax
end

function _draw!(fig, ::Val{:forecast_plot}, spec, data)
    period = _nanfloats(_dat(spec, "period")); expected = _nanfloats(_dat(spec, "expected"))
    cum = _nanfloats(get(spec.data, "cumulative", Float64[]))
    ax = Axis(fig[1, 1]; xlabel = "Period", ylabel = "Expected Failures", title = "Reliability Forecast")
    isempty(period) || barplot!(ax, period, expected; color = (_color(1), 0.8))
    if length(cum) == length(period) && !isempty(cum)
        ax2 = _right_axis!(fig, ax, "Cumulative")
        scatterlines!(ax2, period, cum; color = :red)
    end
    return ax
end

# Graph menu platforms (Priority 2A) ----------------------------------------------------

function _ternary_frame!(ax, a_lbl::String, b_lbl::String, c_lbl::String)
    h = sqrt(3.0) / 2.0
    hidedecorations!(ax)
    hidespines!(ax)
    lines!(ax, [0.0, 1.0, 0.5, 0.0], [0.0, 0.0, h, 0.0]; color = :black, linewidth = 1.5)
    for t in (0.2, 0.4, 0.6, 0.8)
        # Constant c = t
        lines!(ax, [0.5 * t, 1.0 - 0.5 * t], [h * t, h * t]; color = (:gray, 0.35), linestyle = :dot)
        # Constant b = t
        lines!(ax, [t, 0.5 + 0.5 * t], [0.0, h * (1.0 - t)]; color = (:gray, 0.35), linestyle = :dot)
        # Constant a = t
        lines!(ax, [1.0 - t, 0.5 * (1.0 - t)], [0.0, h * (1.0 - t)]; color = (:gray, 0.35), linestyle = :dot)
    end
    text!(ax, -0.02, -0.04; text = a_lbl, align = (:right, :top), fontsize = 12)
    text!(ax, 1.02, -0.04; text = b_lbl, align = (:left, :top), fontsize = 12)
    text!(ax, 0.5, h + 0.03; text = c_lbl, align = (:center, :bottom), fontsize = 12)
    xlims!(ax, -0.15, 1.15)
    ylims!(ax, -0.12, h + 0.12)
end

function _draw!(fig, ::Val{:graph_builder}, spec, data)
    elem = string(_opt(spec, "element", "points"))
    xl = string(_opt(spec, "xlabel", ""))
    yl = string(_opt(spec, "ylabel", ""))
    ttl = string(_opt(spec, "title", "Graph Builder"))
    show_leg = Bool(_opt(spec, "show_legend", true))
    has_x = haskey(spec.data, "x") || haskey(spec.data, "x_labels")
    has_y = haskey(spec.data, "y") || haskey(spec.data, "y_labels")
    x_num = get(spec.data, "x_numeric", false) == true
    y_num = get(spec.data, "y_numeric", false) == true
    groups = haskey(spec.data, "groups") ? _labels(spec.data["groups"]) : String[]

    ax = Axis(fig[1, 1]; xlabel = xl, ylabel = yl, title = ttl)
    if elem == "histogram"
        vals = y_num ? _floats(spec.data["y"]) : (x_num ? _floats(spec.data["x"]) : Float64[])
        isempty(vals) || hist!(ax, vals; bins = _bins(length(vals)), color = (_color(1), 0.78), strokewidth = 1, strokecolor = :black)
        return ax
    elseif !x_num && has_x && y_num && has_y
        xlabs = _labels(spec.data["x_labels"])
        yv = _nanfloats(spec.data["y"])
        cats = unique(xlabs)
        ax.xticks = (collect(1:length(cats)), cats)
        length(cats) > 6 && (ax.xticklabelrotation = π / 4)
        if elem == "boxplot"
            xs_idx = Float64[]; ys_fin = Float64[]
            for (ci, cat) in enumerate(cats), (k, lab) in enumerate(xlabs)
                if lab == cat && isfinite(yv[k])
                    push!(xs_idx, Float64(ci)); push!(ys_fin, yv[k])
                end
            end
            isempty(ys_fin) || boxplot!(ax, xs_idx, ys_fin; color = (_color(1), 0.7))
        elseif elem == "points"
            xs_idx = Float64[]; ys_fin = Float64[]
            for (ci, cat) in enumerate(cats), (k, lab) in enumerate(xlabs)
                if lab == cat && isfinite(yv[k])
                    push!(xs_idx, Float64(ci)); push!(ys_fin, yv[k])
                end
            end
            isempty(ys_fin) || scatter!(ax, xs_idx, ys_fin; color = _color(1), markersize = 7)
        else
            means = Float64[let vs = [yv[k] for k in eachindex(xlabs) if xlabs[k] == cat && isfinite(yv[k])]; isempty(vs) ? 0.0 : mean(vs) end for cat in cats]
            barplot!(ax, 1:length(cats), means; color = (_color(1), 0.8), strokewidth = 1, strokecolor = :black)
        end
        return ax
    elseif !x_num && has_x && !has_y
        xlabs = _labels(spec.data["x_labels"])
        cats = unique(xlabs)
        cnts = Float64[count(==(c), xlabs) for c in cats]
        ax.xticks = (collect(1:length(cats)), cats)
        barplot!(ax, 1:length(cats), cnts; color = (_color(1), 0.8), strokewidth = 1, strokecolor = :black)
        ax.ylabel = "Count"
        return ax
    elseif x_num && y_num && has_x && has_y
        xv = _nanfloats(spec.data["x"]); yv = _nanfloats(spec.data["y"])
        if elem == "heatmap"
            keep = [i for i in eachindex(xv) if isfinite(xv[i]) && isfinite(yv[i])]
            if !isempty(keep)
                nb = clamp(round(Int, sqrt(length(keep))), 5, 20)
                xlo, xhi = extrema(xv[keep]); ylo, yhi = extrema(yv[keep])
                xlo == xhi && (xhi += 1.0); ylo == yhi && (yhi += 1.0)
                M = zeros(Float64, nb, nb)
                for i in keep
                    ix = clamp(floor(Int, (xv[i] - xlo) / (xhi - xlo) * nb) + 1, 1, nb)
                    iy = clamp(floor(Int, (yv[i] - ylo) / (yhi - ylo) * nb) + 1, 1, nb)
                    M[ix, iy] += 1.0
                end
                hm = heatmap!(ax, range(xlo, xhi; length = nb), range(ylo, yhi; length = nb), M; colormap = :viridis)
                Colorbar(fig[1, 2], hm; label = "Count")
            end
            return ax
        elseif elem == "contour"
            keep = [i for i in eachindex(xv) if isfinite(xv[i]) && isfinite(yv[i])]
            isempty(keep) || scatter!(ax, xv[keep], yv[keep]; color = _color(1), markersize = 6)
            return ax
        end
        series = isempty(groups) ? [("All", collect(eachindex(xv)))] :
                 [(g, [i for i in eachindex(groups) if groups[i] == g]) for g in unique(groups)]
        for (gi, (gname, idx)) in enumerate(series)
            keep = [i for i in idx if isfinite(xv[i]) && isfinite(yv[i])]
            isempty(keep) && continue
            col = _color(gi)
            xs = xv[keep]; ys = yv[keep]
            ord = sortperm(xs)
            if elem == "line"
                lines!(ax, xs[ord], ys[ord]; color = col, linewidth = 2, label = gname)
            elseif elem == "smoother"
                scatter!(ax, xs, ys; color = (col, 0.5), markersize = 5)
                if length(xs) >= 3
                    k = max(3, min(length(xs), length(xs) ÷ 3))
                    sx = xs[ord]; sy = ys[ord]
                    sm = [mean(sy[max(1, i - k ÷ 2):min(length(sy), i + k ÷ 2)]) for i in eachindex(sy)]
                    lines!(ax, sx, sm; color = col, linewidth = 2.5, label = gname)
                end
            elseif elem == "bar"
                barplot!(ax, xs, ys; color = (col, 0.75), label = gname)
            elseif elem == "boxplot"
                boxplot!(ax, fill(Float64(gi), length(ys)), ys; color = (col, 0.7), label = gname)
            else
                scatter!(ax, xs, ys; color = col, markersize = 7, label = gname)
            end
        end
        if haskey(spec.data, "extra_y")
            ex_names = _labels(spec.data["extra_y_names"])
            for (ei, ey_raw) in enumerate(spec.data["extra_y"])
                ey = _nanfloats(ey_raw)
                keep = [i for i in eachindex(xv) if isfinite(xv[i]) && isfinite(ey[i])]
                isempty(keep) && continue
                col = _color(length(series) + ei)
                if elem == "line"
                    ord = sortperm(xv[keep])
                    lines!(ax, xv[keep][ord], ey[keep][ord]; color = col, linewidth = 2, label = ex_names[ei])
                else
                    scatter!(ax, xv[keep], ey[keep]; color = col, markersize = 7, label = ex_names[ei])
                end
            end
        end
        (show_leg && (!isempty(groups) || haskey(spec.data, "extra_y"))) && axislegend(ax; position = :rt)
        return ax
    elseif y_num && has_y
        yv = _floats(spec.data["y"])
        isempty(yv) || (elem == "boxplot" ? boxplot!(ax, fill(1.0, length(yv)), yv; color = (_color(1), 0.7)) :
                                            scatter!(ax, 1:length(yv), yv; color = _color(1), markersize = 6))
        return ax
    end
    return ax
end

function _draw!(fig, ::Val{:bubble_plot}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y"))
    sz = _nanfloats(_dat(spec, "sizes"))
    maxs = maximum(filter(isfinite, sz); init = 1.0)
    ms = Float64[maxs > 0 && isfinite(s) ? 6.0 + 26.0 * sqrt(max(s, 0.0) / maxs) : 10.0 for s in sz]
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "X")),
              ylabel = string(_opt(spec, "ylabel", "Y")), title = "Bubble Plot")
    groups = haskey(spec.data, "groups") ? _labels(spec.data["groups"]) : String[]
    if isempty(groups)
        scatter!(ax, x, y; markersize = ms, color = (_color(1), 0.6), strokewidth = 1, strokecolor = :black)
    else
        for (gi, g) in enumerate(unique(groups))
            idx = findall(==(g), groups)
            scatter!(ax, x[idx], y[idx]; markersize = ms[idx], color = (_color(gi), 0.6),
                     strokewidth = 1, strokecolor = :black, label = g)
        end
        axislegend(ax; position = :rt)
    end
    return ax
end

function _draw!(fig, ::Val{:parallel_plot}, spec, data)
    cols = _labels(_dat(spec, "columns"))
    M = Matrix{Float64}(_dat(spec, "matrix"))
    k = length(cols)
    ax = Axis(fig[1, 1]; xticks = (collect(1:k), cols),
              xticklabelrotation = k > 6 ? π / 4 : 0.0,
              ylabel = _opt(spec, "standardized", true) ? "Standardized (0–1)" : "Value",
              title = "Parallel Plot")
    groups = haskey(spec.data, "groups") ? _labels(spec.data["groups"]) : String[]
    if isempty(groups)
        for i in 1:size(M, 1)
            lines!(ax, 1:k, vec(M[i, :]); color = (_color(1), 0.45), linewidth = 1.2)
        end
    else
        ug = unique(groups)
        cmap = Dict(g => _color(i) for (i, g) in enumerate(ug))
        seen = Set{String}()
        for i in 1:size(M, 1)
            g = groups[i]
            if g in seen
                lines!(ax, 1:k, vec(M[i, :]); color = (cmap[g], 0.55), linewidth = 1.3)
            else
                push!(seen, g)
                lines!(ax, 1:k, vec(M[i, :]); color = (cmap[g], 0.75), linewidth = 1.5, label = g)
            end
        end
        axislegend(ax; position = :rt)
    end
    return ax
end

function _draw!(fig, ::Val{:cell_plot}, spec, data)
    cols = _labels(_dat(spec, "columns"))
    rlabs = _labels(_dat(spec, "row_labels"))
    M = Matrix{Float64}(_dat(spec, "matrix"))
    nr, nc = size(M)
    ax = Axis(fig[1, 1]; xticks = (collect(1:nc), cols),
              xticklabelrotation = nc > 6 ? π / 4 : 0.0,
              ylabel = "Row", title = "Cell Plot")
    ax.yreversed = true
    nr <= 30 && (ax.yticks = (collect(1:nr), rlabs))
    hm = heatmap!(ax, 1:nc, 1:nr, permutedims(M); colormap = :RdBu)
    Colorbar(fig[1, 2], hm; label = _opt(spec, "standardized", true) ? "Z-Score" : "Value")
    return ax
end

function _draw!(fig, ::Val{:scatterplot_3d}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y")); z = _nanfloats(_dat(spec, "z"))
    ax = Axis3(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "X")),
               ylabel = string(_opt(spec, "ylabel", "Y")),
               zlabel = string(_opt(spec, "zlabel", "Z")), title = "Scatterplot 3D")
    groups = haskey(spec.data, "groups") ? _labels(spec.data["groups"]) : String[]
    if isempty(groups)
        scatter!(ax, x, y, z; color = _color(1), markersize = 8)
    else
        for (gi, g) in enumerate(unique(groups))
            idx = findall(==(g), groups)
            scatter!(ax, x[idx], y[idx], z[idx]; color = _color(gi), markersize = 8, label = g)
        end
        Legend(fig[1, 2], ax)
    end
    return ax
end

function _draw!(fig, ::Val{:contour_plot}, spec, data)
    gx = _nanfloats(_dat(spec, "gx")); gy = _nanfloats(_dat(spec, "gy"))
    Z = Matrix{Float64}(_dat(spec, "z"))
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y"))
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "X1")),
              ylabel = string(_opt(spec, "ylabel", "X2")),
              title = "Contour Plot of " * string(_opt(spec, "zlabel", "Y")))
    cf = contourf!(ax, gx, gy, Z; levels = 12, colormap = :viridis)
    contour!(ax, gx, gy, Z; levels = 12, color = (:black, 0.35), linewidth = 0.8)
    scatter!(ax, x, y; color = :white, strokecolor = :black, strokewidth = 1.0, markersize = 6)
    Colorbar(fig[1, 2], cf; label = string(_opt(spec, "zlabel", "Y")))
    return ax
end

function _draw!(fig, ::Val{:ternary_plot}, spec, data)
    px = _nanfloats(_dat(spec, "px")); py = _nanfloats(_dat(spec, "py"))
    ax = Axis(fig[1, 1]; title = "Ternary Plot", aspect = DataAspect())
    _ternary_frame!(ax, string(_opt(spec, "a", "A")), string(_opt(spec, "b", "B")), string(_opt(spec, "c", "C")))
    if haskey(spec.data, "z")
        z = _nanfloats(spec.data["z"])
        sc = scatter!(ax, px, py; color = z, colormap = :viridis, markersize = 9, strokecolor = :black, strokewidth = 0.8)
        Colorbar(fig[1, 2], sc; label = string(_opt(spec, "zlabel", "Z")))
    else
        scatter!(ax, px, py; color = _color(1), markersize = 8, strokecolor = :black, strokewidth = 0.6)
    end
    return ax
end

function _draw!(fig, ::Val{:surface_plot}, spec, data)
    gx = _nanfloats(_dat(spec, "gx")); gy = _nanfloats(_dat(spec, "gy"))
    Z = Matrix{Float64}(_dat(spec, "z"))
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y")); pz = _nanfloats(_dat(spec, "pts_z"))
    ax = Axis3(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "X1")),
               ylabel = string(_opt(spec, "ylabel", "X2")),
               zlabel = string(_opt(spec, "zlabel", "Y")), title = "Surface Plot")
    sf = surface!(ax, gx, gy, Z; colormap = :viridis, transparency = false)
    scatter!(ax, x, y, pz; color = :red, markersize = 7)
    Colorbar(fig[1, 2], sf; label = string(_opt(spec, "zlabel", "Y")))
    return ax
end

function _draw!(fig, ::Val{:mixture_profiler}, spec, data)
    px = _nanfloats(_dat(spec, "px")); py = _nanfloats(_dat(spec, "py")); z = _nanfloats(_dat(spec, "z"))
    ax = Axis(fig[1, 1]; title = "Mixture Profiler: " * string(_opt(spec, "y", "Y")), aspect = DataAspect())
    _ternary_frame!(ax, string(_opt(spec, "a", "A")), string(_opt(spec, "b", "B")), string(_opt(spec, "c", "C")))
    sc = scatter!(ax, px, py; color = z, colormap = :viridis, markersize = 10)
    ox = get(spec.data, "opt_px", NaN); oy = get(spec.data, "opt_py", NaN)
    (ox isa Real && oy isa Real && isfinite(ox) && isfinite(oy)) &&
        scatter!(ax, [Float64(ox)], [Float64(oy)]; color = :red, marker = :star5, markersize = 16, strokecolor = :white, strokewidth = 1.0)
    Colorbar(fig[1, 2], sc; label = string(_opt(spec, "y", "Y")))
    return ax
end

# Priority 2B Standard Analyze renderers ------------------------------------------------

function _draw!(fig, ::Val{:variability_chart}, spec, data)
    groups = _labels(_dat(spec, "groups"))
    vals = _nanfloats(_dat(spec, "values"))
    ug = unique(groups)
    k = length(ug)
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "Group")),
              ylabel = string(_opt(spec, "ylabel", "Response")),
              title = string(_opt(spec, "title", "Variability Chart")),
              xticks = (collect(1:k), ug), xticklabelrotation = k > 6 ? π / 4 : 0.0)
    xs = Float64[]; ys = Float64[]; means = Float64[]
    for (gi, g) in enumerate(ug)
        vs = Float64[vals[i] for i in eachindex(groups) if groups[i] == g && isfinite(vals[i])]
        for v in vs
            push!(xs, Float64(gi)); push!(ys, v)
        end
        push!(means, isempty(vs) ? NaN : mean(vs))
    end
    isempty(ys) || scatter!(ax, xs, ys; color = _color(1), markersize = 6)
    lines!(ax, collect(1:k), means; color = :red, linewidth = 1.8)
    scatter!(ax, collect(1:k), means; color = :red, marker = :diamond, markersize = 8)
    fin = filter(isfinite, ys)
    isempty(fin) || hlines!(ax, [mean(fin)]; color = :gray, linestyle = :dash)
    return ax
end

function _draw!(fig, ::Val{:time_series_plot}, spec, data)
    t = _nanfloats(_dat(spec, "t")); y = _nanfloats(_dat(spec, "y"))
    ft = _nanfloats(get(spec.data, "ft", Float64[])); fy = _nanfloats(get(spec.data, "fy", Float64[]))
    ax = Axis(fig[1, 1]; xlabel = "Time", ylabel = string(_opt(spec, "ylabel", "Y")),
              title = string(_opt(spec, "title", "Time Series")))
    scatterlines!(ax, t, y; color = _color(1), markersize = 5, label = "Observed")
    if !isempty(ft) && length(ft) == length(fy)
        lines!(ax, vcat(t[end], ft), vcat(y[end], fy); color = :red, linestyle = :dash, linewidth = 2, label = "Forecast")
        axislegend(ax; position = :rt)
    end
    return ax
end

function _draw!(fig, ::Val{:acf_plot}, spec, data)
    lags = _nanfloats(_dat(spec, "lags")); acf = _nanfloats(_dat(spec, "acf"))
    band = Float64(get(spec.data, "band", 0.0))
    ax = Axis(fig[1, 1]; xlabel = "Lag", ylabel = "ACF", title = string(_opt(spec, "title", "Autocorrelation")),
              limits = (nothing, (-1.05, 1.05)))
    barplot!(ax, lags, acf; color = (_color(1), 0.8), width = 0.5)
    hlines!(ax, [0.0]; color = :black, linewidth = 1)
    band > 0 && hlines!(ax, [-band, band]; color = :red, linestyle = :dash)
    return ax
end

function _draw!(fig, ::Val{:fit_curve_plot}, spec, data)
    x = _nanfloats(_dat(spec, "x")); y = _nanfloats(_dat(spec, "y"))
    gx = _nanfloats(_dat(spec, "gx"))
    names = _labels(_dat(spec, "curve_names"))
    curves = _dat(spec, "curves")
    ax = Axis(fig[1, 1]; xlabel = string(_opt(spec, "xlabel", "X")),
              ylabel = string(_opt(spec, "ylabel", "Y")),
              title = string(_opt(spec, "title", "Fit Curve")))
    if haskey(spec.data, "groups")
        for (index, label) in enumerate(names)
            keep = _dat(spec, "groups") .== label
            scatter!(ax, x[keep], y[keep]; color = _color(index), markersize = 6)
        end
    else
        scatter!(ax, x, y; color = :black, markersize = 6, label = "Data")
    end
    for (i, nm) in enumerate(names)
        cy = _nanfloats(curves[i])
        length(cy) == length(gx) && lines!(ax, gx, cy; color = _color(i), linewidth = 2, label = nm)
    end
    axislegend(ax; position = :rt)
    return ax
end
