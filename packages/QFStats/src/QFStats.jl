"""
    QFStats

Pure statistical kernel: descriptive statistics (summary table, reference-
definition quantiles, moments, confidence intervals), distribution fitting
(MLE for the reference Fit Distribution families, AICc comparison, goodness
of fit), correlation and least-squares regression. Nothing here knows about
reports, platforms or a GUI; functions take a `QFData.DataTable` (or plain
vectors) and return plain result structs. `QFPlatforms` assembles these
into `AnalysisReport`s.
"""
module QFStats

using DataFrames
using Dates
using Distributions
using GLM
using LinearAlgebra
using Printf
using Random
using Statistics
using StatsModels
import HypothesisTests
import Optim
import MultivariateStats
import Clustering
import StatsBase
using QFData

include("describe.jl")
include("table_summary.jl")
include("distributions.jl")
include("mixture.jl")
include("fit.jl")
include("discrete.jl")
include("gof.jl")
include("hypothesis.jl")
include("multcomp.jl")
include("oneway.jl")
include("fitmodel.jl")
include("curve_models.jl")
include("logistic.jl")
include("glm.jl")
include("doe.jl")
include("doe_existing.jl")
export evaluate_existing_design
include("doe_augment.jl")
include("doe_screening_fit.jl")
export fit_definitive_screening, combined_effect_summary, prediction_formula
include("doe_special.jl")
export choice_design, maxdiff_design, alt_design, nonlinear_design, msa_design, go_ssd_design, go_ssd_fit, covering_array_design
include("power.jl")
include("multivariate.jl")
include("correlation.jl")
include("regression.jl")
include("reliability.jl")
include("control.jl")
include("partition.jl")
include("profiler.jl")
include("advanced.jl")
include("predictive.jl")
include("bayesian_optimization.jl")
include("pro_modeling.jl")
include("pro_specialized.jl")

export DescriptiveResult, describe_numeric,
       QuantileResult, quantiles, quantile_ref, DEFAULT_QUANTILE_PROBS,
       Moments, moments,
       ConfidenceIntervals, confidence_intervals,
       SmallestExtremeValue, JohnsonSb, GeneralizedLog, SHASH, KernelDensityEstimate,
       ZeroInflated,
       distribution_families, smooth_curve,
       DistributionFit, fit_distribution, fit_distributions,
       ComparisonRow, FitComparison, compare_distributions, fitted_quantiles,
       GoodnessOfFit, goodness_of_fit, gof_statistic,
       group_values, MeanTestResult, test_mean, SignedRankResult, signed_rank_test,
       StdDevTestResult, test_std_dev, ProbabilitiesTestResult, test_probabilities,
       ProportionTestResult, test_proportion, proportion_interval,
       TwoSampleMeansResult, two_sample_means, TwoSampleProportionsResult,
       two_sample_proportions, TwoSampleVariancesResult, two_sample_variances,
       VarianceTestRow, UnequalVariancesResult, unequal_variances,
       RankTestResult, rank_scores_test, EquivalenceResult, equivalence_test,
       MatchedPairsResult, matched_pairs, ContingencyResult, contingency_tests,
       studentized_range_cdf, studentized_range_quantile, dunnett_cdf, dunnett_quantile,
       dunnett_lambdas, OnewayAnova, oneway_anova, PairComparison, MeansComparison,
       compare_means,
       Effect, parse_effect, effect_label, effects_full_factorial, effects_factorial_to_degree,
       effects_polynomial_to_degree, effects_response_surface, FitModelResult, EffectTest,
       LackOfFit, ExpandedEstimate, EffectSummaryRow, fit_model, predict, LSMeansTable, lsmeans,
       lsmeans_differences,
       ChiSqTest, LogisticParameter, OddsRatio, LogisticLackOfFit, LogisticResult, fit_logistic,
       predict_probabilities, GLMResult, fit_glm,
       DOEFactor, continuous_factor, categorical_factor, blocking_factor, discrete_numeric_factor,
       mixture_factor, constant_factor, uncontrolled_factor,
       DOEResponse, doe_response, ModelTerm, intercept_term, main_effect, interaction, quadratic,
       main_effects_model, interactions_model, rsm_model, term_label, model_matrix, model_script,
       DesignResult, full_factorial_design, ScreeningChoice, screening_designs, screening_design,
       response_surface_design, custom_design, augment_design, DesignEvaluation, evaluate_design,
       definitive_screening_design, mixture_design, space_filling_design, design_script, code_value,
       PowerResult, power_one_mean, power_two_means, power_paired_means, power_one_proportion,
       power_two_proportions, power_one_variance, power_two_variances, power_equivalence_one_mean,
       power_equivalence_two_means, power_counts_per_unit, power_two_counts_per_unit, power_anova,
       sample_size, sample_size_one_mean, sample_size_two_means, sample_size_paired_means,
       sample_size_one_proportion, sample_size_two_proportions, sample_size_anova,
       sample_size_counts_per_unit, sample_size_equivalence_one_mean, sample_size_equivalence_two_means,
       MarginResult, margin_of_error_one_mean, margin_of_error_one_proportion, margin_of_error_two_means,
       ci_width_counts_per_unit, margin_of_error_two_counts_per_unit, sample_size_for_margin_one_mean,
       sample_size_for_margin_one_proportion, sigma_quality_level,
       MultivariateResult, multivariate, spearman_rho, kendall_tau, hoeffding_d, CronbachAlpha,
       cronbach_alpha, OutlierDistances, outlier_distances, PrincipalComponents, principal_components,
       FactorAnalysisResult, factor_analysis, DiscriminantResult, discriminant,
       HierarchicalClusterResult, hierarchical_cluster, KMeansResult, kmeans_cluster, PLSResult,
       partial_least_squares, HotellingT2, hotelling_t2, canonical_tests, manova_tests, clustering_history,
       CorrelationResult, correlation_matrix,
       RegressionResult, fit_linear,
       CensoredSample, reliability_data, ProductLimitRow, ProductLimitGroup, GroupTest,
       ProductLimitResult, product_limit, life_families, LifeParameter, LifeFit, LifeComparisonRow,
       LifeDistributionResult, best_fit, life_distribution, LifeEstimate, LifeProfile,
       life_probability, life_survival, life_quantile, life_hazard, life_density, life_mttf,
       life_profiler, relationships, NestedModel, LifeByXResult, fit_life_by_x, life_by_x_quantile,
       life_by_x_probability, acceleration_factor, ParametricSurvivalResult, fit_parametric_survival,
       parametric_survival_quantile, parametric_survival_probability, RiskRatio, BaselineRow,
       ProportionalHazardsResult, fit_proportional_hazards, ReliabilityDemonstration,
       reliability_demonstration, reliability_demonstration_sample_size, ReliabilityTestPlan,
       reliability_test_plan, reliability_test_plan_sample_size,
       MCFRow, MCFGroup, MCFDifferenceRow, MCFDifference, RecurrenceModel, RecurrenceResult,
       recurrence_analysis, GrowthEventRow, GrowthPhase, GrowthGoodnessOfFit, AverageMTBFRow,
       ReliabilityGrowthResult, reliability_growth, growth_mtbf, growth_intensity,
       growth_cumulative_events, degradation_scales, DegradationPath, StabilityTest,
       DegradationResult, degradation, pseudo_failure_table,
       TurnbullRow, turnbull_estimate, life_mrlf, CauseFit, CompetingCauseResult, competing_cause,
       competing_survival, competing_probability, competing_quantile, competing_hazard, ForecastRow,
       ReliabilityForecastResult, reliability_forecast,
       ToleranceInterval, tolerance_interval, PredictionInterval, prediction_interval,
       ProcessCapability, process_capability,
       ci_width_one_variance, margin_of_error_two_proportions, ci_width_two_variances,
       nonparametric_tolerance_sample_size, acceptance_single_sampling_plan,
       control_constants, moving_range, ShewhartChart, xbar_chart, r_chart, s_chart, individual_chart,
       moving_range_chart, uwma_chart, ewma_chart, levey_jennings_chart, run_chart, presummarize_chart,
       CUSUMChart, cusum_chart, AttributeChart, p_chart, np_chart, c_chart, u_chart, western_electric,
       westgard_rules, test_description, oc_curve, ParetoResult, pareto_counts,
       PartitionNode, PartitionResult, partition, partition_candidates, prune_worst, leaf_report,
       profile_factors, predict_at, desirability, overall_desirability, response_limits, maximize_desirability, variable_importance,
       validate_fit, validate_fits, predict_difference,
       stepwise_fit, manova_fit, normal_mixtures, cluster_variables, mca_fit,
       taguchi_arrays, taguchi_design, bibd_design,
       gaussian_process_fit, mds_fit, latent_class_fit,
       laney_p_chart, laney_u_chart, short_run_chart, lenth_screening, holt_forecast,
       neural_fit, naive_bayes_fit, apriori_rules, nonlinear_embedding,
       rare_event_chart, choice_logit_fit, maxdiff_fit, mfa_fit,
       ts_acf_pacf, fit_curve_models, fit_nonlinear_models, model_comparison_metrics,
       bootstrap_forest_fit, boosted_tree_fit, knn_fit, svm_fit, make_validation_column!,
       bayesian_optimization_step,
       BOFactorSpec, BOResponseSpec, BOLinearConstraint, HeterogeneousGPModel,
       BOCandidateScores, BOAnalysisResult,
       random_linearly_constrained_uniform, fit_bo_gp, bo_gp_predict, bo_gp_predict_batch!,
       generate_bo_candidate_set, score_bo_candidates, bo_select_next_candidate,
       bo_autoselect_batch, bayesian_optimization_analyze,
       bo_profile_evaluate, bo_startup_script, bo_export_batch!,
       AugmentedGPState, bo_augmented_state, bo_augmented_predict, bo_point_acquisitions,
       bo_rescore_candidates_augmented!, bo_customizer_profile_evaluate,
       bo_save_gp_formulas!, bo_export_candidates,
       functional_pca_fit, sem_fit, reliability_block_diagram, repairable_systems_sim, uplift_fit,
       marker_statistics, marker_simulation, marker_relatedness, marker_admixture,
       marker_imputation, life_sciences_normalize, distance_matrix_compute

end # module
