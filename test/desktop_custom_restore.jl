using Test, QingFeng, QFCore, QFData, QFScript

restore_dispatch(op; kwargs...) = QingFeng.desktop_dispatch(
    QingFeng._desktop_native(Dict{String,Any}("op" => op, (String(k) => v for (k, v) in kwargs)...)))

withenv("XDG_CONFIG_HOME" => mktempdir()) do
    @testset "Rebuild a mixture-process experiment without copying observed responses" begin
        path = joinpath(@__DIR__, "..", "examples", "pharma-dissolution-doe.qf")
        @test restore_dispatch("open"; path)["ok"]
        original = QingFeng.SESSION[].table
        dialog = restore_dispatch("run_table_script"; name = "DOE Dialog")["data"]
        definition, output = dialog["definition"], dialog["output"]
        preview = restore_dispatch("custom_design_preview"; factors = definition["factors"],
            responses = definition["responses"], terms = definition["terms"], runs = definition["runs"],
            criterion = definition["criterion"], seed = definition["seed"], starts = 1)
        @test preview["ok"] && QingFeng.SESSION[].table === original
        @test restore_dispatch("custom_design_table"; preview_id = preview["data"]["preview_id"],
            samples_per_run = output["samples_per_run"], reference_runs = output["reference_runs"])["ok"]
        generated = QingFeng.SESSION[].table
        @test generated !== original && n_rows(generated) == 102
        @test generated["Run ID"][1:6] == fill("R01", 6)
        @test length(unique(generated["Run ID"])) == 17
        @test all(ismissing, generated["Polymer A"][1:6])
        @test all(isapprox.(generated["Polymer A"][7:end] .+ generated["Polymer B"][7:end], 1; atol = 1e-8))
        for response in definition["responses"]
            name = response["name"]
            @test all(ismissing, generated[name]) && !any(ismissing, original[name])
            @test get_property(column(generated, name), ResponseLimits) == get_property(column(original, name), ResponseLimits)
        end
        setup = generated.metadata["desktop_fit_model"]
        @test setup["no_intercept"] && setup["random_effect"] == "Run ID"
        @test setup["effects"] == original.metadata["desktop_fit_model"]["effects"]
        @test restore_dispatch("close")["ok"]
    end

    @testset "Within-run sampling is independent of design replication" begin
        factors = [Dict("name" => "Temperature", "kind" => "continuous", "low" => 10, "high" => 30)]
        response = Dict("name" => "Strength", "goal" => "match_target", "lower" => "1", "middle" => "10",
                        "upper" => "16", "low_d" => "0.05", "mid_d" => "1", "high_d" => "0.02")
        responses = [response]
        for override in (Dict("middle" => "16"), Dict("mid_d" => "1.1"))
            @test !restore_dispatch("custom_design_spec"; factors, responses = [merge(response, override)])["ok"]
        end
        preview = restore_dispatch("custom_design_preview"; factors, responses, terms = [[0], [1]],
            runs = 4, starts = 2, seed = 719, criterion = "d")
        @test preview["ok"]
        preview_id = preview["data"]["preview_id"]
        @test !restore_dispatch("custom_design_table"; preview_id, samples_per_run = 0)["ok"]
        @test !restore_dispatch("custom_design_table"; preview_id, samples_per_run = 3, simulate_responses = true)["ok"]
        @test restore_dispatch("custom_design_table"; preview_id, samples_per_run = 3, reference_runs = 1)["ok"]
        path = joinpath(mktempdir(), "sampled.qf")
        @test restore_dispatch("save"; path)["ok"]
        @test restore_dispatch("open"; path)["ok"]
        table = QingFeng.SESSION[].table
        @test n_rows(table) == 15
        @test table["Run ID"] == repeat(["R01", "A01", "A02", "A03", "A04"]; inner = 3)
        @test table["Sample ID"] == repeat(1:3, 5)
        @test findall(ismissing, table[:Temperature]) == 1:3
        @test all(ismissing, table[:Strength])
        @test get_property(column(table, :Temperature), Coding).high == 30
        limits = get_property(column(table, :Strength), ResponseLimits)
        @test (limits.middle, limits.low_d, limits.mid_d, limits.high_d) == (10, 0.05, 1, 0.02)
        @test table.metadata["desktop_fit_model"]["random_effect"] == "Run ID"
        dialog = restore_dispatch("run_table_script"; name = "DOE Dialog")["data"]
        @test dialog["definition"]["runs"] == 4 && dialog["output"]["samples_per_run"] == 3
        @test dialog["output"]["reference_runs"] == 1
        for row in 4:15
            @test restore_dispatch("set_cell"; row, column = "Strength", value = string(row))["ok"]
        end
        table = QingFeng.SESSION[].table
        script = only(item.source for item in table.table_scripts if item.name == "Random Intercept (REML)")
        fit = only(run_script(script; table)).input[:result]
        @test fit.names == ["A01", "A02", "A03", "A04"]
        @test only(fit.models).residual ≈ 1.0
        @test only(fit.models).degrees == 2
        table.row_states.excluded[end] = true
        @test_throws ArgumentError run_script(script; table)
        @test restore_dispatch("close")["ok"]
    end

    @testset "saved Custom Design dialog restores without replaying its script" begin
        factors = [Dict("name" => "Temperature", "kind" => "continuous", "low" => "-1", "high" => "1", "units" => "°C")]
        responses = [Dict("name" => "Yield", "goal" => "maximize", "lower" => "0", "upper" => "100",
            "importance" => "2", "detection_lower" => "0.1", "detection_upper" => "99.9", "units" => "%")]
        preview = restore_dispatch("custom_design_preview"; factors, responses, terms = [[0], [1]],
            alias_terms = [[2]], runs = 4, starts = 2, seed = 719, criterion = "d",
            coefficient = "2", rmse = "1.5", alpha = "0.1")
        @test preview["ok"]
        @test restore_dispatch("custom_design_table"; preview_id = preview["data"]["preview_id"],
            run_order = "sort_right_to_left", save_x = true, include_order = true)["ok"]
        path = joinpath(mktempdir(), "saved custom design.qf")
        @test restore_dispatch("save"; path)["ok"]
        @test restore_dispatch("open"; path)["ok"]
        @test restore_dispatch("set_cell"; row = 1, column = "Yield", value = "42")["ok"]
        @test restore_dispatch("select_row_range"; first = 2, last = 3)["ok"]
        report = AnalysisReport(:Distribution, Dict(), OutlineNode("Existing report", [TextNode("Keep this report.")]))
        QingFeng.LAST_REPORT[] = report
        before = restore_dispatch("refresh")["snapshot"]
        session = QingFeng.SESSION[]
        table = session.table
        definition = deepcopy(table.metadata["custom_design_spec"])
        output = deepcopy(table.metadata["custom_design_output"])
        scripts = deepcopy(table.table_scripts)
        log = copy(session.script)
        saved_preview = QingFeng._DESKTOP_DESIGN[]
        preview_id = QingFeng._DESKTOP_DESIGN_ID[]
        for op in ("custom_design_restore", "run_table_script")
            result = restore_dispatch(op; name = "DOE Dialog")
            @test result["ok"]
            @test result["data"]["dialog"] == "custom_design"
            @test result["data"]["definition"] == definition
            @test result["data"]["output"] == output
            @test result["data"]["specification"]["parameters"] == 2
            @test result["data"]["specification"]["minimum_runs"] == 2
            @test result["snapshot"] == before
            @test QingFeng.SESSION[] === session && session.table === table
            @test session.source == path && session.script == log
            @test table.table_scripts == scripts
            @test column(table, "Yield").data[1] == 42
            @test selected_rows(table) == [2, 3]
            @test QingFeng.LAST_REPORT[] === report
            @test QingFeng._DESKTOP_DESIGN[] === saved_preview
            @test QingFeng._DESKTOP_DESIGN_ID[] == preview_id
        end

        # The returned definition is detached from the document metadata.
        restored = QingFeng._desktop_restore_custom_design(table)
        restored["definition"]["factors"][1]["name"] = "Changed in editor"
        restored["output"]["save_x"] = false
        @test table.metadata["custom_design_spec"] == definition
        @test table.metadata["custom_design_output"] == output

        for invalid in ("broken", Dict("run_order" => "invalid"), Dict("save_x" => "yes"),
                        Dict("samples_per_run" => 0), Dict("reference_runs" => -1))
            table.metadata["custom_design_output"] = invalid
            failed = restore_dispatch("run_table_script"; name = "DOE Dialog")
            @test !failed["ok"]
            @test failed["data"]["dialog"] == "custom_design"
            @test session.table === table && session.script == log
            @test QingFeng.LAST_REPORT[] === report
            @test QingFeng._DESKTOP_DESIGN[] === saved_preview
        end
        table.metadata["custom_design_output"] = output
        table.metadata["custom_design_spec"] = Dict("factors" => [])
        @test !restore_dispatch("custom_design_restore")["ok"]
        table.metadata["custom_design_spec"] = definition
        delete!(table.metadata, "custom_design_output")
        @test isempty(restore_dispatch("custom_design_restore")["data"]["output"])
        table.metadata["custom_design_output"] = output

        # An inherited Custom Design definition must not capture other DOE dialogs.
        table.table_scripts = [TableScript("DOE Dialog", ":Yield[1] = 73;"), TableScript("Model", ":Yield[1] = 19;")]
        for key in ("easy_doe_spec", "augment_design_spec", "augmentation", "definitive_screening_spec")
            table.metadata[key] = Dict()
            @test !restore_dispatch("custom_design_restore")["ok"]
            result = restore_dispatch("run_table_script"; name = "DOE Dialog")
            @test result["ok"] && !haskey(result, "data")
            @test column(table, "Yield").data[1] == 73
            delete!(table.metadata, key)
        end
        @test restore_dispatch("run_table_script"; name = "Model")["ok"]
        @test column(table, "Yield").data[1] == 19
        @test !restore_dispatch("run_table_script"; name = "Missing")["ok"]
        delete!(table.metadata, "custom_design_spec")
        @test restore_dispatch("run_table_script"; name = "DOE Dialog")["ok"]
        @test column(table, "Yield").data[1] == 73
        @test restore_dispatch("close")["ok"]
        @test !restore_dispatch("custom_design_restore")["ok"]
    end
end
