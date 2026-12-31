@testset "Priority 1 wiring: Tables 9, Classical DOE 4, Sample Size Explorers 27, Documents & DB" begin
    mktempdir() do dir
        dt = DataTable("Main"; columns = [
            Column("ID", Int64[1, 2, 3, 4, 5, 6]),
            Column("Grp", String["A", "A", "A", "B", "B", "B"]),
            Column("Var", String["X", "Y", "Z", "X", "Y", "Z"]),
            Column("Val1", Union{Missing,Float64}[10.0, 12.0, missing, 20.0, 22.0, 24.0]),
            Column("Val2", Union{Missing,Float64}[1.0, 2.0, 3.0, 4.0, missing, 6.0]),
        ])
        other = DataTable("Other"; columns = [
            Column("ID", Int64[1, 2, 3, 7]),
            Column("Extra", Float64[100.0, 200.0, 300.0, 700.0]),
        ])
        other_path = joinpath(dir, "other.qf")
        save_table(other, other_path)

        function reset_main!()
            QingFeng.SESSION[] = Session(deepcopy(dt), "Main", String[])
            ref = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "refresh"))
            return ref["snapshot"]["table_generation"]
        end

        @testset "Tables 9 operations" begin
            # 1. Summary
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "summary", "table_generation" => gen,
                "group" => ["Grp"], "stats" => [Dict("stat" => "mean", "column" => "Val1"), Dict("stat" => "n", "column" => "Val1")],
                "output_name" => "SumOut",
            ))
            @test r["ok"] && r["data"]["created_table"] && r["data"]["rows"] == 2

            # 2. Subset
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "subset", "table_generation" => gen,
                "rows_mode" => "all", "columns_mode" => "selected", "columns" => ["ID", "Val1"],
            ))
            @test r["ok"] && r["data"]["cols"] == 2 && r["data"]["rows"] == 6

            # 3. Sort (replace and new copy)
            gen = reset_main!()
            r_in = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "sort", "table_generation" => gen,
                "by" => ["ID"], "descending" => true, "replace" => true,
            ))
            @test r_in["ok"] && !r_in["data"]["created_table"]
            @test QingFeng.SESSION[].table[:ID][1] == 6
            r_cp = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "sort", "table_generation" => gen,
                "by" => ["ID"], "descending" => false, "replace" => false, "output_name" => "SortedMain",
            ))
            @test r_cp["ok"] && r_cp["data"]["created_table"] && r_cp["data"]["name"] == "SortedMain"

            # 4. Stack
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "stack", "table_generation" => gen,
                "columns" => ["Val1", "Val2"], "source_label" => "Metric", "stacked_data" => "Value",
                "drop_other_columns" => true,
            ))
            @test r["ok"] && r["data"]["rows"] == 12 && r["data"]["cols"] == 2

            # 5. Split
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "split", "table_generation" => gen,
                "split_by" => "Var", "split" => "Val1", "group" => ["Grp"], "remaining" => "drop_all",
            ))
            @test r["ok"] && r["data"]["rows"] == 2 && r["data"]["cols"] == 4

            # 6. Transpose
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "transpose", "table_generation" => gen,
                "columns" => ["Val1", "Val2"], "label" => "ID",
            ))
            @test r["ok"] && r["data"]["rows"] == 2 && r["data"]["cols"] == 7

            # 7. Join + inspect
            insp = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "table_op_inspect", "path" => other_path))
            @test insp["ok"] && insp["data"]["columns"] == ["ID", "Extra"]
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "join", "table_generation" => gen,
                "other_path" => other_path, "join_kind" => "matching",
                "on" => [Dict("left" => "ID", "right" => "ID")],
                "include_nonmatches_left" => true, "include_nonmatches_right" => false,
            ))
            @test r["ok"] && r["data"]["rows"] == 6

            # 8. Concatenate (new table and append)
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "concatenate", "table_generation" => gen,
                "other_path" => other_path, "append" => false,
            ))
            @test r["ok"] && r["data"]["rows"] == 10
            gen = reset_main!()
            r2 = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "concatenate", "table_generation" => gen,
                "other_path" => other_path, "append" => true,
            ))
            @test r2["ok"] && !r2["data"]["created_table"] && r2["data"]["rows"] == 10

            # 9. Missing Data Pattern
            gen = reset_main!()
            r = QingFeng.desktop_dispatch(Dict{String,Any}(
                "op" => "table_op_run", "kind" => "missing_pattern", "table_generation" => gen,
                "columns" => ["Val1", "Val2"],
            ))
            @test r["ok"] && r["data"]["rows"] == 3
        end

        @testset "Classical & Space Filling DOE 4 designs" begin
            ch = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "classical_doe_choices", "k" => 5))
            @test ch["ok"] && !isempty(ch["data"]["choices"])
            f3 = [Dict("name" => "X1", "low" => -1.0, "high" => 1.0),
                  Dict("name" => "X2", "low" => -1.0, "high" => 1.0),
                  Dict("name" => "X3", "low" => -1.0, "high" => 1.0)]
            for (kind, extra) in [
                ("screening", Dict("choice" => 1, "factors" => [Dict("name" => "X$i", "low" => -1.0, "high" => 1.0) for i in 1:4])),
                ("rsm", Dict("rsm_type" => "ccd", "axial" => "rotatable", "center_points" => 3, "factors" => f3)),
                ("mixture", Dict("mixture_type" => "simplex_centroid", "degree" => 3, "factors" => [Dict("name" => "M$i", "low" => 0.0, "high" => 1.0) for i in 1:3])),
                ("space_filling", Dict("sf_type" => "latin_hypercube", "runs" => 12, "factors" => f3)),
            ]
                req = merge(Dict{String,Any}("op" => "classical_doe_preview", "kind" => kind, "seed" => "42"), extra)
                pv = QingFeng.desktop_dispatch(req)
                @test pv["ok"] && pv["data"]["rows"] > 0
                mk = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "classical_doe_table"))
                @test mk["ok"] && mk["data"]["created_table"] && n_rows(QingFeng.SESSION[].table) == pv["data"]["rows"]
            end
        end

        @testset "All 27 Sample Size Explorers" begin
            QingFeng.SESSION[] = Session()
            all_27 = [
                "power_one_mean", "power_one_proportion", "power_one_variance",
                "power_equivalence_one_mean", "power_counts_per_unit",
                "power_two_means", "power_two_proportions", "power_two_variances",
                "power_equivalence_two_means", "power_two_counts_per_unit",
                "power_paired_means", "power_anova",
                "ci_one_mean", "ci_one_proportion", "ci_one_variance", "ci_one_counts",
                "ci_two_means", "ci_two_proportions", "ci_two_variances", "ci_two_counts",
                "rel_param_demo", "rel_nonparam_demo", "rel_life_test", "rel_param_ti", "rel_nonparam_ti",
                "qual_accept_single", "qual_sigma_level",
            ]
            @test length(all_27) == 27
            for calc in all_27
                r = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "sample_size_explorer", "calculator" => calc, "solve_for" => "metric"))
                r["ok"] || println("FAILED metric $calc: ", r["error"])
                @test r["ok"] && !isempty(r["data"]["summary"])
                if !(calc in ("rel_param_ti", "qual_accept_single", "qual_sigma_level"))
                    r2 = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "sample_size_explorer", "calculator" => calc, "solve_for" => "n"))
                    r2["ok"] || println("FAILED solve_n $calc: ", r2["error"])
                    @test r2["ok"]
                end
            end
            r_rep = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "sample_size_explorer", "calculator" => "power_one_mean", "open_report" => true))
            @test r_rep["ok"] && r_rep["snapshot"]["report"]["platform"] == "SampleSizeExplorer"
        end

        @testset "Documents (QFDoc) and SQLite DB connector round-trip" begin
            # Journal
            QingFeng.SESSION[] = Session(deepcopy(dt), "Main", String[])
            QingFeng._desktop_clear_report!()
            cap = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_journal", "action" => "capture_current"))
            @test cap["ok"] && occursin("Main", cap["data"]["section_title"])
            jpath = joinpath(dir, "notes.qfjrn")
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_journal", "action" => "save", "path" => jpath, "title" => "J",
                "items" => [Dict("title" => "S1", "text" => "hello")]))["ok"]
            jl = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_journal", "action" => "load", "path" => jpath))
            @test jl["ok"] && length(jl["data"]["items"]) == 1

            teaching_path = joinpath(dir, "Teaching.JRN")
            source = """New Table("Tablets.jmp", Add Rows(4), New Column("Rate", Numeric, "Continuous",
                Set Property("Spec Limits", {LSL(70)}), Set Values([72, 69, 74, 71])))"""
            write(teaching_path, "ListBox(sub(ButtonBox(title(\"Tablets.jmp\"), scriptText($(QingFeng.QFScript.script_string(source)))), " *
                "ButtonBox(title(\"Broken\"), scriptText(\"New Table()\"))))")
            journal_request = Dict{String,Any}("op" => "doc_journal", "action" => "load", "path" => teaching_path)
            catalog = QingFeng.desktop_dispatch(journal_request)
            @test catalog["ok"] && length(catalog["data"]["entries"]) == 2
            @test QingFeng.SESSION[].table.name == "Main"
            @test !QingFeng.desktop_dispatch(merge(journal_request, Dict("action" => "save")))["ok"]
            open_request = Dict{String,Any}("op" => "doc_journal", "action" => "open_table",
                "catalog_id" => catalog["data"]["catalog_id"], "table" => 1)
            @test !QingFeng.desktop_dispatch(merge(open_request, Dict("table" => 2)))["ok"]
            latest = QingFeng.desktop_dispatch(journal_request)
            @test !QingFeng.desktop_dispatch(open_request)["ok"]
            @test QingFeng.SESSION[].table.name == "Main"
            open_request["catalog_id"] = latest["data"]["catalog_id"]
            opened = QingFeng.desktop_dispatch(open_request)
            @test opened["ok"] && opened["data"]["opened_table"] == "Tablets"
            @test opened["snapshot"]["page"]["total"] == 4
            analysis = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "launch", "platform" => "ControlChart",
                "roles" => Dict("y" => ["Rate"]), "options" => Dict("chart" => "imr", "show_spec_limits" => true,
                "auto_capability" => true, "normal_quantile_plot" => true)))
            @test analysis["ok"] && analysis["snapshot"]["report"]["nplots"] == 4
            nodes = analysis["snapshot"]["report"]["nodes"]
            @test any(node -> get(node, "text", "") == "Nonconformance", nodes)
            @test any(node -> get(node, "plotKind", "") == "control_chart" && get(node["meta"], "lsl", nothing) == 70, nodes)
            reset_main!()
            QingFeng._desktop_clear_report!()

            # Notebook
            nbpath = joinpath(dir, "book.qfnb")
            blocks = [Dict("kind" => "text", "source" => "Intro"), Dict("kind" => "script", "source" => "x = 2 + 3;")]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_notebook", "action" => "run_all", "title" => "NB", "blocks" => blocks))["ok"]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_notebook", "action" => "export_script", "title" => "NB", "blocks" => blocks))["ok"]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_notebook", "action" => "save", "path" => nbpath, "title" => "NB", "blocks" => blocks))["ok"]
            nbl = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_notebook", "action" => "load", "path" => nbpath))
            @test nbl["ok"] && length(nbl["data"]["blocks"]) == 2

            # Workflow
            wfpath = joinpath(dir, "pipe.qfflow")
            steps = [Dict("name" => "Calc", "script" => "a = 10;")]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_workflow", "action" => "run", "steps" => steps))["ok"]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_workflow", "action" => "save", "path" => wfpath, "steps" => steps))["ok"]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_workflow", "action" => "load", "path" => wfpath))["ok"]

            # Project
            prpath = joinpath(dir, "work.qfprj")
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_project", "action" => "save", "path" => prpath, "name" => "P",
                "tables" => [Dict("name" => "Other", "path" => other_path)]))["ok"]
            prl = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_project", "action" => "load", "path" => prpath))
            @test prl["ok"] && length(prl["data"]["tables"]) == 1

            # App & Dashboard templates
            tmpls = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_app", "action" => "templates"))
            @test tmpls["ok"] && length(tmpls["data"]["templates"]) == 7
            apppath = joinpath(dir, "dash.qfapp")
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_app", "action" => "save", "path" => apppath, "name" => "D", "template" => "2x2"))["ok"]
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_app", "action" => "load", "path" => apppath))["ok"]

            # Add-In
            aipath = joinpath(dir, "plug.qfaddin")
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_addin", "action" => "save", "path" => aipath, "id" => "org.qingfeng.demo", "name" => "Demo", "script" => "x = 1;"))["ok"]
            ail = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "doc_addin", "action" => "load", "path" => aipath))
            @test ail["ok"] && ail["data"]["id"] == "org.qingfeng.demo"

            # DB connector (SQLite write -> tables -> open)
            dbpath = joinpath(dir, "store.sqlite")
            QingFeng.SESSION[] = Session(deepcopy(other), "Other", String[])
            @test QingFeng.desktop_dispatch(Dict{String,Any}("op" => "db_conn_save", "driver" => "sqlite", "spec" => dbpath, "table" => "tbl_out"))["ok"]
            dbt = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "db_conn_tables", "driver" => "sqlite", "spec" => dbpath))
            @test dbt["ok"] && "tbl_out" in dbt["data"]["tables"]
            dbo = QingFeng.desktop_dispatch(Dict{String,Any}("op" => "db_conn_open", "driver" => "sqlite", "spec" => dbpath, "table" => "tbl_out"))
            @test dbo["ok"] && dbo["data"]["rows"] == 4
            for op in ("db_conn_tables", "db_conn_open", "db_conn_save")
                invalid = QingFeng.desktop_dispatch(Dict{String,Any}(
                    "op" => op, "driver" => "postgres", "spec" => "host=localhost",
                    "table" => "tbl_out", "read_timeout" => -1))
                @test !invalid["ok"] && occursin("read_timeout", invalid["error"])
            end
        end
    end
end
