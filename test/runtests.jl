using Test
using QFCore
using QFData
using QFPlatforms
using QFScript
using QingFeng
import QFGraph

@testset "QingFeng native services" begin
    @testset "native records and numeric fidelity" begin
        text = "温度 \"quoted\"\n\t\0\x01"
        original = Dict{String,Any}("text" => text, "nothing" => nothing,
            "signed" => typemin(Int64), "unsigned" => typemax(UInt64),
            "precise" => Int64(2)^53 + 1, "flag" => true,
            "empty" => Any[], "nested" => [Dict("a" => [1.0, 2.0])])
        value = QingFeng._desktop_native(original)
        @test value isa QingFeng.DesktopObject
        @test value == original
        @test value["signed"] isa Int64
        @test value["unsigned"] isa UInt64
        @test value["precise"] == 9007199254740993
        @test value["flag"] === true
        @test value["text"] == text
        @test get(value, "absent", :default) === :default
        @test_throws KeyError value["absent"]
        @test_throws ArgumentError QingFeng.DesktopObject(["a", "a"], Any[1, 2])
        @test_throws ArgumentError QingFeng.DesktopObject(["a"], Any[])
        @test_throws ArgumentError QingFeng._desktop_native(identity)
        floats = QingFeng._desktop_native([NaN, Inf, -Inf, -0.0])
        @test isnan(floats[1]) && floats[2] == Inf && floats[3] == -Inf && signbit(floats[4])
        @test QingFeng._desktop_native(1:3) isa Vector{Int64}
        @test QingFeng._desktop_native(trues(3)) isa Vector{Bool}
        @test QingFeng._desktop_native(Union{Int64,Float64}[1, 2.5]) isa Vector{Any}
        @test QingFeng._desktop_native(view([1.0, 2.0], 1:1)) == [1.0]
        @test isempty(QingFeng.column_records(nothing))
        columns = QingFeng.column_records(sample_table())
        @test columns[2]["name"] == "Yield"
        @test columns[2]["kind"] == "continuous"
        @test columns[2]["modeling"] == "Continuous"
    end

    @testset "graphics (QFGraph)" begin
        # PlotSpec placeholders become CairoMakie figures and files: the
        # Distribution report always carries a histogram and an outlier box
        # plot, plus the normal quantile plot when the option is on.
        dt = sample_table()
        rep = QFPlatforms.run_platform(:Distribution, dt, QFPlatforms.RoleSpec(y = [:Yield]);
                                         options = Dict(:normal_quantile_plot => true))
        specs = QFGraph.plot_specs(rep)
        @test length(specs) >= 3
        dir = mktempdir()
        paths = QFGraph.render_report(rep, dir)
        @test length(paths) == length(specs)
        @test all(p -> isfile(p) && filesize(p) > 0, paths)
        @test all(p -> endswith(p, ".png"), paths)
        figs = QFGraph.figures(rep)
        @test length(figs) == length(paths)
        @test all(f -> f.figure isa QFGraph.Figure, figs)
        @test any(f -> f.kind === :histogram, figs)
    end

    @testset "editable grid bridge" begin
        QingFeng.SESSION[] = Session()
        t = DataTable("edit"; columns = [Column("x", [1.0, 2.0, missing]),
            Column("g", ["a", "b", "c"]), Column("Two Words", ["p", "q", "r"]),
            Column("Count", [1, 2, 3])])
        QingFeng.SESSION[].table = t
        QingFeng.SESSION[].source = "(synthetic)"
        columns = QingFeng.qf_columns()
        @test columns[1] == Dict("name" => "x", "kind" => "continuous",
            "modeling" => "Continuous", "type" => "Numeric", "editable" => true)
        @test columns[3]["name"] == "Two Words"
        page = QingFeng.qf_table_page(0, 2)
        @test page["total"] == 3
        @test page["offset"] == 0
        @test page["rows"][1] == ["1.0", "a", "p", "1"]
        last = QingFeng.qf_table_page(2, 5)
        @test last["offset"] == 2
        @test last["rows"] == [["", "c", "r", "3"]]
        after = QingFeng.qf_table_page(9, 2)
        @test after["offset"] == 3 && isempty(after["rows"])
        edited = QingFeng.qf_set_cell(2, "x", "7.5")
        @test edited["ok"]
        @test edited["cells"] == ["7.5", "b", "q", "2"]
        @test column(t, :x).data[2] == 7.5
        @test ":x[2] = 7.5;" in script_log(QingFeng.SESSION[])
        QingFeng.qf_set_cell(1, "g", "z")
        @test column(t, :g).data[1] == "z"
        @test ":g[1] = \"z\";" in script_log(QingFeng.SESSION[])
        QingFeng.qf_set_cell(1, "x", "")
        @test column(t, :x).data[1] === missing
        @test ":x[1] = .;" in script_log(QingFeng.SESSION[])
        QingFeng.qf_set_cell(2, "Count", "4")
        @test column(t, :Count).data[2] == 4
        blank = QingFeng.qf_set_cell(2, "Count", "")
        @test !blank["ok"] && occursin("missing", blank["error"])
        QingFeng.qf_set_cell(2, "Two Words", "w")
        @test ":Name( \"Two Words\" )[2] = \"w\";" in script_log(QingFeng.SESSION[])
        run_script(":Name( \"Two Words\" )[2] = \"replay\";"; table = t)
        @test column(t, "Two Words").data[2] == "replay"
        for (row, name, value) in ((1, "nope", "1"), (99, "x", "1"), (1, "x", "abc"))
            @test !QingFeng.qf_set_cell(row, name, value)["ok"]
        end
        @test column(t, :g).data[1] == "z"
        add_formula_column!(t, "Double", "2 * :x")
        @test !QingFeng.qf_columns()[end]["editable"]
        failure = QingFeng.qf_set_cell(2, "Double", "5")
        @test !failure["ok"] && occursin("formula column", failure["error"])
    end

    @testset "platform metadata" begin
        platforms = QingFeng.qf_platforms()
        @test platforms[1]["name"] == "Distribution"
        @test platforms[1]["label"] == "Distribution"
        platform = only(filter(p -> p["label"] == "Fit Y by X", platforms))
        role = only(filter(r -> r["key"] == "x", platform["roles"]))
        @test role == Dict("key" => "x", "label" => "X, Factor", "min" => 1, "max" => 1, "kinds" => "any")
    end

    @testset "report bridge" begin
        QingFeng.SESSION[] = Session(sample_table(), "sample", String[])
        QingFeng.LAST_REPORT[] = nothing
        @test !QingFeng.qf_report()["ok"]
        @test isempty(QingFeng.qf_report_plots())
        report = run_platform(:Distribution, QingFeng.SESSION[].table, RoleSpec(y = [:Yield]))
        QingFeng._record_report!(QingFeng.SESSION[], report)
        result = QingFeng.qf_report()
        @test result["ok"] && result["platform"] == "Distribution"
        for kind in ("outline", "table", "plot")
            @test any(n -> n["kind"] == kind, result["nodes"])
        end
        @test first(result["nodes"])["depth"] == 0
        @test [n["id"] for n in result["nodes"]] == collect(0:length(result["nodes"])-1)
        plots = QingFeng.qf_report_plots()
        @test length(plots) == result["nplots"] > 0
        @test all(path -> startswith(path, "file://") && isfile(path[8:end]), plots)
        QingFeng.qf_use_sample()
        @test !QingFeng.qf_report()["ok"]
    end

    @testset "file menu bridge" begin
        QingFeng.SESSION[] = Session()
        dir2 = mktempdir()
        @test startswith(QingFeng.qf_use_sample(), "Loaded (sample data)")

        jp = joinpath(dir2, "out.qf")
        @test occursin("Saved", QingFeng.qf_save_table(jp))
        @test isfile(jp)
        @test table_preview(QFData.load_table(jp)).rows ==
              table_preview(QingFeng.SESSION[].table).rows

        cp = joinpath(dir2, "out.csv")
        @test occursin("Saved", QingFeng.qf_save_table(cp))
        @test table_preview(read_table(cp)).rows ==
              table_preview(QingFeng.SESSION[].table).rows

        xp = joinpath(dir2, "out.xlsx")
        @test occursin("Saved", QingFeng.qf_save_table(xp))
        loaded = QingFeng.qf_open_file(xp)
        @test startswith(loaded, "Loaded ")
        @test occursin("out.xlsx", loaded)
        @test column_names(QingFeng.SESSION[].table) == ["Temperature", "Yield", "Replicate"]

        np = joinpath(dir2, "plain")
        @test occursin("Saved", QingFeng.qf_save_table(np))
        @test isfile(np * ".qf")

        @test startswith(QingFeng.qf_save_table(joinpath(dir2, "missing", "x.qf")), "Error")
        QingFeng.SESSION[] = Session()
        @test startswith(QingFeng.qf_save_table(jp), "Error")
    end

    @testset "table panels and recent files" begin
        QingFeng.SESSION[] = Session()
        table = DataTable("panel"; columns = [Column("y", [1.0, 2.0, 3.0, 4.0]),
            Column("g", ["a", "b", "a", "b"])], table_scripts = [TableScript("Source", ":y[1] = 9.5;")])
        QingFeng.SESSION[].table = table
        @test QingFeng.qf_rows_panel() == Dict("rows" => 4, "selected" => 0, "excluded" => 0, "hidden" => 0, "labeled" => 0)
        @test QingFeng.qf_columns()[1]["modeling"] == "Continuous"
        for expected in ("Nominal", "Ordinal", "Continuous")
            @test QingFeng.qf_cycle_modeling_type("y")[1]["modeling"] == expected
        end
        @test startswith(QingFeng.qf_cycle_modeling_type("nope"), "Error")
        @test QingFeng.qf_table_scripts() == [Dict("name" => "Source", "source" => ":y[1] = 9.5;")]
        mktempdir() do directory
            withenv("XDG_CONFIG_HOME" => directory) do
                @test isempty(QingFeng.qf_recent_files())
                @test isempty(QingFeng.qf_add_recent(""))
                path = joinpath(directory, "qingfeng", "recent.txt")
                @test !isfile(path)
                QingFeng.qf_add_recent("/tmp/alpha.csv")
                QingFeng.qf_add_recent("/tmp/beta.csv")
                @test QingFeng.qf_recent_files() == ["/tmp/beta.csv", "/tmp/alpha.csv"]
                QingFeng.qf_add_recent("/tmp/alpha.csv")
                @test QingFeng.qf_recent_files() == ["/tmp/alpha.csv", "/tmp/beta.csv"]
                @test count(==("/tmp/alpha.csv"), readlines(path)) == 1
                for i in 1:20
                    QingFeng.qf_add_recent("/tmp/f$i.csv")
                end
                @test length(readlines(path)) == 15
                @test first(readlines(path)) == "/tmp/f20.csv"
                @test "/tmp/alpha.csv" ∉ readlines(path)
                @test QingFeng.qf_remove_recent(["/tmp/f20.csv", "/tmp/absent.csv"])[1] == "/tmp/f19.csv"
                @test length(readlines(path)) == 14
                @test isempty(QingFeng.qf_remove_recent(readlines(path)))
                @test isempty(QingFeng.qf_recent_files())
            end
        end
        samples = QingFeng.qf_samples()
        @test !isempty(samples)
        @test all(s -> isfile(s["path"]) && !endswith(lowercase(s["path"]), ".jmp"), samples)
        @test any(s -> s["kind"] == "QingFeng", samples)
        QingFeng.SESSION[] = Session()
        @test QingFeng.qf_table_title() == ""
    end

    @testset "grid interaction bridge" begin
        QingFeng.SESSION[] = Session()
        dt = DataTable("grid"; columns = [Column("a", [3.0, missing, 1.0, 2.0]),
                                          Column("b", ["x", "y", "z", "w"])])
        QingFeng.SESSION[].table = dt
        QingFeng.LAST_REPORT[] = nothing

        page = QingFeng.qf_table_page(0, 10)
        @test page["states"] == ["", "", "", ""]
        @test page["total"] == 4

        @test occursin("Row 2 set to selected", QingFeng.qf_row_state("select", 2, "1"))
        @test QingFeng.qf_table_page(0, 10)["states"] == ["", "S", "", ""]
        @test occursin("Row 2 cleared of selected", QingFeng.qf_row_state("select", 2, "0"))
        @test QingFeng.qf_table_page(0, 10)["states"] == ["", "", "", ""]

        @test occursin("All rows set to excluded", QingFeng.qf_row_state("exclude", 0, "1"))
        @test QingFeng.qf_rows_panel()["excluded"] == 4
        @test occursin("All rows cleared of excluded", QingFeng.qf_row_state("exclude", 0, "0"))
        @test QingFeng.qf_rows_panel()["excluded"] == 0
        @test startswith(QingFeng.qf_row_state("nope", 1, "1"), "Error")
        @test startswith(QingFeng.qf_row_state("select", 99, "1"), "Error")

        @test occursin("4 row(s): toggle hide", QingFeng.qf_rows_action("toggle_hide"))
        @test QingFeng.qf_rows_panel()["hidden"] == 4
        @test occursin("0 row(s): toggle hide", QingFeng.qf_rows_action("toggle_hide"))
        @test occursin("4 row(s): hide exclude", QingFeng.qf_rows_action("hide_exclude"))
        panel = QingFeng.qf_rows_panel()
        @test panel["hidden"] == 4 && panel["excluded"] == 4
        @test occursin("4 row(s): unhide", QingFeng.qf_rows_action("unhide"))
        @test occursin("4 row(s): unexclude", QingFeng.qf_rows_action("unexclude"))
        @test occursin("4 row(s): label", QingFeng.qf_rows_action("label"))
        @test QingFeng.qf_rows_panel()["labeled"] == 4
        @test occursin("4 row(s): unlabel", QingFeng.qf_rows_action("unlabel"))
        @test occursin("4 row(s): select all", QingFeng.qf_rows_action("select_all"))
        @test QingFeng.qf_rows_panel()["selected"] == 4
        @test occursin("4 row(s): clear select", QingFeng.qf_rows_action("clear_select"))
        @test occursin("4 row(s): invert select", QingFeng.qf_rows_action("invert_select"))
        @test startswith(QingFeng.qf_rows_action("bogus"), "Error")

        stats = QingFeng.qf_column_stats("a")
        values = Dict(item["label"] => item["value"] for item in stats["stats"])
        @test Set(keys(values)) == Set(["N", "N Missing", "Mean", "Std Dev", "Min", "Median", "Max"])
        @test values["N"] == "3" && values["N Missing"] == "1"
        @test stats["kind"] == "continuous"
        categorical = QingFeng.qf_column_stats("b")
        @test only(filter(item -> item["label"] == "Levels", categorical["stats"]))["value"] == "4"
        @test categorical["kind"] == "categorical"
        @test startswith(QingFeng.qf_column_stats("zz"), "Error")

        @test occursin("Sorted by 'a' ascending", QingFeng.qf_sort_rows("a", "0"))
        @test isequal(column(dt, :a).data, [1.0, 2.0, 3.0, missing])
        @test occursin("descending", QingFeng.qf_sort_rows("a", "1"))
        @test startswith(QingFeng.qf_sort_rows("nope", "0"), "Error")

        @test occursin("Renamed", QingFeng.qf_rename_column("b", "B2"))
        @test column_names(dt) == ["a", "B2"]
        @test startswith(QingFeng.qf_rename_column("B2", "a"), "Error")
        @test startswith(QingFeng.qf_rename_column("nope", "q"), "Error")
    end

end

include("desktop_bridge.jl")
include("desktop_column_widths.jl")
include("desktop_table_interactions.jl")
include("desktop_row_filter.jl")
include("desktop_data_filter.jl")
include("desktop_table_statistics.jl")
include("desktop_formula.jl")
include("desktop_row_menu.jl")
include("desktop_column_menu.jl")
include("desktop_evaluate.jl")
include("desktop_fit_model.jl")
include("desktop_fit_report.jl")
include("desktop_excel.jl")
include("desktop_interactions_doe.jl")
include("desktop_custom_complete.jl")
include("desktop_custom_restore.jl")
include("desktop_easy_doe.jl")
include("desktop_easy_complete.jl")
include("desktop_easy_simulation.jl")
include("desktop_easy_design_edit.jl")
include("desktop_augment.jl")
include("desktop_screening.jl")
include("desktop_analyze_wiring.jl")
include("desktop_priority1_wiring.jl")
include("desktop_graph_suite.jl")
include("desktop_priority2_standard.jl")
include("desktop_priority2c.jl")
include("desktop_specialized_and_compare.jl")
include("desktop_nonpro_complete.jl")
include("desktop_workspace.jl")
include("desktop_pro_and_bayesopt.jl")
include("desktop_bayesopt_platform.jl")
include("desktop_fit_profilers.jl")
include("desktop_bioprocess_advanced.jl")
