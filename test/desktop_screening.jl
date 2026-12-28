using Test, QingFeng, QFStats, QFData, QFCore, QFScript, QFPlatforms
using LinearAlgebra, Random

screen_call(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k,v) in kwargs)...)))

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Exact conference construction and screening fits" begin
        for n in (4, 6, 8, 12, 14, 18, 20, 24, 30, 32, 38)
            C = QFStats._paley_conference(n)
            @test C'C == (n-1)I(n)
            @test all(iszero, diag(C))
            @test all(v -> v in (-1,0,1), C)
        end
        @test QFStats._paley_conference(10) === nothing
        for k in (2, 3, 4, 5, 6, 7, 8)
            fs = [continuous_factor("X$i", -1, 1) for i in 1:k]
            d = definitive_screening_design(fs; seed=11)
            X, _ = model_matrix(d.rows, fs, main_effects_model(k))
            X2, _ = model_matrix(d.rows, fs, vcat([quadratic(i) for i in 1:k], [interaction(i,j) for i in 1:k for j in i+1:k]))
            @test d.info[:orthogonal]
            @test X[:,2:end]'X2 ≈ zeros(k,size(X2,2)) atol=1e-12
            @test X'X == Diagonal(diag(X'X))
        end
        fs = [continuous_factor("X$i", -1, 1) for i in 1:5]
        d = definitive_screening_design(fs; responses=[doe_response("Y")], seed=3)
        names = getfield.(fs,:name)
        values = [3+2r[1]-r[2]+0.8r[1]^2+0.0001i for (i,r) in enumerate(d.rows)]
        column(d.table,"Y").data .= values
        main = fit_definitive_screening(d.table,"Y",names)
        selected = fit_definitive_screening(d.table,"Y",names;method=:bic)
        @test main.fit.n == 13 && main.fit.rank == 6
        @test selected.fit.rmse < 0.002
        @test length(selected.path) >= 2
        @test selected.bic < main.bic
        @test all(diff([step.bic for step in selected.path]) .< 0)
        @test selected.fit.df_error >= 2
        @test selected.fit.rows == collect(1:13)
        square_fit = fit_definitive_screening(d.table,"Y",names;method=:quadratic)
        @test square_fit.fit.rank == 11 && square_fit.fit.df_error == 2
        @test_throws ArgumentError fit_definitive_screening(d.table,"Y",names;method=:invalid)
        @test_throws ArgumentError fit_definitive_screening(d.table,"Y",vcat(names,"Y"))
        @test_throws ArgumentError fit_definitive_screening(d.table,"Y",["X1","X1"])
        # Outliers in excluded rows, missing responses and incomplete factors
        # must use the same row set for every candidate and the final fit.
        d.table.row_states.excluded[1] = true
        column(d.table,"Y").data[1] = 1e6
        column(d.table,"Y").data[2] = missing
        for name in ("X1", "X2")
            index = findfirst(c -> c.name == name, d.table.columns)
            d.table.columns[index] = Column(name, Union{Missing,Float64}[column(d.table,name).data...])
        end
        column(d.table,"X1").data[3] = missing
        masked = fit_definitive_screening(d.table,"Y",names;method=:bic)
        @test masked.fit.rows == collect(4:13) && masked.omitted == 3
        @test d.table.row_states.excluded[1] && column(d.table,"Y").data[1] == 1e6
        # Standard LS against an independently formed selected-model matrix.
        A = hcat(ones(masked.fit.n), [Float64[column(d.table,n).data[i] for i in masked.fit.rows] for n in names]...)
        baseline = fit_definitive_screening(d.table,"Y",names)
        y = Float64[column(d.table,"Y").data[i] for i in baseline.fit.rows]
        @test baseline.fit.fitted ≈ A*(A\y)
        @test_throws ArgumentError fit_definitive_screening(d.table,"Y",names;method=:quadratic)
        column(d.table,"X2").data .= column(d.table,"X1").data
        @test_throws ArgumentError fit_definitive_screening(d.table,"Y",names)
        @test_throws ArgumentError definitive_screening_design(fs;starts=0)
        @test_throws ArgumentError definitive_screening_design(fs;extra_runs=100)
    end
    @testset "Desktop screening preview, table, fit and persistence" begin
        screen_call("new")
        active = QingFeng.SESSION[].table
        factors = [Dict("name" => i==1 ? "温度*℃" : "X$i", "kind"=>"continuous", "low"=>-1, "high"=>1,
            "units" => i==1 ? "℃" : "") for i in 1:5]
        responses = [Dict("name"=>"Y\"响应", "goal"=>"maximize", "units"=>"g/L", "detection_lower"=>"0.1")]
        args = (; factors, responses, seed=17, run_order="randomize")
        spec = screen_call("dsd_spec";args...)
        @test spec["ok"] && first(spec["data"]["orders"]) == 6
        @test first(spec["data"]["runs"]) == 13
        @test QingFeng.SESSION[].table === active
        preview = screen_call("dsd_preview";args...,order=6)
        @test preview["ok"]
        id = preview["data"]["preview_id"]
        @test preview["data"]["orthogonal"] && preview["data"]["rank"] == 6
        @test length(preview["data"]["rows"]) == 13
        @test QingFeng.SESSION[].table === active
        @test !screen_call("dsd_preview";args...,order=10)["ok"]
        @test !screen_call("dsd_table";preview_id=id+1)["ok"]
        @test screen_call("dsd_table";preview_id=id)["ok"]
        table = QingFeng.SESSION[].table
        @test n_rows(table) == 13 && all(ismissing, column(table,"Y\"响应").data)
        @test get_property(column(table,"温度*℃"), DesignRole).role == "Continuous"
        @test get_property(column(table,"温度*℃"), Units).text == "℃"
        @test get_property(column(table,"Y\"响应"), Units).text == "g/L"
        @test table.metadata["definitive_screening_spec"]["responses"][1]["detection_lower"] == "0.1"
        x = column(table,"温度*℃").data
        column(table,"Y\"响应").data .= [2+3x[i]+0.2x[i]^2+0.0001i for i in 1:13]
        model = only(filter(s -> s.name == "Model", table.table_scripts))
        @test occursin("Run()",model.source)
        @test last(run_script(model.source; table)) isa AnalysisReport
        source = screen_call("dsd_fit_source")
        @test source["ok"] && length(source["data"]["factors"]) == 5
        sid = source["data"]["source_id"]
        fitting = (; source_id=sid, response="Y\"响应", factors=[f["name"] for f in factors],method="bic")
        fit = screen_call("dsd_fit";fitting...)
        @test fit["ok"]
        @test fit["data"]["n"] == 13 && fit["data"]["rmse"] < 0.002
        @test occursin("Parameter Estimates",fit["data"]["report_text"])
        @test QingFeng.SESSION[].table === table
        # Editing the same table refits its current values; replacing the table
        # invalidates the column/source token even when names are unchanged.
        column(table,"Y\"响应").data[1] = missing
        fit2 = screen_call("dsd_fit";fitting...)
        @test fit2["ok"] && fit2["data"]["n"] == 12
        path = joinpath(mktempdir(),"screening.qf")
        save_table(table,path)
        restored = load_table(path)
        @test isequal(column(restored,"Y\"响应").data,column(table,"Y\"响应").data)
        @test restored.metadata["definitive_screening"]["orthogonal"]
        @test length(restored.table_scripts) == length(table.table_scripts)
        @test screen_call("open";path)["ok"]
        @test !screen_call("dsd_fit";fitting...)["ok"]
        newer = screen_call("dsd_preview";args...,order=8)
        @test newer["ok"] && newer["data"]["runs"] == 17
        @test !screen_call("dsd_table";preview_id=id)["ok"]
        bad = deepcopy(factors); bad[1]["kind"]="categorical"; bad[1]["levels"]=["a","b"]
        @test !screen_call("dsd_spec";factors=bad,responses)["ok"]
        @test !screen_call("dsd_spec";factors=factors[1:1],responses)["ok"]
    end
end
