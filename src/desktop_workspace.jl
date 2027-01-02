# ---------------------------------------------------------------------------
# Desktop workspace operations:
#   - find_cell: whole-table forward/backward cell search
#   - replace_cells: single or replace-all cell text replacement
#   - paste_cells: TSV/CSV paste with optional header row (Paste With Column Names)
#   - rename_table: Window > Set Title...
#   - save_report_script: Platform > Save Script to Data Table
# ---------------------------------------------------------------------------

function _cell_display(v)
    ismissing(v) ? "" : string(v)
end

function _cell_matches(text::AbstractString, query::AbstractString, match_case::Bool, whole_cell::Bool)
    a = match_case ? String(text) : lowercase(String(text))
    b = match_case ? String(query) : lowercase(String(query))
    whole_cell ? (a == b) : occursin(b, a)
end

function _op_find_cell(request::DesktopObject, ::String)
    table = require_table(SESSION[])
    query = _desktop_string(request, "query")
    match_case = _desktop_boolean(request, "match_case"; default = false)
    whole_cell = _desktop_boolean(request, "whole_cell"; default = false)
    backward = _desktop_boolean(request, "backward"; default = false)
    start_row = _desktop_integer(request, "row"; default = 1, min = 0)
    start_col = _desktop_integer(request, "col"; default = 0, min = 0)
    nr = n_rows(table)
    nc = n_cols(table)
    (nr == 0 || nc == 0) && return Dict{String,Any}("found" => false, "matches" => 0)
    matches = Tuple{Int,Int,String}[]
    for r in 1:nr, c in 1:nc
        txt = _cell_display(table.columns[c].data[r])
        _cell_matches(txt, query, match_case, whole_cell) && push!(matches, (r, c - 1, txt))
    end
    isempty(matches) && return Dict{String,Any}("found" => false, "matches" => 0)
    cur = (start_row, start_col)
    chosen = if backward
        prev = findlast(m -> (m[1], m[2]) < cur, matches)
        prev === nothing ? last(matches) : matches[prev]
    else
        nxt = findfirst(m -> (m[1], m[2]) > cur, matches)
        nxt === nothing ? first(matches) : matches[nxt]
    end
    # Ensure page offset covers the found row
    page_size = max(_DESKTOP_LIMIT[], 1)
    _DESKTOP_OFFSET[] = fld(chosen[1] - 1, page_size) * page_size
    return Dict{String,Any}(
        "found" => true,
        "row" => chosen[1],
        "col" => chosen[2],
        "column" => table.columns[chosen[2] + 1].name,
        "value" => chosen[3],
        "matches" => length(matches),
    )
end

function _op_replace_cells(request::DesktopObject, ::String)
    query = _desktop_string(request, "query")
    replacement = _desktop_string(request, "replacement"; default = "", empty = true)
    match_case = _desktop_boolean(request, "match_case"; default = false)
    whole_cell = _desktop_boolean(request, "whole_cell"; default = false)
    replace_all = _desktop_boolean(request, "replace_all"; default = false)
    target_row = _desktop_integer(request, "row"; default = 0, min = 0)
    target_col = _desktop_integer(request, "col"; default = -1, min = -1)
    return _desktop_mutate() do
        table = require_table(SESSION[])
        nr = n_rows(table); nc = n_cols(table)
        replaced = 0
        skipped_formula = 0
        function apply_one!(r::Int, c_idx::Int)
            col = table.columns[c_idx]
            if has_property(col, Formula)
                skipped_formula += 1
                return false
            end
            txt = _cell_display(col.data[r])
            _cell_matches(txt, query, match_case, whole_cell) || return false
            new_txt = if whole_cell
                replacement
            elseif match_case
                replace(txt, query => replacement)
            else
                # Case-insensitive literal replacement
                pat = Regex(replace(query, r"([\\^$.|?*+()\[\]{}])" => s"\\\1"), "i")
                replace(txt, pat => replacement)
            end
            col.data[r] = parse_cell_value(col, new_txt)
            replaced += 1
            return true
        end
        if replace_all
            for r in 1:nr, c in 1:nc
                apply_one!(r, c)
            end
        elseif 1 <= target_row <= nr && 0 <= target_col < nc
            apply_one!(target_row, target_col + 1)
        end
        replaced > 0 && refresh_formulas!(table)
        Dict{String,Any}("replaced" => replaced, "skipped_formula" => skipped_formula)
    end
end

function _op_paste_cells(request::DesktopObject, ::String)
    text = _desktop_string(request, "text"; empty = true)
    with_names = _desktop_boolean(request, "with_column_names"; default = false)
    replace_table = _desktop_boolean(request, "replace_table"; default = false)
    start_row = _desktop_integer(request, "row"; default = 1, min = 1)
    start_col = _desktop_integer(request, "col"; default = 0, min = 0)
    isempty(strip(text)) && throw(ArgumentError("Nothing to paste or import."))
    if replace_table
        return _desktop_mutate() do
            dt = mktempdir() do dir
                p = joinpath(dir, "imported.csv")
                write(p, text)
                read_table(p)
            end
            dt.name = "Imported Data"
            SESSION[] = Session(dt, "(imported text)", copy(SESSION[].script))
            _DESKTOP_OFFSET[] = 0
            "Imported text as data table: $(n_rows(dt)) rows × $(n_cols(dt)) columns."
        end
    end
    lines = filter(l -> !isempty(l), split(replace(text, "\r\n" => "\n"), '\n'))
    isempty(lines) && throw(ArgumentError("Clipboard is empty."))
    delim = occursin('\t', lines[1]) ? '\t' : ','
    grid = [String.(split(l, delim)) for l in lines]
    return _desktop_mutate() do
        table = require_table(SESSION[])
        col_headers = with_names ? popfirst!(grid) : String[]
        isempty(grid) && isempty(col_headers) && throw(ArgumentError("Nothing to paste."))
        max_cols = max(length(col_headers), isempty(grid) ? 0 : maximum(length, grid))
        # On a fresh empty default table (0 rows, single placeholder "Column 1"),
        # replace the empty placeholder when pasting with column names.
        if with_names && !isempty(col_headers) && n_rows(table) == 0 && n_cols(table) == 1 &&
           table.columns[1].name == "Column 1" && all(ismissing, table.columns[1].data)
            empty!(table.columns)
        end
        # Map each pasted column index to a target table column index
        target_cols = Int[]
        for j in 1:max_cols
            h = (with_names && j <= length(col_headers)) ? strip(col_headers[j]) : ""
            if with_names && !isempty(h)
                existing = findfirst(c -> c.name == h, table.columns)
                if existing !== nothing
                    push!(target_cols, existing)
                else
                    sample_vals = [row[j] for row in grid if j <= length(row) && !isempty(strip(row[j]))]
                    is_num = !isempty(sample_vals) && all(s -> tryparse(Float64, strip(s)) !== nothing, sample_vals)
                    T = is_num ? Float64 : String
                    add_column!(table, Column(h, Vector{Union{Missing,T}}(missing, n_rows(table));
                        data_type = is_num ? :Numeric : :Character,
                        modeling_type = is_num ? :Continuous : :Nominal))
                    push!(target_cols, n_cols(table))
                end
            else
                ci = start_col + j
                while n_cols(table) < ci
                    idx = n_cols(table) + 1
                    cname = "Column $idx"
                    suffix = 2
                    while has_column(table, cname)
                        cname = "Column $(idx)_$(suffix)"; suffix += 1
                    end
                    sample_vals = [row[j] for row in grid if j <= length(row) && !isempty(strip(row[j]))]
                    is_num = !isempty(sample_vals) && all(s -> tryparse(Float64, strip(s)) !== nothing, sample_vals)
                    T = is_num ? Float64 : String
                    add_column!(table, Column(cname, Vector{Union{Missing,T}}(missing, n_rows(table));
                        data_type = is_num ? :Numeric : :Character,
                        modeling_type = is_num ? :Continuous : :Nominal))
                end
                push!(target_cols, ci)
            end
        end
        # Grow rows if needed
        was_empty = (n_rows(table) == 0)
        needed_rows = start_row + length(grid) - 1
        if needed_rows > n_rows(table)
            add_rows!(table, needed_rows - n_rows(table))
        end
        if was_empty
            for (ji, ci) in enumerate(target_cols)
                col = table.columns[ci]
                has_property(col, Formula) && continue
                if col.data_type == :Numeric && all(ismissing, col.data)
                    sample_vals = [row[ji] for row in grid if ji <= length(row) && !isempty(strip(row[ji]))]
                    if !isempty(sample_vals) && any(s -> tryparse(Float64, strip(s)) === nothing, sample_vals)
                        table.columns[ci] = Column(col.name, Vector{Union{Missing,String}}(missing, n_rows(table));
                            data_type = :Character, modeling_type = :Nominal)
                    end
                end
            end
        end
        pasted = 0
        for (ri, row_vals) in enumerate(grid)
            r = start_row + ri - 1
            for (ji, cell_txt) in enumerate(row_vals)
                ji <= length(target_cols) || continue
                col = table.columns[target_cols[ji]]
                has_property(col, Formula) && continue
                col.data[r] = parse_cell_value(col, cell_txt)
                pasted += 1
            end
        end
        refresh_formulas!(table)
        "Pasted $(pasted) cell(s) ($(length(grid)) row(s) × $(max_cols) column(s))."
    end
end

function _op_rename_table(request::DesktopObject, ::String)
    title = strip(_desktop_string(request, "title"))
    isempty(title) && throw(ArgumentError("Table title cannot be empty."))
    table = require_table(SESSION[])
    table.name = String(title)
    return "Renamed table to '$(table.name)'."
end

function _op_save_report_script(request::DesktopObject, ::String)
    table = require_table(SESSION[])
    rep = LAST_REPORT[]
    rep === nothing && throw(ArgumentError("No active analysis report to save."))
    name = strip(_desktop_string(request, "name"; default = string(rep.platform), empty = true))
    isempty(name) && (name = string(rep.platform))
    src = join(rep.script, "\n")
    idx = findfirst(s -> s.name == name, table.table_scripts)
    if idx === nothing
        push!(table.table_scripts, TableScript(String(name), src))
    else
        table.table_scripts[idx] = TableScript(String(name), src)
    end
    return "Saved script '$name' to data table."
end

# File > Import Multiple Files... ---------------------------------------------

function _imf_matching_files(dir::String, pattern::String, include_sub::Bool)
    isdir(dir) || throw(ArgumentError("Directory does not exist: $dir"))
    pat = strip(pattern)
    exts = if isempty(pat) || pat == "*" || pat == "*.*"
        Set([".csv", ".txt", ".tsv", ".xlsx", ".xlsm", ".qf"])
    else
        Set([lowercase(startswith(s, "*.") ? s[2:end] : (startswith(s, ".") ? s : "." * s))
             for s in split(pat, [',', ';', ' ']) if !isempty(strip(s))])
    end
    out = String[]
    if include_sub
        for (root, _, files) in walkdir(dir)
            for f in files
                ext = lowercase(splitext(f)[2])
                ext in exts && push!(out, joinpath(root, f))
            end
            length(out) >= 500 && break
        end
    else
        for f in readdir(dir)
            p = joinpath(dir, f)
            isfile(p) || continue
            ext = lowercase(splitext(f)[2])
            ext in exts && push!(out, p)
        end
    end
    sort!(out)
    return out
end

function _op_import_multiple_scan(request::DesktopObject, ::String)
    dir = url_to_path(_desktop_string(request, "directory"))
    pattern = _desktop_string(request, "pattern"; default = "*.csv,*.txt,*.xlsx,*.qf", empty = true)
    include_sub = _desktop_boolean(request, "include_subfolders"; default = false)
    files = _imf_matching_files(dir, pattern, include_sub)
    items = [Dict{String,Any}("path" => p, "name" => basename(p),
                              "size" => isfile(p) ? Int(filesize(p)) : 0) for p in files]
    return Dict{String,Any}("directory" => dir, "count" => length(items), "files" => items)
end

function _op_import_multiple_run(request::DesktopObject, ::String)
    raw_files = get(request, "files", nothing)
    files = if raw_files isa AbstractVector && !isempty(raw_files)
        String[url_to_path(String(p)) for p in raw_files]
    else
        dir = url_to_path(_desktop_string(request, "directory"))
        pattern = _desktop_string(request, "pattern"; default = "*.csv,*.txt,*.xlsx,*.qf", empty = true)
        include_sub = _desktop_boolean(request, "include_subfolders"; default = false)
        _imf_matching_files(dir, pattern, include_sub)
    end
    isempty(files) && throw(ArgumentError("No matching files selected to import."))
    stack = _desktop_boolean(request, "stack_files"; default = true)
    add_name = _desktop_boolean(request, "add_filename"; default = true)
    return _desktop_mutate() do
        tables = DataTable[]
        for p in files
            dt = read_document(p)
            if add_name && !has_column(dt, "File Name")
                add_column!(dt, Column("File Name", fill(basename(p), n_rows(dt));
                                       data_type = :Character, modeling_type = :Nominal))
            end
            push!(tables, dt)
        end
        result = if stack && length(tables) > 1
            concatenate(tables...; name = "Imported ($(length(tables)) files)")
        else
            tables[1]
        end
        SESSION[] = Session(result, result.name, copy(SESSION[].script))
        _DESKTOP_OFFSET[] = 0
        Dict{String,Any}("imported_count" => length(tables), "rows" => n_rows(result),
                         "cols" => n_cols(result), "name" => result.name)
    end
end

# File > Publish > Publish to File... (self-contained HTML report) ------------

function _html_escape(s::AbstractString)
    replace(String(s), "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
end

function _op_publish_to_file(request::DesktopObject, ::String)
    path = url_to_path(_desktop_string(request, "path"))
    title = strip(_desktop_string(request, "title"; default = "QingFeng Published Report", empty = true))
    include_table = _desktop_boolean(request, "include_table"; default = true)
    rep = LAST_REPORT[]
    dt = SESSION[].table
    (rep !== nothing || dt !== nothing) ||
        throw(ArgumentError("Open a data table or run an analysis report before publishing."))
    ext = lowercase(splitext(path)[2])
    isempty(ext) && (path *= ".html")
    _desktop_sync_control_display!(request)
    plot_urls = rep === nothing ? String[] : _desktop_plot_paths()
    if rep !== nothing && rep.platform === :ControlChart && any(isempty, plot_urls)
        plot_urls = String.(_desktop_checked(qf_report_plots()))
        _DESKTOP_PLOT_PATHS[] = copy(plot_urls)
    end
    io = IOBuffer()
    println(io, "<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\">")
    println(io, "<title>", _html_escape(title), "</title>")
    println(io, "<style>body{font-family:system-ui,-apple-system,sans-serif;max-width:1100px;margin:24px auto;padding:0 16px;color:#1e293b}h1,h2{color:#0f172a}table{border-collapse:collapse;margin:12px 0;font-size:13px}th,td{border:1px solid #cbd5e1;padding:5px 10px;text-align:left}th{background:#f1f5f9}pre{background:#f8fafc;border:1px solid #e2e8f0;padding:12px;overflow:auto;font-size:12px}img{max-width:100%;border:1px solid #e2e8f0;margin:10px 0}</style></head><body>")
    println(io, "<h1>", _html_escape(title), "</h1>")
    if rep !== nothing
        println(io, "<h2>", _html_escape(rep.root.text), "</h2>")
        println(io, "<pre>", _html_escape(render_text(rep)), "</pre>")
        for u in plot_urls
            fp = replace(u, r"^file://" => "")
            isfile(fp) || continue
            b64 = Base64.base64encode(read(fp))
            println(io, "<div><img src=\"data:image/png;base64,", b64, "\" alt=\"QingFeng Plot\"/></div>")
        end
    end
    if include_table && dt !== nothing
        pv = table_preview(dt; maxrows = 100, offset = 0)
        println(io, "<h2>Data Table: ", _html_escape(dt.name), " (", n_rows(dt), " rows × ", n_cols(dt), " columns)</h2>")
        println(io, "<table><thead><tr>")
        for c in pv.columns; print(io, "<th>", _html_escape(c), "</th>"); end
        println(io, "</tr></thead><tbody>")
        for row in pv.rows
            print(io, "<tr>")
            for cell in row; print(io, "<td>", _html_escape(cell), "</td>"); end
            println(io, "</tr>")
        end
        println(io, "</tbody></table>")
    end
    println(io, "</body></html>")
    mkpath(dirname(abspath(path)))
    write(path, take!(io))
    return Dict{String,Any}("path" => path, "plots" => length(plot_urls), "bytes" => Int(filesize(path)))
end

# Custom Design > Covariates / Candidate Runs > Select Covariate Factors ------

function _op_custom_design_covariates(::DesktopObject, ::String)
    dt = SESSION[].table
    dt === nothing && return Dict{String,Any}("loaded" => false, "columns" => Any[])
    cols = Any[]
    for c in dt.columns
        if c.data_type == :Numeric && c.modeling_type == :Continuous
            vals = Float64[Float64(v) for v in c.data if v isa Real && !(v isa Bool) && isfinite(v)]
            isempty(vals) && continue
            lo, hi = extrema(vals)
            lo < hi || continue
            push!(cols, Dict{String,Any}("name" => c.name, "kind" => "continuous",
                                         "low" => string(lo), "high" => string(hi), "levels" => String[]))
        else
            lvls = sort!(unique(String[string(v) for v in c.data if !ismissing(v)]))
            2 <= length(lvls) <= 12 || continue
            push!(cols, Dict{String,Any}("name" => c.name, "kind" => "categorical",
                                         "low" => "", "high" => "", "levels" => lvls))
        end
    end
    return Dict{String,Any}("loaded" => true, "table" => dt.name, "rows" => n_rows(dt), "columns" => cols)
end

# View > Running Queries ------------------------------------------------------

function _op_query_history(request::DesktopObject, ::String)
    action = lowercase(strip(_desktop_string(request, "action"; default = "list")))
    if action == "clear"
        empty!(_QUERY_HISTORY[])
    end
    return Dict{String,Any}(
        "count" => length(_QUERY_HISTORY[]),
        "queries" => reverse(copy(_QUERY_HISTORY[])),
    )
end

# Help > Scripting Index (live engine introspection) --------------------------

function _op_scripting_index(request::DesktopObject, ::String)
    query = lowercase(strip(_desktop_string(request, "query"; default = "", empty = true)))
    category = lowercase(strip(_desktop_string(request, "category"; default = "all", empty = true)))
    entries = Dict{String,Any}[]

    if category in ("all", "platforms")
        for sym in sort!(collect(platform_names()); by = string)
            name = string(sym)
            push!(entries, Dict{String,Any}(
                "category" => "Platforms",
                "name" => name,
                "syntax" => "$name( Y( :col1 ), X( :col2 ) )",
                "description" => "Run the $name analytical/graphical platform on the active data table.",
                "example" => "$name( Y( :Height ) );",
            ))
        end
    end

    if category in ("all", "formula")
        for sym in sort!(collect(keys(QFData._FUNCTIONS)); by = string)
            fname = string(sym)
            push!(entries, Dict{String,Any}(
                "category" => "Formula Functions",
                "name" => fname,
                "syntax" => "$fname( ... )",
                "description" => "Built-in QingFeng formula function registered in QFData.",
                "example" => "$fname( :X )",
            ))
        end
    end

    if category in ("all", "tables")
        for (nm, syn, desc, ex) in (
            ("Summary", "dt << Summary( Group( :G ), Mean( :Y ) )", "Group rows and compute summary statistics.", "Current Data Table() << Summary( Group( :Sex ), Mean( :Height ) );"),
            ("Subset", "dt << Subset( Selected Rows( 1 ), Columns( :A, :B ) )", "Extract selected rows and/or columns into a new data table.", "Current Data Table() << Subset( All rows, Selected columns only( 0 ) );"),
            ("Sort", "dt << Sort( By( :Y ), Order( Descending ) )", "Sort table rows by one or more columns.", "Current Data Table() << Sort( By( :Height ), Order( Descending ) );"),
            ("Stack", "dt << Stack( Columns( :X1, :X2 ), Source Label Column( \"Label\" ) )", "Stack multiple columns into label/data pairs.", "Current Data Table() << Stack( Columns( :Height, :Weight ) );"),
            ("Split", "dt << Split( Split By( :G ), Split( :Y ) )", "Pivot long data into wide columns.", "Current Data Table() << Split( Split By( :Sex ), Split( :Height ) );"),
            ("Join", "dt1 << Join( With( dt2 ), By Matching Columns( :ID = :ID ) )", "Combine two tables by matching key columns.", "dt1 << Join( With( dt2 ), By Matching Columns( :ID = :ID ) );"),
            ("Query Builder", "SELECT cols FROM table WHERE expr GROUP BY g ORDER BY c", "Visual SQL-style query over local QingFeng tables.", "SELECT :Sex, MEAN(:Height) FROM table GROUP BY :Sex;"),
        )
            push!(entries, Dict{String,Any}("category" => "Table Ops", "name" => nm, "syntax" => syn, "description" => desc, "example" => ex))
        end
    end

    if category in ("all", "script")
        for (nm, syn, desc, ex) in (
            ("Open", "Open( \"path/to/file.csv\" )", "Open a CSV, XLSX, .qf, or sample data table.", "dt = Open( \"examples/demo.csv\" );"),
            ("New Table", "New Table( \"Title\", Add Rows( 10 ), New Column( \"X\" ) )", "Create a new in-memory data table.", "dt = New Table( \"Demo\", Add Rows( 5 ), New Column( \"X\", Values( [1,2,3,4,5] ) ) );"),
            ("Current Data Table", "Current Data Table()", "Return a reference to the active session data table.", "dt = Current Data Table(); Show( N Rows( dt ) );"),
            ("For", "For( i = 1, i <= 10, i++, ... )", "Loop while condition holds.", "For( i = 1, i <= 5, i++, Print( i ) );"),
            ("If", "If( cond, thenExpr, elseExpr )", "Conditional branch evaluation.", "If( N Rows() > 10, Print( \"Large\" ), Print( \"Small\" ) );"),
            ("Function", "f = Function( {x, y}, x + y )", "Define a user function in QFScript.", "sq = Function( {x}, x * x ); Show( sq( 7 ) );"),
            ("BayesianOptimization", "BayesianOptimization( Y( :Y ), X( :X1, :X2 ) )", "Run Gaussian Process / Turing.jl Bayesian Optimization.", "BayesianOptimization( Y( :Yield ), X( :Temp, :Time ) );"),
        )
            push!(entries, Dict{String,Any}("category" => "Script Commands", "name" => nm, "syntax" => syn, "description" => desc, "example" => ex))
        end
    end

    if !isempty(query)
        filter!(e -> occursin(query, lowercase(e["name"])) ||
                     occursin(query, lowercase(e["category"])) ||
                     occursin(query, lowercase(e["description"])), entries)
    end
    total = length(entries)
    limit = _desktop_integer(request, "limit"; default = 200, min = 1, max = 500)
    return Dict{String,Any}(
        "total" => total,
        "items" => entries[1:min(total, limit)],
        "categories" => ["All", "Platforms", "Formula Functions", "Table Ops", "Script Commands"],
    )
end

# Edit > Debug Script (statement-by-statement debugger) -----------------------

function _split_script_statements(source::AbstractString)
    stmts = String[]
    buf = IOBuffer()
    depth_paren = 0; depth_brack = 0; depth_brace = 0
    in_str = false; escaped = false
    for ch in source
        if in_str
            write(buf, ch)
            if escaped
                escaped = false
            elseif ch == '\\'
                escaped = true
            elseif ch == '"'
                in_str = false
            end
            continue
        end
        if ch == '"'
            in_str = true
            write(buf, ch)
        elseif ch == '('
            depth_paren += 1; write(buf, ch)
        elseif ch == ')'
            depth_paren = max(0, depth_paren - 1); write(buf, ch)
        elseif ch == '['
            depth_brack += 1; write(buf, ch)
        elseif ch == ']'
            depth_brack = max(0, depth_brack - 1); write(buf, ch)
        elseif ch == '{'
            depth_brace += 1; write(buf, ch)
        elseif ch == '}'
            depth_brace = max(0, depth_brace - 1); write(buf, ch)
        elseif ch == ';' && depth_paren == 0 && depth_brack == 0 && depth_brace == 0
            s = strip(String(take!(buf)))
            !isempty(s) && push!(stmts, s)
        else
            write(buf, ch)
        end
    end
    tail = strip(String(take!(buf)))
    !isempty(tail) && push!(stmts, tail)
    return stmts
end

function _op_debug_script_step(request::DesktopObject, ::String)
    source = _desktop_string(request, "source"; default = "", empty = true)
    step_index = _desktop_integer(request, "step"; default = 0, min = 0)
    stmts = _split_script_statements(source)
    if step_index == 0 || isempty(stmts)
        return Dict{String,Any}(
            "statements" => stmts,
            "step" => 0,
            "total" => length(stmts),
            "output" => "",
            "error" => "",
            "table_rows" => SESSION[].table === nothing ? 0 : n_rows(SESSION[].table),
            "table_cols" => SESSION[].table === nothing ? 0 : n_cols(SESSION[].table),
            "has_report" => LAST_REPORT[] !== nothing,
        )
    end
    n_run = min(step_index, length(stmts))
    prefix = join(stmts[1:n_run], ";\n") * ";"
    out_buf = IOBuffer()
    err_text = ""
    env = ScriptEnv(; out = out_buf)
    res_val = nothing
    try
        res_val = run_script(prefix; env = env, table = SESSION[].table)
    catch err
        err_text = sprint(showerror, err)
    end
    out_text = String(take!(out_buf))
    dt = env.table === nothing ? SESSION[].table : env.table
    vars = [Dict{String,Any}("name" => string(k), "value" => first(string(v), 80))
            for (k, v) in sort!(collect(env.globals); by = first)]
    return Dict{String,Any}(
        "statements" => stmts,
        "step" => n_run,
        "total" => length(stmts),
        "current_statement" => stmts[n_run],
        "output" => out_text,
        "result" => res_val === nothing ? "" : first(string(res_val), 120),
        "error" => err_text,
        "variables" => vars,
        "table_rows" => dt === nothing ? 0 : n_rows(dt),
        "table_cols" => dt === nothing ? 0 : n_cols(dt),
        "has_report" => (res_val isa AnalysisReport) || LAST_REPORT[] !== nothing,
    )
end

# Window > Combine Windows... & Move to/from Project... -----------------------

function _op_combine_windows(request::DesktopObject, ::String)
    title = strip(_desktop_string(request, "title"; default = "Combined View"))
    path = strip(_desktop_string(request, "path"; default = "", empty = true))
    include_data = _desktop_boolean(request, "include_data"; default = true)
    include_report = _desktop_boolean(request, "include_report"; default = true)
    include_script = _desktop_boolean(request, "include_script"; default = true)
    nodes = ReportNode[]
    if include_data && SESSION[].table !== nothing
        dt = SESSION[].table
        push!(nodes, OutlineNode("Data Table: $(dt.name)", ReportNode[
            TextNode("Rows: $(n_rows(dt)), Columns: $(n_cols(dt))\nColumns: " * join(column_names(dt), ", "))
        ]))
    end
    if include_report && LAST_REPORT[] !== nothing
        rep = LAST_REPORT[]
        push!(nodes, OutlineNode("Report: $(rep.root.text)", ReportNode[TextNode(render_text(rep))]))
    end
    if include_script && !isempty(SESSION[].script)
        push!(nodes, OutlineNode("Session Script", ReportNode[TextNode(join(SESSION[].script, "\n"))]))
    end
    isempty(nodes) && throw(ArgumentError("Select at least one open window with content to combine."))
    j = _doc_call(:Journal, title, nodes)
    saved_path = ""
    if !isempty(path)
        saved_path = abspath(expanduser(url_to_path(path)))
        mkpath(dirname(saved_path))
        _doc_call(:save_journal, j, saved_path)
    end
    return Dict{String,Any}(
        "title" => title,
        "sections" => length(nodes),
        "path" => saved_path,
        "preview" => _doc_call(:journal_text, j),
    )
end

function _op_move_to_project(request::DesktopObject, ::String)
    path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
    action = lowercase(strip(_desktop_string(request, "action"; default = "add")))
    proj_name = strip(_desktop_string(request, "name"; default = "QingFeng Project"))
    include_table = _desktop_boolean(request, "include_table"; default = true)
    include_script = _desktop_boolean(request, "include_script"; default = true)
    p = if isfile(path)
        _doc_call(:load_project, path)
    else
        _doc_call(:Project; name = proj_name)
    end
    added = String[]
    if action == "add"
        if include_table && SESSION[].table !== nothing
            tpath = isempty(SESSION[].source) ? SESSION[].table.name : SESSION[].source
            _doc_call(:add_table!, p, tpath; name = SESSION[].table.name)
            push!(added, "Table: $(SESSION[].table.name)")
        end
        if include_script && !isempty(SESSION[].script)
            append!(p.extra_script, SESSION[].script)
            push!(added, "Session Script ($(length(SESSION[].script)) lines)")
        end
    elseif action == "remove" && SESSION[].table !== nothing
        tname = SESSION[].table.name
        filter!(t -> t.name != tname, p.tables)
    end
    mkpath(dirname(path))
    _doc_call(:save_project, p, path)
    return Dict{String,Any}(
        "path" => path,
        "name" => p.name,
        "tables" => length(p.tables),
        "added" => added,
    )
end

# Help > Sample Data Folder ---------------------------------------------------

function _op_sample_folder_info(::DesktopObject, ::String)
    root = normpath(joinpath(@__DIR__, ".."))
    dirs = String[joinpath(root, d) for d in _SAMPLE_DIRS if isdir(joinpath(root, d))]
    samples = qf_samples()
    return Dict{String,Any}(
        "primary_directory" => isempty(dirs) ? root : first(dirs),
        "directories" => dirs,
        "count" => length(samples),
        "samples" => samples,
    )
end
