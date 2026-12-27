using Test, QingFeng, QFCore, QFData

doe_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op"=>op, (String(k)=>v for (k,v) in kwargs)...)))

withenv("XDG_CONFIG_HOME"=>mktempdir()) do
    @testset "immediate row growth and range selection" begin
        doe_dispatch("new")
        QingFeng._DESKTOP_LIMIT[]=100  # an earlier suite in the same process may have changed the page size
        old=QingFeng.SESSION[].table
        @test doe_dispatch("ensure_rows"; count=8)["ok"]
        @test n_rows(old)==8 && old === QingFeng.SESSION[].table
        @test all(ismissing,column(old,"Column 1").data)
        @test doe_dispatch("ensure_rows"; count=8)["snapshot"]["page"]["total"]==8
        @test doe_dispatch("ensure_rows"; count=3)["snapshot"]["page"]["total"]==8
        for count in (0,-1,1.5,true,1_000_001)
            @test !doe_dispatch("ensure_rows"; count)["ok"]
        end
        doe_dispatch("row_state"; row=8,kind="hide",on=true)
        @test doe_dispatch("select_row_range"; first=6,last=2)["ok"]
        @test selected_rows(old)==collect(2:6)
        @test doe_dispatch("select_row_range"; first=8,last=8,mode="add")["ok"]
        @test selected_rows(old)==[2,3,4,5,6,8]
        before=copy(old.row_states)
        @test !doe_dispatch("select_row_range"; first=0,last=3)["ok"]
        @test !doe_dispatch("select_row_range"; first=2,last=9)["ok"]
        @test !doe_dispatch("select_row_range"; first=2,last=3,mode="invalid")["ok"]
        @test old.row_states==before
        @test old.row_states.hidden[8]
        @test doe_dispatch("delete_rows"; selected=true)["snapshot"]["page"]["total"]==2
        @test doe_dispatch("ensure_rows"; count=115)["snapshot"]["page"]["offset"]==100
        add_column!(old,Column("Formula",Float64.(1:n_rows(old))))
        set_property!(old,"Formula",Formula(":missing_column + 1"))
        total=n_rows(old)
        @test !doe_dispatch("ensure_rows"; count=116)["ok"]
        @test n_rows(old)==total
    end
    @testset "Custom Design typed workflow" begin
        doe_dispatch("new")
        old=QingFeng.SESSION[].table
        factors=[Dict("name"=>"X1","kind"=>"continuous","low"=>-1,"high"=>1,"units"=>"°C")]
        responses=[Dict("name"=>"Y","goal"=>"maximize","importance"=>"1","units"=>"%")]
        spec=doe_dispatch("custom_design_spec"; factors,responses)
        @test spec["ok"]
        @test spec["data"]["minimum_runs"]==2 && spec["data"]["recommended_runs"]==4
        result=doe_dispatch("custom_design_preview"; factors,responses,runs=4,seed=19,starts=3)
        @test result["ok"]
        @test old === QingFeng.SESSION[].table
        data=result["data"]; id=data["preview_id"]
        @test data["runs"]==4 && data["parameters"]==2
        @test sort(first.(data["rows"]))==["-1.0","-1.0","1.0","1.0"]
        @test data["relative_std_error"] ≈ [0.5,0.5]
        @test data["power"] ≈ [0.2183070748477,0.2183070748477]
        @test data["diagnostics"]["d_efficiency"] ≈ 100
        @test data["diagnostics"]["average_variance"] ≈ 1/3
        @test first(data["variance_profiles"])["y"][51] ≈ 0.25
        @test first(data["variance_profiles"])["y"][1] ≈ 0.5
        @test issorted(data["fds"]["y"])
        updated=doe_dispatch("custom_design_evaluate";preview_id=id,coefficient=2,rmse=1,alpha=0.05)
        @test updated["ok"]
        @test updated["data"]["preview_id"]==id
        @test updated["data"]["rows"]==data["rows"]
        @test updated["data"]["power"][1]>data["power"][1]
        @test !doe_dispatch("custom_design_evaluate";preview_id=id,rmse=0)["ok"]
        @test !doe_dispatch("custom_design_table";preview_id=id+1)["ok"]
        @test old === QingFeng.SESSION[].table
        made=doe_dispatch("custom_design_table"; preview_id=id,run_order="sort_left_to_right",save_x=true,include_order=true)
        @test made["ok"]
        options=made["snapshot"]["column_options"]
        @test made["snapshot"]["table_options"]["header_groups"]
        @test options["group_order"] == ["Factors", "Responses"]
        @test Set(keys(options["attributes"])) == Set(["X1", "Y"])
        @test options["attributes"]["X1"]["group"] == "Factors"
        @test options["attributes"]["Y"]["group"] == "Responses"
        @test all(!options["groups"][name]["collapsed"] for name in options["group_order"])
        table=QingFeng.SESSION[].table
        @test n_rows(table)==4 && n_cols(table)==6
        @test table !== old
        @test column(table,"X1").data==[-1.,-1.,1.,1.]
        @test all(ismissing,column(table,"Y").data)
        @test column(table,"Run Order").data==1:4
        @test [s.name for s in table.table_scripts]==["DOE Dialog","Model"]
        @test occursin("Sort Left to Right",first(table.table_scripts).source)
        @test table.metadata["custom_design_spec"]["responses"][1]["units"]=="%"
        path=joinpath(mktempdir(),"custom.qf")
        @test doe_dispatch("save";path)["ok"]
        reopened=doe_dispatch("open";path)
        @test reopened["ok"]
        @test reopened["snapshot"]["column_options"]["attributes"] == options["attributes"]
        @test column(QingFeng.SESSION[].table,"X1").data==[-1.,-1.,1.,1.]
        @test haskey(QingFeng.SESSION[].table.metadata,"custom_design_spec")
        legacy=deepcopy(table)
        for key in ("desktop_columns", "desktop_column_groups", "desktop_column_group_order")
            delete!(legacy.metadata, key)
        end
        save_table(legacy, path)
        restored=doe_dispatch("open";path)["snapshot"]
        @test restored["column_options"]["attributes"] == options["attributes"]
        @test doe_dispatch("column_menu"; table_generation=restored["table_generation"], action="ungroup", columns=["X1", "Y"])["ok"]
        @test doe_dispatch("save";path)["ok"]
        ungrouped=doe_dispatch("open";path)["snapshot"]["column_options"]
        @test isempty(ungrouped["groups"]) && isempty(ungrouped["group_order"])
        @test !haskey(ungrouped["attributes"]["X1"], "group")
        factors2=vcat(factors,[Dict("name"=>"Batch","kind"=>"categorical","levels"=>["A","B","C"])])
        terms=[[0,0],[1,0],[0,1],[1,1]]
        for criterion in ("d","i")
            mixed=doe_dispatch("custom_design_preview";factors=factors2,responses,terms,runs=12,starts=3,seed=42,criterion,alias_terms=[[2,0]])
            @test mixed["ok"]
            @test mixed["data"]["parameters"]==6
            @test mixed["data"]["alias_names"]==["X1*X1"]
            @test all(row -> row[2] in ("A","B","C"),mixed["data"]["rows"])
        end
        discrete=[Dict("name"=>"Dose","kind"=>"discrete_numeric","levels"=>["1","3","7"])]
        disc=doe_dispatch("custom_design_preview";factors=discrete,runs=6,starts=3)
        @test disc["ok"]
        @test disc["data"]["parameters"]==3
        @test Set(first.(disc["data"]["rows"]))==Set(["1.0","3.0","7.0"])
        # Invalid requests leave both the displayed table and the last successful preview intact.
        preserved=QingFeng.SESSION[].table
        for invalid in (
            (;factors=Any[],runs=4),
            (;factors,responses=[Dict("name"=>"X1")],runs=4),
            (;factors=[merge(factors[1],Dict("high"=>-1))],runs=4),
            (;factors=[merge(factors[1],Dict("changes"=>"hard"))],runs=4),
            (;factors,runs=1), (;factors,runs=true), (;factors,runs=4,starts=0),
            (;factors,runs=4,criterion="invalid"), (;factors,runs=4,terms=[[1]]),
            (;factors,runs=4,terms=Any[Any[0],Any[true]]),
            (;factors=factors2,runs=10,terms=[[0,0],[0,2]]),
            (;factors,runs=4,responses=[Dict("name"=>"Y","importance"=>-1)])
        )
            @test !doe_dispatch("custom_design_preview";invalid...)["ok"]
            @test QingFeng.SESSION[].table === preserved
        end
        without_responses=doe_dispatch("custom_design_table";preview_id=disc["data"]["preview_id"])
        @test without_responses["ok"]
        @test without_responses["snapshot"]["column_options"]["group_order"] == ["Factors"]
        @test column(QingFeng.SESSION[].table,"Dose").modeling_type == :Nominal
    end
end
