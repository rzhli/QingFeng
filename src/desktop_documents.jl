# Desktop backend for P6 QFDoc documents (Journal, Notebook, Workflow, Project,
# App/Dashboard, Add-In) and P7 QFConnectors PostgreSQL/ODBC/SQLite database open/save.
# Loads QFDoc and QFConnectors lazily on demand so startup latency stays unchanged.

function _doc_call(name::Symbol, args...; kwargs...)
    return _optional_call(:QFDoc, name, args...; kwargs...)
end

const _DESKTOP_JOURNAL = Ref((id = 0, path = "", sources = String[]))

function _desktop_external_journal(path)
    header = "// QingFeng journal"
    return lowercase(splitext(path)[2]) == ".jrn" && isfile(path) &&
        open(io -> String(read(io, sizeof(header))) != header, path)
end

function _desktop_documents(request::AbstractDict, operation::String)
    action = lowercase(strip(_desktop_string(request, "action")))

    if operation == "doc_journal"
        if action == "capture_current"
            report = LAST_REPORT[]
            if report !== nothing
                title = report.root.text
                body = render_text(report)
                return Dict{String,Any}("section_title" => title, "text" => body)
            elseif SESSION[].table !== nothing
                dt = SESSION[].table
                return Dict{String,Any}(
                    "section_title" => "Data Table: $(dt.name)",
                    "text" => "$(dt.name): $(n_rows(dt)) rows x $(n_cols(dt)) columns\nColumns: " *
                              join(column_names(dt), ", "),
                )
            else
                throw(ArgumentError("No open report or data table to add to the journal."))
            end
        elseif action == "open_table"
            catalog = _DESKTOP_JOURNAL[]
            _desktop_integer(request, "catalog_id") == catalog.id ||
                throw(ArgumentError("The journal changed. Reload it before opening a table."))
            index = _desktop_integer(request, "table"; min = 1, max = length(catalog.sources))
            table = _doc_call(:journal_table, catalog.sources[index])
            table.metadata["source_kind"] = "JMP Journal"
            table.metadata["source_path"] = catalog.path
            SESSION[] = Session(table, table.name, String[])
            _DESKTOP_OFFSET[] = 0
            _desktop_clear_report!()
            return Dict{String,Any}("opened_table" => table.name, "rows" => n_rows(table), "columns" => n_cols(table))
        elseif action == "save"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            _desktop_external_journal(path) &&
                throw(ArgumentError("Save as .qfjrn instead of overwriting an imported journal."))
            title = _desktop_string(request, "title"; default = "Journal")
            raw_items = get(request, "items", Any[])
            nodes = ReportNode[]
            for it in raw_items
                it isa AbstractDict || continue
                h = _desktop_string(it, "title"; default = "Section")
                txt = _desktop_string(it, "text"; default = "", empty = true)
                push!(nodes, OutlineNode(h, ReportNode[TextNode(txt)]))
            end
            j = _doc_call(:Journal, title, nodes)
            _doc_call(:save_journal, j, path)
            return Dict{String,Any}("path" => path, "count" => length(nodes))
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Journal file not found: $path"))
            if _desktop_external_journal(path)
                catalog = _doc_call(:journal_catalog, path)
                catalog_id = _DESKTOP_JOURNAL[].id + 1
                _DESKTOP_JOURNAL[] = (id = catalog_id, path = path, sources = catalog.sources)
                return Dict{String,Any}("path" => path, "title" => splitext(basename(path))[1],
                    "catalog_id" => catalog_id, "entries" => catalog.entries)
            end
            j = _doc_call(:load_journal, path)
            items = Dict{String,Any}[]
            for node in j.items
                if node isa OutlineNode
                    push!(items, Dict("title" => node.text, "text" => render_text(node)))
                else
                    push!(items, Dict("title" => "Item", "text" => render_text(node)))
                end
            end
            return Dict{String,Any}("path" => path, "title" => j.title, "items" => items)
        end

    elseif operation == "doc_notebook"
        if action == "run_all" || action == "export_script" || action == "save"
            title = _desktop_string(request, "title"; default = "Notebook")
            raw_blocks = get(request, "blocks", Any[])
            nb = _doc_call(:Notebook, title, Any[])
            for b in raw_blocks
                b isa AbstractDict || continue
                kind = Symbol(lowercase(strip(_desktop_string(b, "kind"; default = "script"))))
                src = _desktop_string(b, "source"; default = "", empty = true)
                out = _desktop_string(b, "output"; default = "", empty = true)
                _doc_call(:add_block!, nb, kind, src; output = out)
            end
            if action == "run_all"
                env = ScriptEnv()
                _doc_call(:run_all!, nb; env = env, table = SESSION[].table)
                if env.table !== nothing && env.table !== SESSION[].table
                    SESSION[] = Session(env.table, env.table.name, copy(SESSION[].script))
                    _DESKTOP_OFFSET[] = 0
                end
                blocks = [Dict{String,Any}("kind" => string(b.kind), "source" => b.source, "output" => b.output)
                          for b in nb.blocks]
                return Dict{String,Any}("title" => nb.title, "blocks" => blocks, "ran" => count(b -> b.kind === :script || b.kind === :code, nb.blocks))
            elseif action == "export_script"
                return Dict{String,Any}("script" => _doc_call(:notebook_script, nb))
            else
                path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
                _doc_call(:save_notebook, nb, path)
                return Dict{String,Any}("path" => path, "count" => length(nb.blocks))
            end
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Notebook file not found: $path"))
            nb = _doc_call(:load_notebook, path)
            blocks = [Dict{String,Any}("kind" => string(b.kind), "source" => b.source, "output" => b.output)
                      for b in nb.blocks]
            return Dict{String,Any}("path" => path, "title" => nb.title, "blocks" => blocks)
        end

    elseif operation == "doc_workflow"
        if action == "run" || action == "save"
            raw_steps = get(request, "steps", Any[])
            steps = Any[]
            for (i, s) in enumerate(raw_steps)
                s isa AbstractDict || continue
                name = _desktop_string(s, "name"; default = "Step $i")
                code = _desktop_string(s, "script"; default = "", empty = true)
                step = _doc_call(:WorkflowStep, "JSL", name, "", string(i), "", "", 0, code, String[], Any[])
                push!(steps, step)
            end
            wf = _doc_call(:Workflow, true, true, false, false, Any[], Any[], steps, String[])
            if action == "run"
                env = ScriptEnv()
                results = _doc_call(:run_workflow, wf; env = env, table = SESSION[].table)
                if env.table !== nothing && env.table !== SESSION[].table
                    SESSION[] = Session(env.table, env.table.name, copy(SESSION[].script))
                    _DESKTOP_OFFSET[] = 0
                end
                !isempty(results) && last(results) isa AnalysisReport && _record_report!(SESSION[], last(results))
                return Dict{String,Any}("steps_ran" => length(steps), "results" => length(results))
            else
                path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
                _doc_call(:save_workflow, wf, path)
                return Dict{String,Any}("path" => path, "steps" => length(steps))
            end
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Workflow file not found: $path"))
            wf = _doc_call(:load_workflow, path)
            steps = [Dict{String,Any}("name" => s.display_name, "script" => s.script) for s in wf.steps]
            return Dict{String,Any}("path" => path, "steps" => steps)
        end

    elseif operation == "doc_project"
        if action == "save"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            name = _desktop_string(request, "name"; default = "Project")
            raw_tables = get(request, "tables", Any[])
            proj = _doc_call(:Project, name, Any[], nothing, String[], String[])
            for t in raw_tables
                t isa AbstractDict || continue
                tp = _desktop_string(t, "path"; default = "", empty = true)
                isempty(strip(tp)) && continue
                tn = _desktop_string(t, "name"; default = basename(tp))
                _doc_call(:add_table!, proj, tp; name = tn)
            end
            _doc_call(:save_project, proj, path)
            return Dict{String,Any}("path" => path, "tables" => length(proj.tables))
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Project file not found: $path"))
            proj = _doc_call(:load_project, path)
            tables = [Dict{String,Any}("name" => t.name, "path" => t.path) for t in proj.tables]
            return Dict{String,Any}("path" => path, "name" => proj.name, "tables" => tables)
        end

    elseif operation == "doc_app"
        if action == "templates"
            tmpls = _doc_call(:dashboard_templates)
            return Dict{String,Any}("templates" => [Dict{String,Any}("key" => string(t.first), "name" => t.second) for t in tmpls])
        elseif action == "save"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            name = _desktop_string(request, "name"; default = "Application")
            tmpl = strip(_desktop_string(request, "template"; default = "", empty = true))
            desc = _desktop_string(request, "description"; default = "", empty = true)
            app_obj = if !isempty(tmpl)
                _doc_call(:new_dashboard, Symbol(tmpl); name = name)
            else
                _doc_call(:AppSource, name, desc, String[], false, "", Any[], UInt8[], String[])
            end
            isempty(desc) || (app_obj.description = desc)
            _doc_call(:save_app, app_obj, path)
            return Dict{String,Any}("path" => path, "name" => app_obj.name)
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Application file not found: $path"))
            app_obj = _doc_call(:load_app, path)
            return Dict{String,Any}("path" => path, "name" => app_obj.name, "description" => app_obj.description)
        end

    elseif operation == "doc_addin"
        if action == "save"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            id = _desktop_string(request, "id"; default = "org.qingfeng.custom")
            name = _desktop_string(request, "name"; default = "Custom Add-In")
            script = _desktop_string(request, "script"; default = "", empty = true)
            files = Dict{String,Vector{UInt8}}()
            isempty(strip(script)) || (files["run.jsl"] = Vector{UInt8}(codeunits(script)))
            ai = _doc_call(:AddIn, id, name, files)
            _doc_call(:save_addin, ai, path)
            return Dict{String,Any}("path" => path, "id" => ai.id, "name" => ai.name)
        elseif action == "load"
            path = abspath(expanduser(url_to_path(_desktop_string(request, "path"))))
            isfile(path) || throw(ArgumentError("Add-In file not found: $path"))
            ai = _doc_call(:load_addin, path)
            scr = haskey(ai.files, "run.jsl") ? String(copy(ai.files["run.jsl"])) : ""
            return Dict{String,Any}("path" => path, "id" => ai.id, "name" => ai.name, "script" => scr)
        end
    end
    throw(ArgumentError("Unsupported document operation '$operation' / action '$action'."))
end

# ODBC / PostgreSQL / SQLite database open & save connector dialog backend.
function _desktop_db_connector(request::AbstractDict, operation::String)
    driver = lowercase(strip(_desktop_string(request, "driver"; default = "sqlite")))
    driver in ("sqlite", "postgres", "odbc") ||
        throw(ArgumentError("Driver must be 'sqlite', 'postgres' or 'odbc'."))
    spec = _desktop_string(request, "spec")
    user = strip(_desktop_string(request, "user"; default = "", empty = true))
    password = _desktop_string(request, "password"; default = "", empty = true)
    read_timeout = if haskey(request, "read_timeout")
        driver == "postgres" || throw(ArgumentError("read_timeout is only supported for PostgreSQL."))
        _desktop_integer(request, "read_timeout")
    end
    connect_db() = _optional_call(:QFConnectors, :db_connect, Symbol(driver), spec;
                                  user = isempty(user) ? nothing : user,
                                  password = isempty(password) ? nothing : password,
                                  read_timeout)

    if operation == "db_conn_tables"
        if driver == "sqlite"
            path = abspath(expanduser(url_to_path(spec)))
            isfile(path) || throw(ArgumentError("SQLite database file not found: $path"))
            return Dict{String,Any}("tables" => _optional_call(:QFConnectors, :list_sqlite_tables, path))
        else
            conn = connect_db()
            try
                return Dict{String,Any}("tables" => _optional_call(:QFConnectors, :db_tables, conn))
            finally
                _optional_call(:QFConnectors, :db_close, conn)
            end
        end
    elseif operation == "db_conn_open"
        table_name = strip(_desktop_string(request, "table"; default = "", empty = true))
        sql = strip(_desktop_string(request, "sql"; default = "", empty = true))
        dt = if driver == "sqlite"
            path = abspath(expanduser(url_to_path(spec)))
            isfile(path) || throw(ArgumentError("SQLite database file not found: $path"))
            isempty(table_name) && throw(ArgumentError("Choose a SQLite table to open."))
            _optional_call(:QFConnectors, :read_sqlite, path; table = table_name)
        else
            query = !isempty(sql) ? sql :
                    (!isempty(table_name) ? "SELECT * FROM $(table_name)" :
                     throw(ArgumentError("Specify a table name or SQL query.")))
            conn = connect_db()
            try
                _optional_call(:QFConnectors, :db_readtable, conn, query;
                               name = isempty(table_name) ? "Query" : table_name)
            finally
                _optional_call(:QFConnectors, :db_close, conn)
            end
        end
        SESSION[] = Session(dt, dt.name, ["// Opened database table $(dt.name) via $(driver)"])
        _desktop_clear_report!()
        _DESKTOP_OFFSET[] = 0
        return Dict{String,Any}("name" => dt.name, "rows" => n_rows(dt), "cols" => n_cols(dt))
    elseif operation == "db_conn_save"
        dt = require_table(SESSION[])
        table_name = String(strip(_desktop_string(request, "table"; default = dt.name)))
        isempty(table_name) && throw(ArgumentError("Target database table name cannot be empty."))
        if driver == "sqlite"
            path = abspath(expanduser(url_to_path(spec)))
            _optional_call(:QFConnectors, :write_sqlite, dt, path; table = table_name)
            return Dict{String,Any}("path" => path, "table" => table_name, "rows" => n_rows(dt))
        else
            conn = connect_db()
            try
                _optional_call(:QFConnectors, :db_write_table, conn, dt, table_name)
            finally
                _optional_call(:QFConnectors, :db_close, conn)
            end
            return Dict{String,Any}("table" => table_name, "rows" => n_rows(dt))
        end
    end
    throw(ArgumentError("Unknown database connector operation '$operation'."))
end
