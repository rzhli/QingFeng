#!/usr/bin/env julia
# Reproducible builder for examples/bioprocess-timing.qf
# Case study: S. Kienzle et al., "Multivariate phase-dependent optimization of
# bioprocesses boosts performance and quality — Why timing (of exposure) matters",
# Biotechnology Progress (2026), DOI: 10.1002/btpr.88508.

using QFData, QFStats, QFPlatforms, QFScript, QFCore

src_path = get(ENV, "QF_BIOPROCESS_SOURCE", length(ARGS) >= 1 ? ARGS[1] : "")
isempty(src_path) && error("Set QF_BIOPROCESS_SOURCE or pass the source data file path as ARGS[1].")
out_path = joinpath(dirname(@__DIR__), "examples", "bioprocess-timing.qf")

raw = read_table(src_path)

keep_cols = [
    "Block", "Type", "Bioreactor", "Culture Day",
    "T1", "T2", "T3", "DO1", "DO2", "DO3", "SCD", "Feed", "SCD_actual",
    "T", "DO",
    "Viability", "Titer", "LMW", "HMW", "APG", "BPG", "Oligo", "Lactate",
]

# Table S7 non-symmetric Desirability control points & importance weights
resp_limits = Dict{String,ResponseLimits}(
    "Viability" => ResponseLimits(goal = "Maximize", lower = -20.05385, middle = -0.05385, upper = 19.94615,
                                  importance = 1.0, low_d = 0.066, mid_d = 0.95, high_d = 0.9819),
    "Titer"     => ResponseLimits(goal = "Maximize", lower = -3372.07692, middle = -122.07692, upper = 3127.92308,
                                  importance = 7.0, low_d = 0.066, mid_d = 0.50, high_d = 0.9819),
    "LMW"       => ResponseLimits(goal = "Minimize", lower = -1.1806, middle = 1.0694, upper = 3.3194,
                                  importance = 1.0, low_d = 0.9819, mid_d = 0.10, high_d = 0.066),
    "HMW"       => ResponseLimits(goal = "Minimize", lower = -3.82603, middle = 1.17397, upper = 6.17397,
                                  importance = 1.0, low_d = 0.9819, mid_d = 0.50, high_d = 0.066),
    "APG"       => ResponseLimits(goal = "Minimize", lower = -8.95256, middle = -0.20256, upper = 8.54744,
                                  importance = 1.0, low_d = 0.9819, mid_d = 0.20, high_d = 0.066),
    "BPG"       => ResponseLimits(goal = "Minimize", lower = -2.11026, middle = 0.38974, upper = 2.88974,
                                  importance = 1.0, low_d = 0.9819, mid_d = 0.50, high_d = 0.066),
    "Oligo"     => ResponseLimits(goal = "Match Target", lower = -7.51333, middle = -1.51333, upper = 4.48667,
                                  importance = 1.0, low_d = 0.0183, mid_d = 1.0, high_d = 0.0183),
)

col_notes = Dict{String,String}(
    "Block" => "Experimental campaign block: 0 (3 center/seed runs), 1 (48 runs), 2 (23 runs) = 74 modeling runs; Validation (4 runs: 2 static + 2 phase-dependent).",
    "Type" => "Run role: Model building vs Validation.",
    "Bioreactor" => "Individual bioreactor ID (1..79). Bioreactors 1, 17, and 30 are lactate-accumulating outliers excluded in Table S4 final models.",
    "Culture Day" => "Harvest sampling day (Day 14).",
    "T1" => "Phase 1 (exponential growth) coded temperature [-1, +1]. Primary driver of Titer (Main=0.64, Total=0.71) and Lactate.",
    "T2" => "Phase 2 (transition) coded temperature [-1, +1].",
    "T3" => "Phase 3 (production) coded temperature [-1, +1]. Primary driver of APG (Main=0.41, Total=0.45) and BPG (Main=0.33, Total=0.38).",
    "DO1" => "Phase 1 coded dissolved oxygen [-1, +1].",
    "DO2" => "Phase 2 coded dissolved oxygen [-1, +1].",
    "DO3" => "Phase 3 coded dissolved oxygen [-1, +1].",
    "SCD" => "Coded target seeding cell density [-1, +1].",
    "Feed" => "Coded feed rate [-1, +1]. Major driver of HMW (Main=0.32, Total=0.44).",
    "SCD_actual" => "Measured actual seeding cell density (coded).",
    "T" => "Static constant temperature factor (used for Static Optimization comparison, Table S6).",
    "DO" => "Static constant dissolved oxygen factor (used for Static Optimization comparison, Table S6).",
    "Viability" => "Day 14 centered cell viability (%). Table S7: Maximize, Mid=-0.05 (d=0.95), Imp=1.",
    "Titer" => "Day 14 centered product titer (mg/L). Table S7: Maximize, Imp=7.",
    "LMW" => "Day 14 centered low-molecular-weight species (%). Table S7: Minimize, Mid=1.07 (d=0.10), Imp=1.",
    "HMW" => "Day 14 centered high-molecular-weight aggregates (%). Table S7: Minimize, Imp=1.",
    "APG" => "Day 14 centered acidic charge variants (%). Table S7: Minimize, Mid=-0.22 (d=0.20), Imp=1.",
    "BPG" => "Day 14 centered basic charge variants (%). Table S7: Minimize, Imp=1.",
    "Oligo" => "Day 14 centered oligomannose glycans (%). Table S7: Match Target -1.51, Imp=1.",
    "Lactate" => "Day 14 scaled lactate (0..1). Modeled as Log[Lactate] on n=74 runs (Table S3, R²=0.91).",
)

factor_cols = Set(["T1", "T2", "T3", "DO1", "DO2", "DO3", "SCD", "Feed", "T", "DO"])

# Collect cached formula expressions from imported column metadata (without retaining third-party wrapper metadata)
cached_formulas = Dict{String,String}()
if haskey(raw.metadata, "jmp") && raw.metadata["jmp"] isa AbstractDict
    for cm in get(raw.metadata["jmp"], "columns", Any[])
        cm isa AbstractDict || continue
        cname = string(get(cm, "name", ""))
        for p in get(cm, "properties", Any[])
            s = string(p)
            if startswith(s, "Formula(") && endswith(s, ")")
                cached_formulas[cname] = s[9:prevind(s, lastindex(s))]
                break
            end
        end
    end
end

# Preserve all columns from the source dataset (4 metadata + 12 Input Parameters + 8 Responses + 40 Phase-Dependent Pred Formulas + 35 Static Pred Formulas = 99)
cols = Column[]
for c in raw.columns
    cname = c.name
    props = ColumnProperty[]
    if cname == "Block"
        push!(props, ValueOrder(["0", "1", "2", "Validation"]))
        push!(props, DesignRole("Blocking"))
    elseif cname in factor_cols
        push!(props, DesignRole("Continuous"))
    end
    if haskey(resp_limits, cname)
        push!(props, resp_limits[cname])
    end
    if haskey(col_notes, cname)
        push!(props, Notes(col_notes[cname]))
    end
    # Attach live Formula property only for simple arithmetic formulas like SCD_planned-SCD_actual;
    # keep prediction & CI matrix formulas in cached_formulas so cached values stay untouched while
    # displaying the '+' formula badge and full Formula Editor / Formula Profiler support.
    if cname == "SCD_planned-SCD_actual" && haskey(cached_formulas, cname)
        push!(props, Formula(cached_formulas[cname]))
        delete!(cached_formulas, cname)
    end
    mtype = cname in ("Block", "Type", "Bioreactor") ? :Nominal : c.modeling_type
    push!(cols, Column(cname, copy(c.data);
        data_type = c.data_type,
        modeling_type = mtype,
        properties = props))
end

# Extract exact Data Filter, Fit Group, and Profiler scripts from the source table
function extract_script(dt, prefix)
    idx = findfirst(s -> startswith(s.name, prefix), dt.table_scripts)
    idx === nothing && error("Script with prefix '$prefix' not found.")
    return dt.table_scripts[idx].source
end

df_no_val  = extract_script(raw, "Data Filter:  - Validation")
df_no_out  = extract_script(raw, "Data Filter:  -1, -17, -30")
fg_with    = extract_script(raw, "Fit Group: WITH outliers")
fg_without = extract_script(raw, "Fit Group: WITHOUT outliers")
prof_pd       = extract_script(raw, "Profiler: Phase_dependent")
prof_pd_apg   = extract_script(raw, "Profiler: Phase_dependent, APG + Titer")
prof_st       = extract_script(raw, "Profiler: Static")
prof_st_apg   = extract_script(raw, "Profiler: Static, APG + Titer")

scripts = TableScript[
    TableScript("Data Filter:  - Validation", df_no_val),
    TableScript("Data Filter:  -1, -17, -30 (Outliers) , -Validation", df_no_out),
    TableScript("Fit Group: WITH outliers", fg_with),
    TableScript("Fit Group: WITHOUT outliers", fg_without),
    TableScript("Profiler: Phase_dependent", prof_pd),
    TableScript("Profiler: Phase_dependent, APG + Titer", prof_pd_apg),
    TableScript("Profiler: Static", prof_st),
    TableScript("Profiler: Static, APG + Titer", prof_st_apg),
]

notes_text = """DoDE Case Study — Multivariate Phase-Dependent Optimization of CHO Fed-Batch Bioprocesses
Source: S. Kienzle, L. Junghans, A. Wittmann, S. Wieschalka, R. Takors, N. E. Radde, B. Presser, V. Nold (2026), Biotechnology Progress (DOI: 10.1002/btpr.88508).

Dataset Structure (78 Bioreactors, Day 14 Harvest):
• 74 modeling runs across 3 blocks (Block 0: 3, Block 1: 48, Block 2: 23) + 4 Validation runs (2 Static Optimization, 2 Phase-Dependent Optimization).
• 8 process parameters split across 3 growth phases: Phase 1 Exponential Growth (T1, DO1), Phase 2 Transition (T2, DO2), Phase 3 Production (T3, DO3), plus Seeding Cell Density (SCD) and Feed rate (Feed).
• Bioreactors 1, 17, and 30 are lactate-accumulating outliers (marked in red *). All 78 rows are active on open; run the embedded Data Filter scripts to switch to Table S3 (n=74) or Table S4 (n=71/68).

Key Paper Findings Reproduced in QingFeng:
1. Table S3 (WITH outliers, n=74): Run "Data Filter:  - Validation" then "Fit Group: WITH outliers" -> Log[Lactate] R²=0.910, RMSE=0.515, PRESS RMSE=0.556.
2. Table S4 (WITHOUT outliers, n=71/68): Run "Data Filter:  -1, -17, -30 (Outliers) , -Validation" then "Fit Group: WITHOUT outliers" -> Titer R²=0.984 (RMSE=187.73, PRESS=243.33), APG R²=0.969 (RMSE=0.762), Viability R²=0.948 (RMSE=2.337), BPG R²=0.924, LMW R²=0.934, HMW R²=0.921, Oligo R²=0.941.
3. Variable Importance & Marginal Model Plots (Table S8): Run "Profiler: Phase_dependent" (or open Prediction Profiler → red triangle → Assess Variable Importance) -> T1 dominates Titer (~0.64/0.71) while T3 dominates APG (~0.41/0.45) and BPG (~0.33/0.38).
4. Multivariate Optimization (Table S7 & Table S9): Non-symmetric ResponseLimits (Viability Mid d=0.95, LMW Mid d=0.10, APG Mid d=0.20, Titer Imp=7, Oligo Match Target -1.51) are embedded on every response column. Phase-dependent shifting (high T1 -> low T2/T3) decouples Titer from APG, gaining +1.56 g/L Titer while lowering APG by -1.3% vs static constant T."""

table_vars = Dict{String,Any}(
    "Design" => "Phase-Dependent iDOE (3 Growth Phases, 74 modeling + 4 validation runs)",
    "Source" => "S. Kienzle et al., Biotechnol. Prog. (2026), DOI: 10.1002/btpr.88508",
    "Notes" => notes_text,
)

# Carry over column groups & script groups cleanly
meta = Dict{String,Any}()
if haskey(raw.metadata, "desktop_columns")
    meta["desktop_columns"] = deepcopy(raw.metadata["desktop_columns"])
end
if haskey(raw.metadata, "desktop_column_groups")
    meta["desktop_column_groups"] = deepcopy(raw.metadata["desktop_column_groups"])
end
if haskey(raw.metadata, "desktop_column_group_order")
    meta["desktop_column_group_order"] = deepcopy(raw.metadata["desktop_column_group_order"])
end
meta["cached_formulas"] = cached_formulas
meta["desktop_script_groups"] = Dict{String,Any}[
    Dict("name" => "Data Filter:", "items" => [
        "Data Filter:  - Validation",
        "Data Filter:  -1, -17, -30 (Outliers) , -Validation",
    ]),
    Dict("name" => "Models", "items" => [
        "Fit Group: WITH outliers",
        "Fit Group: WITHOUT outliers",
    ]),
    Dict("name" => "Profiler:", "items" => [
        "Profiler: Phase_dependent",
        "Profiler: Phase_dependent, APG + Titer",
        "Profiler: Static",
        "Profiler: Static, APG + Titer",
    ]),
]

dt = DataTable("Bioprocess Timing — Phase-Dependent DoDE (Kienzle et al., 2026)";
    columns = cols,
    table_variables = table_vars,
    table_scripts = scripts,
    metadata = meta)

# Match source table row states: all 78 rows active (0 excluded) by default, with
# lactate-accumulating outlier bioreactors (#1, #17, #30) marked as red (color=2)
# star/asterisk (marker=9). Use the embedded Data Filter scripts to exclude
# Validation runs (n=74) or Validation + Outliers (n=71).
bio = column(dt, "Bioreactor").data
for i in 1:n_rows(dt)
    if string(bio[i]) in ("1", "17", "30")
        dt.row_states.color[i] = UInt8(2)
        dt.row_states.marker[i] = UInt8(9)
    end
end

save_table(dt, out_path)

# Verification check: reload, apply Table S4 filter on copy, verify fit + VI + Maximize Desirability!
dt2 = load_table(out_path)
println("Saved & verified: ", dt2.name, " (", n_rows(dt2), " x ", n_cols(dt2),
        ", excluded=", count(dt2.row_states.excluded),
        ", colored=", count(!iszero, dt2.row_states.color),
        ", marked=", count(!iszero, dt2.row_states.marker), ")")

blk2 = column(dt2, "Block").data
bio2 = column(dt2, "Bioreactor").data
for i in 1:n_rows(dt2)
    if string(blk2[i]) == "Validation" || string(bio2[i]) in ("1", "17", "30")
        dt2.row_states.excluded[i] = true
    end
end

env = ScriptEnv()
results = run_script(fg_without; env = env, table = dt2)
# Check Variable Importance and Maximize Desirability on the 7 Table S4 fits
fits = QFStats.FitModelResult[]
rep = last(results)
for y in Symbol.(rep.input[:Y])
    ri = rep.input[:response_models][String(y)]
    push!(fits, QFStats.fit_model(dt2, y, String.(ri[:effects]); center_polynomials = true))
end
vi = QFStats.variable_importance(fits; dt = dt2, n_samples = 2048)
println("\n=== Variable Importance Check (Table S8) ===")
println("Factors: ", vi.factors)
println("Overall Main : ", round.(vi.overall_main; digits=2))
println("Overall Total: ", round.(vi.overall_total; digits=2))
for (r, rn) in enumerate(vi.responses)
    if rn in (:Titer, :APG, :Viability, :HMW, :Oligo)
        println("  ", rpad(string(rn), 10), " Main=", round.(vi.main[r, :]; digits=2), " Total=", round.(vi.total[r, :]; digits=2))
    end
end

# Optimize with exact Table S7 ResponseLimits
lims = [begin
    rl = get_property(column(dt2, f.response), ResponseLimits)
    g = Symbol(replace(lowercase(rl.goal), " " => "_"))
    QFStats.response_limits(g; lower = rl.lower, middle = rl.middle, upper = rl.upper,
                              importance = rl.importance, low_d = rl.low_d, mid_d = rl.mid_d, high_d = rl.high_d)
end for f in fits]
opt = QFStats.maximize_desirability(fits, lims; dt = dt2, trips = 20)
println("\n=== Phase-Dependent Optimization (Table S7 Desirabilities) ===")
println("Overall Desirability = ", round(opt.overall; digits=4))
println("Optimal Factors: ", Dict(k => (v isa Real ? round(v; digits=3) : v) for (k, v) in opt.settings))
for (f, p, d) in zip(fits, opt.predicted, opt.desirabilities)
    println("  ", rpad(string(f.response), 10), " pred=", round(p; digits=2), " d=", round(d; digits=3))
end
