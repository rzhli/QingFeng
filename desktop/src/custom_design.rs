//! Custom Design editor and specification workflow.
//! All design construction, parameter counts and diagnostics come from Julia.
use crate::i18n::t;
use crate::{native, payload::Value};
use eframe::egui::{self, Color32, RichText, Ui};
use std::collections::HashSet;
#[path = "design_explorer.rs"]
mod explorer;
#[path = "custom_design_options.rs"]
mod options;
use options::LinearConstraint;

#[derive(Clone)]
struct Response {
    name: String,
    goal: String,
    lower: String,
    middle: String,
    upper: String,
    desirability: [String; 3],
    importance: String,
    detection_lower: String,
    detection_upper: String,
    units: String,
}
impl Response {
    fn new(name: String, goal: &str) -> Self {
        Self {
            name,
            goal: goal.into(),
            lower: String::new(),
            middle: String::new(),
            upper: String::new(),
            desirability: Default::default(),
            importance: String::new(),
            detection_lower: String::new(),
            detection_upper: String::new(),
            units: String::new(),
        }
    }
    fn value(&self) -> Value {
        let mut response = native!({"name":self.name,"goal":self.goal,"lower":self.lower,"upper":self.upper,"importance":self.importance,
            "detection_lower":self.detection_lower,"detection_upper":self.detection_upper,"units":self.units});
        if self.goal == "match_target" {
            for (key, value) in [("middle", &self.middle), ("low_d", &self.desirability[0]),
                                 ("mid_d", &self.desirability[1]), ("high_d", &self.desirability[2])] {
                if !value.trim().is_empty() { response[key] = native!(value); }
            }
        }
        response
    }
    fn target_ui(&mut self, ui: &mut Ui) {
        ui.menu_button(t("Target…", "目标值…"), |ui| {
            ui.horizontal(|ui| {
                ui.label(t("Target value", "目标值"));
                ui.add(egui::TextEdit::singleline(&mut self.middle).desired_width(100.0)
                    .hint_text(t("Midpoint", "上下限中点")));
            });
            ui.label(t("Desirability (0–1)", "意愿值（0–1）"));
            for ((label, default), value) in [(t("Lower", "下限"), "0.0183"), (t("Target", "目标"), "0.9819"),
                (t("Upper", "上限"), "0.0183")].into_iter().zip(&mut self.desirability) {
                ui.horizontal(|ui| {
                    ui.label(label);
                    ui.add(egui::TextEdit::singleline(value).desired_width(100.0).hint_text(default));
                });
            }
        });
    }
}
#[derive(Clone)]
struct Factor {
    name: String,
    kind: String,
    low: String,
    high: String,
    levels: Vec<String>,
    units: String,
}
impl Factor {
    fn value(&self) -> Value {
        if self.kind == "blocking" {
            native!({"name":self.name,"kind":self.kind,"low":self.low,"high":self.high,"block_size":self.low,"levels":self.levels,"units":self.units,"changes":"easy"})
        } else {
            native!({"name":self.name,"kind":self.kind,"low":self.low,"high":self.high,"levels":self.levels,"units":self.units,"changes":"easy"})
        }
    }
    fn is_passive(&self) -> bool {
        matches!(self.kind.as_str(), "constant" | "uncontrolled")
    }
    fn normalize_for_kind(&mut self, new_kind: &str) {
        if self.kind == new_kind {
            return;
        }
        let prev = self.kind.clone();
        self.kind = new_kind.to_owned();
        match new_kind {
            "continuous" => {
                if prev == "blocking" || prev == "constant" || self.low.trim().is_empty() || self.high.trim().is_empty() {
                    self.low = "-1".into();
                    self.high = "1".into();
                }
                self.levels.clear();
            }
            "mixture" => {
                let lo = self.low.trim().parse::<f64>().ok();
                let hi = self.high.trim().parse::<f64>().ok();
                if !matches!((lo, hi), (Some(a), Some(b)) if (0.0..=1.0).contains(&a) && (0.0..=1.0).contains(&b) && a < b) {
                    self.low = "0".into();
                    self.high = "1".into();
                }
                self.levels.clear();
            }
            "blocking" => {
                let valid = self.low.trim().parse::<usize>().is_ok_and(|n| (1..=2000).contains(&n));
                if !valid || prev != "blocking" {
                    self.low = "4".into();
                }
                self.high.clear();
                self.levels.clear();
            }
            "constant" => {
                if self.low.trim().is_empty() || prev == "continuous" && self.low == "-1" {
                    self.low = "0".into();
                }
                self.high.clear();
                self.levels.clear();
            }
            "uncontrolled" => {
                if self.low.trim().is_empty() || self.high.trim().is_empty() {
                    self.low = "-1".into();
                    self.high = "1".into();
                }
                self.levels.clear();
            }
            "categorical" => {
                if self.levels.len() < 2 {
                    self.levels = vec!["L1".into(), "L2".into()];
                }
            }
            "discrete_numeric" => {
                let all_num = self.levels.len() >= 2
                    && self.levels.iter().all(|s| s.trim().parse::<f64>().is_ok());
                if !all_num {
                    self.levels = vec!["1".into(), "2".into()];
                }
            }
            _ => {}
        }
    }
}

pub struct CustomDesign {
    responses: Vec<Response>,
    factors: Vec<Factor>,
    response_selection: HashSet<usize>,
    factor_selection: HashSet<usize>,
    factor_count: usize,
    response_count: Option<usize>,
    terms: Vec<Vec<u8>>,
    term_estimability: Vec<String>,
    aliases: Vec<Vec<u8>>,
    manual_aliases: bool,
    term_selection: HashSet<usize>,
    alias_selection: HashSet<usize>,
    pub stage: usize,
    pub preview: Option<Value>,
    pub minimum_runs: usize,
    pub recommended_runs: usize,
    runs: usize,
    run_choice: String,
    center_points: usize,
    replicates: usize,
    random_blocks: bool,
    block_size: usize,
    script_enabled: bool,
    disallowed_script: String,
    explorer: Option<explorer::DesignExplorer>,
    linear_enabled: bool,
    linear_constraints: Vec<LinearConstraint>,
    disallowed_enabled: bool,
    disallowed: Vec<Vec<String>>,
    criterion: String,
    starts: usize,
    seed: u64,
    coefficient: String,
    coefficients: Vec<String>,
    expected_responses: Vec<String>,
    profile_values: Vec<String>,
    rmse: String,
    alpha: String,
    order: String,
    save_x: bool,
    include_order: bool,
    subsamples: usize,
    reference_runs: usize,
    simulate_responses: bool,
    simulation_coefficients: Vec<String>,
    simulation_rmse: String,
    simulation_seed: u64,
    simulation_distribution: String,
    simulation_trials: u32,
    covariates: Vec<(String, String, String, String, Vec<String>, bool)>,
    covariate_source: String,
    covariates_open: bool,
    load_covariates_requested: bool,
}
impl Default for CustomDesign {
    fn default() -> Self {
        Self {
            responses: vec![Response::new("Y".into(), "maximize")],
            factors: vec![],
            response_selection: HashSet::new(),
            factor_selection: HashSet::new(),
            factor_count: 1,
            response_count: None,
            terms: vec![],
            term_estimability: vec![],
            aliases: vec![],
            manual_aliases: false,
            term_selection: HashSet::new(),
            alias_selection: HashSet::new(),
            stage: 0,
            preview: None,
            minimum_runs: 0,
            recommended_runs: 0,
            runs: 4,
            run_choice: "recommended".into(),
            center_points: 0,
            replicates: 0,
            random_blocks: false,
            block_size: 2,
            script_enabled: false,
            disallowed_script: String::new(),
            explorer: None,
            linear_enabled: false,
            linear_constraints: vec![],
            disallowed_enabled: false,
            disallowed: vec![],
            criterion: "d".into(),
            starts: 10,
            seed: 12345,
            coefficient: "1".into(),
            coefficients: vec![],
            expected_responses: vec![],
            profile_values: vec![],
            rmse: "1".into(),
            alpha: "0.05".into(),
            order: "randomize".into(),
            save_x: false,
            include_order: false,
            subsamples: 1,
            reference_runs: 0,
            simulate_responses: false,
            simulation_coefficients: vec![],
            simulation_rmse: "1".into(),
            simulation_seed: 12345,
            simulation_distribution: "normal".into(),
            simulation_trials: 1,
            covariates: vec![],
            covariate_source: String::new(),
            covariates_open: false,
            load_covariates_requested: false,
        }
    }
}
fn goal_label(key: &str) -> &'static str {
    match key {
        "maximize" => t("Maximize", "最大化"),
        "minimize" => t("Minimize", "最小化"),
        "match_target" => t("Match Target", "匹配目标"),
        _ => t("None", "无"),
    }
}
fn kind_label(key: &str) -> &'static str {
    match key {
        "continuous" => t("Continuous", "连续"),
        "discrete_numeric" => t("Discrete Numeric", "离散数值"),
        "categorical" => t("Categorical", "分类"),
        "blocking" => t("Blocking", "分区组"),
        "mixture" => t("Mixture", "混料"),
        "constant" => t("Constant", "常数"),
        "uncontrolled" => t("Uncontrolled", "不受控"),
        _ => t("Continuous", "连续"),
    }
}
const ALL_FACTOR_KINDS: [&str; 7] = [
    "continuous",
    "discrete_numeric",
    "categorical",
    "blocking",
    "mixture",
    "constant",
    "uncontrolled",
];
fn field(ui: &mut Ui, value: &mut String, width: f32) {
    let response = ui.add_sized(
        [width, 22.0],
        egui::TextEdit::singleline(value)
            .desired_width(width)
            .margin(egui::vec2(3.0, 2.0)),
    );
    ui.painter().rect_stroke(
        response.rect,
        0.0,
        egui::Stroke::new(0.5_f32, Color32::from_gray(185)),
        egui::StrokeKind::Inside,
    );
}
fn section(ui: &mut Ui, id: &str, title: &str, open: bool, content: impl FnOnce(&mut Ui)) {
    ui.scope(|ui| {
        let width = match id {
            "responses" => 1000.0,
            "factors" => 780.0,
            "model" | "aliases" => 590.0,
            "constraints" | "make_design" | "explorer_link" => 420.0,
            "explorer_options" => 840.0,
            _ => 700.0,
        };
        ui.set_max_width(width);
        ui.visuals_mut().collapsing_header_frame = true;
        egui::CollapsingHeader::new(RichText::new(title).strong().size(15.0))
            .id_salt(id)
            .show_background(true)
            .default_open(open)
            .show(ui, content);
    });
}
fn box_frame() -> egui::Frame {
    egui::Frame::new()
        .fill(Color32::WHITE)
        .stroke(egui::Stroke::new(1.0_f32, Color32::from_gray(170)))
        .inner_margin(3)
}
fn number(v: &Value) -> String {
    v.as_f64()
        .map(|v| format!("{v:.5}"))
        .unwrap_or_else(|| "—".into())
}
impl CustomDesign {
    pub fn screening_defaults() -> Self {
        let mut editor = Self::default();
        editor.factor_count = 5;
        editor.add_factors("continuous", 0);
        editor.factor_count = 1;
        editor
    }
    pub fn screening_definition(&mut self, ui: &mut Ui) {
        section(ui, "responses", t("Responses", "响应"), true, |ui| {
            self.responses_ui(ui, false)
        });
        section(ui, "factors", t("Factors", "因子"), true, |ui| {
            egui::ScrollArea::vertical()
                .id_salt("screening_factors")
                .max_height(260.0)
                .show(ui, |ui| self.factors_ui_mode(ui, true));
        });
    }
    pub fn request(&self, op: &str) -> Value {
        let mut request = native!({"op":op,"responses":self.responses.iter().map(Response::value).collect::<Vec<_>>(),
            "factors":self.factors.iter().map(Factor::value).collect::<Vec<_>>(),"terms":self.terms.iter().map(|term| term_value(term)).collect::<Vec<_>>(),"alias_terms":self.aliases,
            "runs":self.runs,"criterion":self.criterion,"starts":self.starts,"seed":self.seed,
            "coefficient":self.coefficient,"rmse":self.rmse,"alpha":self.alpha,
            "run_choice":self.run_choice,"center_points":self.center_points,"replicates":self.replicates,
            "linear_constraints":if self.linear_enabled {self.linear_constraints.iter().map(LinearConstraint::value).collect::<Vec<_>>()} else {vec![]},
            "disallowed_combinations":if self.disallowed_enabled {self.disallowed.iter().map(|row|native!({"levels":row.iter().map(|v|if v.trim().is_empty(){Value::Null}else{Value::String(v.clone())}).collect::<Vec<_>>()})).collect::<Vec<_>>()}else{vec![]}});
        if self.script_enabled {
            request["disallowed_script"] = native!(self.disallowed_script);
        }
        if self.random_blocks {
            request["random_block_size"] = native!(self.block_size);
        }
        if self.term_estimability.len() == self.terms.len()
            && self.term_estimability.iter().any(|e| e == "if_possible")
        {
            request["term_estimability"] = native!(self.term_estimability);
        }
        if !self.coefficients.is_empty() {
            request["coefficients"] = native!(self.coefficients);
        }
        if !self.profile_values.is_empty() {
            request["profile_values"] = native!(self.profile_values);
        }
        request
    }
    pub fn receive_covariates(&mut self, data: &Value) {
        self.covariate_source = data["table"].as_str().unwrap_or("").to_owned();
        self.covariates = data["columns"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|c| {
                let name = c["name"].as_str()?.to_owned();
                let kind = c["kind"].as_str()?.to_owned();
                let low = c["low"].as_str().unwrap_or("-1").to_owned();
                let high = c["high"].as_str().unwrap_or("1").to_owned();
                let levels = c["levels"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
                Some((name, kind, low, high, levels, false))
            })
            .collect();
    }

    pub fn receive(&mut self, op: &str, data: Value) {
        if op == "custom_design_spec" {
            self.minimum_runs = data["minimum_runs"].as_u64().unwrap_or(1) as usize;
            self.recommended_runs = data["recommended_runs"].as_u64().unwrap_or(4) as usize;
            self.runs = match self.run_choice.as_str() {
                "minimum" => self.minimum_runs,
                "recommended" => self.recommended_runs,
                _ => self.runs.max(self.minimum_runs),
            };
            self.stage = 1;
        } else if op == "custom_design_explore" {
            if let Some(explorer) = &mut self.explorer {
                explorer.receive(data);
            }
        } else if matches!(op, "custom_design_preview" | "custom_design_evaluate") {
            self.explorer = None;
            self.receive_evaluation(&data);
            self.preview = Some(data);
            self.stage = 2;
        }
    }
    fn add_response(&mut self, goal: &str) {
        let mut i = 1;
        loop {
            let name = if i == 1 { "Y".into() } else { format!("Y{i}") };
            if !self.responses.iter().any(|r| r.name == name) {
                self.responses.push(Response::new(name, goal));
                break;
            }
            i += 1;
        }
    }
    fn add_factors(&mut self, kind: &str, levels: usize) {
        let old_count = self.factors.len();
        for _ in 0..self.factor_count.min(30 - self.factors.len()) {
            let mut i = 1;
            while self.factors.iter().any(|f| f.name == format!("X{i}")) {
                i += 1;
            }
            let (low, high) = match kind {
                "mixture" => ("0".into(), "1".into()),
                "blocking" => ("4".into(), String::new()),
                "constant" => ("0".into(), String::new()),
                _ => ("-1".into(), "1".into()),
            };
            self.factors.push(Factor {
                name: format!("X{i}"),
                kind: kind.into(),
                low,
                high,
                levels: (1..=levels)
                    .map(|v| {
                        if kind == "categorical" {
                            format!("L{v}")
                        } else {
                            v.to_string()
                        }
                    })
                    .collect(),
                units: String::new(),
            });
        }
        self.factors_added(old_count);
    }
    fn main_terms(&self) -> Vec<Vec<u8>> {
        let k = self.factors.len();
        let has_mixture = self.factors.iter().any(|f| f.kind == "mixture");
        let mut terms = Vec::new();
        if !has_mixture {
            terms.push(vec![0; k]);
        }
        for i in 0..k {
            if self.factors[i].is_passive() {
                continue;
            }
            let mut term = vec![0; k];
            term[i] = 1;
            terms.push(term);
        }
        terms
    }
    fn refresh_aliases(&mut self) {
        if !self.manual_aliases {
            self.aliases = interaction_terms(self.factors.len(), 2)
                .into_iter()
                .filter(|term| valid_term(&self.factors, term) && !self.terms.contains(term))
                .collect();
            self.alias_selection.clear();
        }
    }
    pub fn show(&mut self, ui: &mut Ui, busy: bool) -> Option<Value> {
        let mut action = None;
        ui.spacing_mut().item_spacing = egui::vec2(4.0, 2.0);
        ui.spacing_mut().button_padding = egui::vec2(4.0, 1.0);
        ui.spacing_mut().interact_size.y = 19.0;
        ui.horizontal(|ui| {
            ui.menu_button(
                RichText::new("▼").color(Color32::from_rgb(185, 40, 40)),
                |ui| {
                    ui.add_enabled_ui(!busy && self.stage == 1, |ui| {
                        ui.label(t("Optimality Criterion", "最优性准则"));
                        explorer::criterion_ui(ui, &mut self.criterion);
                        ui.horizontal(|ui| {
                            ui.label(t("Number of Starts", "起始次数"));
                            ui.add(egui::DragValue::new(&mut self.starts).range(1..=50));
                        });
                        ui.horizontal(|ui| {
                            ui.label(t("Random Seed", "随机种子"));
                            ui.add(egui::DragValue::new(&mut self.seed).range(0..=i32::MAX as u64));
                        });
                    });
                    if ui.button(t("Start Over", "重新开始")).clicked() && !busy {
                        *self = Self::default();
                        ui.close();
                    }
                },
            );
            ui.heading(t("Custom Design", "定制设计"));
        });
        egui::ScrollArea::both().id_salt("custom_design_scroll").auto_shrink([false,false]).show(ui,|ui| {
            ui.set_min_width(760.0);
            ui.add_enabled_ui(!busy,|ui| {
                section(ui,"responses",t("Responses","响应"),true,|ui| {
                    ui.add_enabled_ui(self.stage==0,|ui|self.responses_ui(ui, true));
                });
                section(ui,"factors",t("Factors","因子"),true,|ui| {
                    ui.add_enabled_ui(self.stage==0,|ui|self.factors_ui(ui));
                    if self.load_covariates_requested {
                        self.load_covariates_requested = false;
                        self.covariates_open = true;
                        action = Some(native!({"op": "custom_design_covariates"}));
                    }
                    ui.scope(|ui| {
                        ui.set_max_width(700.0);
                        ui.visuals_mut().collapsing_header_frame = true;
                        let mut header = egui::CollapsingHeader::new(
                            RichText::new(t("Covariate/Candidate Runs", "协变量/候选试验"))
                                .strong()
                                .size(15.0),
                        )
                        .id_salt("covariates")
                        .show_background(true)
                        .default_open(true);
                        if self.covariates_open {
                            header = header.open(Some(true));
                            self.covariates_open = false;
                        }
                        header.show(ui, |ui| {
                            ui.add_enabled_ui(self.stage == 0, |ui| {
                                ui.horizontal(|ui| {
                                    if ui.button(t("Select Covariate Factors", "选择协变量因子")).clicked() {
                                        action = Some(native!({"op": "custom_design_covariates"}));
                                    }
                                    if !self.covariate_source.is_empty() {
                                        ui.weak(format!("{}: {}", t("Source", "来源"), self.covariate_source));
                                    } else {
                                        ui.add_sized([345.0, 32.0], egui::Label::new(t("Load a set of candidate runs for covariates from the current table.", "从当前表中加载一组协变量候选试验。" )).wrap());
                                    }
                                });
                                if !self.covariates.is_empty() {
                                    let mut any_checked = false;
                                    for (name, kind, low, high, levels, checked) in &mut self.covariates {
                                        let desc = if kind == "continuous" {
                                            format!("{name} ({low} .. {high})")
                                        } else {
                                            format!("{name} ({})", levels.join(", "))
                                        };
                                        ui.checkbox(checked, desc);
                                        any_checked |= *checked;
                                    }
                                    if ui.add_enabled(any_checked, egui::Button::new(t("Add Selected Covariates", "添加所选协变量"))).clicked() {
                                        let old_count = self.factors.len();
                                        for (name, kind, low, high, levels, checked) in &mut self.covariates {
                                            if !*checked { continue; }
                                            if self.factors.iter().any(|f| f.name == *name) { continue; }
                                            self.factors.push(Factor {
                                                name: name.clone(),
                                                kind: kind.clone(),
                                                low: low.clone(),
                                                high: high.clone(),
                                                levels: levels.clone(),
                                                units: String::new(),
                                            });
                                            *checked = false;
                                        }
                                        if self.factors.len() > old_count {
                                            self.factors_added(old_count);
                                        }
                                    }
                                }
                            });
                        });
                    });
                });
                if self.stage==0 {
                    egui::Frame::group(ui.style()).show(ui,|ui| {
                        ui.label(t("Specify factors using Add Factor. Edit names, limits and levels in the table.","通过“添加因子”指定因子，在表中编辑名称、范围和水平。"));
                        if ui.add_enabled(!self.factors.is_empty(),egui::Button::new(t("Continue","继续"))).clicked() {
                            if self.terms.is_empty() {
                                self.terms = self.main_terms();
                                self.term_estimability = vec!["necessary".into(); self.terms.len()];
                            } else if self.term_estimability.len() != self.terms.len() {
                                self.term_estimability.resize(self.terms.len(), "necessary".into());
                            }
                            self.refresh_aliases();
                            self.preview=None;
                            self.term_selection.clear(); self.alias_selection.clear();
                            action=Some(self.request("custom_design_spec"));
                        }
                    });
                } else {
                    section(ui,"constraints",t("Define Factor Constraints","定义因子约束"),true,|ui| {
                        ui.add_enabled_ui(self.stage==1,|ui|self.constraints_ui(ui));
                    });
                    let mut model_changed=false;
                    section(ui,"model",t("Model","模型"),true,|ui| {
                        ui.add_enabled_ui(self.stage==1,|ui|model_changed|=terms_ui(ui,&self.factors,&mut self.terms,Some(&mut self.term_estimability),&mut self.term_selection,false));
                    });
                    if model_changed { self.refresh_aliases(); }
                    section(ui,"aliases",t("Alias Terms","别名项"),false,|ui| {
                        ui.add_enabled_ui(self.stage==1,|ui| {
                            if terms_ui(ui,&self.factors,&mut self.aliases,None,&mut self.alias_selection,true) {
                                self.manual_aliases = true;
                                model_changed = true;
                            }
                        });
                    });
                    if model_changed {
                        self.coefficients.clear(); self.profile_values.clear(); self.simulation_coefficients.clear();
                        action=Some(self.request("custom_design_spec"));
                    }
                    if self.stage==1 {
                        section(ui,"make_design",t("Design Generation","设计生成"),true,|ui| {
                            self.run_options_ui(ui);
                            if ui.button(t("Make Design","生成设计")).clicked() {action=Some(self.request("custom_design_preview"));}
                            section(ui,"explorer_link",t("Design Explorer","设计探索器"),false,|ui| {
                                ui.label(t("Using the current factors and model, explore different design choices to help choose a design.", "使用当前因子和模型探索不同的设计选项，帮助选择设计。"));
                                if ui.button(t("Design Explorer", "设计探索器")).clicked() {
                                    self.explorer = Some(explorer::DesignExplorer::new(self));
                                }
                            });
                        });
                        if ui.button(t("Back","后退")).clicked() { self.stage=0; self.explorer=None; self.profile_values.clear(); }
                    } else {
                        if let Some(preview)=&self.preview {
                            section(ui,"design",t("Design","设计"),true,|ui|preview_table(ui,preview));
                            section(ui,"evaluation",t("Design Evaluation","设计评估"),true,|ui| {
                                section(ui,"power",t("Power Analysis","功效分析"),false,|ui| {
                                    ui.horizontal(|ui| {ui.label(t("RMSE","均方根误差"));field(ui,&mut self.rmse,65.0);ui.label(t("Significance Level","显著性水平"));field(ui,&mut self.alpha,65.0);});
                                    options::power_ui(ui,preview,&mut self.coefficients);
                                    if ui.button(t("Apply Changes to Anticipated Coefficients","将更改应用于预期系数")).clicked() {action=Some(native!({"op":"custom_design_evaluate","preview_id":preview["preview_id"],"coefficients":self.coefficients,"rmse":self.rmse,"alpha":self.alpha}));}
                                    section(ui,"anticipated_responses",t("Design and Anticipated Responses","设计和预期响应"),false,|ui| {
                                        options::expected_responses_ui(ui,preview,&mut self.expected_responses);
                                        if ui.button(t("Apply Changes to Anticipated Responses","将更改应用于预期响应")).clicked() {action=Some(native!({"op":"custom_design_evaluate","preview_id":preview["preview_id"],"expected_responses":self.expected_responses,"rmse":self.rmse,"alpha":self.alpha}));}
                                    });
                                });
                                section(ui,"variance_profiles",t("Prediction Variance Profile","预测方差刻画"),false,|ui| {
                                    if options::profile_controls(ui,&self.factors,&mut self.profile_values) {
                                        action=Some(native!({"op":"custom_design_evaluate","preview_id":preview["preview_id"],"profile_values":self.profile_values}));
                                    }
                                    if !preview["profile_variance"].is_null() {ui.label(format!("{}: {}",t("Prediction Variance","预测方差"),number(&preview["profile_variance"])));}
                                    for profile in preview["variance_profiles"].as_array().into_iter().flatten() {
                                        curve(ui,profile,profile["name"].as_str().unwrap_or(""));
                                    }
                                });
                                section(ui,"fds",t("Fraction of Design Space Plot","设计空间比例图"),false,|ui|curve(ui,&preview["fds"],t("Fraction of Space","空间比例")));
                                section(ui,"estimation",t("Estimation Efficiency","估计效率"),false,|ui|metric_table(ui,preview,&[(t("Term","项"),"terms"),(t("Fractional Increase in CI Length","CI 长度部分增加"),"fractional_ci_increase"),(t("Relative Std Error","估计的相对标准误差"),"relative_std_error")]));
                                section(ui,"correlations",t("Color Map on Correlations","相关性色图"),false,|ui|correlations(ui,preview));
                                if preview["alias_names"].as_array().is_some_and(|v|!v.is_empty()) {
                                    section(ui,"alias_matrix",t("Alias Matrix","别名矩阵"),false,|ui|options::alias_matrix_ui(ui,preview));
                                }
                                section(ui,"diagnostics",t("Design Diagnostics","设计诊断"),true,|ui| {
                                    egui::Grid::new("diagnostics_values").show(ui,|ui| {
                                        for (label,key) in [(t("D Efficiency","D 效率"),"d_efficiency"),(t("G Efficiency","G 效率"),"g_efficiency"),(t("A Efficiency","A 效率"),"a_efficiency"),(t("Average Prediction Variance","预测平均方差"),"average_variance"),(t("Design Creation Time (seconds)","设计创建时间（秒）"),"seconds")] {
                                            ui.label(label);ui.label(number(&preview["diagnostics"][key]));ui.end_row();
                                        }
                                    });
                                    if preview["region_method"].as_str().is_some_and(|m|m.contains("feasible")) {
                                        ui.small(t("Prediction variance and design-space fractions are estimated over the feasible region.","预测方差和设计空间比例采用可行区域抽样估计。"));
                                    }
                                });
                            });
                            section(ui,"output",t("Output Options","输出选项"),true,|ui| {
                                ui.checkbox(&mut self.save_x,t("Save X Matrix","保存 X 矩阵"));
                                ui.checkbox(&mut self.include_order,t("Include Run Order Column","包含试验顺序列"));
                                ui.horizontal(|ui| {
                                    ui.label(t("Samples per run", "每次试验的取样数"));
                                    ui.add(egui::DragValue::new(&mut self.subsamples).range(1..=1000));
                                    ui.label(t("Reference runs", "参比试验数"));
                                    ui.add(egui::DragValue::new(&mut self.reference_runs).range(0..=100));
                                });
                                let sampled = self.subsamples > 1 || self.reference_runs > 0;
                                if sampled {
                                    self.simulate_responses = false;
                                    ui.weak(t("Samples share a run ID. Reference rows have no factor settings. Enter measured responses after making the table.", "同次试验的样本共享试验编号。参比行没有因子设置，制表后请填入实测响应。"));
                                }
                                ui.add_enabled_ui(!sampled && !self.responses.is_empty(),|ui|ui.checkbox(&mut self.simulate_responses,t("Simulate Responses","模拟响应")));
                                if self.simulate_responses {
                                    options::simulation_ui(ui,preview,&mut self.simulation_coefficients,&mut self.simulation_rmse,&mut self.simulation_seed,&mut self.simulation_distribution,&mut self.simulation_trials);
                                }
                                ui.horizontal(|ui| {ui.label(t("Run Order","试验顺序"));
                                    let orders=[("randomize",t("Randomize","随机")),("sort_left_to_right",t("Sort Left to Right","从左到右排序")),("sort_right_to_left",t("Sort Right to Left","从右到左排序")),("keep_the_same",t("Keep the Same","保持原样"))];
                                    egui::ComboBox::from_id_salt("run_order").selected_text(orders.iter().find(|(key,_)|*key==self.order).unwrap().1).show_ui(ui,|ui| {for (key,label) in orders {ui.selectable_value(&mut self.order,key.into(),label);}});
                                });
                                if ui.button(t("Make Table","制表")).clicked() {action=Some(native!({"op":"custom_design_table","preview_id":preview["preview_id"],"run_order":self.order,"save_x":self.save_x,"include_order":self.include_order,"samples_per_run":self.subsamples,"reference_runs":self.reference_runs,"simulate_responses":self.simulate_responses,"simulation_coefficients":self.simulation_coefficients,"simulation_rmse":self.simulation_rmse,"simulation_seed":self.simulation_seed,"simulation_distribution":self.simulation_distribution,"simulation_trials":self.simulation_trials}));}
                            });
                        }
                        if ui.button(t("Back","后退")).clicked() {self.stage=1;self.preview=None;self.profile_values.clear();}
                    }
                }
            });
        });
        action
    }
    fn responses_ui(&mut self, ui: &mut Ui, edit_targets: bool) {
        ui.horizontal(|ui| {
            ui.menu_button(t("Add Response", "添加响应"), |ui| {
                for goal in ["maximize", "minimize", "match_target", "none"] {
                    if ui.button(goal_label(goal)).clicked() {
                        self.add_response(goal);
                        ui.close();
                    }
                }
            });
            if ui
                .add_enabled(
                    !self.response_selection.is_empty(),
                    egui::Button::new(t("Remove", "删除")),
                )
                .clicked()
            {
                let mut i = 0;
                self.responses.retain(|_| {
                    let keep = !self.response_selection.contains(&i);
                    i += 1;
                    keep
                });
                self.response_selection.clear();
            }
            if ui.button(t("Number of Responses…", "响应数…")).clicked() {
                self.response_count = Some(self.responses.len());
            }
            if let Some(mut count) = self.response_count {
                ui.add(egui::DragValue::new(&mut count).range(0..=50));
                if ui.button(t("Apply", "应用")).clicked() {
                    while self.responses.len() < count {
                        self.add_response("maximize");
                    }
                    self.responses.truncate(count);
                    self.response_selection.clear();
                    self.response_count = None;
                } else {
                    self.response_count = Some(count);
                }
            }
        });
        box_frame().show(ui, |ui| {
            ui.set_min_height(100.0);
            ui.set_min_width(920.0);
            egui::Grid::new("response_grid")
                .spacing([3.0, 2.0])
                .striped(true)
                .show(ui, |ui| {
                    for (label, width) in [
                        "",
                        t("Response Name", "响应名称"),
                        t("Goal", "目标"),
                        t("Lower Limit", "下限"),
                        t("Upper Limit", "上限"),
                        t("Importance", "重要性"),
                        t("Detection Lower", "检测下限"),
                        t("Detection Upper", "检测上限"),
                        t("Units", "单位"),
                    ]
                    .into_iter()
                    .zip([24.0, 130.0, 110.0, 90.0, 90.0, 85.0, 100.0, 100.0, 80.0])
                    {
                        ui.add_sized([width, 22.0], egui::Label::new(label));
                    }
                    ui.end_row();
                    for (i, r) in self.responses.iter_mut().enumerate() {
                        let mut selected = self.response_selection.contains(&i);
                        if ui.checkbox(&mut selected, "").changed() {
                            if selected {
                                self.response_selection.insert(i);
                            } else {
                                self.response_selection.remove(&i);
                            }
                        }
                        field(ui, &mut r.name, 115.0);
                        ui.horizontal(|ui| {
                            egui::ComboBox::from_id_salt(("goal", i))
                                .width(105.0)
                                .selected_text(goal_label(&r.goal))
                                .show_ui(ui, |ui| {
                                    for key in ["maximize", "minimize", "match_target", "none"] {
                                        ui.selectable_value(&mut r.goal, key.into(), goal_label(key));
                                    }
                                });
                            if edit_targets && r.goal == "match_target" { r.target_ui(ui); }
                        });
                        for value in [
                            &mut r.lower,
                            &mut r.upper,
                            &mut r.importance,
                            &mut r.detection_lower,
                            &mut r.detection_upper,
                            &mut r.units,
                        ] {
                            field(ui, value, 78.0);
                        }
                        ui.end_row();
                    }
                });
        });
    }
    fn factors_ui(&mut self, ui: &mut Ui) {
        self.factors_ui_mode(ui, false);
    }
    fn factors_ui_mode(&mut self, ui: &mut Ui, screening: bool) {
        ui.horizontal(|ui| {
            if screening {
                if ui
                    .add_enabled(
                        self.factors.len() < 30,
                        egui::Button::new(t("Continuous", "连续")),
                    )
                    .clicked()
                {
                    self.add_factors("continuous", 0);
                }
                ui.add_enabled(false, egui::Button::new(t("Categorical", "分类")))
                    .on_disabled_hover_text(t(
                        "Use Custom Design for categorical factors.",
                        "分类因子请使用定制设计。",
                    ));
            } else {
                ui.menu_button(t("Add Factor", "添加因子"), |ui| {
                    if ui.button(t("Continuous", "连续")).clicked() {
                        self.add_factors("continuous", 0);
                        ui.close();
                    }
                    for kind in ["discrete_numeric", "categorical"] {
                        ui.menu_button(kind_label(kind), |ui| {
                            for levels in 2..=8 {
                                if ui
                                    .button(format!("{levels} {}", t("Levels", "水平")))
                                    .clicked()
                                {
                                    self.add_factors(kind, levels);
                                    ui.close();
                                }
                            }
                        });
                    }
                    if ui.button(t("Blocking", "分区组")).clicked() {
                        self.add_factors("blocking", 0);
                        ui.close();
                    }
                    if ui.button(t("Covariate", "协变量")).clicked() {
                        self.load_covariates_requested = true;
                        ui.close();
                    }
                    if ui.button(t("Mixture", "混料")).clicked() {
                        self.add_factors("mixture", 0);
                        ui.close();
                    }
                    if ui.button(t("Constant", "常数")).clicked() {
                        self.add_factors("constant", 0);
                        ui.close();
                    }
                    if ui.button(t("Uncontrolled", "不受控")).clicked() {
                        self.add_factors("uncontrolled", 0);
                        ui.close();
                    }
                });
            }
            if ui
                .add_enabled(
                    !self.factor_selection.is_empty(),
                    egui::Button::new(t("Remove", "删除")),
                )
                .clicked()
            {
                self.remove_selected_factors();
            }
            ui.label(t("Add N Factors", "添加因子数"));
            ui.add(egui::DragValue::new(&mut self.factor_count).range(1..=30));
        });
        let mut role_changed = false;
        box_frame().show(ui, |ui| {
            ui.set_min_height(105.0);
            ui.set_min_width(720.0);
            egui::ScrollArea::both()
                .id_salt("factor_rows")
                .max_height(if screening { 230.0 } else { 136.0 })
                .show(ui, |ui| {
            egui::Grid::new("factor_grid")
                .spacing([5.0, 2.0])
                .striped(false)
                .show(ui, |ui| {
                    for (label, width) in [
                        "",
                        t("Name", "名称"),
                        t("Role", "角色"),
                        t("Changes", "更改"),
                        t("Values", "值"),
                        t("Units", "单位"),
                    ]
                    .into_iter()
                    .zip([24.0, 140.0, 125.0, 60.0, 240.0, 65.0])
                    {
                        if screening && label == t("Changes", "更改") {
                            continue;
                        }
                        ui.add_sized([width, 22.0], egui::Label::new(label));
                    }
                    ui.end_row();
                    for (i, f) in self.factors.iter_mut().enumerate() {
                        let mut selected = self.factor_selection.contains(&i);
                        if ui.checkbox(&mut selected, "").changed() {
                            if selected {
                                self.factor_selection.insert(i);
                            } else {
                                self.factor_selection.remove(&i);
                            }
                        }
                        field(ui, &mut f.name, 130.0);
                        if screening {
                            ui.label(kind_label(&f.kind));
                        } else {
                            let mut next_kind = f.kind.clone();
                            egui::ComboBox::from_id_salt(("factor_role", i))
                                .width(118.0)
                                .selected_text(kind_label(&f.kind))
                                .show_ui(ui, |ui| {
                                    for &k_opt in &ALL_FACTOR_KINDS {
                                        ui.selectable_value(
                                            &mut next_kind,
                                            k_opt.to_owned(),
                                            kind_label(k_opt),
                                        );
                                    }
                                });
                            if next_kind != f.kind {
                                f.normalize_for_kind(&next_kind);
                                role_changed = true;
                            }
                        }
                        if !screening {
                            ui.label(t("Easy", "容易"));
                        }
                        ui.horizontal(|ui| {
                            match f.kind.as_str() {
                                "continuous" | "mixture" | "uncontrolled" => {
                                    field(ui, &mut f.low, 80.0);
                                    field(ui, &mut f.high, 80.0);
                                }
                                "blocking" => {
                                    field(ui, &mut f.low, 70.0);
                                    ui.weak(t("runs/block", "试验/区组"));
                                }
                                "constant" => {
                                    field(ui, &mut f.low, 90.0);
                                }
                                _ => {
                                    for level in &mut f.levels {
                                        field(ui, level, 56.0);
                                    }
                                    if f.levels.len() < 20 && ui.small_button("+").clicked() {
                                        let next = f.levels.len() + 1;
                                        f.levels.push(if f.kind == "categorical" {
                                            format!("L{next}")
                                        } else {
                                            next.to_string()
                                        });
                                    }
                                    if f.levels.len() > 2 && ui.small_button("−").clicked() {
                                        f.levels.pop();
                                    }
                                }
                            }
                        });
                        field(ui, &mut f.units, 60.0);
                        ui.end_row();
                    }
                });
            });
        });
        if role_changed {
            self.terms.clear();
            self.term_estimability.clear();
            self.aliases.clear();
            self.manual_aliases = false;
            self.linear_constraints.clear();
            self.disallowed.clear();
            self.linear_enabled = false;
            self.disallowed_enabled = false;
            self.script_enabled = false;
            self.disallowed_script.clear();
            self.coefficients.clear();
            self.profile_values.clear();
            self.simulation_coefficients.clear();
            if self.factors.iter().any(|f| f.kind != "continuous") {
                self.center_points = 0;
            }
        }
    }
}
fn estimability_label(key: &str) -> &'static str {
    if key == "if_possible" {
        t("If Possible", "如果可能")
    } else {
        t("Necessary", "必需")
    }
}
const SCHEFFE: u8 = 5;

fn term_value(term: &[u8]) -> Value {
    if term.contains(&SCHEFFE) {
        let pair = term.iter().enumerate().filter_map(|(index, power)| {
            (*power == SCHEFFE).then_some(index + 1)
        }).collect::<Vec<_>>();
        native!({"scheffe":pair})
    } else {
        native!(term)
    }
}

fn term_label(factors: &[Factor], term: &[u8]) -> String {
    let parts: Vec<_> = term.iter().zip(factors).filter_map(|(&power, factor)| match power {
        0 => None,
        1 | SCHEFFE => Some(factor.name.clone()),
        _ => Some(format!("{}^{power}", factor.name)),
    }).collect();
    if parts.is_empty() {
        t("Intercept", "截距").into()
    } else if term.contains(&SCHEFFE) && parts.len() == 2 {
        format!("{0}*{1}*({0}-{1})", parts[0], parts[1])
    } else {
        parts.join("*")
    }
}

pub(crate) fn mixture_process_terms(components: &[bool]) -> Vec<Vec<usize>> {
    let (mixture, process): (Vec<_>, Vec<_>) = (0..components.len()).partition(|&index| components[index]);
    let mut terms: Vec<_> = mixture.iter().map(|&index| vec![index]).collect();
    for component in mixture {
        for &factor in &process {
            terms.push(vec![component, factor]);
        }
    }
    for (position, &left) in process.iter().enumerate() {
        for &right in &process[position + 1..] {
            terms.push(vec![left, right]);
        }
    }
    terms
}

fn terms_ui(
    ui: &mut Ui,
    factors: &[Factor],
    terms: &mut Vec<Vec<u8>>,
    mut estimability: Option<&mut Vec<String>>,
    selected: &mut HashSet<usize>,
    alias: bool,
) -> bool {
    if let Some(est) = estimability.as_deref_mut() {
        if est.len() != terms.len() {
            est.resize(terms.len(), "necessary".into());
        }
    }
    let mut changed = false;
    let k = factors.len();
    let has_mixture = factors.iter().any(|f| f.kind == "mixture");
    let mut additions = vec![];
    ui.horizontal(|ui| {
        if ui.button(t("Main Effects", "主效应")).clicked() {
            if !alias && !has_mixture {
                additions.push(vec![0; k]);
            }
            for i in 0..k {
                if factors[i].is_passive() {
                    continue;
                }
                let mut term = vec![0; k];
                term[i] = 1;
                additions.push(term);
            }
        }
        ui.menu_button(t("Interactions", "交互作用"), |ui| {
            if !alias && has_mixture && factors.iter().all(|factor| matches!(factor.kind.as_str(), "mixture" | "continuous")) {
                let components: Vec<_> = factors.iter().map(|factor| factor.kind == "mixture").collect();
                let model = mixture_process_terms(&components);
                if ui.add_enabled(model.len() <= 100 && components.iter().filter(|&&mix| mix).count() >= 2,
                    egui::Button::new(t("Replace model: Mixture × Process", "替换模型：混料 × 工艺")))
                    .on_hover_text(t("Mixture main effects, mixture × process and pairwise process interactions, without intercept.",
                                     "混料主效应、混料与工艺交互项、工艺两两交互项，不含截距。"))
                    .clicked() {
                    *terms = model.into_iter().map(|indices| {
                        let mut powers = vec![0; factors.len()];
                        for index in indices { powers[index] = 1; }
                        powers
                    }).collect();
                    if let Some(flags) = estimability.as_deref_mut() {
                        *flags = vec!["necessary".into(); terms.len()];
                    }
                    selected.clear();
                    changed = true;
                    ui.close();
                }
            }
            for (order, label) in [
                (2, t("2nd", "二阶")),
                (3, t("3rd", "三阶")),
                (4, t("4th", "四阶")),
                (5, t("5th", "五阶")),
            ] {
                if ui
                    .add_enabled(k >= order, egui::Button::new(label))
                    .clicked()
                {
                    additions.extend(interaction_terms(k, order));
                    ui.close();
                }
            }
        });
        if !has_mixture && !alias && ui.button("RSM").clicked() {
            if !alias && !has_mixture {
                additions.push(vec![0; k]);
            }
            for i in 0..k {
                if factors[i].is_passive() {
                    continue;
                }
                let mut term = vec![0; k];
                term[i] = 1;
                additions.push(term.clone());
                if factors[i].kind == "continuous" {
                    term[i] = 2;
                    additions.push(term);
                }
                for j in i + 1..k {
                    if factors[j].is_passive() {
                        continue;
                    }
                    let mut term = vec![0; k];
                    term[i] = 1;
                    term[j] = 1;
                    additions.push(term);
                }
            }
        }
        let crossed = cross_term(factors, terms, selected);
        if ui
            .add_enabled(crossed.is_some(), egui::Button::new(t("Cross", "交叉")))
            .clicked()
        {
            additions.push(crossed.unwrap());
        }
        ui.menu_button(t("Powers", "幂"), |ui| {
            for power in 2..=4 {
                if ui.button(power.to_string()).clicked() {
                    for i in 0..k {
                        if factors[i].kind == "continuous"
                            && (selected.is_empty() || selected.iter().any(|j| terms[*j][i] > 0))
                        {
                            let mut term = vec![0; k];
                            term[i] = power;
                            additions.push(term);
                        }
                    }
                    ui.close();
                }
            }
        });
        if has_mixture && !alias && ui.button(t("Scheffe Cubic", "Scheffe 三次项")).clicked() {
            let mixture: Vec<_> = (0..k).filter(|&index| {
                factors[index].kind == "mixture"
                    && (selected.is_empty() || selected.iter().any(|row| terms[*row][index] > 0))
            }).collect();
            for (position, &first) in mixture.iter().enumerate() {
                for &second in &mixture[position + 1..] {
                    let mut term = vec![0; k];
                    term[first] = SCHEFFE;
                    term[second] = SCHEFFE;
                    additions.push(term);
                }
            }
        }
        if ui
            .add_enabled(
                !selected.is_empty(),
                egui::Button::new(t("Remove Term", "删除项")),
            )
            .clicked()
        {
            let mut keep_flags = Vec::with_capacity(terms.len());
            for (i, term) in terms.iter().enumerate() {
                keep_flags.push((!alias && !has_mixture && term.iter().all(|&p| p == 0)) || !selected.contains(&i));
            }
            let mut idx = 0;
            terms.retain(|_| {
                let keep = keep_flags[idx];
                idx += 1;
                keep
            });
            if let Some(est) = estimability.as_deref_mut() {
                let mut eidx = 0;
                est.retain(|_| {
                    let keep = keep_flags[eidx];
                    eidx += 1;
                    keep
                });
            }
            selected.clear();
            changed = true;
        }
    });
    for term in additions {
        if valid_term(factors, &term) && terms.len() < 100 && !terms.contains(&term) {
            terms.push(term);
            if let Some(est) = estimability.as_deref_mut() {
                est.push("necessary".into());
            }
            changed = true;
        }
    }
    box_frame().show(ui, |ui| {
        ui.set_width(520.0);
        egui::ScrollArea::both()
            .id_salt(if alias { "alias_rows" } else { "model_rows" })
            .max_height(176.0)
            .auto_shrink([false, false])
            .show(ui, |ui| {
        egui::Grid::new(if alias { "alias_terms" } else { "model_terms" })
            .min_col_width(246.0)
            .spacing([5.0, 1.0])
            .show(ui, |ui| {
                ui.label(t("Name", "名称"));
                if !alias {
                    ui.label(t("Estimability", "可估计性"));
                }
                ui.end_row();
                for (i, term) in terms.iter().enumerate() {
                    let is_intercept = term.iter().all(|&p| p == 0);
                    let label = term_label(factors, term);
                    if ui.selectable_label(selected.contains(&i), label).clicked() {
                        if !selected.remove(&i) {
                            selected.insert(i);
                        }
                    }
                    if !alias {
                        if let Some(est) = estimability.as_deref_mut() {
                            if is_intercept {
                                ui.label(estimability_label("necessary"));
                            } else {
                                let current = est.get(i).map(String::as_str).unwrap_or("necessary");
                                let mut next = current.to_owned();
                                egui::ComboBox::from_id_salt(("term_estimability", i))
                                    .width(115.0)
                                    .selected_text(estimability_label(current))
                                    .show_ui(ui, |ui| {
                                        ui.selectable_value(
                                            &mut next,
                                            "necessary".into(),
                                            estimability_label("necessary"),
                                        );
                                        ui.selectable_value(
                                            &mut next,
                                            "if_possible".into(),
                                            estimability_label("if_possible"),
                                        );
                                    });
                                if next != current {
                                    if let Some(slot) = est.get_mut(i) {
                                        *slot = next;
                                    }
                                    changed = true;
                                }
                            }
                        } else {
                            ui.label(t("Necessary", "必需"));
                        }
                    }
                    ui.end_row();
                }
            });
        });
    });
    changed
}
fn valid_term(factors: &[Factor], term: &[u8]) -> bool {
    if term.contains(&SCHEFFE) {
        return term.len() == factors.len()
            && term.iter().filter(|&&power| power == SCHEFFE).count() == 2
            && term.iter().zip(factors).all(|(&power, factor)| {
                power == 0 || (power == SCHEFFE && factor.kind == "mixture")
            });
    }
    term.len() == factors.len()
        && term.iter().zip(factors).all(|(p, f)| {
            *p <= 4 && (!f.is_passive() || *p == 0) && (f.kind == "continuous" || *p <= 1)
        })
}
fn cross_term(factors: &[Factor], terms: &[Vec<u8>], selected: &HashSet<usize>) -> Option<Vec<u8>> {
    if selected.len() < 2 {
        return None;
    }
    let mut term = vec![0u8; factors.len()];
    for &i in selected {
        let source = terms.get(i)?;
        for (v, p) in term.iter_mut().zip(source) {
            *v = v.saturating_add(*p);
        }
    }
    (valid_term(factors, &term) && !terms.contains(&term)).then_some(term)
}
fn interaction_terms(k: usize, order: usize) -> Vec<Vec<u8>> {
    fn visit(k: usize, left: usize, start: usize, term: &mut Vec<u8>, result: &mut Vec<Vec<u8>>) {
        if result.len() >= 100 {
            return;
        }
        if left == 0 {
            result.push(term.clone());
            return;
        }
        for i in start..k {
            if k - i < left {
                break;
            }
            term[i] = 1;
            visit(k, left - 1, i + 1, term, result);
            term[i] = 0;
        }
    }
    let mut result = vec![];
    visit(k, order, 0, &mut vec![0; k], &mut result);
    result
}
pub(crate) fn preview_table(ui: &mut Ui, data: &Value) {
    egui::ScrollArea::both()
        .id_salt("design_preview")
        .max_height(230.0)
        .show(ui, |ui| {
            egui::Grid::new("design_values")
                .striped(true)
                .min_col_width(90.0)
                .show(ui, |ui| {
                    ui.strong(t("Run", "试验"));
                    for c in data["columns"].as_array().into_iter().flatten() {
                        ui.strong(c.as_str().unwrap_or(""));
                    }
                    ui.end_row();
                    for (i, row) in data["rows"].as_array().into_iter().flatten().enumerate() {
                        ui.label((i + 1).to_string());
                        for v in row.as_array().into_iter().flatten() {
                            ui.label(v.as_str().unwrap_or(""));
                        }
                        ui.end_row();
                    }
                });
        });
}
fn metric_table(ui: &mut Ui, data: &Value, columns: &[(&str, &str)]) {
    egui::Grid::new(ui.id().with(columns[0].0))
        .striped(true)
        .show(ui, |ui| {
            for (label, _) in columns {
                ui.strong(*label);
            }
            ui.end_row();
            for i in 0..data["terms"].as_array().map_or(0, Vec::len) {
                for (_, key) in columns {
                    let v = &data[*key][i];
                    ui.label(v.as_str().map(str::to_owned).unwrap_or_else(|| number(v)));
                }
                ui.end_row();
            }
        });
}
fn correlations(ui: &mut Ui, data: &Value) {
    let names: Vec<_> = data["correlation_names"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect();
    egui::Grid::new("correlation_map")
        .spacing([1.0, 1.0])
        .show(ui, |ui| {
            ui.label("");
            for name in &names {
                ui.label(*name);
            }
            ui.end_row();
            for (i, name) in names.iter().enumerate() {
                ui.label(*name);
                for j in 0..names.len() {
                    let v = data["correlation"][i][j].as_f64().unwrap_or(0.0);
                    let gray = (255.0 * (1.0 - v.abs().clamp(0.0, 1.0))) as u8;
                    egui::Frame::new()
                        .fill(Color32::from_gray(gray))
                        .inner_margin(6)
                        .show(ui, |ui| {
                            ui.label(RichText::new(format!("{v:.2}")).color(if gray < 120 {
                                Color32::WHITE
                            } else {
                                Color32::BLACK
                            }));
                        });
                }
                ui.end_row();
            }
        });
}

fn curve(ui: &mut Ui, data: &Value, label: &str) {
    let xs: Vec<f64> = data["x"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_f64)
        .collect();
    let ys: Vec<f64> = data["y"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_f64)
        .collect();
    if xs.len() < 2 || xs.len() != ys.len() {
        return;
    }
    let (response, painter) = ui.allocate_painter(egui::vec2(380.0, 225.0), egui::Sense::hover());
    let rect = response.rect;
    let plot = egui::Rect::from_min_max(
        rect.min + egui::vec2(55.0, 10.0),
        rect.max - egui::vec2(15.0, 42.0),
    );
    let xmin = xs.iter().copied().fold(f64::INFINITY, f64::min);
    let xmax = xs.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let ymax = ys.iter().copied().fold(0.0, f64::max).max(1e-12) * 1.05;
    painter.rect_filled(plot, 0.0, Color32::WHITE);
    painter.rect_stroke(
        plot,
        0.0,
        egui::Stroke::new(1.0_f32, Color32::GRAY),
        egui::StrokeKind::Inside,
    );
    let font = egui::TextStyle::Small.resolve(ui.style());
    for i in 0..=4 {
        let f = i as f32 / 4.0;
        let x = egui::lerp(plot.x_range(), f);
        let y = egui::lerp(plot.y_range(), 1.0 - f);
        painter.line_segment(
            [egui::pos2(plot.left(), y), egui::pos2(plot.right(), y)],
            egui::Stroke::new(0.5_f32, Color32::from_gray(220)),
        );
        painter.text(
            egui::pos2(x, plot.bottom() + 5.0),
            egui::Align2::CENTER_TOP,
            format!("{:.2}", xmin + (xmax - xmin) * f as f64),
            font.clone(),
            Color32::BLACK,
        );
        painter.text(
            egui::pos2(plot.left() - 5.0, y),
            egui::Align2::RIGHT_CENTER,
            format!("{:.3}", ymax * f as f64),
            font.clone(),
            Color32::BLACK,
        );
    }
    let points = xs
        .iter()
        .zip(&ys)
        .map(|(x, y)| {
            egui::pos2(
                plot.left() + ((x - xmin) / (xmax - xmin).max(1e-12)) as f32 * plot.width(),
                plot.bottom() - (*y / ymax) as f32 * plot.height(),
            )
        })
        .collect();
    painter.add(egui::Shape::line(
        points,
        egui::Stroke::new(1.5_f32, Color32::from_rgb(35, 105, 169)),
    ));
    if let Some(pos) = response.hover_pos().filter(|p| plot.contains(*p)) {
        let value = xmin + (xmax - xmin) * ((pos.x - plot.left()) / plot.width()) as f64;
        if let Some((index, x)) = xs
            .iter()
            .enumerate()
            .min_by(|(_, a), (_, b)| (*a - value).abs().total_cmp(&(*b - value).abs()))
        {
            let point = egui::pos2(
                plot.left() + ((*x - xmin) / (xmax - xmin).max(1e-12)) as f32 * plot.width(),
                plot.bottom() - (ys[index] / ymax) as f32 * plot.height(),
            );
            painter.line_segment(
                [
                    egui::pos2(point.x, plot.top()),
                    egui::pos2(point.x, plot.bottom()),
                ],
                egui::Stroke::new(1.0_f32, Color32::LIGHT_RED),
            );
            painter.line_segment(
                [
                    egui::pos2(plot.left(), point.y),
                    egui::pos2(plot.right(), point.y),
                ],
                egui::Stroke::new(1.0_f32, Color32::LIGHT_RED),
            );
            painter.circle_filled(point, 3.0, Color32::DARK_RED);
            response.on_hover_text(format!(
                "{label}: {x:.5}\n{}: {:.5}",
                t("Prediction Variance", "预测方差"),
                ys[index]
            ));
        }
    }
    painter.text(
        rect.center_bottom() - egui::vec2(0.0, 2.0),
        egui::Align2::CENTER_BOTTOM,
        label,
        font,
        Color32::BLACK,
    );
}
