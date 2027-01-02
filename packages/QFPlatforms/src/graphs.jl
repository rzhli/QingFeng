# ---------------------------------------------------------------------------
# Graph platforms (Priority 2A):
#   :GraphBuilder, :BubblePlot, :ScatterplotMatrix, :ParallelPlot, :CellPlot,
#   :Scatterplot3D, :ContourPlot, :TernaryPlot, :SurfacePlot,
#   :MixtureProfiler, :CustomProfiler.
#
# All computation happens in Julia; each platform emits a pure-data
# AnalysisReport with PlotSpec nodes rendered by QFGraph (CairoMakie).
# ---------------------------------------------------------------------------

function _graph_finite_rows(sub::DataTable, cols::Vector{Symbol})
    n = QFData.n_rows(sub)
    keep = Int[]
    for i in 1:n
        ok = true
        for c in cols
            v = column(sub, c).data[i]
            if !(v isa Real && isfinite(v))
                ok = false
                break
            end
        end
        ok && push!(keep, i)
    end
    return keep
end

# Smooth inverse-distance-weighted regular grid over scattered (x, y, z) points.
function _idw_grid(xs::Vector{Float64}, ys::Vector{Float64}, zs::Vector{Float64}; grid_n::Int = 31)
    xlo, xhi = extrema(xs)
    ylo, yhi = extrema(ys)
    xlo == xhi && (xlo -= 1.0; xhi += 1.0)
    ylo == yhi && (ylo -= 1.0; yhi += 1.0)
    gx = collect(range(xlo, xhi; length = grid_n))
    gy = collect(range(ylo, yhi; length = grid_n))
    dx = max(xhi - xlo, eps())
    dy = max(yhi - ylo, eps())
    Z = Matrix{Float64}(undef, grid_n, grid_n)
    for (ix, x0) in enumerate(gx), (iy, y0) in enumerate(gy)
        num = 0.0
        den = 0.0
        exact = NaN
        for k in eachindex(xs)
            d2 = ((x0 - xs[k]) / dx)^2 + ((y0 - ys[k]) / dy)^2
            if d2 < 1e-14
                exact = zs[k]
                break
            end
            w = 1.0 / d2
            num += w * zs[k]
            den += w
        end
        Z[ix, iy] = isnan(exact) ? (den > 0 ? num / den : NaN) : exact
    end
    return gx, gy, Z
end

# 1. Graph Builder ------------------------------------------------------------

const _GB_ELEMENTS = (:points, :line, :smoother, :bar, :boxplot, :histogram, :heatmap, :contour)

function _gb_default_element(sub::DataTable, ys::Vector{Symbol}, xs::Vector{Symbol})
    isempty(xs) && return :histogram
    isempty(ys) && return (_is_continuous(sub, xs[1]) ? :histogram : :bar)
    return _is_continuous(sub, xs[1]) ? :points : :bar
end

function _gb_group_node(sub::DataTable, roles::RoleSpec, opts::Dict{Symbol,Any})
    ys = roles.y
    xs = roles.x
    (isempty(ys) && isempty(xs)) &&
        throw(ArgumentError("Graph Builder needs at least one X or Y column."))
    elem = haskey(opts, :element) ? Symbol(lowercase(string(opts[:element]))) :
           _gb_default_element(sub, ys, xs)
    elem in _GB_ELEMENTS ||
        throw(ArgumentError("Unknown Graph Builder element ':$elem'."))
    overlay = isempty(roles.group) ? nothing : roles.group[1]
    size_col = isempty(roles.weight) ? nothing : roles.weight[1]
    xname = isempty(xs) ? "" : String(xs[1])
    yname = isempty(ys) ? "" : String(ys[1])
    title = strip(string(get(opts, :title, "")))
    if isempty(title)
        title = isempty(xname) ? yname : (isempty(yname) ? xname : "$yname vs. $xname")
    end
    n = QFData.n_rows(sub)
    data = Dict{String,Any}()
    if !isempty(xs)
        xv = column(sub, xs[1]).data
        if _is_continuous(sub, xs[1])
            data["x"] = Float64[(v isa Real && isfinite(v)) ? Float64(v) : NaN for v in xv]
            data["x_numeric"] = true
        else
            data["x_labels"] = String[v === missing ? "(Missing)" : string(v) for v in xv]
            data["x_numeric"] = false
        end
    end
    if !isempty(ys)
        yv = column(sub, ys[1]).data
        if _is_continuous(sub, ys[1])
            data["y"] = Float64[(v isa Real && isfinite(v)) ? Float64(v) : NaN for v in yv]
            data["y_numeric"] = true
        else
            data["y_labels"] = String[v === missing ? "(Missing)" : string(v) for v in yv]
            data["y_numeric"] = false
        end
    end
    if overlay !== nothing
        data["groups"] = String[v === missing ? "(Missing)" : string(v) for v in column(sub, overlay).data]
    end
    if size_col !== nothing && _is_continuous(sub, size_col)
        data["sizes"] = Float64[(v isa Real && isfinite(v)) ? Float64(v) : NaN for v in column(sub, size_col).data]
    end
    # Extra Y columns if multiple Y assigned
    if length(ys) > 1
        data["extra_y_names"] = String[String(y) for y in ys[2:end]]
        data["extra_y"] = [Float64[(v isa Real && isfinite(v)) ? Float64(v) : NaN for v in column(sub, y).data]
                           for y in ys[2:end]]
    end
    if elem === :points && length(xs) == length(ys) == 1 && data["y_numeric"] &&
       isempty(roles.by) && isnothing(overlay) && isnothing(size_col)
        data["row_layout"] = objectid(sub.row_states.marker)
    end
    spec = PlotSpec(:graph_builder;
        data = data,
        options = Dict{String,Any}(
            "element" => String(elem),
            "xlabel" => xname,
            "ylabel" => yname,
            "title" => title,
            "overlay" => overlay === nothing ? "" : String(overlay),
            "show_legend" => get(opts, :show_legend, true),
        ))
    summary = TableNode(["Property", "Value"], Any[
        Any["Element", String(elem)],
        Any["X", isempty(xname) ? "(none)" : xname],
        Any["Y", isempty(ys) ? "(none)" : join(String.(ys), ", ")],
        Any["Overlay / Color", overlay === nothing ? "(none)" : String(overlay)],
        Any["Rows", n],
    ])
    return ReportNode[PlotNode(spec), OutlineNode("Summary", summary)]
end

function _run(::Val{:GraphBuilder}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true, allow_weight = true)
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        kids = _gb_group_node(sub, roles, opts)
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Graph Builder " * suffix, kids))
    end
    parts = [_script_slot(label, names) for (label, names) in ((:Y, roles.y), (:X, roles.x), (:Group, roles.group),
             (:Weight, roles.weight), (:By, roles.by)) if !isempty(names)]
    haskey(opts, :element) && push!(parts, "Element( \"$(opts[:element])\" )")
    return AnalysisReport(:GraphBuilder,
                          Dict(:Y => roles.y, :X => roles.x, :Group => roles.group, :By => roles.by, :options => opts),
                          OutlineNode("Graph Builder", children);
                          script = [string("Graph Builder( ", join(parts, ", "), " );")])
end

# 2. Bubble Plot --------------------------------------------------------------

function _run(::Val{:BubblePlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true, allow_weight = true)
    length(roles.y) == 1 && length(roles.x) == 1 ||
        throw(ArgumentError("Bubble Plot requires one continuous Y column and one continuous X column."))
    (_is_continuous(dt, roles.y[1]) && _is_continuous(dt, roles.x[1])) ||
        throw(ArgumentError("Bubble Plot requires continuous numeric X and Y columns."))
    size_col = isempty(roles.weight) ? nothing : roles.weight[1]
    size_col === nothing || _is_continuous(dt, size_col) ||
        throw(ArgumentError("Bubble Plot Size role requires a continuous numeric column."))
    color_col = isempty(roles.group) ? nothing : roles.group[1]
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        req_cols = size_col === nothing ? [roles.x[1], roles.y[1]] : [roles.x[1], roles.y[1], size_col]
        keep = _graph_finite_rows(sub, req_cols)
        isempty(keep) && throw(ArgumentError("Bubble Plot has no complete numeric rows."))
        xs = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        ys = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        sz = size_col === nothing ? fill(1.0, length(keep)) :
             Float64[max(Float64(column(sub, size_col).data[i]), 0.0) for i in keep]
        pdata = Dict{String,Any}("x" => xs, "y" => ys, "sizes" => sz)
        if color_col !== nothing
            pdata["groups"] = String[let v = column(sub, color_col).data[i]; v === missing ? "(Missing)" : string(v) end for i in keep]
        end
        spec = PlotSpec(:bubble_plot; data = pdata, options = Dict{String,Any}(
            "xlabel" => String(roles.x[1]), "ylabel" => String(roles.y[1]),
            "size_label" => size_col === nothing ? "" : String(size_col),
            "color_label" => color_col === nothing ? "" : String(color_col)))
        tab = TableNode(["Metric", "Value"], Any[
            Any["Points", length(keep)],
            Any["X Range", "$(round(minimum(xs); sigdigits=5)) .. $(round(maximum(xs); sigdigits=5))"],
            Any["Y Range", "$(round(minimum(ys); sigdigits=5)) .. $(round(maximum(ys); sigdigits=5))"],
        ])
        kids = ReportNode[PlotNode(spec), OutlineNode("Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Bubble Plot " * suffix, kids))
    end
    return AnalysisReport(:BubblePlot, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Bubble Plot", children);
                          script = [string("Bubble Plot( ", join(roles_script(roles), ", "), " );")])
end

# 3. Scatterplot Matrix -------------------------------------------------------

function _run(::Val{:ScatterplotMatrix}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.y) >= 2 || throw(ArgumentError("Scatterplot Matrix requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Scatterplot Matrix requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    ell = Bool(get(opts, :density_ellipses, false))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        spec = PlotSpec(:scatterplot_matrix;
            data = Dict{String,Any}("columns" => String.(roles.y)),
            options = Dict{String,Any}("density_ellipses" => ell, "level" => Float64(level)))
        res = QFStats.multivariate(sub, roles.y)
        rows = Vector{Any}[]
        for i in 1:(length(roles.y) - 1), j in (i + 1):length(roles.y)
            push!(rows, Any[String(roles.y[i]), String(roles.y[j]), _val(res.correlation[i, j])])
        end
        tab = TableNode(["Variable 1", "Variable 2", "Correlation"], rows)
        kids = ReportNode[PlotNode(spec), OutlineNode("Pairwise Correlations", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Scatterplot Matrix " * suffix, kids))
    end
    return AnalysisReport(:ScatterplotMatrix, Dict(:Y => roles.y, :By => roles.by, :options => opts),
                          OutlineNode("Scatterplot Matrix", children);
                          script = [string("Scatterplot Matrix( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 4. Parallel Plot ------------------------------------------------------------

function _run(::Val{:ParallelPlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    length(roles.y) >= 2 || throw(ArgumentError("Parallel Plot requires at least two continuous Y columns."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Parallel Plot requires continuous numeric columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    standardized = get(opts, :scale, :standardized) !== :raw
    grp_col = isempty(roles.group) ? nothing : roles.group[1]
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, roles.y)
        isempty(keep) && throw(ArgumentError("Parallel Plot has no complete numeric rows."))
        mat = Matrix{Float64}(undef, length(keep), length(roles.y))
        summary_rows = Vector{Any}[]
        for (j, col) in enumerate(roles.y)
            vals = Float64[Float64(column(sub, col).data[i]) for i in keep]
            lo, hi = extrema(vals)
            push!(summary_rows, Any[String(col), length(vals), lo, mean(vals), hi])
            if standardized
                span = hi - lo
                mat[:, j] = span > 0 ? (vals .- lo) ./ span : fill(0.5, length(vals))
            else
                mat[:, j] = vals
            end
        end
        pdata = Dict{String,Any}("columns" => String.(roles.y), "matrix" => mat)
        if grp_col !== nothing
            pdata["groups"] = String[let v = column(sub, grp_col).data[i]; v === missing ? "(Missing)" : string(v) end for i in keep]
        end
        spec = PlotSpec(:parallel_plot; data = pdata,
                        options = Dict{String,Any}("standardized" => standardized))
        kids = ReportNode[PlotNode(spec),
            OutlineNode("Column Ranges", TableNode(["Column", "N", "Min", "Mean", "Max"], summary_rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Parallel Plot " * suffix, kids))
    end
    return AnalysisReport(:ParallelPlot, Dict(:Y => roles.y, :Group => roles.group, :By => roles.by),
                          OutlineNode("Parallel Plot", children);
                          script = [string("Parallel Plot( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 5. Cell Plot ----------------------------------------------------------------

function _run(::Val{:CellPlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    isempty(roles.y) && throw(ArgumentError("Cell Plot requires at least one continuous Y column."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Cell Plot requires continuous numeric Y columns."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    standardized = get(opts, :scale, :standardized) !== :raw
    lbl_col = isempty(roles.x) ? nothing : roles.x[1]
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        n = QFData.n_rows(sub)
        n > 0 || throw(ArgumentError("Cell Plot requires at least one row."))
        mat = Matrix{Float64}(undef, n, length(roles.y))
        summary_rows = Vector{Any}[]
        for (j, col) in enumerate(roles.y)
            raw = column(sub, col).data
            vals = Float64[(v isa Real && isfinite(v)) ? Float64(v) : NaN for v in raw]
            fin = filter(isfinite, vals)
            lo = isempty(fin) ? NaN : minimum(fin)
            hi = isempty(fin) ? NaN : maximum(fin)
            push!(summary_rows, Any[String(col), length(fin), _val(lo), _val(hi)])
            if standardized && !isempty(fin)
                μ = mean(fin); σ = length(fin) > 1 ? std(fin) : 0.0
                mat[:, j] = σ > 0 ? (vals .- μ) ./ σ : fill(0.0, n)
            else
                mat[:, j] = vals
            end
        end
        rlabels = lbl_col === nothing ? String[string(i) for i in 1:n] :
                  String[let v = column(sub, lbl_col).data[i]; v === missing ? "" : string(v) end for i in 1:n]
        spec = PlotSpec(:cell_plot;
            data = Dict{String,Any}("columns" => String.(roles.y), "row_labels" => rlabels, "matrix" => mat),
            options = Dict{String,Any}("standardized" => standardized))
        kids = ReportNode[PlotNode(spec),
            OutlineNode("Column Summary", TableNode(["Column", "Valid N", "Min", "Max"], summary_rows))]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Cell Plot " * suffix, kids))
    end
    return AnalysisReport(:CellPlot, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Cell Plot", children);
                          script = [string("Cell Plot( ", join(roles_script(roles), ", "), " );")])
end

# 6. Scatterplot 3D -----------------------------------------------------------

function _run(::Val{:Scatterplot3D}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true, allow_group = true)
    length(roles.y) == 3 || throw(ArgumentError("Scatterplot 3D requires exactly three continuous Y columns (X, Y, Z)."))
    all(c -> _is_continuous(dt, c), roles.y) ||
        throw(ArgumentError("Scatterplot 3D requires continuous numeric columns."))
    grp_col = isempty(roles.group) ? nothing : roles.group[1]
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, roles.y)
        isempty(keep) && throw(ArgumentError("Scatterplot 3D has no complete numeric rows."))
        xs = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        ys = Float64[Float64(column(sub, roles.y[2]).data[i]) for i in keep]
        zs = Float64[Float64(column(sub, roles.y[3]).data[i]) for i in keep]
        pdata = Dict{String,Any}("x" => xs, "y" => ys, "z" => zs)
        if grp_col !== nothing
            pdata["groups"] = String[let v = column(sub, grp_col).data[i]; v === missing ? "(Missing)" : string(v) end for i in keep]
        end
        spec = PlotSpec(:scatterplot_3d; data = pdata, options = Dict{String,Any}(
            "xlabel" => String(roles.y[1]), "ylabel" => String(roles.y[2]), "zlabel" => String(roles.y[3])))
        tab = TableNode(["Axis", "Column", "Min", "Mean", "Max"], Any[
            Any["X", String(roles.y[1]), minimum(xs), mean(xs), maximum(xs)],
            Any["Y", String(roles.y[2]), minimum(ys), mean(ys), maximum(ys)],
            Any["Z", String(roles.y[3]), minimum(zs), mean(zs), maximum(zs)],
        ])
        kids = ReportNode[PlotNode(spec), OutlineNode("Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Scatterplot 3D " * suffix, kids))
    end
    return AnalysisReport(:Scatterplot3D, Dict(:Y => roles.y, :Group => roles.group, :By => roles.by),
                          OutlineNode("Scatterplot 3D", children);
                          script = [string("Scatterplot 3D( ", join(roles_script(roles; include_x = false), ", "), " );")])
end

# 7. Contour Plot -------------------------------------------------------------

function _run(::Val{:ContourPlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 2) ||
        throw(ArgumentError("Contour Plot requires one continuous Y column and two continuous X columns."))
    all(c -> _is_continuous(dt, c), vcat(roles.y, roles.x)) ||
        throw(ArgumentError("Contour Plot requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.x[1], roles.x[2], roles.y[1]])
        length(keep) >= 3 || throw(ArgumentError("Contour Plot requires at least 3 complete points."))
        xs = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        ys = Float64[Float64(column(sub, roles.x[2]).data[i]) for i in keep]
        zs = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        gx, gy, Z = _idw_grid(xs, ys, zs; grid_n = 31)
        spec = PlotSpec(:contour_plot;
            data = Dict{String,Any}("gx" => gx, "gy" => gy, "z" => Z, "x" => xs, "y" => ys),
            options = Dict{String,Any}("xlabel" => String(roles.x[1]), "ylabel" => String(roles.x[2]),
                                       "zlabel" => String(roles.y[1])))
        tab = TableNode(["Variable", "N", "Min", "Mean", "Max"], Any[
            Any[String(roles.x[1]), length(xs), minimum(xs), mean(xs), maximum(xs)],
            Any[String(roles.x[2]), length(ys), minimum(ys), mean(ys), maximum(ys)],
            Any[String(roles.y[1]), length(zs), minimum(zs), mean(zs), maximum(zs)],
        ])
        kids = ReportNode[PlotNode(spec), OutlineNode("Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Contour Plot " * suffix, kids))
    end
    return AnalysisReport(:ContourPlot, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Contour Plot", children);
                          script = [string("Contour Plot( ", join(roles_script(roles), ", "), " );")])
end

# 8. Ternary Plot -------------------------------------------------------------

function _run(::Val{:TernaryPlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    length(roles.x) == 3 || throw(ArgumentError("Ternary Plot requires exactly three continuous X columns."))
    all(c -> _is_continuous(dt, c), roles.x) ||
        throw(ArgumentError("Ternary Plot X columns must be continuous numeric."))
    zcol = isempty(roles.y) ? nothing : roles.y[1]
    zcol === nothing || _is_continuous(dt, zcol) ||
        throw(ArgumentError("Ternary Plot contour/color column must be continuous numeric."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        req = zcol === nothing ? roles.x : vcat(roles.x, [zcol])
        keep = _graph_finite_rows(sub, req)
        isempty(keep) && throw(ArgumentError("Ternary Plot has no complete numeric rows."))
        px = Float64[]; py = Float64[]; zs = Float64[]
        for i in keep
            a = Float64(column(sub, roles.x[1]).data[i])
            b = Float64(column(sub, roles.x[2]).data[i])
            c = Float64(column(sub, roles.x[3]).data[i])
            s = a + b + c
            (a >= 0 && b >= 0 && c >= 0 && s > 0) || continue
            bn = b / s; cn = c / s
            push!(px, bn + 0.5 * cn)
            push!(py, (sqrt(3.0) / 2.0) * cn)
            zcol === nothing || push!(zs, Float64(column(sub, zcol).data[i]))
        end
        isempty(px) && throw(ArgumentError("Ternary Plot requires non-negative mixture rows with positive sum."))
        pdata = Dict{String,Any}("px" => px, "py" => py)
        zcol === nothing || (pdata["z"] = zs)
        spec = PlotSpec(:ternary_plot; data = pdata, options = Dict{String,Any}(
            "a" => String(roles.x[1]), "b" => String(roles.x[2]), "c" => String(roles.x[3]),
            "zlabel" => zcol === nothing ? "" : String(zcol)))
        tab = TableNode(["Component", "Valid Points"], Any[
            Any[join(String.(roles.x), ", "), length(px)],
        ])
        kids = ReportNode[PlotNode(spec), OutlineNode("Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Ternary Plot " * suffix, kids))
    end
    return AnalysisReport(:TernaryPlot, Dict(:X => roles.x, :Y => roles.y, :By => roles.by),
                          OutlineNode("Ternary Plot", children);
                          script = [string("Ternary Plot( ", join(roles_script(roles), ", "), " );")])
end

# 9. Surface Plot -------------------------------------------------------------

function _run(::Val{:SurfacePlot}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (length(roles.y) == 1 && length(roles.x) == 2) ||
        throw(ArgumentError("Surface Plot requires one continuous Y column and two continuous X columns."))
    all(c -> _is_continuous(dt, c), vcat(roles.y, roles.x)) ||
        throw(ArgumentError("Surface Plot requires continuous numeric columns."))
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        keep = _graph_finite_rows(sub, [roles.x[1], roles.x[2], roles.y[1]])
        length(keep) >= 3 || throw(ArgumentError("Surface Plot requires at least 3 complete points."))
        xs = Float64[Float64(column(sub, roles.x[1]).data[i]) for i in keep]
        ys = Float64[Float64(column(sub, roles.x[2]).data[i]) for i in keep]
        zs = Float64[Float64(column(sub, roles.y[1]).data[i]) for i in keep]
        gx, gy, Z = _idw_grid(xs, ys, zs; grid_n = 25)
        spec = PlotSpec(:surface_plot;
            data = Dict{String,Any}("gx" => gx, "gy" => gy, "z" => Z, "x" => xs, "y" => ys, "pts_z" => zs),
            options = Dict{String,Any}("xlabel" => String(roles.x[1]), "ylabel" => String(roles.x[2]),
                                       "zlabel" => String(roles.y[1])))
        tab = TableNode(["Variable", "N", "Min", "Max"], Any[
            Any[String(roles.x[1]), length(xs), minimum(xs), maximum(xs)],
            Any[String(roles.x[2]), length(ys), minimum(ys), maximum(ys)],
            Any[String(roles.y[1]), length(zs), minimum(zs), maximum(zs)],
        ])
        kids = ReportNode[PlotNode(spec), OutlineNode("Summary", tab)]
        isempty(suffix) ? append!(children, kids) : push!(children, OutlineNode("Surface Plot " * suffix, kids))
    end
    return AnalysisReport(:SurfacePlot, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Surface Plot", children);
                          script = [string("Surface Plot( ", join(roles_script(roles), ", "), " );")])
end

# 10. Mixture Profiler --------------------------------------------------------

function _run(::Val{:MixtureProfiler}, dt::DataTable, roles::RoleSpec;
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (!isempty(roles.y) && length(roles.x) == 3) ||
        throw(ArgumentError("Mixture Profiler requires at least one continuous Y response and three mixture X columns."))
    all(c -> _is_continuous(dt, c), vcat(roles.y, roles.x)) ||
        throw(ArgumentError("Mixture Profiler requires continuous numeric columns."))
    a_col, b_col, c_col = roles.x[1], roles.x[2], roles.x[3]
    # Fit Scheffé quadratic model via unconstrained two-component basis (b, c, b*c, b*b, c*c) with a = 1 - b - c.
    children = ReportNode[]
    for (suffix, sub) in by_groups(dt, roles.by)
        for ycol in roles.y
            keep = _graph_finite_rows(sub, [a_col, b_col, c_col, ycol])
            length(keep) >= 4 || throw(ArgumentError("Mixture Profiler needs at least 4 complete rows."))
            a_v = Float64[]; b_v = Float64[]; c_v = Float64[]; y_v = Float64[]
            for i in keep
                a = Float64(column(sub, a_col).data[i])
                b = Float64(column(sub, b_col).data[i])
                c = Float64(column(sub, c_col).data[i])
                s = a + b + c
                (a >= 0 && b >= 0 && c >= 0 && s > 0) || continue
                push!(a_v, a / s); push!(b_v, b / s); push!(c_v, c / s)
                push!(y_v, Float64(column(sub, ycol).data[i]))
            end
            n = length(y_v)
            n >= 4 || throw(ArgumentError("Mixture Profiler needs at least 4 valid mixture rows."))
            # Scheffé linear (3 params) if n < 7, Scheffé quadratic (6 params) if n >= 7.
            X = n >= 7 ? hcat(a_v, b_v, c_v, a_v .* b_v, a_v .* c_v, b_v .* c_v) : hcat(a_v, b_v, c_v)
            β = X \ y_v
            pred(a, b, c) = length(β) == 6 ?
                β[1]*a + β[2]*b + β[3]*c + β[4]*a*b + β[5]*a*c + β[6]*b*c :
                β[1]*a + β[2]*b + β[3]*c
            # Evaluate on simplex grid
            g_px = Float64[]; g_py = Float64[]; g_z = Float64[]
            best_z = -Inf; best_abc = (1/3, 1/3, 1/3)
            steps = 25
            for i in 0:steps, j in 0:(steps - i)
                b = i / steps; c = j / steps; a = 1.0 - b - c
                z = pred(a, b, c)
                push!(g_px, b + 0.5 * c)
                push!(g_py, (sqrt(3.0) / 2.0) * c)
                push!(g_z, z)
                if z > best_z
                    best_z = z; best_abc = (a, b, c)
                end
            end
            spec = PlotSpec(:mixture_profiler;
                data = Dict{String,Any}("px" => g_px, "py" => g_py, "z" => g_z,
                                        "opt_px" => best_abc[2] + 0.5 * best_abc[3],
                                        "opt_py" => (sqrt(3.0) / 2.0) * best_abc[3]),
                options = Dict{String,Any}("a" => String(a_col), "b" => String(b_col),
                                           "c" => String(c_col), "y" => String(ycol)))
            opt_tab = TableNode(["Component", "Optimal Proportion"], Any[
                Any[String(a_col), best_abc[1]],
                Any[String(b_col), best_abc[2]],
                Any[String(c_col), best_abc[3]],
                Any["Predicted $(ycol)", best_z],
            ])
            node = OutlineNode("Mixture Profiler: $(ycol)", ReportNode[PlotNode(spec), OutlineNode("Optimal Mixture", opt_tab)])
            push!(children, isempty(suffix) ? node : OutlineNode("$(ycol) ($suffix)", [node]))
        end
    end
    return AnalysisReport(:MixtureProfiler, Dict(:Y => roles.y, :X => roles.x, :By => roles.by),
                          OutlineNode("Mixture Profiler", children);
                          script = [string("Mixture Profiler( ", join(roles_script(roles), ", "), " );")])
end

# 11. Custom Profiler ---------------------------------------------------------

function _run(::Val{:CustomProfiler}, dt::DataTable, roles::RoleSpec; level::Real = 0.95,
              options::AbstractDict = Dict{Symbol,Any}())
    check_roles!(dt, roles; allow_by = true)
    (!isempty(roles.y) && !isempty(roles.x)) ||
        throw(ArgumentError("Custom Profiler requires at least one continuous Y column and one X factor."))
    opts = Dict{Symbol,Any}(Symbol(k) => v for (k, v) in options)
    # Build automatic maximization limits from each response's observed range when not provided,
    # then delegate to the shared Profiler machinery with maximize = true.
    if !haskey(opts, :response_limits)
        rlims = Dict{Symbol,Any}()
        for y in roles.y
            vals = Float64[Float64(v) for v in column(dt, y).data if v isa Real && isfinite(v)]
            if length(vals) >= 2 && minimum(vals) < maximum(vals)
                rlims[y] = Dict(:goal => :maximize, :lower => minimum(vals), :upper => maximum(vals), :importance => 1.0)
            end
        end
        isempty(rlims) || (opts[:response_limits] = rlims)
    end
    opts[:maximize] = true
    rep = _run(Val(:Profiler), dt, roles; level = level, options = opts)
    return AnalysisReport(:CustomProfiler, rep.input,
                          OutlineNode("Custom Profiler", rep.root.children);
                          script = [string("Custom Profiler( ", join(roles_script(roles), ", "), " );")])
end
