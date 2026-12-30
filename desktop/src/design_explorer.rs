use super::*;

const CRITERIA: [&str; 4] = ["d", "i", "a", "alias"];
const MAX_DESIGNS: usize = 32;

fn criterion_label(key: &str) -> &'static str {
    match key {
        "i" => t("I-Optimality", "I 最优性"),
        "a" => t("A-Optimality", "A 最优性"),
        "alias" => t("Alias Optimality", "别名最优性"),
        _ => t("D-Optimality", "D 最优性"),
    }
}

pub(super) fn criterion_ui(ui: &mut Ui, criterion: &mut String) {
    egui::ComboBox::from_id_salt("criterion")
        .width(144.0)
        .selected_text(criterion_label(criterion))
        .show_ui(ui, |ui| {
            for key in CRITERIA {
                ui.selectable_value(criterion, key.into(), criterion_label(key));
            }
        });
}

fn labels() -> [&'static str; 3] {
    [t("Runs", "试验次数"), t("Center Points", "中心点数"), t("Replicates", "重复次数")]
}

fn choice(criterion: &str, settings: [usize; 3], starts: usize) -> Value {
    native!({"criterion":criterion, "runs":settings[0], "center_points":settings[1],
        "replicates":settings[2], "starts":starts})
}

struct Range {
    locked: bool,
    low: usize,
    high: usize,
}

impl Range {
    fn new(value: usize) -> Self {
        Self { locked: true, low: value, high: value }
    }

    fn values(&self) -> std::ops::RangeInclusive<usize> {
        self.low..=if self.locked { self.low } else { self.high.max(self.low) }
    }

    fn show(&mut self, ui: &mut Ui, minimum: usize, maximum: usize) {
        ui.horizontal(|ui| {
            ui.checkbox(&mut self.locked, t("Locked", "锁定"));
            ui.add(egui::DragValue::new(&mut self.low).range(minimum..=maximum));
            if !self.locked {
                ui.label("–");
                self.high = self.high.max(self.low);
                ui.add(egui::DragValue::new(&mut self.high).range(self.low..=maximum));
            }
        });
    }
}

pub(super) struct DesignExplorer {
    source: Value,
    criterion: String,
    single: [usize; 3],
    starts: usize,
    criteria: [bool; 4],
    ranges: [Range; 3],
    batch_starts: usize,
    results: Vec<Value>,
}

impl DesignExplorer {
    pub(super) fn new(design: &CustomDesign) -> Self {
        let single = [design.runs, design.center_points, design.replicates];
        Self {
            source: design.request("custom_design_explore"),
            criterion: design.criterion.clone(),
            single,
            starts: 5,
            criteria: CRITERIA.map(|key| key == design.criterion),
            ranges: single.map(Range::new),
            batch_starts: 5,
            results: Vec::new(),
        }
    }

    pub(super) fn receive(&mut self, data: Value) {
        if let Some(results) = data["results"].as_array() {
            self.results.extend(results.iter().cloned());
        }
    }

    fn count(&self) -> usize {
        self.ranges.iter().fold(self.criteria.iter().filter(|&&checked| checked).count(),
            |count, range| count.saturating_mul(range.values().count()))
    }

    fn combinations(&self) -> Vec<Value> {
        let mut choices = Vec::new();
        if !(1..=MAX_DESIGNS).contains(&self.count()) {
            return choices;
        }
        for (key, checked) in CRITERIA.into_iter().zip(self.criteria) {
            if !checked { continue; }
            for runs in self.ranges[0].values() {
                for centers in self.ranges[1].values() {
                    for replicates in self.ranges[2].values() {
                        choices.push(choice(key, [runs, centers, replicates], self.batch_starts));
                    }
                }
            }
        }
        choices
    }

    fn options(&mut self, ui: &mut Ui, design: &CustomDesign) -> Option<Value> {
        let minimum = [design.minimum_runs.max(1), 0, 0];
        let maximum = [2000, 1000, 99];
        let continuous = design.factors.iter().all(|factor| factor.kind == "continuous");
        let mut choices = Vec::new();
        ui.label(t("Select options for a single design, or all combinations of specified options.",
            "为单个设计选择选项，或生成指定选项的所有组合。"));
        ui.horizontal_top(|ui| {
            ui.vertical(|ui| {
                ui.set_width(302.0);
                ui.label(t("Single Design", "单个设计"));
                ui.group(|ui| {
                    egui::Grid::new("single_options").spacing([10.0, 4.0]).show(ui, |ui| {
                        ui.label(t("Criterion", "准则"));
                        criterion_ui(ui, &mut self.criterion);
                        ui.end_row();
                        for (index, label) in labels().into_iter().enumerate() {
                            ui.label(label);
                            ui.add_enabled(index != 1 || continuous, egui::DragValue::new(&mut self.single[index])
                                .range(minimum[index]..=maximum[index]));
                            ui.end_row();
                        }
                        ui.label(t("Random Starts", "随机起始次数"));
                        ui.add(egui::DragValue::new(&mut self.starts).range(1..=50));
                        ui.end_row();
                    });
                    if ui.button(t("Make Design", "生成设计")).clicked() {
                        choices.push(choice(&self.criterion, self.single, self.starts));
                    }
                });
            });
            ui.vertical(|ui| {
                ui.set_width(415.0);
                ui.label(t("All Combinations", "所有组合"));
                ui.group(|ui| {
                    egui::Grid::new("batch_options").spacing([10.0, 4.0]).show(ui, |ui| {
                        ui.label(t("Criteria", "准则"));
                        egui::Grid::new("batch_criteria").spacing([8.0, 1.0]).show(ui, |ui| {
                            for index in [0, 2, 1, 3] {
                                ui.checkbox(&mut self.criteria[index], criterion_label(CRITERIA[index]));
                                if index >= 2 { ui.end_row(); }
                            }
                        });
                        ui.end_row();
                        for (index, label) in labels().into_iter().enumerate() {
                            ui.label(label);
                            ui.add_enabled_ui(index != 1 || continuous, |ui| {
                                self.ranges[index].show(ui, minimum[index], maximum[index]);
                            });
                            ui.end_row();
                        }
                        ui.label(t("Random Starts", "随机起始次数"));
                        ui.add(egui::DragValue::new(&mut self.batch_starts).range(1..=50));
                        ui.end_row();
                    });
                    let count = self.count();
                    let valid = (1..=MAX_DESIGNS).contains(&count);
                    if ui.add_enabled(valid, egui::Button::new(t("Generate All Designs", "生成所有设计"))).clicked() {
                        choices = self.combinations();
                    }
                    if !valid {
                        ui.colored_label(Color32::DARK_RED, t("Select 1–32 designs per batch.", "每批请选择 1–32 个设计。"));
                    }
                });
            });
        });
        if choices.is_empty() { return None; }
        let mut request = self.source.clone();
        request["choices"] = native!(choices);
        Some(request)
    }

    fn results_ui(&mut self, ui: &mut Ui) -> Option<Value> {
        let mut selected = None;
        let mut remove = None;
        box_frame().show(ui, |ui| {
            egui::ScrollArea::both().id_salt("explorer_results").max_height(260.0).show(ui, |ui| {
                egui::Grid::new("design_comparison").striped(true).show(ui, |ui| {
                    for title in [t("Design", "设计"), t("Criterion", "准则"), t("Runs", "试验次数"),
                        t("Center Points", "中心点数"), t("Replicates", "重复次数"), t("Random Starts", "随机起始次数"),
                        t("D Efficiency", "D 效率"), t("A Efficiency", "A 效率"), t("G Efficiency", "G 效率"),
                        t("Average Variance", "平均方差"), t("Alias Norm", "别名矩阵范数")] {
                        ui.strong(title);
                    }
                    ui.end_row();
                    for (index, result) in self.results.iter().enumerate() {
                        let config = &result["choice"];
                        ui.label((index + 1).to_string());
                        ui.label(criterion_label(config["criterion"].as_str().unwrap_or("d")));
                        for key in ["runs", "center_points", "replicates", "starts"] {
                            ui.label(config[key].to_string());
                        }
                        if let Some(error) = result["error"].as_str() {
                            ui.colored_label(Color32::DARK_RED, error);
                        } else {
                            for key in ["d_efficiency", "a_efficiency", "g_efficiency", "average_variance", "alias_norm"] {
                                ui.label(number(&result["diagnostics"][key]));
                            }
                            if ui.button(t("Use Design", "使用设计")).clicked() { selected = Some(config.clone()); }
                        }
                        if ui.button(t("Remove", "移除")).clicked() { remove = Some(index); }
                        ui.end_row();
                    }
                });
            });
        });
        if let Some(index) = remove { self.results.remove(index); }
        selected
    }
}

fn report_table(ui: &mut Ui, id: &str, height: f32, width: f32, rows: impl FnOnce(&mut Ui)) {
    box_frame().show(ui, |ui| {
        ui.set_width(width);
        egui::ScrollArea::both().id_salt(id).max_height(height).auto_shrink([false, false]).show(ui, |ui| {
            egui::Grid::new(ui.id().with(id)).min_col_width(if id == "factor_summary" { 112.0 } else { 244.0 })
                .spacing([6.0, 2.0]).show(ui, rows);
        });
    });
}

impl CustomDesign {
    pub(crate) fn explorer_open(&self) -> bool {
        self.stage == 1 && self.explorer.is_some()
    }

    pub(crate) fn close_explorer(&mut self) {
        self.explorer = None;
    }

    fn explorer_summary(&self, ui: &mut Ui) {
        section(ui, "factors", t("Factors", "因子"), true, |ui| {
            report_table(ui, "factor_summary", 114.0, 628.0, |ui| {
                for label in [t("Name", "名称"), t("Role", "角色"), t("Values", "值"), "", t("Units", "单位")] {
                    ui.label(label);
                }
                ui.end_row();
                for factor in &self.factors {
                    ui.label(&factor.name);
                    ui.label(kind_label(&factor.kind));
                    if matches!(factor.kind.as_str(), "categorical" | "discrete_numeric") {
                        ui.label(factor.levels.first().map_or("", String::as_str));
                        ui.label(factor.levels.get(1..).unwrap_or_default().join(", "));
                    } else {
                        ui.label(&factor.low);
                        ui.label(&factor.high);
                    }
                    ui.label(&factor.units);
                    ui.end_row();
                }
            });
        });
        for (id, title, terms, height) in [
            ("model", t("Model", "模型"), &self.terms, 160.0),
            ("aliases", t("Alias Terms", "别名项"), &self.aliases, 56.0),
        ] {
            section(ui, id, title, true, |ui| {
                report_table(ui, id, height, 520.0, |ui| {
                    ui.label(t("Name", "名称"));
                    if id == "model" { ui.label(t("Estimability", "可估计性")); }
                    ui.end_row();
                    for (index, term) in terms.iter().enumerate() {
                        ui.label(term_label(&self.factors, term));
                        if id == "model" {
                            ui.label(estimability_label(self.term_estimability.get(index).map_or("necessary", String::as_str)));
                        }
                        ui.end_row();
                    }
                });
            });
        }
    }

    pub(crate) fn show_explorer(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut explorer = self.explorer.take()?;
        if explorer.source != self.request("custom_design_explore") {
            explorer = DesignExplorer::new(self);
        }
        let mut action = None;
        let mut selected = None;
        ui.spacing_mut().item_spacing = egui::vec2(5.0, 2.0);
        ui.spacing_mut().interact_size.y = 19.0;
        egui::ScrollArea::both().id_salt("explorer_scroll").show(ui, |ui| {
            ui.set_min_width(760.0);
            ui.heading(t("Design Explorer", "设计探索器"));
            self.explorer_summary(ui);
            ui.add_enabled_ui(!busy, |ui| {
                section(ui, "explorer_options", t("Design Explorer Options", "设计探索器选项"), true, |ui| {
                    action = explorer.options(ui, self);
                });
                if !explorer.results.is_empty() {
                    section(ui, "explorer_comparison", t("Compare Designs", "比较设计"), true, |ui| {
                        selected = explorer.results_ui(ui);
                    });
                }
            });
        });
        self.explorer = Some(explorer);
        if let Some(config) = selected {
            self.criterion = config["criterion"].as_str()?.to_owned();
            self.runs = config["runs"].as_u64()? as usize;
            self.run_choice = "user".into();
            self.center_points = config["center_points"].as_u64()? as usize;
            self.replicates = config["replicates"].as_u64()? as usize;
            self.starts = config["starts"].as_u64()? as usize;
            self.coefficients.clear();
            self.profile_values.clear();
            action = Some(self.request("custom_design_preview"));
        }
        action
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explorer_enumerates_only_unlocked_settings_and_selected_criteria() {
        let mut design = CustomDesign::default();
        design.factor_count = 3;
        design.add_factors("continuous", 0);
        design.terms = design.main_terms();
        design.refresh_aliases();
        assert_eq!(design.aliases, vec![vec![1, 1, 0], vec![1, 0, 1], vec![0, 1, 1]]);
        let mut explorer = DesignExplorer::new(&design);
        assert_eq!(explorer.combinations(), vec![choice("d", [4, 0, 0], 5)]);
        explorer.criteria = [true, false, true, false];
        explorer.ranges[0] = Range { locked: false, low: 5, high: 6 };
        explorer.ranges[1].high = 6;
        explorer.ranges[2] = Range { locked: false, low: 0, high: 1 };
        let choices = explorer.combinations();
        assert_eq!(choices.len(), 8);
        assert_eq!(choices[7], choice("a", [6, 0, 1], 5));
        explorer.ranges[0].high = 2000;
        assert!(explorer.combinations().is_empty());
        explorer.criteria.fill(false);
        assert_eq!(explorer.count(), 0);
    }

    #[test]
    fn restore_and_explore_keep_scheffe_effects_and_constraints() {
        let definition = native!({"factors":[{"name":"A","kind":"mixture"},{"name":"B","kind":"mixture"}],
            "terms":[[1,0],[0,1],{"scheffe":[1,2]}],"disallowed_script":":A > 0.8",
            "random_block_size":3,"criterion":"a","runs":8});
        let mut design = CustomDesign::default();
        assert!(design.restore(&native!({"definition":definition,"specification":{"minimum_runs":3,"recommended_runs":6}})));
        let explorer = DesignExplorer::new(&design);
        for key in ["terms", "random_block_size", "disallowed_script", "criterion", "runs"] {
            assert_eq!(explorer.source[key], definition[key]);
        }
        assert_eq!(term_label(&design.factors, &design.terms[2]), "A*B*(A-B)");
        design.explorer = Some(explorer);
        design.receive("custom_design_explore", native!({"results":[{"choice":{"criterion":"a"}}]}));
        assert_eq!(design.stage, 1);
        assert!(design.preview.is_none());
        assert_eq!(design.explorer.as_ref().unwrap().results.len(), 1);
    }
}
