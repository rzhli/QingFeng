# Per-table controls exposed by the table-name red triangle.
const _DESKTOP_UNDO_TABLE = Ref{Union{Nothing,DataTable}}(nothing)
const _DESKTOP_UNDO = Any[]
const _DESKTOP_REDO = Any[]

function _desktop_history_sync!()
    table = SESSION[].table
    if table !== _DESKTOP_UNDO_TABLE[]
        empty!(_DESKTOP_UNDO); empty!(_DESKTOP_REDO)
        _DESKTOP_UNDO_TABLE[] = table
    end
end

function _desktop_table_options()
    _desktop_history_sync!()
    table = SESSION[].table
    values = Dict{String,Any}()
    for (key, default) in (("suppress_formulas",false), ("locked",false),
            ("compress",false), ("disable_undo",false), ("header_tags",true),
            ("header_groups",true), ("filter_icons",true))
        values[key] = table === nothing ? default : get(table.metadata, key, default)
    end
    values["can_undo"] = !isempty(_DESKTOP_UNDO) && !values["disable_undo"]
    values["can_redo"] = !isempty(_DESKTOP_REDO) && !values["disable_undo"]
    return values
end

function _desktop_copy_table!(target, source)
    for field in fieldnames(DataTable)
        setfield!(target, field, deepcopy(getfield(source, field)))
    end
end

function _desktop_tracks_change(request, op)
    op in ("set_cell","new_column","add_rows","ensure_rows","ensure_columns",
        "delete_rows","rename_column","delete_columns","cycle_modeling_type",
        "sort_rows","row_state","rows_action","select_row_range","row_filter_apply",
        "table_filter_save","row_statistics_apply","formula_apply") && return true
    op == "fit_model_save" && return true
    op == "fit_model_run" && return get(request,"save_setup",true) === true
    op in ("row_editor","data_filter") && return get(request,"action","read") != "read"
    op == "row_menu" && return !(get(request,"action","") in ("goto","next_selected","previous_selected"))
    op == "column_menu" && return !(get(request,"action","") in ("source","read","info","values"))
    op == "table_options" && return get(request,"action","") in ("set","rerun_formulas") && get(request,"key","") != "disable_undo"
    return false
end

function _desktop_guarded_operation(request, op)
    _desktop_history_sync!()
    table = SESSION[].table
    tracked = table !== nothing && _desktop_tracks_change(request,op)
    if tracked && get(table.metadata,"locked",false)
        # A locked table still permits navigation/selection and unlocking.
        selection = op == "select_row_range" || op == "row_state" && get(request,"kind","")=="select" ||
            op == "rows_action" && get(request,"action","") in ("select_all","clear_select","invert_select") ||
            op == "row_menu" && get(request,"action","") in ("select_all","clear_select","invert_select",
                "select_excluded","select_hidden","select_labeled","matching","matching_any","random","dominant","duplicates")
        options = op == "table_options" && get(request,"action","")=="set"
        selection || options || throw(ArgumentError("The data table is locked. Unlock it from the table menu before editing."))
    end
    before = tracked ? deepcopy(table) : nothing
    script_before = tracked ? copy(SESSION[].script) : String[]
    value = try
        _desktop_operation(request,op)
    catch
        if tracked && op == "select_row_range"
            copyto!(table.row_states.selected, before.row_states.selected)
        elseif tracked
            _desktop_copy_table!(table,before)
            SESSION[].script = script_before
        end
        rethrow()
    end
    if tracked && !get(table.metadata,"disable_undo",false)
        changed = !(value isa AbstractDict) || get(value,"changed",true)
        if changed
            push!(_DESKTOP_UNDO,(before,script_before))
            length(_DESKTOP_UNDO)>20 && popfirst!(_DESKTOP_UNDO)
            empty!(_DESKTOP_REDO)
        end
    end
    return value
end

function _desktop_table_script(table; data=true)
    # Julia expressions preserve names, metadata and strings without a parser
    # interpreting their contents. The result is standalone Julia source.
    io = IOBuffer()
    println(io,"using QFData\n")
    println(io,"table = DataTable(",repr(table.name),"; columns = Column[")
    for c in table.columns
        values = data ? repr(c.data; context=:limit=>false) : string(eltype(c.data),"[]")
        println(io,"    Column(",repr(c.name),", ",values,"; data_type=:",c.data_type,
            ", modeling_type=:",c.modeling_type,", properties=",repr(c.properties;context=:limit=>false),"),")
    end
    println(io,"], table_variables=",repr(table.table_variables;context=:limit=>false),
        ", table_scripts=",repr(table.table_scripts;context=:limit=>false),
        ", metadata=",repr(table.metadata;context=:limit=>false),")")
    if data
        for field in fieldnames(QFData.RowStates)
            println(io,"table.row_states.",field," .= ",repr(collect(getfield(table.row_states,field));context=:limit=>false))
        end
    end
    println(io,"\ntable")
    return String(take!(io))
end

function _desktop_table_option_action(request)
    table = _desktop_current_table(request)
    action = _desktop_string(request,"action")
    if action == "copy_script"
        return Dict("script"=>_desktop_table_script(table;data=_desktop_boolean(request,"data";default=true)),"changed"=>false)
    elseif action == "set"
        key = _desktop_string(request,"key")
        key in ("suppress_formulas","locked","compress","disable_undo","header_tags","header_groups","filter_icons") ||
            throw(ArgumentError("Unknown table setting '$key'."))
        value = _desktop_boolean(request,"value")
        table.metadata[key] = value
        if key == "disable_undo" && value
            empty!(_DESKTOP_UNDO);empty!(_DESKTOP_REDO)
        end
    elseif action == "rerun_formulas"
        staged = deepcopy(table)
        suppressed = get(staged.metadata,"suppress_formulas",false)
        staged.metadata["suppress_formulas"] = false
        refresh_formulas!(staged)
        staged.metadata["suppress_formulas"] = suppressed
        _desktop_copy_table!(table,staged)
        _desktop_clear_report!()
    elseif action in ("undo","redo")
        get(table.metadata,"locked",false) && throw(ArgumentError("Unlock the table before undo or redo."))
        get(table.metadata,"disable_undo",false) && throw(ArgumentError("Undo is disabled for this table."))
        from,to = action=="undo" ? (_DESKTOP_UNDO,_DESKTOP_REDO) : (_DESKTOP_REDO,_DESKTOP_UNDO)
        isempty(from) && throw(ArgumentError("Nothing to $action."))
        push!(to,(deepcopy(table),copy(SESSION[].script)))
        saved,script = pop!(from)
        _desktop_copy_table!(table,saved); SESSION[].script = script
        _desktop_clear_report!()
    else
        throw(ArgumentError("Unknown table action '$action'."))
    end
    return Dict("changed"=>true,"table_options"=>_desktop_table_options())
end
