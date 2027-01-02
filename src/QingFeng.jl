"""
    QingFeng

Desktop application services of the QingFeng project. The egui front end embeds
Julia through jlrs and calls `desktop_dispatch` with native Julia values. These
services own a `QFCore.Session` and forward operations to `QFPlatforms`.
All statistics live in
`QFStats`/`QFPlatforms`; all recording lives in `QFScript`.
"""
module QingFeng

using PrecompileTools: @setup_workload, @compile_workload
import Base64
using QFCore
using QFData
using QFPlatforms
using QFScript
using QFStats

# Loading Makie and every database driver is unnecessary for Home, CSV and
# ordinary table editing. Keep a world-age boundary for modules first loaded
# from the long-lived jlrs task.
const _OPTIONAL_MODULES = Dict{Symbol,Module}()
const _OPTIONAL_LOCK = ReentrantLock()
const _OPTIONAL_PKGS = (
    :QFConnectors => Base.PkgId(Base.UUID("3f6a5c1e-8d21-4b7a-9c44-0d5e7a9b1008"), "QFConnectors"),
    :QFGraph => Base.PkgId(Base.UUID("3f6a5c1e-8d21-4b7a-9c44-0d5e7a9b1006"), "QFGraph"),
    :QFDoc => Base.PkgId(Base.UUID("3f6a5c1e-8d21-4b7a-9c44-0d5e7a9b1007"), "QFDoc"),
    :Turing => Base.PkgId(Base.UUID("fce5fe82-541a-59a6-adf8-730c64b5f9a0"), "Turing"),
)
const _OPTIONAL_PKG_IDS = Dict{Symbol,Base.PkgId}(_OPTIONAL_PKGS)

# Capture each optional package's dependency PkgIds at compile time so startup
# checks never touch the filesystem or invoke TOML parsing.
const _OPTIONAL_DEP_IDS = let
    table = Dict{Symbol,Vector{Base.PkgId}}()
    root_dir = dirname(@__DIR__)
    for (pkg, _) in _OPTIONAL_PKGS
        project = joinpath(root_dir, "packages", String(pkg), "Project.toml")
        deps = Base.PkgId[]
        if isfile(project)
            parsed = get(Base.parsed_toml(project), "deps", nothing)
            if parsed isa AbstractDict
                for (name, uuid) in parsed
                    push!(deps, Base.PkgId(Base.UUID(String(uuid)), String(name)))
                end
            end
        end
        table[pkg] = deps
    end
    table
end

function _optional_module(package::Symbol)
    # Wait for any in-flight background preload task before invoking optional packages
    # so embedded Julia never races module loading/GC with an active UI request.
    preload_task = _PRELOAD[]
    if preload_task !== nothing && !istaskdone(preload_task)
        try
            wait(preload_task)
        catch
        end
    end
    lock(_OPTIONAL_LOCK) do
        get!(_OPTIONAL_MODULES, package) do
            id = get(_OPTIONAL_PKG_IDS, package, nothing)
            if id !== nothing && Base.root_module_exists(id)
                return Base.root_module(id)
            end
            Base.require(@__MODULE__, package)
        end
    end
end
function _optional_call(package::Symbol, name::Symbol, args...; kwargs...)
    mod = _optional_module(package)
    callable = Base.invokelatest(getproperty, mod, name)
    return Base.invokelatest(callable, args...; kwargs...)
end

# Optional back ends in the order a session usually needs them.
const _OPTIONAL_PACKAGES = (:QFConnectors, :QFGraph)
const _PRELOAD = Ref{Union{Nothing,Task}}(nothing)

# True when loading `package` brings in QingFeng code only: every package it
# depends on is already part of the running image.
function _dependencies_loaded(package::Symbol)
    deps = get(_OPTIONAL_DEP_IDS, package, nothing)
    if deps !== nothing && !isempty(deps)
        return all(Base.root_module_exists, deps)
    end
    id = Base.identify_package(@__MODULE__, String(package))
    id === nothing && return false
    source = Base.locate_package(id)
    source === nothing && return false
    project = joinpath(dirname(dirname(source)), "Project.toml")
    isfile(project) || return false
    dependencies = get(Base.parsed_toml(project), "deps", nothing)
    dependencies isa AbstractDict || return true
    return all(dependencies) do (name, uuid)
        Base.root_module_exists(Base.PkgId(Base.UUID(uuid), name))
    end
end

"""
    desktop_preload!(; all = false) -> Vector{Symbol}

Start loading the optional back ends on a worker thread, so the first report
plot or Excel import does not wait for them, and answer the packages chosen.
`all = true` is for cache preparation: it loads every optional back end before
returning and lets a failure propagate.

Only packages whose dependencies are already loaded are chosen, which is the
case under the desktop system image. Loading CairoMakie or the file drivers
into a running session adds methods that invalidate compiled desktop code;
the next ordinary request would then stall for seconds, so without the system
image these packages keep loading on first use. When the layered app system
image already carries the optional back ends, their modules are bound directly
without spawning a worker thread.
"""
function desktop_preload!(; all::Bool = false)
    if all
        foreach(_optional_module, _OPTIONAL_PACKAGES)
        return collect(_OPTIONAL_PACKAGES)
    end
    packages = Symbol[]
    pending = Symbol[]
    for package in _OPTIONAL_PACKAGES
        id = get(_OPTIONAL_PKG_IDS, package, nothing)
        if id !== nothing && Base.root_module_exists(id)
            _optional_module(package)
            continue
        end
        if _dependencies_loaded(package)
            push!(pending, package)
        end
    end
    isempty(pending) && return packages
    Threads.nthreads() > 1 || return packages
    _PRELOAD[] === nothing || return packages
    append!(packages, pending)
    _PRELOAD[] = Threads.@spawn for package in packages
        try
            _optional_module(package)
        catch
            # The request that needs this package loads it again and reports why it failed.
        end
    end
    return packages
end

function read_document(path::AbstractString)
    ext = lowercase(splitext(path)[2])
    ext == ".qf" && return load_table(path)
    if ext in (".xlsx", ".xlsm", ".sqlite", ".sqlite3", ".db", ".h5", ".hdf5")
        return _optional_call(:QFConnectors, :read_document, path)
    end
    return read_table(path)
end
for name in (:write_csv, :write_excel, :save_parquet, :list_sqlite_tables, :read_sqlite)
    @eval $name(args...; kwargs...) = _optional_call(:QFConnectors, $(QuoteNode(name)), args...; kwargs...)
end

# The shared session of the desktop application. Created on first launch.
const SESSION = Ref{Session}()

# The report of the last analysis — what the report window shows. Reset when a
# different table is loaded. Typed union avoids dynamic dispatch on read.
const LAST_REPORT = Ref{Union{Nothing,AnalysisReport}}(nothing)

# Concrete-typed accessor for the active session table (Manual §36.3: annotate
# values taken from untyped locations such as `Session.table::Any`).
_session_table(s::Session = SESSION[])::DataTable = require_table(s)::DataTable

# Native records are passed directly through jlrs.
include("desktop_values.jl")

"A page of display cells and row states for the editable grid."
function table_page(dt::DataTable, offset::Integer, limit::Integer)
    pv = table_preview(dt; maxrows = limit, offset = offset)
    states = [_row_state_letters(dt.row_states, i)
              for i in (pv.offset + 1):(pv.offset + length(pv.rows))]
    return Dict{String,Any}("columns" => pv.columns, "rows" => pv.rows,
        "states" => states, "total" => pv.total, "offset" => pv.offset, "limit" => limit)
end

table_page(::Nothing, ::Integer, ::Integer) = Dict{String,Any}(
    "columns" => String[], "rows" => Vector{String}[], "states" => String[],
    "total" => 0, "offset" => 0, "limit" => 0)

column_records(::Nothing) = Dict{String,Any}[]
column_records(dt::DataTable) = [Dict{String,Any}(
    "name" => c.name, "kind" => string(column_kind(c)),
    "modeling" => string(modeling_type(c)), "type" => string(data_type(c)),
    "editable" => !has_property(c, Formula) && get(dt.metadata,"locked",false) !== true) for c in dt.columns]

# ---------------------------------------------------------------------------
# Session operations used by the front end
# ---------------------------------------------------------------------------

function open_table!(s::Session, path::AbstractString)
    p = String(strip(path))
    # The native format is Arrow IPC, never delimited text. The connector's
    # generic fallback is a text reader, so dispatch native tables here.
    dt = lowercase(splitext(p)[2]) == ".qf" ? load_table(p) : read_document(p)
    haskey(dt.metadata, "custom_design_spec") && QFStats._design_column_groups!(dt)
    s.table = dt
    s.source = p
    empty!(s.script)
    LAST_REPORT[] = nothing
    settings = get(dt.metadata, "import_settings", "")
    record!(s, string("dt = Open( ", script_string(p),
                      isempty(settings) ? "" : ", " * settings, " );"))
    qf_add_recent(p)
    return dt
end

function use_sample!(s::Session)
    dt = sample_table()
    s.table = dt
    s.source = "(sample data)"
    empty!(s.script)
    LAST_REPORT[] = nothing
    record!(s, "dt = Sample Data();")
    return dt
end

function _record_report!(s::Session, report::AnalysisReport)
    record!(s, report.script)
    LAST_REPORT[] = report
    return report
end

"""
    export_script(session) -> String

Script text that reproduces the session's operations.
"""
export_script(s::Session) = to_script(ScriptRecorder(script_log(s)))

# ---------------------------------------------------------------------------
# Session services used by the desktop dispatcher. Data travels as native
# objects; status strings beginning with "Error" indicate service failures.
# ---------------------------------------------------------------------------

function guard(f::Function)
    try
        return f()
    catch err
        err isa ArgumentError && return "Error: " * err.msg
        # Optional backends can introduce exception/show methods after the
        # long-lived desktop task starts. Preserve the actual backend error.
        return "Error: unexpected failure\n" * Base.invokelatest(sprint, showerror, err)
    end
end

function load_message(s::Session)
    dt = require_table(s)
    return "Loaded " * s.source * ": " * string(n_rows(dt)) * " rows × " *
           string(n_cols(dt)) * " columns."
end

function qf_open_file(url_or_path)
    guard() do
        open_table!(SESSION[], url_to_path(String(url_or_path)))
        load_message(SESSION[])
    end
end

function qf_use_sample()
    guard() do
        use_sample!(SESSION[])
        load_message(SESSION[])
    end
end

qf_columns() = column_records(SESSION[].table)

_int_arg(x) = Int(round(Float64(x)))

"""
    qf_table_page(offset, limit) -> AbstractDict

Native page of the session table for the grid (`table_page`).
"""
qf_table_page(offset, limit) = guard() do
    table = SESSION[].table
    page = table_page(table, max(0, _int_arg(offset)), max(1, _int_arg(limit)))
    if table !== nothing
        rows = (page["offset"]+1):(page["offset"]+length(page["rows"]))
        page["colors"] = Int.(table.row_states.color[rows])
        page["markers"] = Int.(table.row_states.marker[rows])
    end
    page
end

# Cell edits. The value text follows the import convention: blank becomes
# missing, a numeric column parses a number, anything else stays a string.
function parse_cell_value(col::Column, text::AbstractString)
    str = strip(String(text))
    isempty(str) && return missing
    T = nonmissingtype(eltype(col.data))
    T <: Real || return String(str)
    v = tryparse(T, str)
    v === nothing && (v = tryparse(Float64, str))
    v === nothing && throw(ArgumentError("'" * str * "' is not a number for column '" *
                                         col.name * "'."))
    return v
end

# The recorded column reference: bare `:Name` for identifier-like names, the
# quoted `:Name( "..." )` form otherwise.
function _colref_text(name::AbstractString)
    plain = !isempty(name) && (isletter(first(name)) || first(name) == '_') &&
            all(ch -> isletter(ch) || isdigit(ch) || ch == '_', name)
    return plain ? ":" * name : ":Name( " * script_string(name) * " )"
end

"""
    qf_set_cell(row, column, value) -> AbstractDict

Set one cell of the session table (1-based row). Answers
`{"ok":true,"row":r,"cells":[...]}` with the refreshed display strings of the
whole row, or `{"ok":false,"error":"..."}`. The edit is recorded as
`:Column[row] = value;`, replayable through the script interpreter; formula
columns are read-only.
"""
function qf_set_cell(row, colname, value; grow::Bool = false)
    try
        dt = require_table(SESSION[])
        r = _int_arg(row)
        col = column(dt, String(colname))
        has_property(col, Formula) && throw(ArgumentError(
            "Column '" * col.name * "' is a formula column and cannot be edited."))
        (r >= 1 && (r <= n_rows(dt) || grow)) || throw(ArgumentError(
            "Row " * string(r) * " is outside 1:" * string(n_rows(dt)) * "."))
        v = parse_cell_value(col, String(value))
        v === missing && !(Missing <: eltype(col.data)) && throw(ArgumentError(
            "Column '" * col.name * "' cannot hold missing values."))
        expanded = r > n_rows(dt)
        if expanded
            # Stage expansion and formula evaluation before publishing the edit.
            # Invalid values or formulas must not leave extra blank rows behind.
            staged = deepcopy(dt)
            added = add_rows!(staged, r - n_rows(dt))
            column(staged, col.name).data[r] = v
            refresh_formulas!(staged)
            dt.columns = staged.columns
            dt.row_states = staged.row_states
            record!(SESSION[], added)
        else
            col.data[r] = v
        end
        literal = v === missing ? "." :
                  (v isa AbstractString ? script_string(v) : string(v))
        record!(SESSION[], _colref_text(col.name) * "[" * string(r) * "] = " *
                literal * ";")
        expanded || refresh_formulas!(dt)
        cells = String[ismissing(c.data[r]) ? "" : string(c.data[r]) for c in dt.columns]
        return Dict{String,Any}("ok" => true, "row" => r, "cells" => cells)
    catch err
        msg = err isa ArgumentError ? err.msg : sprint(showerror, err)
        return Dict{String,Any}("ok" => false, "error" => "Error: " * msg)
    end
end

"Platform names, display labels and role slots for the launcher."
function qf_platforms()
    [Dict{String,Any}("name" => string(p), "label" => platform_display_name(p),
        "roles" => [Dict{String,Any}("key" => string(r.key), "label" => r.label,
            "min" => r.min, "max" => r.max, "kinds" => string(r.kinds))
            for r in platform_roles(p)]) for p in platform_names()]
end

# ---------------------------------------------------------------------------
# Home window support: recently used files and the readable sample library.
# ---------------------------------------------------------------------------

function _settings_dir()
    base = get(ENV, "XDG_CONFIG_HOME", joinpath(homedir(), ".config"))
    return joinpath(base, "qingfeng")
end

"Recently used data files, most recent first."
function qf_recent_files()
    path = joinpath(_settings_dir(), "recent.txt")
    isfile(path) || return String[]
    return String[strip(l) for l in eachline(path) if !isempty(strip(l))]
end

"""
    qf_add_recent(path) -> Vector{String}

Record a data file as most recently used, deduplicated and capped at 15, and
answer the updated list. Called by the open path.
"""
function qf_add_recent(source)
    p = String(source)
    isempty(p) && return qf_recent_files()
    path = joinpath(_settings_dir(), "recent.txt")
    old = isfile(path) ? [strip(l) for l in eachline(path) if !isempty(strip(l))] : String[]
    keep = pushfirst!([q for q in old if q != p], p)
    mkpath(_settings_dir())
    write(path, join(keep[1:min(end, 15)], "\n") * "\n")
    return keep[1:min(end, 15)]
end

"""
    qf_remove_recent(paths) -> Vector{String}

Drop the given files from the recently used list and answer what remains.
The files themselves are untouched.
"""
function qf_remove_recent(paths)
    drop = Set{String}(String(p) for p in paths)
    keep = [p for p in qf_recent_files() if !(p in drop)]
    path = joinpath(_settings_dir(), "recent.txt")
    isfile(path) && write(path, isempty(keep) ? "" : join(keep, "\n") * "\n")
    return keep
end

const _SAMPLE_DIRS = ("examples",)

"The readable sample library from examples and the reference text/Excel files."
function qf_samples()
    root = normpath(joinpath(@__DIR__, ".."))
    items = Dict{String,Any}[]
    for d in _SAMPLE_DIRS
        dir = joinpath(root, d)
        isdir(dir) || continue
        for f in sort(readdir(dir; join = true))
            isfile(f) || continue
            ext = lowercase(splitext(f)[2])
            ext in (".qf", ".csv", ".txt", ".tsv", ".xlsx") || continue
            kind = ext == ".qf" ? "QingFeng" : ext == ".xlsx" ? "Excel" : "Text"
            push!(items, Dict{String,Any}("name" => basename(f), "path" => f, "kind" => kind))
        end
    end
    return items
end

"""
    qf_table_title() -> String

The session table's name for the window title; empty when no table is loaded.
"""
qf_table_title() = SESSION[].table === nothing ? "" : String(SESSION[].table.name)

"""
    qf_cycle_modeling_type(column) -> AbstractVector

Cycle a column's modeling type through `QFData.MODELING_TYPES`, the
Columns-panel icon click, and answer the refreshed column records.
"""
function qf_cycle_modeling_type(colname)
    guard() do
        dt = require_table(SESSION[])
        col = QFData.column(dt, String(colname))
        types = collect(QFData.MODELING_TYPES)
        i = findfirst(==(modeling_type(col)), types)
        set_modeling_type!(dt, col.name, types[mod1(i === nothing ? 1 : i + 1, length(types))])
        column_records(dt)
    end
end

"The total row count and each row-state count."
function qf_rows_panel()
    dt = SESSION[].table
    dt === nothing && return Dict{String,Any}(
        "rows" => 0, "selected" => 0, "excluded" => 0, "hidden" => 0, "labeled" => 0)
    return Dict{String,Any}("rows" => n_rows(dt), "selected" => n_selected(dt),
        "excluded" => length(excluded_rows(dt)), "hidden" => length(hidden_rows(dt)),
        "labeled" => length(labeled_rows(dt)))
end

"The table's own scripts as records with a name and source."
function qf_table_scripts()
    dt = SESSION[].table
    dt === nothing && return Dict{String,Any}[]
    return [Dict{String,Any}("name" => ts.name, "source" => ts.source) for ts in dt.table_scripts]
end

"The table's own variables (Notes, Design, Source, ...) ordered with standard conventions first."
function qf_table_variables()
    dt = SESSION[].table
    dt === nothing && return Dict{String,Any}[]
    priority = Dict("Design" => 1, "Source" => 2, "Notes" => 3)
    ks = sort!(collect(keys(dt.table_variables)); by = k -> (get(priority, k, 99), k))
    return [Dict{String,Any}("name" => String(k), "value" => string(dt.table_variables[k])) for k in ks]
end

# ---------------------------------------------------------------------------
# Grid interaction: the row-state strip, the column header statistics, column
# renames, sorts and column deletion. These answer short status strings (the
# grid refreshes itself through `qf_table_page` / `qf_rows_panel`);
# none of them is recorded in the session script yet — the interpreter has no
# replay for row-state messages or `Sort` (see docs/specs/Script.md).
# ---------------------------------------------------------------------------

# Per-row state letters for the grid's row-state strip: Selected, Excluded,
# Hidden, Labeled.
function _row_state_letters(rs, i::Integer)
    out = IOBuffer()
    rs.selected[i] && print(out, 'S')
    rs.excluded[i] && print(out, 'E')
    rs.hidden[i] && print(out, 'H')
    rs.labeled[i] && print(out, 'L')
    return String(take!(out))
end

_bool_arg(x) = lowercase(strip(String(x))) in ("1", "true", "yes", "on")

"""
    qf_row_state(kind, row, on) -> String

Set one row's state from the grid's row-state strip or its right-click menu.
`kind` is `select`, `exclude`, `hide` or `label`; `row` is 1-based (`0` means
every row); `on` is a truthy text (`"1"`, `"true"`). The reference vocabulary
is `Exclude/Unexclude`, `Hide/Unhide`, `Label/Unlabel` (string table).
"""
function qf_row_state(kind, row, on)
    guard() do
        dt = require_table(SESSION[])
        k = lowercase(strip(String(kind)))
        r = max(0, _int_arg(row))
        n = n_rows(dt)
        r == 0 || 1 <= r <= n ||
            throw(ArgumentError("Row " * string(r) * " is outside 1:" * string(n) * "."))
        field, label = if k == "select"
            (:selected, "selected")
        elseif k == "exclude"
            (:excluded, "excluded")
        elseif k == "hide"
            (:hidden, "hidden")
        elseif k == "label"
            (:labeled, "labeled")
        else
            throw(ArgumentError("Unknown row state '" * String(kind) * "'."))
        end
        flag = _bool_arg(on)
        target = r == 0 ? (1:n) : [r]
        getfield(dt.row_states, field)[target] .= flag
        return (r == 0 ? "All rows" : "Row " * string(r)) *
               (flag ? " set to " : " cleared of ") * label * "."
    end
end

# The row-state field a `toggle_*` Rows-menu action refers to (`nothing` when
# the name is not a toggle form).
function _state_field(action::AbstractString)
    a = String(startswith(action, "toggle_") ? action[8:end] : action)
    a == "hide" && return :hidden
    a == "exclude" && return :excluded
    a == "label" && return :labeled
    return nothing
end

"""
    qf_rows_action(action) -> String

The Rows menu, applied to the current selection (every row when nothing is
selected): `select_all`, `clear_select`, `invert_select`, `exclude`,
`unexclude`, `hide`, `unhide`, `hide_exclude`, `label`, `unlabel`, plus the
menu's toggle forms `toggle_hide`, `toggle_exclude`, `toggle_label` (set unless
every target row already carries the state). Vocabulary from the string table
(`Hide/Unhide`, `Exclude/Unexclude`, `Label/Unlabel`, `Hide and Exclude`,
`Invert Row Selection`).
"""
function qf_rows_action(action)
    guard() do
        dt = require_table(SESSION[])
        a = lowercase(strip(String(action)))
        n = n_rows(dt)
        sel = selected_rows(dt)
        target = isempty(sel) ? collect(1:n) : sel
        if a == "select_all"
            set_selected!(dt, collect(1:n))
        elseif a == "clear_select"
            clear_selection!(dt)
        elseif a == "invert_select"
            invert_selection!(dt)
        elseif a == "exclude"
            exclude!(dt, target)
        elseif a == "unexclude"
            exclude!(dt, target; on = false)
        elseif a == "hide"
            hide!(dt, target)
        elseif a == "unhide"
            hide!(dt, target; on = false)
        elseif a == "hide_exclude"
            hide!(dt, target)
            exclude!(dt, target)
        elseif a == "label"
            label!(dt, target)
        elseif a == "unlabel"
            label!(dt, target; on = false)
        elseif startswith(a, "toggle_")
            # The Rows menu's `Hide/Unhide`, `Exclude/Unexclude` and
            # `Label/Unlabel`: clear the state when every target row has it,
            # set it otherwise (the observed menu wording).
            sym = _state_field(a)
            sym === nothing &&
                throw(ArgumentError("Unknown row action '" * String(action) * "'."))
            on = !all(getfield(dt.row_states, sym)[target])
            getfield(dt.row_states, sym)[target] .= on
        else
            throw(ArgumentError("Unknown row action '" * String(action) * "'."))
        end
        counted = startswith(a, "toggle_") ? _state_field(a) : nothing
        touched = counted === nothing ?
                  (startswith(a, "select") || startswith(a, "clear") ||
                   startswith(a, "invert") ? n : length(target)) :
                  count(getfield(dt.row_states, counted)[target])
        return string(touched) * " row(s): " * replace(a, "_" => " ") * "."
    end
end

_stat_item(label, value) = Dict{String,Any}("label" => label, "value" => value)

_fmt_stat(x::Real) = isnan(x) || isinf(x) ? "" : string(format_number(x))

"""
    qf_column_stats(colname) -> AbstractDict

The column header statistics the grid shows when `Show Header Statistics` is
on: for a continuous column N, N Missing, Mean, Std Dev, Min, Median and Max —
from `QFStats.describe_numeric`, so the numbers stay the platform's own; for a
categorical column N, N Missing and Levels. The field set is Inferred (the
string table carries the `Show Header Statistics` command only).
"""
function qf_column_stats(colname)
    guard() do
        dt = require_table(SESSION[])
        name = String(colname)
        col = QFData.column(dt, name)
        kind = column_kind(col)
        items = Dict{String,Any}[]
        if kind === :continuous
            res = describe_numeric(dt, [Symbol(name)])
            push!(items, _stat_item("N", string(res.n[1])))
            push!(items, _stat_item("N Missing", string(res.n_missing[1])))
            push!(items, _stat_item("Mean", _fmt_stat(res.mean[1])))
            push!(items, _stat_item("Std Dev", _fmt_stat(res.std[1])))
            push!(items, _stat_item("Min", _fmt_stat(res.min[1])))
            push!(items, _stat_item("Median", _fmt_stat(res.median[1])))
            push!(items, _stat_item("Max", _fmt_stat(res.max[1])))
        else
            vals = collect(skipmissing(col.data))
            push!(items, _stat_item("N", string(length(col.data) - count(ismissing, col.data))))
            push!(items, _stat_item("N Missing", string(count(ismissing, col.data))))
            push!(items, _stat_item("Levels", string(length(unique(vals)))))
        end
        return Dict{String,Any}("name" => col.name, "kind" => string(kind), "stats" => items)
    end
end

"""
    qf_rename_column(old, new) -> String

The grid's double-click on a column title (and the column header's `Set Name`).
"""
function qf_rename_column(old, new)
    guard() do
        dt = require_table(SESSION[])
        attrs = get(dt.metadata, "desktop_columns", Dict())
        old != new && get(get(attrs, String(old), Dict()), "name_locked", false) === true &&
            throw(ArgumentError("Unlock the column name '$old' in Column Info before renaming it."))
        rename_column!(dt, String(old), String(new))
        if old != new && haskey(attrs, String(old))
            attrs[String(new)] = pop!(attrs, String(old))
        end
        return "Renamed '" * String(old) * "' to '" * String(new) * "'."
    end
end

"""
    qf_sort_rows(colname, descending) -> String

Sort the session table by one column, the column header's `Sort Ascending` /
`Sort Descending` (the `Sort by Column…` vocabulary of the string table).
`missing` sorts last ascending.
"""
function qf_sort_rows(colname, descending)
    guard() do
        dt = require_table(SESSION[])
        desc = _bool_arg(descending)
        sort_rows!(dt, String(colname); descending = desc)
        return "Sorted by '" * String(colname) * "'" *
               (desc ? " descending." : " ascending.")
    end
end

# ---------------------------------------------------------------------------
# Report windows: the last report as a flat node list plus its plots rendered
# to PNG files the desktop shows by URL.
# ---------------------------------------------------------------------------

"The last analysis report as a flat list of native report-node records."
function qf_report()
    rep = LAST_REPORT[]
    rep === nothing && return Dict{String,Any}("ok" => false,
        "error" => "No report yet; run an analysis or launch a platform.")
    nodes = Dict{String,Any}[]
    plots = Ref(0)
    _report_nodes!(nodes, rep.root, 0, plots)
    return Dict{String,Any}("ok" => true, "platform" => string(rep.platform),
        "title" => rep.root.text, "nodes" => nodes, "nplots" => plots[])
end

const _INTERACTIVE_PLOT_KINDS = Set((
    :actual_by_predicted,
    :effect_leverage,
    :residual_by_predicted,
    :residual_by_row,
    :studentized_residuals,
    :residual_normal_quantile,
))

function _iplot_floats(v)
    out = Float64[]
    v === nothing && return out
    for x in v
        push!(out, (x isa Real && isfinite(x)) ? Float64(x) : NaN)
    end
    return out
end

function _iplot_pstr(p)
    (p isa Real && isfinite(p)) ? (p < 0.0001 ? "<.0001" : "=" * string(round(Float64(p); digits = 4))) : "=—"
end

function _interactive_plot_payload(spec::PlotSpec)
    kind = spec.kind
    d = spec.data
    opts = spec.options
    zh = startswith(lowercase(string(get(opts, "language", "en"))), "zh")
    y_name = string(get(opts, "y", ""))
    payload = Dict{String,Any}("kind" => string(kind))

    if kind === :actual_by_predicted
        xs = _iplot_floats(get(d, "fitted", Float64[]))
        ys = _iplot_floats(get(d, "actual", Float64[]))
        xl = "$y_name " * (zh ? "预测值" : "Predicted")
        if haskey(d, "rmse") && d["rmse"] isa Real && isfinite(d["rmse"])
            rsq = get(d, "rsquare", NaN)
            rsq_s = (rsq isa Real && isfinite(rsq)) ? string(round(Float64(rsq); digits = 2)) : "—"
            xl *= " RMSE=" * string(round(Float64(d["rmse"]); digits = 4)) *
                  "\nRSq=" * rsq_s * " " * (zh ? "P值" : "PValue") * _iplot_pstr(get(d, "p", NaN))
        end
        payload["xlabel"] = xl
        payload["ylabel"] = "$y_name " * (zh ? "实际值" : "Actual")
        payload["x"] = xs
        payload["y"] = ys
        fin_x = filter(isfinite, xs); fin_y = filter(isfinite, ys)
        if !isempty(fin_x) && !isempty(fin_y)
            lo = min(minimum(fin_x), minimum(fin_y))
            hi = max(maximum(fin_x), maximum(fin_y))
            pad = max((hi - lo) * 0.04, 0.05)
            payload["x_range"] = Float64[lo - pad, hi + pad]
            payload["y_range"] = Float64[lo - pad, hi + pad]
        end
    elseif kind === :effect_leverage
        xs = _iplot_floats(get(d, "x", Float64[]))
        ys = _iplot_floats(get(d, "actual", Float64[]))
        eff = string(get(opts, "effect", ""))
        payload["xlabel"] = "$eff " * (zh ? "杠杆率" : "Leverage") * ", P" * _iplot_pstr(get(d, "p", NaN))
        payload["ylabel"] = "$y_name " * (zh ? "杠杆残差" : "Leverage Residual")
        payload["x"] = xs
        payload["y"] = ys
        if haskey(d, "curve_x")
            cx = _iplot_floats(d["curve_x"])
            !isempty(cx) && (payload["x_range"] = Float64[first(cx), last(cx)])
        end
        if haskey(opts, "ylimits") && length(opts["ylimits"]) == 2
            payload["y_range"] = Float64[Float64(opts["ylimits"][1]), Float64(opts["ylimits"][2])]
        end
    elseif kind === :residual_by_predicted
        xs = _iplot_floats(get(d, "fitted", Float64[]))
        ys = _iplot_floats(get(d, "residuals", Float64[]))
        payload["xlabel"] = "$y_name " * (zh ? "预测值" : "Predicted")
        payload["ylabel"] = "$y_name " * (zh ? "残差" : "Residual")
        payload["x"] = xs
        payload["y"] = ys
        payload["zero_line"] = true
    elseif kind === :residual_by_row
        xs = _iplot_floats(get(d, "rows", Float64[]))
        ys = _iplot_floats(get(d, "residuals", Float64[]))
        payload["xlabel"] = zh ? "行号" : "Row Number"
        payload["ylabel"] = zh ? "残差" : "Residual"
        payload["x"] = xs
        payload["y"] = ys
        payload["zero_line"] = true
    elseif kind === :studentized_residuals
        xs = _iplot_floats(get(d, "rows", Float64[]))
        ys = _iplot_floats(get(d, "values", Float64[]))
        payload["xlabel"] = zh ? "行号" : "Row Number"
        payload["ylabel"] = zh ? "学生化残差" : "Studentized Residual"
        payload["x"] = xs
        payload["y"] = ys
        payload["zero_line"] = true
        indiv = get(d, "indiv_limit", NaN)
        bonf = get(d, "bonferroni_limit", NaN)
        (indiv isa Real && isfinite(indiv)) && (payload["indiv_limit"] = Float64(indiv))
        (bonf isa Real && isfinite(bonf)) && (payload["bonferroni_limit"] = Float64(bonf))
        fin_y = filter(isfinite, ys)
        lim = max((bonf isa Real && isfinite(bonf)) ? Float64(bonf) : 0.0,
                  (indiv isa Real && isfinite(indiv)) ? Float64(indiv) : 0.0,
                  isempty(fin_y) ? 2.0 : maximum(abs, fin_y)) * 1.15
        payload["y_range"] = Float64[-lim, lim]
    elseif kind === :residual_normal_quantile
        xs = _iplot_floats(get(d, "quantiles", Float64[]))
        ys = _iplot_floats(get(d, "residuals", Float64[]))
        payload["xlabel"] = zh ? "正态分位数" : "Normal Quantile"
        payload["ylabel"] = "$y_name " * (zh ? "残差" : "Residual")
        payload["x"] = xs
        payload["y"] = ys
        payload["dashed_band"] = true
        if haskey(d, "tick_z") && haskey(d, "tick_labels")
            tz = _iplot_floats(d["tick_z"])
            payload["tick_x"] = tz
            payload["tick_labels"] = String[string(s) for s in d["tick_labels"]]
            !isempty(tz) && (payload["x_range"] = Float64[first(tz) - 0.15, last(tz) + 0.15])
        end
    end

    haskey(d, "rows") && (payload["rows"] = Int[Int(r) for r in d["rows"]])
    haskey(d, "hidden") && (payload["hidden"] = Bool[Bool(v) for v in d["hidden"]])
    haskey(d, "colors") && (payload["colors"] = Int[Int(v) for v in d["colors"]])
    haskey(d, "markers") && (payload["markers"] = Int[Int(v) for v in d["markers"]])
    if haskey(d, "curve_x") && haskey(d, "curve_y")
        payload["curve_x"] = _iplot_floats(d["curve_x"])
        payload["curve_y"] = _iplot_floats(d["curve_y"])
        haskey(d, "lower") && (payload["lower"] = _iplot_floats(d["lower"]))
        haskey(d, "upper") && (payload["upper"] = _iplot_floats(d["upper"]))
    end
    if haskey(d, "mean_response") && d["mean_response"] isa Real && isfinite(d["mean_response"])
        payload["mean_response"] = Float64(d["mean_response"])
    end
    return payload
end

function _graph_builder_points(spec, table)
    data = spec.data
    isnothing(table) && return nothing
    get(data, "row_layout", nothing) == objectid(table.row_states.marker) || return nothing
    length(data["y"]) == n_rows(table) || return nothing
    payload = Dict{String,Any}("kind" => "graph_builder", "table_generation" => _DESKTOP_TABLE_GENERATION[],
        "data_version" => _DESKTOP_DATA_VERSION[], "rows" => collect(1:n_rows(table)), "y" => data["y"],
        "selected" => collect(table.row_states.selected), "hidden" => collect(table.row_states.hidden),
        "colors" => Int.(table.row_states.color), "markers" => Int.(table.row_states.marker))
    for key in ("xlabel", "ylabel", "title")
        payload[key] = spec.options[key]
    end
    if data["x_numeric"]
        payload["x"] = data["x"]
    else
        labels = unique(data["x_labels"])
        positions = Dict(label => index for (index, label) in enumerate(labels))
        payload["x"] = Float64[positions[label] for label in data["x_labels"]]
        payload["tick_x"] = Float64.(eachindex(labels))
        payload["tick_labels"] = labels
        payload["x_range"] = [0.5, length(labels) + 0.5]
    end
    return payload
end

function _report_nodes!(out, node, depth::Int, plots::Ref{Int})
    entry = Dict{String,Any}("id" => length(out), "depth" => depth)
    if node isa OutlineNode || node isa TitleNode || node isa TextNode
        entry["kind"] = node isa OutlineNode ? "outline" : node isa TitleNode ? "title" : "text"
        entry["text"] = node.text
        node isa OutlineNode && (entry["meta"] = node.meta)
    elseif node isa TableNode
        entry["kind"] = "table"
        entry["columns"] = node.columns
        entry["rows"] = [String[format_number(c) for c in row] for row in node.rows]
        presentation = get(node.meta, "presentation", "")
        if presentation in ("control_summary", "capability_indices", "nonconformance_pct")
            for (index, row) in pairs(node.rows), (position, value) in pairs(row)
                value isa AbstractFloat && isfinite(value) || continue
                if presentation == "control_summary"
                    isinteger(value) || (entry["rows"][index][position] = string(round(value; sigdigits = 7)))
                else
                    digits = presentation == "capability_indices" ? 3 : 4
                    entry["rows"][index][position] = string(round(value; digits))
                end
            end
        end
        # Preserve precision until the interactive summary formats LogWorth.
        # Six-digit text followed by three decimals can round twice (14.636519 -> 14.636).
        if get(node.meta,"presentation","") == "effect_summary"
            entry["rows"] = [String[c isa Real ? string(c) : format_number(c) for c in row] for row in node.rows]
        end
        if get(node.meta,"presentation","") == "fit_summary"
            for (i,row) in enumerate(node.rows)
                if length(row)==2 && row[1] in ("AICc","BIC") && row[2] isa Real && isfinite(row[2])
                    entry["rows"][i][2] = string(round(row[2];digits=4))
                end
            end
        end
        entry["meta"] = node.meta
    elseif node isa PlotNode
        entry["kind"] = "plot"
        entry["plot"] = plots[]
        entry["plotKind"] = string(node.spec.kind)
        meta = Dict{String,Any}(string(k) => v for (k, v) in node.spec.options)
        if node.spec.kind in _INTERACTIVE_PLOT_KINDS
            meta["interactive"] = _interactive_plot_payload(node.spec)
        elseif node.spec.kind === :graph_builder
            points = _graph_builder_points(node.spec, SESSION[].table)
            isnothing(points) || (meta["interactive"] = points)
        end
        entry["meta"] = meta
        plots[] += 1
    else
        entry["kind"] = "text"
        entry["text"] = sprint(show, node)
    end
    push!(out, entry)
    if node isa OutlineNode
        for child in node.children
            _report_nodes!(out, child, depth + 1, plots)
        end
    end
    return out
end

"""
    qf_save_table(path_or_url) -> String

Write the session table; the format follows the extension (`.qf` is the
default when no extension is supplied, `.csv` / `.tsv` / `.txt` delimited text,
`.xlsx` / `.xlsm` Excel, `.parquet`). Unsupported extensions are rejected
before writing anything. Answers
`Saved <path>: n rows x m columns.` or `Error: ...`. Saving is not recorded
in the session script — the log stays the data pipeline.
"""
const _SAVE_FORMAT_HANDLERS = Dict{String,Function}(
    ".qf"    => (dt, p) -> save_table(dt, p),
    ".csv"     => (dt, p) -> write_csv(dt, p),
    ".txt"     => (dt, p) -> write_csv(dt, p),
    ".tsv"     => (dt, p) -> write_csv(dt, p; end_of_field = "\t"),
    ".xlsx"    => (dt, p) -> write_excel(dt, p),
    ".xlsm"    => (dt, p) -> write_excel(dt, p),
    ".parquet" => (dt, p) -> save_parquet(dt, p),
)

function qf_save_table(source)
    guard() do
        dt = _session_table()
        p = url_to_path(strip(String(source)))
        isempty(p) && throw(ArgumentError("No file path given."))
        ext = lowercase(splitext(p)[2])
        if isempty(ext)
            p = p * ".qf"
            ext = ".qf"
        end
        writer = get(_SAVE_FORMAT_HANDLERS, ext, nothing)
        writer === nothing &&
            throw(ArgumentError("Unsupported output format '$ext'. Choose .qf, .csv, .tsv, .txt, .xlsx, .xlsm or .parquet."))
        writer(dt, p)
        return "Saved " * p * ": " * string(n_rows(dt)) * " rows x " *
               string(n_cols(dt)) * " columns."
    end
end

# Deterministic 128-bit FNV-1a content hash (pure Base, zero extra deps) used to
# cache rendered report PNGs across clicks and restarts when report data is unchanged.
function _cache_mix!(h::Vector{UInt64}, b::UInt8)
    @inbounds begin
        h[1] = (h[1] ⊻ UInt64(b)) * 0x00000100000001b3
        h[2] = (h[2] ⊻ (UInt64(b) + 0x9e)) * 0x9e3779b97f4a7c15
    end
end

function _cache_feed!(h::Vector{UInt64}, x)
    if x === nothing
        _cache_mix!(h, 0x01)
    elseif x === missing
        _cache_mix!(h, 0x02)
    elseif x isa Bool
        _cache_mix!(h, x ? 0x03 : 0x04)
    elseif x isa Integer
        _cache_mix!(h, 0x05)
        u = reinterpret(UInt64, Int64(x))
        for s in 0:8:56; _cache_mix!(h, UInt8((u >> s) & 0xff)); end
    elseif x isa AbstractFloat
        _cache_mix!(h, 0x06)
        fx = isnan(x) ? NaN : Float64(x)
        u = reinterpret(UInt64, fx)
        for s in 0:8:56; _cache_mix!(h, UInt8((u >> s) & 0xff)); end
    elseif x isa AbstractString
        _cache_mix!(h, 0x07)
        for b in codeunits(String(x)); _cache_mix!(h, b); end
        _cache_mix!(h, 0x00)
    elseif x isa Symbol
        _cache_mix!(h, 0x08)
        for b in codeunits(String(x)); _cache_mix!(h, b); end
        _cache_mix!(h, 0x00)
    elseif x isa AbstractVector || x isa Tuple
        _cache_mix!(h, 0x09)
        _cache_feed!(h, length(x))
        for item in x; _cache_feed!(h, item); end
    elseif x isa AbstractDict
        _cache_mix!(h, 0x0a)
        ks = sort!(collect(keys(x)); by = string)
        _cache_feed!(h, length(ks))
        for k in ks
            _cache_feed!(h, k)
            _cache_feed!(h, x[k])
        end
    elseif x isa NamedTuple
        _cache_mix!(h, 0x0b)
        for k in keys(x)
            _cache_feed!(h, k)
            _cache_feed!(h, getfield(x, k))
        end
    else
        _cache_feed!(h, string(x))
    end
end

function _collect_plot_nodes!(out::Vector{Tuple{String,PlotSpec}}, node::ReportNode, path::Vector{String})
    if node isa PlotNode
        push!(out, (join(path, " > "), node.spec))
    elseif node isa OutlineNode
        for c in node.children
            _collect_plot_nodes!(out, c, c isa OutlineNode ? vcat(path, c.text) : path)
        end
    end
    return out
end

function _plot_cache_root()
    if Sys.iswindows()
        base = get(ENV, "LOCALAPPDATA", tempdir())
        return joinpath(base, "QingFeng", "plot-cache")
    else
        base = get(ENV, "XDG_CACHE_HOME", joinpath(homedir(), ".cache"))
        return joinpath(base, "qingfeng", "plot-cache")
    end
end

function _plot_cache_key(plots::Vector{Tuple{String,PlotSpec}}, dt)
    h = UInt64[0xcbf29ce484222325, 0x84222325cbf29ce4]
    _cache_feed!(h, "qingfeng-plot-cache-v1-360x290-1.25")
    _cache_feed!(h, length(plots))
    ref_cols = Set{Symbol}()
    for (path, spec) in plots
        _cache_feed!(h, path)
        _cache_feed!(h, spec.kind)
        _cache_feed!(h, spec.options)
        _cache_feed!(h, spec.data)
        if dt !== nothing
            for v in values(spec.data)
                if v isa AbstractString && has_column(dt, Symbol(v))
                    push!(ref_cols, Symbol(v))
                elseif v isa AbstractVector
                    for elem in v
                        if elem isa AbstractString && has_column(dt, Symbol(elem))
                            push!(ref_cols, Symbol(elem))
                        end
                    end
                end
            end
        end
    end
    if dt !== nothing && !isempty(ref_cols)
        _cache_feed!(h, dt.row_states.excluded)
        for cname in sort!(collect(ref_cols); by = string)
            _cache_feed!(h, cname)
            _cache_feed!(h, column(dt, cname).data)
        end
    end
    return string(h[1]; base = 16, pad = 16) * string(h[2]; base = 16, pad = 16)
end

"""
    qf_report_plots() -> Vector{String}

Render the last report's plots (`QFGraph.render_report`) with a content-addressed
on-disk cache so reopening the same Fit Group / report on unchanged data is instant
even across restarts (without loading CairoMakie). No report answers `[]`.
"""
function qf_report_plots()
    guard() do
        rep = LAST_REPORT[]
        rep === nothing && return String[]
        dt = SESSION[].table
        plots = Tuple{String,PlotSpec}[]
        _collect_plot_nodes!(plots, rep.root, String[rep.root.text])
        isempty(plots) && return String[]

        key = _plot_cache_key(plots, dt)
        expected_names = ["plot_" * lpad(i, 2, '0') * "_" * String(p[2].kind) * ".png" for (i, p) in enumerate(plots)]
        cache_dir = try
            joinpath(_plot_cache_root(), key)
        catch
            nothing
        end
        if cache_dir !== nothing && isfile(joinpath(cache_dir, ".ready"))
            cached = [joinpath(cache_dir, n) for n in expected_names]
            if all(p -> isfile(p) && filesize(p) > 0, cached)
                return String["file://" * p for p in cached]
            end
        end

        if cache_dir !== nothing
            try
                mkpath(dirname(cache_dir))
                tmp_dir = cache_dir * ".tmp." * string(getpid()) * "." * string(time_ns())
                paths = _optional_call(:QFGraph, :render_report, rep, tmp_dir; data = dt)
                write(joinpath(tmp_dir, ".ready"), "ok\n")
                if isdir(cache_dir)
                    rm(tmp_dir; recursive = true, force = true)
                    cached = [joinpath(cache_dir, n) for n in expected_names]
                    if all(p -> isfile(p) && filesize(p) > 0, cached)
                        return String["file://" * p for p in cached]
                    end
                else
                    mv(tmp_dir, cache_dir; force = true)
                    return String["file://" * joinpath(cache_dir, basename(p)) for p in paths]
                end
            catch
                # Fall back cleanly to a session temp dir if the cache directory is read-only.
            end
        end

        dir = mktempdir(; prefix = "qf_plots_")
        paths = _optional_call(:QFGraph, :render_report, rep, dir; data = dt)
        String["file://" * p for p in paths]
    end
end

function _collect_plot_nodes_open!(out::Vector{Tuple{String,PlotSpec,Bool}}, node::ReportNode,
                                   path::Vector{String}, open::Bool)
    if node isa OutlineNode
        child_open = open && (get(node.meta, "default_open", true) !== false)
        for c in node.children
            sub = c isa OutlineNode ? vcat(path, c.text) : path
            _collect_plot_nodes_open!(out, c, sub, child_open)
        end
    elseif node isa PlotNode
        push!(out, (join(path, " > "), node.spec, open))
    end
    return out
end

function _single_plot_cache_path(path::String, spec::PlotSpec, dt)
    key = _plot_cache_key(Tuple{String,PlotSpec}[(path, spec)], dt)
    return try
        joinpath(_plot_cache_root(), "single", key * "_" * String(spec.kind) * ".png")
    catch
        nothing
    end
end

function _render_single_cached_plot(path::String, spec::PlotSpec, dt)
    cpath = _single_plot_cache_path(path, spec, dt)
    if cpath !== nothing && isfile(cpath) && filesize(cpath) > 0
        return "file://" * cpath
    end
    if cpath !== nothing
        try
            mkpath(dirname(cpath))
            tmp = cpath * ".tmp." * string(getpid()) * "." * string(time_ns()) * ".png"
            _optional_call(:QFGraph, :render_plot, spec, tmp; data = dt)
            if isfile(cpath) && filesize(cpath) > 0
                rm(tmp; force = true)
            else
                mv(tmp, cpath; force = true)
            end
            return "file://" * cpath
        catch
        end
    end
    dir = mktempdir(; prefix = "qf_plot_")
    out = joinpath(dir, String(spec.kind) * ".png")
    _optional_call(:QFGraph, :render_plot, spec, out; data = dt)
    return "file://" * out
end

function qf_report_plots_initial()
    guard() do
        rep = LAST_REPORT[]
        rep === nothing && return String[]
        dt = SESSION[].table
        entries = Tuple{String,PlotSpec,Bool}[]
        _collect_plot_nodes_open!(entries, rep.root, String[rep.root.text], true)
        isempty(entries) && return String[]
        # When all plots are in initially-open outlines, keep the fast full-report cache path.
        if all(e -> e[3], entries)
            return qf_report_plots()
        end
        # Check if the full-report directory cache already exists from a previous full render.
        plots = Tuple{String,PlotSpec}[(e[1], e[2]) for e in entries]
        key = _plot_cache_key(plots, dt)
        expected_names = ["plot_" * lpad(i, 2, '0') * "_" * String(p[2].kind) * ".png" for (i, p) in enumerate(plots)]
        cache_dir = try
            joinpath(_plot_cache_root(), key)
        catch
            nothing
        end
        if cache_dir !== nothing && isfile(joinpath(cache_dir, ".ready"))
            cached = [joinpath(cache_dir, n) for n in expected_names]
            if all(p -> isfile(p) && filesize(p) > 0, cached)
                return String["file://" * p for p in cached]
            end
        end
        # Lazy mode: only render plots in initially-open outlines; collapsed outlines stay "" until expanded!
        out = Vector{String}(undef, length(entries))
        for (i, (ppath, spec, is_open)) in enumerate(entries)
            cpath = _single_plot_cache_path(ppath, spec, dt)
            if cpath !== nothing && isfile(cpath) && filesize(cpath) > 0
                out[i] = "file://" * cpath
            elseif is_open
                out[i] = _render_single_cached_plot(ppath, spec, dt)
            else
                out[i] = ""
            end
        end
        return out
    end
end

function qf_render_plot_indices(indices::AbstractVector{<:Integer})
    guard() do
        rep = LAST_REPORT[]
        rep === nothing && return Dict{Int,String}()
        dt = SESSION[].table
        plots = Tuple{String,PlotSpec}[]
        _collect_plot_nodes!(plots, rep.root, String[rep.root.text])
        rendered = Dict{Int,String}()
        for raw_idx in indices
            idx = Int(raw_idx)
            1 <= idx <= length(plots) || continue
            ppath, spec = plots[idx]
            rendered[idx] = _render_single_cached_plot(ppath, spec, dt)
        end
        return rendered
    end
end

qf_script() = export_script(SESSION[])

include("desktop_bridge.jl")
include("desktop_table_interactions.jl")
include("desktop_table_statistics.jl")
include("desktop_table_options.jl")
include("desktop_row_menu.jl")
include("desktop_column_menu.jl")
include("desktop_formula.jl")
include("desktop_data_filter.jl")
include("desktop_doe.jl")
include("desktop_evaluate.jl")
include("desktop_fit_model.jl")
include("desktop_oc_curve.jl")
include("desktop_tables.jl")
include("desktop_classical_doe.jl")
include("desktop_compare_designs.jl")
include("desktop_bayesopt.jl")
include("desktop_sample_size.jl")
include("desktop_documents.jl")
include("desktop_workspace.jl")
include("desktop_excel.jl")
include("desktop_easy_doe.jl")
include("desktop_augment.jl")
include("desktop_screening.jl")

merge!(_DESKTOP_OP_HANDLERS, Dict{String,Function}(
    "table_options"          => (req, _) -> _desktop_table_option_action(req),
    "row_menu"               => (req, _) -> _desktop_row_menu(req),
    "column_menu"            => (req, _) -> _desktop_column_menu(req),
    "formula_source"         => (req, _) -> _desktop_formula_source(req),
    "formula_preview"        => (req, _) -> _desktop_formula(req, false),
    "formula_apply"          => (req, _) -> _desktop_formula(req, true),
    "table_summary"          => (req, _) -> _desktop_table_summary(req),
    "select_summary_bar"     => _op_select_summary_bar,
    "color_cells"            => _op_color_cells,
    "row_statistics_preview" => (req, _) -> _desktop_row_statistics(req, false),
    "row_statistics_apply"   => (req, _) -> _desktop_row_statistics(req, true),
    "data_filter"            => (req, _) -> _desktop_data_filter(req),
    "render_report_plots"    => _op_render_report_plots,
    "table_filter"           => (req, _) -> _desktop_table_filter(req, false),
    "table_filter_save"      => (req, _) -> _desktop_table_filter(req, true),
    "row_editor"             => (req, _) -> _desktop_row_editor(req),
    "row_filter_preview"     => (req, _) -> _desktop_row_filter(req, false),
    "row_filter_apply"       => (req, _) -> _desktop_row_filter(req, true),
    "custom_design_restore"  => (_, _) -> _desktop_restore_custom_design(),
    "init"                   => _op_init,
    "refresh"                => _op_init,
    "page"                   => _op_init,
    "recent_remove"          => _op_recent_remove,
    "open"                   => _op_open,
    "sample"                 => _op_sample,
    "save"                   => _op_save,
    "export"                 => _op_save,
    "revert"                 => _op_revert,
    "new"                    => _op_new,
    "close"                  => _op_close,
    "set_cell"               => _op_set_cell,
    "launch"                 => _op_launch,
    "control_chart_preview"  => (req, _) -> _desktop_launch(req; preview = true),
    "oc_curve"               => _op_oc_curve,
    "sample_size_explorer"   => _op_sample_size_explorer,
    "compare_designs"        => _op_compare_designs,
    "find_cell"              => _op_find_cell,
    "replace_cells"          => _op_replace_cells,
    "paste_cells"            => _op_paste_cells,
    "rename_table"           => _op_rename_table,
    "save_report_script"     => _op_save_report_script,
    "import_multiple_scan"   => _op_import_multiple_scan,
    "import_multiple_run"    => _op_import_multiple_run,
    "publish_to_file"        => _op_publish_to_file,
    "custom_design_covariates" => _op_custom_design_covariates,
    "query_history"          => _op_query_history,
    "scripting_index"        => _op_scripting_index,
    "debug_script_step"      => _op_debug_script_step,
    "combine_windows"        => _op_combine_windows,
    "move_to_project"        => _op_move_to_project,
    "sample_folder_info"     => _op_sample_folder_info,
    "row_state"              => _op_row_state,
    "rows_action"            => _op_rows_action,
    "rename_column"          => _op_rename_column,
    "sort_rows"              => _op_sort_rows,
    "delete_columns"         => _op_delete_columns,
    "cycle_modeling_type"    => _op_cycle_modeling_type,
    "run_table_script"       => _op_run_table_script,
    "run_script"             => _op_run_script,
    "run_julia_script"       => _op_run_julia_script,
    "database_tables"        => _op_database_tables,
    "database_open"          => _op_database_open,
    "column_stats"           => _op_column_stats,
    "column_width_values"    => _op_column_width_values,
    "ensure_columns"         => _op_ensure_columns,
    "ensure_rows"            => _op_ensure_rows,
    "select_row_range"       => _op_select_row_range,
    "delete_rows"            => _op_delete_rows,
    "new_column"             => _op_new_column,
    "add_rows"               => _op_add_rows,
))
append!(_DESKTOP_PREFIX_HANDLERS, Pair{String,Function}[
    "excel_import_"    => _desktop_excel,
    "evaluate_design_" => _desktop_evaluate,
    "fit_model_"       => _desktop_fit_model,
    "dsd_"             => _desktop_screening,
    "augment_design_"  => _desktop_augment,
    "custom_design_"   => _desktop_custom_design,
    "easy_doe_"        => _desktop_easy_doe,
    "table_op_"        => _desktop_tables,
    "classical_doe_"   => _desktop_classical_doe,
    "bayesopt_sim_"    => _desktop_bayesopt,
    "bo_"              => _desktop_bo_platform,
    "doc_"             => _desktop_documents,
    "db_conn_"         => _desktop_db_connector,
])

include("precompile.jl")

end # module
