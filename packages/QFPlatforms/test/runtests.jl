using Test
using QFCore
using QFData
using QFStats
using QFPlatforms

function _find(node::ReportNode, T)
    node isa T && return node
    node isa OutlineNode || return nothing
    for child in node.children
        found = _find(child, T)
        found === nothing || return found
    end
    return nothing
end

_all_tables(node::ReportNode) =
    node isa TableNode ? [node] :
    node isa OutlineNode ? reduce(vcat, [_all_tables(c) for c in node.children];
                                  init = TableNode[]) :
    TableNode[]

@testset "QFPlatforms" begin
    sample = sample_table()

    @testset "roles" begin
        r = RoleSpec(y = :Yield, x = [:Temperature])
        @test r.y == [:Yield]
        @test r.x == [:Temperature]
        @test isempty(r.by)
        @test_throws ArgumentError run_platform(:Distribution, sample,
                                                RoleSpec(y = :Nope))
        @test_throws ArgumentError run_platform(:Distribution, sample,
                                                RoleSpec(y = :Yield, weight = :Temperature))
    end

    @testset "Distribution" begin
        rep = run_platform(:Distribution, sample, RoleSpec(y = [:Yield]))
        @test rep.platform === :Distribution
        @test rep.input[:Y] == [:Yield]
        @test rep.script == ["Distribution( Continuous Distribution( Column( :Yield ) ) );"]
        tables = _all_tables(rep.root)
        @test length(tables) == 2                       # Quantiles + Summary Statistics
        @test tables[1].columns == ["Quantile", "Value"]
        @test tables[1].rows[1][1] == "100.0% maximum" && tables[1].rows[end][1] == "0.0% minimum"
        @test tables[2].rows[end][1] == "N" && tables[2].rows[end][2] == 8
        col = rep.root.children[1].children[1]
        @test col isa OutlineNode && col.text == "Yield"
        @test count(c -> c isa PlotNode, col.children) == 2   # histogram + outlier box plot
        # every column by default: continuous first, then categorical
        allrep = run_platform(:Distribution, sample, RoleSpec())
        ncont = length(QFData.numeric_columns(sample)); ncat = length(QFData.categorical_columns(sample))
        @test allrep.input[:Y][1:ncont] == QFData.numeric_columns(sample)
        @test length(_all_tables(allrep.root)) == 2ncont + ncat
    end

    @testset "Distribution options" begin
        dt = DataTable("t"; columns = [
            Column("y", [8.0, 9.0, 10.0, 11.0, 12.0, 9.5, 10.5, missing]),
            Column("g", ["a", "a", "a", "b", "b", "b", "b", "a"]),
            Column("f", [1, 2, 1, 1, 1, 1, 1, 1]),
            Column("kind", ["x", "y", "x", "z", "y", "x", "z", missing])])
        rep = run_platform(:Distribution, dt, RoleSpec(y = [:y, :kind]);
                           options = Dict(:fit => :normal, :test_mean => 10, :test_std_dev => 1.5,
                                          :confidence_intervals => 0.95, :tolerance_interval => 0.9,
                                          :prediction_interval => 3, :normal_quantile_plot => true,
                                          :capability => Dict(:lsl => 7, :usl => 13, :target => 10)),
                           column_options = Dict(:kind => Dict(:test_probabilities => [0.4, 0.3, 0.3])))
        ycol = rep.root.children[1].children[1]
        titles = [c.text for c in ycol.children if c isa OutlineNode]
        for t in ("Quantiles", "Summary Statistics", "Fitted Normal", "Confidence Intervals", "Test Mean",
                  "Test Std Dev", "Tolerance Interval", "Prediction Interval", "Capability Analysis")
             t in titles
        end
        @test count(c -> c isa PlotNode, ycol.children) == 3
        fitted = _find(ycol, OutlineNode)
        gof = first(c for c in ycol.children if c isa OutlineNode && c.text == "Fitted Normal")
        goftab = _all_tables(gof)[2]
        @test goftab.columns == ["Shapiro-Wilk W Test", "W", "Prob<W"]
        cap = first(c for c in ycol.children if c isa OutlineNode && c.text == "Capability Analysis")
        idx = _all_tables(cap)[2]
        pc = QFStats.process_capability([8.0, 9.0, 10.0, 11.0, 12.0, 9.5, 10.5]; lsl = 7, usl = 13, target = 10)
        @test idx.rows[1][1] == "CP" && idx.rows[1][2] ≈ pc.cp
        tm = first(c for c in ycol.children if c isa OutlineNode && c.text == "Test Mean")
        @test _all_tables(tm)[2].rows[1][2] ≈ 0 atol = 1e-12          # mean is exactly 10
        kind = rep.root.children[1].children[2]
        freq = _all_tables(kind)[1]
        @test freq.columns == ["Level", "Count", "Prob", "StdErr Prob", "Cum Prob"]
        @test freq.rows[1] == Any["x", 3, 3 / 7, sqrt((3 / 7) * (4 / 7) / 7), 3 / 7]
        @test freq.rows[end][1] == "N Missing" && freq.rows[end][2] == 1
        @test occursin("Fit Distribution( Normal )", rep.script[1]) && occursin("Capability Analysis( LSL( 7 ), USL( 13 ), Target( 10 ) )", rep.script[1])
        @test occursin("Nominal Distribution( Column( :kind ), Test Probabilities( 1 ) )", rep.script[1])
        # By groups and Freq replication
        repb = run_platform(:Distribution, dt, RoleSpec(y = :y, by = :g, freq = :f))
        @test [c.text for c in repb.root.children] == ["Distributions g=a", "Distributions g=b"]
        @test repb.script == ["Distribution( Continuous Distribution( Column( :y ) ), Freq( :f ), By( :g ) );"]
        ga = _all_tables(repb.root.children[1])[2]
        @test ga.rows[end][2] == 4                                     # a: 8, 9, 9, 10 after replication
        @test ga.rows[1][2] ≈ 9.0                                      # mean of 8, 9, 9, 10
        @test_throws ArgumentError run_platform(:Distribution, dt, RoleSpec(y = :y, weight = :f))
        @test_throws ArgumentError run_platform(:Distribution, dt, RoleSpec(y = :kind);
                                                column_options = Dict(:kind => Dict(:test_probabilities => [0.5, 0.5])))
        @test_throws ArgumentError run_platform(:Distribution, dt, RoleSpec(y = :y); level = 1.5)
    end

    @testset "Correlation" begin
        rep = run_platform(:Correlation, sample, RoleSpec())
        @test occursin("Multivariate(", rep.script[1])
        @test occursin("Correlation Matrix", rep.script[1])
        t = _find(rep.root, TableNode)
        @test t.columns == ["Variable", "Temperature", "Yield", "Replicate"]
        @test length(t.rows) == 3
        @test occursin("Observations per pair", render_text(rep))
        @test_throws ArgumentError run_platform(:Correlation, sample,
                                                RoleSpec(y = [:Yield]))
    end

    @testset "FitModel" begin
        dt = DataTable("fm"; columns = [
            Column("y", [5.1, 4.9, 6.2, 6.8, 7.1, 7.4, 8.9, 9.2, 8.5, 6.0, 7.5, 9.0]),
            Column("g", vcat(repeat(["a", "b", "c"], inner = 3), ["a", "b", "c"])),
            Column("x", [1.0, 1.2, 2.1, 2.4, 2.9, 3.1, 3.9, 4.2, 4.0, 1.5, 2.8, 4.1]),
            Column("yes", ["n", "n", "n", "y", "n", "y", "y", "y", "y", "n", "y", "y"]),
            Column("cnt", [0, 1, 1, 2, 3, 2, 5, 6, 4, 1, 3, 7])])
        sls = run_platform(:FitModel, dt, RoleSpec(y = :y); effects = ["g", "x", "g*x"],
                           options = Dict(:lsmeans => true, :lsmeans_differences => :tukey, :expanded_estimates => true,
                                          :sequential_tests => true, :press => true, :confidence_intervals => true))
        @test sls.platform === :FitModel && sls.input[:personality] === :standard_least_squares
        @test sls.script == ["Fit Model( Y( :y ), Effects( :g, :x, :g * :x ), Personality( \"Standard Least Squares\" ), Run );"]
        r = sls.root.children[1]
        @test sls.root.text == "Fit Group" && sls.root.meta["layout"] == "fit_group"
        @test r.text == "Response y"
        @test r.meta["layout"] == "fit_response"
        @test [c.text for c in r.children] == ["Whole Model", "g", "x", "g*x"]
        r = r.children[1]
        @test [c.text for c in r.children if c isa OutlineNode] ==
              ["Effect Summary", "Actual by Predicted Plot", "Summary of Fit", "Analysis of Variance", "Parameter Estimates", "Effect Tests", "Residual by Predicted Plot",
               "Studentized Residuals", "Sequential (Type 1) Tests", "Expanded Estimates", "Press", "Effect Details"]
        fit = QFStats.fit_model(dt, :y, ["g", "x", "g*x"]; level = 0.95)
        pe = _all_tables([c for c in r.children if c isa OutlineNode && c.text == "Parameter Estimates"][1])[1]
        @test pe.columns[end] == "Upper 95%" && pe.rows[1][2] ≈ fit.estimate[1]
        et = _all_tables([c for c in r.children if c isa OutlineNode && c.text == "Effect Tests"][1])[1]
        @test [row[1] for row in et.rows] == fit.effect_labels
        det = [c for c in r.children if c isa OutlineNode && c.text == "Effect Details"][1]
        @test [c.text for c in det.children] == ["g"]
        lsm = _all_tables(det.children[1])[1]
        @test lsm.columns == ["Level", "Least Sq Mean", "Std Error", "Mean"]
        @test lsm.rows[1][2] ≈ QFStats.lsmeans(fit, "g").lsmean[1]
        @test det.children[1].children[2].text == "LSMeans Differences Tukey HSD"
        two = run_platform(:FitModel, dt, RoleSpec(y = [:y, :x], x = [:g]))
        @test [c.text for c in two.root.children] == ["Effect Summary", "Response y", "Response x"]
        @test occursin("Y( :y, :x )", two.script[1])
        collision = DataTable("same effect label"; columns = [Column("x", dt[:x]), Column("y", dt[:y]),
            Column("x*y", Float64.(1:12)), Column("response", sin.(Float64.(1:12)))])
        coll = run_platform(:FitModel, collision, RoleSpec(y = :response); effects = [":\"x*y\"n", "x*y"])
        es = _all_tables(coll.root)[1]
        @test sort(es.meta["effect_indices"]) == [1, 2]
        @test all(es.meta["effect_terms"][i] == (["x*y"], ["x", "y"])[j] for (i,j) in enumerate(es.meta["effect_indices"]))
        nl = run_platform(:FitModel, dt, RoleSpec(y = :yes, x = [:x, :g]); personality = :nominal_logistic,
                          options = Dict(:wald_tests => true))
        rn = nl.root.children[1]
        @test rn.text == "Nominal Logistic Fit for yes"
        @test [c.text for c in rn.children if c isa OutlineNode] ==
              ["Whole Model Test", "Parameter Estimates", "Effect Likelihood Ratio Tests", "Effect Wald Tests", "Odds Ratios"]
        lres = QFStats.fit_logistic(dt, :yes, ["x", "g"]; level = 0.95)
        wm = _all_tables([c for c in rn.children if c isa OutlineNode && c.text == "Whole Model Test"][1])[1]
        @test wm.rows[1][4] ≈ lres.chisq
        @test occursin("Run( Wald Tests( 1 ) )", nl.script[1])
        set_modeling_type!(dt, :g, :Ordinal)
        ol = run_platform(:FitModel, dt, RoleSpec(y = :g, x = [:x]); personality = :ordinal_logistic)
        @test ol.root.children[1].text == "Ordinal Logistic Fit for g"
        set_modeling_type!(dt, :g, :Nominal)
        glm = run_platform(:FitModel, dt, RoleSpec(y = :cnt, x = [:x]); personality = :generalized_linear_model,
                           options = Dict(:glm_distribution => :poisson, :link => :log))
        rg = glm.root.children[1]
        @test rg.text == "Generalized Linear Model Fit"
        @test occursin("GLM Distribution( \"Poisson\" ), Link Function( \"Log\" )", glm.script[1])
        gres = QFStats.fit_glm(dt, :cnt, ["x"]; distribution = :poisson, link = :log)
        gof = _all_tables([c for c in rg.children if c isa OutlineNode && c.text == "Whole Model Test"][1])
        @test gof[2].rows[2][1] == "Deviance" && gof[2].rows[2][2] ≈ gres.deviance
        tm = [6, 6, 6, 6, 7, 9, 10, 10, 11, 13, 16, 17, 19, 20, 22, 23, 25, 32, 32, 34, 35]
        cm = [0, 0, 0, 1, 0, 1, 0, 1, 1, 0, 0, 1, 1, 1, 0, 0, 1, 1, 1, 1, 1]
        tc = [1, 1, 2, 2, 3, 4, 4, 5, 5, 8, 8, 8, 8, 11, 11, 12, 12, 15, 17, 22, 23]
        gehan = DataTable("gehan"; columns = [Column("time", vcat(tm, tc)), Column("censor", vcat(cm, zeros(Int, 21))),
                                              Column("group", vcat(fill("6-MP", 21), fill("Control", 21)))])
        ps = run_platform(:FitModel, gehan, RoleSpec(y = :time, x = [:group]); personality = :parametric_survival,
                          options = Dict(:censor => :censor, :distribution => :weibull))
        rp = ps.root.children[1]
        @test rp.text == "Parametric Survival Fit"
        @test occursin("Distribution( Weibull ), Censor( :censor )", ps.script[1])
        pres = QFStats.fit_parametric_survival(gehan, :time, ["group"]; censor = :censor, distribution = :weibull)
        pet = _all_tables([c for c in rp.children if c isa OutlineNode && c.text == "Parameter Estimates"][1])[1]
        @test pet.rows[end][1] == "Scale" && pet.rows[end][2] ≈ pres.sigma
        ph = run_platform(:FitModel, gehan, RoleSpec(y = :time, x = [:group]); personality = :proportional_hazard,
                          options = Dict(:censor => :censor, :baseline_survival => true))
        rh = ph.root.children[1]
        @test rh.text == "Proportional Hazards Fit"
        @test [c.text for c in rh.children if c isa OutlineNode] ==
              ["Whole Model Test", "Parameter Estimates", "Effect Likelihood Ratio Tests", "Risk Ratios", "Baseline Survival at mean"]
        hres = QFStats.fit_proportional_hazards(gehan, :time, ["group"]; censor = :censor)
        rr = _all_tables([c for c in rh.children if c isa OutlineNode && c.text == "Risk Ratios"][1])[1]
        @test rr.rows[1][1] == "group[6-MP/Control]" && rr.rows[1][2] ≈ hres.risk_ratios[1].ratio
        bl = _all_tables([c for c in rh.children if c isa OutlineNode && c.text == "Baseline Survival at mean"][1])[1]
        @test length(bl.rows) == 17
        byr = run_platform(:FitModel, dt, RoleSpec(y = :y, x = [:x], by = :yes))
        @test [c.text for c in byr.root.children] == ["Fit Model yes=n", "Fit Model yes=y"]
        for (group, label) in zip(byr.root.children, ["n", "y"])
            actual = _find(group, PlotNode).spec.data["actual"]
            @test actual ≈ dt[:y][findall(==(label), dt[:yes])]
        end
        @test_throws ArgumentError run_platform(:FitModel, dt, RoleSpec(y = :y, x = [:x]); personality = :mixed)
        @test_throws ArgumentError run_platform(:FitModel, dt, RoleSpec(y = :y))
        @test_throws ArgumentError run_platform(:FitModel, dt, RoleSpec(x = [:x]))
        @test_throws ArgumentError run_platform(:FitModel, dt, RoleSpec(y = [:yes, :y], x = [:x]); personality = :nominal_logistic)
    end

    @testset "unimplemented platforms" begin
        @test_throws ArgumentError run_platform(:Partition, sample, RoleSpec())
        @test :Distribution in platform_names()
    end

    @testset "Fit Y by X" begin
        dt = DataTable("fyx"; columns = [
            Column("y", [5.1, 4.9, 6.2, 6.8, 7.1, 7.4, 8.9, 9.2, 8.5, 6.0, 7.5, 9.0]),
            Column("g", vcat(repeat(["a", "b", "c"], inner = 3), ["a", "b", "c"])),
            Column("x", [1.0, 1.2, 2.1, 2.4, 2.9, 3.1, 3.9, 4.2, 4.0, 1.5, 2.8, 4.1]),
            Column("yes", ["n", "n", "n", "y", "n", "y", "y", "y", "y", "n", "y", "y"]),
            Column("by", vcat(fill("p", 6), fill("q", 6))),
            Column("f", [1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1])])
        ow = run_platform(:FitYbyX, dt, RoleSpec(y = :y, x = :g); options = Dict(:means_std_dev => true, :compare_means => [:tukey]))
        @test ow.input[:analysis] == :Oneway
        @test occursin("Oneway( Y( :y ), X( :g )", ow.script[1])
        r = ow.root.children[1]
        @test r.text == "Oneway Analysis of y By g"
        @test [c.text for c in r.children if c isa OutlineNode] == ["Oneway Anova", "Means and Std Deviations", "Means Comparisons"]
        anova = [c for c in r.children if c isa OutlineNode && c.text == "Oneway Anova"][1].children
        mv = [c for c in anova if c isa OutlineNode && c.text == "Means for Oneway Anova"][1]
        ya = [5.1, 4.9, 6.2, 6.0]; yb = [6.8, 7.1, 7.4, 7.5]; yc = [8.9, 9.2, 8.5, 9.0]
        a = QFStats.oneway_anova([ya, yb, yc]; levels = ["a", "b", "c"], level = 0.95)
        @test _all_tables(mv)[1].rows[1][3] ≈ a.means[1]
        @test _all_tables(mv)[1].rows[2][2] == 4
        comp = [c for c in r.children if c isa OutlineNode && c.text == "Means Comparisons"][1]
        @test comp.children[1].text == "Comparisons for all pairs using Tukey-Kramer HSD"
        @test comp.children[1].children[1] isa TableNode
        @test comp.children[1].children[1].columns == ["Confidence Quantile", "Alpha"]
        @test [c.text for c in comp.children[1].children if c isa OutlineNode] ==
              ["LSD Threshold Matrix", "Connecting Letters Report", "Ordered Differences Report"]
        two = DataTable("two"; columns = [Column("y", vcat(ya, yb)), Column("g", vcat(fill("a", 4), fill("b", 4)))])
        ow2 = run_platform(:FitYbyX, two, RoleSpec(y = :y, x = :g);
                           options = Dict(:anova => false, :t_test => true, :unequal_variances => true,
                                          :nonparametric => :wilcoxon, :equivalence => 1.0))
        r2 = ow2.root.children[1]
        @test isempty([c for c in r2.children if c isa OutlineNode && c.text == "Oneway Anova"])
        ttab = _all_tables([c for c in r2.children if c isa OutlineNode && c.text == "t Test"][1])[1]
        t = QFStats.two_sample_means(ya, yb; pooled = false)
        @test ttab.rows[1][1] == "Difference" && ttab.rows[1][2] ≈ t.difference
        uv = [c for c in r2.children if c isa OutlineNode && c.text == "Tests that the Variances are Equal"][1]
        @test length(_all_tables(uv)) == 3
        np = [c for c in r2.children if c isa OutlineNode && c.text == "Wilcoxon / Kruskal-Wallis Tests (Rank Sums)"][1]
        rt = QFStats.rank_scores_test([ya, yb]; scores = :wilcoxon)
        @test _all_tables(np)[1].rows[1][3] ≈ rt.score_sum[1]
        @test length(_all_tables(np)) == 3
        @test any(c isa OutlineNode && c.text == "Equivalence Test" for c in r2.children)
        @test occursin("t Test( 1 ), Unequal Variances( 1 ), Wilcoxon Test( 1 ), Equivalence Test( 1.0 )", ow2.script[1])
        @test_throws ArgumentError run_platform(:FitYbyX, dt, RoleSpec(y = :y, x = :g); options = Dict(:t_test => true))
        bv = run_platform(:FitYbyX, dt, RoleSpec(y = :y, x = :x);
                          options = Dict(:fit_line => true, :fit_polynomial => 2, :fit_mean => true,
                                         :density_ellipse => 0.95, :paired_t => true))
        @test bv.input[:analysis] == :Bivariate
        rb = bv.root.children[1]
        @test rb.text == "Bivariate Fit of y By x"
        lf = [c for c in rb.children if c isa OutlineNode && c.text == "Linear Fit"][1]
        fit = QFStats.fit_model(dt, :y, ["x"]; level = 0.95)
        @test _all_tables(lf)[end].rows[2][2] ≈ fit.estimate[2]
        @test occursin("y = ", lf.children[1].text)
        poly = [c for c in rb.children if c isa OutlineNode && c.text == "Polynomial Fit Degree=2"][1]
        @test length(_all_tables(poly)) >= 3
        fm = [c for c in rb.children if c isa OutlineNode && c.text == "Fit Mean"][1]
        @test _all_tables(fm)[1].rows[1][2] ≈ sum(dt["y"]) / 12
        ell = [c for c in rb.children if c isa OutlineNode && c.text == "Bivariate Normal Ellipse P=0.95"][1]
        @test _all_tables(ell)[1].rows[1][4] ≈ QFStats.correlation_matrix(dt, [:x, :y]).matrix[1, 2]
        pt = [c for c in rb.children if c isa OutlineNode && c.text == "Paired t test"][1]
        @test _all_tables(pt)[1].rows[6][2] == 12
        @test_throws ArgumentError run_platform(:FitYbyX, dt, RoleSpec(y = :y, x = :x); options = Dict(:fit_spline => true))
        ct = run_platform(:FitYbyX, dt, RoleSpec(y = :yes, x = :by, freq = :f);
                          options = Dict(:agreement => true, :relative_risk => true, :odds_ratio => true))
        @test ct.input[:analysis] == :Contingency
        rc = ct.root.children[1]
        @test rc.text == "Contingency Analysis of yes By by"
        tab = _all_tables(rc)[1]
        @test tab.meta["counts"] == [5 2; 1 5]
        tests = _all_tables([c for c in rc.children if c isa OutlineNode && c.text == "Tests"][1])
        @test tests[1].rows[1][1] == 13 && tests[1].rows[1][2] == 1
        @test tests[2].rows[1][1] == "Likelihood Ratio"
        @test tests[3].rows[3][1] == "2-Tail" && tests[3].rows[1][1] == "Left"
        kap = _all_tables([c for c in rc.children if c isa OutlineNode && c.text == "Agreement Statistic"][1])[1]
        @test kap.rows[1][1] ≈ 46 / 85
        orr = _all_tables([c for c in rc.children if c isa OutlineNode && c.text == "Odds Ratio"][1])[1]
        @test orr.rows[1][1] ≈ 12.5
        rrr = _all_tables([c for c in rc.children if c isa OutlineNode && c.text == "Relative Risk"][1])[1]
        @test rrr.rows[1][2] ≈ 30 / 7
        lg = run_platform(:FitYbyX, dt, RoleSpec(y = :yes, x = :x); options = Dict(:inverse_prediction => 0.5))
        @test lg.input[:analysis] == :Logistic
        rl = lg.root.children[1]
        @test rl.text == "Logistic Fit of yes By x"
        lres = QFStats.fit_logistic(dt, :yes, ["x"]; level = 0.95)
        pe = _all_tables([c for c in rl.children if c isa OutlineNode && c.text == "Parameter Estimates"][1])[1]
        @test pe.rows[1][2] ≈ lres.parameters[1].estimate
        ip = [c for c in rl.children if c isa OutlineNode && c.text == "Inverse Prediction"][1]
        b0 = lres.parameters[1].estimate; b1 = lres.parameters[2].estimate
        @test _all_tables(ip)[1].rows[1][2] ≈ -b0 / b1
        byrep = run_platform(:FitYbyX, dt, RoleSpec(y = :y, x = :x, by = :by); options = Dict(:fit_line => true))
        @test [c.text for c in byrep.root.children] == ["Bivariate Fit of y By x by=p", "Bivariate Fit of y By x by=q"]
        @test occursin("By( :by )", byrep.script[1])
        @test_throws ArgumentError run_platform(:FitYbyX, dt, RoleSpec(y = [:y, :x], x = :x))
        @test_throws ArgumentError run_platform(:FitYbyX, dt, RoleSpec(y = :y))
    end

    @testset "Multivariate family" begin
        n = 60
        z1 = [sin(3.1 * i) for i in 1:n]; z2 = [cos(1.7 * i) for i in 1:n]
        z3 = [sin(0.9 * i) + 0.3 * cos(4.0 * i) for i in 1:n]
        mv = DataTable("mv"; columns = [Column("a", z1), Column("b", z2), Column("c", z3),
                                        Column("g", [i <= 30 ? "u" : "v" for i in 1:n]),
                                        Column("lab", ["r$i" for i in 1:n]), Column("f", [2 for _ in 1:n])])
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        rep = run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b, :c]);
                           options = Dict(:correlation_probability => true, :ci_of_correlation => true,
                                          :covariance_matrix => true, :pairwise_correlations => true,
                                          :inverse_correlations => true, :partial_correlations => true,
                                          :nonparametric => true, :cronbach_alpha => true,
                                          :standardized_alpha => true, :outlier_analysis => true,
                                          :simple_statistics => true, :hotelling => true,
                                          :density_ellipses => true))
        @test rep.platform === :Multivariate && rep.root.text == "Multivariate"
        @test rep.root.children[1].text == "Correlations"
        @test rep.root.children[2] isa PlotNode && rep.root.children[2].spec.kind === :scatterplot_matrix
        mres = QFStats.multivariate(mv, [:a, :b, :c]; nonparametric = true)
        corr = _all_tables(rep.root.children[1])[1]
        @test corr.columns == ["Variable", "a", "b", "c"] && corr.meta["matrix"] ≈ mres.correlation
        @test isapprox(_all_tables(outline(rep.root, "Correlation Probability"))[1].meta["matrix"],
                       mres.probability; nans = true)
        pw = _all_tables(outline(rep.root, "Pairwise Correlations"))[1]
        @test pw.columns == ["Variable", "by Variable", "Correlation", "Count", "Lower 95%", "Upper 95%", "Signif Prob"]
        @test pw.rows[1][1] == "b" && pw.rows[1][2] == "a" && pw.rows[1][3] ≈ mres.correlation[1, 2]
        @test pw.rows[1][4] == n && pw.rows[1][5] ≈ mres.lower[1, 2] && pw.rows[1][7] ≈ mres.probability[1, 2]
        @test length(pw.rows) == 3
        @test _all_tables(outline(rep.root, "Inverse Correlations"))[1].meta["matrix"] ≈ mres.inverse_correlation
        sp = _all_tables(outline(rep.root, "Nonparametric: Spearman's ρ"))[1]
        @test sp.columns[3] == "Spearman ρ" && sp.rows[1][3] ≈ mres.spearman[1, 2]
        @test _all_tables(outline(rep.root, "Nonparametric: Kendall's τ"))[1].rows[2][3] ≈ mres.kendall[1, 3]
        ca = QFStats.cronbach_alpha(mv, [:a, :b, :c])
        cr = _all_tables(outline(rep.root, "Cronbach's α"))
        @test cr[1].rows[1] == Any["Entire set", ca.alpha, ca.standardized_alpha]
        @test cr[2].columns == ["Excluded Col", "α"] && cr[2].rows[2][2] ≈ ca.alpha_excluding[2]
        oa = outline(rep.root, "Outlier Analysis")
        @test [c.text for c in oa.children] == ["Mahalanobis Distances", "Jackknife Distances", "T Square"]
        od = QFStats.outlier_distances(mv, [:a, :b, :c])
        @test _all_tables(oa.children[1])[1].meta["distances"][3] ≈ od.mahalanobis[3]
        @test _all_tables(oa.children[3])[1].meta["ucl"] ≈ od.t2_ucl
        ss = outline(rep.root, "Simple Statistics")
        @test [c.text for c in ss.children] == ["Univariate Simple Statistics", "Multivariate Simple Statistics"]
        @test _all_tables(ss)[1].rows[1][2] ≈ sum(z1) / n && _all_tables(ss)[2].rows[1][4] == n
        ht = _all_tables(outline(rep.root, "Hotelling's T² Test"))
        h3 = QFStats.hotelling_t2(mv, [:a, :b, :c]; mu0 = zeros(3))
        @test ht[2].rows[1][1] ≈ h3.t2 && ht[2].rows[1][5] ≈ h3.pvalue
        s1 = rep.script[1]
        @test startswith(s1, "Multivariate( Y( :a, :b, :c ), Estimation Method( \"Row-wise\" )")
        for frag in ("Spearman's Rho( 1 )", "Hoeffding's D( 1 )", "T Square( 1 )", "Cronbach's Alpha( 1 )",
                     "Hotelling's T Square Test( 0.0, 0.0, 0.0 )", "Scatterplot Matrix( Density Ellipses( 1 ) )")
            @test occursin(frag, s1)
        end
        pwrep = run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b]);
                             options = Dict(:estimation_method => :pairwise))
        @test occursin("Estimation Method( \"Pairwise\" )", pwrep.script[1])
        frep = run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b], freq = :f);
                            options = Dict(:pairwise_correlations => true))
        @test _all_tables(outline(frep.root, "Pairwise Correlations"))[1].rows[1][4] == 2n
        @test _all_tables(frep.root.children[1])[1].meta["matrix"] ≈ QFStats.multivariate(mv, [:a, :b]).correlation
        @test occursin("Freq( :f )", frep.script[1])
        byrep = run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b], by = :g))
        @test [c.text for c in byrep.root.children] == ["Multivariate g=u", "Multivariate g=v"]
        @test occursin("By( :g )", byrep.script[1])
        @test_throws ArgumentError run_platform(:Multivariate, mv, RoleSpec(y = :a))
        @test_throws ArgumentError run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b]);
                                                options = Dict(:estimation_method => :reml))
        @test_throws ArgumentError run_platform(:Multivariate, mv, RoleSpec(y = [:a, :b], weight = :f))

        pca = run_platform(:PrincipalComponents, mv, RoleSpec(y = [:a, :b, :c]);
                           options = Dict(:loading_matrix => true, :scree_plot => true))
        @test pca.root.text == "Principal Components: on Correlations"
        pc = QFStats.principal_components(mv, [:a, :b, :c])
        @test _all_tables(outline(pca.root, "Eigenvalues"))[1].meta["eigenvalues"] ≈ pc.eigenvalues
        ev = _all_tables(outline(pca.root, "Eigenvectors"))[1]
        @test ev.columns == ["Variable", "Prin1", "Prin2", "Prin3"] && ev.rows[2][3] ≈ pc.eigenvectors[2, 2]
        @test _all_tables(outline(pca.root, "Loading Matrix"))[1].rows[1][2] ≈ pc.loadings[1, 1]
        @test any(c -> c isa PlotNode && c.spec.kind === :scree_plot, pca.root.children)
        @test occursin("\"on Correlations\"", pca.script[1]) && occursin("Loading Matrix( 1 )", pca.script[1])
        @test run_platform(:PrincipalComponents, mv, RoleSpec(y = [:a, :b, :c]);
                           options = Dict(:on => :covariances)).root.text == "Principal Components: on Covariances"

        fa = run_platform(:FactorAnalysis, mv, RoleSpec(y = [:a, :b, :c]); options = Dict(:nfactors => 1))
        fres = QFStats.factor_analysis(mv, [:a, :b, :c]; nfactors = 1)
        @test _all_tables(outline(fa.root, "Final Communality Estimates"))[1].rows[1][2] ≈ fres.communalities[1]
        ve = _all_tables(outline(fa.root, "Variance Explained by Each Factor"))[1]
        @test ve.rows[1][2] ≈ fres.variance_explained[1] && ve.rows[1][3] ≈ 100 * fres.variance_explained[1] / 3
        @test any(c -> c isa OutlineNode && c.text == "Rotated Factor Loading", fa.root.children)
        @test occursin("Factoring Method( \"Principal Axis\" )", fa.script[1]) &&
              occursin("Number of Factors( 1 )", fa.script[1]) && occursin("Rotation Method( \"Varimax\" )", fa.script[1])
        fan = run_platform(:FactorAnalysis, mv, RoleSpec(y = [:a, :b, :c]);
                           options = Dict(:nfactors => 1, :rotation => :none))
        @test !any(c -> c isa OutlineNode && c.text == "Rotated Factor Loading", fan.root.children)
        @test_throws ArgumentError run_platform(:FactorAnalysis, mv, RoleSpec(y = [:a, :b]))

        dr = run_platform(:Discriminant, mv, RoleSpec(x = :g, y = [:a, :b, :c]);
                          options = Dict(:discriminant_scores => true, :show_distances => true))
        @test dr.root.text == "Discriminant Analysis"
        dres = QFStats.discriminant(mv, :g, [:a, :b, :c])
        cd = _all_tables(outline(dr.root, "Canonical Details"))
        @test cd[1].columns[5] == "Likelihood Ratio" &&
              cd[1].rows[1][5] ≈ QFStats.canonical_tests(dres).likelihood_ratio[1]
        @test cd[1].rows[1][4] ≈ dres.canonical_correlations[1]
        @test [r[1] for r in cd[2].rows] == ["Wilks' Lambda", "Pillai's Trace", "Hotelling-Lawley", "Roy's Max Root"]
        @test cd[3].columns == ["Variable", "Canon1"]
        ssum = _all_tables(outline(dr.root, "Score Summaries"))
        @test ssum[1].rows[1][3] == dres.misclassified && ssum[2].meta["counts"] == dres.counts
        ds = _all_tables(outline(dr.root, "Discriminant Scores"))[1]
        @test ds.columns[1:8] == ["Row", "Actual", "SqDist(Actual)", "Prob(Actual)", "-Log(Prob)", "Predicted",
                                  "Prob(Pred)", "Misclassified"]
        @test ds.columns[9:10] == ["SqDist[u]", "SqDist[v]"] && length(ds.rows) == n
        @test ds.rows[1][8] in ("", "*")
        @test startswith(dr.script[1], "Discriminant( X( :g ), Y( :a, :b, :c )") &&
              occursin("Discriminant Method( \"Linear, Common Covariance\" )", dr.script[1]) &&
              occursin("Show Distances to Each Group( 1 )", dr.script[1])
        dq = run_platform(:Discriminant, mv, RoleSpec(x = :g, y = [:a, :b]);
                          options = Dict(:method => :quadratic, :priors => :proportional))
        @test occursin("Quadratic, Different Covariances", dq.script[1]) &&
              occursin("Proportional to Occurrence( 1 )", dq.script[1])
        @test_throws ArgumentError run_platform(:Discriminant, mv, RoleSpec(y = [:a, :b]))
        @test_throws ArgumentError run_platform(:Discriminant, mv, RoleSpec(x = :g, y = [:a]);
                                                options = Dict(:method => :wide))

        cx = vcat(collect(1.0:10.0), collect(50.0:59.0), collect(100.0:109.0))
        cdt = DataTable("cl"; columns = [Column("x", cx), Column("lab", ["r$i" for i in 1:30])])
        hc = run_platform(:HierarchicalCluster, cdt, RoleSpec(y = :x);
                          options = Dict(:method => :single, :nclusters => 3, :standardize => false, :label => :lab))
        @test hc.root.text == "Hierarchical Clustering"
        hres = QFStats.hierarchical_cluster(cdt, [:x]; method = :single, nclusters = 3, standardize = false)
        hist = _all_tables(outline(hc.root, "Clustering History"))[1]
        @test hist.columns == ["Number of Clusters", "Distance", "Leader", "Joiner"]
        @test hist.rows[1][1] == 29 && hist.rows[1][2] ≈ QFStats.clustering_history(hres).distance[1]
        @test hist.rows[1][3] isa String && startswith(hist.rows[1][3], "r")
        cs = _all_tables(outline(hc.root, "Cluster Summary"))[1]
        @test cs.columns == ["Cluster", "Count", "x"] && cs.meta["assignment"] == hres.assignment
        @test sort([r[2] for r in cs.rows]) == [10, 10, 10]
        @test any(c -> c isa PlotNode && c.spec.kind === :dendrogram, hc.root.children)
        @test occursin("Number of Clusters( 3 )", hc.script[1]) && occursin("Label( :lab )", hc.script[1]) &&
              occursin("Method( \"Single\" )", hc.script[1]) && occursin("Standardize Data( 0 )", hc.script[1])
        @test_throws ArgumentError run_platform(:HierarchicalCluster, cdt, RoleSpec(y = :x))

        km = run_platform(:KMeansCluster, cdt, RoleSpec(y = :x);
                          options = Dict(:nclusters => 3, :seed => 7, :standardize => false))
        kres = QFStats.kmeans_cluster(cdt, [:x]; nclusters = 3, seed = 7, standardize = false)
        cm = _all_tables(outline(km.root, "Cluster Means"))[1]
        @test length(cm.rows) == 3 && cm.rows[1][2] ≈ kres.means[1, 1]
        @test _all_tables(outline(km.root, "Cluster Standard Deviations"))[1].rows[1][2] ≈ kres.stds[1, 1]
        @test sort([r[2] for r in _all_tables(outline(km.root, "Cluster Summary"))[1].rows]) == [10, 10, 10]
        @test occursin("Number of Clusters( 3 )", km.script[1]) && occursin("Standardize Data( 0 )", km.script[1])
        @test_throws ArgumentError run_platform(:KMeansCluster, cdt, RoleSpec(y = :x))

        pls = run_platform(:PartialLeastSquares, mv, RoleSpec(y = [:a, :b], x = [:c]);
                           options = Dict(:nfactors => 1, :validation => :none, :loadings => true))
        pres = QFStats.partial_least_squares(mv, [:a, :b], [:c]; nfactors = 1)
        @test pls.root.text == "Partial Least Squares"
        mc = _all_tables(outline(pls.root, "Model Comparison Summary"))[1]
        @test mc.rows[1][1] == "NIPALS" && mc.rows[1][2] == 1 && mc.rows[1][4] ≈ sum(pres.y_percent)
        fit = outline(pls.root, "NIPALS Fit with 1 Factors")
        co = _all_tables(outline(fit, "Model Coefficients for Original Data"))[1]
        @test co.columns == ["X Effects", "a", "b"] && co.rows[2][2] ≈ pres.coefficients[1, 1] &&
              co.rows[1][3] ≈ pres.intercept[2]
        @test _all_tables(outline(fit, "Variable Importance Plot"))[1].rows[1][2] ≈ pres.vip[1]
        @test _all_tables(outline(fit, "X Loadings"))[1].columns == ["Variable", "Factor1"]
        @test occursin("Fit( Method( NIPALS ), Number of Factors( 1 ) )", pls.script[1]) &&
              !occursin("Validation Method", pls.script[1])
        cvp = run_platform(:PartialLeastSquares, mv, RoleSpec(y = [:a, :b], x = [:c]);
                           options = Dict(:seed => 3, :folds => 5))
        fitcv = outline(cvp.root, "NIPALS Fit with 1 Factors")
        @test any(c -> c isa TableNode && c.columns == ["Number of Factors", "Root Mean PRESS"], fitcv.children)
        @test occursin("Validation Method( KFold( 5 ) )", cvp.script[1])
        @test_throws ArgumentError run_platform(:PartialLeastSquares, mv, RoleSpec(y = :a))
        @test platform_names() ⊇ [:Multivariate, :PrincipalComponents, :FactorAnalysis, :Discriminant,
                                   :HierarchicalCluster, :KMeansCluster, :PartialLeastSquares]
    end

    @testset "Control Chart and Pareto" begin
        vals = [10.1, 9.9, 10.3, 10.0, 9.8, 10.2, 10.4, 9.7, 10.1, 10.0, 9.9, 10.2, 10.5, 9.6, 10.0,
                10.3, 9.8, 10.1, 10.2, 9.9, 10.0, 10.4, 9.7, 10.1, 9.9, 10.2, 10.0, 9.8, 10.3, 10.1,
                10.6, 9.5, 10.0, 10.2, 9.9, 10.1, 10.3, 9.8, 10.0, 10.2]
        s = repeat(1:8; inner = 5)
        ph = [i <= 20 ? "A" : "B" for i in 1:40]
        cdt = DataTable("cc"; columns = [Column("y", vals), Column("s", s), Column("ph", ph),
                                         Column("g", [isodd(i) ? "u" : "v" for i in 1:40])])
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        plot(node) = [c for c in node.children if c isa PlotNode][1]
        rep = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s))
        @test rep.platform === :ControlChart && rep.input[:chart] === :xbar_r
        @test [c.text for c in rep.root.children] == ["XBar of y", "R of y"]
        xb = QFStats.xbar_chart(vals, s)
        rc = QFStats.r_chart(vals, s)
        xn = rep.root.children[1]
        px = plot(xn)
        @test px.spec.kind === :control_chart && px.spec.data["statistic"] ≈ xb.statistic
        @test px.spec.data["ucl"] ≈ xb.ucl && px.spec.options["ylabel"] == "Mean of y"
        lim = _all_tables(outline(xn, "Limits"))[1]
        limd = Dict(r[1] => r[2] for r in lim.rows)
        @test lim.columns == ["Parameter", "Value"] && limd["Sigma"] ≈ xb.sigma
        @test limd["UCL"] ≈ xb.ucl[1] && limd["Avg"] ≈ xb.mean && limd["Sample Size"] == 5
        @test plot(rep.root.children[2]).spec.data["statistic"] ≈ rc.statistic
        @test rep.script[1] == "Control Chart( Chart Col( :y, XBar, R ), Sample Label( :s ), K Sigma( 3 ) );"
        rep5 = run_platform(:ControlChart, cdt, RoleSpec(y = :y);
                            options = Dict(:sample_size => 5, :box_plots => true, :tests => true,
                                           :capability => Dict(:lsl => 9, :usl => 11), :oc_curve => true))
        @test rep5.input[:chart] === :xbar_r
        x5 = rep5.root.children[1]
        @test plot(x5).spec.data["statistic"] ≈ xb.statistic && plot(x5).spec.options["box_plots"] == true
        for frag in ("Chart Col( :y, XBar( Box Plots ), R )", "Sample Size( 5 )", "All Tests( 1 )",
                     "Capability( LSL( 9 ), USL( 11 ) )", "OC Curve( 1 )")
            @test occursin(frag, rep5.script[1])
        end
        @test any(c -> c isa OutlineNode && c.text == "Tests", x5.children)
        cap = _all_tables(outline(x5, "Capability Analysis"))
        @test cap[2].rows[1][1] == "CP" && cap[2].rows[1][2] ≈ 2 / (6 * xb.sigma)
        @test plot(outline(x5, "OC Curve")).spec.kind === :oc_curve
        xs = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:chart => :xbar_s))
        @test [c.text for c in xs.root.children] == ["XBar of y", "S of y"]
        @test plot(xs.root.children[1]).spec.data["ucl"] ≈ QFStats.xbar_chart(vals, s; sigma_from = :std).ucl
        imr = run_platform(:ControlChart, cdt, RoleSpec(y = :y))
        @test imr.input[:chart] === :imr
        @test [c.text for c in imr.root.children] == ["Individual Measurement of y", "Moving Range of y"]
        @test plot(imr.root.children[1]).spec.data["ucl"][1] ≈ QFStats.individual_chart(vals).ucl[1]
        @test occursin("Chart Col( :y, Individual Measurement, Moving Range )", imr.script[1])
        @testset "Tablet production: stable process with a lower specification" begin
            dissolution = [
                75.85, 73.77, 73.43, 72.86, 74.22, 69.46, 74.98, 75.03, 65.11, 72.19,
                64.55, 73.64, 71.08, 71.26, 74.87, 67.84, 72.57, 75.28, 74.11, 64.15,
                72.53, 68.63, 75.82, 74.93, 70.83, 80.03, 71.96, 65.67, 78.12, 74.05,
                71.12, 73.30, 70.03, 71.77, 80.23, 75.87, 72.94, 72.44, 73.33, 78.89,
                73.26, 72.50, 76.67, 74.08, 75.50, 74.60, 74.04, 70.56, 72.11, 73.44,
                72.54, 73.66, 77.56, 66.34, 76.19, 71.27, 66.70, 71.51, 72.88, 71.50,
                71.32, 66.84, 74.20, 71.89, 69.89, 79.07, 74.15, 67.88, 73.98, 75.08,
                72.63, 70.68, 71.35, 70.76, 71.05, 75.55, 73.20, 77.37, 77.55, 80.13,
                75.19, 74.82, 73.16, 71.95, 76.85, 70.34, 79.26, 71.35, 66.17, 68.14,
            ]
            tablets = DataTable("Tablet Production"; columns = [Column("Dissolution", dissolution;
                properties = [SpecLimits(lsl = 70)])])
            roles = RoleSpec(y = :Dissolution)
            report = run_platform(:ControlChart, tablets, roles)
            panel = only(report.root.children)
            @test panel.text == "Individual & Moving Range chart of Dissolution"
            charts = outline(panel, "Control Charts")
            @test length(charts.children) == 2
            @test !haskey(plot(first(charts.children)).spec.options, "lsl")
            limits = outline(panel, "Dissolution Limit Summaries")
            rows = first(limits.children).rows
            @test Float64.(rows[1][2:4]) ≈ [62.36474, 72.86056, 83.35637] atol = 1e-5
            @test Float64.(rows[2][2:4]) ≈ [0, 3.947753, 12.89546] atol = 1e-5
            analysis = outline(limits, "Process Capability Analysis")
            summary = Dict(first(row) => last(row) for row in only(_all_tables(outline(analysis, "Process Summary"))).rows)
            @test summary["N"] == 90 && summary["LSL"] == 70 && !haskey(summary, "USL")
            @test summary["Within Sigma"] ≈ 3.498605 atol = 1e-6
            @test summary["Overall Sigma"] ≈ 3.512134 atol = 1e-6
            @test summary["Stability Index"] ≈ 1.003867 atol = 1e-6
            for (label, indices, expected) in [("Within", ["Cpk", "Cpl"], [0.273, 0.186, 0.357]),
                                                ("Overall", ["Ppk", "Ppl"], [0.271, 0.191, 0.350])]
                estimates = only(_all_tables(outline(analysis, "$label Sigma Capability"))).rows
                @test first.(estimates) == indices
                @test estimates[1][2:end] == estimates[2][2:end]
                @test Float64.(estimates[1][2:end]) ≈ expected atol = 0.002
            end
            outside = only(_all_tables(outline(analysis, "Nonconformance"))).rows
            @test first.(outside) == ["Below LSL", "Total Outside"]
            @test outside[1][2:end] == outside[2][2:end]
            @test Float64.(outside[1][2:end]) ≈ [15.5556, 20.6785, 20.7686] atol = 0.0001
            @test plot(outline(analysis, "Histogram")).spec.options["lsl"] == 70
            plain = run_platform(:ControlChart, tablets, roles; options = Dict(:auto_capability => false))
            @test length(plain.root.children) == 2 && occursin("Auto Capability( 0 )", only(plain.script))
            tablets.row_states.excluded[6] = true
            override = run_platform(:ControlChart, tablets, roles; options = Dict(:chart => :im,
                :capability => Dict(:lsl => 69, :usl => 80), :show_spec_limits => true))
            single = plot(only(outline(only(override.root.children), "Control Charts").children)).spec
            @test single.options["lsl"] == 69 && single.options["usl"] == 80
            @test length(single.data["statistic"]) == 89
            @test_throws ArgumentError QFStats.process_capability(dissolution; lsl = 70, sigma_df = 0)
        end
        phr = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:phase => :ph))
        plim = _all_tables(outline(phr.root.children[1], "Limits"))[1]
        @test plim.columns == ["Phase", "Parameter", "Value"] && count(r -> r[2] == "Avg", plim.rows) == 2
        @test plot(phr.root.children[1]).spec.data["phase"] == vcat(fill("A", 4), fill("B", 4))
        @test plot(phr.root.children[1]).spec.data["ucl"][1] ≈ QFStats.xbar_chart(vals[1:20], s[1:20]).ucl[1]
        @test occursin("Phase( :ph )", phr.script[1])
        ew = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:chart => :ewma, :weight => 0.3))
        @test ew.root.children[1].text == "EWMA of y"
        @test plot(ew.root.children[1]).spec.data["statistic"] ≈ QFStats.ewma_chart(vals, s; weight = 0.3).statistic
        @test occursin("EWMA( Weight( 0.3 ) )", ew.script[1])
        cu = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:chart => :cusum, :h => 4, :shift => 1))
        cn = cu.root.children[1]
        @test cn.text == "CUSUM of y" && plot(cn).spec.kind === :cusum
        @test plot(cn).spec.data["high"] ≈ QFStats.cusum_chart(vals, s; h = 4, shift = 1).high
        @test _all_tables(outline(cn, "Parameters"))[1].rows[3] == Any["H", 4.0]
        @test occursin("CUSUM( H( 4 ), Shift( 1 ), Two Sided( 1 ) )", cu.script[1])
        pre = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:chart => :presummarize))
        @test [c.text for c in pre.root.children] == ["Individual on Group Means of y", "Moving Range on Group Means of y"]
        lj = run_platform(:ControlChart, cdt, RoleSpec(y = :y, x = :s); options = Dict(:chart => :levey_jennings))
        @test lj.root.children[1].text == "Levey Jennings of y" && occursin("Levey Jennings", lj.script[1])
        rn = run_platform(:ControlChart, cdt, RoleSpec(y = :y); options = Dict(:chart => :run))
        @test all(isnan, plot(rn.root.children[1]).spec.data["ucl"])
        byrep = run_platform(:ControlChart, cdt, RoleSpec(y = :y, by = :g))
        @test [c.text for c in byrep.root.children] == ["Control Chart g=u", "Control Chart g=v"]
        @test occursin("By( :g )", byrep.script[1])
        adt = DataTable("att"; columns = [Column("d", [4.0, 2, 5, 3, 6, 1, 3, 4]),
                                          Column("n", [50.0, 50, 60, 60, 50, 50, 60, 60]),
                                          Column("lot", ["L$i" for i in 1:8])])
        pr = run_platform(:ControlChart, adt, RoleSpec(y = :d, x = :lot); options = Dict(:chart => :p, :sample_size => :n))
        pk = QFStats.p_chart(adt["d"], adt["n"])
        @test pr.root.children[1].text == "P of d" && plot(pr.root.children[1]).spec.data["ucl"] ≈ pk.ucl
        @test plot(pr.root.children[1]).spec.data["labels"] == ["L$i" for i in 1:8]
        @test occursin("Chart Col( :d, P ), Sample Size( :n ), Sample Label( :lot )", pr.script[1])
        npr = run_platform(:ControlChart, adt, RoleSpec(y = :d); options = Dict(:chart => :np, :sample_size => 50, :center => 4))
        @test plot(npr.root.children[1]).spec.data["center"][1] ≈ 4.0 && occursin("NP( Avg( 4 ) )", npr.script[1])
        cr = run_platform(:ControlChart, adt, RoleSpec(y = :d); options = Dict(:chart => :c, :oc_curve => true))
        @test cr.root.children[1].text == "C of d" && plot(cr.root.children[1]).spec.data["center"][1] ≈ 3.5
        @test any(c -> c isa OutlineNode && c.text == "OC Curve", cr.root.children[1].children)
        ur = run_platform(:ControlChart, adt, RoleSpec(y = :d); options = Dict(:chart => :u, :unit_size => :n))
        @test plot(ur.root.children[1]).spec.data["statistic"] ≈ QFStats.u_chart(adt["d"], adt["n"]).statistic
        @test occursin("Unit Size( :n )", ur.script[1])
        @test_throws ArgumentError run_platform(:ControlChart, adt, RoleSpec(y = :d); options = Dict(:chart => :p))
        @test_throws ArgumentError run_platform(:ControlChart, adt, RoleSpec(y = :d);
                                                options = Dict(:chart => :c, :capability => Dict(:usl => 5)))
        @test_throws ArgumentError run_platform(:ControlChart, cdt, RoleSpec(y = :y); options = Dict(:chart => :nope))
        @test_throws ArgumentError run_platform(:ControlChart, cdt, RoleSpec(x = :s))
        pdt = DataTable("par"; columns = [Column("cause", ["b", "a", "c", "a", "b", "a", "d", "b"]),
                                          Column("n", [2, 5, 1, 1, 1, 2, 1, 1]),
                                          Column("line", ["L1", "L1", "L1", "L2", "L2", "L2", "L2", "L2"])])
        pp = run_platform(:Pareto, pdt, RoleSpec(y = :cause, freq = :n))
        @test pp.platform === :Pareto && pp.root.text == "Pareto Plot"
        pt = _all_tables(pp.root)[1]
        @test pt.columns == ["Cause", "Count", "Percent", "Cum Percent"]
        @test [r[1] for r in pt.rows] == ["a", "b", "c", "d"] && [r[2] for r in pt.rows] == [8, 4, 1, 1]
        @test pt.rows[end][4] ≈ 100 && pp.root.children[1] isa PlotNode && pp.root.children[1].spec.kind === :pareto
        @test pp.script[1] == "Pareto Plot( Cause( :cause ), Freq( :n ) );"
        pg = run_platform(:Pareto, pdt, RoleSpec(y = :cause, x = :line, freq = :n);
                          options = Dict(:sample_size => 10, :percent_scale => true))
        @test [c.text for c in pg.root.children if c isa OutlineNode] == ["line=L1", "line=L2"]
        @test pg.root.children[1] isa TextNode && occursin("Pooled Total Sample Size = 20", pg.root.children[1].text)
        t1 = _all_tables(outline(pg.root, "line=L1"))[1]
        @test [r[1] for r in t1.rows] == ["a", "b", "c", "d"] && [r[2] for r in t1.rows] == [5, 2, 1, 0]   # pooled order
        @test t1.columns[end] == "Per Unit" && t1.rows[1][5] ≈ 0.5
        @test occursin("X( :line )", pg.script[1]) && occursin("Percent Scale( 1 )", pg.script[1]) &&
              occursin("Per Unit Analysis( Constant Sample Size( 10 ) )", pg.script[1])
        @test_throws ArgumentError run_platform(:Pareto, pdt, RoleSpec(y = [:cause, :line]))
        @test platform_names() ⊇ [:ControlChart, :Pareto]
    end

    @testset "DOE" begin
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        A = QFStats.continuous_factor("A", 0, 10)
        B = QFStats.continuous_factor("B", 100, 200)
        C = QFStats.categorical_factor("C", ["x", "y"])
        base = DataTable("spec"; columns = [Column("Y", [1.0, 2.0])])
        ff = run_platform(:DOE, base, RoleSpec(y = :Y);
                          options = Dict(:design => :full_factorial, :factors => [A, B, C], :run_order => :sort_left_to_right))
        @test ff.platform === :DOE && ff.root.text == "Full Factorial Design" && ff.input[:kind] === :full_factorial
        des = _all_tables(outline(ff.root, "Design"))[1]
        @test des.columns == ["Pattern", "A", "B", "C", "Y"] && length(des.rows) == 8
        @test Set(r[2] for r in des.rows) == Set([0.0, 10.0]) && Set(r[4] for r in des.rows) == Set(["x", "y"])
        @test startswith(ff.script[1], "DOE(Full Factorial Design, {Add Response(Maximize, \"Y\", ., ., .)")
        @test startswith(ff.script[2], "Fit Model(Effects(")
        dd = _all_tables(outline(ff.root, "Design Diagnostics"))[1]
        @test dd.rows[1][1] == "D Efficiency"
        @test dd.rows[1][2] ≈ 100 atol = 1e-8
        pa = _all_tables(outline(ff.root, "Power Analysis"))[1]
        @test pa.columns == ["Term", "Anticipated Coefficient", "Power"] && pa.rows[1][1] == "Intercept"
        @test length(pa.rows) == size(QFStats.model_matrix(ff.input[:rows], ff.input[:factors], ff.input[:terms])[1], 2)
        @test ff.input[:table] isa DataTable && length(ff.input[:rows]) == 8
        five = [A, B, C, QFStats.continuous_factor("D", 0, 1), QFStats.continuous_factor("E", 0, 1)]
        sc = run_platform(:DOE, base, RoleSpec();
                          options = Dict(:design => :screening, :factors => five, :choice => 1, :run_order => :keep_the_same))
        @test sc.root.text == "Screening Design" && length(_all_tables(outline(sc.root, "Design"))[1].rows) == 8
        @test any(c -> c isa TextNode && startswith(c.text, "Generators:"), sc.root.children)
        @test any(c -> c isa OutlineNode && c.text == "Aliasing of Effects", sc.root.children)
        @test occursin("Make Design(1)", sc.script[1])
        cd = run_platform(:DOE, base, RoleSpec(y = :Y);
                          options = Dict(:design => :custom, :factors => [A, B], :terms => :interactions, :runs => 8, :seed => 3))
        @test cd.root.text == "Custom Design" && length(_all_tables(outline(cd.root, "Design"))[1].rows) == 8
        @test occursin("Set Sample Size(8)", cd.script[1]) && occursin("D-Optimal", cd.script[1])
        @test _all_tables(outline(cd.root, "Design Diagnostics"))[1].rows[1][2] ≈ 100 atol = 1e-6
        rs = run_platform(:DOE, base, RoleSpec();
                          options = Dict(:design => :response_surface, :factors => [A, B], :center_points => 2,
                                         :run_order => :keep_the_same))
        @test rs.root.text == "Response Surface Design" && length(_all_tables(outline(rs.root, "Design"))[1].rows) == 10
        @test any(c -> c isa TextNode && startswith(c.text, "Axial value:"), rs.root.children)
        six = vcat([A, B], [QFStats.continuous_factor(n, 0, 1) for n in ("D", "E", "F", "G")])
        dsd = run_platform(:DOE, base, RoleSpec(); options = Dict(:design => :definitive_screening, :factors => six))
        @test dsd.root.text == "Definitive Screening Design" && length(_all_tables(outline(dsd.root, "Design"))[1].rows) == 13
        mx = run_platform(:DOE, base, RoleSpec();
                          options = Dict(:design => :mixture, :factors => [QFStats.continuous_factor(n, 0, 1) for n in ("P", "Q", "R")]))
        @test mx.root.text == "Mixture Design" && length(_all_tables(outline(mx.root, "Design"))[1].rows) == 7
        sf = run_platform(:DOE, base, RoleSpec(); options = Dict(:design => :space_filling, :factors => [A, B], :runs => 10, :seed => 1))
        @test sf.root.text == "Space Filling Design" && length(_all_tables(outline(sf.root, "Design"))[1].rows) == 10
        fdt = DataTable("fdef"; columns = [Column("T", [150.0, 200.0, 175.0]), Column("Cat", ["A", "B", "C"]),
                                           Column("Y", Vector{Union{Missing,Float64}}(missing, 3))])
        tf = run_platform(:DOE, fdt, RoleSpec(y = :Y, x = [:T, :Cat]);
                          options = Dict(:design => :full_factorial, :run_order => :sort_left_to_right))
        @test tf.input[:factors][1].low == 150.0 && tf.input[:factors][1].high == 200.0
        @test tf.input[:factors][2].levels == ["A", "B", "C"] && length(_all_tables(outline(tf.root, "Design"))[1].rows) == 6
        ev = run_platform(:DOE, ff.input[:table], RoleSpec(x = [:A, :B, :C], y = :Y);
                          options = Dict(:design => :evaluate, :terms => :interactions))
        @test ev.root.text == "Evaluate Design" && ev.input[:design] === :evaluate
        de = ev.input[:evaluation]
        @test de.runs == 8 && de.parameters == 7
        dd2 = _all_tables(outline(ev.root, "Design Diagnostics"))[1]
        @test dd2.rows[1][2] ≈ de.d_efficiency
        @test dd2.rows[1][2] ≈ 100 atol = 1e-8
        ee = _all_tables(outline(ev.root, "Estimation Efficiency"))[1]
        @test ee.columns == ["Term", "Relative Std Error of Estimates", "Fractional Increase in CI Length"]
        @test abs(ee.rows[1][3]) < 1e-10                                   # orthogonal design: √n·se − 1 = 0
        cm = _all_tables(outline(ev.root, "Color Map on Correlations"))[1]
        @test size(cm.meta["matrix"]) == (6, 6) && all(abs(cm.meta["matrix"][i, j]) < 1e-10 for i in 1:6 for j in 1:6 if i != j)
        @test startswith(ev.script[1], "DOE(Evaluate Design, {Add Response(Maximize, \"Y\", ., ., .), " *
                                       "Add Factor(Continuous, 0, 10, \"A\", 0)")
        eva = run_platform(:DOE, ff.input[:table], RoleSpec(x = [:A, :B, :C]);
                           options = Dict(:design => :evaluate, :terms => :main_effects,
                                          :alias_terms => [QFStats.interaction(1, 2)]))
        am = _all_tables(outline(eva.root, "Alias Matrix"))[1]
        @test am.columns == ["Term", "A*B"] && all(abs(r[2]) < 1e-10 for r in am.rows)
        @test occursin("Add Alias Term({1, 1}, {2, 1})", eva.script[1])
        @test_throws ArgumentError run_platform(:DOE, base, RoleSpec(); options = Dict(:design => :nope))
        @test_throws ArgumentError run_platform(:DOE, base, RoleSpec(); options = Dict(:design => :custom, :factors => [A, B]))
        @test platform_names() ⊇ [:DOE]
    end

    @testset "Partition" begin
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        px = Float64[1:10...]
        py = [1.0, 1.2, 0.8, 1.1, 0.9, 5.0, 5.2, 4.8, 5.1, 4.9]
        pdt = DataTable("pt"; columns = [Column("x", px), Column("y", py),
                                         Column("g", [i <= 5 ? "u" : "v" for i in 1:10]),
                                         Column("yn", [i <= 5 ? "lo" : "hi" for i in 1:10]),
                                         Column("val", [0, 0, 1, 0, 0, 0, 1, 0, 0, 1])])
        rep = run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x);
                           options = Dict(:splits => 1, :minimum_size => 2, :leaf_report => true,
                                          :column_contributions => true, :split_history => true, :candidates => true))
        @test rep.platform === :Partition && rep.root.text == "Partition for y"
        kres = QFStats.partition(pdt, :y, [:x]; splits = 1, minimum_size = 2)
        summ = _all_tables(rep.root)[1]
        @test summ.columns == ["RSquare", "RMSE", "N", "Number of Splits"]
        @test summ.rows[1][1] ≈ kres.rsquare && summ.rows[1][4] == 1 && summ.rows[1][3] == 10
        tree = _all_tables(outline(rep.root, "Decision Tree"))[1]
        @test tree.columns[1:4] == ["Node", "Parent", "Label", "Count"] && length(tree.rows) == 3
        @test tree.rows[2][3] == "x<6.0" && tree.rows[1][7] == "x" && tree.rows[1][8] == 6.0
        lr = _all_tables(outline(rep.root, "Leaf Report"))[1]
        @test lr.columns == ["Leaf Label", "Mean", "Count", "Std Dev"] && lr.rows[1][3] == 5
        cc = _all_tables(outline(rep.root, "Column Contributions"))[1]
        @test cc.columns == ["Term", "Number of Splits", "SS", "Portion"] && cc.rows[1][4] ≈ 1
        sh = _all_tables(outline(rep.root, "Split History"))[1]
        @test sh.columns == ["Number of Splits", "RSquare"] && [r[1] for r in sh.rows] == [0, 1]
        @test any(c -> c isa OutlineNode && startswith(c.text, "Candidates: "), rep.root.children)
        @test rep.script[1] == "Partition( Y( :y ), X( :x ), Minimum Size Split( 2 ), Informative Missing( 1 ), " *
                               "Split History( 1 ), Leaf Report( 1 ), Column Contributions( 1 ), " *
                               "Show Split Candidates( 1 ), Initial Splits( :x < 6.0 ) );"
        two = run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x); options = Dict(:splits => 2, :minimum_size => 2))
        @test occursin("Initial Splits( :x < 6.0, {", two.script[1]) && _all_tables(two.root)[1].rows[1][4] == 2
        nom = run_platform(:Partition, pdt, RoleSpec(y = :yn, x = :x);
                           options = Dict(:splits => 1, :minimum_size => 2, :leaf_report => true, :show_split_prob => true))
        @test _all_tables(nom.root)[1].columns == ["RSquare", "N", "Number of Splits"]
        fd = _all_tables(outline(nom.root, "Fit Details"))[1]
        @test fd.rows[1][1] == "Entropy RSquare" && fd.rows[1][2] ≈ 1 && fd.rows[2][2] == 0
        lrn = outline(nom.root, "Leaf Report")
        @test [c.text for c in lrn.children] == ["Response Prob", "Response Counts"]
        @test _all_tables(lrn)[2].rows[2] == Any["x>=6.0", 5, 0]
        @test occursin("Show Split Prob( 1 )", nom.script[1])
        vp = run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x);
                          options = Dict(:splits => 1, :minimum_size => 1, :validation => :val, :split_history => true))
        vs = _all_tables(vp.root)[1]
        @test vs.columns == ["", "RSquare", "RMSE", "N", "Number of Splits"]
        @test vs.rows[2][1] == "Validation" && vs.rows[2][4] == 3 && vs.rows[1][4] == 7
        @test _all_tables(outline(vp.root, "Split History"))[1].columns == ["Number of Splits", "RSquare", "Validation RSquare"]
        @test occursin("Validation( :val )", vp.script[1])
        pw = run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x); options = Dict(:splits => 2, :minimum_size => 2, :prune => 1))
        @test _all_tables(pw.root)[1].rows[1][4] == 1
        byrep = run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x, by = :g); options = Dict(:splits => 1, :minimum_size => 1))
        @test [c.text for c in byrep.root.children] == ["Partition for y g=u", "Partition for y g=v"]
        @test occursin("Split Best( 1 )", byrep.script[1]) && occursin("By( :g )", byrep.script[1])
        @test_throws ArgumentError run_platform(:Partition, pdt, RoleSpec(y = :y, x = :x); options = Dict(:method => :bootstrap_forest))
        @test_throws ArgumentError run_platform(:Partition, pdt, RoleSpec(y = :y))
        @test platform_names() ⊇ [:Partition]
    end

    @testset "Profiler" begin
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        x = collect(1.0:20.0)
        g = repeat(["a", "b"], 10)
        y = 2 .+ 0.5 .* x .+ (g .== "b") .* 1.5 .+ [0.05 * sin(i) for i in 1:20]
        w = 10 .- 0.3 .* x .+ [0.05 * cos(i) for i in 1:20]
        fdt = DataTable("prof"; columns = [Column("x", x), Column("g", g), Column("y", y), Column("w", w)])
        rep = run_platform(:Profiler, fdt, RoleSpec(y = :y, x = [:x, :g]);
                           options = Dict(:confidence_intervals => true, :n_levels => 5))
        @test rep.platform === :Profiler && rep.root.text == "Prediction Profiler"
        fit = QFStats.fit_model(fdt, :y, ["x", "g"])
        cx = _all_tables(outline(rep.root, "Current X"))[1]
        @test cx.rows[1][1] == "x" && cx.rows[1][2] ≈ 10.5 && cx.rows[2] == Any["g", "a"]
        yn = outline(rep.root, "y")
        cy = _all_tables(yn)[1]
        p0, s0 = QFStats.predict_at(fit, Dict(:x => 10.5, :g => "a"))
        @test cy.rows[1][1] == "Current Y" && cy.rows[1][2] ≈ p0
        @test cy.rows[2][1] == "Lower 95%" && cy.rows[2][2] < p0 < cy.rows[3][2]
        prof = outline(yn, "Profiles")
        tx = _all_tables(outline(prof, "x"))[1]
        @test tx.columns == ["x", "Pred y", "Lower 95%", "Upper 95%"] && length(tx.rows) == 5
        @test tx.rows[1][1] == 1.0 && tx.rows[5][1] == 20.0
        @test tx.rows[5][2] ≈ QFStats.predict_at(fit, Dict(:x => 20.0, :g => "a"))[1]
        tg = _all_tables(outline(prof, "g"))[1]
        @test [r[1] for r in tg.rows] == ["a", "b"] && tg.rows[2][2] > tg.rows[1][2]
        @test any(c -> c isa PlotNode && c.spec.kind === :prediction_profiler, yn.children)
        @test startswith(rep.script[1], "Fit Model( Y( :y ), Effects( :x, :g ), Personality( \"Standard Least Squares\" )")
        @test occursin("Run( Profiler( 1, Confidence Intervals( 1 ), Term Value( x( 10.5, Lock( 0 ), Show( 1 ) ), " *
                       "g( \"a\", Lock( 0 ), Show( 1 ) ) ) ) )", rep.script[1])
        rl = Dict(:y => (goal = :maximize, lower = 0.0, upper = 14.0),
                  :w => (goal = :minimize, lower = 3.0, upper = 10.0, importance = 2))
        rd = run_platform(:Profiler, fdt, RoleSpec(y = [:y, :w], x = [:x, :g]);
                          options = Dict(:response_limits => rl, :desirability_functions => true,
                                         :maximize_desirability => true, :settings => Dict(:x => 5.0)))
        @test _all_tables(outline(rd.root, "Current X"))[1].rows[1][2] == 5.0
        des = _all_tables(outline(rd.root, "Desirability Functions"))[1]
        @test des.columns == ["Response", "Goal", "Lower", "Middle", "Upper", "Importance", "Current Y", "Desirability"]
        @test des.rows[1][2] == "Maximize" && des.rows[2][6] == 2.0 && length(des.rows) == 3 && des.rows[3][1] == "Overall"
        mx = outline(rd.root, "Maximize Desirability")
        ms = _all_tables(mx)[1]
        @test ms.columns == ["Factor", "Setting"] && ms.rows[1][2] == 20.0 && ms.rows[2][2] == "b"
        mr = _all_tables(mx)[2]
        @test mr.rows[end][1] == "Overall" && 0 < mr.rows[end][3] <= 1
        @test occursin("Desirability Functions( 1 ), Maximize Desirability", rd.script[1])
        @test_throws ArgumentError run_platform(:Profiler, fdt, RoleSpec(y = :y))
        @test_throws ArgumentError run_platform(:Profiler, fdt, RoleSpec(y = :y, x = :x); options = Dict(:desirability_functions => true))
        cdt = DataTable("cont"; columns = [Column("x", x), Column("z", [mod(i, 7) * 1.0 for i in 1:20]),
                                           Column("y", y .+ 0.2 .* [mod(i, 7) for i in 1:20])])
        cp = run_platform(:ContourProfiler, cdt, RoleSpec(y = :y, x = [:x, :z]);
                          options = Dict(:grid => 5, :response_limits => Dict(:y => (goal = :maximize, lower = 2.0, upper = 12.0))))
        @test cp.root.text == "Contour Profiler"
        ft = _all_tables(cp.root)[1]
        @test ft.columns == ["Factor", "Current X", "Role"] && ft.rows[1][3] == "Horizontal" && ft.rows[2][3] == "Vertical"
        rt = _all_tables(cp.root)[2]
        @test rt.columns == ["Response", "Contour", "Current Y", "Lo Limit", "Hi Limit"]
        @test rt.rows[1][4] == 2.0 && rt.rows[1][5] == 12.0 && rt.rows[1][2] ≈ rt.rows[1][3]
        pn = [c for c in cp.root.children if c isa PlotNode][1]
        @test pn.spec.kind === :contour_profiler && size(pn.spec.data["surfaces"]["y"]) == (5, 5)
        @test occursin("Contour Profiler( 1, Horizontal Factor( :x ), Vertical Factor( :z ), Term Value(", cp.script[1])
        @test_throws ArgumentError run_platform(:ContourProfiler, fdt, RoleSpec(y = :y, x = [:x, :g]))
        @test platform_names() ⊇ [:Profiler, :ContourProfiler]
    end

    @testset "Survival family" begin
        outline(node, title) = [c for c in node.children if c isa OutlineNode && c.text == title][1]
        tt = [12.0, 15.0, 22.0, 24.0, 30.0, 33.0, 40.0, 45.0, 51.0, 60.0,
              8.0, 10.0, 14.0, 19.0, 25.0, 28.0, 35.0, 38.0, 42.0, 55.0]
        cen = [0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0]
        ldt = DataTable("life"; columns = [Column("t", tt), Column("c", cen), Column("g", vcat(fill("A", 10), fill("B", 10))),
                                           Column("temp", vcat(fill(50.0, 10), fill(80.0, 10)))])
        sv = run_platform(:Survival, ldt, RoleSpec(y = :t, x = :g); options = Dict(:censor => :c, :show_confid_interval => true))
        @test sv.platform === :Survival && sv.root.text == "Product-Limit Survival Fit"
        pl = QFStats.product_limit(ldt, :t; censor = :c, by = :g)
        summ = _all_tables(outline(sv.root, "Summary"))[1]
        @test summ.columns[1:3] == ["Group", "Number Failed", "Number Censored"] && length(summ.rows) == 2
        @test summ.rows[1][2] == pl.groups[1].n_failed
        qt = _all_tables(outline(sv.root, "Quantiles"))[1]
        @test qt.columns == ["Group", "Median Time", "Lower 95%", "Upper 95%", "25% Failures", "75% Failures"]
        @test qt.rows[1][2] ≈ pl.groups[1].median
        tg = _all_tables(outline(sv.root, "Tests Between Groups"))[1]
        @test [r[1] for r in tg.rows] == [t.test for t in pl.tests] && tg.rows[1][2] ≈ pl.tests[1].chisq
        ga = _all_tables(outline(sv.root, pl.groups[1].name))[1]
        @test ga.columns == ["Time", "Survival", "Failure", "SurvStdErr", "At Risk", "Failed", "Censored", "Lower 95%", "Upper 95%"]
        @test ga.rows[1][2] ≈ pl.groups[1].rows[1].survival
        @test any(c -> c isa PlotNode && c.spec.kind === :survival_plot, sv.root.children)
        @test sv.script[1] == "Survival( Y( :t ), Censor( :c ), Censor Code( 1 ), Grouping( :g ), Survival Plot( 1 ), Show Confid Interval( 1 ) );"
        @test_throws ArgumentError run_platform(:Survival, ldt, RoleSpec(y = [:t, :c]))

        ld = run_platform(:LifeDistribution, ldt, RoleSpec(y = :t); options = Dict(:censor => :c, :distribution => [:weibull, :lognormal]))
        @test ld.root.text == "Life Distribution"
        lres = QFStats.life_distribution(ldt, :t; censor = :c, distribution = [:weibull, :lognormal])
        st = _all_tables(outline(ld.root, "Statistics"))[1]
        @test st.rows[1] == Any["Observations", lres.n] && st.rows[2][2] == lres.n_failed
        mc = _all_tables(outline(ld.root, "Model Comparisons"))[1]
        @test mc.columns == ["Distribution", "Number of Parameters", "-2Loglikelihood", "AICc", "BIC"] && length(mc.rows) == 2
        pe = outline(ld.root, "Parametric Estimate - Weibull")
        pt = _all_tables(pe)[1]
        wf = [f for f in lres.fits if f.family === :weibull][1]
        @test pt.columns == ["Parameter", "Estimate", "Std Error", "Lower 95%", "Upper 95%"]
        @test pt.rows[1][1] == wf.parameters[1].parameter && pt.rows[1][2] ≈ wf.parameters[1].estimate
        prof = outline(pe, "Profilers")
        @test [c.text for c in prof.children] == ["Distribution Profiler", "Quantile Profiler", "Hazard Profiler", "Density Profiler"]
        @test any(c -> c isa OutlineNode && c.text == "Nonparametric Estimate", ld.root.children)
        @test startswith(ld.script[1], "Life Distribution( Y( :t ), Censor( :c ), Censor Code( 1 ), ")
        @test occursin("<<Fit Weibull", ld.script[1]) && occursin("<<Fit Lognormal", ld.script[1])
        @test occursin("Confidence Interval Method( Wald ), <<Set Scale( Nonparametric ), Interval Type( Pointwise )", ld.script[1])

        fl = run_platform(:FitLifeByX, ldt, RoleSpec(y = :t, x = :temp);
                          options = Dict(:censor => :c, :distribution => :weibull, :relationship => :arrhenius_celsius,
                                         :baseline => 50, :quantile_probability => 0.5))
        @test fl.root.text == "Fit Life by X"
        fres = QFStats.fit_life_by_x(ldt, :t, :temp; censor = :c, distribution = :weibull, relationship = :arrhenius_celsius)
        wr = outline(fl.root, "Weibull Results")
        est = _all_tables(outline(wr, "Estimates"))[1]
        @test est.rows[1][2] ≈ fres.estimates[1].estimate
        @test any(c -> c isa OutlineNode && c.text == "Nested Model Tests", wr.children)
        af = _all_tables(outline(wr, "Acceleration Factor"))[1]
        @test af.columns[1] == "temp" && length(af.rows) == 2 && af.rows[1][2] ≈ 1.0
        qe = _all_tables(outline(wr, "Quantile Estimates"))[1]
        @test length(qe.rows) == 2 && qe.rows[1][2] ≈ QFStats.life_by_x_quantile(fres, 50.0, 0.5).estimate
        @test startswith(fl.script[1], "Fit Life by X( Distribution( Weibull ), Relationship( Arrhenius Celsius ), " *
                                       "Nested Model Tests( Regression ), Y( :t ), X( :temp ), Censor( :c ), Censor Code( 1 ), " *
                                       "<<Fit Weibull, <<Time Acceleration Baseline( 50 ), <<Add Quantile( 0.5 )")
        @test_throws ArgumentError run_platform(:FitLifeByX, ldt, RoleSpec(y = :t))

        rdt = DataTable("rec"; columns = [Column("sys", ["A", "A", "A", "B", "B"]), Column("age", [1.0, 3.0, 5.0, 2.0, 4.0]),
                                          Column("cost", [1.0, 1.0, 0.0, 1.0, 0.0])])
        ra = run_platform(:Recurrence, rdt, RoleSpec(y = :age); options = Dict(:label => :sys, :cost => :cost, :model => :power))
        @test ra.root.text == "Recurrence Analysis"
        rres = QFStats.recurrence_analysis(rdt, :age; label = :sys, cost = :cost, model = :power)
        mt = _all_tables(outline(ra.root, "MCF"))[1]
        @test mt.columns == ["Age", "At Risk", "Events", "Cost", "MCF", "MCF Std", "MCF LCL", "MCF UCL"]
        @test mt.rows[1][5] ≈ rres.groups[1].rows[1].mcf
        @test _all_tables(outline(ra.root, "Fit Model"))[1].rows[1][2] ≈ rres.model.estimate[1]
        @test occursin("Label( :sys ), Cost( :cost ), Fit Model( Model Type( \"$(rres.model.label)\" ), Run Model )", ra.script[1])
        @test_throws ArgumentError run_platform(:Recurrence, rdt, RoleSpec(y = :age))

        gdt = DataTable("g"; columns = [Column("t", [0.0, 1.0, 3.0, 7.0, 15.0, 25.0, 40.0, 60.0, 90.0, 100.0]),
                                        Column("n", [0, 1, 1, 1, 1, 1, 1, 1, 1, 0])])
        rg = run_platform(:ReliabilityGrowth, gdt, RoleSpec(y = :t); options = Dict(:event_count => :n, :bootstrap => 100))
        @test rg.root.text == "Reliability Growth"
        gres = QFStats.reliability_growth(gdt, :t; event_count = :n, bootstrap = 100)
        od = _all_tables(outline(rg.root, "Observed Data"))[1]
        @test od.columns[1:3] == ["Time", "Event Count", "Cumulative Events"] && length(od.rows) == length(gres.rows)
        cm = outline(outline(rg.root, "Models"), "Crow AMSAA")
        et = _all_tables(cm)[1]
        @test et.rows[1][1] == "lambda" && et.rows[2][2] ≈ gres.beta
        @test any(c -> c isa OutlineNode && c.text == "Goodness of Fit", cm.children)
        @test rg.script[1] == "Reliability Growth( Input Format( Time to Event ), Time to Event( :t ), Event Count( :n ), Crow AMSAA );"

        dt_ = repeat([0.0, 1.0, 2.0, 3.0, 4.0], 3)
        du = vcat(fill("A", 5), fill("B", 5), fill("C", 5))
        dy = vcat(10 .- 0.5 .* dt_[1:5], 10 .- 1.0 .* dt_[6:10], 10 .- 0.25 .* dt_[11:15])
        ddt = DataTable("deg"; columns = [Column("y", dy), Column("t", dt_), Column("unit", du)])
        dg = run_platform(:Degradation, ddt, RoleSpec(y = :y, x = :t);
                          options = Dict(:label => :unit, :lower_spec => 5.0, :censoring_time => 15.0, :interval => :confidence))
        @test dg.root.text == "Degradation"
        dres = QFStats.degradation(ddt, :y, :t; label = :unit, lower_spec = 5.0, censoring_time = 15.0, interval = :confidence)
        ms = _all_tables(outline(dg.root, "Model Summary"))[1]
        @test ms.rows[1][1] == "Intercept[unit=A]" && ms.rows[2][1] == "Slope[unit=A]" && ms.rows[2][2] ≈ -0.5
        @test ms.rows[end][1] == "Nparm" && ms.rows[end][2] == dres.nparm
        ip = _all_tables(outline(dg.root, "Inverse Prediction"))[1]
        @test ip.columns[1:2] == ["Unit", "Crossing Time"] && ip.rows[1][2] ≈ 10.0 && ip.rows[2][2] ≈ 5.0
        @test occursin("Application( Repeated Measures Degradation ), Set Lower Spec Limit( 5 ), Set Censoring Time( 15 ), " *
                       "Inverse Prediction Interval( Confidence Interval )", dg.script[1])
        @test occursin("Path Specifications( Simple Linear( Select X Scale( \"Linear\" ), Select Y Scale( \"Linear\" ), " *
                       "Slope( Different ), Intercept( Different ) ) )", dg.script[1])
        @test_throws ArgumentError run_platform(:Degradation, ddt, RoleSpec(y = :y, x = :t))

        nev = DataTable("nevada"; columns = [Column("Sold Month", ["01/2020", "02/2020", "03/2020"]),
                                             Column("Sold Quantity", [100, 120, 80]),
                                             Column("01/2020", [1, 0, 0]), Column("02/2020", [2, 1, 0]),
                                             Column("03/2020", [3, 2, 1]), Column("04/2020", [3, 3, 2]),
                                             Column("05/2020", [4, 3, 2]), Column("06/2020", [4, 4, 3])])
        fcols = [Symbol("01/2020"), Symbol("02/2020"), Symbol("03/2020"), Symbol("04/2020"), Symbol("05/2020"), Symbol("06/2020")]
        rf = run_platform(:ReliabilityForecast, nev, RoleSpec(y = fcols);
                          options = Dict(:production => Symbol("Sold Quantity"), :timestamp => Symbol("Sold Month"),
                                         :horizon => 3, :contract => 12))
        @test rf.root.text == "Reliability Forecast"
        fres2 = QFStats.reliability_forecast(nev; production = "Sold Quantity", timestamp = "Sold Month",
                                               failures = ["01/2020", "02/2020", "03/2020", "04/2020", "05/2020", "06/2020"],
                                               horizon = 3, contract = 12)
        od2 = _all_tables(outline(rf.root, "Observed Data"))[1]
        @test od2.rows[1] == Any["Units", 300.0] && od2.rows[2][2] == 38.0 && od2.rows[4][2] == "06/2020"
        ft = _all_tables(outline(rf.root, "Forecast"))[1]
        @test ft.columns == ["Period", "Label", "Existing Risk", "Future Risk", "Expected Failures", "Cumulative", "Std Error"]
        @test length(ft.rows) == length(fres2.rows) && ft.rows[1][5] ≈ fres2.rows[1].expected
        @test any(c -> c isa OutlineNode && c.text == "Life Distribution", rf.root.children)
        @test rf.script[1] == "Reliability Forecast( Input Format( Nevada ), Production Count( :Sold Quantity ), " *
                              "Timestamp( :Sold Month ), Failure Count( :01/2020, :02/2020, :03/2020, :04/2020, :05/2020, :06/2020 ), " *
                              "Interval Censored Failure( 1 ), Life Time Unit( Month ), " *
                              "Forecast( Distribution( Weibull ), Forecast To( 3 ), Contract( 12, Month ) ) );"
        @test platform_names() ⊇ [:Survival, :LifeDistribution, :FitLifeByX, :Recurrence, :ReliabilityGrowth,
                                   :Degradation, :ReliabilityForecast]
    end

    @testset "launcher metadata" begin
        names_ = platform_names()
        @test Set(keys(platform_roles())) == Set(names_)
        for p in names_
            @test !isempty(platform_display_name(p))
            slots = platform_roles(p)
            @test !isempty(slots)
            @test allunique(r.key for r in slots)
            @test all(r -> r.key in (:y, :x, :by, :weight, :freq, :group), slots)
            @test all(r -> r.min >= 0 && (r.max == -1 || r.max >= r.min), slots)
            @test all(r -> r.kinds in (:any, :continuous, :categorical), slots)
        end
        @test platform_roles(:Distribution)[1].label == "Y, Columns"
        fy = Dict(r.key => r for r in platform_roles(:FitYbyX))
        @test fy[:y].min == 1 && fy[:y].max == 1 && fy[:x].label == "X, Factor"
        @test platform_roles(:FitModel)[2].label == "Construct Model Effects"
        @test platform_display_name(:FitYbyX) == "Fit Y by X"
        @test platform_display_name(:KMeansCluster) == "K Means Cluster"
        @test platform_defaults(:DOE)[:design] === :full_factorial
        @test isempty(platform_defaults(:Partition))

        # the metadata agrees with the platforms' own validation for the slots
        # a launcher gates on
        ldt = DataTable("launch"; columns = [Column("y", [1.0, 2.0, 3.0, 4.0]),
                                             Column("g", ["a", "b", "a", "b"]),
                                             Column("h", ["u", "u", "v", "v"])])
        @test run_platform(:Distribution, ldt, RoleSpec()).platform === :Distribution
        @test run_platform(:FitYbyX, ldt, RoleSpec(y = :y, x = :g)).platform === :FitYbyX
        @test_throws ArgumentError run_platform(:FitYbyX, ldt, RoleSpec(y = :y, x = [:g, :h]))
        @test_throws ArgumentError run_platform(:Pareto, ldt, RoleSpec(y = [:g, :h]))
        @test run_platform(:Pareto, ldt, RoleSpec(y = :g)).platform === :Pareto
        @test run_platform(:Partition, ldt, RoleSpec(y = :y, x = :g)).platform === :Partition
        @test run_platform(:DOE, ldt, RoleSpec(x = :g);
                           options = platform_defaults(:DOE)).platform === :DOE
    end

end
