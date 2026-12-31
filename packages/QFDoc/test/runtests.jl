using Test
using QFCore
using QFData
using QFScript
using QFPlatforms
using QFDoc

_has_item(f, items) = any(i -> f(i) || (i isa OutlineNode && _has_item(f, i.children)), items)

@testset "QFDoc" begin
    @testset "journal: synthetic" begin
        dt = sample_table()
        rep = run_platform(:Distribution, dt, RoleSpec(y = [:Yield]))
        j = Journal(title = "Demo")
        append!(j, rep)
        append!(j, "Some note")
        txt = journal_text(j)
        @test startswith(txt, "// QingFeng journal")
        j2 = journal_from_text(txt)
        @test length(j2.items) == 2
        @test j2.items[1] isa OutlineNode
        @test j2.items[1].text == "Distribution"
        @test j2.items[2] isa TextNode && j2.items[2].text == "Some note"

        j3 = Journal()
        append!(j3, TableNode(["a", "b"], Any[Any[1.0, "x"], Any[missing, 2.0]]))
        t = journal_from_text(journal_text(j3)).items[1]
        @test t isa TableNode
        @test t.columns == ["a", "b"]
        @test t.rows[1][2] == "x"
        @test t.rows[2][1] === missing

        dir = mktempdir()
        path = joinpath(dir, "demo.qfjrn")
        save_journal(j2, path)
        j5 = load_journal(path)
        @test length(j5.items) == length(j2.items)
        @test j5.items[1].text == j2.items[1].text

        j6 = Journal()
        append!(j6, PictureNode(UInt8[0x89, 0x50, 0x4e, 0x47]))
        j7 = journal_from_text(journal_text(j6))
        @test j7.items[1] isa PictureNode
        @test j7.items[1].png == UInt8[0x89, 0x50, 0x4e, 0x47]
    end

    @testset "Teaching journal: literal table import and control chart replay" begin
        source = """
        New Table("Tablet Production.jmp", Add Rows(5),
            New Table Variable(["en" => "Reference", "zh-CN" => "参考"], "Tablets"),
            New Script(["en" => "Control Chart and Distribution", "ja" => "管理図", "zh-CN" => "控制图和分布"],
                Control Chart Builder(Show Two Shewhart Charts(0), Show Limit Labels(1),
                    Variables(Y(:Disso), Time(:API Lot No)),
                    Chart(Points(Statistic("Individual")), Limits(Sigma("Moving Range"), Spec Limits(1)),
                          Add Spec Limits({LSL(70)}), Process Capability Analysis(Normal Probability Plot(1))),
                    Show Control Panel(0))),
            New Script("Distribution", Distribution(Nominal Distribution(Column(:Mag. Stearate Supplier)))),
            New Script("Stored only", NotImplemented("unknown", {1, 2})),
            New Column("Selected", Numeric, "Nominal", Formula(Selected(Row State())), Set Selected, Hide),
            New Column("Disso", Numeric, "Continuous", Hide, Set Values([72, 68, ., 71, 74])),
            New Column(["en" => "Dissolution", "zh-CN" => "溶解"], Numeric, "Continuous", Format("Best", 10),
                       Set Property("Spec Limits", {LSL(70), Show Limits(0)}), Set Property("Notes", "Rate"),
                       Set Property("Forced Values", {68, 71, 72, 74}), Set Values([72, 68, ., 71, 74])),
            New Column("API Lot No", Character, "Nominal", Hide, Set Values({"A", "B", "C", "D", "E"})),
            New Column("Mag. Stearate Supplier", Character(6), "Nominal", Set Property("Tags", {"Supplier"}),
                       Set Values({"Jones", "Smith", "", "Smith", "Jones"})),
            Set Row States([1152, 848, 0, 1152, 1152]),
            Group Scripts("Exploration", {"Control Chart and Distribution", "Distribution"}),
            Group Scripts(Path("Modeling", "OLS"), {"Stored only"}),
            Group Columns("Responses", :Disso, 2),
            Group Columns(Path("Factors", "Nominal"), :Mag. Stearate Supplier, 1)
        );"""
        encoded = replace(script_string(source), "\\\"" => "\\!\"", "\n" => "\\!n")
        mktempdir() do directory
            path = joinpath(directory, "课程.jrn")
            write(path, """\ufeff/* JMP 19 */
                ListBox(vertical,near,sub(
                    PictureBox(sub(PictBox(picture(png(10,"not decoded"))))),
                    OutlineBox(open(0),title("Pharma"),sub(OutlineBox(open(1),title("Stability"),sub(
                        TextEditBox("<i>Stable?</i>",bullet,), TextEditBox(".",hide,),
                        ButtonBox(title("Web"),scriptText("Web()")),
                        ButtonBox(title("Tablet Production.jmp"),scriptText($encoded),),)))),
                ))""")
            catalog = journal_catalog(path)
            section = only(catalog.entries)
            @test section["title"] == "Pharma" && !section["open"]
            lesson = only(section["children"])
            @test lesson["open"] && length(lesson["children"]) == 2
            @test lesson["children"][1]["text"] == "• Stable?"
            @test lesson["children"][2]["table"] == 1
            table = journal_table(only(catalog.sources))
            @test table.name == "Tablet Production" && n_rows(table) == 5 && n_cols(table) == 5
            @test table.table_variables["Reference"] == "Tablets"
            @test ismissing(table[:Dissolution][3]) && ismissing(table[Symbol("Mag. Stearate Supplier")][3])
            @test all(ismissing, table[:Selected]) && table.metadata["cached_formulas"]["Selected"] == "Selected(Row State())"
            @test get_property(column(table, :Disso), SpecLimits) === nothing
            @test get_property(column(table, :Dissolution), SpecLimits).lsl == 70
            @test get_property(column(table, :Dissolution), Notes).text == "Rate"
            attrs = table.metadata["desktop_columns"]
            @test attrs["Disso"]["hidden"] && attrs["Dissolution"]["group"] == "Responses"
            @test attrs["Dissolution"]["forced_values"] == [68, 71, 72, 74]
            @test attrs["Mag. Stearate Supplier"]["tags"] == ["Supplier"]
            @test attrs["Mag. Stearate Supplier"]["subgroup"] == "Nominal"
            @test table.metadata["desktop_script_groups"][2]["path"] == ["Modeling", "OLS"]
            @test table.row_states.marker[1:2] == [7, 3] && table.row_states.color[1:2] == [3, 2]
            @test length(table.table_scripts) == 3 && first(table.table_scripts).name == "Control Chart and Distribution"
            @test only(run_script(table.table_scripts[2].source; table)).platform == :Distribution
            report = only(run_script(first(table.table_scripts).source; table))
            @test report.input[:chart] == :im && report.input[:X] == [Symbol("API Lot No")]
            @test _has_item(node -> node isa PlotNode && node.spec.kind == :normal_quantile_plot, report.root.children)
            @test _has_item(node -> node isa PlotNode && node.spec.kind == :control_chart &&
                node.spec.options["lsl"] == 70 && node.spec.data["labels"] == ["A", "B", "D", "E"] &&
                node.spec.data["row_markers"] == [7, 3, 7, 7], report.root.children)
            @test render_text(only(run_script(only(report.script); table))) == render_text(report)
            saved = load_table(save_table(table, joinpath(directory, "tablet.qf")))
            @test saved.row_states == table.row_states
            @test get_property(column(saved, :Dissolution), SpecLimits).lsl == 70
            @test first(saved.table_scripts).source == first(table.table_scripts).source
        end
        @test_throws ArgumentError journal_table(source * " Web();")
        @test_throws ArgumentError journal_table(replace(source, "Add Rows(5)" => "Add Rows(4)"))
        @test_throws ArgumentError journal_table(replace(source, "72, 68" => "Run(), 68"))
        @test_throws ArgumentError run_script("Control Chart Builder(Variables(Y(:Yield)), Chart(Points(Statistic(\"XBar\"))))"; table = sample_table())
    end

    @testset "project: synthetic" begin
        p = Project(name = "Demo")
        add_table!(p, "/tmp/a.csv"; window_id = "w1")     # the name derives from the path
        add_table!(p, "/tmp/b.qf"; window_id = "w2")
        p.layout = SplitterBox(:vertical, ProjectLayout[TabPageBox("A", "w1"),
                                                      TabBox([TabPageBox("B", "w2")])];
                               sizes = [0.4, 0.6])
        txt = project_script(p)
        @test startswith(txt, "// QingFeng project")
        p2 = project_from_text(txt)
        @test p2.tables == p.tables
        @test p2.layout == p.layout

        dir = mktempdir()
        path = joinpath(dir, "demo.qfprj")
        save_project(p, path)
        p3 = load_project(path)
        @test p3.tables == p.tables
        @test p3.layout == p.layout
        @test p3.name == "demo"
    end

    @testset "workflow: run" begin
        w = Workflow(; steps = [WorkflowStep(; display_name = "one", script = "x = 1;"),
                                WorkflowStep(; display_name = "two", script = "y = x + 2;")])
        env = ScriptEnv()
        res = run_workflow(w; env = env)
        @test length(res) == 2
        @test env.globals[:x] == 1
        @test env.globals[:y] == 3
    end

    @testset "dashboard templates" begin
        keys = first.(dashboard_templates())
        @test keys == [Symbol("2x1"), Symbol("2x2"), Symbol("3x1+1"), Symbol("3x2"),
                       :selection_filter, :hierarchical_filter, :blank]
        @test [dashboard_cells(k) for k in keys] == [2, 4, 4, 6, 2, 3, 1]
        for key in keys
            a = new_dashboard(key; name = "Line 3", description = "Weekly", title = "Overview")
            t1 = app_text(a)
            b = app_from_text(t1)
            @test b.name == "Line 3" && b.description == "Weekly"
            # Loading keeps call names in their normalized (case- and
            # space-insensitive) form, as it does for the reference samples.
            @test "layoutmode( \"Dock\" )" in b.settings
            @test length(b.settings) == 6 && !b.has_parameters || b.parameters == ""
            @test occursin("MainTabPage << Title( \"Overview\" )", only(b.body))
            @test count("Placeholder(", only(b.body)) == dashboard_cells(key)
            t2 = app_text(b)
            @test app_text(app_from_text(t2)) == t2
        end
        filtered = only(new_dashboard(:hierarchical_filter).body)
        @test count("Data Filter Source Box()", filtered) == 2
        @test occursin("Relocate( DataFilterContext1( 0, 0 ) )", filtered)
        @test_throws ArgumentError new_dashboard(:nope)
    end

    @testset "notebook" begin
        nb = Notebook(; title = "Demo")
        add_block!(nb, :text, "Analysis notes")
        add_block!(nb, :script,
                   "res = Distribution( Continuous Distribution( Column( :Yield ) ) );")
        add_block!(nb, :script, "k = 40 + 2;")
        run_all!(nb; table = sample_table())
        @test occursin("Distribution", nb.blocks[2].output)
        @test occursin("42", nb.blocks[3].output)
        t = notebook_text(nb)
        @test startswith(t, "// QingFeng notebook")
        nb2 = notebook_from_text(t)
        @test nb2.title == "Demo"
        @test length(nb2.blocks) == 3
        @test nb2.blocks == nb.blocks
        @test occursin("Distribution(", notebook_script(nb))
        dir = mktempdir()
        path = joinpath(dir, "demo.qfnb")
        save_notebook(nb, path)
        @test load_notebook(path).blocks == nb.blocks
    end
end
