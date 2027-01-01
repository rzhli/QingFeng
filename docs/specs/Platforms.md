# Platform layer (P3) — report structures and launch grammar

Every platform is `run_platform(platform, dt, roles; options…)` returning an
`AnalysisReport` (report tree + `PlotSpec` placeholders + the reproducing
script statement). The report titles, table columns and the script grammar
follow the reference's string table and the scripts embedded in its sample
tables (sample table scripts expose them); where the installed
tree is silent the choice is marked *Inferred*. Tests assert on the tree
(titles, columns, values), never on rendered strings.

Common conventions: `RoleSpec(y, x, by, weight, freq, group)`; `By` columns
give one sub-report per combination of levels ("Distributions g=a"); `Freq`
replicates rows by integer counts (Inferred: the reference's frequency
semantics); `Weight` is rejected until a kernel honours it; options are
`Dict{Symbol,Any}` per platform, with `column_options` overriding per column.

## 1. Distribution (2026-11-01)

### Evidence (Observed)

Launch grammar from the sample tables: `Distribution( Continuous
Distribution( Column( :x ), Quantiles( 0 ), Summary Statistics( 0 ),
Histogram( 0 ), Vertical( 0 ), Outlier Box Plot( 0 ), Normal Quantile
Plot( 1 ), Stem and Leaf( 1 ), Fit Lognormal( Process Capability( LSL( . ),
Target( . ), USL( 2.5 ) ) ), Axis Settings( … ) ), Nominal Distribution(
Column( :y ), Count Axis( 1 ), Order By( "Count Ascending" ) ), By( … ),
Arrange in Rows( 5 ), Horizontal Layout( 1 ), Local Data Filter( … ) )`.
String table: Quantiles, Summary Statistics, Customize Summary Statistics,
Fitted Normal / Fit Distribution, Parameter Estimates, Goodness-of-Fit Test
(Shapiro-Wilk W Test · W · Prob<W; Cramer-von Mises W Test · W-Square ·
Prob>W^2; KSL Test · D · Prob>D; Pearson ChiSquared · X2 · Prob>X2),
Confidence Intervals (Lower CI, Upper CI, 1-Alpha), Test Mean (Hypothesized
Value, Actual Estimate, DF, Std Dev, Test Statistic, Prob > |t|, Prob > t,
Prob < t and the z forms, Signed-Rank), Test Std Dev (Test Statistic, Min
PValue, Prob < ChiSq, Prob > ChiSq), Tolerance Interval (Proportion, Lower
TI, Upper TI, One-Sided Tolerance Interval), Prediction Interval (Future N,
Lower PI, Upper PI, One-Sided Prediction Interval, "to contain a single
future observation or the mean of m future observations"), Capability
Analysis (Lower Spec Limit, Upper Spec Limit, Target, CP, CPK, CPL, CPU,
Cpm, Z Bench, Z LSL, Z USL, Percent, PPM, Sigma Quality, "Confidence limit
for CPL set to missing" when the noncentrality parameter fails),
Frequencies (Level, Count, Prob, StdErr Prob, Cum Prob, N Missing, Levels),
Test Probabilities, Histogram, Outlier Box Plot, Quantile Box Plot, Normal
Quantile Plot, Stem and Leaf, CDF Plot, Mosaic Plot, Count / Prob / Density
Axis, Continuous Fit / Discrete Fit / Compare Distributions.

### Decisions (Inferred where the tree is silent)

* Default Y = every column (continuous first, then categorical); continuous
  means modeling type Continuous with numeric data, everything else is
  reported as a nominal distribution.
* Continuous report: Histogram and Outlier Box Plot specs, Quantiles (the
  `(n+1)p` definition, rows "100.0% maximum" … "0.0% minimum"), Summary
  Statistics (Mean, Std Dev, Std Err Mean, Upper/Lower 95% Mean, N; the
  Customize set adds the full `moments` list), then the requested options:
  Fitted <family> (Parameter Estimates with Type / Parameter / Estimate /
  limits, −2log(Likelihood), AICc, BIC, Goodness-of-Fit Test with the
  family's default test and the reference p-value label, a fitted-density
  spec), Confidence Intervals (mean and std dev), Test Mean (t, or z with a
  known sigma; optional Signed-Rank), Test Std Dev, Tolerance Interval
  (Howe two-sided factor, noncentral-t one-sided), Prediction Interval (mean
  of m future observations and their standard deviation by F quantiles),
  Capability Analysis (normal: CP / CPK / CPL / CPU / Cpm, chi-square CP
  limits, Bissell CPK limits, noncentral-t CPL / CPU limits, Z LSL / Z USL /
  Z Bench, expected percent and PPM outside, actual percent, Sigma Quality =
  Z Bench + 1.5).
* Nominal report: bar-chart spec, Frequencies with StdErr Prob =
  sqrt(p(1−p)/N), Total and N Missing rows, levels in Value Order when the
  column carries the property, else sorted; Test Probabilities (likelihood
  ratio and Pearson chi-square against the given probabilities).
* Script: one `Continuous Distribution( Column( :x ), … )` or `Nominal
  Distribution( … )` per column with the non-default options, then
  `Freq( :f )`, `By( :g )`.
* Not yet: Weight, Stem and Leaf, Quantile Box Plot, Discrete Fit / Compare
  Distributions blocks (the kernels exist in `QFStats`), axis settings and
  the layout options (graphics, P4), Local Data Filter.

### API

`run_platform(:Distribution, dt, RoleSpec(y, by, freq); level, options,
column_options, quantiles)`; the new kernels `tolerance_interval`,
`prediction_interval`, `process_capability` in `QFStats`.

### Tests

`packages/QFPlatforms/test/runtests.jl` (report structure, script, By /
Freq, options, errors); `packages/QFStats/test/golden/intervals.jl`
(Howe and noncentral-t factors by formula, prediction half-widths and the F
interval, capability indices and limits for a hand case).

## 2. Fit Y by X (2026-11-01)

### Evidence (Observed)

The launcher picks the analysis from the modeling types: "Oneway -
Distribution by Group" (continuous Y, nominal X), "Bivariate" (continuous,
continuous), "Contingency - Crosstabs of Frequencies" (nominal, nominal),
"Logistic - Probabilities fit to a regressor" (nominal Y, continuous X).
Scripts from the sample tables: `Oneway( Y( :y ), X( :x ), Anova( 1 ),
Student's t( 1 ), Hsu MCB( 1 ), Box Plots( 1 ) )`, `Bivariate( Y( :y ),
X( :x ), Fit Line, Fit Polynomial( 2 ), Fit Mean, Fit Spline( 1000 ),
Density Ellipse( 0.95 ), Nonpar Density, Paired T Test )`, `Contingency(
Y( :y ), X( :x ), Freq( :f ), Contingency Table( Count( 1 ), Total %( 1 ),
Col %( 1 ), Row %( 1 ), Expected( 0 ), Deviation( 0 ), Cell Chi Square( 0 )
), Tests( 1 ), Agreement Statistic( 1 ) )`, `Logistic( Y( :y ), X( :x ),
Freq( :f ), Inverse Prediction( Response( 0.5 ) ) )`. String table: Oneway
Analysis of Y By X; Oneway Anova (Summary of Fit, t Test "Assuming equal /
unequal variances", Analysis of Variance, Means for Oneway Anova, "Std Error
uses a pooled estimate of error variance"); Means and Std Deviations; Means
Comparisons (Each Pair Student's t, All Pairs Tukey HSD, With Best Hsu MCB,
With Control Dunnett's; Confidence Quantile, LSD Threshold Matrix,
Connecting Letters Report, Ordered Differences Report); Tests that the
Variances are Equal (O'Brien[.5], Brown-Forsythe, Levene, Bartlett, F Test
2-sided; Welch Anova testing Means Equal); Wilcoxon / Kruskal-Wallis Tests
(Rank Sums), Median Test, van der Waerden Test (Score Sum, Expected Score,
Score Mean, (Mean-Mean0)/Std0; 2-Sample Test, Normal Approximation; 1-Way
Test, ChiSquare Approximation); Equivalence Test. Bivariate Fit of Y By X;
Fit Mean (Mean, Std Dev [RMSE], Std Error, SSE); Linear Fit, Polynomial Fit
Degree=k (Summary of Fit, Lack Of Fit, Analysis of Variance, Parameter
Estimates); Bivariate Normal Ellipse P=… (Correlation, Signif. Prob);
Paired t test. Contingency Analysis of Y By X; Mosaic Plot; Contingency
Table; Tests (N, DF, -LogLike, RSquare (U); Likelihood Ratio, Pearson,
"Warning: 20% of cells have expected count less than 5, ChiSquare suspect");
Fisher's Exact Test (Left / Right / 2-Tail); Agreement Statistic (Kappa);
Relative Risk; Odds Ratio. Logistic Fit of Y By X; Whole Model Test
(Difference / Full / Reduced, RSquare (U), AICc, BIC, Observations (or Sum
Wgts)); Lack Of Fit; Parameter Estimates; Inverse Prediction.

### Decisions (Inferred where the tree is silent)

* Oneway: Oneway Anova = `oneway_anova` (Summary of Fit, Analysis of
  Variance, Means for Oneway Anova); Means and Std Deviations by level;
  Means Comparisons via `compare_means` with the reference method names and
  the four sub-tables; t Test = unequal-variance (Welch) or pooled two-sample
  t on the first two levels in order (`:pooled_t`); Unequal Variances =
  `unequal_variances` with the Welch block; Nonparametric = `rank_scores_test`
  (`:wilcoxon`, `:median`, `:van_der_waerden`) with the Rank Sums, 2-sample
  and 1-way tables; Equivalence Test = `equivalence_test` with the margin.
* Bivariate: Fit Line and Fit Polynomial use `fit_model` with centred
  polynomial pieces (report equation, Summary of Fit, Lack Of Fit when
  replicates exist, Analysis of Variance, Parameter Estimates); Fit Mean;
  Bivariate Normal Ellipse P=p (correlation with its t-based Significance
  Prob); Paired t test via `matched_pairs`. Fit Spline, Nonpar Density, Fit
  Special / Orthogonal / Robust are rejected for now.
* Contingency: the table stacks the requested statistics, one block per X
  level, plus Total rows; Tests adds −LogLike (LR χ²/2), RSquare (U) (the
  uncertainty coefficient against the Y margins), the small-expected-count
  warning (≥ 20 % of cells), Fisher's exact for 2×2; Agreement Statistic =
  Cohen's kappa with the Fleiss-Cohen-Everitt standard error; Relative Risk
  and Odds Ratio for 2×2 with log-scale limits.
* Logistic: Whole Model Test, Lack Of Fit, Parameter Estimates from
  `fit_logistic`; Inverse Prediction solves the fitted logit for the X at
  which P(first level) = p (point estimates).
* Script: the sub-platform statement with the non-default options
  (`Means/Anova( 1 )`, `Means and Std Dev( 1 )`, `All Pairs, Tukey HSD( 1 )`,
  `t Test( 1 )`, `Unequal Variances( 1 )`, `Wilcoxon Test( 1 )`, `Equivalence
  Test( δ )`, `Box Plots( 1 )`, `Fit Mean`, `Fit Line`, `Fit Polynomial( d )`,
  `Density Ellipse( p )`, `Paired T Test`, `Contingency Table( … )`,
  `Tests( 0 )`, `Agreement Statistic( 1 )`, `Relative Risk( 1 )`,
  `Odds Ratio( 1 )`, `Inverse Prediction( Response( p ) )`) plus
  `Freq( … )` and `By( … )`.

### API

`run_platform(:FitYbyX, dt, RoleSpec(y, x, by, freq); level, options)`;
`AnalysisReport.input[:analysis]` carries the chosen sub-platform.

### Tests

`packages/QFPlatforms/test/runtests.jl`: titles and tables for all four
sub-platforms against the kernels (means, slope, correlation, kappa = 46/85,
odds ratio 12.5, relative risk 30/7, inverse prediction −β₀/β₁), options
(t Test with three levels raises, Fit Spline rejected), By groups and the
script.

## 3. Fit Model (2026-11-01)

### Evidence (Observed)

Sample-table scripts: `Fit Model( Y( :y ), Effects( :a, :b, :a * :b ),
Personality( "Standard Least Squares" ), Run( Profiler( … ) ) )`,
`Personality( "Nominal Logistic" ), Run( Likelihood Ratio Tests( 1 ), Wald
Tests( 0 ) )`, `Personality( "Ordinal Logistic" )` with `:Salt & RS, :Salt *
:Salt`, `Personality( "Generalized Linear Model" ), GLM Distribution(
"Poisson" ), Link Function( "Log" )`, `Personality( "Parametric Survival" ),
Distribution( Weibull )`, `Personality( "Proportional Hazard" ), Censor(
:Censor ), Run`, `Center Polynomials( 0 )`, `No Intercept`, `Freq( :f )`;
personalities also seen but not implemented: Generalized Regression, Mixed
Model, Generalized Linear Mixed Model, Manova, Stepwise, Partial Least
Squares, Loglinear Variance, Response Screening, Causal Treatment. String
table: Response <y>, Summary of Fit, Analysis of Variance, Lack Of Fit,
Parameter Estimates, Zeroed / Biased, Effect Tests, Effect Summary (LogWorth,
FDR LogWorth), Sequential (Type 1) Tests, Expanded Estimates, Effect Details,
Least Squares Means Table (Least Sq Mean, Std Error, Mean), LSMeans
Differences Student's t / Tukey HSD, Press, Nominal / Ordinal Logistic Fit
for <y>, Whole Model Test, Effect Likelihood Ratio Tests, Effect Wald Tests,
Odds Ratios (Unit Odds Ratios, Range Odds Ratios), Generalized Linear Model
Fit, Goodness Of Fit Statistic, Overdispersion, L-R ChiSquare, Lower CL /
Upper CL, Parametric Survival Fit, Proportional Hazards Fit, Risk Ratios,
Baseline Survival at mean.

### Decisions (Inferred where the tree is silent)

* Effects come from `X` (symbols) or `effects` (strings in the Fit Model
  grammar) and are rendered back as `:a * :b`, `:b[ :a ]`, `:x & RS`.
* Standard Least Squares (`fit_model`): one Response outline per Y with
  Actual by Predicted and Residual by Predicted specs, Summary of Fit, Lack
  Of Fit (when replicates exist), Analysis of Variance, Parameter Estimates
  (zeroed terms flagged " Zeroed"; limits on request), Effect Tests, Effect
  Summary; options add Sequential (Type 1) Tests, Expanded Estimates, Press
  and Effect Details with the Least Squares Means Table of every all-nominal
  effect (or the listed effects) and LSMeans Differences (Student's t /
  Tukey HSD) rendered with the Oneway comparison tables. Freq is not yet
  accepted by the least-squares kernel.
* Nominal / Ordinal Logistic (`fit_logistic`): Whole Model Test (Difference /
  Full / Reduced, RSquare (U), AICc, BIC, Observations), Lack Of Fit,
  Parameter Estimates (nominal terms prefixed by their log-odds block), Effect
  Likelihood Ratio Tests (default), Effect Wald Tests (option), Odds Ratios
  (Unit and Range) for two-level responses.
* Generalized Linear Model (`fit_glm`): header text (distribution, link,
  observations), Whole Model Test with the Goodness Of Fit Statistic (Pearson,
  Deviance) and the Overdispersion / AICc / BIC rows, Effect Tests, Parameter
  Estimates with Lower / Upper CL.
* Parametric Survival (`fit_parametric_survival`): Whole Model Test, Parameter
  Estimates with the Scale row, Effect Likelihood Ratio / Wald Tests;
  Proportional Hazard (`fit_proportional_hazards`): Whole Model Test with the
  Number of Events / Censorings / Total Number, Parameter Estimates, Effect
  tests, Risk Ratios (Unit, Range, per-level pairs), Baseline Survival at
  mean (option). The censor column is an option (`:censor`), not a role.
* Script: `Fit Model( Y( … ), Effects( … ), Personality( "…" ), [GLM
  Distribution / Link Function | Distribution | Censor], [Freq], [By], [Center
  Polynomials( 0 )], Run | Run( Wald Tests( 1 ) … ) )`.

### API

`run_platform(:FitModel, dt, RoleSpec(y, x, by, freq); personality, effects,
level, options)`; `input[:personality]` and `input[:effects]` record the fit.

### Tests

`packages/QFPlatforms/test/runtests.jl`: every personality's titles and
key values against the kernels (least-squares slope, LSMeans, logistic
whole-model χ², Poisson GLM deviance, Weibull survival scale, Cox risk
ratio), the script grammar, By groups and the error paths.


## 4. Multivariate family (2026-11-02)

Seven platforms in `packages/QFPlatforms/src/multivariate.jl`:
`:Multivariate` (the correlations platform), `:PrincipalComponents`,
`:FactorAnalysis`, `:Discriminant`, `:HierarchicalCluster`, `:KMeansCluster`
and `:PartialLeastSquares`. The P0 `:Correlation` platform stays as the small
correlation-matrix report exposed in the platform registry.

### Evidence (Observed)

Launch grammar from the sample tables: `Multivariate( Y( … ) | Columns( … ),
Estimation Method( "Row-wise" ), Scatterplot Matrix( Density Ellipses( 1 ),
Shaded Ellipses( 1 ), Horizontal( 1 ), Ellipse Color( 69 ) ) )`;
`Discriminant( X( :group ), Y( … ), Show Classification Counts( 1 ) )` (X is
the classification column, Y the covariates); `Hierarchical Cluster( Y( … ),
Label( :l ), Method( "Centroid" ), Standardize Data( 1 ), Color Clusters( 1 ),
Dendrogram Scale( "Distance Scale" ), Number of Clusters( k ) )`; `K Means
Cluster( Y( … ), Number of Clusters( k ), Standardize Data( 1 ) )` and the
control-panel form `{Number of Clusters( k ), "K-Means Clustering"n, Go}`;
`Partial Least Squares( Y( … ), X( … ), Fit( Method( NIPALS ), Initial Number
of Factors( … ) ), Go )`. No Principal Components or Factor Analysis launch
appears in the sample tables.

String table, Multivariate menu: Correlations Multivariate, Inverse
Correlations, Partial Correlations, Scatterplot Matrix (Density Ellipses,
Matrix Format: Lower Triangular / Upper Triangular / Square), Covariance
Matrix, Pairwise Correlations (Variable, by Variable, Correlation, Count,
Lower / Upper CI, Signif Prob), Simple Statistics (Univariate Simple
Statistics: "calculated for each column independently"; Multivariate Simple
Statistics: rows with any missing excluded), Nonparametric Correlations
("Nonparametric: Spearman's ρ" with Spearman ρ · Prob>|ρ|; "Nonparametric:
Kendall's τ" with Kendall τ · Prob>|τ|; "Nonparametric: Hoeffding's D" with
Hoeffding D · Prob>D; Variable by Variable), Outlier Analysis (Mahalanobis
Distances, Jackknife Distances, T Square, UCL Line, "The generalized inverse
is used for distance calculation"), Item Reliability (Cronbach's α: Entire
set, Excluded Col, Standardized α), Correlation Probability, CI of
Correlation, Hotelling's T Square Test ("Specify mean vector for null
hypothesis", Hypothesized Mean), Estimation Method Row-wise / Pairwise / REML
(default REML unless missing values with > 10 variables or > 5000 rows, then
Pairwise). Principal Components: "Principal Components: on Correlations | on
Covariances | on Unscaled", Eigenvalues (Eigenvalue, Percent, Cum Percent),
Eigenvectors, Loading Matrix, Scree / Score / Loading Plot, "Prin". Factor
Analysis: Factoring Method (Principal Axis, Maximum Likelihood), Prior
Communality, Rotation Method, Unrotated / Rotated Factor Loading, Final
Communality Estimates, Variance Explained by Each Factor, Factor Structure,
Rotation Matrix, "Rotation not possible with 1 factor". Discriminant:
Discriminant Method ("Linear, Common Covariance", "Quadratic, Different
Covariances", "Regularized, Compromise Method"; Regularization Lambda /
Gamma), priors (Equal Probabilities, Proportional to Occurrence, Specify
Priors), Canonical Details (Eigenvalue, Percent, Cum Percent, Canonical Corr,
Wilks' Lambda, Approx. F, NumDF, DenDF, Prob>F), Score Summaries (Number
Misclassified, Percent Misclassified, -2LogLikelihood), Discriminant Scores
(Row, Actual, SqDist(Actual), Prob(Actual), -Log(Prob), Predicted, Prob(Pred),
"'*' indicates misclassified"), Show Distances / Probabilities to Each Group.
Hierarchical Clustering ("Method = "): Clustering History (Number of
Clusters, Distance, Leader, Joiner), Cluster Summary, Dendrogram. K-Means
Clustering: Cluster Summary, Cluster Means, Cluster Standard Deviations.
Partial Least Squares: Model Comparison Summary (Method, Number of Factors,
Percent Variation Explained for Cumulative X / Cumulative Y, Number of VIP >
0.8), Percent Variation Explained (Number, X Effects / Y Responses, this and
cumulative), Root Mean PRESS Plot, VIP, X / Y Loadings, X Scores, Model
Coefficients for Centered and Scaled Data, NIPALS / SIMPLS, KFold /
Leave-One-Out; van der Voet T² stays deferred (spec §11).

### Decisions (Inferred where the tree is silent)

* Principal Components / Factor Analysis launch grammar follows the menu
  vocabulary: `Principal Components( Y( … ), Estimation Method( "Default" ),
  "on Correlations", Eigenvalues( 1 ), Eigenvectors( 1 ), Loading Matrix( 1 ),
  Scree Plot( 1 ) )`; `Factor Analysis( Y( … ), Factoring Method( "Principal
  Axis" ), Number of Factors( k ), Rotation Method( "Varimax" ) )`. The
  Multivariate options are scripted by their menu names in ASCII
  (`Spearman's Rho( 1 )`, `Kendall's Tau( 1 )`, `Hoeffding's D( 1 )`,
  `Cronbach's Alpha( 1 )`, `Standardized Alpha( 1 )`, `T Square( 1 )`,
  `Hotelling's T Square Test( μ… )`, `Set Alpha Level( α )` when `level ≠
  0.95`); the report titles keep the Greek forms ("Nonparametric: Spearman's
  ρ", "Cronbach's α", "Hotelling's T² Test"). Discriminant scripts
  `Discriminant Method( "Linear, Common Covariance" )`, `Regularization Lambda
  / Gamma`, `Proportional to Occurrence( 1 )` / `Specify Priors( … )`,
  `Discriminant Scores( 1 )`, `Show Distances / Probabilities to Each Group(
  1 )`; PLS scripts `Validation Method( KFold( n ) | Leave-One-Out )` and
  `Fit( Method( NIPALS ), Number of Factors( k ), [No Scale( 1 )] )`.
* Report shapes: Multivariate = Correlations (square matrix, `meta["matrix"]`)
  + Scatterplot Matrix plot spec, then the requested options in menu order;
  pairwise tables list each pair once, later variable first ("b by a"); CI of
  Correlation is rendered as a pairwise table (Variable, by Variable,
  Correlation, Lower, Upper); Simple Statistics gives the Univariate (per
  column: Mean, Std Dev, N, Minimum, Maximum) and Multivariate (complete
  rows) tables; Cronbach's α is two tables ("Entire set", with the
  standardized value on request, then "Excluded Col"); Outlier Analysis has
  one outline per distance with the plot spec, a Row / Distance table and the
  UCL text; Hotelling's T² Test shows the hypothesized means and the T² / F /
  NumDF / DenDF / Prob>F row.
* Principal Components is titled "Principal Components: on Correlations" (or
  Covariances / Unscaled) with Summary Plots (score and loading plot specs),
  Eigenvalues (Number, Eigenvalue, Percent, Cum Percent), Eigenvectors and
  Loading Matrix (Prin1…); the Bartlett ChiSquare columns are not reported.
* Factor Analysis defaults the number of factors to the Kaiser count of
  eigenvalues > 1 (clamped to 1…p−1); the report carries Final Communality
  Estimates, Variance Explained by Each Factor (Percent = variance / p),
  Unrotated and Rotated Factor Loading, Rotation Matrix and a loading plot
  spec.
* Discriminant takes the classification column as X and the covariates as Y
  (the reference's roles). Canonical Details = the eigenvalue table
  (Eigenvalue, Percent, Cum Percent, Canonical Corr, Likelihood Ratio, Approx.
  F, NumDF, DenDF, Prob>F from `canonical_tests`), the four MANOVA tests
  (`manova_tests`) and Scoring Coefficients; Score Summaries = the Training
  row (Count, Number / Percent Misclassified, -2LogLikelihood from the
  posteriors) and the Counts: Actual Rows by Predicted Columns matrix;
  Discriminant Scores uses -log10 for "-Log(Prob)" and "*" for misclassified
  rows.
* Hierarchical Cluster requires `:nclusters`; Clustering History takes Leader
  / Joiner from `clustering_history` (lowest original row of each cluster, or
  the `:label` column); Cluster Summary = Cluster, Count and the means. K
  Means Cluster requires `:nclusters` (seeded restarts via `:seed`, `:starts`)
  and reports Cluster Summary, Cluster Means, Cluster Standard Deviations and
  a biplot spec on the first two principal components.
* Partial Least Squares reports the Model Comparison Summary (Number of VIP >
  0.8 included), then "<Method> Fit with k Factors" holding the Root Mean
  PRESS table and plot (when the kernel validated), Percent Variation
  Explained, Variable Importance Plot (+ VIP table), Model Coefficients for
  Original Data (the kernel's units; the centered-and-scaled table is not
  reported) and, on request, X / Y Loadings and X Scores.
* Freq: row replication through `subset_table` for `:Multivariate` only; the
  other six reject Freq, all reject Weight; By is honoured everywhere (one
  sub-report per group, titled "<Platform> g=a").
* Kernel additions made for the platform (QFStats, spec §11): Correlation
  Probability and Fisher-z limits in `multivariate(…; level)`; canonical
  eigenvalues now from the SSCP matrices W⁻¹B (the P2 version used the
  mean-square matrices, which inflated the canonical correlations); `actual`
  groups in `DiscriminantResult`; `canonical_tests`, `manova_tests`,
  `clustering_history`; `stds` in `KMeansResult`.
* Not implemented (reference-present, pending): REML estimation, Matrix
  Format rendering beyond the recorded option, Color Maps, Item Reliability
  beyond Cronbach's α, the Bartlett / ChiSquare columns of the eigenvalue
  table, Factor Analysis prior-communality choices and the maximum-likelihood
  significance test, Wide Linear discriminant, ROC Curve, stepwise variable
  selection, Normal Mixtures / Self Organizing Map / CCC, van der Voet T² and
  the centered-and-scaled coefficient table of PLS, graphics proper (P4).

### API

`run_platform(:Multivariate, dt, RoleSpec(y, by, freq); level, options)` with
`options` keys `estimation_method`, `correlations`, `correlation_probability`,
`ci_of_correlation`, `inverse_correlations`, `partial_correlations`,
`covariance_matrix`, `pairwise_correlations`, `simple_statistics`,
`nonparametric` (`true` or a subset of `:spearman`, `:kendall`, `:hoeffding`),
`cronbach_alpha`, `standardized_alpha`, `outlier_analysis` (`true` or a subset
of `:mahalanobis`, `:jackknife`, `:t2`), `outlier_alpha`, `hotelling` (`true`
or the mean vector), `scatterplot_matrix`, `density_ellipses`,
`matrix_format`. `run_platform(:PrincipalComponents, …; options)` with `on`,
`eigenvalues`, `eigenvectors`, `loading_matrix`, `scree_plot`;
`:FactorAnalysis` with `nfactors`, `method`, `rotation`; `:Discriminant`
(`RoleSpec(x = group, y = covariates)`) with `method`, `lambda`, `gamma`,
`priors`, `canonical_details`, `show_classification_counts`,
`discriminant_scores`, `show_distances`, `show_probabilities`;
`:HierarchicalCluster` with `method`, `nclusters`, `standardize`, `label`,
`dendrogram_scale`; `:KMeansCluster` with `nclusters`, `standardize`, `seed`,
`starts`; `:PartialLeastSquares` (`RoleSpec(y = responses, x = predictors)`)
with `nfactors`, `method`, `validation` (`:kfold`, `:loo`, `:none`), `folds`,
`seed`, `scale`, `loadings`, `x_scores`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "Multivariate family" (86
assertions): every table against the kernels (correlation / probability /
inverse matrices, pairwise rows and counts, Spearman / Kendall cells,
Cronbach's two tables, outlier distances and UCL, simple statistics,
Hotelling), the scripts of all seven platforms, Freq replication (counts
double), By sub-reports, PCA titles per matrix, FA with and without rotation,
Discriminant Canonical Details / Score Summaries / Discriminant Scores
columns, single-linkage clustering history on three separated groups, k-means
means and standard deviations, PLS summary / coefficients / VIP / loadings and
the K-fold Root Mean PRESS table, plus the error paths. QFPlatforms suite:
202 assertions.

## 5. Control Chart and Pareto Plot (2026-11-02)

### Evidence (Observed)

Sample scripts: `Control Chart( Chart Col( Height, XBar, R ), Sample Size( 5 ),
K Sigma( 3 ) )`, `Chart Col( Height, XBar( Box Plots ) )`, `KSigma( 3 )`,
`Chart Col( :Sample Red, NP( Avg( ppp ) ) )` (`demoSixQualityGraphs.jsl`,
`demoRedBeads.jsl`); `Pareto Plot()` and `Control Chart Builder()` launches in
platform starter. No control chart is embedded in the sample tables. String
table: launch roles Process, Sample Label, Sample Size (Constant / column),
Unit Size, Phase; chart types XBar, R, S, Individual Measurement (IR), Moving
Range, Median Moving Range, P, NP, C, U, UWMA, EWMA, CUSUM, Levey Jennings,
Run Chart, Presummarize (Individual / Moving Range on Group Means / Group Std
Devs); parameters Range Span, Moving Average Span, Weight, H, Shift, Delta,
Head Start, Two Sided, Data Units; "^CHARTTYPE of ^COLNAME" titles with the
axis names Mean of / Range of / Standard Deviation of / Moving Range of /
Proportion for / Number for / Count for / Count Per Unit for / Moving Avg of
/ EWMA of / Cumulative Sum of / Run Chart of; Avg, LCL, UCL, Sigma, Limits,
Show Limits Legend, Show Center Line, Show Control Limits, Show Zones, Tests
(All Tests; Test 1 "One point beyond Zone A" … Test 8 "Eight points in a row
on both sides of the center line with none in Zones C"), Westgard Rules (All
Rules; Rule 1 2S, 1 3S, 2 2S, R 4S, 4 1S, 10 X), Show Parameters / Show ARL
/ Show V Mask (CUSUM), Capability with the sigma choices "overall standard
deviation (Levey Jennings)", "average of ranges", "average of unbiased
standard deviations", OC Curve, "Capability analysis is not available for
attribute control charts with unequal sample sizes", "In P & C charts, input
avg is multiplied by the sample size", "For P Chart, data should either all
be proportions or counts". OC formulas Observed in
`Resources/Builtins/OCCurve-XBar/P/NP/C/U.jsl` (normal for XBar; binomial /
Poisson with "an equal limit is conforming": floor(UCL), ceil(LCL) − 1).
Pareto Plot: roles Cause (Y), X (Grouping), Freq; Per Unit Analysis (Constant
Sample Size, Value In Freq Column, Cause Code), "Pooled Total Sample Size =
^1", Percent Scale, N Legend, Category Legend, Show Cum Percent Curve / Axis
/ Points, Combine / Separate Causes, Threshold of Combined Causes, Test Rates
Across Groups, Test Rate Within Groups.

### Decisions (Inferred where the tree is silent)

* Kernels (QFStats `control.jl`, spec §13): constants d2 / d3 / c4 / d4
  from the normal range distribution; σ̂ by the average of Rᵢ/d2(nᵢ)
  (XBar-R), the average of sᵢ/c4(nᵢ) (XBar-S), the (median) moving range
  (IMR) or the overall standard deviation (Levey Jennings); limits center ±
  k·SE with the R / S / MR lower limits clipped at 0 and the P / NP limits
  clipped to the admissible range; UWMA / EWMA by the exact variance
  recursions; tabular two-sided CUSUM with k = shift/2 and FIR head start;
  Tests 1–8 and the Westgard rules on (statistic − center)/SE, reported at
  the point completing the pattern; OC curves by the builtins' formulas;
  Pareto counts in descending order with ties by first appearance.
* Roles: Y = process column(s), X = Sample Label (subgroup column); without X
  the rows are chunked by `:sample_size` (default 1). Default chart: XBar-R
  when subgroups have more than one row, otherwise IMR. Attribute charts take
  the counts as Y (one row per sample) and the sizes from `:sample_size`
  (number or column) or `:unit_size` (column).
* Report: one outline per chart titled "<Type> of <y>" (pairs XBar + R, XBar
  + S, Individual Measurement + Moving Range, the two Presummarize charts),
  each holding the plot spec (labels, statistic, center, LCL, UCL, SE,
  sizes, phase, violation indices; `ylabel` by the reference axis names), a
  "Limits" table (Avg, LCL, UCL, Sigma, K Sigma, Sample Size; a Phase column
  and one block per phase with `:phase`; LCL / UCL blank when they vary by
  sample), a "Tests" table (Sample, Test, Description; "No test failures")
  when tests were requested, the Capability Analysis tables (shared with
  Distribution; sigma = the chart's σ̂ unless `:overall` or a number) and the
  OC Curve spec, both on the first chart of a pair. CUSUM reports the plot
  spec (standardized sums, or data units), a "Parameters" table (Target,
  Sigma, H, Shift, K, Head Start, Two Sided, Data Units) and the points
  beyond H as tests.
* Script: `Control Chart( Chart Col( :y, XBar, R | XBar( Box Plots ), R |
  XBar, S | Individual Measurement, Moving Range | P | NP( Avg( c ) ) | C | U
  | UWMA( Span( m ) ) | EWMA( Weight( λ ) ) | CUSUM( H( h ), Shift( δ ), Two
  Sided( 1 ), [Head Start( v )], [Data Units( 1 )] ) | Levey Jennings | Run
  Chart | Presummarize( Individual on Group Means, Moving Range on Group
  Means ) ), [Sample Size( n | :col )], [Unit Size( :col )], [Sample Label(
  :x )], K Sigma( k ), [Phase( :p )], [Sigma( σ )], [Range Span( r )],
  [Median Moving Range( 1 )], [All Tests( 1 ) | Test i( 1 ) …], [All Rules(
  1 ) | Rule 1 2S( 1 ) …], [Capability( LSL( ), USL( ), Target( ) )], [OC
  Curve( 1 )], [By( … )] )`; `Pareto Plot( Cause( :c ), [X( :g… )], [Freq( :f
  )], [Per Unit Analysis( Constant Sample Size( N ) )], [Percent Scale( 1 )],
  [Show Cum Percent Curve( 0 )], [N Legend( 1 )], [By( … )] )`.
* Pareto: one plot spec + a Cause / Count / Percent / Cum Percent table (+
  Per Unit with a constant sample size); with X groupings one outline per
  combination ("line=L1") in the pooled cause order and the "Pooled Total
  Sample Size" text.
* Desktop **Control Chart Builder** opens a separate window. Drag a continuous
  column onto the canvas to set or replace Y; double-click a column or drop it
  on **New Y Chart** to append another response. **Phase** splits the series,
  **By** adds separate groups, and **Time** and **Subgroup** are alternative
  assignments to the single X role. Auto uses Time as individual observation
  labels; repeated subgroups or a constant sample size above one select XBar/R.
  **Chart Options** exposes the same settings as the preset dialogs. The
  `control_chart_preview` operation runs the existing platform on the full
  table, ignoring excluded rows, without recording a script or replacing the
  current report. **Done** publishes the analysis. Closing discards the draft.
  The preset menu entries still open their individual launch dialogs.
* Static reference: Zword on the Windows JMP 19 executable (SHA-256 prefix
  `ac10a03aba21eab6`). The instructions at `0x1400d769b` (`488d057e517106`)
  and `0x1400d78a2` (`488d0557507106`) reference examples for continuous Y
  and subgroup assignment respectively. `0x1412b2813` (`488d05e68f5305`)
  references the phase box name, and `0x141358640` (`488d05e9b34905`)
  references the reset action name. Instruction decoding was complete at
  these sites; function analysis was partial. The independent window layout
  and drop targets follow the supplied screenshot, not recovered source code.
* Not implemented (reference-present, pending): Laney
  P' / U', Rare Event (G / T) charts, Multivariate Control Chart, Variability
  Chart, alpha-based limits, CUSUM ARL and the V-mask geometry, Get / Save
  Limits and the Sigma / Limits column properties, Alarm Script, OC curves for
  R / S / EWMA / CUSUM; Pareto Per Unit Analysis "Value In Freq Column" /
  "Cause Code", Test Rates Across / Within Groups, Threshold of Combined
  Causes, Combine / Separate Causes.

### API

`run_platform(:ControlChart, dt, RoleSpec(y, x, by); level, options)` with
`options` keys `chart` (`:xbar_r`, `:xbar_s`, `:xbar`, `:r`, `:s`, `:imr`,
`:im`, `:mr`, `:p`, `:np`, `:c`, `:u`, `:uwma`, `:ewma`, `:cusum`,
`:levey_jennings`, `:run`, `:presummarize`), `k`, `sample_size`, `unit_size`,
`phase`, `sigma`, `sigma_from` (`:range`, `:std`, `:overall`), `center`,
`range_span`, `median_moving_range`, `span`, `weight`, `h`, `shift`,
`cusum_k`, `head_start`, `two_sided`, `data_units`, `target`, `on`
(`:means`, `:std_devs`), `box_plots`, `tests` (`true` or numbers),
`westgard` (`true` or rules), `capability` (`Dict(:lsl, :usl, :target,
:sigma => :chart | :overall | number)`), `oc_curve`; `input[:chart]` records
the chart. `run_platform(:Pareto, dt, RoleSpec(y = cause, x = groupings,
freq, by); options)` with `sample_size`, `percent_scale`, `cum_percent_curve`,
`n_legend`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "Control Chart and Pareto" (64
assertions): XBar-R / XBar-S / IMR / EWMA / CUSUM / Presummarize / Levey
Jennings / Run / P / NP / C / U reports against the kernels, the Limits and
Parameters tables, phases, tests, capability with the chart sigma, OC curves,
By groups, every script form and the error paths; Pareto counts, pooled
ordering across groups, per-unit rates and scripts. QFPlatforms suite: 266
assertions.

## 6. DOE (2026-11-02)

### Evidence (Observed)

Script grammar (P2 spec §9, from the sample tables and scripts): `DOE(Custom
Design | Full Factorial Design | Screening Design | Response Surface Design |
Definitive Screening Design | Mixture Design | Space Filling Design | Evaluate
Design, {Add Response(Maximize | Minimize | Match Target | None, "Y", lo, hi,
importance), Add Factor(Continuous, lo, hi, "X", changes) | Add
Factor(Categorical, {…}, "X", 0) | Add Factor(Blocking, runs, "B"), Add
Term({i, p}, …), Add Alias Term(…), Set Random Seed(n), Number of Starts(k),
Set Sample Size(n), Optimality Criterion(Make D-Optimal Design | Make
I-Optimal Design), Make Design(choice), Center Points(n), Replicates(r), Set
Axial Choice(k), Number of Extra Runs(n), Set Run Order(…), Make Table})`;
the launcher names `DOE( Custom Design )`, `DOE( Screening Design )` … in
platform starter; window titles = the design names; design tables with
"Pattern", the factor columns and the "DOE Dialog" / "Model" / "Evaluate
Design" scripts. String table: Design Generation, Make Design, Make Table,
Number of Runs, Design Diagnostics (D Efficiency, G Efficiency, A Efficiency,
Average Variance of Prediction, Design Creation Time), Power Analysis
(Anticipated Coefficient, Anticipated RMSE, Significance Level, Signal to
Noise Ratio, Power), Estimation Efficiency (Fractional Increase in CI Length,
Relative Std Error of Estimates), Alias Matrix, Color Map on Correlations,
Aliasing of Effects / Confounding Pattern, Prediction Variance Profile,
Fraction of Design Space Plot, Alias Terms, Define Factor Constraints.

### Decisions (Inferred where the tree is silent)

* One platform symbol `:DOE`; `options[:design]` selects the builder
  (`:full_factorial`, `:screening`, `:response_surface`, `:custom`,
  `:definitive_screening`, `:mixture`, `:space_filling`) or `:evaluate`. The
  reference designs without a data table; here factors come from
  `options[:factors]` (a vector of `DOEFactor`, the primary path) or from the
  X columns of `dt` (continuous → low / high from the values, nominal → the
  observed levels; the "Pattern" and Y columns are skipped); responses from
  `options[:responses]` or the Y names (goal Maximize).
* Construction reports: title = the design name; a text line with the run
  count and model terms; screening designs add Generators, the defining
  relation and the "Aliasing of Effects" table; response surface designs the
  axial value; definitive screening the orthogonality note; the "Design"
  table (Pattern, factors in natural units, empty responses) with the coded
  rows in `meta`; then the Evaluate Design blocks for the design's own model
  (skipped with a note when the model is singular). The design `DataTable`
  is returned in `input[:table]`; `script` holds the "DOE Dialog" statement
  and the "Model" (Fit Model) statement.
* Evaluate Design (`:evaluate` on an existing design table): rows coded with
  `code_value`, model from `options[:terms]` (`:main_effects` default,
  `:interactions`, `:rsm` or explicit terms), alias terms, anticipated
  coefficient / RMSE / significance level; report blocks Design Diagnostics
  (D / G / A Efficiency, Average Variance of Prediction, Runs, Parameters),
  Power Analysis (Term, Anticipated Coefficient, Power), Estimation Efficiency
  (Term, Relative Std Error of Estimates, Fractional Increase in CI Length),
  Alias Matrix (when alias terms are given) and Color Map on Correlations
  (plot spec + the matrix); script `DOE(Evaluate Design, {…, Add Alias
  Term(…), Make Table})` through the new kernel `design_script`.
* Desktop Augment Design (2026-11-07): DOE menu opens the data-file picker;
  source table, column roles, bounds/levels, model, added runs, D/I criterion,
  preview, before/after rank and diagnostics, and a new augmented data table.
  Typed requests call `QFStats.augment_design`; source and preview IDs protect
  stale operations. This is not yet exposed through the generic DOE launcher
  or the `DOE(Augment Design, ...)` scripting grammar.
* Not implemented (reference-present, pending): Prediction
  Variance Profile / Surface and Fraction of Design Space plots (profiler
  machinery, P3 Profiler), Design Creation Time, Relative Estimation
  Efficiency between designs, Compare Designs, constraints / disallowed
  combinations, Simulate Responses, Taguchi / Choice / Covering Array, the
  Coding and Design Role column properties.

### API

`run_platform(:DOE, dt, RoleSpec(y, x); options)` with `design`, `factors`,
`responses`, `terms`, `alias_terms`, `name`, `seed`, `run_order`,
`center_points`, `replicates`, `choice`, `type`, `axial`, `inscribe`, `runs`,
`criterion`, `starts`, `grid`, `extra_runs`, `degree`, `levels`, `evaluate`
(default true), `coefficient`, `rmse`, `alpha`; `input[:table]`,
`input[:rows]`, `input[:factors]`, `input[:terms]`, `input[:info]` and, for
`:evaluate`, `input[:evaluation]`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "DOE" (37 assertions): full
factorial (columns, levels, scripts, 100 % D efficiency, power rows),
screening 2^(5−2) with generators and aliasing, D-optimal custom design at
100 %, CCD run count and axial text, DSD 13 runs, simplex centroid 7 runs,
Latin hypercube 10 runs, table-defined factors, Evaluate Design on the full
factorial (D = 100, zero fractional CI increase, identity correlations, zero
alias matrix, scripts) and the error paths. QFPlatforms suite: 303
assertions.

## 7. Partition (2026-11-02)

### Evidence (Observed)

Sample tables ("Diabetes", "Equity", "Mushroom"): `Partition( Y( :y ), X( … ),
Validation( :Validation ), Split History( 1 ), Informative Missing( 1 ), Show
Split Prob( 1 ), Criterion( "Maximize Significance" ), Initial Splits( :LTG <
4.6444, {:BMI < 24.6}, {:BMI < 30.8, {}, {:BMI < 32.3}} ) )`, `Method( "K
Nearest Neighbors" | "Naive Bayes" )`, `K( 10 )`; `Partition( y( :Species ),
x( … ) )` in the scripts. String table: "Partition for ^COLNAME", Split Best,
Prune Worst, Criterion, Missing Value Rule, Minimum Size Split ("Enter minimum
number or minimum fractional portion"), Lock Columns, Small Tree View, Leaf
Report (Response Prob, Response Counts), Column Contributions (SS / G^2,
Number of Splits, Portion), Leaf Contributions, Split History, K Fold
Crossvalidation, Lift Curve, ROC Curve, Initial Splits, Candidates (All Rows,
Level, Prob, Candidate SS, Candidate G^2, LogWorth, Cut Point, "Constrained by
minimum size"), Split Here / Split Specific / Prune Below, Ordinal Restricts
Order ("consider only splits that preserve order"), "Column ^C has ^N levels
and involves testing all ^K possible splits", "G^2 is the likelihood ratio
chi-square statistic", Imputes, Number of Splits, N, RSquare, Entropy
RSquare, Misclassification Rate, RMS Error, Validation Portion, Decision Tree
/ Bootstrap Forest / Boosted Tree.

### Decisions (Inferred where the tree is silent)

* New kernel `partition.jl` (spec §14): LogWorth = −log10 of the
  Bonferroni-adjusted p-value (F test of the between-group SS for a continuous
  response, the G² likelihood-ratio χ² for a nominal one; the multiplier is
  the number of cuts examined — the reference's calibrated adjustment is not
  reproducible from the installed tree); continuous cuts at the right branch's
  minimum value ("x<c" / "x>=c"); nominal predictors are ordered by the
  response mean (the first level's rate for nominal responses) and split along
  that order, ordinal ones in level order under Ordinal Restricts Order;
  informative missing sends missing values to the better side and counts them
  as Imputes; Split Best takes the leaf × term with the largest LogWorth
  (`:criterion => :statistic` for Maximize Split Statistic); Prune Worst drops
  the twig with the smallest statistic.
* Report "Partition for y": the summary table (RSquare, RMSE, N, Number of
  Splits; Training / Validation rows with a holdout), Fit Details for nominal
  responses (Entropy RSquare, Misclassification Rate), "Decision Tree" with the
  tree plot spec and a node table (Node, Parent, Label, Count, Mean / Std Dev
  or the level probabilities, Split, Cut Point, Candidate SS / G^2, LogWorth,
  Imputes), then on request Candidates per leaf, Leaf Report (continuous: Leaf
  Label, Mean, Count, Std Dev; nominal: Response Prob and Response Counts),
  Column Contributions (Term, Number of Splits, SS / G^2, Portion) and Split
  History (Number of Splits, RSquare, Validation RSquare).
* Validation: `:validation_portion` (seeded random holdout) or `:validation
  => col` (rows valued 1 or "Validation"); the validation RSquare / RMSE /
  misclassification score the training tree.
* Script: `Partition( Y( :y ), X( … ), [Validation( :v ) | Validation
  Portion( p )], [Criterion( "Maximize Split Statistic" )], [Minimum Size
  Split( n )], Informative Missing( 1 | 0 ), [Ordinal Restricts Order( 0 )],
  [Show Split Prob( 1 )], [Split History( 1 )], [Leaf Report( 1 )], [Column
  Contributions( 1 )], [Show Split Candidates( 1 )], Initial Splits( <tree> )
  | Split Best( k ), [By( … )] )` — the grown tree is reproduced as the
  reference's recursive `Initial Splits` (the left condition `:x < c` or `:g
  = {"a", "b"}`, then `{left}`, `{right}`; `{}` for a leaf); with By the
  statement carries `Split Best( k )` instead.
* Not implemented (reference-present, pending): Bootstrap Forest, Boosted
  Tree, K Nearest Neighbors, Naive Bayes, K Fold Crossvalidation, Lift / ROC
  curves, Leaf Contributions, Lock Columns, Split Specific / Split Here / Prune
  Below by node, the automatic Go with validation, Missing Value Rule
  "Random", exhaustive nominal groupings and the calibrated LogWorth
  adjustment, AICc, Save columns / formulas.

### API

`run_platform(:Partition, dt, RoleSpec(y, x, by); options)` with `splits`,
`minimum_size`, `validation_portion`, `validation`, `seed`,
`informative_missing`, `ordinal_restricts_order`, `criterion`, `prune`,
`method` (`:decision_tree`), `show_split_prob`, `candidates`, `leaf_report`,
`column_contributions`, `split_history`; `input[:result]` holds the
`PartitionResult`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "Partition" (26 assertions): the
summary, node, Leaf Report, Column Contributions and Split History tables
against the kernel, the Candidates outlines, the exact script with Initial
Splits, a two-split tree, a nominal response (Fit Details, Response Prob /
Counts), a validation column (Training / Validation rows, Validation RSquare
history), Prune Worst, By groups with Split Best, and the error paths.
QFPlatforms suite: 329 assertions.

## 8. Profiler and Contour Profiler (2026-11-02)

### Evidence (Observed)

`Run( Profiler( 1 ) )` in the Fit Model scripts of the sample tables;
`Profiler( 1, Confidence Intervals( 1 ), Term Value( DegreesC( 225, Lock( 0 ),
Show( 1 ) ), HoursL( 1200, Lock( 0 ), Show( 1 ) ) ) )` in the Fit Life by X
reports; string table: "Prediction Profiler — the change in predicted
response as you vary one factor at a time, holding the other factors at their
current values", Confidence Intervals, Prop of Error Bars, Desirability
Functions, Maximize Desirability, Maximization Options, Set Desirabilities,
Save Desirabilities ("stores current desirability curve settings as response
column properties"), Response Limits (Goal Maximize / Minimize / Match Target
/ None, Lower, Middle, Upper, Importance), Default N Levels, Reset Factor
Grid, Maximize and Remember, Remembered Settings, Sensitivity Indicator,
Interaction Profiler, Surface Profiler, Simulator; Contour Profiler (Factor,
Current X, Contour, Current Y, Lo Limit, Hi Limit, Horizontal Factor,
Vertical Factor, Grid Density, Surface Plot, Contour Grid, "Cannot contour,
need two or more continuous factors").

### Decisions (Inferred where the tree is silent)

* Two platforms, `:Profiler` and `:ContourProfiler`, fit Standard Least
  Squares models (one per Y, effects from the X roles or `options[:effects]`)
  and profile their predictions through the new kernel helpers
  (`profile_factors`, `predict_at` with √(x' Cov x) standard errors,
  `desirability`, `overall_desirability`, `response_limits`,
  `maximize_desirability`; spec §15). Other personalities are pending.
* Current settings: the factor means (continuous) and first levels (nominal)
  unless `options[:settings]` says otherwise; traces over `n_levels` (default
  41) equally spaced values of the data range, or the levels; confidence
  intervals are t-based on the mean response.
* Report "Prediction Profiler": the Current X table; per response an outline
  with the Current Y table (plus Lower / Upper limits), the
  prediction-profiler plot spec and the "Profiles" outline with one trace
  table per factor; "Desirability Functions" (Response, Goal, Lower, Middle,
  Upper, Importance, Current Y, Desirability and the Overall row) and
  "Maximize Desirability" (Factor / Setting and Response / Predicted /
  Desirability tables) on request. Response limits come from
  `options[:response_limits]` or the table's DOE responses metadata. The
  desirability functions are piecewise linear through the defaults 0.0183 /
  0.5 / 0.9819 (Match Target 0.0183 / 0.9819 / 0.0183); the maximization is
  a coordinate-wise grid search.
* "Contour Profiler": the Factor / Current X / Role table, the Response /
  Contour / Current Y / Lo Limit / Hi Limit table (the contour value defaults
  to the current prediction, the limits to the response limits) and the
  contour plot spec with the prediction surfaces over the horizontal ×
  vertical grid.
* Script: the Fit Model statement with `Run( Profiler( 1, [Confidence
  Intervals( 1 ),] Term Value( x( v, Lock( 0 ), Show( 1 ) ), … )[,
  Desirability Functions( 1 )][, Maximize Desirability] ) )` or `Run( Contour
  Profiler( 1, Horizontal Factor( :h ), Vertical Factor( :v ), Term Value( … )
  ) )`; nominal settings are quoted.
* Not implemented (reference-present, pending): profilers for the other
  personalities and for formula columns (the standalone Profiler platform),
  prediction intervals and Prop of Error Bars, the exact reference
  desirability curve shape, Lock / Show per factor, Interaction / Surface /
  Mixture profilers, the Simulator, Sensitivity Indicator, Assess Variable
  Importance, Save Desirabilities / Remembered Settings persistence.

### API

`run_platform(:Profiler, dt, RoleSpec(y, x, by); level, options)` with
`effects`, `settings`, `n_levels`, `confidence_intervals`,
`desirability_functions`, `maximize_desirability`, `maximize_levels`,
`response_limits`; `run_platform(:ContourProfiler, …)` with `effects`,
`settings`, `horizontal`, `vertical`, `grid`, `contour`, `response_limits`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "Profiler" (27 assertions): Current
X / Current Y against `predict_at`, confidence limits, trace tables at the
range ends, nominal traces, the plot spec, the exact `Term Value` script,
two-response desirability with limits and importances, Maximize Desirability
settings (x = 20, g = b) and the Overall row, the Contour Profiler tables, the
5 × 5 surface, its script and the error paths. QFPlatforms suite: 356
assertions.

## 9. Survival family (2026-11-02)

### Evidence (Observed)

Sample tables: `Survival( Y( :days ), Censor( :Censor ), Grouping( :Group ),
Survival Plot( 1 ) )`; `Life Distribution( Y( :Time ), Censor( :censor ),
Censor Code( 1 ), <<Fit Lognormal, Confidence Interval Method( Wald ), <<Set
Scale( Nonparametric ), Interval Type( Simultaneous ), Show Event Plot
Frequency Label( 0 ) )` and the competing-cause form `Failure Cause( :Causes
), Failure Distribution by Cause( Weibull ), Comparison Criterion( AICc )`;
`Fit Life by X( Distribution( Weibull ), Relationship( Arrhenius Fahrenheit ),
Nested Model Tests( Regression ), Y( :Time ), X( :Temp ), Censor( :censor ),
Censor Code( 1 ), Freq( :Count ), <<Fit Weibull, <<Time Acceleration
Baseline( 150 ), <<Add Quantile …, Show Surface Plot( 1 ) )` with `Y( :HoursL,
:HoursU )` for intervals; `Recurrence Analysis( Y( :Age ), Cost( :Cost ),
Label( :EngineID ), Grouping( :System ID ), Fit Model( Scale Effects( … ),
Run Model, Model Type( … ) ) )`; `Reliability Growth( Input Format( Time to
Event ), Time to Event( :Hours ) | Time to Event( :Interval Start, :Interval
End ), Event Count( :Fixes ), Phase( :Design Phase ), Crow AMSAA | Piecewise
Weibull NHPP | Reinitialized Weibull NHPP | Piecewise Weibull NHPP Change
Point Detection )`, `Input Format( Dates ), Timestamp( :Date )`;
`Degradation( Y( :Crack Size ), Time( :Cycles ), Label( :Unit ), X( :Degrees
C ), Application( Repeated Measures Degradation | Stability Test ), Connect
Data Markers, Show Fitted Lines, Set Upper Spec Limit( . ), Inverse
Prediction Interval( … ), Inverse Prediction Alpha( 0.05 ), Path
Specifications( Simple Linear( Select X Scale, Select Y Scale, Slope(
Different | Common ), Intercept( Different | Common | Zero ) ) ), Use Pooled
MSE for Nonpoolable Model( 0 ) )`; `Reliability Forecast( Input Format( Nevada
), Production Count( :Volume ), Timestamp( :Time ), Failure Count(
:"08/2000"n, … ), Life Time Unit( Month ), Interval Censored Failure( 1 ),
Forecast( Distribution, Forecast To, Contract( 12, Month ) ) )`; the Dispatch
paths "Nonparametric Overlay", "Results", "Weibull Results", "Statistics",
"Diagnostics". Report vocabulary (string table, spec §12): Product-Limit
Survival Fit, Number failed / censored, Biased, Quantiles (Median Time, 25% /
75% Failures), Tests Between Groups (Log-Rank, Wilcoxon), Survival / Failure
/ SurvStdErr / At Risk, Show Confid Interval, Show Simultaneous CI;
Nonparametric Estimate, Turnbull Estimate, Parametric Estimate - ^DIST,
Covariance Matrix, Model Comparisons (-2Loglikelihood, AICc, BIC, Number of
Parameters, Comparison Criterion), Distribution / Quantile / Hazard / Density
Profiler, Statistics, MTTF, Individual Causes, Cause Combination; Nested
Model Tests (No Effect, Regression, Location, Location and Scale),
Acceleration Factor, Loglinear Sigma; MCF, MCF Std, MCF LCL / UCL, Number of
recurrences, MCF Differences Between Groups MCF(A)-MCF(B), Test Homogeneity,
Effect Likelihood Ratio Tests; Observed Data, Models, lambda / beta,
Cumulative Events, MTBF, Achieved MTBF, Reliability Growth Slope, Goodness of
Fit (Cramer von Mises, Chi-Square), Average MTBF; Model Summary
(Intercept[Unit=v], Slope[Unit=v], Sigma, Nparm), Inverse Prediction, "level
of 0.25 has ^INTERCEPT intercepts and ^SLOPE slopes …", "ICH Guidelines
indicate an expiration time of ^X"; Existing Risk / Future Risk.

### Decisions (Inferred where the tree is silent)

* Seven platforms in `src/survival.jl`, each a table rendering of a P2 result
  kept in `input[:result]`: `:Survival` (`product_limit`; X = Grouping;
  Summary, Quantiles, Tests Between Groups, one survival table per group with
  pointwise or simultaneous limits, the survival plot spec);
  `:LifeDistribution` (`life_distribution`, or `competing_cause` with
  `:cause`; Statistics, Nonparametric / Turnbull Estimate, Model Comparisons,
  "Parametric Estimate - <dist>" with parameters, covariance, criteria, MTTF
  and the four profiler plot specs; Cause Combination / Individual Causes);
  `:FitLifeByX` (`fit_life_by_x`; "<dist> Results" with Statistics,
  Estimates, Covariance Matrix, Nested Model Tests, Acceleration Factor
  against `:baseline`, Quantile Estimates for `:quantile_probability`);
  `:Recurrence` (`recurrence_analysis`; X = Grouping, `:label` / `:cost`
  options; MCF tables and plot specs, MCF Differences Between Groups, Fit
  Model with Test Homogeneity and the effect tests); `:ReliabilityGrowth`
  (`reliability_growth`; Y = time or interval start / end, `:event_count`,
  `:phase`, `:model`; Observed Data with plot specs, Models → <label> with
  the estimates, phases, covariance, Achieved MTBF, growth slope, Goodness of
  Fit, Average MTBF); `:Degradation` (`degradation`; X = Time, `:label`; plot
  spec, Model Summary with the reference's Intercept[label=unit] /
  Slope[label=unit] rows, Inverse Prediction, Stability Test with the ICH
  sentences and F tests); `:ReliabilityForecast` (`reliability_forecast`;
  Nevada: Y = the failure-count columns with `:production` / `:timestamp`;
  time to event: Y = the time; Observed Data, the life fit, the Forecast
  table and plot spec).
* Censoring is an option (`:censor`, `:censor_code`) as in Fit Model; Freq
  goes to the kernels that take it (Survival, Life Distribution, Fit Life by
  X, Forecast); By is honoured everywhere.
* Scripts follow the Observed forms; the Fit Life by X statement lists
  Distribution / Relationship / Nested Model Tests first as the sample tables
  do; Degradation emits the full Path Specifications block; Forecast emits
  `Forecast( Distribution( … ), Forecast To( h ), [Contract( L, Month )] )`.
* Not implemented (reference-present, pending): parametric fits and competing
  causes inside Survival, the Bayesian / Weibayes / ZI / TH script options of
  Life Distribution, Fit Life by X surface plots and the Box-Cox / custom
  script forms, Recurrence timestamps and Age Scaling, Reliability Growth
  Dates format and the Duane / MTBF graphics proper, the Degradation stress
  covariate X and destructive / nonlinear paths, Forecast Dates / Forecast
  Type( Incremental ) and prediction intervals, and the `:"name"n` quoting of
  column names with special characters in every platform script (names are
  printed bare).

### API

`run_platform(:Survival, dt, RoleSpec(y, x = grouping, freq, by); level,
options)` with `censor`, `censor_code`, `survival_plot`,
`show_confid_interval`, `show_simultaneous_ci`, `show_table`;
`:LifeDistribution` with `censor`, `censor_code`, `distribution` (a family, a
vector or `:all`), `fixed`, `ci_method`, `criterion`, `interval_type`,
`profilers`, `cause`, `omit`; `:FitLifeByX` (`RoleSpec(y, x)`) with `censor`,
`censor_code`, `distribution`, `relationship`, `lambda`, `transform`, `model`,
`loglinear_sigma`, `baseline`, `quantile_probability`; `:Recurrence` with
`label`, `cost`, `end_of_service`, `model`, `scale_effects`, `shape_effects`;
`:ReliabilityGrowth` with `event_count`, `phase`, `model`, `fixed_lambda`,
`fixed_beta`, `gof`, `bootstrap`, `seed`, `interval_size`, `cutpoints`;
`:Degradation` (`RoleSpec(y, x = time)`) with `label`, `upper_spec`,
`lower_spec`, `censoring_time`, `y_scale`, `time_scale`, `intercept`, `slope`,
`interval`, `alpha`, `pooled`, `application`, `stability_alpha`, `confidence`;
`:ReliabilityForecast` with `format`, `production`, `timestamp`, `censor`,
`censor_code`, `distribution`, `horizon`, `contract`, `future_production`,
`interval_censored`, `unit`.

### Tests

`packages/QFPlatforms/test/runtests.jl` "Survival family" (53 assertions):
every table against the kernels (product-limit summary / quantiles / tests /
per-group table, life distribution statistics / comparisons / Weibull
parameters / profilers, Fit Life by X estimates / acceleration factor 1 at
the baseline / quantiles, MCF and the power model, Crow-AMSAA estimates and
goodness of fit, degradation Model Summary and crossings 10 / 5, the Nevada
forecast counts and rows), the seven scripts and the error paths.
QFPlatforms suite: 409 assertions. P3 is complete.
