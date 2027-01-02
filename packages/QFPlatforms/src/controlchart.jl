# ---------------------------------------------------------------------------
# Control Chart and Pareto Plot platforms (P3 §5)
#
# Observed in the reference: Control Chart( Chart Col( :y, XBar, R ), Sample
# Size( 5 ), K Sigma( 3 ) ), Chart Col( :y, XBar( Box Plots ) ), Chart Col(
# :y, NP( Avg( p ) ) ), KSigma( 3 ); the launch roles Process, Sample Label,
# Sample Size (constant or column), Unit Size, Phase; chart types XBar / R /
# S / Individual Measurement / Moving Range / Median Moving Range / P / NP /
# C / U / UWMA / EWMA / CUSUM / Levey Jennings / Run Chart / Presummarize
# (Individual or Moving Range on Group Means / Std Devs); report titles
# "^CHARTTYPE of ^COLNAME" with the axis names "Mean of y", "Range of y",
# "Standard Deviation of y", "Moving Range of y", "Proportion for y", "Number
# for y", "Count for y", "Count Per Unit for y", "Moving Avg of y", "EWMA of
# y", "Cumulative Sum of y", "Run Chart of y"; Avg / LCL / UCL; Tests 1–8,
# Westgard Rules, Show Parameters, Capability, OC Curve, Range Span, Moving
# Average Span, Weight, H, Shift, Head Start, Two Sided, Data Units; Pareto
# Plot with the roles Cause, X (Grouping), Freq, Per Unit Analysis( Constant
# Sample Size ), Percent Scale, N Legend, Show Cum Percent Curve, "Pooled
# Total Sample Size". Where the tree is silent the grammar follows the menu
# names (Inferred).
# ---------------------------------------------------------------------------

const _CC_CHARTS = Dict(
    :xbar_r => (:xbar, :r), :xbar_s => (:xbar, :s), :xbar => (:xbar,), :r => (:r,), :s => (:s,),
    :imr => (:im, :mr), :im => (:im,), :mr => (:mr,), :p => (:p,), :np => (:np,), :c => (:c,), :u => (:u,),
    :uwma => (:uwma,), :ewma => (:ewma,), :cusum => (:cusum,), :levey_jennings => (:levey_jennings,),
    :run => (:run,), :presummarize => (:pre_im, :pre_mr))

const _CC_ATTRIBUTE = (:p, :np, :c, :u)

function _cc_title(kind::Symbol, y::String, on::Symbol)
    kind === :pre_im && return (on === :means ? "Individual on Group Means of " : "Individual on Group Std Devs of ") * y
    kind === :pre_mr && return (on === :means ? "Moving Range on Group Means of " : "Moving Range on Group Std Devs of ") * y
    names = Dict(:xbar => "XBar", :r => "R", :s => "S", :im => "Individual Measurement", :mr => "Moving Range",
                 :p => "P", :np => "NP", :c => "C", :u => "U", :uwma => "UWMA", :ewma => "EWMA", :cusum => "CUSUM",
                 :levey_jennings => "Levey Jennings", :run => "Run Chart")
    return names[kind] * " of " * y
end

function _cc_ylabel(kind::Symbol, y::String, on::Symbol)
    kind === :xbar && return "Mean of $y"
    kind === :r && return "Range of $y"
    kind === :s && return "Standard Deviation of $y"
    kind === :mr && return "Moving Range of $y"
    kind === :p && return "Proportion for $y"
    kind === :np && return "Number for $y"
    kind === :c && return "Count for $y"
    kind === :u && return "Count Per Unit for $y"
    kind === :uwma && return "Moving Avg of $y"
    kind === :ewma && return "EWMA of $y"
    kind === :cusum && return "Cumulative Sum of $y"
    kind === :levey_jennings && return "Mean of $y"
    kind === :pre_im && return (on === :means ? "Mean of $y" : "Std Dev of $y")
    kind === :pre_mr && return (on === :means ? "Moving Range of Mean of $y" : "Moving Range of Std Dev of $y")
    return y                                                   # :im, :run
end

_cc_num(v::Real) = isinteger(v) ? string(Int(v)) : string(v)

# Phase segments in order of first appearance.
function _cc_phases(dt::DataTable, phase::Symbol)
    v = column(dt, phase).data
    labels = Any[]; rows = Dict{Any,Vector{Int}}()
    for i in 1:QFData.n_rows(dt)
        p = v[i]
        p === missing && continue
        haskey(rows, p) || (push!(labels, p); rows[p] = Int[])
        push!(rows[p], i)
    end
    isempty(labels) && throw(ArgumentError("The Phase column has no values."))
    return Any[(p, subset_table(dt; rows = rows[p])) for p in labels]
end

function _cc_sizes(seg::DataTable, opts::Dict{Symbol,Any}, kind::Symbol)
    kind === :c && return 1.0
    s = get(opts, :sample_size, get(opts, :unit_size, nothing))
    s isa Real && return Float64(s)
    s === nothing && throw(ArgumentError("$(uppercase(String(kind))) charts need a sample size: options[:sample_size] = n or a column."))
    return column(seg, Symbol(s)).data
end

function _cc_kernel(kind::Symbol, seg::DataTable, y::Symbol, xcol, chart::Symbol, opts::Dict{Symbol,Any}, k::Float64)
    vals = column(seg, y).data
    groups = xcol === nothing ? nothing : column(seg, xcol).data
    sigma = get(opts, :sigma, nothing)
    from = get(opts, :sigma_from, chart in (:xbar_s, :s) ? :std : :range)
    tests = get(opts, :tests, nothing)
    wg = get(opts, :westgard, nothing)
    center = get(opts, :center, nothing)
    ssz = get(opts, :sample_size, nothing)
    const_size = ssz isa Real ? Int(ssz) : nothing
    span = Int(get(opts, :range_span, 2))
    medmr = get(opts, :median_moving_range, false)
    if kind === :xbar
        return QFStats.xbar_chart(vals, groups; sample_size = const_size, k = k, sigma = sigma, sigma_from = from,
                                    center = center, tests = tests, westgard = wg)
    elseif kind === :r
        return QFStats.r_chart(vals, groups; sample_size = const_size, k = k, sigma = sigma, sigma_from = from,
                                 tests = tests, westgard = wg)
    elseif kind === :s
        return QFStats.s_chart(vals, groups; sample_size = const_size, k = k, sigma = sigma, sigma_from = from,
                                 tests = tests, westgard = wg)
    elseif kind === :im || kind === :mr
        source = get(opts, :levey_jennings_sigma, false) ? :overall : :range
        labels = groups === nothing ? nothing :
                 Any[g for (g, v) in zip(groups, vals) if v isa Real && isfinite(v)]
        if kind === :im
            return QFStats.individual_chart(vals; labels = labels, k = k, sigma = sigma, sigma_from = source, range_span = span,
                                              median_moving_range = medmr, center = center, tests = tests,
                                              westgard = wg)
        end
        return QFStats.moving_range_chart(vals; labels = labels, k = k, sigma = sigma, sigma_from = source, range_span = span,
                                            median_moving_range = medmr, tests = tests, westgard = wg)
    elseif kind === :uwma
        return QFStats.uwma_chart(vals, groups; sample_size = const_size, span = Int(get(opts, :span, 3)), k = k,
                                    sigma = sigma, sigma_from = from, center = center, tests = tests, westgard = wg)
    elseif kind === :ewma
        return QFStats.ewma_chart(vals, groups; sample_size = const_size, weight = get(opts, :weight, 0.2), k = k,
                                    sigma = sigma, sigma_from = from, center = center, tests = tests, westgard = wg)
    elseif kind === :levey_jennings
        return QFStats.levey_jennings_chart(vals, groups; sample_size = const_size, k = k, center = center,
                                              tests = tests, westgard = wg)
    elseif kind === :run
        return QFStats.run_chart(vals, groups; sample_size = const_size, center = center)
    elseif kind === :pre_im || kind === :pre_mr
        groups === nothing && throw(ArgumentError("Presummarize needs an X (sample) column."))
        return QFStats.presummarize_chart(vals, groups; on = get(opts, :on, :means),
                                            chart = kind === :pre_im ? :im : :mr, k = k, sigma = sigma,
                                            range_span = span, median_moving_range = medmr, tests = tests,
                                            westgard = wg)
    elseif kind === :cusum
        shift = get(opts, :shift, 1.0)
        return QFStats.cusum_chart(vals, groups; sample_size = const_size, h = get(opts, :h, 5.0), shift = shift,
                                     k = get(opts, :cusum_k, shift / 2), head_start = get(opts, :head_start, 0.0),
                                     two_sided = get(opts, :two_sided, true),
                                     data_units = get(opts, :data_units, false), target = get(opts, :target, nothing),
                                     sigma = sigma, sigma_from = from)
    end
    sizes = _cc_sizes(seg, opts, kind)
    labels = groups === nothing ? nothing : groups
    kind === :p && return QFStats.p_chart(vals, sizes; labels = labels, k = k, center = center, tests = tests,
                                            westgard = wg)
    kind === :np && return QFStats.np_chart(vals, sizes; labels = labels, k = k, center = center, tests = tests,
                                              westgard = wg)
    kind === :c && return QFStats.c_chart(vals; labels = labels, k = k, center = center, tests = tests, westgard = wg)
    kind === :u && return QFStats.u_chart(vals, sizes; labels = labels, k = k, center = center, tests = tests,
                                            westgard = wg)
    throw(ArgumentError("Unknown chart kind $kind."))
end

_cc_avg(res) = res isa QFStats.ShewhartChart ? res.mean : res.average
_cc_sigma(res) = res isa QFStats.ShewhartChart ? res.sigma : NaN
_cc_source(res) = res isa QFStats.ShewhartChart ? res.sigma_source : ""

function _cc_segments(sub::DataTable, opts::Dict{Symbol,Any})
    phase = get(opts, :phase, nothing)
    return phase === nothing ? Any[(nothing, sub)] : _cc_phases(sub, Symbol(phase))
end

function _cc_tests_node(hits::Vector{Vector{Any}}, requested::Bool)
    requested || return nothing
    isempty(hits) && return OutlineNode("Tests", TextNode("No test failures"))
    return OutlineNode("Tests", TableNode(["Sample", "Test", "Description"], Any[h[1:3] for h in hits]))
end

function _cc_capability_node(sub::DataTable, y::Symbol, xcol, kind::Symbol, chart::Symbol, opts::Dict{Symbol,Any},
                             k::Float64, level::Float64)
    cap = opts[:capability]
    kind in _CC_ATTRIBUTE && throw(ArgumentError("Capability analysis is not available for attribute control charts."))
    choice = get(cap, :sigma, :chart)
    σ = if choice === :chart
        res = _cc_kernel(kind, sub, y, xcol, chart, opts, k)
        _cc_sigma(res)
    elseif choice === :overall
        nothing
    elseif choice isa Real
        Float64(choice)
    else
        throw(ArgumentError("capability sigma must be :chart, :overall or a number."))
    end
    vals = Float64[v for v in column(sub, y).data if v isa Real && isfinite(v)]
    pc = QFStats.process_capability(vals; lsl = get(cap, :lsl, nothing), usl = get(cap, :usl, nothing),
                                      target = get(cap, :target, nothing), sigma = σ, level = level)
    kids = _capability_tables(pc)
    pushfirst!(kids, TextNode(choice === :chart ? "Sigma = $(pc.std) (chart sigma)" :
                              choice === :overall ? "Sigma = $(pc.std) (overall standard deviation)" :
                              "Sigma = $(pc.std) (specified)"))
    return OutlineNode("Capability Analysis", kids)
end

function _cc_oc_node(kind::Symbol, res)
    kind in (:xbar, :p, :np, :c, :u) || return nothing
    n = kind === :c ? 1 : (isempty(res.sizes) ? 1 : res.sizes[1])
    oc = kind === :xbar ?
         QFStats.oc_curve(:xbar; lcl = res.lcl[1], ucl = res.ucl[1], n = n, sigma = res.sigma, center = res.mean) :
         QFStats.oc_curve(kind; lcl = res.lcl[1], ucl = res.ucl[1], n = n)
    return OutlineNode("OC Curve", PlotNode(PlotSpec(:oc_curve;
        data = Dict("x" => oc.x, "detection" => oc.detection, "beta" => oc.beta),
        options = Dict("kind" => String(kind), "xlabel" => oc.xlabel, "ylabel" => "Probability of Detection"))))
end

function _cc_chart_node(sub::DataTable, y::Symbol, xcol, kind::Symbol, chart::Symbol, opts::Dict{Symbol,Any},
                        k::Float64, level::Float64; summary = nothing)
    kind === :cusum && return _cc_cusum_node(sub, y, xcol, chart, opts, k)
    segs = _cc_segments(sub, opts)
    results = Any[(p, _cc_kernel(kind, seg, y, xcol, chart, opts, k)) for (p, seg) in segs]
    on = get(opts, :on, :means)
    ylabel = _cc_ylabel(kind, String(y), on)
    phased = get(opts, :phase, nothing) !== nothing
    labels = Any[]; stat = Float64[]; cen = Float64[]; lo = Float64[]; hi = Float64[]; ss = Float64[]
    sizes = Float64[]; ph = Any[]
    hits = Vector{Any}[]
    limit_rows = Vector{Any}[]
    off = 0
    for (p, res) in results
        n = length(res.labels)
        append!(labels, res.labels); append!(stat, res.statistic); append!(cen, res.center)
        append!(lo, res.lcl); append!(hi, res.ucl); append!(ss, res.stat_sigma)
        append!(sizes, Float64.(res.sizes)); append!(ph, fill(p, n))
        for h in res.tests
            push!(hits, Any[res.labels[h.index], "Test $(h.test)", QFStats.test_description(h.test), off + h.index])
        end
        for h in res.westgard
            push!(hits, Any[res.labels[h.index], QFStats.test_description(h.rule), "Westgard rule", off + h.index])
        end
        flo = filter(isfinite, res.lcl); fhi = filter(isfinite, res.ucl)
        constant = all(v -> isapprox(v, flo[1]), flo) && all(v -> isapprox(v, fhi[1]), fhi)
        base = phased ? Any[p] : Any[]
        push!(limit_rows, vcat(base, Any["Avg", _val(_cc_avg(res))]))
        push!(limit_rows, vcat(base, Any["LCL", constant && !isempty(flo) ? flo[1] : missing]))
        push!(limit_rows, vcat(base, Any["UCL", constant && !isempty(fhi) ? fhi[1] : missing]))
        σ = _cc_sigma(res)
        isnan(σ) || push!(limit_rows, vcat(base, Any["Sigma", σ]))
        isnan(res.k) || push!(limit_rows, vcat(base, Any["K Sigma", res.k]))
        push!(limit_rows, vcat(base, Any["Sample Size", allequal(res.sizes) ? _val(res.sizes[1]) : missing]))
        off += n
    end
    kids = ReportNode[PlotNode(PlotSpec(:control_chart;
        data = Dict("labels" => labels, "statistic" => stat, "center" => cen, "lcl" => lo, "ucl" => hi,
                    "sigma" => ss, "sizes" => sizes, "phase" => ph, "violations" => Int[h[4] for h in hits]),
        options = Dict("kind" => String(kind), "ylabel" => ylabel, "k" => k,
                       "box_plots" => kind === :xbar && get(opts, :box_plots, false),
                       "sigma_source" => _cc_source(results[end][2]))))]
    cols = phased ? ["Phase", "Parameter", "Value"] : ["Parameter", "Value"]
    if summary === nothing
        push!(kids, OutlineNode("Limits", TableNode(cols, limit_rows;
                                                    meta = Dict("sigma_source" => _cc_source(results[end][2])))))
    else
        result = only(results)[2]
        source = result.sigma_source == "average moving range" ? "Moving Range" :
            result.sigma_source == "overall standard deviation (Levey Jennings)" ? "Levey Jennings" : result.sigma_source
        push!(summary, Any[kind === :im ? "Individual" : "Moving Range", first(lo), first(cen), first(hi), source, 1])
    end
    tn = _cc_tests_node(hits, get(opts, :tests, nothing) ∉ (nothing, false) || get(opts, :westgard, nothing) ∉ (nothing, false))
    tn === nothing || push!(kids, tn)
    first_of_pair = _CC_CHARTS[chart][1] === kind
    if summary === nothing && first_of_pair && haskey(opts, :capability)
        push!(kids, _cc_capability_node(sub, y, xcol, kind, chart, opts, k, level))
    end
    if first_of_pair && get(opts, :oc_curve, false)
        oc = _cc_oc_node(kind, results[1][2])
        oc === nothing || push!(kids, oc)
    end
    return OutlineNode(_cc_title(kind, String(y), on), kids)
end

function _cc_index_table(stats, prefix, level)
    rows = Vector{Any}[]
    isfinite(stats.cp) && push!(rows, Any[prefix * "p", stats.cp, stats.cp_lower, stats.cp_upper])
    bounds = !isfinite(stats.cpu) ? (stats.cpl_lower, stats.cpl_upper) :
             !isfinite(stats.cpl) ? (stats.cpu_lower, stats.cpu_upper) : (stats.cpk_lower, stats.cpk_upper)
    push!(rows, Any[prefix * "pk", stats.cpk, bounds...])
    isfinite(stats.cpl) && push!(rows, Any[prefix * "pl", stats.cpl, stats.cpl_lower, stats.cpl_upper])
    isfinite(stats.cpu) && push!(rows, Any[prefix * "pu", stats.cpu, stats.cpu_lower, stats.cpu_upper])
    confidence = _cc_num(100 * level) * "%"
    return TableNode(["Index", "Estimate", "Lower $confidence", "Upper $confidence"], rows;
                     meta = Dict("presentation" => "capability_indices"))
end

"Moment-matched sigma degrees of freedom for overlapping two-point normal moving ranges."
function _cc_mr2_df(count)
    ranges = count - 1
    adjacent_covariance = sqrt(3) / 2 + pi / 12 - 1
    return ranges / (pi - 2 + 4 * (ranges - 1) / ranges * adjacent_covariance)
end

function _cc_histogram(values, overall)
    low, high = extrema(values)
    rough = clamp(3.5 * overall.std / cbrt(overall.n), (high - low) / 50, (high - low) / 5)
    scale = 10.0 ^ floor(log10(rough))
    width = scale * argmin(step -> abs(step - rough / scale), (1.0, 2.0, 2.5, 5.0, 10.0))
    start = floor(low / width) * width
    bins = floor(Int, (high - start) / width) + 1
    edges = collect(range(start; step = width, length = bins + 1))
    counts = zeros(Int, bins)
    for value in values
        counts[clamp(searchsortedlast(edges, value), 1, bins)] += 1
    end
    return Dict{String,Any}("values" => values, "edges" => edges, "counts" => counts, "mean" => overall.mean)
end

function _cc_individual_report(sub, response, xcol, chart, opts, k, level, limits, show_lines)
    summary = Vector{Any}[]
    charts = ReportNode[_cc_chart_node(sub, response, xcol, kind, chart, opts, k, level; summary)
                        for kind in _CC_CHARTS[chart]]
    visible_rows = findall(value -> value isa Real && isfinite(value), column(sub, response).data)
    markers = sub.row_states.marker[visible_rows]
    colors = sub.row_states.color[visible_rows]
    for panel in charts
        spec = first(panel.children).spec
        spec.options["display_width"] = 350
        spec.data["row_markers"] = markers
        spec.data["row_colors"] = colors
    end
    individual = first(charts).children[1].spec
    values = individual.data["statistic"]
    sigma = first(individual.data["sigma"])
    source = individual.options["sigma_source"]
    lower, target, upper = limits
    plot_options = Dict{String,Any}("column" => String(response), "display_width" => 265)
    summary_rows = Vector{Any}[]
    for (name, limit) in (("LSL", lower), ("Target", target), ("USL", upper))
        limit === nothing && continue
        push!(summary_rows, Any[name, limit])
        plot_options[lowercase(name)] = limit
        show_lines && (individual.options[lowercase(name)] = limit)
    end
    details = ReportNode[TableNode(["Points plotted", "LCL", "Avg", "UCL", "Limits Sigma", "Subgroup Size"], summary;
                                   meta = Dict("presentation" => "control_summary"))]
    overall_sigma = length(values) >= 2 ? std(values) : NaN
    if sigma > 0 && overall_sigma > 0
        mr2 = source == "average moving range" && get(opts, :range_span, 2) == 2
        within = QFStats.process_capability(values; lsl = lower, target, usl = upper, sigma, level,
            sigma_df = mr2 ? _cc_mr2_df(length(values)) : nothing)
        overall = !mr2 && sigma == overall_sigma ? within :
            QFStats.process_capability(values; lsl = lower, target, usl = upper, sigma = overall_sigma, level)
        append!(summary_rows, [Any["N", overall.n], Any["Sample Mean", overall.mean],
            Any["Within Sigma", within.std], Any["Overall Sigma", overall.std],
            Any["Stability Index", overall.std / within.std]])
        plot_options["within_sigma"] = within.std
        plot_options["overall_sigma"] = overall.std
        histogram = PlotNode(PlotSpec(:capability_histogram; data = _cc_histogram(values, overall), options = plot_options))
        outside = Vector{Any}[]
        lower === nothing || push!(outside, Any["Below LSL", overall.actual_pct_below, within.pct_below, overall.pct_below])
        upper === nothing || push!(outside, Any["Above USL", overall.actual_pct_above, within.pct_above, overall.pct_above])
        push!(outside, Any["Total Outside", overall.actual_pct_total, within.pct_total, overall.pct_total])
        children = ReportNode[
            OutlineNode("Histogram", histogram),
            OutlineNode("Process Summary", ReportNode[TableNode(["Statistic", "Value"], summary_rows;
                meta = Dict("presentation" => "control_summary")),
                TextNode("Within sigma: $source.")]),
            OutlineNode("Within Sigma Capability", _cc_index_table(within, "C", level)),
            OutlineNode("Overall Sigma Capability", _cc_index_table(overall, "P", level)),
            OutlineNode("Nonconformance", TableNode(["Portion", "Observed %", "Expected Within %", "Expected Overall %"], outside;
                meta = Dict("presentation" => "nonconformance_pct")))]
        if get(opts, :normal_quantile_plot, false)
            quantiles = [quantile(Normal(), (index - 0.5) / overall.n) for index in 1:overall.n]
            push!(children, OutlineNode("Normal Probability Plot", PlotNode(PlotSpec(:normal_quantile_plot;
                data = Dict("values" => sort(values), "quantiles" => quantiles), options = Dict("column" => String(response))))))
        end
        push!(details, OutlineNode("Process Capability Analysis", children; meta = Dict("layout" => "capability")))
    else
        push!(details, TextNode("Capability requires at least two observations and positive within and overall sigma."))
    end
    title = chart === :imr ? "Individual & Moving Range chart of $response" : "Individual chart of $response"
    return OutlineNode(title, ReportNode[OutlineNode("Control Charts", charts),
        OutlineNode("$response Limit Summaries", details)]; meta = Dict("layout" => "control_capability"))
end

function _cc_cusum_node(sub::DataTable, y::Symbol, xcol, chart::Symbol, opts::Dict{Symbol,Any}, k::Float64)
    segs = _cc_segments(sub, opts)
    results = Any[(p, _cc_kernel(:cusum, seg, y, xcol, chart, opts, k)) for (p, seg) in segs]
    phased = get(opts, :phase, nothing) !== nothing
    labels = Any[]; stat = Float64[]; high = Float64[]; low = Float64[]; ph = Any[]
    rows = Vector{Any}[]; hits = Vector{Any}[]
    off = 0
    for (p, res) in results
        n = length(res.labels)
        append!(labels, res.labels); append!(stat, res.statistic); append!(high, res.high)
        append!(low, res.two_sided ? res.low : fill(NaN, n)); append!(ph, fill(p, n))
        base = phased ? Any[p] : Any[]
        for (name, v) in (("Target", res.target), ("Sigma", res.sigma), ("H", res.h), ("Shift", res.shift),
                          ("K", res.k), ("Head Start", res.head_start),
                          ("Two Sided", res.two_sided ? 1 : 0), ("Data Units", res.data_units ? 1 : 0))
            push!(rows, vcat(base, Any[name, v]))
        end
        for i in res.signals
            push!(hits, Any[res.labels[i], "Beyond H", "Cumulative sum beyond the decision interval", off + i])
        end
        off += n
    end
    kids = ReportNode[PlotNode(PlotSpec(:cusum;
        data = Dict("labels" => labels, "statistic" => stat, "high" => high, "low" => low, "phase" => ph,
                    "h" => results[1][2].h, "violations" => Int[h[4] for h in hits]),
        options = Dict("ylabel" => _cc_ylabel(:cusum, String(y), :means), "two_sided" => results[1][2].two_sided,
                       "data_units" => results[1][2].data_units, "sigma_source" => results[1][2].sigma_source)))]
    cols = phased ? ["Phase", "Parameter", "Value"] : ["Parameter", "Value"]
    push!(kids, OutlineNode("Parameters", TableNode(cols, rows)))
    push!(kids, OutlineNode("Tests", isempty(hits) ? TextNode("No test failures") :
                            TableNode(["Sample", "Test", "Description"], Any[h[1:3] for h in hits])))
    return OutlineNode(_cc_title(:cusum, String(y), :means), kids)
end

function _cc_default_chart(dt::DataTable, roles::RoleSpec, opts::Dict{Symbol,Any})
    haskey(opts, :chart) && return Symbol(opts[:chart])
    if isempty(roles.x)
        ssz = get(opts, :sample_size, 1)
        return (ssz isa Real && ssz > 1) ? :xbar_r : :imr
    end
    g = column(dt, roles.x[1]).data
    counts = Dict{Any,Int}()
    for v in g
        v === missing || (counts[v] = get(counts, v, 0) + 1)
    end
    return any(>(1), values(counts)) ? :xbar_r : :imr
end

function _cc_chart_script(chart::Symbol, opts::Dict{Symbol,Any})
    box = get(opts, :box_plots, false)
    xbar = box ? "XBar( Box Plots )" : "XBar"
    chart === :xbar_r && return "$xbar, R"
    chart === :xbar_s && return "$xbar, S"
    chart === :xbar && return xbar
    chart === :r && return "R"
    chart === :s && return "S"
    chart === :imr && return "Individual Measurement, Moving Range"
    chart === :im && return "Individual Measurement"
    chart === :mr && return "Moving Range"
    chart === :p && return "P"
    chart === :np && return haskey(opts, :center) ? "NP( Avg( $(_cc_num(opts[:center])) ) )" : "NP"
    chart === :c && return "C"
    chart === :u && return "U"
    chart === :uwma && return "UWMA( Span( $(Int(get(opts, :span, 3))) ) )"
    chart === :ewma && return "EWMA( Weight( $(_cc_num(get(opts, :weight, 0.2))) ) )"
    if chart === :cusum
        parts = String["H( $(_cc_num(get(opts, :h, 5.0))) )", "Shift( $(_cc_num(get(opts, :shift, 1.0))) )",
                       "Two Sided( $(get(opts, :two_sided, true) ? 1 : 0) )"]
        haskey(opts, :head_start) && push!(parts, "Head Start( $(_cc_num(opts[:head_start])) )")
        get(opts, :data_units, false) && push!(parts, "Data Units( 1 )")
        return "CUSUM( " * join(parts, ", ") * " )"
    end
    chart === :levey_jennings && return "Levey Jennings"
    chart === :run && return "Run Chart"
    if chart === :presummarize
        what = get(opts, :on, :means) === :means ? "Group Means" : "Group Std Devs"
        return "Presummarize( Individual on $what, Moving Range on $what )"
    end
    throw(ArgumentError("Unknown chart $chart."))
end

function _cc_parts(roles::RoleSpec, xcol, chart::Symbol, opts::Dict{Symbol,Any}, k::Float64)
    parts = String["Chart Col( :$y, " * _cc_chart_script(chart, opts) * " )" for y in roles.y]
    ssz = get(opts, :sample_size, nothing)
    if ssz isa Real
        push!(parts, "Sample Size( $(_cc_num(ssz)) )")
    elseif ssz !== nothing
        push!(parts, "Sample Size( :$(Symbol(ssz)) )")
    end
    haskey(opts, :unit_size) && push!(parts, "Unit Size( :$(Symbol(opts[:unit_size])) )")
    xcol === nothing || push!(parts, "Sample Label( :$xcol )")
    push!(parts, "K Sigma( $(_cc_num(k)) )")
    haskey(opts, :phase) && push!(parts, "Phase( :$(Symbol(opts[:phase])) )")
    haskey(opts, :sigma) && push!(parts, "Sigma( $(_cc_num(opts[:sigma])) )")
    haskey(opts, :range_span) && push!(parts, "Range Span( $(Int(opts[:range_span])) )")
    get(opts, :median_moving_range, false) && push!(parts, "Median Moving Range( 1 )")
    get(opts, :levey_jennings_sigma, false) && push!(parts, "Levey Jennings Sigma( 1 )")
    get(opts, :auto_capability, true) || push!(parts, "Auto Capability( 0 )")
    haskey(opts, :show_spec_limits) && push!(parts, "Show Spec Limits( $(Int(opts[:show_spec_limits])) )")
    get(opts, :normal_quantile_plot, false) && push!(parts, "Normal Probability Plot( 1 )")
    t = get(opts, :tests, nothing)
    if t === true
        push!(parts, "All Tests( 1 )")
    elseif t ∉ (nothing, false)
        append!(parts, ["Test $(Int(v))( 1 )" for v in t])
    end
    w = get(opts, :westgard, nothing)
    if w === true
        push!(parts, "All Rules( 1 )")
    elseif w ∉ (nothing, false)
        append!(parts, [QFStats.test_description(Symbol(v)) * "( 1 )" for v in w])
    end
    if haskey(opts, :capability)
        cap = opts[:capability]
        spec = String[]
        haskey(cap, :lsl) && push!(spec, "LSL( $(_cc_num(cap[:lsl])) )")
        haskey(cap, :usl) && push!(spec, "USL( $(_cc_num(cap[:usl])) )")
        haskey(cap, :target) && push!(spec, "Target( $(_cc_num(cap[:target])) )")
        push!(parts, "Capability( " * join(spec, ", ") * " )")
    end
    get(opts, :oc_curve, false) && push!(parts, "OC Curve( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:ControlChart}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Control Chart needs at least one Y (process) column."))
    length(roles.x) <= 1 || throw(ArgumentError("Control Chart takes at most one X (sample) column."))
    0 < level < 1 || throw(ArgumentError("level must lie strictly between 0 and 1, got $level."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    xcol = isempty(roles.x) ? nothing : roles.x[1]
    k = Float64(get(opts, :k, 3))
    k > 0 || throw(ArgumentError("K Sigma must be positive."))
    attributes = get(dt.metadata, "desktop_columns", Dict())
    any(dt.row_states.excluded) && (dt = subset_table(dt; rows = findall(!, dt.row_states.excluded)))
    chart = _cc_default_chart(dt, roles, opts)
    haskey(_CC_CHARTS, chart) || throw(ArgumentError("Unknown chart :$chart; available: " *
                                                       join(string.(sort!(collect(keys(_CC_CHARTS)))), ", ") * "."))
    lvl = Float64(level)
    root = _mv_by_root("Control Chart", dt, roles, sub -> begin
        kids = ReportNode[]
        for response in roles.y
            col = column(sub, response)
            spec = get_property(col, SpecLimits)
            cap = get(opts, :capability, Dict{Symbol,Any}())
            auto = get(opts, :auto_capability, true) && spec !== nothing &&
                   (spec.lsl !== nothing || spec.usl !== nothing)
            if chart in (:im, :imr) && get(opts, :phase, nothing) === nothing &&
               get(cap, :sigma, :chart) === :chart && (auto || haskey(opts, :capability))
                limits = _pc_resolve_limits(col, Dict{Symbol,Any}(cap))
                inherited = get(get(attributes, String(response), Dict()), "show_spec_lines", false) === true
                show_lines = get(opts, :show_spec_limits, inherited)
                push!(kids, _cc_individual_report(sub, response, xcol, chart, opts, k, lvl, limits, show_lines))
            else
                for kind in _CC_CHARTS[chart]
                    push!(kids, _cc_chart_node(sub, response, xcol, kind, chart, opts, k, lvl))
                end
            end
        end
        kids
    end)
    statements = [string("Control Chart( ", join(_cc_parts(roles, xcol, chart, opts, k), ", "), " );")]
    return AnalysisReport(:ControlChart, Dict(:Y => roles.y, :X => roles.x, :By => roles.by, :chart => chart), root;
                          script = statements)
end

# Pareto Plot ------------------------------------------------------------------

function _pareto_table(pr, opts::Dict{Symbol,Any}; order = nothing)
    causes = order === nothing ? pr.causes : order
    idx = [findfirst(==(c), pr.causes) for c in causes]
    counts = Float64[i === nothing ? 0.0 : pr.counts[i] for i in idx]
    total = sum(counts)
    pct = total > 0 ? 100 .* counts ./ total : fill(NaN, length(counts))
    cum = cumsum(pct)
    per_unit = isnan(pr.sample_size) ? nothing : counts ./ pr.sample_size
    cols = ["Cause", "Count", "Percent", "Cum Percent"]
    per_unit === nothing || push!(cols, "Per Unit")
    rows = Vector{Any}[]
    for j in eachindex(causes)
        row = Any[causes[j], counts[j], _val(pct[j]), _val(cum[j])]
        per_unit === nothing || push!(row, per_unit[j])
        push!(rows, row)
    end
    tab = TableNode(cols, rows; meta = Dict("total" => total, "sample_size" => pr.sample_size))
    plot = PlotNode(PlotSpec(:pareto; data = Dict("causes" => causes, "counts" => counts, "cum_percent" => cum,
                                                  "per_unit" => per_unit === nothing ? Float64[] : per_unit),
                             options = Dict("percent_scale" => get(opts, :percent_scale, false),
                                            "cum_percent_curve" => get(opts, :cum_percent_curve, true),
                                            "n_legend" => get(opts, :n_legend, false))))
    return ReportNode[plot, tab]
end

function _pareto_kids(sub::DataTable, cause::Symbol, xs::Vector{Symbol}, freq, opts::Dict{Symbol,Any})
    ss = get(opts, :sample_size, nothing)
    fv(d) = freq === nothing ? nothing : column(d, freq).data
    pooled = QFStats.pareto_counts(column(sub, cause).data; freq = fv(sub), sample_size = ss)
    isempty(xs) && return _pareto_table(pooled, opts)
    groups = by_groups(sub, xs)
    kids = ReportNode[]
    ss === nothing || push!(kids, TextNode("Pooled Total Sample Size = $(_cc_num(ss * length(groups)))"))
    for (suffix, g) in groups
        pr = QFStats.pareto_counts(column(g, cause).data; freq = fv(g), sample_size = ss)
        push!(kids, OutlineNode(suffix, _pareto_table(pr, opts; order = pooled.causes)))
    end
    return kids
end

function _pareto_parts(cause::Symbol, roles::RoleSpec, opts::Dict{Symbol,Any})
    parts = String["Cause( :$cause )"]
    isempty(roles.x) || push!(parts, _role_call(:X, roles.x))
    isempty(roles.freq) || push!(parts, _role_call(:Freq, roles.freq))
    haskey(opts, :sample_size) &&
        push!(parts, "Per Unit Analysis( Constant Sample Size( $(_cc_num(opts[:sample_size])) ) )")
    get(opts, :percent_scale, false) && push!(parts, "Percent Scale( 1 )")
    get(opts, :cum_percent_curve, true) || push!(parts, "Show Cum Percent Curve( 0 )")
    get(opts, :n_legend, false) && push!(parts, "N Legend( 1 )")
    isempty(roles.by) || push!(parts, _role_call(:By, roles.by))
    return parts
end

function _run(::Val{:Pareto}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_freq = true)
    length(roles.y) == 1 || throw(ArgumentError("Pareto Plot needs exactly one Y (cause) column."))
    length(roles.x) <= 2 || throw(ArgumentError("Pareto Plot takes at most two X (grouping) columns."))
    length(roles.freq) <= 1 || throw(ArgumentError("Pareto Plot takes at most one Freq column."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    cause = roles.y[1]
    freq = isempty(roles.freq) ? nothing : roles.freq[1]
    root = _mv_by_root("Pareto Plot", dt, roles, sub -> _pareto_kids(sub, cause, roles.x, freq, opts))
    statements = [string("Pareto Plot( ", join(_pareto_parts(cause, roles, opts), ", "), " );")]
    return AnalysisReport(:Pareto, Dict(:Y => roles.y, :X => roles.x, :Freq => roles.freq, :By => roles.by), root;
                          script = statements)
end

# Extended control charts: Model Driven Multivariate, Short Run, Laney P'/U' ---

function _run(::Val{:ModelDrivenMCC}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Model Driven Multivariate Control Chart requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Model Driven Multivariate Control Chart requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        od = QFStats.outlier_distances(sub, roles.y)
        ooc = [od.rows[i] for i in eachindex(od.t2) if od.t2[i] > od.t2_ucl]
        plot = PlotNode(PlotSpec(:outlier_distances;
            data = Dict("rows" => od.rows, "distances" => od.t2),
            options = Dict("ucl" => od.t2_ucl)))
        tab = TableNode(["Statistic", "Value"], Any[
            Any["Variables (p)", length(roles.y)], Any["Observations (N)", length(od.rows)],
            Any["T² UCL (α = $(od.alpha))", od.t2_ucl],
            Any["Max T²", maximum(od.t2)], Any["Out-of-Control Points", length(ooc)],
        ])
        kids = ReportNode[plot, OutlineNode("T² Monitoring Summary", tab)]
        isempty(ooc) || push!(kids, OutlineNode("Signals", TableNode(["Row", "T²"],
            Any[Any[od.rows[i], od.t2[i]] for i in eachindex(od.t2) if od.t2[i] > od.t2_ucl])))
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("MDMCC " * suffix, kids))
    end
    return AnalysisReport(:ModelDrivenMCC, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Model Driven Multivariate Control Chart", children);
                          script = [string("Model Driven Multivariate Control Chart( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:ShortRunChart}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Short Run Control Chart requires one continuous Y column and one Part (X) column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Short Run Y column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = QFStats.short_run_chart(column(sub, roles.y[1]).data, column(sub, roles.x[1]).data)
        plot = PlotNode(PlotSpec(:control_chart;
            data = Dict("labels" => res.labels, "statistic" => res.statistic, "center" => res.center,
                        "lcl" => res.lcl, "ucl" => res.ucl, "violations" => res.violations),
            options = Dict("kind" => "Short Run Standardized Z", "ylabel" => "Standardized $(roles.y[1])")))
        tab = TableNode(["Parameter", "Value"], Any[
            Any["Parts", length(res.parts)], Any["Points", length(res.statistic)],
            Any["LCL / Center / UCL", "-$(res.k) / 0 / +$(res.k)"], Any["Violations", length(res.violations)],
        ])
        kids = ReportNode[plot, OutlineNode("Limits", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Short Run " * suffix, kids))
    end
    return AnalysisReport(:ShortRunChart, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Short Run Control Chart", children);
                          script = [string("Control Chart Builder( Short Run, ", join(roles_script(roles), ", "), " );")])
end

function _laney_run(dt::DataTable, roles::RoleSpec, is_p::Bool)
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Laney $(is_p ? "P'" : "U'") chart requires one Y (count) column and one X (sample size) column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Laney chart Y and Sample Size columns must be continuous numeric."))
    label = is_p ? "Laney P' Control Chart" : "Laney U' Control Chart"
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.y[1], roles.x[1]])
        ds = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        ns = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        res = is_p ? QFStats.laney_p_chart(ds, ns) : QFStats.laney_u_chart(ds, ns)
        plot = PlotNode(PlotSpec(:control_chart;
            data = Dict("labels" => res.labels, "statistic" => res.statistic, "center" => res.center,
                        "lcl" => res.lcl, "ucl" => res.ucl, "violations" => res.violations),
            options = Dict("kind" => label, "ylabel" => is_p ? "Proportion" : "Defects per Unit")))
        tab = TableNode(["Parameter", "Value"], Any[
            Any[is_p ? "Avg Proportion (p̄)" : "Avg Rate (ū)", is_p ? res.pbar : res.ubar],
            Any["Sigma Z (Overdispersion Factor)", res.sigma_z],
            Any["K Sigma", res.k], Any["Subgroups", length(res.statistic)], Any["Violations", length(res.violations)],
        ])
        kids = ReportNode[plot, OutlineNode("Limits", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("$label " * suffix, kids))
    end
    return AnalysisReport(is_p ? :LaneyPChart : :LaneyUChart, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode(label, children);
                          script = [string("Control Chart( ", is_p ? "Laney P'" : "Laney U'", ", ", join(roles_script(roles), ", "), " );")])
end

_run(::Val{:LaneyPChart}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}()) =
    _laney_run(dt, roles, true)
_run(::Val{:LaneyUChart}, dt::DataTable, roles::RoleSpec; options::AbstractDict = Dict{Symbol,Any}()) =
    _laney_run(dt, roles, false)

function _run(::Val{:ThreeWayChart}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Three Way Control Chart requires one continuous Y column and one Subgroup (X) column."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Three Way Control Chart Y column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        yv = column(sub, roles.y[1]).data
        xv = column(sub, roles.x[1]).data
        xb = QFStats.xbar_chart(yv, xv)
        mr = QFStats.moving_range_chart(xb.statistic)
        rc = QFStats.r_chart(yv, xv)
        viols(c) = [i for i in eachindex(c.statistic) if isfinite(c.statistic[i]) &&
                    ((isfinite(c.ucl[i]) && c.statistic[i] > c.ucl[i]) || (isfinite(c.lcl[i]) && c.statistic[i] < c.lcl[i]))]
        mk_plot(c, title, ylabel) = PlotNode(PlotSpec(:control_chart;
            data = Dict("labels" => c.labels, "statistic" => c.statistic, "center" => c.center,
                        "lcl" => c.lcl, "ucl" => c.ucl, "violations" => viols(c)),
            options = Dict("kind" => title, "ylabel" => ylabel)))
        tab = TableNode(["Chart", "Center", "LCL", "UCL", "Violations"], Any[
            Any["XBar (Means)", mean(filter(isfinite, xb.center)), mean(filter(isfinite, xb.lcl)), mean(filter(isfinite, xb.ucl)), length(viols(xb))],
            Any["Moving Range (Between)", mean(filter(isfinite, mr.center)), mean(filter(isfinite, mr.lcl)), mean(filter(isfinite, mr.ucl)), length(viols(mr))],
            Any["Range (Within)", mean(filter(isfinite, rc.center)), mean(filter(isfinite, rc.lcl)), mean(filter(isfinite, rc.ucl)), length(viols(rc))],
        ])
        kids = ReportNode[
            mk_plot(xb, "Three Way: XBar", String(roles.y[1])),
            mk_plot(mr, "Three Way: Between-Subgroup MR", "MR(Mean)"),
            mk_plot(rc, "Three Way: Within-Subgroup Range", "Range"),
            OutlineNode("Three Way Limits Summary", tab),
        ]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Three Way " * suffix, kids))
    end
    return AnalysisReport(:ThreeWayChart, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Three Way Control Chart", children);
                          script = [string("Control Chart Builder( Three Way, ", join(roles_script(roles), ", "), " );")])
end

function _run(::Val{:RareEventChart}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) == 1 || throw(ArgumentError("Rare Event Control Chart requires one continuous Y column (count or time between events)."))
    _is_continuous(dt, roles.y[1]) || throw(ArgumentError("Rare Event Y column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        res = QFStats.rare_event_chart(column(sub, roles.y[1]).data)
        plot = PlotNode(PlotSpec(:control_chart;
            data = Dict("labels" => res.labels, "statistic" => res.statistic, "center" => res.center,
                        "lcl" => res.lcl, "ucl" => res.ucl, "violations" => res.violations),
            options = Dict("kind" => res.label, "ylabel" => String(roles.y[1]))))
        tab = TableNode(["Parameter", "Value"], Any[
            Any["Chart Type", res.label], Any["Points", length(res.statistic)],
            Any["LCL", res.lcl_val], Any["Center (Median)", res.cl_val],
            Any["UCL", res.ucl_val], Any["Violations", length(res.violations)],
        ])
        kids = ReportNode[plot, OutlineNode("Rare Event Limits", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Rare Event " * suffix, kids))
    end
    return AnalysisReport(:RareEventChart, Dict(:Y => roles.y, :By => roles.by),
                          OutlineNode("Rare Event Control Chart", children);
                          script = [string("Control Chart( Rare Event, ", join(roles_script(roles; include_x = false), ", "), " );")])
end

function _run(::Val{:Diagram}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 1) ||
        throw(ArgumentError("Diagram (Cause and Effect) requires one Child (Y) column and one Parent (X) column."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        pairs = Tuple{String,String}[]
        branch_cnt = Dict{String,Int}()
        for i in 1:n_rows(sub)
            p = column(sub, roles.x[1]).data[i]; c = column(sub, roles.y[1]).data[i]
            (ismissing(p) || ismissing(c)) && continue
            ps, cs = string(p), string(c)
            push!(pairs, (ps, cs))
            branch_cnt[ps] = get(branch_cnt, ps, 0) + 1
        end
        isempty(pairs) && throw(ArgumentError("Diagram found no valid Parent-Child pairs."))
        ranked = sort(collect(branch_cnt); by = kv -> (-kv[2], kv[1]))
        plot = PlotNode(PlotSpec(:bar_chart;
            data = Dict("levels" => String[kv[1] for kv in ranked], "counts" => Float64[kv[2] for kv in ranked]),
            options = Dict("column" => "Causes per Major Branch")))
        tree_rows = Any[Any[p, c] for (p, c) in pairs]
        kids = ReportNode[plot, OutlineNode("Cause-and-Effect Hierarchy", TableNode([String(roles.x[1]), String(roles.y[1])], tree_rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Diagram " * suffix, kids))
    end
    return AnalysisReport(:Diagram, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Cause and Effect Diagram", children);
                          script = [string("Diagram( ", join(roles_script(roles), ", "), " );")])
end
