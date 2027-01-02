//! Options and persisted state for the Custom Design editor.
use super::*;

pub(super) struct LinearConstraint {
    coefficients: Vec<String>,
    relation: String,
    bound: String,
}
impl LinearConstraint {
    pub(super) fn value(&self) -> Value {
        native!({"coefficients":self.coefficients,"relation":self.relation,"bound":self.bound})
    }
}
fn text_value(value: &Value, default: &str) -> String {
    if value.is_null() {
        default.into()
    } else {
        value.to_string()
    }
}
fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .into_iter()
        .flatten()
        .map(|v| text_value(v, ""))
        .collect()
}

impl CustomDesign {
    pub(super) fn receive_evaluation(&mut self, data: &Value) {
        self.expected_responses = strings(&data["expected_responses"]);
        let count = data["terms"].as_array().map_or(0, Vec::len);
        if data["coefficients"].is_array() {
            self.coefficients = strings(&data["coefficients"]);
        } else {
            self.coefficients.resize(count, self.coefficient.clone());
        }
        if data["profile_values"].is_array() {
            self.profile_values = strings(&data["profile_values"]);
        } else if self.profile_values.len() != self.factors.len() {
            self.profile_values = self
                .factors
                .iter()
                .map(|f| match f.kind.as_str() {
                    "continuous" | "mixture" => ((f.low.parse::<f64>().unwrap_or(-1.0)
                        + f.high.parse::<f64>().unwrap_or(1.0))
                        / 2.0)
                        .to_string(),
                    "blocking" => "1".into(),
                    "constant" => f.low.clone(),
                    "uncontrolled" => String::new(),
                    _ => f.levels.first().cloned().unwrap_or_default(),
                })
                .collect();
        }
        if self.simulation_coefficients.len() != count {
            self.simulation_coefficients = self.coefficients.clone();
        }
    }

    /// Restore only after the bridge has validated the stored definition. Parse
    /// into a fresh editor so malformed state never partly replaces user edits.
    pub fn restore(&mut self, data: &Value) -> bool {
        let definition = &data["definition"];
        let Some(factors) = definition["factors"].as_array() else {
            return false;
        };
        let empty = vec![];
        let responses = definition["responses"].as_array().unwrap_or(&empty);
        if factors.is_empty() || factors.len() > 30 || responses.len() > 50 {
            return false;
        }
        let mut restored = Self::default();
        restored.factors.clear();
        restored.responses.clear();
        for f in factors {
            let Some(name) = f["name"].as_str() else {
                return false;
            };
            let Some(kind) = f["kind"].as_str() else {
                return false;
            };
            if !matches!(
                kind,
                "continuous"
                    | "categorical"
                    | "discrete_numeric"
                    | "blocking"
                    | "mixture"
                    | "constant"
                    | "uncontrolled"
            ) {
                return false;
            }
            let default_low = match kind {
                "mixture" => "0",
                "blocking" => "4",
                "constant" => "0",
                _ => "-1",
            };
            let low = if kind == "blocking" && !f["block_size"].is_null() {
                text_value(&f["block_size"], default_low)
            } else {
                text_value(&f["low"], default_low)
            };
            restored.factors.push(Factor {
                name: name.into(),
                kind: kind.into(),
                low,
                high: text_value(&f["high"], if kind == "blocking" || kind == "constant" { "" } else { "1" }),
                levels: strings(&f["levels"]),
                units: text_value(&f["units"], ""),
            });
        }
        for r in responses {
            let Some(name) = r["name"].as_str() else {
                return false;
            };
            let mut response = Response::new(name.into(), r["goal"].as_str().unwrap_or("maximize"));
            response.lower = text_value(&r["lower"], "");
            response.middle = text_value(&r["middle"], "");
            response.upper = text_value(&r["upper"], "");
            response.desirability = ["low_d", "mid_d", "high_d"].map(|key| text_value(&r[key], ""));
            response.importance = text_value(&r["importance"], "");
            response.detection_lower = text_value(&r["detection_lower"], "");
            response.detection_upper = text_value(&r["detection_upper"], "");
            response.units = text_value(&r["units"], "");
            restored.responses.push(response);
        }
        let k = restored.factors.len();
        for (key, target) in [
            ("terms", &mut restored.terms),
            ("alias_terms", &mut restored.aliases),
        ] {
            for term in definition[key].as_array().into_iter().flatten() {
                if let Some(pair) = term["scheffe"].as_array() {
                    if pair.len() != 2 || key != "terms" {
                        return false;
                    }
                    let mut powers = vec![0; k];
                    for value in pair {
                        let Some(index) = value.as_u64().filter(|index| (1..=k as u64).contains(index)) else {
                            return false;
                        };
                        powers[index as usize - 1] = SCHEFFE;
                    }
                    if !valid_term(&restored.factors, &powers) {
                        return false;
                    }
                    target.push(powers);
                    continue;
                }
                let Some(powers) = term.as_array() else {
                    return false;
                };
                if powers.len() != k {
                    return false;
                }
                let Some(powers) = powers
                    .iter()
                    .map(|p| p.as_u64().filter(|p| *p <= 4).map(|p| p as u8))
                    .collect::<Option<Vec<_>>>()
                else {
                    return false;
                };
                target.push(powers);
            }
        }
        if restored.terms.is_empty() {
            restored.terms = restored.main_terms();
        }
        restored.manual_aliases = definition["alias_terms"].is_array();
        restored.refresh_aliases();
        let raw_est = strings(&definition["term_estimability"]);
        restored.term_estimability = if raw_est.len() == restored.terms.len() {
            raw_est
        } else {
            vec!["necessary".into(); restored.terms.len()]
        };
        restored.runs = definition["runs"].as_u64().unwrap_or(4) as usize;
        restored.run_choice = text_value(&definition["run_choice"], "user");
        restored.criterion = text_value(&definition["criterion"], "d");
        restored.starts = definition["starts"].as_u64().unwrap_or(10) as usize;
        restored.seed = definition["seed"].as_u64().unwrap_or(12345);
        restored.center_points = definition["center_points"].as_u64().unwrap_or(0) as usize;
        restored.replicates = definition["replicates"].as_u64().unwrap_or(0) as usize;
        restored.random_blocks = definition["random_block_size"].as_u64().unwrap_or(0) > 1;
        restored.block_size = definition["random_block_size"].as_u64().unwrap_or(2).max(2) as usize;
        restored.disallowed_script = text_value(&definition["disallowed_script"], "");
        restored.script_enabled = !restored.disallowed_script.is_empty();
        restored.coefficient = text_value(&definition["coefficient"], "1");
        restored.coefficients = strings(&definition["coefficients"]);
        restored.profile_values = strings(&definition["profile_values"]);
        restored.rmse = text_value(&definition["rmse"], "1");
        restored.alpha = text_value(&definition["alpha"], "0.05");
        for c in definition["linear_constraints"]
            .as_array()
            .into_iter()
            .flatten()
        {
            let coefficients = strings(&c["coefficients"]);
            if coefficients.len() != k {
                return false;
            }
            restored.linear_constraints.push(LinearConstraint {
                coefficients,
                relation: text_value(&c["relation"], "le"),
                bound: text_value(&c["bound"], "0"),
            });
        }
        for c in definition["disallowed_combinations"]
            .as_array()
            .into_iter()
            .flatten()
        {
            let levels = strings(&c["levels"]);
            if levels.len() != k {
                return false;
            }
            restored.disallowed.push(levels);
        }
        restored.linear_enabled = !restored.linear_constraints.is_empty();
        restored.disallowed_enabled = !restored.disallowed.is_empty();
        let output = &data["output"];
        restored.order = text_value(&output["run_order"], "randomize");
        if !matches!(
            restored.order.as_str(),
            "randomize" | "sort_left_to_right" | "sort_right_to_left" | "keep_the_same"
        ) {
            return false;
        }
        restored.save_x = output["save_x"].as_bool().unwrap_or(false);
        restored.include_order = output["include_order"].as_bool().unwrap_or(false);
        restored.subsamples = output["samples_per_run"].as_u64().unwrap_or(1) as usize;
        restored.reference_runs = output["reference_runs"].as_u64().unwrap_or(0) as usize;
        restored.simulate_responses = output["simulate_responses"].as_bool().unwrap_or(false);
        restored.simulation_coefficients = strings(&output["simulation_coefficients"]);
        restored.simulation_rmse = text_value(&output["simulation_rmse"], "1");
        restored.simulation_seed = output["simulation_seed"].as_u64().unwrap_or(12345);
        restored.simulation_distribution =
            output["simulation_distribution"].as_str().unwrap_or("normal").to_owned();
        restored.simulation_trials = output["simulation_trials"].as_u64().unwrap_or(1) as u32;
        restored.minimum_runs =
            data["specification"]["minimum_runs"].as_u64().unwrap_or(1) as usize;
        restored.recommended_runs = data["specification"]["recommended_runs"]
            .as_u64()
            .unwrap_or(4) as usize;
        restored.stage = 1;
        *self = restored;
        true
    }

    pub(super) fn run_options_ui(&mut self, ui: &mut Ui) {
        ui.horizontal(|ui| {
            ui.checkbox(&mut self.random_blocks, t("Group runs into random blocks of size:", "将试验分组为随机区组，大小为："));
            ui.add_enabled(self.random_blocks, egui::DragValue::new(&mut self.block_size).range(2..=2000));
        });
        ui.add_space(10.0);
        egui::Grid::new("additional_runs").show(ui, |ui| {
            ui.label(t("Number of Center Points:", "中心点数："));
            let continuous = self.factors.iter().all(|f| f.kind == "continuous");
            ui.add_enabled(
                continuous,
                egui::DragValue::new(&mut self.center_points).range(0..=1000),
            )
            .on_disabled_hover_text(t(
                "Center points require continuous factors.",
                "中心点要求所有因子均为连续因子。",
            ));
            ui.end_row();
            ui.label(t("Number of Replicate Runs:", "重复试验次数："));
            ui.add(egui::DragValue::new(&mut self.replicates).range(0..=99));
            ui.end_row();
        });
        ui.add_space(12.0);
        ui.strong(t("Number of Runs:", "试验次数："));
        egui::Grid::new("number_of_runs").show(ui, |ui| {
            if ui
                .radio_value(
                    &mut self.run_choice,
                    "minimum".into(),
                    t("Minimum", "最小值"),
                )
                .clicked()
            {
                self.runs = self.minimum_runs;
            }
            ui.label(self.minimum_runs.to_string());
            ui.end_row();
            if ui
                .radio_value(
                    &mut self.run_choice,
                    "recommended".into(),
                    t("Default", "默认值"),
                )
                .clicked()
            {
                self.runs = self.recommended_runs;
            }
            ui.label(self.recommended_runs.to_string());
            ui.end_row();
            ui.radio_value(
                &mut self.run_choice,
                "user".into(),
                t("User Specified", "用户指定"),
            );
            if ui.add(egui::DragValue::new(&mut self.runs).range(self.minimum_runs..=2000)).changed() {
                self.run_choice = "user".into();
            }
            ui.end_row();
        });
        let total = (self.runs + self.center_points) * (self.replicates + 1);
        if total != self.runs {
            ui.small(format!("{}: {total} = ({} + {}) × ({} + 1)",
                t("Total Runs", "总试验次数"), self.runs, self.center_points, self.replicates));
        }
        if total > 2000 {
            ui.colored_label(
                Color32::DARK_RED,
                t(
                    "Total runs must not exceed 2000.",
                    "总试验次数不能超过 2000。",
                ),
            );
        }
    }

    pub(super) fn constraints_ui(&mut self, ui: &mut Ui) {
        for (label, linear, filter, script) in [
            (t("None", "无"), false, false, false),
            (t("Specify Linear Constraints", "指定线性约束"), true, false, false),
            (t("Use Disallowed Combinations Filter", "使用不被允许的组合过滤器"), false, true, false),
            (t("Use Disallowed Combinations Script", "使用不被允许的组合脚本"), false, false, true),
        ] {
            let active = if linear { self.linear_enabled } else if filter { self.disallowed_enabled }
                else if script { self.script_enabled } else { !self.linear_enabled && !self.disallowed_enabled && !self.script_enabled };
            if ui.radio(active, label).clicked() {
                self.linear_enabled = linear;
                self.disallowed_enabled = filter;
                self.script_enabled = script;
            }
        }
        if self.script_enabled {
            ui.small(t("Exclude rows where this formula is true, e.g. (:X1 > 0) & (:X2 == \"L1\").", "排除满足公式的试验，例如 (:X1 > 0) & (:X2 == \"L1\")。"));
            ui.add(egui::TextEdit::multiline(&mut self.disallowed_script).desired_rows(3).code_editor());
        }
        if self.linear_enabled {
            ui.small(t(
                "Coefficients use the factors' original units. All inequalities must hold.",
                "系数使用因子的原始单位；所有不等式必须同时成立。",
            ));
            let mut remove = None;
            egui::Grid::new("linear_constraints")
                .striped(true)
                .show(ui, |ui| {
                    for f in &self.factors {
                        ui.label(&f.name);
                    }
                    ui.label(t("Relation", "关系"));
                    ui.label(t("Bound", "界限"));
                    ui.label("");
                    ui.end_row();
                    for (i, c) in self.linear_constraints.iter_mut().enumerate() {
                        for (j, v) in c.coefficients.iter_mut().enumerate() {
                            let numeric = matches!(
                                self.factors[j].kind.as_str(),
                                "continuous" | "mixture" | "discrete_numeric"
                            );
                            ui.add_enabled_ui(numeric, |ui| field(ui, v, 68.0));
                        }
                        egui::ComboBox::from_id_salt(("constraint_relation", i))
                            .width(50.0)
                            .selected_text(if c.relation == "le" { "≤" } else { "≥" })
                            .show_ui(ui, |ui| {
                                ui.selectable_value(&mut c.relation, "le".into(), "≤");
                                ui.selectable_value(&mut c.relation, "ge".into(), "≥");
                            });
                        field(ui, &mut c.bound, 75.0);
                        if ui.button(t("Remove", "删除")).clicked() {
                            remove = Some(i);
                        }
                        ui.end_row();
                    }
                });
            if let Some(i) = remove {
                self.linear_constraints.remove(i);
            }
            if ui.button(t("Add Constraint", "添加约束")).clicked() {
                self.linear_constraints.push(LinearConstraint {
                    coefficients: self
                        .factors
                        .iter()
                        .map(|f| {
                            if matches!(
                                f.kind.as_str(),
                                "continuous" | "mixture" | "discrete_numeric"
                            ) {
                                "1"
                            } else {
                                "0"
                            }
                            .into()
                        })
                        .collect(),
                    relation: "le".into(),
                    bound: "0".into(),
                });
            }
        }
        if self.disallowed_enabled {
            ui.small(t("Each row excludes a matching combination. Leave a factor blank to match any value.","每行排除一个匹配组合；因子留空表示任意值。"));
            let mut remove = None;
            egui::Grid::new("disallowed_combinations")
                .striped(true)
                .show(ui, |ui| {
                    for f in &self.factors {
                        ui.label(&f.name);
                    }
                    ui.label("");
                    ui.end_row();
                    for (i, row) in self.disallowed.iter_mut().enumerate() {
                        for (j, v) in row.iter_mut().enumerate() {
                            if matches!(self.factors[j].kind.as_str(), "continuous" | "mixture") {
                                field(ui, v, 90.0);
                            } else if matches!(
                                self.factors[j].kind.as_str(),
                                "blocking" | "constant" | "uncontrolled"
                            ) {
                                ui.weak(t("Any", "任意"));
                            } else {
                                egui::ComboBox::from_id_salt(("excluded_level", i, j))
                                    .width(85.0)
                                    .selected_text(if v.is_empty() {
                                        t("Any", "任意")
                                    } else {
                                        v.as_str()
                                    })
                                    .show_ui(ui, |ui| {
                                        ui.selectable_value(v, String::new(), t("Any", "任意"));
                                        for level in &self.factors[j].levels {
                                            ui.selectable_value(v, level.clone(), level);
                                        }
                                    });
                            }
                        }
                        if ui.button(t("Remove", "删除")).clicked() {
                            remove = Some(i);
                        }
                        ui.end_row();
                    }
                });
            if let Some(i) = remove {
                self.disallowed.remove(i);
            }
            if ui
                .button(t("Add Disallowed Combination", "添加禁止组合"))
                .clicked()
            {
                self.disallowed.push(
                    self.factors
                        .iter()
                        .map(|f| match f.kind.as_str() {
                            "continuous" | "mixture" => f.low.clone(),
                            "blocking" | "constant" | "uncontrolled" => String::new(),
                            _ => f.levels.first().cloned().unwrap_or_default(),
                        })
                        .collect(),
                );
            }
        }
    }

    pub(super) fn factors_added(&mut self, old_count: usize) {
        let k = self.factors.len();
        let has_mixture = self.factors.iter().any(|f| f.kind == "mixture");
        if !self.terms.is_empty() {
            if self.term_estimability.len() != self.terms.len() {
                self.term_estimability.resize(self.terms.len(), "necessary".into());
            }
            if has_mixture {
                // Remove intercept if adding a mixture factor creates a Scheffe mixture model
                let keep: Vec<bool> = self.terms.iter().map(|t| t.iter().any(|&p| p > 0)).collect();
                let mut i = 0;
                self.terms.retain(|_| { let ok = keep[i]; i += 1; ok });
                let mut j = 0;
                self.term_estimability.retain(|_| { let ok = keep[j]; j += 1; ok });
            }
            for term in &mut self.terms {
                term.resize(k, 0);
            }
            for i in old_count..k {
                if self.factors[i].is_passive() {
                    continue;
                }
                let mut term = vec![0; k];
                term[i] = 1;
                self.terms.push(term);
                self.term_estimability.push("necessary".into());
            }
        }
        for term in &mut self.aliases {
            term.resize(k, 0);
        }
        for c in &mut self.linear_constraints {
            c.coefficients.resize(k, "0".into());
        }
        for row in &mut self.disallowed {
            row.resize(k, String::new());
        }
        self.coefficients.clear();
        self.profile_values.clear();
        self.simulation_coefficients.clear();
        if self.factors.iter().any(|f| f.kind != "continuous") {
            self.center_points = 0;
        }
    }
    pub(super) fn remove_selected_factors(&mut self) {
        let selection = &self.factor_selection;
        if self.term_estimability.len() != self.terms.len() {
            self.term_estimability.resize(self.terms.len(), "necessary".into());
        }
        let keep_terms: Vec<bool> = self
            .terms
            .iter()
            .map(|term| {
                !selection
                    .iter()
                    .any(|i| term.get(*i).is_some_and(|p| *p > 0))
            })
            .collect();
        let mut ti = 0;
        self.terms.retain(|_| { let ok = keep_terms[ti]; ti += 1; ok });
        let mut ei = 0;
        self.term_estimability.retain(|_| { let ok = keep_terms[ei]; ei += 1; ok });
        for term in self.terms.iter_mut() {
            let mut i = 0;
            term.retain(|_| {
                let keep = !selection.contains(&i);
                i += 1;
                keep
            });
        }
        // Terms containing a removed factor are removed, never silently
        // converted into a different effect.
        self.aliases.retain(|term| {
            !selection
                .iter()
                .any(|i| term.get(*i).is_some_and(|p| *p > 0))
        });
        for term in self.aliases.iter_mut() {
            let mut i = 0;
            term.retain(|_| {
                let keep = !selection.contains(&i);
                i += 1;
                keep
            });
        }
        let mut i = 0;
        self.factors.retain(|_| {
            let keep = !selection.contains(&i);
            i += 1;
            keep
        });
        // A constraint references the previous factor space. Clear it rather
        // than silently changing its mathematical meaning after deletion.
        self.linear_constraints.clear();
        self.disallowed.clear();
        self.linear_enabled = false;
        self.disallowed_enabled = false;
        self.script_enabled = false;
        self.disallowed_script.clear();
        self.factor_selection.clear();
        self.term_selection.clear();
        self.alias_selection.clear();
        self.coefficients.clear();
        self.profile_values.clear();
        self.simulation_coefficients.clear();
    }
}

pub(super) fn power_ui(ui: &mut Ui, data: &Value, coefficients: &mut [String]) {
    egui::Grid::new("custom_power_coefficients")
        .striped(true)
        .show(ui, |ui| {
            for label in [
                t("Term", "项"),
                t("Anticipated Coefficient", "预期系数"),
                t("Power", "功效"),
            ] {
                ui.strong(label);
            }
            ui.end_row();
            for (i, name) in data["terms"].as_array().into_iter().flatten().enumerate() {
                ui.label(name.to_string());
                if let Some(value) = coefficients.get_mut(i) {
                    field(ui, value, 100.0);
                } else {
                    ui.label("—");
                }
                ui.label(number(&data["power"][i]));
                ui.end_row();
            }
        });
}
pub(super) fn profile_controls(ui: &mut Ui, factors: &[Factor], values: &mut [String]) -> bool {
    ui.small(t(
        "Set the other factors at these values for each profile.",
        "每条曲线将其他因子固定在下列值。",
    ));
    for (i, f) in factors.iter().enumerate() {
        let Some(value) = values.get_mut(i) else {
            continue;
        };
        if f.is_passive() {
            continue;
        }
        ui.horizontal(|ui| {
            ui.label(&f.name);
            if matches!(f.kind.as_str(), "continuous" | "mixture" | "blocking") {
                field(ui, value, 90.0);
            } else {
                egui::ComboBox::from_id_salt(("profile_level", i))
                    .selected_text(value.as_str())
                    .show_ui(ui, |ui| {
                        for level in &f.levels {
                            ui.selectable_value(value, level.clone(), level);
                        }
                    });
            }
        });
    }
    ui.button(t("Update Profiles", "更新刻画")).clicked()
}
pub(super) fn expected_responses_ui(ui: &mut Ui, data: &Value, values: &mut [String]) {
    ui.small(t(
        "Apply fits the anticipated responses to the current model and updates its coefficients.",
        "应用后按当前模型拟合预期响应，并更新系数。",
    ));
    egui::ScrollArea::both()
        .id_salt("anticipated_response_rows")
        .max_height(240.0)
        .show(ui, |ui| {
            egui::Grid::new("anticipated_response_values")
                .striped(true)
                .show(ui, |ui| {
                    ui.strong(t("Run", "试验"));
                    for name in data["columns"].as_array().into_iter().flatten() {
                        ui.strong(name.to_string());
                    }
                    ui.strong(t("Anticipated Response", "预期响应"));
                    ui.end_row();
                    for (i, row) in data["rows"].as_array().into_iter().flatten().enumerate() {
                        ui.label((i + 1).to_string());
                        for value in row.as_array().into_iter().flatten() {
                            ui.label(value.to_string());
                        }
                        if let Some(value) = values.get_mut(i) {
                            field(ui, value, 100.0);
                        }
                        ui.end_row();
                    }
                });
        });
}
pub(super) fn simulation_ui(
    ui: &mut Ui,
    data: &Value,
    coefficients: &mut [String],
    rmse: &mut String,
    seed: &mut u64,
    distribution: &mut String,
    trials: &mut u32,
) {
    ui.small(t("Responses use the coded model. These settings apply to every response.","按编码模型生成响应；以下设置应用于每个响应。"));
    // One row per distribution, each with the parameter it needs.
    egui::Grid::new("custom_simulation_distribution").show(ui, |ui| {
        ui.strong(t("Distribution", "分布"));
        ui.end_row();
        ui.radio_value(distribution, "normal".to_owned(), t("Normal", "正态"));
        if distribution == "normal" {
            ui.label(t("Error Std.", "标准误差"));
            field(ui, rmse, 70.0);
        }
        ui.end_row();
        ui.radio_value(distribution, "binomial".to_owned(), t("Binomial", "二项"));
        if distribution == "binomial" {
            ui.label("N");
            ui.add(egui::DragValue::new(trials).range(1..=1_000_000));
        }
        ui.end_row();
        ui.radio_value(distribution, "poisson".to_owned(), "Poisson");
        ui.end_row();
    });
    ui.horizontal(|ui| {
        ui.label(t("Simulation Seed", "模拟随机种子"));
        ui.add(egui::DragValue::new(seed).range(0..=i32::MAX as u64));
    });
    egui::Grid::new("custom_simulation_coefficients")
        .striped(true)
        .show(ui, |ui| {
            ui.strong(t("Term", "项"));
            ui.strong(t("Coefficient", "系数"));
            ui.end_row();
            for (i, name) in data["terms"].as_array().into_iter().flatten().enumerate() {
                ui.label(name.to_string());
                if let Some(value) = coefficients.get_mut(i) {
                    field(ui, value, 90.0);
                }
                ui.end_row();
            }
        });
}
pub(super) fn alias_matrix_ui(ui: &mut Ui, data: &Value) {
    egui::ScrollArea::horizontal()
        .id_salt("alias_matrix_scroll")
        .show(ui, |ui| {
            egui::Grid::new("alias_matrix_values")
                .striped(true)
                .show(ui, |ui| {
                    ui.label(t("Model Term", "模型项"));
                    for name in data["alias_names"].as_array().into_iter().flatten() {
                        ui.strong(name.to_string());
                    }
                    ui.end_row();
                    for (i, name) in data["terms"].as_array().into_iter().flatten().enumerate() {
                        ui.label(name.to_string());
                        for v in data["alias_matrix"][i].as_array().into_iter().flatten() {
                            ui.label(number(v));
                        }
                        ui.end_row();
                    }
                });
        });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mixture_process_terms_follow_factor_roles_not_names_or_positions() {
        assert_eq!(mixture_process_terms(&[false, true, false, true]), vec![
            vec![1], vec![3], vec![1, 0], vec![1, 2], vec![3, 0], vec![3, 2], vec![0, 2],
        ]);
        let data = native!({"definition":{"factors":[{"name":"Heat","kind":"continuous"}],"runs":4,
            "responses":[{"name":"Strength","goal":"match_target","lower":1,"middle":2,"upper":4,"mid_d":1}]},
            "output":{"samples_per_run":3,"reference_runs":2},"specification":{"minimum_runs":2,"recommended_runs":4}});
        let mut design = CustomDesign::default();
        assert!(design.restore(&data));
        assert_eq!((design.subsamples, design.reference_runs), (3, 2));
        let request = design.request("custom_design_preview");
        assert_eq!(request["responses"][0]["middle"], "2");
        assert_eq!(request["responses"][0]["mid_d"], "1");
    }

    #[test]
    fn changing_factors_keeps_meaning_of_terms_and_invalidates_old_constraints() {
        let mut design = CustomDesign::default();
        design.factor_count = 2;
        design.add_factors("continuous", 0);
        design.terms = vec![vec![0, 0], vec![1, 0], vec![0, 1], vec![1, 1], vec![2, 0]];
        design.aliases = vec![vec![0, 2]];
        design.factor_count = 1;
        design.add_factors("categorical", 2);
        assert!(design.terms.contains(&vec![2, 0, 0]));
        assert!(design.terms.contains(&vec![0, 0, 1]));
        design.linear_enabled = true;
        design.linear_constraints.push(LinearConstraint {
            coefficients: vec!["1".into(), "1".into(), "0".into()],
            relation: "le".into(),
            bound: "0".into(),
        });
        design.factor_selection.insert(0);
        design.remove_selected_factors();
        assert_eq!(design.terms, vec![vec![0, 0], vec![1, 0], vec![0, 1]]);
        assert_eq!(design.aliases, vec![vec![2, 0]]);
        assert!(!design.linear_enabled);
        assert!(design.linear_constraints.is_empty());
    }

    #[test]
    fn model_cross_never_creates_invalid_categorical_powers_or_duplicate_terms() {
        let mut design = CustomDesign::default();
        design.add_factors("continuous", 0);
        design.add_factors("categorical", 2);
        let terms = vec![vec![1, 0], vec![0, 1], vec![1, 1], vec![4, 0]];
        assert_eq!(
            cross_term(&design.factors, &terms, &HashSet::from([0, 1])),
            None
        );
        assert_eq!(
            cross_term(&design.factors, &terms, &HashSet::from([1, 2])),
            None
        );
        assert_eq!(
            cross_term(&design.factors, &terms, &HashSet::from([0, 3])),
            None
        );
        assert_eq!(
            cross_term(&design.factors, &terms, &HashSet::from([0, 2])),
            Some(vec![2, 1])
        );
    }

    #[test]
    fn restore_preserves_extended_settings_and_accepts_legacy_no_responses() {
        let data = native!({"definition":{"factors":[{"name":"T","kind":"continuous","low":10,"high":20}],"runs":6,"run_choice":"user","center_points":2,"replicates":1,"coefficients":[2,3],"linear_constraints":[{"coefficients":[1],"relation":"ge","bound":12}],"disallowed_combinations":[{"levels":[20]}]},"output":{"simulate_responses":true,"simulation_coefficients":[5,2],"simulation_rmse":0,"simulation_seed":91,"run_order":"sort_left_to_right"},"specification":{"minimum_runs":2,"recommended_runs":4}});
        let mut design = CustomDesign::default();
        assert!(design.restore(&data));
        assert_eq!(design.stage, 1);
        assert!(design.preview.is_none());
        let request = design.request("custom_design_preview");
        assert_eq!(request["runs"], 6);
        assert_eq!(request["center_points"], 2);
        assert_eq!(request["replicates"], 1);
        assert_eq!(request["coefficients"], native!(["2", "3"]));
        assert_eq!(request["responses"], native!([]));
        assert_eq!(request["linear_constraints"][0]["bound"], "12");
        assert_eq!(design.simulation_coefficients, vec!["5", "2"]);
        let before = design.request("custom_design_preview");
        let mut broken = data.clone();
        broken["definition"]["terms"] = native!([[0, 1]]);
        assert!(!design.restore(&broken));
        assert_eq!(design.request("custom_design_preview"), before);
    }
}
