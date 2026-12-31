"Read a journal's outline and literal New Table buttons without evaluating JSL or inflating pictures."
function journal_catalog(path::AbstractString)
    root, _, _ = _parse_doc(_read_doc_text(path))
    sources = String[]
    function visit!(items, node)
        head = _chead(node)
        if head === :outlinebox
            children = Dict{String,Any}[]
            opened = _arg_at(_first_call(_cargs(node), :open), 1) != 0
            push!(items, Dict("title" => _journal_title(node), "open" => opened, "children" => children))
            foreach(child -> visit!(children, child), _journal_subs(node))
        elseif head in (:listbox, :borderbox, :lineupbox, :ownerbox, :datafiltercontextbox)
            foreach(child -> visit!(items, child), _journal_subs(node))
        elseif head in (:texteditbox, :stringeditbox)
            text = _arg_at(node, 1)
            text isa String && !isempty(strip(text)) && !any(isequal(:hide), _cargs(node)) || return
            clean = strip(replace(text, r"</?[bi]>"i => ""))
            push!(items, Dict("text" => (any(isequal(:bullet), _cargs(node)) ? "• " : "") * clean))
        elseif head === :buttonbox
            source = _arg_at(_first_call(_cargs(node), :scripttext), 1)
            source isa String && occursin(r"^\s*New\s*Table\s*\("i, source) || return
            push!(sources, source)
            push!(items, Dict("title" => _journal_title(node), "table" => length(sources)))
        end
    end
    entries = Dict{String,Any}[]
    foreach(node -> visit!(entries, node), _stmt_list(root))
    isempty(entries) && throw(ArgumentError("No readable journal sections or table buttons."))
    return (; entries, sources)
end

function _journal_fields(source, expected)
    tokens = filter(token -> !(token.kind in (:newline, :eof)), tokenize(source; newlines = true))
    !isempty(tokens) && last(tokens).kind === :semicolon && pop!(tokens)
    length(tokens) >= 3 && first(tokens).kind === :name && normalize_name(first(tokens).text) === expected &&
        tokens[2].kind === :lparen && last(tokens).kind === :rparen ||
        throw(ArgumentError("Expected a single $expected declaration."))
    chars = collect(source)
    fields = String[]
    closes = Symbol[]
    start = tokens[2].pos + 1
    for token in @view tokens[3:end]
        kind = token.kind
        if isempty(closes) && (kind === :comma || token.pos == last(tokens).pos)
            field = strip(String(chars[start:token.pos-1]))
            isempty(field) || push!(fields, field)
            start = token.pos + 1
        elseif kind in (:lparen, :lbrace, :lbracket)
            push!(closes, kind === :lparen ? :rparen : kind === :lbrace ? :rbrace : :rbracket)
        elseif kind in (:rparen, :rbrace, :rbracket)
            !isempty(closes) && pop!(closes) === kind || throw(ArgumentError("Invalid nested declaration."))
        end
    end
    start == last(tokens).pos + 1 || throw(ArgumentError("Incomplete table declaration."))
    return fields
end

function _journal_localize(source)
    occursin("=>", source) || return source
    tokens = filter(token -> token.kind !== :newline, tokenize(source; newlines = true))
    chars = collect(source)
    output = IOBuffer()
    start = 1
    for (index, token) in pairs(tokens)
        token.kind === :lbracket && tokens[index+1].kind === :string || continue
        cursor = index + 1
        english = nothing
        while cursor + 4 <= length(tokens) && tokens[cursor].kind === :string &&
              tokens[cursor+1].text == "=" && tokens[cursor+2].text == ">" && tokens[cursor+3].kind === :string
            tokens[cursor].text == "en" && (english = tokens[cursor+3].text)
            cursor += 4
            tokens[cursor].kind === :comma || break
            cursor += 1
        end
        english === nothing && continue
        tokens[cursor].kind === :rbracket || throw(ArgumentError("Invalid localized journal label."))
        print(output, String(chars[start:token.pos-1]), script_string(english))
        start = tokens[cursor].pos + 1
    end
    print(output, String(chars[start:end]))
    return String(take!(output))
end

function _journal_number(value)
    value isa Real && isfinite(value) && return Float64(value)
    _chead(value) === :minus && length(_cargs(value)) == 1 && _arg_at(value, 1) isa Real &&
        return -Float64(_arg_at(value, 1))
    throw(ArgumentError("Expected a literal numeric value in the journal table."))
end

function _journal_column!(table, source, rows)
    source = _journal_localize(source)
    decl, spans = QFScript.parse_script_spans(source)
    _chead(decl) === :newcolumn || throw(ArgumentError("Invalid New Column declaration."))
    name = _arg_at(decl, 1)
    name isa String || throw(ArgumentError("Expected a literal column name."))
    storage = _arg_at(decl, 2)
    dtype = storage === :numeric ? :Numeric : storage === :character || _chead(storage) === :character ?
        :Character : throw(ArgumentError("Unsupported column type for $name."))
    model = _arg_at(decl, 3)
    model isa String && model in ("Continuous", "Ordinal", "Nominal") ||
        throw(ArgumentError("Unsupported modeling type for $name."))
    args = _cargs(decl)
    values = _arg_at(_first_call(args, :setvalues), 1)
    formula = _first_call(args, :formula)
    raw = if values === nothing && formula !== nothing
        fill(missing, rows)
    elseif values isa Expr && values.head in (:list, :matrix) && length(values.args) == rows
        values.args
    else
        throw(ArgumentError("$name needs exactly $rows literal values."))
    end
    data = if dtype === :Numeric
        Union{Missing,Float64}[ismissing(value) ? missing : _journal_number(value) for value in raw]
    else
        all(value -> ismissing(value) || value isa String, raw) || throw(ArgumentError("Non-text value in $name."))
        Union{Missing,String}[ismissing(value) || isempty(value) ? missing : value for value in raw]
    end
    chars = collect(source)
    body(call) = strip(String(chars[spans[call]]))
    if formula !== nothing
        get!(table.metadata, "cached_formulas", Dict{String,String}())[name] = body(formula)
    end
    attrs = get!(table.metadata, "desktop_columns", Dict{String,Any}())
    attr = get!(attrs, name, Dict{String,Any}())
    any(isequal(:hide), args) && (attr["hidden"] = true)
    format = _first_call(args, :format)
    format === nothing || (attr["format"] = join(string.(_cargs(format)), " "))
    properties = String[]
    for prop in args
        _chead(prop) === :setproperty || continue
        key, value = _arg_at(prop, 1), _arg_at(prop, 2)
        key isa String || continue
        argument = strip(last(split(body(prop), ','; limit = 2)))
        push!(properties, "$key($argument)")
        if key == "Tags" && value isa Expr && value.head === :list
            attr["tags"] = String[tag for tag in value.args if tag isa String]
        elseif key == "Forced Values" && value isa Expr && value.head === :list
            attr["forced_values"] = [item for item in value.args if item isa Real || item isa String]
        end
    end
    add_column!(table, Column(name, data; data_type = dtype, modeling_type = Symbol(model),
                              properties = QFData._jmp_live_properties(properties)))
end

function _journal_group!(table, decl)
    group = _arg_at(decl, 1)
    path = group isa String ? [group] : _chead(group) === :path ? _cargs(group) : Any[]
    !isempty(path) && all(part -> part isa String, path) || throw(ArgumentError("Invalid group name."))
    members = _arg_at(decl, 2)
    if _chead(decl) === :groupcolumns
        members isa Expr && members.head === :col || throw(ArgumentError("Missing first column in group."))
        names = column_names(table)
        start = findfirst(==(members.args[1]), names)
        count = _arg_at(decl, 3)
        start !== nothing && count isa Real && isinteger(count) && 1 <= count <= length(names) - start + 1 ||
            throw(ArgumentError("Invalid column group range."))
        names = names[start:start+Int(count)-1]
        QFData._add_column_group!(table.metadata, first(path), names)
        if length(path) > 1
            for name in names
                table.metadata["desktop_columns"][name]["subgroup"] = join(path[2:end], " / ")
            end
        end
    elseif members isa Expr && members.head === :list && all(item -> item isa String, members.args)
        groups = get!(table.metadata, "desktop_script_groups", Dict{String,Any}[])
        push!(groups, Dict("name" => join(path, " / "), "path" => path, "items" => members.args))
    end
end

function _journal_row_styles!(table, decl)
    states = _arg_at(decl, 1)
    states isa Expr && states.head === :matrix && length(states.args) == n_rows(table) ||
        throw(ArgumentError("Set Row States needs one value per row."))
    for (index, value) in pairs(states.args)
        value isa Real && isinteger(value) && 0 <= value <= 0xffff || continue
        code = Int(value)
        palette = code >> 8
        marker = (code >> 4) & 0x0f
        palette in (3, 4) && (table.row_states.color[index] = palette - 1)
        marker in (5, 8) && (table.row_states.marker[index] = marker == 5 ? 3 : 7)
    end
end

"Import literal columns from one embedded New Table declaration; retain scripts and formulas as text only."
function journal_table(source::AbstractString)
    fields = _journal_fields(source, :newtable)
    length(fields) >= 3 || throw(ArgumentError("Incomplete journal table."))
    name = parse_script(_journal_localize(first(fields)))
    name isa String || throw(ArgumentError("Expected a literal table name."))
    table = DataTable(replace(name, r"\.jmp$"i => ""))
    groups = Expr[]
    rows = nothing
    for field in @view fields[2:end]
        if occursin(r"^New\s*Script\s*\("i, field)
            parts = _journal_fields(field, :newscript)
            length(parts) >= 2 || throw(ArgumentError("Incomplete table script."))
            title = parse_script(_journal_localize(first(parts)))
            title isa String || throw(ArgumentError("Expected a literal script name."))
            push!(table.table_scripts, TableScript(title, join(parts[2:end], ", ")))
        elseif occursin(r"^New\s*Column\s*\("i, field)
            rows !== nothing && rows <= div(10_000_000, n_cols(table) + 1) ||
                throw(ArgumentError("Missing Add Rows or journal table too large."))
            _journal_column!(table, field, rows)
        elseif occursin(r"^(Add\s*Rows|New\s*Table\s*Variable|Group\s*(Columns|Scripts)|Set\s*Row\s*States)\s*\("i, field)
            decl = parse_script(_journal_localize(field))
            head = _chead(decl)
            if head === :addrows
                count = _arg_at(decl, 1)
                rows === nothing && count isa Real && isinteger(count) && 0 <= count <= 10_000_000 ||
                    throw(ArgumentError("Invalid Add Rows declaration."))
                rows = Int(count)
            elseif head === :setrowstates
                _journal_row_styles!(table, decl)
            elseif head === :newtablevariable
                key, value = _arg_at(decl, 1), _arg_at(decl, 2)
                key isa String && (value isa String || value isa Real) && (table.table_variables[key] = value)
            elseif head in (:groupcolumns, :groupscripts)
                push!(groups, decl)
            end
        end
    end
    n_cols(table) > 0 || throw(ArgumentError("No literal data columns found."))
    foreach(group -> _journal_group!(table, group), groups)
    return table
end
