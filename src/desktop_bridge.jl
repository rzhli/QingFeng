# jlrs passes native Julia records and arrays between Rust and the session.
# Ordinary requests never execute Julia source. Only run_julia_script runs
# explicitly submitted Julia code; run_script uses the QFScript interpreter.

const _DESKTOP_LOCK = ReentrantLock()
const _DESKTOP_OFFSET = Ref(0)
const _DESKTOP_LIMIT = Ref(100)
const _DESKTOP_PLOT_REPORT = Ref{Union{Nothing,AnalysisReport}}(nothing)
const _DESKTOP_PLOT_PATHS = Ref(String[])
const _DESKTOP_PLOT_ERROR = Ref("")
const _DESKTOP_TABLE_IDENTITY = Ref{Union{Nothing,DataTable}}(nothing)
const _DESKTOP_TABLE_GENERATION = Ref(0)
const _DESKTOP_DATA_VERSION = Ref(0)
const _DESKTOP_CONTROL_PREVIEW = Ref{Union{Nothing,NamedTuple}}(nothing)
const _DESKTOP_CONTROL_SEQUENCE = Ref(0)
const _DESKTOP_SCRIPT_CACHE = Dict{UInt64,Tuple{AnalysisReport,String}}()
const _DESKTOP_ROLES = ("y", "x", "by", "weight", "freq", "group")
const _DESKTOP_OPERATIONS = Set((
    "table_options", "row_menu", "column_menu",
    "formula_source", "formula_preview", "formula_apply",
    "init", "refresh", "page", "open", "save", "export", "revert", "sample", "new", "close", "set_cell",
    "recent_remove",
    "launch", "control_chart_preview", "oc_curve", "sample_size_explorer", "compare_designs",
    "find_cell", "replace_cells", "paste_cells", "rename_table", "save_report_script",
    "import_multiple_scan", "import_multiple_run", "publish_to_file", "custom_design_covariates",
    "query_history", "scripting_index", "debug_script_step", "combine_windows", "move_to_project", "sample_folder_info",
    "row_state", "rows_action", "rename_column", "sort_rows",
    "table_op_inspect", "table_op_run",
    "classical_doe_choices", "classical_doe_preview", "classical_doe_table",
    "bayesopt_sim_example", "bayesopt_sim_run", "bayesopt_sim_reset", "bayesopt_sim_multirun", "bayesopt_sim_compare",
    "bo_launch", "bo_autoselect", "bo_custom_add", "bo_add_profiler_point", "bo_batch_remove", "bo_batch_clear",
    "bo_sort_candidates", "bo_load_candidates", "bo_generate_constrained",
    "bo_profile_update", "bo_customizer_profile", "bo_save_formulas",
    "bo_export_candidates", "bo_export_batch", "bo_save_script",
    "doc_journal", "doc_notebook", "doc_workflow", "doc_project", "doc_app", "doc_addin",
    "db_conn_tables", "db_conn_open", "db_conn_save",
    "delete_columns", "cycle_modeling_type", "run_table_script", "run_script",
    "column_stats", "table_summary", "select_summary_bar", "color_cells", "row_statistics_preview", "row_statistics_apply",
    "column_width_values", "new_column", "add_rows", "database_tables", "database_open",
    "run_julia_script", "ensure_columns", "ensure_rows", "select_row_range", "delete_rows",
    "row_filter_preview", "row_filter_apply", "table_filter", "table_filter_save", "row_editor", "data_filter",
    "evaluate_design_source", "evaluate_design_run",
    "fit_model_source", "fit_model_run", "fit_model_save", "fit_model_delete",
    "fit_model_profile", "fit_model_optimize", "fit_model_compare_opt",
    "fit_model_validation", "fit_model_stepwise_to_sls",
    "fit_model_save_column", "fit_model_edit_effects", "render_report_plots",
    "excel_import_source", "excel_import_preview", "excel_import_run",
    "custom_design_spec", "custom_design_preview", "custom_design_explore", "custom_design_evaluate", "custom_design_table", "custom_design_restore",
    "easy_doe_spec", "easy_doe_preview", "easy_doe_data", "easy_doe_set_cell", "easy_doe_set_design_cell",
    "easy_doe_analyze", "easy_doe_predict", "easy_doe_export", "easy_doe_simulate", "easy_doe_random_coefficients",
    "easy_doe_load_responses", "easy_doe_definition_save", "easy_doe_definition_load", "easy_doe_load_design",
    "augment_design_open", "augment_design_preview", "augment_design_table",
    "dsd_spec", "dsd_preview", "dsd_table", "dsd_fit_source", "dsd_fit",
))

function _desktop_string(request::AbstractDict, key::String; default = nothing,
                         empty::Bool = false)
    value = get(request, key, default)
    value isa AbstractString || throw(ArgumentError("'$key' must be a string."))
    !empty && isempty(strip(value)) && throw(ArgumentError("'$key' cannot be empty."))
    return String(value)
end

function _desktop_integer(request::AbstractDict, key::String; default = nothing,
                          min::Int = 0, max::Int = Int(typemax(Int32)))
    value = get(request, key, default)
    value isa Integer && !(value isa Bool) ||
        throw(ArgumentError("'$key' must be an integer."))
    min <= value <= max || throw(ArgumentError("'$key' must be between $min and $max."))
    return Int(value)
end

function _desktop_boolean(request::AbstractDict, key::String; default = nothing)
    value = get(request, key, default)
    value isa Bool || throw(ArgumentError("'$key' must be a boolean."))
    return value
end

function _desktop_names(request::AbstractDict, key::String; default = nothing)
    value = get(request, key, default)
    value isa AbstractVector ||
        throw(ArgumentError("'$key' must be an array of column names."))
    all(v -> v isa AbstractString && !isempty(v), value) ||
        throw(ArgumentError("'$key' must contain nonempty strings only."))
    names = String.(value)
    length(unique(names)) == length(names) ||
        throw(ArgumentError("'$key' contains duplicate column names."))
    return names
end

function _desktop_checked(value)
    value isa AbstractString && startswith(value, "Error") && throw(ArgumentError(String(value)))
    return value
end

function _desktop_clear_report!()
    _DESKTOP_CONTROL_PREVIEW[] = nothing
    LAST_REPORT[] = nothing
    _DESKTOP_PLOT_REPORT[] = nothing
    _DESKTOP_PLOT_PATHS[] = String[]
    _DESKTOP_PLOT_ERROR[] = ""
    return nothing
end

# Clear before potentially mutating operations: an interpreter or formula may
# have changed some cells before reporting an error, invalidating old results.
function _desktop_mutate(f::Function; bump_data_version::Bool = true)
    _desktop_clear_report!()
    bump_data_version && (_DESKTOP_DATA_VERSION[] += 1)
    return f()
end

function _desktop_plot_paths()
    report = LAST_REPORT[]
    if report === nothing
        _DESKTOP_PLOT_REPORT[] = nothing
        _DESKTOP_PLOT_PATHS[] = String[]
        _DESKTOP_PLOT_ERROR[] = ""
    elseif report !== _DESKTOP_PLOT_REPORT[]
        _DESKTOP_PLOT_REPORT[] = report
        _DESKTOP_PLOT_PATHS[] = String[]
        _DESKTOP_PLOT_ERROR[] = ""
        try
            _DESKTOP_PLOT_PATHS[] = String.(_desktop_checked(qf_report_plots_initial()))
        catch err
            # Numerical reports remain usable if an individual renderer fails.
            _DESKTOP_PLOT_ERROR[] = Base.invokelatest(sprint, showerror, err)
        end
    end
    return copy(_DESKTOP_PLOT_PATHS[])
end

function _op_render_report_plots(request::DesktopObject, ::String)
    _desktop_sync_control_display!(request)
    raw = get(request, "indices", Any[])
    raw isa AbstractVector || throw(ArgumentError("indices must be an array."))
    # Rust sends 0-based plot indices; convert to 1-based Julia indices.
    idxs = Int[Int(i) + 1 for i in raw if i isa Real && i >= 0]
    rendered = _desktop_checked(qf_render_plot_indices(idxs))
    paths = _DESKTOP_PLOT_PATHS[]
    for (idx, url) in rendered
        if 1 <= idx <= length(paths)
            paths[idx] = url
        end
    end
    return Dict{String,Any}("plot_paths" => copy(paths))
end

function _desktop_snapshot()
    # Detect identity changes even when a script replaced the session table.
    # Ordinary edits preserve the identity and the native file association.
    if SESSION[].table !== _DESKTOP_TABLE_IDENTITY[]
        _DESKTOP_TABLE_IDENTITY[] = SESSION[].table
        _DESKTOP_TABLE_GENERATION[] += 1
        _DESKTOP_DATA_FILTER_SESSION[] = nothing
    end
    page = qf_table_page(_DESKTOP_OFFSET[], _DESKTOP_LIMIT[])
    _DESKTOP_OFFSET[] = page["offset"]
    plots = _desktop_plot_paths()
    return Dict{String,Any}(
        "title" => qf_table_title(),
        "loaded" => SESSION[].table !== nothing,
        "table_generation" => _DESKTOP_TABLE_GENERATION[],
        "columns" => qf_columns(),
        "page" => page,
        "rows_panel" => qf_rows_panel(),
        "table_scripts" => qf_table_scripts(),
        "script_groups" => SESSION[].table === nothing ? Any[] : get(SESSION[].table.metadata, "desktop_script_groups", Any[]),
        "table_variables" => qf_table_variables(),
        "filter_views" => SESSION[].table === nothing ? Any[] : get(SESSION[].table.metadata, "desktop_filter_views", Any[]),
        "data_filter" => _desktop_data_filter_snapshot(),
        "data_filter_open" => _desktop_data_filter_take_open(),
        "table_options" => _desktop_table_options(),
        "column_options" => _desktop_column_menu_snapshot(),
        "import_warnings" => SESSION[].table === nothing ? String[] : get(SESSION[].table.metadata, "import_warnings", String[]),
        "platforms" => qf_platforms(),
        "recent_files" => qf_recent_files(),
        "samples" => qf_samples(),
        "report" => qf_report(),
        "report_text" => LAST_REPORT[] === nothing ? "" : render_text(LAST_REPORT[]),
        "plot_paths" => plots,
        "plot_error" => _DESKTOP_PLOT_ERROR[],
        "script" => qf_script(),
    )
end

function _desktop_sqlite_path(request::AbstractDict)
    path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
    # SQLite.DB creates a database for a missing path. Import must never do so.
    isfile(path) || throw(ArgumentError("SQLite database file not found: $path"))
    return path
end

function _desktop_new_table(request::AbstractDict)
    title = _desktop_string(request, "title"; default = "Untitled")
    name = _desktop_string(request, "column"; default = "Column 1")
    table = DataTable(title; columns = [Column(name, Union{Missing,Float64}[];
        data_type = :Numeric, modeling_type = :Continuous)])
    SESSION[] = Session(table, title, String[])
    _desktop_clear_report!()
    _DESKTOP_OFFSET[] = 0
    return "New table: 0 rows x 1 column."
end

struct _DesktopJuliaScriptError <: Exception
    message::String
    output::String
end

Base.showerror(io::IO, err::_DesktopJuliaScriptError) = print(io, err.message)

function _desktop_run_julia_script(source::String)
    # Only the explicit run_julia_script operation reaches this function.
    # Each run owns its module; source is passed as data, never interpolated
    # into a wrapper expression. DataTable results are displayed, not adopted.
    script_module = Module(gensym(:QFUserScript))
    result_text = ""
    failure = nothing
    output = mktemp() do _, io
        redirect_stdout(io) do
            redirect_stderr(io) do
                try
                    value = Base.include_string(script_module, source, "QingFeng Julia Script")
                    value === nothing || (result_text = Base.invokelatest(sprint, show, MIME"text/plain"(), value; context = :limit => true))
                catch err
                    failure = sprint(showerror, err)
                end
            end
        end
        flush(io)
        seekstart(io)
        read(io, String)
    end
    failure === nothing || throw(_DesktopJuliaScriptError(failure, output))
    return Dict{String,Any}("output" => output, "result" => result_text)
end

function _desktop_opt_float(raw::AbstractDict, key::String)
    haskey(raw, key) || return nothing
    v = raw[key]
    v === nothing && return nothing
    if v isa AbstractString
        s = strip(v)
        isempty(s) && return nothing
        parsed = tryparse(Float64, s)
        parsed === nothing && throw(ArgumentError("'$key' must be a finite number."))
        v = parsed
    end
    v isa Real && !(v isa Bool) && isfinite(v) ||
        throw(ArgumentError("'$key' must be a finite number."))
    return Float64(v)
end

function _desktop_launch_options(platform::Symbol, table::DataTable, raw)
    options = platform_defaults(platform)
    level = nothing
    if platform === :BayesianOptimization
        want_turing = raw === nothing || !(raw isa AbstractDict) ||
            lowercase(strip(String(get(raw, "inference", "turing_map")))) in ("turing_map", "turing_nuts")
        want_turing && _optional_module(:Turing)
    end
    raw === nothing && return options, level
    raw isa AbstractDict || throw(ArgumentError("'options' must be an object."))
    isempty(raw) && return options, level
    if platform === :ControlChart
        for (key, sym) in (("auto_capability", :auto_capability), ("show_spec_limits", :show_spec_limits),
                           ("normal_quantile_plot", :normal_quantile_plot))
            haskey(raw, key) && (options[sym] = _desktop_boolean(raw, key))
        end
        limits = Dict{Symbol,Any}()
        for key in ("lsl", "usl", "target")
            value = _desktop_opt_float(raw, key)
            value === nothing || (limits[Symbol(key)] = value)
        end
        isempty(limits) || (options[:capability] = limits)
        if haskey(raw, "chart")
            c = lowercase(strip(String(raw["chart"])))
            if !isempty(c) && c != "auto"
                sym = Symbol(c)
                haskey(QFPlatforms._CC_CHARTS, sym) ||
                    throw(ArgumentError("Unknown control chart kind '$c'."))
                options[:chart] = sym
            end
        end
        k = _desktop_opt_float(raw, "k")
        k !== nothing && (k > 0 || throw(ArgumentError("K Sigma must be positive.")); options[:k] = k)
        if haskey(raw, "sample_size") && raw["sample_size"] !== nothing
            ss = raw["sample_size"]
            if ss isa AbstractString
                s = strip(ss)
                if !isempty(s)
                    if has_column(table, s)
                        options[:sample_size] = Symbol(s)
                    else
                        n = tryparse(Int, s)
                        (n !== nothing && n >= 1) ||
                            throw(ArgumentError("Sample size must be a positive integer or an existing column name."))
                        options[:sample_size] = n
                    end
                end
            elseif ss isa Real && !(ss isa Bool) && isfinite(ss) && ss >= 1 && isinteger(ss)
                options[:sample_size] = Int(ss)
            else
                throw(ArgumentError("Sample size must be a positive integer or a column name."))
            end
        end
        if haskey(raw, "phase") && raw["phase"] !== nothing
            ph = strip(String(raw["phase"]))
            if !isempty(ph)
                has_column(table, ph) || throw(ArgumentError("No Phase column named '$ph'."))
                options[:phase] = Symbol(ph)
            end
        end
        σ = _desktop_opt_float(raw, "sigma")
        σ !== nothing && (σ > 0 || throw(ArgumentError("Sigma must be positive.")); options[:sigma] = σ)
        for (key, sym, lo) in (("range_span", :range_span, 2), ("span", :span, 1))
            v = _desktop_opt_float(raw, key)
            if v !== nothing
                (isinteger(v) && Int(v) >= lo) || throw(ArgumentError("'$key' must be an integer >= $lo."))
                options[sym] = Int(v)
            end
        end
        w = _desktop_opt_float(raw, "weight")
        w !== nothing && (0 < w <= 1 || throw(ArgumentError("EWMA weight must lie in (0, 1].")); options[:weight] = w)
        h = _desktop_opt_float(raw, "h")
        h !== nothing && (h > 0 || throw(ArgumentError("CUSUM H must be positive.")); options[:h] = h)
        sh = _desktop_opt_float(raw, "shift")
        sh !== nothing && (sh > 0 || throw(ArgumentError("CUSUM Shift must be positive.")); options[:shift] = sh)
        hs = _desktop_opt_float(raw, "head_start")
        hs !== nothing && (hs >= 0 || throw(ArgumentError("CUSUM Head Start must be non-negative.")); options[:head_start] = hs)
        if haskey(raw, "on") && raw["on"] !== nothing
            on = lowercase(strip(String(raw["on"])))
            on in ("means", "std_devs") || throw(ArgumentError("Presummarize 'on' must be 'means' or 'std_devs'."))
            options[:on] = Symbol(on)
        end
        for (key, sym) in (("median_moving_range", :median_moving_range),
                           ("levey_jennings_sigma", :levey_jennings_sigma),
                           ("two_sided", :two_sided), ("data_units", :data_units),
                           ("tests", :tests), ("oc_curve", :oc_curve))
            if haskey(raw, key) && raw[key] !== nothing
                options[sym] = _desktop_boolean(raw, key)
            end
        end
    elseif platform === :ProcessCapability
        for (key, sym) in (("lsl", :lsl), ("target", :target), ("usl", :usl))
            v = _desktop_opt_float(raw, key)
            v === nothing || (options[sym] = v)
        end
        σ = _desktop_opt_float(raw, "sigma")
        σ !== nothing && (σ > 0 || throw(ArgumentError("Sigma must be positive.")); options[:sigma] = σ)
        α = _desktop_opt_float(raw, "alpha")
        α !== nothing && (0 < α < 1 || throw(ArgumentError("Alpha must lie between 0 and 1.")); level = 1.0 - α)
    elseif platform === :Degradation
        options[:application] = Symbol(get(raw, "application", "repeated_measures"))
        options[:interval] = Symbol(get(raw, "interval", "none"))
        options[:display_model] = Symbol(get(raw, "display_model", "auto"))
        options[:pooled] = _desktop_boolean(raw, "pooled"; default = false)
        for key in ("upper_spec", "lower_spec", "stability_alpha", "confidence", "alpha")
            value = _desktop_opt_float(raw, key)
            isnothing(value) || (options[Symbol(key)] = value)
        end
    elseif platform === :FitCurve
        options[:reference] = strip(String(get(raw, "reference", "")))
        for key in ("alpha", "lower_ratio", "upper_ratio", "samples", "seed")
            value = _desktop_opt_float(raw, key)
            isnothing(value) || (options[Symbol(key)] = value)
        end
        if haskey(raw, "mode")
            options[:times] = parse.(Float64, split(replace(String(get(raw, "times", "")), ',' => ' ')))
            options[:mode] = Symbol(raw["mode"])
        end
    elseif platform === :MatchedPairs
        α = _desktop_opt_float(raw, "alpha")
        α !== nothing && (0 < α < 1 || throw(ArgumentError("Alpha must lie between 0 and 1.")); level = 1.0 - α)
    elseif platform === :GraphBuilder
        if haskey(raw, "element") && raw["element"] !== nothing
            el = lowercase(strip(String(raw["element"])))
            isempty(el) || el == "auto" || (options[:element] = Symbol(el))
        end
        if haskey(raw, "title") && raw["title"] !== nothing
            options[:title] = String(raw["title"])
        end
        if haskey(raw, "show_legend") && raw["show_legend"] !== nothing
            options[:show_legend] = _desktop_boolean(raw, "show_legend")
        end
    elseif platform === :ScatterplotMatrix
        if haskey(raw, "density_ellipses") && raw["density_ellipses"] !== nothing
            options[:density_ellipses] = _desktop_boolean(raw, "density_ellipses")
        end
    elseif platform in (:ParallelPlot, :CellPlot)
        if haskey(raw, "scale") && raw["scale"] !== nothing
            sc = lowercase(strip(String(raw["scale"])))
            sc in ("standardized", "raw") || throw(ArgumentError("Scale must be 'standardized' or 'raw'."))
            options[:scale] = Symbol(sc)
        end
    elseif platform === :Tabulate
        if haskey(raw, "stat") && raw["stat"] !== nothing
            st = lowercase(strip(String(raw["stat"])))
            isempty(st) || (options[:stat] = Symbol(st))
        end
    elseif platform in (:TimeSeries, :TimeSeriesForecast)
        h = _desktop_opt_float(raw, "horizon")
        if h !== nothing
            (isinteger(h) && 1 <= Int(h) <= 200) || throw(ArgumentError("Forecast horizon must be an integer between 1 and 200."))
            options[:horizon] = Int(h)
        end
    elseif platform === :ExploreOutliers
        tq = _desktop_opt_float(raw, "tail_quantile")
        tq !== nothing && (0 < tq < 0.5 || throw(ArgumentError("Tail quantile must lie in (0, 0.5).")); options[:tail_quantile] = tq)
        qm = _desktop_opt_float(raw, "q")
        qm !== nothing && (qm > 0 || throw(ArgumentError("Q multiplier must be positive.")); options[:q] = qm)
    elseif platform in (:NormalMixtures, :ClusterVariables, :LatentClassAnalysis)
        nc = _desktop_opt_float(raw, "nclusters")
        if nc !== nothing
            (isinteger(nc) && 1 <= Int(nc) <= 20) || throw(ArgumentError("Number of clusters must be an integer between 1 and 20."))
            options[:nclusters] = Int(nc)
        end
    elseif platform === :PredictorScreening
        tr = _desktop_opt_float(raw, "trees")
        if tr !== nothing
            (isinteger(tr) && 1 <= Int(tr) <= 200) || throw(ArgumentError("Number of trees must be an integer between 1 and 200."))
            options[:trees] = Int(tr)
        end
    elseif platform === :BayesianOptimization
        bs = _desktop_opt_float(raw, "batch_size")
        bs !== nothing && (options[:batch_size] = clamp(Int(round(bs)), 1, 20))
        if haskey(raw, "inference") && raw["inference"] !== nothing
            inf = Symbol(lowercase(strip(String(raw["inference"]))))
            inf in (:fast, :turing_map, :turing_nuts) && (options[:inference] = inf)
        end
        if get(options, :inference, :turing_map) in (:turing_map, :turing_nuts)
            _optional_module(:Turing)
        end
    end
    return options, level
end

function _desktop_control_summary(outline::OutlineNode)
    nodes = _report_nodes!(Any[], outline, 0, Ref(0))
    plots = _collect_plot_nodes!(Tuple{String,PlotSpec}[], outline, String[])
    for node in nodes
        node["kind"] == "plot" || continue
        spec = plots[node["plot"] + 1][2]
        if spec.kind === :capability_histogram
            edges = spec.data["edges"]
            node["meta"]["control_histogram"] = Dict("low" => first(edges), "width" => edges[2] - edges[1],
                "counts" => spec.data["counts"], "mean" => spec.data["mean"])
        elseif spec.kind === :normal_quantile_plot
            node["meta"]["interactive"] = Dict("kind" => "normal_quantile_plot", "xlabel" => "Normal Quantile",
                "ylabel" => spec.options["column"], "y" => spec.data["values"], "x" => spec.data["quantiles"])
        end
    end
    return nodes
end

function _desktop_control_preview(report::AnalysisReport)
    panels = Any[]
    grouped = !isempty(report.input[:By])
    for group in (grouped ? report.root.children : (report.root,)), section in group.children
        capability = section isa OutlineNode && get(section.meta, "layout", "") == "control_capability"
        charts = capability ? first(section.children) : section
        plots = _collect_plot_nodes!(Tuple{String,PlotSpec}[], charts, String[])
        first_panel = length(panels) + 1
        for (_, spec) in plots
            spec.kind in (:control_chart, :cusum) || continue
            data = copy(spec.data)
            for key in ("labels", "phase")
                data[key] = String[value === nothing || ismissing(value) ? "" : string(value) for value in data[key]]
            end
            push!(panels, Dict{String,Any}("group" => grouped ? group.text : "", "data" => data, "options" => spec.options))
        end
        capability && (panels[first_panel]["summary"] = _desktop_control_summary(last(section.children)))
    end
    return Dict("table_generation" => _DESKTOP_TABLE_GENERATION[], "chart" => String(report.input[:chart]), "panels" => panels)
end

function _desktop_control_display!(report::AnalysisReport, display)
    display isa AbstractDict || throw(ArgumentError("'display' must be an object."))
    secondary = get(display, "secondary", display)
    secondary isa AbstractDict || throw(ArgumentError("'secondary' must be an object."))
    settings = map((display, secondary)) do raw
        parsed = Dict{String,Any}()
        for key in ("show_points", "connect_line", "show_upper", "show_lower", "show_center", "zones", "shade_zones", "show_grid")
            haskey(raw, key) && (parsed[key] = _desktop_boolean(raw, key))
        end
        haskey(raw, "extra_limit") && (parsed["extra_limit"] = _desktop_opt_float(raw, "extra_limit"))
        parsed
    end
    per_response = length(QFPlatforms._CC_CHARTS[report.input[:chart]])
    index = 0
    changed = false
    for (_, spec) in _collect_plot_nodes!(Tuple{String,PlotSpec}[], report.root, String[])
        spec.kind in (:control_chart, :cusum) || continue
        for (key, value) in settings[index % per_response + 1]
            get(spec.options, key, nothing) === value && continue
            spec.options[key] = value
            changed = true
        end
        index += 1
    end
    return changed
end

function _desktop_sync_control_display!(request)
    report = LAST_REPORT[]
    if report !== nothing && report.platform === :ControlChart && haskey(request, "control_display") &&
       _desktop_control_display!(report, request["control_display"])
        fill!(_DESKTOP_PLOT_PATHS[], "")
        _DESKTOP_PLOT_ERROR[] = ""
    end
end

function _desktop_launch(request::AbstractDict; preview::Bool = false)
    name = _desktop_string(request, "platform")
    platform = Symbol(name)
    platform in platform_names() || throw(ArgumentError("Unknown platform '$name'."))
    raw = get(request, "roles", Dict{String,Any}())
    raw isa AbstractDict || throw(ArgumentError("'roles' must be an object."))
    all(k -> k in _DESKTOP_ROLES, keys(raw)) ||
        throw(ArgumentError("Unknown role; expected y, x, by, weight, freq or group."))
    slots = Dict(String(slot.key) => slot for slot in platform_roles(platform))
    preview && platform !== :ControlChart && throw(ArgumentError("Only Control Chart supports this preview."))
    bound = preview || (platform === :ControlChart && haskey(request, "table_generation"))
    table = bound ? _desktop_current_table(request) : require_table(SESSION[])
    values = Dict{Symbol,Vector{Symbol}}()
    for key in _DESKTOP_ROLES
        names = _desktop_names(raw, key; default = String[])
        slot = get(slots, key, nothing)
        if slot === nothing
            isempty(names) || throw(ArgumentError("$name does not accept the '$key' role."))
        else
            length(names) >= slot.min ||
                throw(ArgumentError("$(slot.label) requires at least $(slot.min) column(s)."))
            slot.max < 0 || length(names) <= slot.max ||
                throw(ArgumentError("$(slot.label) accepts at most $(slot.max) column(s)."))
            for colname in names
                has_column(table, colname) ||
                    throw(ArgumentError("No column named '$colname'."))
                slot.kinds === :any || column_kind(column(table, colname)) === slot.kinds ||
                    throw(ArgumentError("$(slot.label) requires $(slot.kinds) columns; '$colname' does not match."))
            end
        end
        values[Symbol(key)] = Symbol.(names)
    end
    roles = RoleSpec(; values...)
    options, level = _desktop_launch_options(platform, table, get(request, "options", nothing))
    kw = Dict{Symbol,Any}()
    isempty(options) || (kw[:options] = options)
    level === nothing || (kw[:level] = level)
    interactive = bound && !preview && haskey(request, "preview_id")
    preview_id = interactive ? _desktop_integer(request, "preview_id"; max = typemax(Int)) : 0
    cached = _DESKTOP_CONTROL_PREVIEW[]
    _DESKTOP_CONTROL_PREVIEW[] = nothing
    reuse = interactive && cached !== nothing && cached.id == preview_id && cached.table === table &&
        cached.generation == _DESKTOP_TABLE_GENERATION[] && cached.version == _DESKTOP_DATA_VERSION[] &&
        cached.roles == values && cached.options == options && cached.level == level
    report = reuse ? cached.report : run_platform(platform, table, roles; kw...)
    if preview
        result = _desktop_control_preview(report)
        _DESKTOP_CONTROL_SEQUENCE[] += 1
        id = _DESKTOP_CONTROL_SEQUENCE[]
        _DESKTOP_CONTROL_PREVIEW[] = (; id, table, generation = _DESKTOP_TABLE_GENERATION[],
            version = _DESKTOP_DATA_VERSION[], roles = values, options, level, report)
        result["preview_id"] = id
        return result
    end
    if platform === :ControlChart && haskey(request, "display")
        _desktop_control_display!(report, request["display"])
    end
    if interactive
        payload = reuse ? Dict("reuse_preview" => true) : _desktop_control_preview(report)
        count = length(_collect_plot_nodes!(Tuple{String,PlotSpec}[], report.root, String[]))
        _record_report!(SESSION[], report)
        _DESKTOP_PLOT_REPORT[] = report
        _DESKTOP_PLOT_PATHS[] = fill("", count)
        _DESKTOP_PLOT_ERROR[] = ""
        return payload
    end
    _record_report!(SESSION[], report)
    return "Completed $(platform_display_name(platform))."
end

function _desktop_script_cache_key(table::DataTable, source::String)
    return hash((objectid(table), _DESKTOP_TABLE_GENERATION[], _DESKTOP_DATA_VERSION[],
                 n_rows(table), n_cols(table), table.row_states.excluded, source))
end

function _desktop_is_cacheable_analysis_script(source::AbstractString)
    s = lowercase(lstrip(source))
    return startswith(s, "fit group(") || startswith(s, "fit model(") || startswith(s, "profiler(")
end

function _desktop_run_script(source::String)
    filter_config = _desktop_data_filter_from_script(SESSION[].table, source)
    if filter_config !== nothing
        message = _desktop_data_filter_run_script(SESSION[].table, filter_config)
        record!(SESSION[], source)
        return message
    end
    tbl_before = SESSION[].table
    cacheable = tbl_before !== nothing && _desktop_is_cacheable_analysis_script(source)
    if cacheable
        ckey = _desktop_script_cache_key(tbl_before, source)
        cached = get(_DESKTOP_SCRIPT_CACHE, ckey, nothing)
        if cached !== nothing
            LAST_REPORT[] = cached[1]
            return cached[2]
        end
    end
    cols_before = tbl_before === nothing ? 0 : n_cols(tbl_before)
    profiler_spec = _desktop_formula_profiler_from_script(SESSION[].table, source)
    if profiler_spec !== nothing
        message = _desktop_formula_profiler_run(SESSION[].table, profiler_spec)
        record!(SESSION[], source)
        if cacheable && LAST_REPORT[] !== nothing
            length(_DESKTOP_SCRIPT_CACHE) >= 16 && empty!(_DESKTOP_SCRIPT_CACHE)
            _DESKTOP_SCRIPT_CACHE[_desktop_script_cache_key(SESSION[].table, source)] = (LAST_REPORT[], message)
        end
        return message
    end
    env = ScriptEnv()
    results = run_script(source; env = env, table = SESSION[].table)
    # The interpreter may select an existing table or create a derived table.
    if env.table !== nothing && env.table !== SESSION[].table
        SESSION[].table = env.table
        SESSION[].source = env.table.name
        _DESKTOP_OFFSET[] = 0
        _DESKTOP_DATA_VERSION[] += 1
        empty!(_DESKTOP_SCRIPT_CACHE)
    elseif SESSION[].table !== nothing && n_cols(SESSION[].table) != cols_before
        _DESKTOP_DATA_VERSION[] += 1
    end
    record!(SESSION[], source)
    # A later statement may edit the data after an analysis. Only show the
    # final result as a report, avoiding an already stale intermediate one.
    !isempty(results) && last(results) isa AnalysisReport && (LAST_REPORT[] = last(results))
    message = "Ran script ($(length(results)) statement(s))."
    if cacheable && SESSION[].table === tbl_before && LAST_REPORT[] !== nothing
        length(_DESKTOP_SCRIPT_CACHE) >= 16 && empty!(_DESKTOP_SCRIPT_CACHE)
        _DESKTOP_SCRIPT_CACHE[_desktop_script_cache_key(SESSION[].table, source)] = (LAST_REPORT[], message)
    end
    return message
end

struct _DesktopDialogRestoreError <: Exception
    message::String
end

function _desktop_row_filter(request, apply::Bool)
    table = require_table(SESSION[])
    if haskey(request, "table_generation")
        generation = _desktop_integer(request, "table_generation"; max = typemax(Int))
        table === _DESKTOP_TABLE_IDENTITY[] && generation == _DESKTOP_TABLE_GENERATION[] ||
            throw(ArgumentError("The data table has changed. Preview the row condition again."))
    end
    name = _desktop_string(request, "column")
    has_column(table, name) || throw(ArgumentError("No column named '$name'."))
    col = column(table, name)
    comparison = _desktop_string(request, "comparison")
    comparison in ("eq", "ne", "lt", "le", "gt", "ge", "contains", "is_missing", "not_missing") ||
        throw(ArgumentError("Unsupported row comparison '$comparison'."))
    action = apply ? _desktop_string(request, "action") : ""
    !apply || action in ("select", "exclude", "unexclude") ||
        throw(ArgumentError("Row filter action must be select, exclude or unexclude."))
    numeric = col.data_type == :Numeric
    value = nothing
    if !(comparison in ("is_missing", "not_missing"))
        if numeric
            comparison == "contains" && throw(ArgumentError("Contains requires a character column."))
            value = get(request, "value", nothing)
            if value isa AbstractString
                text = strip(value)
                integer = tryparse(Int64, text)
                integer === nothing && (integer = tryparse(UInt64, text))
                value = integer === nothing ? tryparse(Float64, text) : integer
            end
            value isa Real && !(value isa Bool) && isfinite(value) ||
                throw(ArgumentError("The comparison value must be a finite number."))
        else
            col.data_type == :Character || throw(ArgumentError("Value comparisons require a numeric or character column."))
            comparison in ("eq", "ne", "contains") ||
                throw(ArgumentError("Ordered comparisons require a numeric column."))
            value = _desktop_string(request, "value"; empty = true)
        end
    end
    function matches(raw)
        comparison == "is_missing" && return ismissing(raw)
        comparison == "not_missing" && return !ismissing(raw)
        ismissing(raw) && return false
        if numeric
            raw isa Real && !(raw isa Bool) && isfinite(raw) || return false
        else
            raw isa AbstractString || return false
        end
        comparison == "eq" && return raw == value
        comparison == "ne" && return raw != value
        comparison == "lt" && return raw < value
        comparison == "le" && return raw <= value
        comparison == "gt" && return raw > value
        comparison == "ge" && return raw >= value
        return occursin(value, raw)
    end
    rows = findall(matches, col.data)
    result = Dict{String,Any}("column" => name, "comparison" => comparison,
        "matched_count" => length(rows), "total_rows" => n_rows(table),
        "matching_rows" => rows[1:min(end, 20)], "truncated" => length(rows) > 20)
    if apply
        # Validate and compute everything before publishing a single state vector.
        # Do not pass an empty selection to the Rows menu's all-row fallback.
        field = action == "select" ? :selected : :excluded
        before = getfield(table.row_states, field)
        after = action == "select" ? falses(n_rows(table)) : copy(before)
        after[rows] .= action != "unexclude"
        changed = count(before .!= after)
        if changed > 0
            setfield!(table.row_states, field, after)
            field == :excluded && _desktop_clear_report!()
        end
        result["action"] = action
        result["changed_count"] = changed
    end
    result["excluded_matches"] = count(table.row_states.excluded[rows])
    return result
end

function _desktop_has_custom_dialog(table)
    table !== nothing && haskey(table.metadata, "custom_design_spec") &&
        !any(key -> haskey(table.metadata, key),
            ("easy_doe_spec", "augment_design_spec", "augmentation", "definitive_screening_spec"))
end

function _desktop_restore_custom_design(table = require_table(SESSION[]))
    try
        _desktop_has_custom_dialog(table) ||
            throw(ArgumentError("This table has no saved Custom Design dialog."))
        definition = deepcopy(table.metadata["custom_design_spec"])
        definition isa AbstractDict || throw(ArgumentError("The saved Custom Design definition must be an object."))
        output = deepcopy(get(table.metadata, "custom_design_output", Dict{String,Any}()))
        output isa AbstractDict || throw(ArgumentError("The saved Custom Design output settings must be an object."))
        order = _desktop_string(output, "run_order"; default = "randomize")
        order in ("randomize", "sort_left_to_right", "sort_right_to_left", "keep_the_same") ||
            throw(ArgumentError("The saved Custom Design run order is invalid."))
        _desktop_boolean(output, "save_x"; default = false)
        _desktop_boolean(output, "include_order"; default = false)
        _desktop_integer(output, "samples_per_run"; default = 1, min = 1, max = 1000)
        _desktop_integer(output, "reference_runs"; default = 0, max = 100)
        # Validation only: never recreate the saved table or replace a live preview.
        specification = _desktop_custom_design(definition, "custom_design_spec")
        return Dict("dialog" => "custom_design", "definition" => definition,
            "output" => output, "specification" => specification)
    catch err
        throw(_DesktopDialogRestoreError(err isa ArgumentError ? err.msg : sprint(showerror, err)))
    end
end

# Table-driven operation dispatch: avoids compiling every subsystem handler
# (Fit Model, Custom Design, Easy DOE, Screening, Column/Row menus, Arrow I/O)
# into `QingFeng.so` when precompiling startup operations. Populated once at module
# load after all `desktop_*.jl` files are included.
const _DESKTOP_OP_HANDLERS = Dict{String,Function}()
const _DESKTOP_PREFIX_HANDLERS = Pair{String,Function}[]

function _op_init(request::DesktopObject, ::String)
    offset = _desktop_integer(request, "offset"; default = _DESKTOP_OFFSET[])
    limit = _desktop_integer(request, "limit"; default = _DESKTOP_LIMIT[], min = 1, max = 500)
    _DESKTOP_OFFSET[] = offset
    _DESKTOP_LIMIT[] = limit
    return "Ready."
end

function _op_recent_remove(request::DesktopObject, ::String)
    paths = get(request, "paths", nothing)
    paths isa AbstractVector && all(p -> p isa AbstractString, paths) ||
        throw(ArgumentError("'paths' must be a list of strings."))
    qf_remove_recent(paths)
    return "Ready."
end

function _op_open(request::DesktopObject, ::String)
    path = _desktop_string(request, "path")
    message = _desktop_checked(qf_open_file(path))
    _DESKTOP_OFFSET[] = 0
    _desktop_clear_report!()
    return message
end

function _op_sample(request::DesktopObject, ::String)
    # Only delegate to _op_open dynamically when an explicit sample path is supplied,
    # so loading the built-in in-memory sample never compiles CSV/Arrow/Excel readers.
    if haskey(request, "path")
        return _DESKTOP_OP_HANDLERS["open"](request, "open")
    end
    message = _desktop_checked(qf_use_sample())
    _DESKTOP_OFFSET[] = 0
    _desktop_clear_report!()
    return message
end

function _op_save(request::DesktopObject, operation::String)
    message = _desktop_checked(qf_save_table(_desktop_string(request, "path")))
    # Export intentionally preserves source, scripts, report and identity.
    return operation == "export" ? replace(message, r"^Saved " => "Exported ") : message
end

function _op_revert(request::DesktopObject, ::String)
    path = url_to_path(_desktop_string(request, "path"))
    lowercase(splitext(path)[2]) == ".qf" ||
        throw(ArgumentError("Revert requires a saved .qf table."))
    # open_table! materializes and validates the file before replacing
    # the session. Failed reads leave current edits and reports intact.
    open_table!(SESSION[], path)
    _desktop_clear_report!()
    _DESKTOP_OFFSET[] = 0
    return "Reverted to $path."
end

_op_new(request::DesktopObject, ::String) = _desktop_new_table(request)

function _op_close(::DesktopObject, ::String)
    SESSION[] = Session()
    _desktop_clear_report!()
    _DESKTOP_OFFSET[] = 0
    return "Closed data table."
end

function _op_set_cell(request::DesktopObject, ::String)
    row = _desktop_integer(request, "row"; min = 1)
    colname = _desktop_string(request, "column")
    value = _desktop_string(request, "value"; empty = true)
    grow = _desktop_boolean(request, "grow"; default = false)
    return _desktop_mutate() do
        result = qf_set_cell(row, colname, value; grow)
        result["ok"] || throw(ArgumentError(result["error"]))
        if grow && !(_DESKTOP_OFFSET[] < row <= _DESKTOP_OFFSET[] + _DESKTOP_LIMIT[])
            _DESKTOP_OFFSET[] = div(row - 1, _DESKTOP_LIMIT[]) * _DESKTOP_LIMIT[]
        end
        "Updated row $row, $colname."
    end
end

_op_launch(request::DesktopObject, ::String) = _desktop_launch(request)

function _op_row_state(request::DesktopObject, ::String)
    kind = _desktop_string(request, "kind")
    row = _desktop_integer(request, "row")
    on = _desktop_boolean(request, "on")
    kind == "select" || _desktop_clear_report!()
    return _desktop_checked(qf_row_state(kind, row, string(on)))
end

function _op_rows_action(request::DesktopObject, ::String)
    action = _desktop_string(request, "action")
    action in ("select_all", "clear_select", "invert_select") || _desktop_clear_report!()
    return _desktop_checked(qf_rows_action(action))
end

function _op_rename_column(request::DesktopObject, ::String)
    old = _desktop_string(request, "old")
    new = _desktop_string(request, "new")
    return _desktop_mutate(() -> _desktop_checked(qf_rename_column(old, new)))
end

function _op_sort_rows(request::DesktopObject, ::String)
    colname = _desktop_string(request, "column")
    descending = _desktop_boolean(request, "descending"; default = false)
    return _desktop_mutate(() -> _desktop_checked(qf_sort_rows(colname, string(descending))))
end

function _op_delete_columns(request::DesktopObject, ::String)
    names = _desktop_names(request, "columns")
    isempty(names) && throw(ArgumentError("Choose at least one column to delete."))
    return _desktop_mutate() do
        delete_columns!(require_table(SESSION[]), names)
        "Deleted $(length(names)) column(s)."
    end
end

function _op_cycle_modeling_type(request::DesktopObject, ::String)
    colname = _desktop_string(request, "column")
    return _desktop_mutate() do
        _desktop_checked(qf_cycle_modeling_type(colname))
        "Changed modeling type for $colname."
    end
end

function _op_run_table_script(request::DesktopObject, ::String)
    name = _desktop_string(request, "name")
    table = require_table(SESSION[])
    index = findfirst(script -> script.name == name, table.table_scripts)
    index === nothing && throw(ArgumentError("No table script named '$name'."))
    if name == "DOE Dialog" && _desktop_has_custom_dialog(table)
        return _desktop_restore_custom_design(table)
    end
    if name == "DOE Dialog" && haskey(table.metadata, "classical_doe_spec")
        spec = deepcopy(table.metadata["classical_doe_spec"])
        if spec isa AbstractDict
            return Dict{String,Any}("dialog" => "classical_doe", "spec" => spec)
        end
    end
    src = table.table_scripts[index].source
    if occursin(r"^\s*Bayesian\s*Optimization\s*\("i, src)
        return _bo_launch_from_script(table, src)
    end
    bump = !_desktop_is_cacheable_analysis_script(src)
    return _desktop_mutate(() -> _desktop_run_script(src); bump_data_version = bump)
end

function _op_run_script(request::DesktopObject, ::String)
    source = _desktop_string(request, "source")
    if SESSION[].table !== nothing && occursin(r"^\s*Bayesian\s*Optimization\s*\("i, source)
        return _bo_launch_from_script(SESSION[].table, source)
    end
    return _desktop_mutate(() -> _desktop_run_script(source))
end

function _op_run_julia_script(request::DesktopObject, ::String)
    source = _desktop_string(request, "source")
    # Explicit Julia code can access QingFeng itself and mutate table data;
    # invalidate earlier analysis rather than present stale statistics.
    return _desktop_mutate(() -> _desktop_run_julia_script(source))
end

function _op_database_tables(request::DesktopObject, ::String)
    path = _desktop_sqlite_path(request)
    return Dict{String,Any}("path" => path, "tables" => sort!(list_sqlite_tables(path)))
end

function _op_database_open(request::DesktopObject, ::String)
    path = _desktop_sqlite_path(request)
    name = _desktop_string(request, "table")
    name in list_sqlite_tables(path) ||
        throw(ArgumentError("No SQLite table named '$name'."))
    table = read_sqlite(path; table = name)
    table.metadata["source_kind"] = "SQLite"
    table.metadata["source_path"] = path
    table.metadata["source_table"] = name
    # Record truthful provenance; the JSL subset has no SQLite selector.
    script = "// Imported SQLite table " * script_string(name) * " from " * script_string(path) * "."
    SESSION[] = Session(table, path, [script])
    _desktop_clear_report!()
    _DESKTOP_OFFSET[] = 0
    qf_add_recent(path)
    return load_message(SESSION[])
end

_op_column_stats(request::DesktopObject, ::String) =
    _desktop_checked(qf_column_stats(_desktop_string(request, "column")))

function _op_column_width_values(request::DesktopObject, ::String)
    table = require_table(SESSION[])
    generation = _desktop_integer(request, "table_generation"; max = typemax(Int))
    generation == _DESKTOP_TABLE_GENERATION[] && table === _DESKTOP_TABLE_IDENTITY[] ||
        throw(ArgumentError("The table has changed. Resize the column in the current table."))
    name = _desktop_string(request, "column")
    data = column(table, name).data
    offset = _desktop_integer(request, "offset"; default = 0, max = length(data))
    limit = _desktop_integer(request, "limit"; default = 1000, min = 1, max = 1000)
    stop = min(length(data), offset + limit)
    values = String[ismissing(value) ? "" : string(value) for value in @view(data[offset+1:stop])]
    return Dict("column" => name, "table_generation" => generation, "offset" => offset,
        "next_offset" => stop, "total" => length(data), "values" => values)
end

function _op_ensure_columns(request::DesktopObject, ::String)
    target = _desktop_integer(request, "count"; min = 1, max = 100_000)
    locale = _desktop_string(request, "locale"; default = "en")
    locale in ("en", "zh-CN") || throw(ArgumentError("Unsupported column-name locale."))
    table = require_table(SESSION[])
    # Absolute count makes repeated clicks idempotent. Build the complete
    # batch before assigning it; existing data and names remain untouched.
    added = Column[]
    names = Set(column_names(table))
    index = n_cols(table) + 1
    while length(added) < target - n_cols(table)
        name = locale == "zh-CN" ? "第 $index 列" : "Column $index"
        index += 1
        name in names && continue
        push!(names, name)
        push!(added, Column(name, Vector{Union{Missing,Float64}}(missing, n_rows(table));
            data_type = :Numeric, modeling_type = :Continuous))
    end
    if !isempty(added)
        table.columns = vcat(table.columns, added)
        _desktop_clear_report!()
    end
    return "Added $(length(added)) column(s)."
end

function _op_ensure_rows(request::DesktopObject, ::String)
    target = _desktop_integer(request, "count"; min = 1, max = 1_000_000)
    table = require_table(SESSION[])
    added = max(0, target - n_rows(table))
    if added > 0
        # Formula evaluation can fail: publish only a complete, valid growth.
        staged = deepcopy(table)
        statement = add_rows!(staged, added)
        refresh_formulas!(staged)
        table.columns = staged.columns
        table.row_states = staged.row_states
        record!(SESSION[], statement)
        _desktop_clear_report!()
    end
    if !(_DESKTOP_OFFSET[] < target <= _DESKTOP_OFFSET[] + _DESKTOP_LIMIT[])
        _DESKTOP_OFFSET[] = div(target - 1, _DESKTOP_LIMIT[]) * _DESKTOP_LIMIT[]
    end
    return "Added $added row(s)."
end

function _desktop_control_sample(request::DesktopObject)
    table = _desktop_current_table(request)
    report = LAST_REPORT[]
    response = Symbol(_desktop_string(request, "control_response"))
    report !== nothing && report.platform === :ControlChart && report.input[:chart] in (:im, :imr) &&
        isempty(report.input[:By]) && response in report.input[:Y] ||
        throw(ArgumentError("Reopen the individual control chart before selecting a sample."))
    plots = _collect_plot_nodes!(Tuple{String,PlotSpec}[], report.root, String[])
    spec = only(spec for (_, spec) in plots if spec.kind === :control_chart &&
        spec.options["kind"] == "im" && spec.options["ylabel"] == String(response))
    all(isnothing, spec.data["phase"]) || throw(ArgumentError("Phased charts do not use table order."))
    values = column(table, response).data
    plotted = spec.data["statistic"]
    sample = _desktop_integer(request, "control_sample"; min = 1, max = length(plotted))
    position = 0
    for row in eachindex(values)
        value = values[row]
        !table.row_states.excluded[row] && value isa Real && isfinite(value) || continue
        position += 1
        Float64(value) == plotted[position] || break
        position == sample && return [row]
    end
    throw(ArgumentError("The data have changed. Reopen the control chart."))
end

function _op_select_row_range(request::DesktopObject, ::String)
    table = require_table(SESSION[])
    rows = if haskey(request, "control_sample")
        _desktop_control_sample(request)
    elseif haskey(request, "rows")
        _desktop_current_table(request)
        report = LAST_REPORT[]
        report !== nothing && report.platform === :GraphBuilder &&
            any(node -> node isa PlotNode && get(node.spec.data, "row_layout", nothing) == objectid(table.row_states.marker), report.root.children) ||
            throw(ArgumentError("Reopen the Graph Builder plot before selecting rows."))
        _desktop_integer(request, "data_version"; max = typemax(Int)) == _DESKTOP_DATA_VERSION[] ||
            throw(ArgumentError("The data have changed. Reopen the plot before selecting rows."))
        indices = request["rows"]
        indices isa AbstractVector && all(index -> index isa Integer && !(index isa Bool) && 1 <= index <= n_rows(table), indices) ||
            throw(ArgumentError("Select existing rows only."))
        Int[index for index in indices]
    else
        first = _desktop_integer(request, "first"; min = 1, max = n_rows(table))
        last = _desktop_integer(request, "last"; min = 1, max = n_rows(table))
        min(first, last):max(first, last)
    end
    mode = _desktop_string(request, "mode"; default = "replace")
    mode in ("replace", "add") || throw(ArgumentError("Selection mode must be replace or add."))
    mode == "replace" && fill!(table.row_states.selected, false)
    table.row_states.selected[rows] .= true
    return "Selected $(length(selected_rows(table))) row(s)."
end

function _op_delete_rows(request::DesktopObject, ::String)
    table = require_table(SESSION[])
    selectors = count(key -> haskey(request, key), ("row", "rows", "selected"))
    selectors == 1 || throw(ArgumentError("Specify row, rows, or selected for deletion."))
    rows = if haskey(request, "row")
        row = _desktop_integer(request, "row"; min = 1, max = n_rows(table))
        table.row_states.selected[row] ? selected_rows(table) : [row]
    elseif haskey(request, "selected")
        _desktop_boolean(request, "selected") || throw(ArgumentError("'selected' must be true."))
        selected_rows(table)
    else
        values = request["rows"]
        values isa AbstractVector && all(v -> v isa Integer && !(v isa Bool) && 1 <= v <= n_rows(table), values) ||
            throw(ArgumentError("'rows' must contain existing row indices."))
        sort!(unique(Int.(values)))
    end
    statement = delete_rows!(table, rows)
    record!(SESSION[], statement)
    _desktop_clear_report!()
    offset = max(0, _DESKTOP_OFFSET[] - count(r -> r <= _DESKTOP_OFFSET[], rows))
    _DESKTOP_OFFSET[] = min(offset, div(max(0, n_rows(table) - 1), _DESKTOP_LIMIT[]) * _DESKTOP_LIMIT[])
    return Dict{String,Any}("deleted_rows" => rows)
end

function _op_new_column(request::DesktopObject, ::String)
    name = _desktop_string(request, "name")
    kind = _desktop_string(request, "type"; default = "Numeric")
    kind in ("Numeric", "Character") ||
        throw(ArgumentError("'type' must be Numeric or Character."))
    return _desktop_mutate() do
        table = require_table(SESSION[])
        T = kind == "Numeric" ? Float64 : String
        data = Vector{Union{Missing,T}}(missing, n_rows(table))
        add_column!(table, Column(name, data; data_type = Symbol(kind),
            modeling_type = kind == "Numeric" ? :Continuous : :Nominal))
        "Added column '$name'."
    end
end

function _op_add_rows(request::DesktopObject, ::String)
    row_count = _desktop_integer(request, "count"; min = 1, max = 1_000_000)
    return _desktop_mutate() do
        table = require_table(SESSION[])
        record!(SESSION[], add_rows!(table, row_count))
        refresh_formulas!(table)
        "Added $row_count row(s)."
    end
end

function _desktop_operation(request::DesktopObject, operation::String)
    handler = get(_DESKTOP_OP_HANDLERS, operation, nothing)
    if handler !== nothing
        return handler(request, operation)
    end
    for (prefix, fn) in _DESKTOP_PREFIX_HANDLERS
        startswith(operation, prefix) && return fn(request, operation)
    end
    throw(ArgumentError("Unknown desktop operation '$operation'."))
end
_desktop_operation(request::AbstractDict, operation::String) =
    _desktop_operation(_desktop_native(request), operation)

"""
    desktop_dispatch(request) -> AbstractDict

Execute a native dictionary request from the egui/jlrs desktop. The top-level `op`
selects an explicit operation; columns in launch roles are native arrays, so
commas and Unicode in names are preserved. Rows are 1-based, page offsets
are 0-based, and page limits are 1–500. Calls serialize access to the single
session, even if multiple Julia tasks call this function.

`control_chart_preview` takes the `ControlChart` launch fields and a current
`table_generation`. It returns `data:{table_generation,preview_id,chart,panels}` without
recording a launch or changing the active report. Each panel contains the
group title, plot data and options, with labels and phases converted to text.
For individual charts with capability analysis, the first panel of each response
in each group also carries the formatted `summary` report nodes and histogram bins.
Pass `preview_id` to `launch` to finish interactively. A matching preview is consumed
once and returns `data:{reuse_preview:true}`. Otherwise the launch returns fresh
panels. Static plot paths remain empty until explicitly requested or exported.

Returns native records `{ok, message, snapshot}` or `{ok:false, message, error,
snapshot?}`. `column_stats` returns `data:{name,kind,stats}`;
`database_tables` returns `data:{path,tables}` without changing the document;
`run_julia_script` returns `data:{output,result}` (captured output survives
errors). Only that explicit operation runs Julia source, in a new module.
`custom_design_restore`, or the saved Custom Design `DOE Dialog` table script,
returns `data:{dialog,definition,output,specification}` without replaying JSL,
changing the document, or generating a design preview.
`row_filter_preview` and `row_filter_apply` compare one column using a typed
`comparison` and `value`; apply takes `action:select|exclude|unexclude`.
The response includes matched/changed counts and up to 20 original row indices.
Missing values only match the explicit `is_missing` / `not_missing` comparisons.
`data_filter` takes `action:read|apply|options|save_script|close`, `table_generation`,
column-level `terms` (each with a `group` and either level `values` or a `low`/`high`
range), `invert`, the `select`, `show`, `include`, `restore` flags and display options.
`options` saves display options only; `save_script` stores the filter script or WHERE
clause as a table script. A `table << Data Filter(...)` script applies and opens it.
Read only previews; apply changes enabled row-state flags and saves the controls.
Close retains states unless an enabled, valid in-memory restore baseline exists.
Changing exclusions invalidates reports; selection, hiding and settings do not.
`new` accepts optional `title` and `column` strings; the defaults are
`Untitled` and `Column 1`. `table_generation` changes when table identity
changes, including script-created tables and closing a document. Invalid requests
and calculation failures become error responses rather than Julia
exceptions escaping the FFI boundary. Report images are rendered once per
report and reused for paging, selection, and refresh requests.
"""
function desktop_dispatch(request)
    lock(_DESKTOP_LOCK) do
        isassigned(SESSION) || (SESSION[] = Session())
        try
            request isa AbstractDict || throw(ArgumentError("Request must be a dictionary."))
            parsed = request isa DesktopObject ? request : _desktop_native(request)
            operation = _desktop_string(parsed, "op")
            operation in _DESKTOP_OPERATIONS ||
                throw(ArgumentError("Unknown desktop operation '$operation'."))
            operation in ("launch", "page", "table_summary", "column_width_values", "render_report_plots") ||
                (_DESKTOP_CONTROL_PREVIEW[] = nothing)
            value = _desktop_guarded_operation(parsed, operation)
            message = value isa AbstractString ? value :
                operation == "launch" ? "Completed Control Chart." :
                operation == "doc_journal" ? (haskey(value, "opened_table") ? "Opened $(value["opened_table"])." : "Journal ready.") :
                operation in ("table_options", "row_menu") ? "Table updated." :
                startswith(operation, "formula_") ? "Formula ready." :
                operation == "database_tables" ? "Found $(length(value["tables"])) SQLite table(s)." :
                operation == "run_julia_script" ? "Julia script completed." :
                operation == "table_summary" ? "Header summary ready." :
                operation == "control_chart_preview" ? "Control chart preview ready." :
                operation == "row_statistics_preview" ? "Row statistics preview ready." :
                operation == "row_statistics_apply" ? "Created formula column $(value["name"])." :
                operation == "row_filter_preview" ? "Matched $(value["matched_count"]) of $(value["total_rows"]) row(s)." :
                operation == "row_filter_apply" ? "Matched $(value["matched_count"]) row(s); changed $(value["changed_count"]) row state(s)." :
                operation == "data_filter" ? "Data Filter: $(value["matched_count"]) of $(value["total_rows"]) row(s) match; $(value["changed_count"]) row state(s) changed." :
                startswith(operation, "evaluate_design_") ? "Evaluate Design ready." :
                startswith(operation, "fit_model_") ? "Fit Model ready." :
                startswith(operation, "bo_") ? "Bayesian Optimization ready." :
                operation == "excel_import_run" ? "Imported $(value["imported_rows"]) rows and $(value["imported_columns"]) columns." :
                startswith(operation, "excel_import_") ? "Excel import preview ready." :
                get(value, "dialog", nothing) == "custom_design" ? "Restored Custom Design dialog." :
                startswith(operation, "custom_design_") ? "Custom Design ready." :
                startswith(operation, "easy_doe_") ? "Easy DOE ready." :
                startswith(operation, "dsd_") ? "Definitive Screening ready." :
                operation == "delete_rows" ? "Deleted $(length(value["deleted_rows"])) row(s)." : "Column statistics."
            response = Dict{String,Any}("ok" => true,
                "message" => message)
            # Width scans do not change the page, row states or report. Avoid
            # retransmitting the whole visible table for each column batch.
            operation in ("column_width_values", "table_filter", "table_summary", "row_statistics_preview", "formula_source", "formula_preview", "fit_model_profile", "fit_model_optimize", "fit_model_compare_opt", "fit_model_validation", "render_report_plots", "bo_autoselect", "bo_custom_add", "bo_add_profiler_point", "bo_batch_remove", "bo_batch_clear", "bo_sort_candidates", "bo_profile_update", "bo_customizer_profile") ||
                operation == "control_chart_preview" ||
                (operation == "data_filter" && get(parsed, "action", "read") == "read") ||
                (operation == "row_editor" && !value["changed"]) || (response["snapshot"] = _desktop_snapshot())
            value isa AbstractDict && (response["data"] = value)
            return _desktop_native(response)
        catch err
            message = err isa ArgumentError ? err.msg : err isa _DesktopDialogRestoreError ? err.message : Base.invokelatest(sprint, showerror, err)
            response = Dict{String,Any}("ok" => false, "message" => message, "error" => message)
            err isa _DesktopJuliaScriptError &&
                (response["data"] = Dict{String,Any}("output" => err.output, "result" => ""))
            err isa _DesktopDialogRestoreError &&
                (response["data"] = Dict{String,Any}("dialog" => "custom_design"))
            request isa AbstractDict && get(request, "op", nothing) === "control_chart_preview" && return _desktop_native(response)
            try
                response["snapshot"] = _desktop_snapshot()
            catch
                # A damaged session must not turn an error response into an
                # exception that escapes the embedded runtime.
            end
            return _desktop_native(response)
        end
    end
end
