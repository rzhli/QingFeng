# Column triangle commands. Mutations are staged so validation, conversion and
# formula errors leave both the document and its recorded script untouched.
const _DESKTOP_COLUMN_FLAGS = ("label", "frozen", "hidden", "excluded", "marker")
const _DESKTOP_COLUMN_ROLES = ("none", "x", "y", "weight", "freq", "validation")

function _desktop_column_property_ids(col, attr::AbstractDict; imported_formula::Bool = false)
    ids = String[]
    has_property(col, Coding) && push!(ids, "coding")
    has_property(col, DesignRole) && push!(ids, "design_role")
    !isempty(string(get(attr, "factor_changes", ""))) && push!(ids, "factor_changes")
    has_property(col, Units) && push!(ids, "units")
    has_property(col, ResponseLimits) && push!(ids, "response_limits")
    has_property(col, SpecLimits) && push!(ids, "spec_limits")
    (has_property(col, Formula) || imported_formula) && push!(ids, "formula")
    has_property(col, ValueLabels) && push!(ids, "value_labels")
    has_property(col, ValueOrder) && push!(ids, "value_order")
    has_property(col, ValueColors) && push!(ids, "value_colors")
    has_property(col, Notes) && push!(ids, "notes")
    forced = get(attr, "forced_values", nothing)
    forced isa AbstractVector && !isempty(forced) && push!(ids, "forced_values")
    return ids
end

function _desktop_column_menu_snapshot()
    table = SESSION[].table
    table === nothing && return Dict("attributes"=>Dict(), "groups"=>Dict(), "group_order"=>String[], "properties"=>Dict(), "formula_columns"=>Dict{String,Bool}(), "cell_colors"=>Dict())
    names = Set(column_names(table))
    attrs = get(table.metadata, "desktop_columns", Dict())
    imported_formulas = _desktop_imported_formula_map(table)
    props = Dict{String,Vector{String}}()
    formula_cols = Dict{String,Bool}()
    for c in table.columns
        imp = haskey(imported_formulas, c.name)
        if has_property(c, Formula) || imp
            formula_cols[c.name] = true
        end
        p = _desktop_column_property_ids(c, get(attrs, c.name, Dict()); imported_formula = imp)
        isempty(p) || (props[c.name] = p)
    end
    group_order = String[string(g) for g in get(table.metadata, "desktop_column_group_order", String[])]
    return Dict("attributes"=>Dict(k=>v for (k,v) in attrs if k in names),
        "groups"=>get(table.metadata, "desktop_column_groups", Dict()),
        "group_order"=>group_order,
        "properties"=>props,
        "formula_columns"=>formula_cols,
        "cell_colors"=>get(table.metadata, "desktop_cell_colors", Dict{String,String}()))
end

function _desktop_column_names(table, request; all=false)
    names = _desktop_names(request, "columns"; default=all ? column_names(table) : String[])
    isempty(names) && throw(ArgumentError("Select at least one column."))
    foreach(name -> column(table, name), names)
    return names
end

function _desktop_column_levels(col)
    counts = Dict{String,Int}()
    for value in col.data
        key = _desktop_level_key(value)
        counts[key] = get(counts, key, 0) + 1
    end
    ordered = sort!(collect(keys(counts)))
    [Dict("key"=>key, "value"=>key == "m:" ? "" : key[3:end],
        "missing"=>key == "m:", "count"=>counts[key]) for key in ordered[1:min(end, 1000)]]
end

function _desktop_column_info(table, names)
    attrs = get(table.metadata, "desktop_columns", Dict())
    [begin
        col = column(table, name)
        units = get_property(col, Units); notes = get_property(col, Notes)
        limits = get_property(col, SpecLimits); formula = get_property(col, Formula)
        labels = get_property(col, ValueLabels)
        Dict("name"=>name, "data_type"=>string(col.data_type), "modeling"=>string(col.modeling_type),
            "units"=>units === nothing ? "" : units.text, "notes"=>notes === nothing ? "" : notes.text,
            "lsl"=>limits === nothing ? nothing : limits.lsl, "usl"=>limits === nothing ? nothing : limits.usl,
            "target"=>limits === nothing ? nothing : limits.target,
            "formula"=>formula === nothing ? "" : string(formula.expr), "rows"=>length(col.data),
            "missing"=>count(ismissing, col.data), "levels"=>_desktop_column_levels(col),
            "attributes"=>get(attrs, name, Dict()), "value_labels"=>labels === nothing ? Dict() : labels.labels,
            "value_order"=>(p = get_property(col, ValueOrder); p === nothing ? String[] : p.order),
            "value_colors"=>(p = get_property(col, ValueColors); p === nothing ? Dict() : p.colors),
            "coding"=>(p = get_property(col, Coding); p === nothing ? nothing : [p.low, p.high]),
            "design_role"=>(p = get_property(col, DesignRole); p === nothing ? "" : p.role),
            "response_limits"=>(p = get_property(col, ResponseLimits); p === nothing ? nothing :
                Dict("goal"=>p.goal, "lower"=>p.lower, "middle"=>p.middle, "upper"=>p.upper, "importance"=>p.importance)))
    end for name in names]
end

_desktop_column_without_formula(c) = ColumnProperty[p for p in c.properties if !(p isa Formula)]

function _desktop_column_storage(values, dtype::Symbol, name)
    if dtype === :Numeric
        function numeric(value)
            if ismissing(value) || value isa AbstractString && isempty(strip(value))
                missing
            elseif value isa Real
                Float64(value)
            else
                parsed = tryparse(Float64, strip(string(value)))
                parsed === nothing && throw(ArgumentError("'$(value)' is not numeric in column '$name'."))
                parsed
            end
        end
        return Union{Missing,Float64}[numeric(value) for value in values]
    elseif dtype === :Character
        return Union{Missing,String}[ismissing(value) ? missing : string(value) for value in values]
    end
    throw(ArgumentError("Choose Numeric or Character storage."))
end

function _desktop_column_unique(table, wanted::String)
    base = isempty(strip(wanted)) ? "Column" : wanted
    name = base; suffix = 2
    while has_column(table, name)
        name = "$base $suffix"; suffix += 1
    end
    name
end

# Serialize the parsed formula tree when renaming references. This avoids text
# replacement inside quoted strings and handles simultaneous name swaps.
function _desktop_column_formula_text(node, renames)
    node === missing && return "."
    node isa AbstractString && return script_string(node)
    node isa Symbol && return String(node)
    node isa Real && return string(node)
    node isa Expr || throw(ArgumentError("Unsupported formula expression."))
    emit(x) = _desktop_column_formula_text(x, renames)
    node.head === :col && return QFData._colref(get(renames, String(node.args[1]), String(node.args[1])))
    node.head === :list && return "{" * join(emit.(node.args), ", ") * "}"
    node.head === :block && return "(" * join(emit.(node.args), "; ") * ")"
    node.head === :index && return emit(node.args[1]) * "[" * join(emit.(node.args[2:end]), ", ") * "]"
    if node.head === :call
        head = node.args[1]; args = node.args[2:end]
        infix = Dict(:assign=>"=", :or=>"|", :and=>"&", :equal=>"==", :notequal=>"!=",
            :less=>"<", :lessorequal=>"<=", :greater=>">", :greaterorequal=>">=", :concat=>"||",
            :add=>"+", :subtract=>"-", :multiply=>"*", :divide=>"/", :power=>"^")
        if haskey(infix, head) && length(args) == 2
            return "(" * emit(args[1]) * " " * infix[head] * " " * emit(args[2]) * ")"
        elseif head in (:minus, :not) && length(args) == 1
            return (head === :minus ? "-" : "!") * "(" * emit(args[1]) * ")"
        end
        return QFData._display_name(head) * "(" * join(emit.(args), ", ") * ")"
    end
    throw(ArgumentError("Unsupported formula expression."))
end

function _desktop_column_rename!(table, renames; original_table = table)
    all(name -> has_column(table, name), keys(renames)) || throw(ArgumentError("A renamed column no longer exists."))
    newnames = [get(renames, c.name, c.name) for c in table.columns]
    all(name -> !isempty(strip(name)), newnames) || throw(ArgumentError("Column names cannot be empty."))
    allunique(newnames) || throw(ArgumentError("Column names must be unique."))
    attrs = get(table.metadata, "desktop_columns", Dict{String,Any}())
    previous_attrs = get(original_table.metadata, "desktop_columns", Dict{String,Any}())
    for (name, target) in renames
        name != target && get(get(previous_attrs, name, Dict()), "name_locked", false) === true &&
            get(get(attrs, name, Dict()), "name_locked", false) === true &&
            throw(ArgumentError("Unlock the column name '$name' in Column Info before renaming it."))
    end
    table.metadata["desktop_columns"] = Dict(get(renames, k, k)=>v for (k,v) in attrs)
    original = get(table.metadata, "desktop_column_original_order", column_names(table))
    table.metadata["desktop_column_original_order"] = [get(renames, name, name) for name in original]
    table.columns = [begin
        props = ColumnProperty[p isa Formula ? Formula(_desktop_column_formula_text(parse_formula(string(p.expr)), renames)) : p for p in c.properties]
        Column(get(renames,c.name,c.name), c.data, c.modeling_type, c.data_type, props)
    end for c in table.columns]
    # Update only the documented column-reference fields. Filter levels,
    # searches, display names and unrelated metadata remain literal strings.
    function rename_reference!(record, key)
        record isa AbstractDict || return
        old = get(record,key,nothing)
        old isa AbstractString && haskey(renames,old) && (record[key] = renames[old])
    end
    for view in get(table.metadata, "desktop_filter_views", Any[]), term in get(view,"terms",Any[])
        rename_reference!(term,"column")
    end
    filter = get(table.metadata,"desktop_data_filter",nothing)
    if filter isa AbstractDict
        for term in get(filter,"terms",Any[])
            rename_reference!(term,"column")
        end
    end
    evaluation = get(table.metadata,"existing_design_evaluation",nothing)
    if evaluation isa AbstractDict
        for factor in get(evaluation,"factors",Any[])
            rename_reference!(factor,"name")
        end
        rename_reference!(evaluation,"block")
    end
    model = get(table.metadata,"desktop_fit_model",nothing)
    if model isa AbstractDict
        original_script = _desktop_fit_model_script(model)
        for key in ("y","by")
            haskey(model,key) && (model[key] = [get(renames,name,name) for name in model[key]])
        end
        haskey(model,"effects") && (model["effects"] = [[get(renames,name,name) for name in terms] for terms in model["effects"]])
        index = findfirst(s->s.name=="Model" && s.source==original_script,table.table_scripts)
        index === nothing || (table.table_scripts[index]=TableScript("Model",_desktop_fit_model_script(model)))
    end
end

function _desktop_column_menu(request)
    table = _desktop_current_table(request)
    action = _desktop_string(request, "action"; default="read")
    if action == "read"
        names = _desktop_column_names(table, request; all=true)
        return Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[], "action"=>action,
            "columns"=>_desktop_column_info(table,names), "changed"=>false)
    end
    action in ("flag","role","attributes","reorder","group","ungroup","expand_groups","collapse_groups",
        "clear_colors","recode","rename","promote","promote_append","demote","compress","text",
        "indicator","combine","bins","text_match","labels_to_codes","codes_to_labels") ||
        throw(ArgumentError("Unknown column action '$action'."))
    needs_names = !(action in ("expand_groups","collapse_groups","reorder"))
    names = needs_names ? _desktop_column_names(table,request) : _desktop_names(request,"columns";default=String[])
    foreach(name -> column(table,name), names)
    staged = deepcopy(table)
    attrs = Dict{String,Any}(name => Dict{String,Any}(properties)
        for (name, properties) in get(staged.metadata, "desktop_columns", Dict()))
    staged.metadata["desktop_columns"] = attrs
    groups = get!(staged.metadata,"desktop_column_groups",Dict{String,Any}())
    attr(name) = get!(attrs,name,Dict{String,Any}())
    statements = String[]
    created = String[]
    renames = Dict{String,String}()
    changed = true
    recalculate = false
    if action == "flag"
        flag = _desktop_string(request,"flag")
        flag in _DESKTOP_COLUMN_FLAGS || throw(ArgumentError("Unknown column flag."))
        enabled = _desktop_boolean(request,"enabled";default=!all(get(attr(name),flag,false) === true for name in names))
        for name in names; attr(name)[flag] = enabled; end
    elseif action == "role"
        role = _desktop_string(request,"role")
        role in _DESKTOP_COLUMN_ROLES || throw(ArgumentError("Unknown preselected role."))
        for name in names; attr(name)["role"] = role; end
    elseif action == "attributes"
        changes = get(request,"changes",Dict())
        changes isa AbstractDict || throw(ArgumentError("Invalid column attributes."))
        all(k->k in ("data_type","modeling","units","notes","lsl","usl","target","format","value_labels",
                "value_order","value_colors","coding","design_role","response_limits","forced_values",
                "show_spec_lines","process_importance","name_locked","thousands_separator"),keys(changes)) ||
            throw(ArgumentError("Unknown column attribute."))
        if haskey(request,"name")
            length(names)==1 || throw(ArgumentError("Rename one column at a time in Column Info."))
            target = _desktop_string(request,"name")
            target == names[1] || (renames[names[1]] = target)
        end
        changed = !isempty(renames)
        for name in names
            i = findfirst(c->c.name==name,staged.columns); c = staged.columns[i]
            dtype = Symbol(_desktop_string(changes,"data_type";default=string(c.data_type)))
            dtype in (:Numeric,:Character) || throw(ArgumentError("Choose Numeric or Character storage."))
            mt = Symbol(_desktop_string(changes,"modeling";default=string(c.modeling_type)))
            mt in QFData.MODELING_TYPES || throw(ArgumentError("Unknown modeling type."))
            dtype === :Character && mt === :Continuous && throw(ArgumentError("Character columns cannot use continuous modeling."))
            changed |= dtype != c.data_type || mt != c.modeling_type
            data = dtype == c.data_type ? c.data : _desktop_column_storage(c.data,dtype,name)
            c = Column(name,data,mt,dtype,c.properties)
            # An absent property and its empty editor value have the same
            # meaning. Preserve untouched properties, including their order.
            for (key,T) in (("units",Units),("notes",Notes))
                haskey(changes,key) || continue
                value = _desktop_string(changes,key;empty=true)
                old = get_property(c,T)
                value == (old === nothing ? "" : old.text) && continue
                props = ColumnProperty[p for p in c.properties if !(p isa T)]
                isempty(value) || push!(props,T(value))
                c = Column(c.name,c.data,c.modeling_type,c.data_type,props)
                changed = true
            end
            if any(k->haskey(changes,k),("lsl","usl","target"))
                old = get_property(c,SpecLimits)
                limit(k,previous) = begin
                    value=get(changes,k,previous)
                    value === nothing && return nothing
                    value isa Real && !(value isa Bool) && isfinite(value) || throw(ArgumentError("Specification limits must be finite numbers."))
                    Float64(value)
                end
                lsl=limit("lsl",old === nothing ? nothing : old.lsl)
                usl=limit("usl",old === nothing ? nothing : old.usl)
                target=limit("target",old === nothing ? nothing : old.target)
                lsl !== nothing && usl !== nothing && lsl>usl && throw(ArgumentError("Lower specification limit exceeds upper limit."))
                previous = old === nothing ? (nothing,nothing,nothing) : (old.lsl,old.usl,old.target)
                if (lsl,usl,target) != previous
                    props = ColumnProperty[p for p in c.properties if !(p isa SpecLimits)]
                    all(isnothing,(lsl,usl,target)) || push!(props,SpecLimits(;lsl,usl,target))
                    c = Column(c.name,c.data,c.modeling_type,c.data_type,props)
                    changed = true
                end
            end
            # Each of these replaces the whole property; an empty value removes it.
            function replace_property!(T, property)
                old = get_property(c,T)
                old == property && return
                old !== nothing && property !== nothing && T <: Union{ValueLabels,ValueColors,ValueOrder,ResponseLimits} &&
                    all(getfield(old,f) == getfield(property,f) for f in fieldnames(T)) && return
                props = ColumnProperty[p for p in c.properties if !(p isa T)]
                property === nothing || push!(props,property)
                c = Column(c.name,c.data,c.modeling_type,c.data_type,props)
                changed = true
            end
            strings(value,what) = value isa AbstractDict && all(v->v isa AbstractString,Base.values(value)) ?
                Dict{String,String}(string(k)=>String(v) for (k,v) in value) :
                throw(ArgumentError("$what must map levels to text."))
            if haskey(changes,"value_labels")
                labels = strings(changes["value_labels"],"Value labels")
                filter!(kv->!isempty(strip(kv.second)),labels)
                replace_property!(ValueLabels,isempty(labels) ? nothing : ValueLabels(labels))
            end
            if haskey(changes,"value_colors")
                colors = strings(changes["value_colors"],"Value colors")
                filter!(kv->!isempty(kv.second),colors)
                all(v->occursin(r"^#[0-9A-Fa-f]{6}$",v),Base.values(colors)) || throw(ArgumentError("Value colors must be #RRGGBB."))
                replace_property!(ValueColors,isempty(colors) ? nothing : ValueColors(colors))
            end
            if haskey(changes,"value_order")
                order = changes["value_order"]
                order isa AbstractVector && all(v->v isa AbstractString,order) && allunique(order) ||
                    throw(ArgumentError("Value order must be a list of distinct levels."))
                replace_property!(ValueOrder,isempty(order) ? nothing : ValueOrder(String.(order)))
            end
            if haskey(changes,"coding")
                coding = changes["coding"]
                if coding === nothing
                    replace_property!(Coding,nothing)
                else
                    dtype === :Numeric || throw(ArgumentError("Coding needs a numeric column."))
                    coding isa AbstractVector && length(coding)==2 && all(v->v isa Real && !(v isa Bool),coding) ||
                        throw(ArgumentError("Coding needs a low and a high value."))
                    replace_property!(Coding,Coding(coding[1],coding[2]))
                end
            end
            if haskey(changes,"design_role")
                role = _desktop_string(changes,"design_role";empty=true)
                replace_property!(DesignRole,isempty(role) ? nothing : DesignRole(role))
            end
            if haskey(changes,"response_limits")
                limits = changes["response_limits"]
                if limits === nothing
                    replace_property!(ResponseLimits,nothing)
                else
                    limits isa AbstractDict || throw(ArgumentError("Invalid response limits."))
                    dtype === :Numeric || throw(ArgumentError("Response limits need a numeric column."))
                    number(k) = (v = get(limits,k,nothing); v === nothing ? nothing :
                        v isa Real && !(v isa Bool) ? Float64(v) : throw(ArgumentError("Response limits must be numbers.")))
                    replace_property!(ResponseLimits,ResponseLimits(goal=_desktop_string(limits,"goal";default="Maximize"),
                        lower=number("lower"),middle=number("middle"),upper=number("upper"),importance=number("importance")))
                end
            end
            if !has_property(c, SpecLimits) && (get(changes, "show_spec_lines", false) === true ||
                    get(changes, "process_importance", nothing) !== nothing)
                throw(ArgumentError("Enter a specification limit or target before setting graph reference lines or process importance."))
            end
            for key in ("format", "forced_values", "show_spec_lines", "process_importance", "name_locked", "thousands_separator")
                clear_spec = key in ("show_spec_lines", "process_importance") && !has_property(c, SpecLimits)
                haskey(changes, key) || clear_spec || continue
                value = if clear_spec
                    nothing
                elseif key == "format"
                    text = _desktop_string(changes, key; empty=true)
                    isempty(text) ? nothing : text
                elseif key == "forced_values"
                    values = changes[key]
                    values isa AbstractVector || throw(ArgumentError("Forced values must be a list."))
                    if dtype === :Numeric
                        all(value -> value isa Real && !(value isa Bool) && isfinite(value), values) ||
                            throw(ArgumentError("Enter finite numeric forced values."))
                    else
                        all(value -> value isa AbstractString, values) || throw(ArgumentError("Enter text forced values."))
                    end
                    isempty(values) ? nothing : collect(values)
                elseif key == "process_importance"
                    importance = changes[key]
                    importance === nothing || (importance isa Real && !(importance isa Bool) && isfinite(importance) && importance >= 0) ||
                        throw(ArgumentError("Process importance must be a nonnegative number."))
                    importance
                else
                    _desktop_boolean(changes, key) ? true : nothing
                end
                previous = get(get(attrs, name, Dict()), key, nothing)
                if !isequal(value, previous) && !(key == "format" && value === nothing && previous == "")
                    value === nothing ? pop!(attr(name), key, nothing) : (attr(name)[key] = value)
                    changed = true
                end
            end
            staged.columns[i]=c
        end
        isempty(renames) || _desktop_column_rename!(staged,renames; original_table = table)
        recalculate=changed
    elseif action == "reorder"
        order = _desktop_string(request,"order")
        get!(staged.metadata,"desktop_column_original_order",column_names(staged))
        if order == "original"
            original=staged.metadata["desktop_column_original_order"]
            sort!(staged.columns;by=c->something(findfirst(==(c.name),original),typemax(Int)))
        elseif order in ("name","data_type","modeling")
            sort!(staged.columns;by=c->order=="name" ? lowercase(c.name) : order=="data_type" ? string(c.data_type) : string(c.modeling_type))
        elseif order == "reverse"
            reverse!(staged.columns)
        elseif order == "move"
            isempty(names) && throw(ArgumentError("Select columns to move."))
            selected=filter(c->c.name in names,staged.columns); rest=filter(c->!(c.name in names),staged.columns)
            placement=_desktop_string(request,"placement";default="last")
            position = if placement == "first"
                0
            elseif placement == "last"
                length(rest)
            elseif placement == "after"
                after=_desktop_string(request,"after")
                i=findfirst(c->c.name==after,rest)
                i === nothing && throw(ArgumentError("Choose an unselected destination column."))
                i
            else
                throw(ArgumentError("Invalid column move destination."))
            end
            staged.columns=vcat(rest[1:position],selected,rest[position+1:end])
        else
            throw(ArgumentError("Unknown column ordering."))
        end
    elseif action == "group"
        group=_desktop_string(request,"name")
        QFData._add_column_group!(staged.metadata, group, names)
    elseif action == "ungroup"
        for name in names; pop!(attr(name),"group",nothing); end
        used=Set(get(a,"group","") for a in Base.values(attrs))
        for group in collect(keys(groups)); group in used || delete!(groups,group); end
        filter!(name -> name in used, get(staged.metadata, "desktop_column_group_order", String[]))
    elseif action in ("expand_groups","collapse_groups")
        for group in Base.values(groups); group["collapsed"]=action=="collapse_groups"; end
    elseif action == "clear_colors"
        for name in names; pop!(attr(name),"cell_colors",nothing); end
    elseif action == "recode"
        length(names)==1 || throw(ArgumentError("Recode one column at a time."))
        source=column(staged,names[1]); has_property(source,Formula) && throw(ArgumentError("Remove the formula before recoding its values."))
        mappings=get(request,"mappings",Any[])
        mappings isa AbstractVector && !isempty(mappings) || throw(ArgumentError("Enter at least one recode mapping."))
        mapped=Dict{String,Any}()
        for mapping in mappings
            from=_desktop_string(mapping,"from";empty=true)
            key=get(mapping,"missing",false) === true ? "m:" : "v:" * from
            haskey(mapped,key) && throw(ArgumentError("Duplicate recode source '$from'."))
            mapped[key]=get(mapping,"to_missing",false) === true ? missing : _desktop_string(mapping,"to";empty=true)
        end
        target=_desktop_string(request,"name";default=source.name)
        dtype=Symbol(_desktop_string(request,"data_type";default=string(source.data_type)))
        values=[get(mapped,_desktop_level_key(v),v) for v in source.data]
        c=Column(target,_desktop_column_storage(values,dtype,target);data_type=dtype,
            modeling_type=dtype==:Character ? :Nominal : source.modeling_type,properties=_desktop_column_without_formula(source))
        if target == source.name
            staged.columns[findfirst(c->c.name==target,staged.columns)] = c
        else
            add_column!(staged,c); push!(created,target)
        end
        recalculate=true
    elseif action == "rename"
        mappings=get(request,"mappings",Any[])
        mappings isa AbstractVector && !isempty(mappings) || throw(ArgumentError("Enter column names."))
        renames=Dict{String,String}()
        for mapping in mappings
            from=_desktop_string(mapping,"from"); to=_desktop_string(mapping,"to")
            from in names || throw(ArgumentError("Column '$from' is not selected."))
            haskey(renames,from) && throw(ArgumentError("Duplicate renamed column."))
            renames[from]=to
        end
        _desktop_column_rename!(staged,renames); recalculate=true
    elseif action in ("promote","promote_append")
        n_rows(staged)>0 || throw(ArgumentError("No first row to promote."))
        renames=Dict{String,String}()
        for name in names
            value=column(staged,name).data[1]
            ismissing(value) && throw(ArgumentError("The first row of '$name' is missing."))
            renames[name]=action=="promote_append" ? name * " " * string(value) : string(value)
        end
        _desktop_column_rename!(staged,renames)
        push!(statements,delete_rows!(staged,[1])); recalculate=true
    elseif action == "demote"
        renames=Dict{String,String}()
        # Reserve each generated name against both existing and new names.
        used=Set(column_names(staged))
        for name in names
            i=1; while "Column $i" in used; i+=1; end
            renames[name]="Column $i"; push!(used,"Column $i")
        end
        # Insert first-row names. Character storage is required for numeric
        # headers; formula columns retain their formula and recalculate.
        oldrows=n_rows(staged)
        staged.columns=[begin
            selected=c.name in names
            data=selected ? vcat(Union{Missing,String}[c.name],_desktop_column_storage(c.data,:Character,c.name)) : vcat(missing,c.data)
            Column(c.name,data,selected ? :Nominal : c.modeling_type,selected ? :Character : c.data_type,
                selected ? _desktop_column_without_formula(c) : c.properties)
        end for c in staged.columns]
        QFData._resize!(staged.row_states,oldrows+1)
        QFData._permute!(staged.row_states,vcat(oldrows+1,collect(1:oldrows)))
        _desktop_column_rename!(staged,renames); recalculate=true
    elseif action == "compress"
        for name in names
            i=findfirst(c->c.name==name,staged.columns); c=staged.columns[i]
            c.data_type==:Numeric || continue
            values=collect(skipmissing(c.data))
            isempty(values) && continue
            if all(v->v isa Real && isfinite(v) && isinteger(v) && typemin(Int64)<=v<=typemax(Int64),values)
                lo,hi=extrema(values)
                T=first(T for T in (Int8,Int16,Int32,Int64) if typemin(T)<=lo && hi<=typemax(T))
                data=Union{Missing,T}[ismissing(v) ? missing : T(v) for v in c.data]
                staged.columns[i]=Column(c.name,data,c.modeling_type,c.data_type,c.properties)
            end
        end
    elseif action in ("text","indicator","combine","bins","text_match","labels_to_codes","codes_to_labels")
        base=_desktop_string(request,"name";default="",empty=true)
        # Empty output names use a unique descriptive default.
        separator=_desktop_string(request,"separator";default=" ",empty=true)
        add(name,data;properties=ColumnProperty[],modeling=nothing) = begin
            target=_desktop_column_unique(staged,name)
            add_column!(staged,Column(target,data;properties,modeling_type=modeling))
            push!(created,target)
        end
        if action == "combine"
            add(isempty(base) ? "Combined" : base,
                Union{Missing,String}[any(ismissing(column(staged,name).data[row]) for name in names) ? missing : join((string(column(staged,name).data[row]) for name in names),separator) for row in 1:n_rows(staged)])
        elseif action == "bins"
            length(names)==1 || throw(ArgumentError("Select one numeric column to bin."))
            source=column(staged,names[1]); source.data_type==:Numeric || throw(ArgumentError("Binning requires numeric data."))
            bins=_desktop_integer(request,"bins";default=5,min=2,max=1000)
            values=Float64[v for v in skipmissing(source.data) if isfinite(v)]
            isempty(values) && throw(ArgumentError("The column has no finite values."))
            lo,hi=extrema(values); lo<hi || throw(ArgumentError("Binning requires at least two distinct values."))
            ref=QFData._colref(source.name); width=(hi-lo)/bins
            formula="If( Is Missing($ref), ., Minimum($bins, Maximum(1, Floor(($ref - ($lo)) / ($width)) + 1)) )"
            data=evaluate_formula(staged,formula)
            add(isempty(base) ? source.name * " Binned" : base,data;properties=[Formula(formula)],modeling=:Ordinal)
        elseif action == "indicator"
            for name in names
                source=column(staged,name); levels=unique(skipmissing(source.data))
                length(levels)<=1000 || throw(ArgumentError("Indicator generation supports at most 1,000 levels per column."))
                for level in levels
                    prefix=isempty(base) ? name : base
                    literal=level isa Real ? string(level) : script_string(string(level))
                    formula="If( Is Missing(" * QFData._colref(name) * "), ., " * QFData._colref(name) * " == $literal )"
                    add(prefix * " " * string(level),evaluate_formula(staged,formula);properties=[Formula(formula)],modeling=:Nominal)
                end
            end
        elseif action == "text_match"
            pattern=_desktop_string(request,"pattern")
            ignore_case=_desktop_boolean(request,"ignore_case";default=true)
            needle=ignore_case ? lowercase(pattern) : pattern
            for name in names
                source=column(staged,name)
                data=Union{Missing,Float64}[ismissing(v) ? missing : Float64(occursin(needle,ignore_case ? lowercase(string(v)) : string(v))) for v in source.data]
                add(isempty(base) ? name * " Match" : base,data;modeling=:Nominal)
            end
        else
            for name in names
                source=column(staged,name)
                if action == "text"
                    data=_desktop_column_storage(source.data,:Character,name)
                    add(isempty(base) ? name * " Text" : base,data)
                elseif action == "labels_to_codes"
                    levels=sort!(unique(string.(collect(skipmissing(source.data)))))
                    codes=Dict(level=>i for (i,level) in enumerate(levels))
                    data=Union{Missing,Float64}[ismissing(v) ? missing : Float64(codes[string(v)]) for v in source.data]
                    labels=ValueLabels(Dict(string(Float64(i))=>level for (i,level) in enumerate(levels)))
                    add(isempty(base) ? name * " Code" : base,data;properties=[labels],modeling=:Nominal)
                else
                    labels=get_property(source,ValueLabels)
                    labels === nothing && throw(ArgumentError("'$name' has no value labels."))
                    data=Union{Missing,String}[ismissing(v) ? missing : get(labels.labels,string(v),string(v)) for v in source.data]
                    add(isempty(base) ? name * " Label" : base,data)
                end
            end
        end
        recalculate=true
    end
    if changed
        recalculate && refresh_formulas!(staged)
        QFData._validate!(staged)
        table.columns=staged.columns; table.row_states=staged.row_states; table.metadata=staged.metadata
        # Data and structural edits invalidate statistics; appearance and role
        # defaults preserve existing reports.
        action in ("flag","role","reorder","group","ungroup","expand_groups","collapse_groups","clear_colors","compress") || _desktop_clear_report!()
        for statement in statements; record!(SESSION[],statement); end
        record!(SESSION[],"// Columns: " * action * " — " * join(names, ", "))
    end
    result = Dict("table_generation"=>_DESKTOP_TABLE_GENERATION[],"action"=>action,"changed"=>changed,
        "created"=>created,"options"=>_desktop_column_menu_snapshot())
    if action == "attributes"
        result["renamed"] = renames
        result["columns"] = _desktop_column_info(table,[get(renames,name,name) for name in names])
    end
    return result
end
