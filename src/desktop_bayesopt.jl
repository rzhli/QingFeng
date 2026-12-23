# ---------------------------------------------------------------------------
# Bayes Opt Simulator desktop service (Run Simulation, Clear/Reset,
# Multi-Run Monte Carlo, Compare Results, Example Dataset).
# Supports both fast profiled GP and lazy-loaded Turing.jl MAP/NUTS backends.
# ---------------------------------------------------------------------------

function _ensure_turing_if_requested(inference::Symbol)
    if inference in (:turing_map, :turing_nuts)
        _optional_module(:Turing)
    end
end

function _bayesopt_example_table()
    # Multi-response formulation example with pre-built prediction formula columns
    silica = Float64[0.7, 1.2, 1.7, 0.9, 1.5, 1.1]
    silane = Float64[40.0, 50.0, 60.0, 55.0, 45.0, 52.0]
    sulfur = Float64[1.8, 2.3, 2.8, 2.1, 2.6, 2.2]
    abrasion = Float64[120.0 + 32.0 * silica[i] - 18.0 * (silica[i] - 1.35)^2 + 0.6 * silane[i] - 0.02 * (silane[i] - 54.0)^2 + 12.0 * sulfur[i] - 9.0 * (sulfur[i] - 2.35)^2 for i in 1:6]
    modulus = Float64[1100.0 + 420.0 * silica[i] + 15.0 * silane[i] + 280.0 * sulfur[i] - 180.0 * (silica[i] - 1.4)^2 for i in 1:6]
    dt = DataTable("BayesOpt Example"; columns = [
        Column("Silica", silica),
        Column("Silane", silane),
        Column("Sulfur", sulfur),
        Column("Abrasion", abrasion),
        Column("Modulus", modulus),
    ])
    add_formula_column!(dt, "Pred Abrasion",
        "120 + 32 * :Silica - 18 * (:Silica - 1.35)^2 + 0.6 * :Silane - 0.02 * (:Silane - 54)^2 + 12 * :Sulfur - 9 * (:Sulfur - 2.35)^2")
    add_formula_column!(dt, "Pred Modulus",
        "1100 + 420 * :Silica + 15 * :Silane + 280 * :Sulfur - 180 * (:Silica - 1.4)^2")
    return dt
end

function _bo_run_sequence(base_dt::DataTable, ys::Vector{Symbol}, preds::Vector{Symbol}, xs::Vector{Symbol};
                          iterations::Int = 5, batch_size::Int = 1, seed::Int = 42,
                          add_purpose::Bool = true, random_start::Bool = false, init_n::Int = 4,
                          noise_sd::Float64 = 0.0, inference::Symbol = :fast,
                          goals::Dict{Symbol,Symbol} = Dict{Symbol,Symbol}())
    _ensure_turing_if_requested(inference)
    dt = deepcopy(base_dt)
    n_orig = n_rows(dt)
    n_orig >= 3 || throw(ArgumentError("Bayes Opt Simulator needs at least 3 historical rows."))
    rng = QFStats.Random.MersenneTwister(seed)
    # Optional random starting subset
    if random_start && init_n < n_orig
        k_init = max(3, min(init_n, n_orig))
        keep_idx = sort!(QFStats.Random.randperm(rng, n_orig)[1:k_init])
        dt = subset_table(dt; rows = keep_idx)
    end
    # Bounds from full base_dt factor ranges
    bounds = Tuple{Float64,Float64}[]
    for x in xs
        v = Float64[Float64(val) for val in column(base_dt, x).data if val isa Real && isfinite(val)]
        lo, hi = extrema(v)
        lo == hi && (lo -= 1.0; hi += 1.0)
        push!(bounds, (lo, hi))
    end
    # Fit fallback GP oracles on base_dt if prediction formula columns are not provided
    oracles = Dict{Symbol,Any}()
    use_formulas = length(preds) == length(ys) && all(p -> has_column(dt, String(p)), preds)
    if !use_formulas
        Xbase = hcat([Float64[Float64(v) for v in column(base_dt, x).data] for x in xs]...)
        Xsc_b = hcat([bounds[j][2] > bounds[j][1] ? (Xbase[:, j] .- bounds[j][1]) ./ (bounds[j][2] - bounds[j][1]) : fill(0.5, size(Xbase, 1)) for j in eachindex(xs)]...)
        for y in ys
            yb = Float64[Float64(v) for v in column(base_dt, y).data]
            oracles[y] = (Xsc = Xsc_b, y = yb, gp = gaussian_process_fit(base_dt, y, xs))
        end
    end

    n0 = n_rows(dt)
    reasons = fill("Historical", n0)
    iters = fill(0, n0)
    loo_hist = Dict(y => fill(NaN, n0) for y in ys)
    err_hist = Dict(y => fill(NaN, n0) for y in ys)
    des_hist = fill(NaN, n0)

    # Initial desirability
    step0 = bayesian_optimization_step(dt, ys, xs; batch_size = 1, goals = goals, bounds = bounds,
                                       inference = inference, seed = seed)
    for (idx, r) in enumerate(step0.rows)
        des_hist[r] = step0.obs_des[idx]
    end
    for d in step0.diagnostics
        y_sym = Symbol(d.y)
        loo_hist[y_sym][end] = d.loo_r2
        err_hist[y_sym][end] = d.meas_error
    end

    # Main Auto-Run BO loop
    for it in 1:iterations
        st = bayesian_optimization_step(dt, ys, xs; batch_size = batch_size, goals = goals,
                                        bounds = bounds, inference = inference, seed = seed + it * 17)
        for prop in st.proposals
            add_rows!(dt, 1)
            r = n_rows(dt)
            for (j, x) in enumerate(xs)
                column(dt, x).data[r] = prop.x[j]
            end
            if use_formulas
                refresh_formulas!(dt)
                for (yi, y) in enumerate(ys)
                    pv = column(dt, preds[yi]).data[r]
                    val = (pv isa Real && isfinite(pv)) ? Float64(pv) : QFStats.mean(Float64[Float64(v) for v in column(dt, y).data[1:(r - 1)] if v isa Real && isfinite(v)])
                    noise_sd > 0 && (val += noise_sd * randn(rng))
                    column(dt, y).data[r] = val
                end
            else
                for y in ys
                    o = oracles[y]
                    mu_o, _ = QFStats._gp_predict_point(o.Xsc, o.y, o.gp, prop.x,
                                                          [b[1] for b in bounds], [b[2] for b in bounds])
                    noise_sd > 0 && (mu_o += noise_sd * randn(rng))
                    column(dt, y).data[r] = mu_o
                end
            end
            push!(reasons, prop.reason)
            push!(iters, it)
            push!(des_hist, NaN)
            for y in ys
                push!(loo_hist[y], NaN)
                push!(err_hist[y], NaN)
            end
        end
        # Recompute desirability & diagnostics after batch completes
        st_after = bayesian_optimization_step(dt, ys, xs; batch_size = 1, goals = goals,
                                              bounds = bounds, inference = inference, seed = seed + it * 31)
        for (idx, r) in enumerate(st_after.rows)
            des_hist[r] = st_after.obs_des[idx]
        end
        for d in st_after.diagnostics
            y_sym = Symbol(d.y)
            loo_hist[y_sym][end] = d.loo_r2
            err_hist[y_sym][end] = d.meas_error
        end
    end

    # Attach/update standard simulator tracking columns
    n_tot = n_rows(dt)
    function set_or_add!(name::String, data; dtype = :Numeric, mtype = :Continuous)
        if has_column(dt, name)
            delete_columns!(dt, [name])
        end
        add_column!(dt, Column(name, data; data_type = dtype, modeling_type = mtype))
    end
    set_or_add!("Experiment Number", collect(1:n_tot); dtype = :Numeric, mtype = :Continuous)
    set_or_add!("Iteration", iters; dtype = :Numeric, mtype = :Nominal)
    set_or_add!("Reason Added", reasons; dtype = :Character, mtype = :Nominal)
    if add_purpose
        purposes = String[QFStats._bo_purpose(r) for r in reasons]
        set_or_add!("Purpose", purposes; dtype = :Character, mtype = :Nominal)
    end
    set_or_add!("Observed Joint Desirability", des_hist; dtype = :Numeric, mtype = :Continuous)
    for y in ys
        set_or_add!("LOO RSq - $(y)", loo_hist[y]; dtype = :Numeric, mtype = :Continuous)
        set_or_add!("Meas Error - $(y)", err_hist[y]; dtype = :Numeric, mtype = :Continuous)
    end
    dt.metadata["Batch Size"] = batch_size
    dt.metadata["bayesopt_historical_rows"] = n0

    # Attach visualization & simulation table scripts
    vis_scripts = [
        ("Desirability vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :Name(\"Observed Joint Desirability\") ) ) );"),
        ("Y Responses vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :$(ys[1]) ) ) );"),
        ("Model Diagnostics vs Experiment", "Graph Builder( Variables( X( :Name(\"Experiment Number\") ), Y( :Name(\"LOO RSq - $(ys[1])\") ) ) );"),
        ("X Factor Scatterplot Matrix", "Scatterplot Matrix( Y( $(join([":$x" for x in xs], ", ")) ) );"),
    ]
    if length(xs) >= 3
        push!(vis_scripts, ("X Factor 3D Scatterplot", "Scatterplot 3D( Y( :$(xs[1]), :$(xs[2]), :$(xs[3]) ) );"))
    end
    for (sname, ssrc) in vis_scripts
        idx = findfirst(s -> s.name == sname, dt.table_scripts)
        if idx === nothing
            push!(dt.table_scripts, TableScript(sname, ssrc))
        else
            dt.table_scripts[idx] = TableScript(sname, ssrc)
        end
    end
    return (table = dt, n_hist = n0, n_total = n_tot, best_des = maximum(filter(isfinite, des_hist)),
            des_hist = des_hist, reasons = reasons, loo_hist = loo_hist, err_hist = err_hist,
            backend = step0.backend)
end

function _bayesopt_report(res, ys::Vector{Symbol}, xs::Vector{Symbol}, batch_size::Int)
    exp_n = collect(1.0:res.n_total)
    best_so_far = Float64[maximum(filter(isfinite, res.des_hist[1:i])) for i in 1:res.n_total]
    des_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => exp_n, "y" => res.des_hist, "ft" => exp_n, "fy" => best_so_far),
        options = Dict("ylabel" => "Observed Joint Desirability",
                       "title" => "Desirability vs Experiment (Batch Size = $batch_size, $(res.backend))")))
    y1 = ys[1]
    y1_vals = Float64[Float64(v) for v in column(res.table, y1).data]
    y_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => exp_n, "y" => y1_vals, "ft" => Float64[], "fy" => Float64[]),
        options = Dict("ylabel" => String(y1), "title" => "Y Responses vs Experiment: $(y1)")))
    diag_t = Float64[Float64(i) for i in 1:res.n_total if isfinite(res.loo_hist[y1][i])]
    diag_r2 = Float64[res.loo_hist[y1][i] for i in 1:res.n_total if isfinite(res.loo_hist[y1][i])]
    diag_plot = PlotNode(PlotSpec(:time_series_plot;
        data = Dict("t" => diag_t, "y" => diag_r2, "ft" => Float64[], "fy" => Float64[]),
        options = Dict("ylabel" => "LOO RSquare", "title" => "Model Diagnostics vs Experiment: LOO RSq - $(y1)")))
    purposes = [QFStats._bo_purpose(r) for r in res.reasons]
    p_lvls = ["Historical", "Exploration", "Exploitation", "Repeat Best"]
    p_cnts = Float64[count(==(l), purposes) for l in p_lvls]
    p_plot = PlotNode(PlotSpec(:bar_chart;
        data = Dict("levels" => p_lvls, "counts" => p_cnts),
        options = Dict("column" => "Experiment Purpose Breakdown")))
    kids = ReportNode[
        des_plot, y_plot, diag_plot, p_plot,
        TextNode("Backend: $(res.backend)   Historical Runs: $(res.n_hist)   Total Runs: $(res.n_total)   Best Joint Desirability: $(round(res.best_des; digits=4))"),
        OutlineNode("Purpose Summary", TableNode(["Purpose", "Count", "Percent (%)"],
            Any[Any[p_lvls[i], Int(p_cnts[i]), 100.0 * p_cnts[i] / res.n_total] for i in eachindex(p_lvls)])),
    ]
    if length(xs) >= 3
        x1 = Float64[Float64(v) for v in column(res.table, xs[1]).data]
        x2 = Float64[Float64(v) for v in column(res.table, xs[2]).data]
        x3 = Float64[Float64(v) for v in column(res.table, xs[3]).data]
        push!(kids, OutlineNode("X Factor 3D Scatterplot",
            PlotNode(PlotSpec(:scatterplot_3d;
                data = Dict("x" => x1, "y" => x2, "z" => x3),
                options = Dict("xlabel" => String(xs[1]), "ylabel" => String(xs[2]),
                               "zlabel" => String(xs[3]), "title" => "Factor Space Exploration (3D)")))))
    end
    return AnalysisReport(:BayesOptSimulator, Dict(:Y => ys, :X => xs, :BatchSize => batch_size),
                          OutlineNode("Bayes Opt Simulator", kids);
                          script = ["Bayes Opt Simulator( Y( $(join([":$y" for y in ys], ", ")) ), X( $(join([":$x" for x in xs], ", ")) ), Batch Size( $batch_size ) );"])
end

function _desktop_bayesopt(request::AbstractDict, operation::String)
    if operation == "bayesopt_sim_example"
        dt = _bayesopt_example_table()
        SESSION[] = Session(dt, dt.name, copy(SESSION[].script))
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("created_table" => true, "name" => dt.name,
                                "rows" => n_rows(dt), "cols" => n_cols(dt))
    elseif operation == "bayesopt_sim_reset"
        table = require_table(SESSION[])
        if has_column(table, "Reason Added")
            keep = [i for i in 1:n_rows(table) if string(column(table, "Reason Added").data[i]) == "Historical"]
            if !isempty(keep) && length(keep) < n_rows(table)
                table = subset_table(table; rows = keep)
            end
        end
        drop = [c.name for c in table.columns if c.name in ("Experiment Number", "Iteration", "Reason Added", "Purpose", "Observed Joint Desirability") ||
                startswith(c.name, "LOO RSq - ") || startswith(c.name, "Meas Error - ")]
        isempty(drop) || delete_columns!(table, drop)
        SESSION[] = Session(table, table.name, copy(SESSION[].script))
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("reset" => true, "rows" => n_rows(table))
    elseif operation == "bayesopt_sim_run"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 100)
        bs = _desktop_integer(request, "batch_size"; default = 1, min = 1, max = 20)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        add_purpose = _desktop_boolean(request, "add_purpose"; default = true)
        random_start = _desktop_boolean(request, "random_start"; default = false)
        init_n = _desktop_integer(request, "init_n"; default = 4, min = 3, max = 500)
        clone = _desktop_boolean(request, "clone_table"; default = false)
        noise_sd = _doe_number(request, "noise_sd"; default = 0.0)
        inf = Symbol(lowercase(_desktop_string(request, "inference"; default = "fast")))
        res = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs, seed = seed,
                               add_purpose = add_purpose, random_start = random_start, init_n = init_n,
                               noise_sd = noise_sd, inference = inf)
        res.table.name = clone ? "$(table.name) (BayesOpt B$bs)" : table.name
        SESSION[] = Session(res.table, res.table.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0
        rep = _bayesopt_report(res, ys, xs, bs)
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "rows" => res.n_total,
                                "best_desirability" => res.best_des, "backend" => res.backend)
    elseif operation == "bayesopt_sim_multirun"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 50)
        bs = _desktop_integer(request, "batch_size"; default = 1, min = 1, max = 10)
        n_runs = _desktop_integer(request, "n_runs"; default = 5, min = 2, max = 50)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        noise_sd = _doe_number(request, "noise_sd"; default = 0.0)
        trajectories = Vector{Float64}[]
        finals = Float64[]
        run_rows = Any[]
        for r in 1:n_runs
            sim = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs,
                                   seed = seed + r * 101, noise_sd = noise_sd, inference = :fast)
            best_curve = Float64[maximum(filter(isfinite, sim.des_hist[1:i])) for i in 1:sim.n_total]
            push!(trajectories, best_curve)
            push!(finals, sim.best_des)
            push!(run_rows, Any["Run $r", seed + r * 101, sim.n_total, sim.best_des])
        end
        m_len = minimum(length, trajectories)
        gx = collect(1.0:m_len)
        mean_curve = Float64[QFStats.mean(tr[i] for tr in trajectories) for i in 1:m_len]
        min_curve = Float64[minimum(tr[i] for tr in trajectories) for i in 1:m_len]
        max_curve = Float64[maximum(tr[i] for tr in trajectories) for i in 1:m_len]
        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => gx,
                        "curve_names" => String["Mean Best Desirability", "Max Across Runs", "Min Across Runs"],
                        "curves" => Vector{Float64}[mean_curve, max_curve, min_curve]),
            options = Dict("xlabel" => "Experiment Number", "ylabel" => "Best Joint Desirability",
                           "title" => "Multi-Run Bayes Opt Convergence ($n_runs runs, Batch Size = $bs)")))
        sum_tab = TableNode(["Metric", "Value"], Any[
            Any["Monte Carlo Runs", n_runs], Any["Iterations × Batch Size", "$iters × $bs"],
            Any["Mean Final Desirability", QFStats.mean(finals)], Any["Median Final Desirability", QFStats.median(finals)],
            Any["Min / Max Final Desirability", "$(round(minimum(finals); digits=4)) / $(round(maximum(finals); digits=4))"],
        ])
        rep = AnalysisReport(:BayesOptMultiRun, Dict(:Y => ys, :X => xs, :Runs => n_runs),
            OutlineNode("Multi-Run Bayes Opt Simulation", ReportNode[
                plot, OutlineNode("Convergence Summary", sum_tab),
                OutlineNode("Per-Run Results", TableNode(["Run", "Seed", "Total Experiments", "Final Best Desirability"], run_rows)),
            ]);
            script = ["Multi-Run Bayes Opt( Runs( $n_runs ), Iterations( $iters ), Batch Size( $bs ) );"])
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "runs" => n_runs,
                                "mean_final_desirability" => QFStats.mean(finals))
    elseif operation == "bayesopt_sim_compare"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "responses"))
        xs = Symbol.(_desktop_names(request, "factors"))
        preds = Symbol.(_desktop_names(request, "predictors"; default = String[]))
        iters = _desktop_integer(request, "iterations"; default = 5, min = 1, max = 50)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        raw_paths = get(request, "file_paths", Any[])
        raw_batches = get(request, "batch_sizes", Any[1, 2, 3])
        tables_to_cmp = Tuple{String,Int,DataTable}[]
        if raw_paths isa AbstractVector && length(raw_paths) >= 2
            for p in raw_paths
                ps = strip(String(p))
                isempty(ps) && continue
                t_load = read_document(url_to_path(ps))
                bs_v = Int(get(t_load.metadata, "Batch Size", 1))
                push!(tables_to_cmp, (isempty(t_load.name) ? basename(ps) : t_load.name, bs_v, t_load))
            end
        else
            batches = Int[Int(b) for b in raw_batches if b isa Integer && 1 <= b <= 20]
            isempty(batches) && (batches = [1, 2, 3])
            for bs in batches
                sim = _bo_run_sequence(table, ys, preds, xs; iterations = iters, batch_size = bs,
                                       seed = seed, inference = :fast)
                push!(tables_to_cmp, ("Batch Size $bs", bs, sim.table))
            end
        end
        length(tables_to_cmp) >= 2 || throw(ArgumentError("Compare Results requires at least 2 approaches or tables."))

        # Build concatenated comparison table with Source Table & Source Batch Size
        src_col = String[]; bs_col = Int[]; exp_col = Int[]; purp_col = String[]; des_col = Float64[]
        ycols = Dict(y => Float64[] for y in ys)
        xcols = Dict(x => Float64[] for x in xs)
        curve_names = String[]; curves = Vector{Float64}[]; sum_rows = Any[]
        max_len = 0
        for (lbl, bsv, dt_i) in tables_to_cmp
            nr = n_rows(dt_i)
            max_len = max(max_len, nr)
            des_v = has_column(dt_i, "Observed Joint Desirability") ?
                Float64[v isa Real && isfinite(v) ? Float64(v) : NaN for v in column(dt_i, "Observed Joint Desirability").data] :
                fill(NaN, nr)
            purp_v = has_column(dt_i, "Purpose") ? String[string(v) for v in column(dt_i, "Purpose").data] : fill("Historical", nr)
            for i in 1:nr
                push!(src_col, lbl); push!(bs_col, bsv); push!(exp_col, i)
                push!(purp_col, purp_v[i]); push!(des_col, des_v[i])
                for y in ys; push!(ycols[y], Float64(column(dt_i, y).data[i])); end
                for x in xs; push!(xcols[x], Float64(column(dt_i, x).data[i])); end
            end
            best_c = Float64[let f = filter(isfinite, des_v[1:i]); isempty(f) ? NaN : maximum(f) end for i in 1:nr]
            push!(curve_names, lbl); push!(curves, best_c)
            n_expl = count(==("Exploration"), purp_v); n_expt = count(==("Exploitation"), purp_v)
            push!(sum_rows, Any[lbl, bsv, nr, maximum(filter(isfinite, des_v); init = NaN), n_expl, n_expt])
        end
        # Pad shorter curves with their final value for overlay plotting
        gx = collect(1.0:max_len)
        padded = [length(c) == max_len ? c : vcat(c, fill(last(c), max_len - length(c))) for c in curves]
        cmp_cols = Column[
            Column("Source Table", src_col; data_type = :Character, modeling_type = :Nominal),
            Column("Source Batch Size", bs_col; data_type = :Numeric, modeling_type = :Nominal),
            Column("Experiment Number", exp_col; data_type = :Numeric, modeling_type = :Continuous),
            Column("Purpose", purp_col; data_type = :Character, modeling_type = :Nominal),
            Column("Observed Joint Desirability", des_col; data_type = :Numeric, modeling_type = :Continuous),
        ]
        for y in ys; push!(cmp_cols, Column(String(y), ycols[y])); end
        for x in xs; push!(cmp_cols, Column(String(x), xcols[x])); end
        cmp_dt = DataTable("BayesOpt Compare Results"; columns = cmp_cols)
        SESSION[] = Session(cmp_dt, cmp_dt.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0

        plot = PlotNode(PlotSpec(:fit_curve_plot;
            data = Dict("x" => Float64[], "y" => Float64[], "gx" => gx,
                        "curve_names" => curve_names, "curves" => padded),
            options = Dict("xlabel" => "Experiment Number", "ylabel" => "Best Joint Desirability",
                           "title" => "Compare Approaches: Desirability vs Experiment")))
        rep = AnalysisReport(:BayesOptCompare, Dict(:Approaches => curve_names),
            OutlineNode("Bayes Opt Compare Results", ReportNode[
                plot,
                OutlineNode("Approach Summary", TableNode(["Source Table", "Batch Size", "Total Runs", "Best Desirability", "Exploration Runs", "Exploitation Runs"], sum_rows)),
            ]);
            script = ["Bayes Opt Compare Results();"])
        _record_report!(SESSION[], rep)
        return Dict{String,Any}("report_opened" => true, "created_table" => true,
                                "approaches" => length(curve_names), "rows" => n_rows(cmp_dt))
    end
    throw(ArgumentError("Unknown Bayes Opt Simulator operation '$operation'."))
end

# ---------------------------------------------------------------------------
# Interactive Bayesian Optimization Platform desktop service (`bo_*` ops)
# Supports: heterogeneous GP surrogates, automatic/custom candidate sets,
# Hit-and-Run linear + cardinality constrained sampler, 3-phase Auto Mode,
# Custom Batch Customizer (6 acquisition functions), GP Prediction Profiler,
# batch export (append/new table), and startup script round-trip.
# ---------------------------------------------------------------------------

mutable struct _BOSessionState
    id::String
    table_name::String
    res::QFStats.BOAnalysisResult
    selected_indices::Vector{Int}
    selected_reasons::Vector{String}
    custom_points::Dict{Int,Vector{Any}}
    next_custom_id::Int
    iteration_col::Union{Nothing,Symbol}
    batch_size::Int
    candidate_size::Int
    candidate_path::String
    sort_by::String
    sort_desc::Bool
end

function _bo_batch_matrix(st::_BOSessionState)
    res = st.res
    d = length(res.factors)
    b = length(st.selected_indices)
    X_batch = Matrix{Float64}(undef, d, b)
    for (bi, c) in enumerate(st.selected_indices)
        if c > 0
            @views X_batch[:, bi] .= res.candidates.X_cand[:, c]
        else
            rv = get(st.custom_points, c, nothing)
            if rv !== nothing
                for j in 1:d
                    X_batch[j, bi] = QFStats._bo_encode_value(res.factors[j], rv[j])
                end
            else
                @views X_batch[:, bi] .= 0.5
            end
        end
    end
    return X_batch
end

function _bo_sync_augmented_scores!(st::_BOSessionState)
    X_b = _bo_batch_matrix(st)
    QFStats.bo_rescore_candidates_augmented!(st.res, X_b; ucb_eta = st.res.ucb_eta)
    return X_b
end

const _BO_PLATFORM_SESSIONS = Ref{Dict{String,_BOSessionState}}(Dict{String,_BOSessionState}())
const _BO_SESSION_SEQ = Ref{Int}(0)

_bo_num_or_nothing(v::Real) = isfinite(v) ? Float64(v) : nothing
_bo_num_or_zero(v::Real) = isfinite(v) ? Float64(v) : 0.0

function _bo_constraint_label(con::QFStats.BOLinearConstraint, factors::Vector{QFStats.BOFactorSpec})
    terms = String[]
    for (j, f) in enumerate(factors)
        c = con.coeffs[j]
        abs(c) <= 1e-12 && continue
        if isapprox(c, 1.0; atol = 1e-9)
            push!(terms, isempty(terms) ? String(f.name) : "+ $(f.name)")
        elseif isapprox(c, -1.0; atol = 1e-9)
            push!(terms, "- $(f.name)")
        else
            s = round(c; digits = 4)
            push!(terms, (isempty(terms) || c < 0) ? "$s*$(f.name)" : "+ $s*$(f.name)")
        end
    end
    op = con.sense === :eq ? "=" : (con.sense === :le ? "<=" : ">=")
    return join(terms, " ") * " $op $(round(con.rhs; digits = 4))"
end

function _bo_candidate_row_dict(res::QFStats.BOAnalysisResult, c::Int; reason::String = "")
    cand = res.candidates
    d = length(res.factors)
    M = length(res.responses)
    x_vals = Any[let v = cand.raw_values[j][c]; v isa Real ? _bo_num_or_zero(v) : string(v) end for j in 1:d]
    y_means = Float64[_bo_num_or_zero(cand.pred_mean[k, c]) for k in 1:M]
    y_sds = Float64[_bo_num_or_zero(cand.pred_sd[k, c]) for k in 1:M]
    return Dict{String,Any}(
        "cand_idx" => c,
        "x" => x_vals,
        "pred_means" => y_means,
        "pred_sds" => y_sds,
        "bayes_desirability" => _bo_num_or_zero(cand.bayes_desirability[c]),
        "bayes_desirability_sd" => _bo_num_or_zero(cand.bayes_desirability_sd[c]),
        "expected_improvement" => _bo_num_or_zero(cand.expected_improvement[c]),
        "ucb" => _bo_num_or_zero(cand.ucb[c]),
        "multimodel_var" => _bo_num_or_zero(cand.multimodel_var[c]),
        "maxpro_score" => _bo_num_or_zero(cand.maxpro_score[c]),
        "used" => cand.used[c],
        "conforms" => cand.conforms[c],
        "reason" => reason,
    )
end

function _bo_detect_replicates(res::QFStats.BOAnalysisResult)
    warnings = String[]
    isempty(res.models) && return warnings
    X = res.models[1].X_train
    d, n = size(X)
    for i in 1:n, j in (i + 1):n
        same = true
        for k in 1:d
            if res.factors[k].kind === :continuous || res.factors[k].kind === :mixture
                abs(X[k, i] - X[k, j]) > 1e-3 && (same = false; break)
            else
                X[k, i] != X[k, j] && (same = false; break)
            end
        end
        if same
            di = res.obs_desirability[i]
            dj = res.obs_desirability[j]
            if isfinite(di) && isfinite(dj) && abs(di - dj) > 0.15
                push!(warnings, "Replicate rows $(res.train_rows[i]) and $(res.train_rows[j]) have large desirability spread ($(round(di; digits=3)) vs $(round(dj; digits=3))).")
            end
        end
    end
    return warnings
end

function _bo_candidate_page_and_scatter(st::_BOSessionState; limit::Int = 200)
    res = st.res
    cand = res.candidates
    m = size(cand.X_cand, 2)
    metric = if st.sort_by == "bayes_desirability"
        cand.bayes_desirability
    elseif st.sort_by == "bayes_desirability_sd"
        cand.bayes_desirability_sd
    elseif st.sort_by == "ucb"
        cand.ucb
    elseif st.sort_by == "multimodel_var"
        cand.multimodel_var
    elseif st.sort_by == "maxpro_score"
        cand.maxpro_score
    else
        cand.expected_improvement
    end
    # Filter index list according to include_nonconforming
    eligible = Int[c for c in 1:m if (res.include_nonconforming || cand.conforms[c])]
    perm = sortperm(eligible; by = c -> isfinite(metric[c]) ? metric[c] : -Inf, rev = st.sort_desc)
    top_n = min(length(perm), limit)
    cand_rows = Dict{String,Any}[_bo_candidate_row_dict(res, eligible[perm[i]]) for i in 1:top_n]

    # Downsampled scatter points (always include selected batch + top 100 + uniform subsample up to 900)
    scatter_set = Int[]
    seen = Set{Int}()
    for c in st.selected_indices
        if 1 <= c <= m && !(c in seen)
            push!(scatter_set, c); push!(seen, c)
        end
    end
    for i in 1:min(length(perm), 120)
        c = eligible[perm[i]]
        if !(c in seen)
            push!(scatter_set, c); push!(seen, c)
        end
    end
    if length(eligible) > 0
        stride_s = max(1, div(length(eligible), 700))
        for i in 1:stride_s:length(eligible)
            length(scatter_set) >= 900 && break
            c = eligible[i]
            if !(c in seen)
                push!(scatter_set, c); push!(seen, c)
            end
        end
    end
    scatter_pts = Dict{String,Any}[
        Dict{String,Any}(
            "cand_idx" => c,
            "des" => _bo_num_or_zero(cand.bayes_desirability[c]),
            "sd" => _bo_num_or_zero(cand.bayes_desirability_sd[c]),
            "ei" => _bo_num_or_zero(cand.expected_improvement[c]),
            "ucb" => _bo_num_or_zero(cand.ucb[c]),
            "mvar" => _bo_num_or_zero(cand.multimodel_var[c]),
            "maxpro" => _bo_num_or_zero(cand.maxpro_score[c]),
            "used" => cand.used[c],
            "conforms" => cand.conforms[c],
            "in_batch" => c in st.selected_indices,
        ) for c in scatter_set
    ]
    return cand_rows, scatter_pts
end

function _bo_batch_row_dict(st::_BOSessionState, c::Int, reason::String)
    res = st.res
    c > 0 && return _bo_candidate_row_dict(res, c; reason = reason)
    d = length(res.factors)
    M = length(res.responses)
    rv = get(st.custom_points, c, Any[0.0 for _ in 1:d])
    x_enc = Float64[QFStats._bo_encode_value(res.factors[j], rv[j]) for j in 1:d]
    empty_b = zeros(Float64, d, 0)
    augs0 = [QFStats.bo_augmented_state(res.models[k], empty_b) for k in 1:M]
    pt = QFStats.bo_point_acquisitions(res, augs0, x_enc, empty_b; ucb_eta = res.ucb_eta)
    x_vals = Any[v isa Real ? _bo_num_or_zero(v) : string(v) for v in rv]
    return Dict{String,Any}(
        "cand_idx" => c,
        "x" => x_vals,
        "pred_means" => Float64[_bo_num_or_zero(v) for v in pt.means],
        "pred_sds" => Float64[_bo_num_or_zero(v) for v in pt.sds],
        "bayes_desirability" => _bo_num_or_zero(pt.bayes_des),
        "bayes_desirability_sd" => _bo_num_or_zero(pt.bayes_des_sd),
        "expected_improvement" => _bo_num_or_zero(pt.ei),
        "ucb" => _bo_num_or_zero(pt.ucb),
        "multimodel_var" => _bo_num_or_zero(pt.multimodel_sd),
        "maxpro_score" => _bo_num_or_zero(pt.maxpro),
        "used" => false,
        "conforms" => true,
        "reason" => reason,
    )
end

function _bo_serialize_state(st::_BOSessionState; include_profiler::Bool = true,
                             include_customizer_profiler::Bool = false,
                             profiler_settings::Dict{String,Any} = Dict{String,Any}())
    res = st.res
    cand = res.candidates
    m = size(cand.X_cand, 2)
    cand_rows, scatter_pts = _bo_candidate_page_and_scatter(st)
    batch_rows = Dict{String,Any}[
        _bo_batch_row_dict(st, c, i <= length(st.selected_reasons) ? st.selected_reasons[i] : "Custom Selection")
        for (i, c) in enumerate(st.selected_indices)
    ]

    obs_des = Float64[_bo_num_or_zero(v) for v in res.obs_desirability]
    best_so_far = Float64[]
    run_best = 0.0
    for v in obs_des
        v > run_best && (run_best = v)
        push!(best_so_far, run_best)
    end

    factors_out = [Dict{String,Any}(
        "name" => String(f.name), "kind" => String(f.kind),
        "low" => _bo_num_or_nothing(f.low), "high" => _bo_num_or_nothing(f.high),
        "levels" => f.levels, "mixture_group" => f.mixture_group,
    ) for f in res.factors]

    responses_out = [Dict{String,Any}(
        "name" => String(r.name), "goal" => String(r.goal),
        "lower" => _bo_num_or_zero(r.lower), "middle" => _bo_num_or_zero(r.middle),
        "upper" => _bo_num_or_zero(r.upper), "importance" => _bo_num_or_zero(r.importance),
        "low_d" => _bo_num_or_zero(r.low_d), "mid_d" => _bo_num_or_zero(r.mid_d),
        "high_d" => _bo_num_or_zero(r.high_d),
    ) for r in res.responses]

    models_out = [Dict{String,Any}(
        "response" => String(mod.response),
        "goal" => String(res.responses[i].goal),
        "loo_r2" => _bo_num_or_zero(mod.loo_r2),
        "loo_rmse" => _bo_num_or_zero(mod.loo_rmse),
        "nugget" => _bo_num_or_zero(mod.nugget),
        "sigma2" => _bo_num_or_zero(mod.sigma2),
        "intercept" => _bo_num_or_zero(mod.intercept),
        "theta" => Float64[_bo_num_or_zero(t) for t in mod.theta],
        "main_effects" => Float64[_bo_num_or_zero(v) for v in mod.main_effects],
        "total_sensitivities" => Float64[_bo_num_or_zero(v) for v in mod.total_sensitivities],
        "y_actual" => Float64[_bo_num_or_zero(v) for v in mod.y_train],
        "y_loo" => Float64[_bo_num_or_zero(v) for v in mod.y_loo],
    ) for (i, mod) in enumerate(res.models)]

    out = Dict{String,Any}(
        "bo_id" => st.id,
        "table_name" => st.table_name,
        "phase" => res.phase,
        "batch_size" => st.batch_size,
        "min_r2" => res.min_r2,
        "ucb_eta" => res.ucb_eta,
        "cont_kernel" => QFStats._bo_kernel_display(res.cont_kernel),
        "nom_kernel" => QFStats._bo_kernel_display(res.nom_kernel),
        "ord_kernel" => QFStats._bo_kernel_display(res.ord_kernel),
        "include_nonconforming" => res.include_nonconforming,
        "candidate_source" => res.candidate_source,
        "candidate_path" => st.candidate_path,
        "candidate_size" => st.candidate_size,
        "candidate_total" => m,
        "candidate_conforming" => count(cand.conforms),
        "candidate_used" => count(cand.used),
        "iteration_col" => st.iteration_col === nothing ? "" : String(st.iteration_col),
        "sort_by" => st.sort_by,
        "sort_desc" => st.sort_desc,
        "factors" => factors_out,
        "responses" => responses_out,
        "constraints" => String[_bo_constraint_label(c, res.factors) for c in res.constraints],
        "train_rows" => res.train_rows,
        "train_iterations" => res.train_iterations,
        "obs_desirability" => obs_des,
        "best_so_far" => best_so_far,
        "best_obs_des" => _bo_num_or_zero(res.best_obs_desirability),
        "best_train_row" => res.best_train_row,
        "replicate_warnings" => _bo_detect_replicates(res),
        "models" => models_out,
        "batch" => batch_rows,
        "candidates" => cand_rows,
        "scatter" => scatter_pts,
    )
    if include_profiler
        out["profiler"] = QFStats.bo_profile_evaluate(res, profiler_settings; n_grid = 25)
    end
    if include_customizer_profiler
        X_b = _bo_batch_matrix(st)
        out["customizer_profiler"] = QFStats.bo_customizer_profile_evaluate(res, profiler_settings, X_b;
                                                                            n_grid = 19, ucb_eta = res.ucb_eta)
    end
    return out
end

function _bo_resolve_candidate_file(table::DataTable, raw_path::String)
    p = strip(raw_path)
    isempty(p) && return nothing, ""
    if isfile(p)
        tbl = endswith(lowercase(p), ".qf") ? load_table(p) : read_table(p)
        return tbl, p
    end
    # Try resolving basename alongside the currently opened table or session source
    base_name = basename(replace(p, '\\' => '/'))
    for src in (get(table.metadata, "source_path", nothing), isassigned(SESSION) ? SESSION[].source : nothing)
        if src isa AbstractString && !isempty(src) && isfile(src)
            alt = joinpath(dirname(abspath(src)), base_name)
            if isfile(alt)
                tbl = endswith(lowercase(alt), ".qf") ? load_table(alt) : read_table(alt)
                return tbl, alt
            end
        end
    end
    throw(ArgumentError("Candidate set file not found: '$p'."))
end

function _bo_require_session(request::AbstractDict)
    id = _desktop_string(request, "bo_id")
    st = get(_BO_PLATFORM_SESSIONS[], id, nothing)
    st === nothing && throw(ArgumentError("Bayesian Optimization session '$id' has expired; please re-launch."))
    return st
end

function _bo_launch_from_script(table::DataTable, src::String)
    if !haskey(table.metadata, "source_path") && isassigned(SESSION) && !isempty(SESSION[].source) && isfile(SESSION[].source)
        table.metadata["source_path"] = abspath(SESSION[].source)
    end
    env = QFScript.ScriptEnv()
    env.table = table
    expr = QFScript.parse_script(src)
    call_expr = (expr isa Expr && expr.head === :block && !isempty(expr.args)) ? expr.args[1] : expr
    (call_expr isa Expr && call_expr.head === :call) ||
        throw(ArgumentError("Expected a Bayesian Optimization(...) script expression."))
    spec = QFScript._cmd_bayesian_optimization(env, QFScript._cargs(call_expr))
    opts = get(spec.kwargs, :options, Dict{Symbol,Any}())
    iter_col = !isempty(spec.roles.group) ? spec.roles.group[1] :
               (has_column(table, "Iteration") ? :Iteration : nothing)
    bs = Int(get(opts, :batch_size, 4))
    min_r2 = Float64(get(opts, :min_r2, 0.25))
    cand_size = Int(get(opts, :candidate_size, 3000))
    ck = get(opts, :cont_kernel, :matern52)
    nk = get(opts, :nom_kernel, :equal)
    ok_k = get(opts, :ord_kernel, :equal)
    auto_b = Bool(get(opts, :auto_batch, true))
    inc_nc = Bool(get(opts, :include_nonconforming, false))
    ucb_eta = Float64(get(opts, :ucb_eta, 1.96))
    cand_tbl = get(opts, :candidate_table, nothing)
    cand_src = String(get(opts, :candidate_source, "generated"))
    cand_path = cand_src == "generated" ? "" : cand_src

    res = QFStats.bayesian_optimization_analyze(table, spec.roles.y, spec.roles.x;
        iteration_col = iter_col, cont_kernel = ck, nom_kernel = nk, ord_kernel = ok_k,
        auto_batch = auto_b, batch_size = bs, min_r2 = min_r2, candidate_size = cand_size,
        include_nonconforming = inc_nc, ucb_eta = ucb_eta,
        candidate_table = cand_tbl, candidate_source = isempty(cand_path) ? "generated" : basename(cand_path),
        seed = 42)

    _BO_SESSION_SEQ[] += 1
    bo_id = "bo_$(_BO_SESSION_SEQ[])"
    st = _BOSessionState(bo_id, table.name, res, copy(res.selected_indices), copy(res.selected_reasons),
                         Dict{Int,Vector{Any}}(), -1,
                         iter_col, bs, cand_size, cand_path, "expected_improvement", true)
    !isempty(st.selected_indices) && _bo_sync_augmented_scores!(st)
    _BO_PLATFORM_SESSIONS[][bo_id] = st
    return Dict{String,Any}("dialog" => "bayesopt_platform", "bo" => _bo_serialize_state(st; include_customizer_profiler = true))
end

function _desktop_bo_platform(request::DesktopObject, operation::String)
    if operation == "bo_launch"
        table = require_table(SESSION[])
        ys = Symbol.(_desktop_names(request, "y"))
        xs = Symbol.(_desktop_names(request, "x"))
        iter_str = strip(_desktop_string(request, "iteration"; default = "", empty = true))
        iter_col = isempty(iter_str) ? (has_column(table, "Iteration") ? :Iteration : nothing) : Symbol(iter_str)
        ck = _desktop_string(request, "cont_kernel"; default = "Matern 5/2")
        nk = _desktop_string(request, "nom_kernel"; default = "Equal Correlations")
        ok_k = _desktop_string(request, "ord_kernel"; default = "Equal Correlations")
        auto_b = _desktop_boolean(request, "auto_batch"; default = true)
        bs = _desktop_integer(request, "batch_size"; default = 4, min = 1, max = 50)
        min_r2 = _doe_number(request, "min_r2"; default = 0.25)
        cand_size = _desktop_integer(request, "candidate_size"; default = 3000, min = 50, max = 25000)
        inc_nc = _desktop_boolean(request, "include_nonconforming"; default = false)
        ucb_eta = _doe_number(request, "ucb_eta"; default = 1.96)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        cand_path_raw = strip(_desktop_string(request, "candidate_path"; default = "", empty = true))
        cand_tbl, resolved_path = isempty(cand_path_raw) ? (nothing, "") : _bo_resolve_candidate_file(table, cand_path_raw)
        cand_src = isempty(resolved_path) ? "generated" : basename(resolved_path)

        res = QFStats.bayesian_optimization_analyze(table, ys, xs;
            iteration_col = iter_col, cont_kernel = ck, nom_kernel = nk, ord_kernel = ok_k,
            auto_batch = auto_b, batch_size = bs, min_r2 = min_r2, candidate_size = cand_size,
            include_nonconforming = inc_nc, ucb_eta = ucb_eta,
            candidate_table = cand_tbl, candidate_source = cand_src, seed = seed)

        _BO_SESSION_SEQ[] += 1
        bo_id = "bo_$(_BO_SESSION_SEQ[])"
        st = _BOSessionState(bo_id, table.name, res, copy(res.selected_indices), copy(res.selected_reasons),
                             Dict{Int,Vector{Any}}(), -1,
                             iter_col, bs, cand_size, resolved_path, "expected_improvement", true)
        !isempty(st.selected_indices) && _bo_sync_augmented_scores!(st)
        _BO_PLATFORM_SESSIONS[][bo_id] = st
        return Dict{String,Any}("dialog" => "bayesopt_platform", "bo" => _bo_serialize_state(st; include_customizer_profiler = true))

    elseif operation == "bo_autoselect"
        st = _bo_require_session(request)
        bs = _desktop_integer(request, "batch_size"; default = st.batch_size, min = 1, max = 50)
        min_r2 = _doe_number(request, "min_r2"; default = st.res.min_r2)
        inc_nc = _desktop_boolean(request, "include_nonconforming"; default = st.res.include_nonconforming)
        ucb_eta = _doe_number(request, "ucb_eta"; default = st.res.ucb_eta)
        aug_str = lowercase(strip(_desktop_string(request, "augmentation_method"; default = "auto")))
        aug_sym = occursin("space", aug_str) ? :space_filling :
                  occursin("refine", aug_str) ? :refine_model :
                  occursin("confirm", aug_str) ? :confirm_challenge : :auto
        res = st.res
        # Reset candidate scores to unaugmented training baseline before autoselecting fresh batch
        empty_b = zeros(Float64, length(res.factors), 0)
        QFStats.bo_rescore_candidates_augmented!(res, empty_b; ucb_eta = ucb_eta)
        X_train = res.models[1].X_train
        phase, chosen, reasons = QFStats.bo_autoselect_batch(
            res.models, res.candidates, X_train, res.factors, res.best_obs_desirability, bs;
            min_r2 = min_r2, augmentation_method = aug_sym, include_nonconforming = inc_nc, ucb_eta = ucb_eta)
        st.batch_size = bs
        st.selected_indices = chosen
        st.selected_reasons = reasons
        empty!(st.custom_points)
        st.res = QFStats.BOAnalysisResult(
            res.responses, res.factors, res.constraints, res.train_rows, res.train_iterations,
            res.obs_desirability, res.best_obs_desirability, res.best_train_row, res.models,
            res.candidates, res.candidate_source, chosen, reasons, phase,
            min_r2, ucb_eta, res.cont_kernel, res.nom_kernel, res.ord_kernel, inc_nc, res.seed)
        _bo_sync_augmented_scores!(st)
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false, include_customizer_profiler = true))

    elseif operation == "bo_custom_add"
        st = _bo_require_session(request)
        res = st.res
        ucb_eta = _doe_number(request, "ucb_eta"; default = res.ucb_eta)
        inc_nc = _desktop_boolean(request, "include_nonconforming"; default = res.include_nonconforming)
        if haskey(request, "cand_idx") && request["cand_idx"] !== nothing
            c = _desktop_integer(request, "cand_idx"; min = 1, max = size(res.candidates.X_cand, 2))
            if !(c in st.selected_indices)
                push!(st.selected_indices, c)
                push!(st.selected_reasons, _desktop_string(request, "reason"; default = "Custom Selection"))
            end
        else
            crit = _desktop_string(request, "criterion"; default = "Expected Improvement")
            X_train = res.models[1].X_train
            cand_only = Int[i for i in st.selected_indices if i > 0]
            c = QFStats.bo_select_next_candidate(res.candidates, X_train, res.factors, crit, cand_only;
                                                 include_nonconforming = inc_nc, ucb_eta = ucb_eta)
            c == 0 && throw(ArgumentError("No remaining eligible candidate points available."))
            push!(st.selected_indices, c)
            push!(st.selected_reasons, "Custom: $crit")
        end
        _bo_sync_augmented_scores!(st)
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false, include_customizer_profiler = true))

    elseif operation == "bo_add_profiler_point"
        st = _bo_require_session(request)
        res = st.res
        raw_s = get(request, "settings", Dict{String,Any}())
        raw_s isa AbstractDict || throw(ArgumentError("'settings' must be a dictionary of factor values."))
        rv = Vector{Any}(undef, length(res.factors))
        for (j, f) in enumerate(res.factors)
            v = get(raw_s, String(f.name), nothing)
            v === nothing && throw(ArgumentError("Missing setting for factor '$(f.name)'."))
            rv[j] = (f.kind === :continuous || f.kind === :mixture) ? Float64(v) : string(v)
        end
        cid = st.next_custom_id
        st.next_custom_id -= 1
        st.custom_points[cid] = rv
        push!(st.selected_indices, cid)
        push!(st.selected_reasons, _desktop_string(request, "reason"; default = "Profiler Custom Point"))
        _bo_sync_augmented_scores!(st)
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false, include_customizer_profiler = true))

    elseif operation == "bo_batch_remove"
        st = _bo_require_session(request)
        pos = _desktop_integer(request, "index"; min = 1, max = max(1, length(st.selected_indices)))
        if 1 <= pos <= length(st.selected_indices)
            cid = st.selected_indices[pos]
            deleteat!(st.selected_indices, pos)
            pos <= length(st.selected_reasons) && deleteat!(st.selected_reasons, pos)
            cid < 0 && delete!(st.custom_points, cid)
        end
        _bo_sync_augmented_scores!(st)
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false, include_customizer_profiler = true))

    elseif operation == "bo_batch_clear"
        st = _bo_require_session(request)
        empty!(st.selected_indices)
        empty!(st.selected_reasons)
        empty!(st.custom_points)
        _bo_sync_augmented_scores!(st)
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false, include_customizer_profiler = true))

    elseif operation == "bo_sort_candidates"
        st = _bo_require_session(request)
        st.sort_by = _desktop_string(request, "sort_by"; default = st.sort_by)
        st.sort_desc = _desktop_boolean(request, "descending"; default = true)
        if haskey(request, "ucb_eta") && request["ucb_eta"] !== nothing
            eta = _doe_number(request, "ucb_eta"; default = st.res.ucb_eta)
            cand = st.res.candidates
            cand.ucb .= cand.bayes_desirability .+ eta .* cand.bayes_desirability_sd
            r = st.res
            st.res = QFStats.BOAnalysisResult(
                r.responses, r.factors, r.constraints, r.train_rows, r.train_iterations,
                r.obs_desirability, r.best_obs_desirability, r.best_train_row, r.models,
                cand, r.candidate_source, st.selected_indices, st.selected_reasons, r.phase,
                r.min_r2, eta, r.cont_kernel, r.nom_kernel, r.ord_kernel, r.include_nonconforming, r.seed)
        end
        return Dict{String,Any}("bo" => _bo_serialize_state(st; include_profiler = false))

    elseif operation == "bo_load_candidates"
        st = _bo_require_session(request)
        table = require_table(SESSION[])
        raw_path = strip(_desktop_string(request, "candidate_path"; default = "", empty = true))
        cand_size = _desktop_integer(request, "candidate_size"; default = st.candidate_size, min = 50, max = 25000)
        seed = _desktop_integer(request, "seed"; default = st.res.seed + 17, min = 0, max = 1_000_000)
        auto_b = _desktop_boolean(request, "auto_batch"; default = true)
        cand_tbl, resolved_path = isempty(raw_path) ? (nothing, "") : _bo_resolve_candidate_file(table, raw_path)
        cand_src = isempty(resolved_path) ? "generated" : basename(resolved_path)

        ys = Symbol[r.name for r in st.res.responses]
        xs = Symbol[f.name for f in st.res.factors]
        res = QFStats.bayesian_optimization_analyze(table, ys, xs;
            iteration_col = st.iteration_col,
            cont_kernel = st.res.cont_kernel, nom_kernel = st.res.nom_kernel, ord_kernel = st.res.ord_kernel,
            auto_batch = auto_b, batch_size = st.batch_size, min_r2 = st.res.min_r2,
            candidate_size = cand_size, include_nonconforming = st.res.include_nonconforming,
            ucb_eta = st.res.ucb_eta, candidate_table = cand_tbl, candidate_source = cand_src, seed = seed)
        st.res = res
        st.candidate_size = cand_size
        st.candidate_path = resolved_path
        st.selected_indices = copy(res.selected_indices)
        st.selected_reasons = copy(res.selected_reasons)
        return Dict{String,Any}("bo" => _bo_serialize_state(st))

    elseif operation == "bo_generate_constrained"
        # Hit-and-Run Linearly & Cardinality Constrained Uniform Candidate Set Generator
        n_pts = _desktop_integer(request, "n_points"; default = 2000, min = 10, max = 50000)
        warmup = _desktop_integer(request, "warmup"; default = 40, min = 1, max = 1000)
        stride = _desktop_integer(request, "stride"; default = 20, min = 1, max = 500)
        seed = _desktop_integer(request, "seed"; default = 42, min = 0, max = 1_000_000)
        var_names = _desktop_names(request, "names")
        L = Float64[Float64(v) for v in request["L"]]
        U = Float64[Float64(v) for v in request["U"]]
        d = length(var_names)
        length(L) == d && length(U) == d || throw(ArgumentError("names, L, and U must have the same length."))

        raw_A = get(request, "A", Any[])
        raw_b = get(request, "b", Any[])
        neq = _desktop_integer(request, "neq"; default = 0, min = 0, max = 200)
        nle = _desktop_integer(request, "nle"; default = 0, min = 0, max = 200)
        nge = _desktop_integer(request, "nge"; default = 0, min = 0, max = 200)
        m_con = neq + nle + nge
        A = zeros(Float64, m_con, d)
        for r in 1:m_con, c in 1:d
            A[r, c] = Float64(raw_A[r][c])
        end
        b = Float64[Float64(raw_b[r]) for r in 1:m_con]
        G = Int[Int(v) for v in get(request, "groups", Int[])]
        LC = Int[Int(v) for v in get(request, "lower_card", Int[])]
        UC = Int[Int(v) for v in get(request, "upper_card", Int[])]

        pts = QFStats.random_linearly_constrained_uniform(n_pts, A, b, L, U, neq, nle, nge;
            warmup = warmup, stride = stride, groups = G, lower_card = LC, upper_card = UC, seed = seed)
        cols = Column[Column(var_names[j], Float64[pts[r, j] for r in 1:n_pts]) for j in 1:d]
        # Optional categorical columns (uniformly balanced across rows)
        raw_cats = get(request, "categoricals", Any[])
        rng = QFStats.Random.MersenneTwister(seed + 99)
        for cat in raw_cats
            cname = String(cat["name"])
            lv = String[String(v) for v in cat["levels"]]
            isempty(lv) && continue
            perm = QFStats.Random.randperm(rng, n_pts)
            vals = String[lv[mod1(perm[r], length(lv))] for r in 1:n_pts]
            pushfirst!(cols, Column(cname, vals; data_type = :Character, modeling_type = :Nominal))
        end
        cand_dt = DataTable("Constrained Candidate Set"; columns = cols)
        attach_id = strip(_desktop_string(request, "attach_bo_id"; default = "", empty = true))
        if !isempty(attach_id) && haskey(_BO_PLATFORM_SESSIONS[], attach_id)
            st = _BO_PLATFORM_SESSIONS[][attach_id]
            table = require_table(SESSION[])
            ys = Symbol[r.name for r in st.res.responses]
            xs = Symbol[f.name for f in st.res.factors]
            res = QFStats.bayesian_optimization_analyze(table, ys, xs;
                iteration_col = st.iteration_col,
                cont_kernel = st.res.cont_kernel, nom_kernel = st.res.nom_kernel, ord_kernel = st.res.ord_kernel,
                auto_batch = true, batch_size = st.batch_size, min_r2 = st.res.min_r2,
                candidate_size = n_pts, include_nonconforming = st.res.include_nonconforming,
                ucb_eta = st.res.ucb_eta, candidate_table = cand_dt,
                candidate_source = "Constrained Candidate Set ($n_pts pts)", seed = seed)
            st.res = res
            st.candidate_size = n_pts
            st.candidate_path = ""
            st.selected_indices = copy(res.selected_indices)
            st.selected_reasons = copy(res.selected_reasons)
            return Dict{String,Any}("bo" => _bo_serialize_state(st), "generated_rows" => n_pts)
        else
            SESSION[] = Session(cand_dt, cand_dt.name, copy(SESSION[].script))
            _DESKTOP_OFFSET[] = 0
            return Dict{String,Any}("created_table" => true, "generated_rows" => n_pts)
        end

    elseif operation == "bo_profile_update"
        st = _bo_require_session(request)
        res = st.res
        settings = Dict{String,Any}()
        raw_s = get(request, "settings", Dict{String,Any}())
        if raw_s isa AbstractDict
            for (k, v) in raw_s
                settings[String(k)] = v
            end
        end
        if _desktop_boolean(request, "maximize"; default = false)
            # Jump profiler to the highest predicted Bayesian Desirability candidate point
            cand = res.candidates
            m = size(cand.X_cand, 2)
            best_c = 1
            best_v = -Inf
            for c in 1:m
                (!res.include_nonconforming && !cand.conforms[c]) && continue
                v = cand.bayes_desirability[c]
                if isfinite(v) && v > best_v
                    best_v = v
                    best_c = c
                end
            end
            for (j, f) in enumerate(res.factors)
                settings[String(f.name)] = cand.raw_values[j][best_c]
            end
        end
        prof = QFStats.bo_profile_evaluate(res, settings; n_grid = 25)
        return Dict{String,Any}("bo_id" => st.id, "profiler" => prof)

    elseif operation == "bo_customizer_profile"
        st = _bo_require_session(request)
        res = st.res
        ucb_eta = _doe_number(request, "ucb_eta"; default = res.ucb_eta)
        settings = Dict{String,Any}()
        raw_s = get(request, "settings", Dict{String,Any}())
        if raw_s isa AbstractDict
            for (k, v) in raw_s
                settings[String(k)] = v
            end
        end
        if _desktop_boolean(request, "restore_best"; default = false)
            bpos = findfirst(==(res.best_train_row), res.train_rows)
            bidx = bpos === nothing ? 1 : bpos
            for (j, f) in enumerate(res.factors)
                settings[String(f.name)] = QFStats._bo_decode_value(f, res.models[1].X_train[j, bidx])
            end
        elseif haskey(request, "maximize_criterion") && request["maximize_criterion"] !== nothing
            crit = strip(String(request["maximize_criterion"]))
            if !isempty(crit)
                cand_only = Int[i for i in st.selected_indices if i > 0]
                c = QFStats.bo_select_next_candidate(res.candidates, res.models[1].X_train, res.factors, crit, cand_only;
                                                     include_nonconforming = res.include_nonconforming, ucb_eta = ucb_eta)
                if c > 0
                    for (j, f) in enumerate(res.factors)
                        settings[String(f.name)] = res.candidates.raw_values[j][c]
                    end
                end
            end
        end
        X_b = _bo_batch_matrix(st)
        cprof = QFStats.bo_customizer_profile_evaluate(res, settings, X_b; n_grid = 19, ucb_eta = ucb_eta)
        return Dict{String,Any}("bo_id" => st.id, "customizer_profiler" => cprof)

    elseif operation == "bo_save_formulas"
        st = _bo_require_session(request)
        table = require_table(SESSION[])
        resp_s = strip(_desktop_string(request, "response"; default = "", empty = true))
        resp_sym = isempty(resp_s) ? nothing : Symbol(resp_s)
        inc_var = _desktop_boolean(request, "include_variance"; default = false)
        saved = QFStats.bo_save_gp_formulas!(table, st.res; response = resp_sym, include_variance = inc_var)
        _DESKTOP_DATA_VERSION[] += 1
        return Dict{String,Any}("saved_columns" => saved, "count" => length(saved))

    elseif operation == "bo_export_candidates"
        st = _bo_require_session(request)
        cand_dt = QFStats.bo_export_candidates(st.res, st.selected_indices)
        SESSION[] = Session(cand_dt, cand_dt.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("created_table" => true, "rows" => n_rows(cand_dt))

    elseif operation == "bo_export_batch"
        st = _bo_require_session(request)
        table = require_table(SESSION[])
        loc = lowercase(strip(_desktop_string(request, "location"; default = "append")))
        loc_sym = loc == "new_table" ? :new_table : :append
        randomize = _desktop_boolean(request, "randomize"; default = true)
        inc_idx = _desktop_boolean(request, "include_candidate_index"; default = false)
        include_reason = _desktop_boolean(request, "include_reason"; default = true)
        inc_pm = _desktop_boolean(request, "include_pred_responses"; default = false)
        inc_ps = _desktop_boolean(request, "include_pred_sd"; default = false)
        save_des = _desktop_boolean(request, "save_desirability"; default = true)
        save_sc = _desktop_boolean(request, "save_startup_script"; default = true)
        iter_col = st.iteration_col === nothing ? :Iteration : st.iteration_col
        out_dt = QFStats.bo_export_batch!(table, st.res, st.selected_indices, st.selected_reasons;
            custom_points = st.custom_points,
            location = loc_sym, randomize = randomize,
            include_candidate_index = inc_idx, include_reason = include_reason,
            include_pred_responses = inc_pm, include_pred_sd = inc_ps,
            save_desirability = save_des, save_startup_script = save_sc,
            iteration_col = iter_col, batch_size = st.batch_size,
            candidate_size = st.candidate_size, candidate_path = st.candidate_path,
            seed = st.res.seed)
        if loc_sym === :new_table
            SESSION[] = Session(out_dt, out_dt.name, copy(SESSION[].script))
            _DESKTOP_OFFSET[] = 0
        else
            refresh_formulas!(table)
            _DESKTOP_DATA_VERSION[] += 1
        end
        return Dict{String,Any}(
            "exported" => true,
            "location" => String(loc_sym),
            "added_rows" => length(st.selected_indices),
            "total_rows" => n_rows(out_dt),
        )

    elseif operation == "bo_save_script"
        st = _bo_require_session(request)
        table = require_table(SESSION[])
        iter_col = st.iteration_col === nothing ? :Iteration : st.iteration_col
        sc_src = QFStats.bo_startup_script(st.res; iteration_col = iter_col,
            batch_size = st.batch_size, candidate_size = st.candidate_size,
            candidate_path = st.candidate_path)
        sc_name = "Bayes Opt Start Up Script for Next Batch"
        idx = findfirst(s -> s.name == sc_name, table.table_scripts)
        if idx === nothing
            push!(table.table_scripts, TableScript(sc_name, sc_src))
        else
            table.table_scripts[idx] = TableScript(sc_name, sc_src)
        end
        return Dict{String,Any}("saved" => true, "script_name" => sc_name)
    end
    throw(ArgumentError("Unknown Bayesian Optimization platform operation '$operation'."))
end
