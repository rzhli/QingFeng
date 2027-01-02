@testset "Analyze wiring: MatchedPairs, ProcessCapability, ControlChart options, OC Curves, Fit Model personalities" begin
    dt = DataTable("AnalyzeWire"; columns = [
        Column("Before", Float64[10.0, 12.0, 11.5, 13.0, 14.0, 12.5, 11.0, 13.5, 12.2, 11.8]),
        Column("After",  Float64[11.0, 13.2, 12.1, 13.8, 15.1, 13.0, 11.8, 14.2, 12.9, 12.6]),
        Column("Third",  Float64[10.8, 12.9, 11.9, 13.5, 14.8, 12.8, 11.5, 14.0, 12.5, 12.1]),
        Column("Proc",   Float64[10.1, 10.4, 9.8, 10.2, 10.0, 9.9, 10.3, 10.1, 10.0, 10.2];
               properties = ColumnProperty[SpecLimits(lsl = 9.5, target = 10.0, usl = 10.5)]),
        Column("Grp",    String["G1", "G1", "G2", "G2", "G3", "G3", "G4", "G4", "G5", "G5"]),
        Column("Phase",  String["P1", "P1", "P1", "P1", "P1", "P2", "P2", "P2", "P2", "P2"]),
        Column("Def",    Float64[2, 3, 1, 4, 2, 3, 2, 1, 2, 3]),
        Column("Units",  Float64[50, 50, 50, 50, 50, 50, 50, 50, 50, 50]),
        Column("Time",   Float64[5, 8, 12, 15, 20, 25, 30, 35, 40, 45]),
        Column("Cens",   Int64[0, 0, 1, 0, 0, 1, 0, 0, 0, 1]),
        Column("X",      Float64[1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0]),
        Column("Freq",   Int64[1, 1, 2, 1, 1, 1, 2, 1, 1, 1]),
        Column("Cat",    String["Lo", "Lo", "Lo", "Lo", "Lo", "Hi", "Hi", "Hi", "Hi", "Hi"]),
    ])

    @testset "MatchedPairs platform, replay and desktop launch" begin
        @test :MatchedPairs in platform_names()
        rep = run_platform(:MatchedPairs, dt, RoleSpec(y = [:Before, :After, :Third]))
        @test rep.platform === :MatchedPairs
        @test length(rep.root.children) == 3  # 3 choose 2 pairs
        replay = only(run_script(rep.script[1]; table = dt))
        @test replay.platform === :MatchedPairs
        @test length(replay.root.children) == 3

        rep_by = run_platform(:MatchedPairs, dt, RoleSpec(y = [:Before, :After], by = [:Phase], freq = [:Freq]); level = 0.90)
        @test length(rep_by.root.children) == 2
        replay_by = only(run_script(rep_by.script[1]; table = dt))
        @test replay_by.platform === :MatchedPairs

        @test_throws ArgumentError run_platform(:MatchedPairs, dt, RoleSpec(y = [:Before]))
        @test_throws ArgumentError run_platform(:MatchedPairs, dt, RoleSpec(y = [:Before, :Grp]))

        QingFeng.SESSION[] = Session(dt, "AnalyzeWire", String[])
        r = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "MatchedPairs",
            "roles" => Dict("y" => ["Before", "After"]),
            "options" => Dict("alpha" => "0.1"),
        ))
        @test r["ok"]
        @test r["snapshot"]["report"]["platform"] == "MatchedPairs"
        @test !isempty(r["snapshot"]["plot_paths"])
    end

    @testset "ProcessCapability platform, replay and desktop launch" begin
        @test :ProcessCapability in platform_names()
        rep = run_platform(:ProcessCapability, dt, RoleSpec(y = [:Proc]))
        @test rep.platform === :ProcessCapability
        replay = only(run_script(rep.script[1]; table = dt))
        @test replay.platform === :ProcessCapability

        # Column without SpecLimits fails unless manual override is provided.
        @test_throws ArgumentError run_platform(:ProcessCapability, dt, RoleSpec(y = [:Before]))
        rep_ov = run_platform(:ProcessCapability, dt, RoleSpec(y = [:Before]);
                              options = Dict(:lsl => 9.0, :target => 12.0, :usl => 15.0))
        replay_ov = only(run_script(rep_ov.script[1]; table = dt))
        @test replay_ov.platform === :ProcessCapability

        QingFeng.SESSION[] = Session(dt, "AnalyzeWire", String[])
        r1 = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "ProcessCapability",
            "roles" => Dict("y" => ["Proc"]),
            "options" => Dict{String,Any}(),
        ))
        @test r1["ok"]
        @test !isempty(r1["snapshot"]["plot_paths"])

        r2 = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "ProcessCapability",
            "roles" => Dict("y" => ["Before"]),
            "options" => Dict("lsl" => "9", "target" => "12", "usl" => "15", "alpha" => "0.05"),
        ))
        @test r2["ok"]

        r_bad = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "ProcessCapability",
            "roles" => Dict("y" => ["Before"]),
            "options" => Dict{String,Any}(),
        ))
        @test !r_bad["ok"]
        @test occursin("Spec Limits", r_bad["error"])
    end

    @testset "ControlChart presets and options via desktop launch" begin
        QingFeng.SESSION[] = Session(dt, "AnalyzeWire", String[])
        cases = [
            ("imr", "Before", String[], Dict("range_span" => "2", "median_moving_range" => false, "tests" => true)),
            ("xbar_r", "Before", ["Grp"], Dict("k" => "3", "phase" => "Phase", "oc_curve" => true)),
            ("xbar_s", "Before", ["Grp"], Dict("k" => "3")),
            ("xbar", "Before", ["Grp"], Dict("k" => "3")),
            ("r", "Before", ["Grp"], Dict("k" => "3")),
            ("s", "Before", ["Grp"], Dict("k" => "3")),
            ("im", "Before", String[], Dict("k" => "3")),
            ("mr", "Before", String[], Dict("k" => "3")),
            ("run", "Before", String[], Dict{String,Any}()),
            ("p", "Def", String[], Dict("sample_size" => "50", "oc_curve" => true)),
            ("np", "Def", String[], Dict("sample_size" => "Units")),
            ("c", "Def", String[], Dict("k" => "3")),
            ("u", "Def", String[], Dict("sample_size" => "Units")),
            ("levey_jennings", "Before", String[], Dict("k" => "3")),
            ("presummarize", "Before", ["Grp"], Dict("on" => "means")),
            ("presummarize", "Before", ["Grp"], Dict("on" => "std_devs")),
            ("uwma", "Before", String[], Dict("span" => "3")),
            ("ewma", "Before", String[], Dict("weight" => "0.25")),
            ("cusum", "Before", String[], Dict("h" => "5", "shift" => "1", "head_start" => "0", "two_sided" => true, "data_units" => false)),
        ]
        for (chart, ycol, xcols, extra) in cases
            roles = isempty(xcols) ? Dict("y" => [ycol]) : Dict("y" => [ycol], "x" => xcols)
            opts = merge(Dict{String,Any}("chart" => chart), extra)
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "launch", "platform" => "ControlChart",
                "roles" => roles, "options" => opts,
            ))
            @test r["ok"]
        end
        r_bad = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "launch", "platform" => "ControlChart",
            "roles" => Dict("y" => ["Before"]),
            "options" => Dict("chart" => "nonexistent"),
        ))
        @test !r_bad["ok"]
    end

    @testset "Control Chart Builder previews use the full table without publishing a report" begin
        QingFeng.SESSION[] = Session(dt, "AnalyzeWire", String[])
        previous = QingFeng.LAST_REPORT[]
        snapshot = QingFeng.desktop_dispatch(Dict("op" => "refresh", "limit" => 3))["snapshot"]
        generation = snapshot["table_generation"]
        request = Dict{String,Any}("op" => "control_chart_preview", "platform" => "ControlChart",
            "table_generation" => generation, "roles" => Dict("y" => ["Before"]),
            "options" => Dict("chart" => "auto"))
        preview = QingFeng.desktop_dispatch(request)
        @test preview["ok"] && !haskey(preview, "snapshot")
        @test preview["data"]["chart"] == "imr"
        individual, ranges = preview["data"]["panels"]
        @test individual["data"]["statistic"] == column(dt, :Before).data
        @test ranges["data"]["statistic"][2:end] ≈ abs.(diff(column(dt, :Before).data))
        @test all(isfinite, individual["data"]["ucl"])

        grouped = merge(request, Dict("roles" => Dict("y" => ["Before"], "x" => ["Grp"])))
        result = QingFeng.desktop_dispatch(grouped)["data"]
        @test result["chart"] == "xbar_r"
        @test result["panels"][1]["data"]["labels"] == ["G1", "G2", "G3", "G4", "G5"]
        @test result["panels"][1]["data"]["statistic"][1] ≈ 11.0
        phased = QingFeng.desktop_dispatch(merge(request, Dict("options" => Dict("phase" => "Phase"))))
        @test phased["data"]["panels"][1]["data"]["phase"] == column(dt, :Phase).data
        multiple = QingFeng.desktop_dispatch(merge(request,
            Dict("roles" => Dict("y" => ["Before", "After"], "by" => ["Phase"]))))["data"]["panels"]
        @test length(multiple) == 8 && multiple[1]["group"] != multiple[5]["group"]
        mixed = QingFeng.desktop_dispatch(merge(request, Dict("roles" => Dict("y" => ["Before", "Proc"], "by" => ["Phase"]))))
        @test mixed["ok"]
        panels = mixed["data"]["panels"]
        @test findall(panel -> haskey(panel, "summary"), panels) == [3, 7]
        for index in (3, 7)
            nodes = panels[index]["summary"]
            @test first(nodes)["text"] == "Proc Limit Summaries"
            @test count(node -> get(get(node, "meta", Dict()), "presentation", "") == "capability_indices", nodes) == 2
            histogram = only(node["meta"] for node in nodes if get(node, "plotKind", "") == "capability_histogram")
            @test sum(histogram["control_histogram"]["counts"]) == 5
        end
        for invalid in (Dict("table_generation" => generation + 1), Dict("roles" => Dict("y" => ["Cat"])),
                        Dict("platform" => "Distribution"), Dict("options" => Dict("k" => "-1")))
            @test !QingFeng.desktop_dispatch(merge(request, invalid))["ok"]
        end
        @test QingFeng.LAST_REPORT[] === previous
        @test isempty(QingFeng.SESSION[].script)
        ready = QingFeng.desktop_dispatch(request)["data"]
        prepared = QingFeng._DESKTOP_CONTROL_PREVIEW[].report
        completed = QingFeng.desktop_dispatch(merge(request, Dict{String,Any}("op" => "launch",
            "preview_id" => ready["preview_id"],
            "display" => Dict{String,Any}("connect_line" => false, "show_points" => true, "zones" => true,
                "secondary" => Dict("show_points" => false, "show_upper" => false, "connect_line" => true)))))
        @test completed["ok"]
        @test completed["data"]["reuse_preview"]
        @test !haskey(completed["data"], "panels")
        @test QingFeng._DESKTOP_CONTROL_PREVIEW[] === nothing
        @test QingFeng.LAST_REPORT[] === prepared
        @test completed["snapshot"]["plot_paths"] == ["", ""]
        @test isempty(completed["snapshot"]["plot_error"])
        @test length(QingFeng.SESSION[].script) == 1
        published = QingFeng.LAST_REPORT[].root.children[1].children[1].spec
        @test !published.options["connect_line"] && published.options["show_points"]
        @test published.options["zones"]
        secondary = QingFeng.LAST_REPORT[].root.children[2].children[1].spec
        @test secondary.options["connect_line"] && !secondary.options["show_points"] && !secondary.options["show_upper"]
        @test published.data["statistic"] == individual["data"]["statistic"]
        QingFeng.desktop_dispatch(Dict("op" => "refresh", "limit" => 100))
    end

    @testset "Interactive control reports invalidate estimates and defer images until export" begin
        table = deepcopy(dt)
        table.row_states.excluded[2] = true
        QingFeng.SESSION[] = Session(table, "ControlReport", String[])
        QingFeng._desktop_clear_report!()
        generation = QingFeng.desktop_dispatch(Dict("op" => "refresh"))["snapshot"]["table_generation"]
        request = Dict{String,Any}("op" => "control_chart_preview", "platform" => "ControlChart",
            "table_generation" => generation, "roles" => Dict("y" => ["Proc"]))
        ready = QingFeng.desktop_dispatch(request)["data"]
        finish = merge(request, Dict{String,Any}("op" => "launch", "preview_id" => ready["preview_id"]))
        changed = QingFeng.desktop_dispatch(merge(finish, Dict("options" => Dict("levey_jennings_sigma" => true))))
        @test changed["ok"] && !get(changed["data"], "reuse_preview", false)
        @test changed["data"]["chart"] == "imr"
        @test length(changed["data"]["panels"]) == 2
        @test changed["snapshot"]["plot_paths"] == ["", "", ""]
        primary = first(changed["data"]["panels"])
        @test occursin("Levey Jennings", primary["options"]["sigma_source"])
        replay = only(run_script(only(QingFeng.LAST_REPORT[].script); table))
        @test first(QingFeng._desktop_control_preview(replay)["panels"])["data"]["sigma"] ≈ primary["data"]["sigma"]
        ready = QingFeng.desktop_dispatch(request)["data"]
        finish["preview_id"] = ready["preview_id"]
        edit = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "set_cell", "column" => "Proc", "row" => 1, "value" => "9.7"))
        @test edit["ok"] && QingFeng._DESKTOP_CONTROL_PREVIEW[] === nothing
        refreshed = QingFeng.desktop_dispatch(finish)
        @test refreshed["ok"] && refreshed["data"]["panels"][1]["data"]["statistic"][1] == 9.7
        @test refreshed["snapshot"]["report"]["nplots"] == 3
        @test all(isempty, refreshed["snapshot"]["plot_paths"])
        choose = Dict{String,Any}("op" => "select_row_range", "table_generation" => generation,
            "control_response" => "Proc", "control_sample" => 2)
        @test QingFeng.desktop_dispatch(choose)["ok"]
        @test findall(table.row_states.selected) == [3]
        @test !QingFeng.desktop_dispatch(merge(choose, Dict("control_sample" => 10)))["ok"]
        mktempdir() do directory
            path = joinpath(directory, "control.html")
            saved = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "publish_to_file", "path" => path,
                "control_display" => Dict{String,Any}("show_center" => false, "extra_limit" => 10.1,
                    "secondary" => Dict("show_center" => true))))
            @test saved["ok"] && saved["data"]["plots"] == 3
            @test length(findall("data:image/png;base64,", read(path, String))) == 3
            graphs = QingFeng._desktop_control_preview(QingFeng.LAST_REPORT[])["panels"]
            @test !graphs[1]["options"]["show_center"] && graphs[2]["options"]["show_center"]
            @test graphs[1]["options"]["extra_limit"] == 10.1
        end
        QingFeng._desktop_clear_report!()
    end

    @testset "Standalone OC Curves via desktop_dispatch" begin
        # Works with no open data table.
        QingFeng.SESSION[] = Session()
        for (kind, lcl, ucl, n, probe) in [
            ("xbar", "-3", "3", "5", "1.5"),
            ("p", "0", "0.2", "50", "0.12"),
            ("np", "0", "10", "50", "6"),
            ("c", "0", "10", "1", "7"),
            ("u", "0", "2", "5", "1.2"),
        ]
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "oc_curve", "kind" => kind, "lcl" => lcl, "ucl" => ucl,
                "n" => n, "sigma" => "1", "center" => "0", "probe" => probe,
            ))
            @test r["ok"]
            @test r["snapshot"]["report"]["platform"] == "OCCurve"
            @test !isempty(r["snapshot"]["plot_paths"])
        end
        @test !QingFeng.desktop_dispatch(Dict{String,Any}("op" => "oc_curve", "kind" => "xbar", "lcl" => "5", "ucl" => "2", "n" => "5"))["ok"]
        @test !QingFeng.desktop_dispatch(Dict{String,Any}("op" => "oc_curve", "kind" => "p", "lcl" => "-0.1", "ucl" => "0.5", "n" => "50"))["ok"]
    end

    @testset "Fit Model multi-personality desktop backend" begin
        QingFeng.SESSION[] = Session(dt, "AnalyzeWire", String[])
        ref = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))
        gen = ref["snapshot"]["table_generation"]
        src = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "fit_model_source", "table_generation" => gen))
        @test src["ok"]
        @test all(c -> haskey(c, "numeric"), src["data"]["columns"])

        r_ps = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "parametric_survival",
            "y" => ["Time"], "effects" => [["X"]], "censor" => "Cens", "censor_code" => "1",
            "distribution" => "weibull", "freq" => ["Freq"], "save_setup" => false,
        ))
        @test r_ps["ok"]
        @test occursin("Parametric Survival", r_ps["snapshot"]["report_text"])

        r_ph = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "proportional_hazard",
            "y" => ["Time"], "effects" => [["X"]], "censor" => "Cens", "censor_code" => "1",
            "ties" => "efron", "risk_ratios" => true, "baseline_survival" => true,
            "save_setup" => false,
        ))
        @test r_ph["ok"]
        @test occursin("Proportional Hazards", r_ph["snapshot"]["report_text"])

        r_nl = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "nominal_logistic",
            "y" => ["Cat"], "effects" => [["X"]], "odds_ratios" => true, "save_setup" => false,
        ))
        @test r_nl["ok"]
        @test occursin("Nominal Logistic", r_nl["snapshot"]["report_text"])

        r_ol = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "ordinal_logistic",
            "y" => ["Cat"], "effects" => [["X"]], "save_setup" => false,
        ))
        @test r_ol["ok"]
        @test occursin("Ordinal Logistic", r_ol["snapshot"]["report_text"])

        r_glm = QingFeng.desktop_dispatch(Dict{String,Any}(
            "op" => "fit_model_run", "table_generation" => gen,
            "personality" => "generalized_linear_model",
            "y" => ["Before"], "effects" => [["X"]],
            "glm_distribution" => "normal", "link" => "identity", "overdispersion" => true,
            "save_setup" => false,
        ))
        @test r_glm["ok"]
        @test occursin("Generalized Linear Model", r_glm["snapshot"]["report_text"])
    end
end
