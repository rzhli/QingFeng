using Test, QingFeng, QFCore, QFData, QFScript, QFStats

@testset "Column badge properties and graph reference lines" begin
    table = DataTable("Measurements"; columns = [Column("Mass", [6.1, 7.2, 8.5, 7.9])],
        metadata = Dict("desktop_columns" => Dict("Mass" => Dict("format" => "Best 10"))))
    QingFeng.SESSION[] = Session(table, "Measurements", String[])
    generation = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]
    edit(changes) = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "column_menu", "action" => "attributes",
        "columns" => ["Mass"], "table_generation" => generation, "changes" => changes))
    applied = edit(Dict{String,Any}("lsl" => 6.5, "notes" => "weight", "forced_values" => [6.1, 7.2],
        "show_spec_lines" => true, "process_importance" => 2.5, "thousands_separator" => true))
    @test applied["ok"]
    @test applied["snapshot"]["column_options"]["properties"]["Mass"] == ["spec_limits", "notes", "forced_values"]
    @test only(applied["data"]["columns"])["attributes"]["process_importance"] == 2.5
    @test !edit(Dict("forced_values" => ["not numeric"]))["ok"]
    @test !edit(Dict("process_importance" => -1))["ok"]
    @test table.metadata["desktop_columns"]["Mass"]["forced_values"] == [6.1, 7.2]
    @test table[:Mass] == [6.1, 7.2, 8.5, 7.9]
    request = Dict{String,Any}("op" => "control_chart_preview", "platform" => "ControlChart",
        "roles" => Dict("y" => ["Mass"]), "table_generation" => generation)
    preview = QingFeng.desktop_dispatch(request)
    @test preview["data"]["panels"][1]["options"]["lsl"] == 6.5
    @test !haskey(preview["data"]["panels"][2]["options"], "lsl")
    hidden = QingFeng.desktop_dispatch(merge(request, Dict("options" => Dict("show_spec_limits" => false))))
    @test !haskey(hidden["data"]["panels"][1]["options"], "lsl")
    @test table.metadata["desktop_columns"]["Mass"]["show_spec_lines"]
    removed = edit(Dict{String,Any}("lsl" => nothing, "forced_values" => Float64[]))
    @test removed["snapshot"]["column_options"]["properties"]["Mass"] == ["notes"]
    attributes = only(removed["data"]["columns"])["attributes"]
    @test !haskey(attributes, "show_spec_lines") && !haskey(attributes, "process_importance")
    @test attributes["thousands_separator"]
    @test attributes["format"] == "Best 10"
    @test !edit(Dict("process_importance" => 1.0))["ok"]
    rename(old, new, changes) = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "column_menu", "action" => "attributes",
        "columns" => [old], "name" => new, "table_generation" => generation, "changes" => changes))
    @test rename("Mass", "Weight", Dict("name_locked" => true))["ok"]
    @test !rename("Weight", "Mass", Dict())["ok"]
    @test startswith(QingFeng.qf_rename_column("Weight", "Mass"), "Error")
    @test rename("Weight", "Mass", Dict("name_locked" => false))["ok"]
    @test occursin("Renamed", QingFeng.qf_rename_column("Mass", "Weight"))
    @test table.metadata["desktop_columns"]["Weight"]["thousands_separator"]
end

@testset "Column triangle data operations and document history" begin
    table=DataTable("Columns";columns=[Column("x",[1.0,2.0,3.0]),Column("g",["a","b","a"]),
        Column("calculated",[2.0,4.0,6.0];properties=[Formula(":x * 2")])])
    QingFeng.SESSION[]=Session(table,"columns",String[])
    QingFeng._desktop_clear_report!()
    dispatch(op;kw...)=QingFeng.desktop_dispatch(QingFeng._desktop_native(Dict{String,Any}("op"=>op,(String(k)=>v for (k,v) in kw)...)))
    generation=dispatch("refresh")["snapshot"]["table_generation"]
    function call(action;columns=["x"],kw...)
        reply=dispatch("column_menu";table_generation=generation,action,columns,kw...)
        reply["ok"] || println("Column action ",action,": ",reply["error"])
        flush(stdout)
        reply
    end
    @test call("read")["ok"]
    @test call("role";role="x")["ok"]
    @test call("flag";flag="hidden")["snapshot"]["column_options"]["attributes"]["x"]["hidden"]
    @test call("flag";flag="hidden")["ok"]
    @test call("group";columns=["x","g"],name="Inputs")["ok"]
    @test call("collapse_groups")["snapshot"]["column_options"]["groups"]["Inputs"]["collapsed"]
    @test call("expand_groups")["ok"]
    @test call("ungroup";columns=["x","g"])["ok"]
    @test call("attributes";changes=Dict("units"=>"kg","lsl"=>0,"usl"=>5,"format"=>"Fixed Dec 2"))["ok"]
    @test get_property(column(table,"x"),Units).text=="kg"
    @test call("rename";mappings=[Dict("from"=>"x","to"=>"温度 A")])["ok"]
    @test evaluate_formula(table,string(get_property(column(table,"calculated"),Formula).expr))==[2,4,6]
    @test call("reorder";columns=String[],order="reverse")["ok"]
    @test column_names(table)==["calculated","g","温度 A"]
    @test call("reorder";columns=String[],order="original")["ok"]
    @test column_names(table)==["温度 A","g","calculated"]
    @test call("bins";columns=["温度 A"],bins=2)["ok"]
    @test call("indicator";columns=["g"])["ok"]
    @test table[Symbol("g a")]==[1,0,1]
    @test call("combine";columns=["温度 A","g"],name="combined",separator="-")["ok"]
    @test table[:combined]==["1.0-a","2.0-b","3.0-a"]
    @test call("text";columns=["温度 A"])["ok"]
    @test call("labels_to_codes";columns=["g"])["ok"]
    @test call("codes_to_labels";columns=["g Code"])["ok"]
    @test table[Symbol("g Code Label")]==["a","b","a"]
    @test call("recode";columns=["g"],mappings=[Dict("from"=>"a","to"=>"A")])["ok"]
    @test table[:g]==["A","b","A"]
    before=deepcopy(table);script=copy(QingFeng.SESSION[].script)
    @test !call("attributes";columns=["g"],changes=Dict("data_type"=>"Numeric"))["ok"]
    @test table[:g]==before[:g] && QingFeng.SESSION[].script==script
    @test !call("rename";columns=["g"],mappings=[Dict("from"=>"g","to"=>"calculated")])["ok"]
    @test table[:g]==before[:g]
    @test dispatch("table_options";table_generation=generation,action="undo")["ok"]
    @test table[:g]==["a","b","a"]
    @test dispatch("table_options";table_generation=generation,action="redo")["ok"]
    @test table[:g]==["A","b","A"]
    @test dispatch("table_options";table_generation=generation,action="set",key="locked",value=true)["ok"]
    @test !call("reorder";columns=String[],order="reverse")["ok"]
    @test dispatch("table_options";table_generation=generation,action="set",key="locked",value=false)["ok"]
    mktempdir() do dir
        file=joinpath(dir,"columns.qf")
        @test dispatch("save";path=file)["ok"]
        @test dispatch("open";path=file)["ok"]
        @test QingFeng.SESSION[].table.metadata["desktop_columns"]["温度 A"]["role"]=="x"
    end
end

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Column Info no-op preserves document, reports and history" begin
        table = DataTable("Column Info"; columns = [
            Column("Block", ["1", "2", "1"]),
            Column("x", [1.0, 2.0, 3.0]; properties = [Notes(""), Units(""), SpecLimits()]),
            Column("calculated", [2.0, 4.0, 6.0]; properties = [Formula(":x * 2")]),
        ], metadata = Dict("desktop_columns" => Dict("x" => Dict("format" => ""))))
        QingFeng.SESSION[] = Session(table, "column info", ["Existing script"])
        QingFeng._desktop_clear_report!()
        dispatch(op; kw...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
            Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kw)...)))
        generation = dispatch("refresh")["snapshot"]["table_generation"]
        call(name; kw...) = dispatch("column_menu"; table_generation = generation,
            action = "attributes", columns = [name], kw...)
        report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep report.")]))
        QingFeng.LAST_REPORT[] = report
        QingFeng._DESKTOP_PLOT_REPORT[] = report
        before = QingFeng._desktop_table_script(table)
        columns_before = table.columns
        metadata_before = table.metadata
        script_before = copy(QingFeng.SESSION[].script)
        for (name, dtype, modeling) in (("Block", "Character", "Nominal"), ("x", "Numeric", "Continuous"))
            changes = Dict("data_type" => dtype, "modeling" => modeling, "units" => "", "notes" => "",
                "lsl" => nothing, "usl" => nothing, "target" => nothing, "format" => "")
            for reply in (call(name; name, changes), call(name; changes = Dict()))
                @test reply["ok"] && !reply["data"]["changed"]
                @test isempty(reply["data"]["renamed"])
                @test only(reply["data"]["columns"])["name"] == name
                @test !reply["snapshot"]["table_options"]["can_undo"]
                @test QingFeng._desktop_table_script(table) == before
                @test table.columns === columns_before && table.metadata === metadata_before
                @test QingFeng.SESSION[].script == script_before
                @test QingFeng.LAST_REPORT[] === report && QingFeng._DESKTOP_PLOT_REPORT[] === report
                @test isempty(QingFeng._DESKTOP_UNDO) && isempty(QingFeng._DESKTOP_REDO)
            end
        end
        @test column(table, "Block").data_type == :Character
        @test column(table, "Block").modeling_type == :Nominal
        @test isempty(column(table, "Block").properties)
        @test !haskey(table.metadata["desktop_columns"], "Block")

        @test call("Block"; changes = Dict("notes" => "Applied"))["ok"]
        @test dispatch("table_options"; table_generation = generation, action = "undo")["ok"]
        @test isempty(QingFeng._DESKTOP_UNDO) && length(QingFeng._DESKTOP_REDO) == 1
        @test !call("Block"; name = "Block", changes = Dict("notes" => ""))["data"]["changed"]
        @test isempty(QingFeng._DESKTOP_UNDO) && length(QingFeng._DESKTOP_REDO) == 1
        @test dispatch("table_options"; table_generation = generation, action = "redo")["ok"]
        @test get_property(column(table, "Block"), Notes).text == "Applied"
    end

    @testset "Column Info atomically renames Unicode formulas and applies repeatedly" begin
        oldname = "温度 A"
        first_name = "温度 \"入口\" 🧪"
        final_name = "入口温度（℃）"
        formula = "If( " * QFData._colref(oldname) * " > 0, " * script_string(oldname) * ", \"zero\" )"
        table = DataTable("Column Info Apply"; columns = [
            Column(oldname, [1.0, 2.0, 3.0]),
            Column("label", fill(oldname, 3); properties = [Formula(formula)]),
            Column("Block", ["1", "2", "1"]),
        ], metadata = Dict(
            "desktop_columns" => Dict(oldname => Dict("role" => "x", "hidden" => true)),
            "desktop_column_original_order" => [oldname, "label", "Block"],
            "desktop_filter_views" => [Dict("name" => "Saved", "terms" => [Dict("column" => oldname)])]))
        QingFeng.SESSION[] = Session(table, "column info", String[])
        QingFeng._desktop_clear_report!()
        dispatch(op; kw...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
            Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kw)...)))
        generation = dispatch("refresh")["snapshot"]["table_generation"]
        apply(source; kw...) = dispatch("column_menu"; table_generation = generation,
            action = "attributes", columns = [source], kw...)
        first_changes = Dict("units" => "°C", "notes" => "入口测量", "lsl" => 0,
            "usl" => 10, "target" => 5, "format" => "Fixed Dec 2")
        applied = apply(oldname; name = first_name, changes = first_changes)
        @test applied["ok"] && applied["data"]["changed"]
        @test applied["data"]["renamed"] == Dict(oldname => first_name)
        info = only(applied["data"]["columns"])
        @test info["name"] == first_name && info["units"] == "°C" && info["notes"] == "入口测量"
        @test (info["lsl"], info["usl"], info["target"]) == (0, 10, 5)
        @test info["attributes"]["format"] == "Fixed Dec 2"
        @test info["attributes"]["role"] == "x" && info["attributes"]["hidden"]
        @test !has_column(table, oldname) && table[first_name] == [1, 2, 3]
        @test length(QingFeng._DESKTOP_UNDO) == 1 && length(QingFeng.SESSION[].script) == 1
        @test table.metadata["desktop_column_original_order"][1] == first_name
        @test table.metadata["desktop_filter_views"][1]["terms"][1]["column"] == first_name
        @test !haskey(table.metadata["desktop_columns"], oldname)
        renamed_formula = string(get_property(column(table, "label"), Formula).expr)
        @test occursin(QFData._colref(first_name), renamed_formula)
        @test occursin(script_string(oldname), renamed_formula)
        @test evaluate_formula(table, renamed_formula) == fill(oldname, 3)
        @test table["label"] == fill(oldname, 3)

        repeated = apply(info["name"]; name = info["name"], changes = first_changes)
        @test repeated["ok"] && !repeated["data"]["changed"]
        @test length(QingFeng._DESKTOP_UNDO) == 1 && length(QingFeng.SESSION[].script) == 1
        second = apply(only(repeated["data"]["columns"])["name"]; name = final_name,
            changes = Dict("notes" => "已复核", "modeling" => "Ordinal"))
        @test second["ok"] && second["data"]["renamed"] == Dict(first_name => final_name)
        @test only(second["data"]["columns"])["name"] == final_name
        @test column(table, final_name).modeling_type == :Ordinal
        @test get_property(column(table, final_name), Notes).text == "已复核"
        @test length(QingFeng._DESKTOP_UNDO) == 2 && length(QingFeng.SESSION[].script) == 2
        @test dispatch("table_options"; table_generation = generation, action = "undo")["ok"]
        @test has_column(table, first_name) && get_property(column(table, first_name), Notes).text == "入口测量"
        @test dispatch("table_options"; table_generation = generation, action = "redo")["ok"]
        @test has_column(table, final_name) && get_property(column(table, final_name), Notes).text == "已复核"

        mktempdir() do dir
            path = joinpath(dir, "column-info.qf")
            @test dispatch("save"; path)["ok"]
            @test dispatch("open"; path)["ok"]
            restored = QingFeng.SESSION[].table
            @test column_names(restored) == [final_name, "label", "Block"]
            @test get_property(column(restored, final_name), Units).text == "°C"
            @test get_property(column(restored, final_name), Notes).text == "已复核"
            @test get_property(column(restored, final_name), SpecLimits).target == 5
            @test restored.metadata["desktop_columns"][final_name]["format"] == "Fixed Dec 2"
            @test restored.metadata["desktop_filter_views"][1]["terms"][1]["column"] == final_name
            @test evaluate_formula(restored, string(get_property(column(restored, "label"), Formula).expr)) == fill(oldname, 3)
            @test column(restored, "Block").data_type == :Character && column(restored, "Block").modeling_type == :Nominal
            generation = dispatch("refresh")["snapshot"]["table_generation"]
            @test !apply(final_name; name = final_name, changes = Dict("notes" => "已复核"))["data"]["changed"]
            cleared = apply(final_name; changes = Dict("units" => "", "notes" => "", "lsl" => nothing,
                "usl" => nothing, "target" => nothing, "format" => ""))
            @test cleared["ok"] && cleared["data"]["changed"]
            @test all(T -> !has_property(column(restored, final_name), T), (Units, Notes, SpecLimits))
            @test !haskey(restored.metadata["desktop_columns"][final_name], "format")
        end
    end

    @testset "Column rename preserves saved filter and evaluation references" begin
        criteria = Dict("column" => "Block", "values" => ["v:Block"], "search" => "Block")
        setup = Dict("factors" => [Dict("name" => "Temperature", "low" => 1, "high" => 3)],
            "block" => "Block", "model" => "main")
        unrelated = Dict("column" => "Block", "name" => "Temperature", "block" => "Block")
        table = DataTable("Saved column references"; columns = [
            Column("Temperature", [1.0, 2.0, 3.0]),
            Column("Block", ["Block", "Temperature", "Block"]),
            Column("calculated", [2.0, 4.0, 6.0]; properties = [Formula(":Temperature * 2")]),
        ], metadata = Dict(
            "desktop_filter_views" => [Dict("name" => "Block", "terms" => [deepcopy(criteria)])],
            "desktop_data_filter" => Dict("terms" => [deepcopy(criteria)]),
            "existing_design_evaluation" => deepcopy(setup), "unrelated" => deepcopy(unrelated)))
        QingFeng.SESSION[] = Session(table, "saved references", String[])
        QingFeng._desktop_clear_report!()
        dispatch(op; kw...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
            Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kw)...)))
        generation = dispatch("refresh")["snapshot"]["table_generation"]
        apply(source; kw...) = dispatch("column_menu"; table_generation = generation,
            action = "attributes", columns = [source], kw...)

        before = deepcopy(table.metadata)
        failed = apply("Temperature"; name = "温度", changes = Dict("data_type" => "Character", "modeling" => "Nominal"))
        @test !failed["ok"]
        @test table.metadata == before && column_names(table) == ["Temperature", "Block", "calculated"]
        @test isempty(QingFeng._DESKTOP_UNDO) && isempty(QingFeng.SESSION[].script)

        @test apply("Block"; name = "区组")["ok"]
        @test table.metadata["desktop_data_filter"]["terms"][1] == merge(criteria, Dict("column" => "区组"))
        @test table.metadata["desktop_filter_views"][1] == Dict("name" => "Block", "terms" => [merge(criteria, Dict("column" => "区组"))])
        @test table.metadata["existing_design_evaluation"] == merge(setup, Dict("block" => "区组"))
        @test table["区组"] == ["Block", "Temperature", "Block"]
        @test column(table, "区组").data_type == :Character && column(table, "区组").modeling_type == :Nominal
        @test table.metadata["unrelated"] == unrelated
        preview = dispatch("data_filter"; table_generation = generation, action = "read")
        @test preview["ok"] && preview["data"]["matching_rows"] == [1, 3]
        @test preview["data"]["config"]["terms"][1]["column"] == "区组"
        @test dispatch("evaluate_design_source"; table_generation = generation)["data"]["saved_setup"]["block"] == "区组"

        @test apply("Temperature"; name = "温度")["ok"]
        renamed_setup = table.metadata["existing_design_evaluation"]
        @test renamed_setup["factors"] == [Dict("name" => "温度", "low" => 1, "high" => 3)]
        @test renamed_setup["block"] == "区组" && table.metadata["unrelated"] == unrelated
        @test table["区组"] == ["Block", "Temperature", "Block"]
        @test dispatch("table_options"; table_generation = generation, action = "undo")["ok"]
        @test table.metadata["existing_design_evaluation"]["factors"] == setup["factors"]
        @test table.metadata["existing_design_evaluation"]["block"] == "区组"
        @test dispatch("table_options"; table_generation = generation, action = "redo")["ok"]
        @test table.metadata["existing_design_evaluation"]["factors"][1]["name"] == "温度"
        mktempdir() do dir
            path = joinpath(dir, "saved-references.qf")
            @test dispatch("save"; path)["ok"]
            @test dispatch("open"; path)["ok"]
            generation = dispatch("refresh")["snapshot"]["table_generation"]
            restored = QingFeng.SESSION[].table
            @test restored.metadata["existing_design_evaluation"] == renamed_setup
            @test restored.metadata["desktop_data_filter"]["terms"][1] == merge(criteria, Dict("column" => "区组"))
            @test restored.metadata["unrelated"] == unrelated
            preview = dispatch("data_filter"; table_generation = generation, action = "read")
            @test preview["ok"] && preview["data"]["matching_rows"] == [1, 3]
            source = dispatch("evaluate_design_source"; table_generation = generation)
            @test source["ok"] && source["data"]["saved_setup"] == renamed_setup
        end
    end

    @testset "Column Info validation failures leave the entire transaction untouched" begin
        table = DataTable("Column Info failures"; columns = [
            Column("Block", ["1", "invalid", "2"]), Column("other", [1.0, 2.0, 3.0]),
            Column("calculated", [2.0, 4.0, 6.0]; properties = [Formula(":other * 2")]),
        ])
        QingFeng.SESSION[] = Session(table, "column info", ["Existing script"])
        QingFeng._desktop_clear_report!()
        dispatch(op; kw...) = QingFeng.desktop_dispatch(QingFeng._desktop_native(
            Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kw)...)))
        generation = dispatch("refresh")["snapshot"]["table_generation"]
        report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep report.")]))
        QingFeng.LAST_REPORT[] = report
        QingFeng._DESKTOP_PLOT_REPORT[] = report
        before = QingFeng._desktop_table_script(table)
        invalid_requests = [
            Dict("columns" => ["Block"], "name" => "Renamed", "changes" => Dict("data_type" => "Numeric", "notes" => "Lost")),
            Dict("columns" => ["Block"], "name" => "other", "changes" => Dict("units" => "kg")),
            Dict("columns" => ["Block"], "name" => " \t", "changes" => Dict("notes" => "Lost")),
            Dict("columns" => ["Block", "other"], "name" => "Renamed", "changes" => Dict("notes" => "Lost")),
            Dict("columns" => ["other"], "name" => "Renamed", "changes" => Dict("lsl" => 5, "usl" => 1)),
            Dict("columns" => ["other"], "name" => "Renamed", "changes" => Dict("target" => Inf)),
            Dict("columns" => ["Block"], "name" => "Renamed", "changes" => Dict("modeling" => "Continuous")),
            Dict("columns" => ["other", "Block"], "changes" => Dict("data_type" => "Numeric", "notes" => "Lost")),
            # Storage conversion succeeds, but the dependent formula cannot multiply text.
            Dict("columns" => ["other"], "name" => "Renamed", "changes" => Dict("data_type" => "Character", "modeling" => "Nominal")),
        ]
        for request in invalid_requests
            reply = dispatch("column_menu"; table_generation = generation, action = "attributes",
                (Symbol(k) => v for (k,v) in request)...)
            @test !reply["ok"]
            @test QingFeng._desktop_table_script(table) == before
            @test QingFeng.SESSION[].script == ["Existing script"]
            @test isempty(QingFeng._DESKTOP_UNDO) && isempty(QingFeng._DESKTOP_REDO)
            @test QingFeng.LAST_REPORT[] === report && QingFeng._DESKTOP_PLOT_REPORT[] === report
        end
    end
end

@testset "Table controls, compressed persistence and reproducible copies" begin
    table=DataTable("Options";columns=[Column("x",[1.0,2.0]),Column("y",[2.0,4.0];properties=[Formula(":x * 2")])])
    QingFeng.SESSION[]=Session(table,"options",String[])
    QingFeng._desktop_clear_report!()
    dispatch(op;kw...)=QingFeng.desktop_dispatch(QingFeng._desktop_native(Dict{String,Any}("op"=>op,(String(k)=>v for (k,v) in kw)...)))
    generation=dispatch("refresh")["snapshot"]["table_generation"]
    option(action;kw...)=dispatch("table_options";table_generation=generation,action,kw...)
    @test option("set";key="suppress_formulas",value=true)["ok"]
    @test dispatch("set_cell";row=1,column="x",value="5")["ok"]
    @test table[:y]==[2,4]
    @test option("rerun_formulas")["ok"]
    @test table[:y]==[10,4] && table.metadata["suppress_formulas"]
    @test option("set";key="compress",value=true)["ok"]
    for with_data in (true,false)
        reply=option("copy_script";data=with_data)
        @test reply["ok"]
        copied=Base.include_string(Module(gensym(:TableCopy)),reply["data"]["script"])
        @test n_rows(copied)==(with_data ? 2 : 0)
        @test column_names(copied)==["x","y"]
        @test get_property(column(copied,"y"),Formula).expr==":x * 2"
        @test copied.metadata==table.metadata
    end
    mktempdir() do dir
        path=joinpath(dir,"compressed.qf")
        @test dispatch("save";path)["ok"]
        restored=load_table(path)
        @test restored[:y]==[10,4] && restored.metadata["compress"]
    end
    @test option("set";key="locked",value=true)["ok"]
    @test !dispatch("set_cell";row=1,column="x",value="9")["ok"]
    @test table[:x]==[5,2]
    @test option("set";key="locked",value=false)["ok"]
    @test option("set";key="disable_undo",value=true)["ok"]
    @test !option("undo")["ok"]
    @test dispatch("set_cell";row=1,column="x",value="7")["ok"]
    @test !option("undo")["ok"]
end

@testset "Value, coding, design-role and response-limit column properties" begin
    dt = DataTable("Props"; columns = [
        Column("g", ["b", "a", "c", "a", "b", "c", "a", "b"]),
        Column("x", [10.0, 20, 10, 20, 15, 15, 10, 20]),
        Column("y", [1.0, 2.1, 2.9, 4.2, 2.4, 3.6, 1.2, 2.2])])
    QingFeng.SESSION[] = Session(dt, "props", String[])
    send(columns, changes) = QingFeng._desktop_column_menu(Dict{String,Any}("action" => "attributes",
        "columns" => columns, "changes" => changes, "table_generation" => QingFeng._desktop_snapshot()["table_generation"]))
    r = send(["g"], Dict{String,Any}("value_order" => ["c", "b", "a"], "value_labels" => Dict("a" => "Alpha", "b" => " "),
        "value_colors" => Dict("a" => "#FF0000"), "design_role" => "Blocking"))
    @test r["changed"]
    info = r["columns"][1]
    @test info["value_order"] == ["c", "b", "a"] && info["value_labels"] == Dict("a" => "Alpha")
    @test info["value_colors"] == Dict("a" => "#FF0000") && info["design_role"] == "Blocking"
    @test !send(["g"], Dict{String,Any}("value_order" => ["c", "b", "a"], "design_role" => "Blocking"))["changed"]
    r = send(["x"], Dict{String,Any}("coding" => [10, 20]))
    @test r["columns"][1]["coding"] == [10.0, 20.0]
    r = send(["y"], Dict{String,Any}("response_limits" => Dict("goal" => "Maximize", "lower" => 1, "upper" => 4, "importance" => 1)))
    @test r["columns"][1]["response_limits"]["middle"] === nothing && r["columns"][1]["response_limits"]["upper"] == 4.0
    before = deepcopy(dt)
    @test_throws ArgumentError send(["x"], Dict{String,Any}("coding" => [20, 10]))
    @test_throws ArgumentError send(["g"], Dict{String,Any}("coding" => [0, 1]))
    @test_throws ArgumentError send(["g"], Dict{String,Any}("design_role" => "Factor"))
    @test_throws ArgumentError send(["g"], Dict{String,Any}("value_colors" => Dict("a" => "red")))
    @test_throws ArgumentError send(["y"], Dict{String,Any}("response_limits" => Dict("goal" => "Maximize", "lower" => 5, "upper" => 4)))
    @test all(QFData.property_to_dict.(a.properties) == QFData.property_to_dict.(b.properties) for (a, b) in zip(dt.columns, before.columns))

    # Value Order sets the nominal level order (last level is the dropped one);
    # Coding puts the continuous column on its -1..+1 scale and labels the term.
    fit = QFStats.fit_model(dt, :y, ["g", "x"])
    @test fit.terms == ["Intercept", "g[c]", "g[b]", "x(10,20)"]
    plain = deepcopy(dt)
    for c in plain.columns; empty!(c.properties); end
    reference = QFStats.fit_model(plain, :y, ["g", "x"])
    @test reference.terms == ["Intercept", "g[a]", "g[b]", "x"]
    @test fit.rsquare ≈ reference.rsquare
    @test fit.estimate[4] ≈ 5 * reference.estimate[4]        # half-range 5 per coded unit
    @test QFStats.predict(fit, dt) ≈ QFStats.predict(reference, plain)

    # Properties survive the native file and removal clears them.
    path = joinpath(mktempdir(), "props.qf")
    save_table(dt, path)
    back = load_table(path)
    @test get_property(column(back, "x"), Coding) == Coding(10, 20)
    @test get_property(column(back, "g"), DesignRole).role == "Blocking"
    @test get_property(column(back, "g"), ValueOrder).order == ["c", "b", "a"]
    @test get_property(column(back, "y"), ResponseLimits).goal == "Maximize"
    send(["x"], Dict{String,Any}("coding" => nothing))
    send(["g"], Dict{String,Any}("value_order" => String[], "value_labels" => Dict(), "value_colors" => Dict(), "design_role" => ""))
    send(["y"], Dict{String,Any}("response_limits" => nothing))
    @test all(c -> isempty(c.properties), dt.columns)

    let author_path = joinpath(@__DIR__, "..", "examples", "bioprocess-timing", "author-day14.jmp")
        if isfile(author_path)
            author = read_jmp(author_path)
            @test get_property(column(author, "Block"), DesignRole).role == "Blocking"
            @test get_property(column(author, "Block"), ValueOrder).order == ["0", "1", "2", "Validation"]
            @test get_property(column(author, "Pred Formula Lactate_pd"), Notes).text == "Prediction Formula"
        end
    end
end
