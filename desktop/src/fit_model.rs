//! Fit Model launch window: Model Specification layout and selection workflow.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;
use std::collections::HashSet;

struct FitColumn {
    name: String,
    continuous: bool,
    numeric: bool,
    formula: bool,
    mixture: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum FitRole {
    Y,
    Random,
    Freq,
    Censor,
    By,
}

pub struct FitModel {
    pub generation: u64,
    pub personality: String,
    preset_personality: Option<String>,
    pub y: Vec<String>,
    pub freq: Vec<String>,
    pub censor: Vec<String>,
    pub by: Vec<String>,
    pub effects: Vec<Vec<String>>,
    random: Vec<String>,
    no_intercept: bool,
    unbounded: bool,
    pub pending: bool,
    pub error: String,
    columns: Vec<FitColumn>,
    selected: HashSet<String>,
    selected_effects: HashSet<usize>,
    column_anchor: Option<usize>,
    effect_anchor: Option<usize>,
    role_selection: Option<(FitRole, usize)>,
    search: String,
    case_sensitive: bool,
    center: bool,
    alpha: f64,
    degree: usize,
    keep_open: bool,
    loaded: bool,
    recall: Value,
    restored_effects: Vec<Vec<String>>,
    attributes: Vec<Value>,
    press: bool,
    intervals: bool,
    emphasis: String,
    report_options: Value,
    distribution: String,
    censor_code: String,
    ties: String,
    risk_ratios: bool,
    baseline_survival: bool,
    odds_ratios: bool,
    likelihood_ratio_tests: bool,
    wald_tests: bool,
    glm_distribution: String,
    link: String,
    overdispersion: bool,
    step_direction: String,
    step_criterion: String,
    step_rule: String,
    p_enter: String,
    p_leave: String,
}
impl FitModel {
    pub fn new(snapshot: &Snapshot) -> Self {
        Self::create(snapshot, "standard_least_squares", None)
    }
    pub fn with_personality(snapshot: &Snapshot, personality: &str) -> Self {
        Self::create(snapshot, personality, Some(personality.into()))
    }
    fn create(snapshot: &Snapshot, personality: &str, preset: Option<String>) -> Self {
        Self { generation: snapshot.table_generation, personality: personality.into(), preset_personality: preset,
            y: vec![], freq: vec![], censor: vec![], by: vec![], effects: vec![],
            random: vec![], no_intercept: false, unbounded: true,
            pending: true, error: String::new(), columns: vec![], selected: HashSet::new(),
            selected_effects: HashSet::new(), column_anchor: None, effect_anchor: None,
            role_selection: None, search: String::new(), case_sensitive: false, center: true, alpha: 0.05, degree: 2,
            keep_open: false, loaded: false, recall: Value::Null,
            restored_effects:vec![],attributes:vec![],press:true,intervals:true,emphasis:"effect_leverage".into(),report_options:Value::Null,
            distribution: "weibull".into(), censor_code: "1".into(), ties: "breslow".into(),
            risk_ratios: true, baseline_survival: false, odds_ratios: true,
            likelihood_ratio_tests: true, wald_tests: false,
            glm_distribution: "normal".into(), link: "auto".into(), overdispersion: false,
            step_direction: "forward".into(), step_criterion: "aicc".into(),
            step_rule: "combine".into(),
            p_enter: "0.25".into(), p_leave: "0.10".into() }
    }
    fn restore(&mut self, setup: &Value) {
        if setup.is_null() { return; }
        let names = |v: &Value| -> Vec<String> { v.as_array().into_iter().flatten()
            .filter_map(|v| v.as_str().map(str::to_owned)).collect() };
        let saved_pers = setup["personality"].as_str().unwrap_or("standard_least_squares");
        if let Some(preset) = &self.preset_personality {
            if preset != saved_pers { return; }
        }
        self.personality = saved_pers.into();
        self.y = names(&setup["y"]); self.freq = names(&setup["freq"]);
        self.censor = setup["censor"].as_str().filter(|s| !s.is_empty()).map(|s| vec![s.to_owned()]).unwrap_or_default();
        self.by = names(&setup["by"]);
        self.random = setup["random_effect"].as_str().map(str::to_owned).into_iter().collect();
        self.no_intercept = setup["no_intercept"].as_bool().unwrap_or(false);
        self.unbounded = setup["unbounded"].as_bool().unwrap_or(true);
        self.effects = setup["effects"].as_array().into_iter().flatten().map(names).collect();
        self.restored_effects = self.effects.clone();
        self.attributes = setup["effect_attributes"].as_array().cloned().unwrap_or_default();
        self.press = setup["press"].as_bool().unwrap_or(true);
        self.intervals = setup["confidence_intervals"].as_bool().unwrap_or(true);
        if let Some(em) = setup["emphasis"].as_str() { self.emphasis = em.into(); }
        // Optional report sections of the restored model (VIF, parameter power, ...).
        self.report_options = setup["report_options"].clone();
        self.center = setup["center_polynomials"].as_bool().unwrap_or(true);
        self.alpha = 1.0 - setup["level"].as_f64().unwrap_or(0.95);
        if let Some(d) = setup["distribution"].as_str() { self.distribution = d.into(); }
        if let Some(t) = setup["ties"].as_str() { self.ties = t.into(); }
        if let Some(cc) = setup["censor_code"].as_str() { self.censor_code = cc.into(); }
        else if let Some(cc) = setup["censor_code"].as_i64() { self.censor_code = cc.to_string(); }
        self.risk_ratios = setup["risk_ratios"].as_bool().unwrap_or(true);
        self.baseline_survival = setup["baseline_survival"].as_bool().unwrap_or(false);
        self.odds_ratios = setup["odds_ratios"].as_bool().unwrap_or(true);
        self.likelihood_ratio_tests = setup["likelihood_ratio_tests"].as_bool().unwrap_or(true);
        self.wald_tests = setup["wald_tests"].as_bool().unwrap_or(false);
        if let Some(d) = setup["glm_distribution"].as_str() { self.glm_distribution = d.into(); }
        if let Some(l) = setup["link"].as_str() { self.link = l.into(); }
        self.overdispersion = setup["overdispersion"].as_bool().unwrap_or(false);
        if let Some(d) = setup["direction"].as_str() { self.step_direction = d.into(); }
        if let Some(c) = setup["criterion"].as_str() { self.step_criterion = c.into(); }
        if let Some(r) = setup["rule"].as_str() { self.step_rule = r.into(); }
        else if setup["heredity"].as_str() == Some("strong") { self.step_rule = "combine".into(); }
        if let Some(pe) = setup["p_enter"].as_f64() { self.p_enter = pe.to_string(); }
        else if let Some(pe) = setup["p_enter"].as_str() { self.p_enter = pe.into(); }
        if let Some(pl) = setup["p_leave"].as_f64() { self.p_leave = pl.to_string(); }
        else if let Some(pl) = setup["p_leave"].as_str() { self.p_leave = pl.into(); }
        self.selected_effects.clear(); self.role_selection = None; self.error.clear();
    }
    pub fn receive_source(&mut self, data: &Value) {
        if data["table_generation"].as_u64() != Some(self.generation) { return; }
        self.columns = data["columns"].as_array().into_iter().flatten().filter_map(|c| {
            let continuous = c["continuous"] == true;
            Some(FitColumn { name: c["name"].as_str()?.to_owned(),
                continuous, numeric: c["numeric"].as_bool().unwrap_or(continuous),
                formula: c["formula"] == true, mixture: c["mixture"] == true })
        }).collect();
        self.restore(&data["saved_setup"]);
        self.recall = data["recall_setup"].clone(); self.pending = false; self.loaded = true;
    }
    pub fn fail(&mut self, error: &str) { self.pending = false; self.error = error.into(); }
    pub fn completed(&mut self, run: bool) -> bool {
        self.pending = false; self.error.clear();
        if run { self.recall = self.request("fit_model_run"); }
        run && !self.keep_open
    }
    fn chosen(&self) -> Vec<String> {
        self.columns.iter().filter(|c| self.selected.contains(&c.name)).map(|c| c.name.clone()).collect()
    }
    fn continuous(&self, name: &str) -> bool { self.columns.iter().any(|c| c.name == name && c.continuous) }
    fn numeric(&self, name: &str) -> bool { self.columns.iter().any(|c| c.name == name && c.numeric) }
    fn is_survival(&self) -> bool { matches!(self.personality.as_str(), "parametric_survival" | "proportional_hazard") }
    fn set_personality(&mut self, next: &str) {
        if self.personality == next { return; }
        self.personality = next.into();
        self.preset_personality = None;
        if next != "standard_least_squares" {
            self.random.clear();
            self.y.truncate(1);
        } else {
            self.freq.clear();
        }
        if !self.is_survival() {
            self.censor.clear();
        }
        self.error.clear();
    }
    fn add_effects(&mut self, terms: Vec<Vec<String>>) {
        let mut next = self.effects.clone();
        for mut term in terms {
            if term.len() > 10 { self.error = t("Effects support up to ten crossed columns.", "交叉效应最多包含十列。").into(); return; }
            term.sort_by_key(|n| self.columns.iter().position(|c| &c.name == n));
            if term.windows(2).any(|w| w[0] == w[1] && !self.continuous(&w[0])) {
                self.error = t("Polynomial effects require continuous columns.", "多项式效应要求连续型列。").into(); return;
            }
            if !next.contains(&term) { next.push(term); }
        }
        if next.len() > 256 { self.error = t("At most 256 effects can be fitted.", "最多可拟合 256 个效应。").into(); return; }
        self.effects = next; self.selected_effects.clear(); self.role_selection = None; self.error.clear();
    }
    fn cross(&mut self) {
        let selected = self.chosen();
        let mut terms = vec![];
        if self.selected_effects.is_empty() {
            // Cross of multiple source columns creates the joint interaction.
            if selected.len() >= 2 { terms.push(selected); }
        } else {
            for (i, effect) in self.effects.iter().enumerate() {
                if self.selected_effects.contains(&i) {
                    for col in &selected { let mut term = effect.clone(); term.push(col.clone()); terms.push(term); }
                }
            }
        }
        self.add_effects(terms);
    }
    fn macro_effects(&mut self, action: &str) {
        let cols = self.chosen();
        let mut terms = vec![];
        if action == "polynomial" {
            for c in &cols { for d in 1..=if self.continuous(c) {self.degree} else {1} { terms.push(vec![c.clone(); d]); } }
        } else {
            if matches!(action,"full"|"sorted") && cols.len()>6 {
                self.error=t("Full factorial models support at most six columns.","完全析因模型最多支持六列。").into();return;
            }
            if cols.len() > 12 { self.error = t("Select at most 12 columns for a factorial macro.", "析因宏最多选择 12 列。").into(); return; }
            for mask in 1usize..(1 << cols.len()) {
                let term: Vec<_> = cols.iter().enumerate().filter(|(i, _)| mask & (1 << i) != 0).map(|(_, c)| c.clone()).collect();
                let degree = if action == "degree" {self.degree} else {6};
                if term.len() <= degree { terms.push(term); }
            }
            if action == "sorted" { terms.sort_by_key(Vec::len); }
        }
        self.add_effects(terms);
    }
    pub fn request(&self, op: &str) -> Value {
        let attributes: Vec<_> = self.effects.iter().map(|e|self.restored_effects.iter().position(|old|old==e)
            .and_then(|i|self.attributes.get(i)).cloned().unwrap_or_else(||native!([]))).collect();
        let mut req = native!({"op":op,"table_generation":self.generation,"personality":self.personality,
            "y":self.y,"by":self.by,"effects":self.effects,"center_polynomials":self.center,"level":1.0-self.alpha,
            "effect_attributes":attributes,"press":self.press,"confidence_intervals":self.intervals,"emphasis":self.emphasis,"report_options":self.report_options,"save_setup":false,
            "language":if crate::i18n::current_locale() == crate::i18n::Locale::English {"en"} else {"zh-CN"}});
        if let Some(group) = self.random.first().filter(|_| self.personality == "standard_least_squares") {
            req["random_effect"] = native!(group.clone());
            req["no_intercept"] = native!(self.no_intercept);
            req["unbounded"] = native!(self.unbounded);
        }
        if self.personality != "standard_least_squares" {
            req["freq"] = native!(self.freq.clone());
            req["likelihood_ratio_tests"] = native!(self.likelihood_ratio_tests);
            req["wald_tests"] = native!(self.wald_tests);
            if self.is_survival() {
                if let Some(c) = self.censor.first() { req["censor"] = native!(c.clone()); }
                req["censor_code"] = native!(self.censor_code.clone());
                if self.personality == "parametric_survival" {
                    req["distribution"] = native!(self.distribution.clone());
                } else {
                    req["ties"] = native!(self.ties.clone());
                    req["risk_ratios"] = native!(self.risk_ratios);
                    req["baseline_survival"] = native!(self.baseline_survival);
                }
            } else if matches!(self.personality.as_str(), "nominal_logistic" | "ordinal_logistic") {
                req["odds_ratios"] = native!(self.odds_ratios);
            } else if self.personality == "stepwise" {
                req["direction"] = native!(self.step_direction.clone());
                req["criterion"] = native!(self.step_criterion.clone());
                req["rule"] = native!(self.step_rule.clone());
                req["p_enter"] = native!(self.p_enter.clone());
                req["p_leave"] = native!(self.p_leave.clone());
            } else if self.personality == "generalized_linear_model" {
                req["glm_distribution"] = native!(self.glm_distribution.clone());
                req["link"] = native!(self.link.clone());
                req["overdispersion"] = native!(self.overdispersion);
            }
        }
        req
    }
    fn remove(&mut self) {
        if let Some((role, i)) = self.role_selection.take() {
            let values = match role {
                FitRole::Y => &mut self.y,
                FitRole::Random => &mut self.random,
                FitRole::Freq => &mut self.freq,
                FitRole::Censor => &mut self.censor,
                FitRole::By => &mut self.by,
            };
            if i < values.len() { values.remove(i); }
        } else {
            self.effects = self.effects.iter().enumerate().filter(|(i, _)| !self.selected_effects.contains(i)).map(|(_, e)| e.clone()).collect();
            self.selected_effects.clear();
        }
    }
    fn triangle_menu(ui: &mut egui::Ui, id: &str, contents: impl FnOnce(&mut egui::Ui)) {
        ui.push_id(id, |ui| {
            let menu = ui.menu_button("  ", contents);
            let c = menu.response.rect.center();
            ui.painter().add(egui::Shape::convex_polygon(
                vec![c + egui::vec2(-4.0, -2.0), c + egui::vec2(4.0, -2.0), c + egui::vec2(0.0, 3.0)],
                egui::Color32::from_rgb(195, 45, 40), egui::Stroke::NONE,
            ));
        });
    }
    fn column_icon(ui: &mut egui::Ui, continuous: bool) {
        // Draw the modeling-type symbol instead of relying on a font's triangle glyph.
        let (rect, _) = ui.allocate_exact_size(egui::vec2(13.0, 17.0), egui::Sense::hover());
        if continuous {
            let r = rect.shrink2(egui::vec2(0.0, 2.0));
            ui.painter().add(egui::Shape::convex_polygon(
                vec![r.left_bottom(), r.right_top(), r.right_bottom()],
                egui::Color32::from_rgb(35, 155, 228), egui::Stroke::NONE,
            ));
        } else {
            for (x, h) in [(0.0, 8.0), (4.5, 13.0), (9.0, 10.0)] {
                ui.painter().rect_filled(egui::Rect::from_min_size(
                    egui::pos2(rect.left() + x, rect.bottom() - h - 2.0), egui::vec2(3.2, h)),
                    0.0, egui::Color32::from_rgb(215, 65, 55));
            }
        }
    }
    fn role_frame(ui: &egui::Ui) -> egui::Frame {
        egui::Frame::new().fill(ui.visuals().extreme_bg_color)
            .stroke(ui.visuals().widgets.inactive.bg_stroke)
            .inner_margin(egui::Margin::symmetric(4, 2))
    }
    fn role(&mut self, ui: &mut egui::Ui, role: FitRole, title: &str, selected: &[String], single: bool) {
        ui.horizontal_top(|ui| {
            if ui.add_enabled(!selected.is_empty(), egui::Button::new(title).min_size(egui::vec2(64.0, 24.0))).clicked() {
                let values = match role {
                    FitRole::Y => &mut self.y,
                    FitRole::Random => &mut self.random,
                    FitRole::Freq => &mut self.freq,
                    FitRole::Censor => &mut self.censor,
                    FitRole::By => &mut self.by,
                };
                if single {
                    values.clear();
                    if let Some(first) = selected.first() { values.push(first.clone()); }
                } else {
                    for n in selected { if !values.contains(n) { values.push(n.clone()); } }
                }
                self.selected.clear();
            }
            Self::role_frame(ui).show(ui, |ui| {
                ui.vertical(|ui| {
                ui.set_min_size(egui::vec2(172.0, if role == FitRole::Y {52.0} else {19.0}));
                let values = match role {
                    FitRole::Y => &self.y,
                    FitRole::Random => &self.random,
                    FitRole::Freq => &self.freq,
                    FitRole::Censor => &self.censor,
                    FitRole::By => &self.by,
                };
                if values.is_empty() { ui.label(egui::RichText::new(t("optional", "可选")).weak().italics()); }
                let mut remove = false;
                for (i, name) in values.iter().enumerate() {
                    let was_selected = self.role_selection == Some((role, i));
                    let c = self.columns.iter().find(|c| &c.name == name);
                    let r = ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 2.0;
                        Self::column_icon(ui, c.is_some_and(|c| c.continuous));
                        let label = egui::RichText::new(name);
                        ui.selectable_label(was_selected, if c.is_some_and(|c| c.formula) { label.italics() } else { label })
                    }).inner;
                    if r.clicked() { self.role_selection = Some((role, i)); self.selected_effects.clear(); }
                    if was_selected && r.double_clicked() { self.role_selection = Some((role, i)); remove = true; }
                }
                if remove { self.remove(); }
                });
            });
        });
    }
    fn disabled_role(ui: &mut egui::Ui, en: &str, zh: &str) {
        ui.horizontal_top(|ui| {
            ui.add_enabled(false, egui::Button::new(t(en, zh)).min_size(egui::vec2(64.0, 24.0)))
                .on_disabled_hover_text(t("This role is not yet supported in this launch window.", "此启动窗口暂未支持该角色。"));
            Self::role_frame(ui).show(ui, |ui| {
                ui.set_min_size(egui::vec2(172.0, 19.0));
                ui.label(egui::RichText::new(t("optional, numeric", "可选，数值")).weak().italics());
            });
        });
    }
    fn personality_label(id: &str) -> &'static str {
        match id {
            "stepwise" => t("Stepwise", "逐步"),
            "manova" => t("Manova", "多元方差分析"),
            "nominal_logistic" => t("Nominal Logistic", "名义型 Logistic"),
            "ordinal_logistic" => t("Ordinal Logistic", "有序型 Logistic"),
            "proportional_hazard" => t("Proportional Hazard", "比例风险"),
            "parametric_survival" => t("Parametric Survival", "参数生存"),
            "generalized_linear_model" => t("Generalized Linear Model", "广义线性模型"),
            _ => t("Standard Least Squares", "标准最小二乘法"),
        }
    }
    fn personality_ui(&mut self, ui: &mut egui::Ui) {
        ui.label(t("Personality:", "特质:"));
        let current = self.personality.clone();
        let mut next = None;
        egui::ComboBox::from_id_salt("fit_personality").width(192.0)
            .selected_text(Self::personality_label(&current))
            .show_ui(ui, |ui| {
                for id in ["standard_least_squares", "stepwise"] {
                    if ui.selectable_label(current == id, Self::personality_label(id)).clicked() {
                        next = Some(id); ui.close();
                    }
                }
                for (en, zh) in [
                    ("Generalized Regression", "广义回归"),
                    ("Mixed Model", "混合模型"), ("Generalized Linear Mixed Model", "广义线性混合模型"),
                ] {
                    ui.add_enabled(false, egui::Button::selectable(false, t(en, zh)))
                        .on_disabled_hover_text(t("This fitting personality is not yet implemented.", "此拟合特质尚未实现。"));
                }
                if ui.selectable_label(current == "manova", Self::personality_label("manova")).clicked() {
                    next = Some("manova"); ui.close();
                }
                ui.add_enabled(false, egui::Button::selectable(false, t("Loglinear Variance", "对数线性方差")))
                    .on_disabled_hover_text(t("This fitting personality is not yet implemented.", "此拟合特质尚未实现。"));
                ui.separator();
                for id in ["nominal_logistic", "ordinal_logistic"] {
                    if ui.selectable_label(current == id, Self::personality_label(id)).clicked() {
                        next = Some(id); ui.close();
                    }
                }
                ui.separator();
                for id in ["proportional_hazard", "parametric_survival", "generalized_linear_model"] {
                    if ui.selectable_label(current == id, Self::personality_label(id)).clicked() {
                        next = Some(id); ui.close();
                    }
                }
            });
        if let Some(id) = next { self.set_personality(id); }
        match self.personality.as_str() {
            "stepwise" => {
                let dir_label = |id: &str| match id {
                    "pruned_forward" => t("Pruned Forward Selection", "剪除向前选择"),
                    "backward" => t("Backward", "后退"),
                    "mixed" => t("Mixed", "混合"),
                    _ => t("Forward", "前进"),
                };
                let crit_label = |id: &str| match id {
                    "aicc" => t("Minimum AICc", "最小 AICc"),
                    "bic" => t("Minimum BIC", "最小 BIC"),
                    _ => t("P-value Threshold", "p 值阈值"),
                };
                let rule_label = |id: &str| match id {
                    "combine" => t("Combine", "合并"),
                    "restrict" => t("Restrict", "限制"),
                    "whole_effects" => t("Whole Effects", "整体效应"),
                    _ => t("No Rules", "无规则"),
                };
                ui.label(t("Stopping Rule:", "停止规则:"));
                egui::ComboBox::from_id_salt("fit_step_crit").width(192.0)
                    .selected_text(crit_label(&self.step_criterion)).show_ui(ui, |ui| {
                        for c in ["aicc", "bic", "pvalue"] {
                            ui.selectable_value(&mut self.step_criterion, c.into(), crit_label(c));
                        }
                    });
                ui.label(t("Direction:", "方向:"));
                egui::ComboBox::from_id_salt("fit_step_dir").width(192.0)
                    .selected_text(dir_label(&self.step_direction)).show_ui(ui, |ui| {
                        for d in ["forward", "pruned_forward", "backward", "mixed"] {
                            ui.selectable_value(&mut self.step_direction, d.into(), dir_label(d));
                        }
                    });
                ui.label(t("Rules:", "规则:"));
                egui::ComboBox::from_id_salt("fit_step_rule").width(192.0)
                    .selected_text(rule_label(&self.step_rule)).show_ui(ui, |ui| {
                        for r in ["combine", "restrict", "no_rules", "whole_effects"] {
                            ui.selectable_value(&mut self.step_rule, r.into(), rule_label(r));
                        }
                    });
                if self.step_criterion == "pvalue" {
                    ui.horizontal(|ui| {
                        ui.label(t("Prob to Enter:", "进入的概率:"));
                        ui.add(egui::TextEdit::singleline(&mut self.p_enter).desired_width(44.0));
                        ui.label(t("Prob to Leave:", "剔除的概率:"));
                        ui.add(egui::TextEdit::singleline(&mut self.p_leave).desired_width(44.0));
                    });
                }
            }
            "manova" => {
                ui.weak(t("Assign 2+ continuous Y columns.", "请指定 2 个及以上连续型 Y 列。"));
            }
            "standard_least_squares" if self.random.is_empty() => {
                ui.label(t("Emphasis", "重点"));
                let em_label = |id: &str| match id {
                    "effect_screening" => t("Effect Screening", "效应筛选"),
                    "minimal_report" => t("Minimal Report", "最小报表"),
                    _ => t("Effect Leverage", "效应杠杆率"),
                };
                egui::ComboBox::from_id_salt("fit_emphasis").width(192.0)
                    .selected_text(em_label(&self.emphasis)).show_ui(ui, |ui| {
                        for id in ["effect_leverage", "effect_screening", "minimal_report"] {
                            if ui.selectable_label(self.emphasis == id, em_label(id)).clicked() {
                                self.emphasis = id.into();
                                ui.close();
                            }
                        }
                    });
            }
            "parametric_survival" => {
                ui.label(t("Distribution:", "分布:"));
                egui::ComboBox::from_id_salt("fit_surv_dist").width(192.0)
                    .selected_text(&self.distribution).show_ui(ui, |ui| {
                        for (id, label) in [
                            ("weibull", "Weibull"), ("lognormal", "Lognormal"), ("exponential", "Exponential"),
                            ("frechet", "Frechet"), ("loglogistic", "Loglogistic"), ("normal", "Normal"),
                            ("sev", "SEV"), ("logistic", "Logistic"), ("lev", "LEV"),
                        ] {
                            if ui.selectable_label(self.distribution == id, label).clicked() {
                                self.distribution = id.into(); ui.close();
                            }
                        }
                    });
                ui.horizontal(|ui| {
                    ui.label(t("Censor Code:", "删失代码:"));
                    ui.add(egui::TextEdit::singleline(&mut self.censor_code).desired_width(70.0));
                });
                ui.checkbox(&mut self.likelihood_ratio_tests, t("Likelihood Ratio Tests", "似然比检验"));
                ui.checkbox(&mut self.wald_tests, t("Wald Tests", "Wald 检验"));
            }
            "proportional_hazard" => {
                ui.label(t("Ties Method:", "结值方法:"));
                egui::ComboBox::from_id_salt("fit_cox_ties").width(192.0)
                    .selected_text(if self.ties == "efron" { "Efron" } else { "Breslow" }).show_ui(ui, |ui| {
                        for (id, label) in [("breslow", "Breslow"), ("efron", "Efron")] {
                            if ui.selectable_label(self.ties == id, label).clicked() {
                                self.ties = id.into(); ui.close();
                            }
                        }
                    });
                ui.horizontal(|ui| {
                    ui.label(t("Censor Code:", "删失代码:"));
                    ui.add(egui::TextEdit::singleline(&mut self.censor_code).desired_width(70.0));
                });
                ui.checkbox(&mut self.risk_ratios, t("Risk Ratios", "风险比"));
                ui.checkbox(&mut self.baseline_survival, t("Baseline Survival", "基线生存"));
                ui.checkbox(&mut self.likelihood_ratio_tests, t("Likelihood Ratio Tests", "似然比检验"));
                ui.checkbox(&mut self.wald_tests, t("Wald Tests", "Wald 检验"));
            }
            "nominal_logistic" | "ordinal_logistic" => {
                ui.checkbox(&mut self.odds_ratios, t("Odds Ratios", "优势比"));
                ui.checkbox(&mut self.likelihood_ratio_tests, t("Likelihood Ratio Tests", "似然比检验"));
                ui.checkbox(&mut self.wald_tests, t("Wald Tests", "Wald 检验"));
            }
            "generalized_linear_model" => {
                ui.label(t("Distribution:", "分布:"));
                egui::ComboBox::from_id_salt("fit_glm_dist").width(192.0)
                    .selected_text(&self.glm_distribution).show_ui(ui, |ui| {
                        for (id, label) in [("normal", "Normal"), ("binomial", "Binomial"), ("poisson", "Poisson"), ("exponential", "Exponential")] {
                            if ui.selectable_label(self.glm_distribution == id, label).clicked() {
                                self.glm_distribution = id.into(); ui.close();
                            }
                        }
                    });
                ui.label(t("Link Function:", "连接函数:"));
                egui::ComboBox::from_id_salt("fit_glm_link").width(192.0)
                    .selected_text(&self.link).show_ui(ui, |ui| {
                        for (id, label) in [
                            ("auto", "Auto"), ("identity", "Identity"), ("logit", "Logit"), ("log", "Log"),
                            ("probit", "Probit"), ("reciprocal", "Reciprocal"), ("power", "Power"), ("cloglog", "Complementary Log-Log"),
                        ] {
                            if ui.selectable_label(self.link == id, label).clicked() {
                                self.link = id.into(); ui.close();
                            }
                        }
                    });
                ui.checkbox(&mut self.overdispersion, t("Overdispersion", "过离散"));
            }
            _ => {}
        }
    }
    pub fn show(&mut self, ctx: &egui::Context, snapshot: &Snapshot, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut request = None;
        let viewport = ctx.content_rect();
        egui::Window::new(t("Fit Model", "拟合模型")).id(egui::Id::new("fit_model_dialog"))
            .open(&mut open).fixed_pos(viewport.min + egui::vec2(1.0, 1.0))
            .fixed_size(egui::vec2((viewport.width()-18.0).max(300.0), (viewport.height()-42.0).max(250.0)))
            .frame(egui::Frame::new().fill(egui::Color32::from_gray(248)).inner_margin(8)
                .stroke(egui::Stroke::new(1.0_f32, egui::Color32::from_gray(205))))
            .resizable(false).collapsible(false).show(ctx, |ui| {
                request = self.show_ui(ui, ctx, snapshot, busy);
            });
        (request, open)
    }

    pub fn show_ui(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, snapshot: &Snapshot, busy: bool) -> Option<Value> {
        let mut request = None;
            let stale = self.generation != snapshot.table_generation;
            let enabled = self.loaded && !self.pending && !busy && !stale;
            let valid = !self.y.is_empty() && !self.effects.is_empty();
            egui::ScrollArea::both().id_salt("fit_model_surface").auto_shrink([false,false])
                .scroll_source(egui::scroll_area::ScrollSource {drag:false,..Default::default()}).show(ui, |ui| {
            ui.set_max_width(790.0);
            ui.add_enabled_ui(enabled, |ui| {
                ui.horizontal(|ui| {
                    Self::triangle_menu(ui, "model_specification", |ui| {
                        if self.random.is_empty() {
                            ui.checkbox(&mut self.center, t("Center Polynomials", "中心多项式"));
                        }
                        ui.menu_button(t("Set Alpha Level", "设置 Alpha 水平"), |ui| {
                            ui.add(egui::DragValue::new(&mut self.alpha).range(0.0001..=0.99).speed(0.01));
                        });
                        if ui.add_enabled(valid && snapshot.table_options["locked"] != true, egui::Button::new(t("Save to Data Table", "保存到数据表"))).clicked() {
                            request = Some(self.request("fit_model_save")); ui.close();
                        }
                    });
                    ui.strong(t("Model Specification", "模型规格"));
                });
                ui.separator();
                ui.horizontal_top(|ui| {
                    ui.vertical(|ui| {
                        ui.set_width(265.0); ui.label(t("Select Columns", "选择列"));
                        egui::Frame::group(ui.style()).show(ui, |ui| {
                            ui.set_width(251.0);
                            ui.horizontal(|ui| {
                                Self::triangle_menu(ui, "source_columns", |ui| {
                                    if ui.button(t("Select All", "全选")).clicked() {
                                        self.selected = self.columns.iter().filter(|c| {
                                            if self.case_sensitive {c.name.contains(&self.search)} else {c.name.to_lowercase().contains(&self.search.to_lowercase())}
                                        }).map(|c| c.name.clone()).collect(); ui.close();
                                    }
                                    if ui.button(t("Clear Selection", "清除选择")).clicked() {self.selected.clear();ui.close();}
                                });
                                ui.label(format!("{}{}", self.columns.len(), t(" Columns", "列")));
                            });
                            Self::role_frame(ui).show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    ui.spacing_mut().item_spacing.x = 2.0;
                                    ui.add(egui::TextEdit::singleline(&mut self.search)
                                        .id_salt("fit_column_search")
                                        .hint_text(t("Enter column name", "输入列名")).frame(false).desired_width(200.0));
                                    let (r, _) = ui.allocate_exact_size(egui::vec2(15.0, 17.0), egui::Sense::hover());
                                    let c = r.center() - egui::vec2(1.5, 1.5);
                                    let stroke = egui::Stroke::new(1.8_f32, ui.visuals().weak_text_color());
                                    ui.painter().circle_stroke(c, 4.0, stroke);
                                    ui.painter().line_segment([c+egui::vec2(-3.0,3.0),c+egui::vec2(-6.0,6.0)],stroke);
                                    ui.menu_button("⌄", |ui| {
                                        ui.checkbox(&mut self.case_sensitive, t("Match Case", "区分大小写"));
                                        if ui.button(t("Clear Search", "清除搜索")).clicked() {self.search.clear();ui.close();}
                                    });
                                });
                            });
                            let height = (ctx.content_rect().height()-270.0).clamp(230.0,360.0);
                            Self::role_frame(ui).show(ui, |ui| {
                                egui::ScrollArea::vertical().id_salt("fit_columns").max_height(height).auto_shrink([false,false]).scroll_source(egui::scroll_area::ScrollSource {drag:false,..Default::default()}).show(ui, |ui| {
                                    ui.set_min_width(232.0);
                                    for (i, column) in self.columns.iter().enumerate() {
                                        let name = &column.name;
                                        if !(if self.case_sensitive {name.contains(&self.search)} else {name.to_lowercase().contains(&self.search.to_lowercase())}) { continue; }
                                        ui.horizontal(|ui| {
                                            ui.spacing_mut().item_spacing.x = 2.0;
                                            Self::column_icon(ui, column.continuous);
                                            let label = egui::RichText::new(name);
                                            let r = ui.selectable_label(self.selected.contains(name), if column.formula {label.italics()} else {label});
                                            if r.clicked() {
                                                let m = ui.input(|i| i.modifiers);
                                                if m.shift { let a = self.column_anchor.unwrap_or(i); self.selected.extend(self.columns[a.min(i)..=a.max(i)].iter().map(|c|c.name.clone())); }
                                                else if m.command || m.ctrl { if !self.selected.remove(name) {self.selected.insert(name.clone());} self.column_anchor=Some(i); }
                                                else {self.selected=HashSet::from([name.clone()]);self.column_anchor=Some(i);}
                                            }
                                        });
                                    }
                                });
                            });
                        });
                    });
                    ui.vertical(|ui| {
                        ui.horizontal_top(|ui| {
                            ui.vertical(|ui| {
                                ui.label(t("Pick Role Variables", "选择角色变量"));
                                egui::Frame::group(ui.style()).show(ui, |ui| {
                                    let selected = self.chosen();
                                    let ys: Vec<_> = match self.personality.as_str() {
                                        "nominal_logistic" | "ordinal_logistic" => selected.clone(),
                                        "generalized_linear_model" => selected.iter().filter(|n| self.numeric(n)).cloned().collect(),
                                        _ => selected.iter().filter(|n| self.continuous(n)).cloned().collect(),
                                    };
                                    let single_y = !matches!(self.personality.as_str(), "standard_least_squares" | "manova");
                                    self.role(ui, FitRole::Y, "Y", &ys, single_y);
                                    if self.personality == "standard_least_squares" {
                                        self.role(ui, FitRole::Random, t("Random Effects", "随机效应"), &selected, true);
                                    }
                                    Self::disabled_role(ui, "Weight", "权重");
                                    if matches!(self.personality.as_str(), "standard_least_squares" | "manova" | "stepwise") {
                                        Self::disabled_role(ui, "Freq", "频数");
                                    } else {
                                        let nums: Vec<_> = selected.iter().filter(|n| self.numeric(n)).cloned().collect();
                                        self.role(ui, FitRole::Freq, t("Freq", "频数"), &nums, true);
                                    }
                                    if self.is_survival() {
                                        self.role(ui, FitRole::Censor, t("Censor", "删失"), &selected, true);
                                    } else {
                                        Self::disabled_role(ui, "Validation", "验证");
                                    }
                                    if self.random.is_empty() || !self.by.is_empty() {
                                        self.role(ui, FitRole::By, t("By", "依据"), &selected, false);
                                    }
                                });
                            });
                            ui.vertical(|ui| {
                                ui.set_width(200.0); self.personality_ui(ui);
                                if !self.random.is_empty() {
                                    ui.strong(t("Method: REML", "方法：REML"));
                                    ui.checkbox(&mut self.unbounded, t("Unbounded Variance Components", "无界方差分量"));
                                    ui.weak(t("One random intercept, equal group sizes and constant numeric factors per group.", "单随机截距，组内样本数相等，各数值因子在组内恒定。"));
                                }
                                ui.add_space(8.0);
                                ui.horizontal(|ui| {
                                    let _ = ui.button(t("Help", "帮助")).on_hover_text(t("Assign Y responses, construct model effects (Add / Cross / Macros), choose a Personality, and click Run.", "指定 Y 响应列，构造模型效应（添加/交叉/宏），选择特质后点击“运行”。"));
                                    if ui.add_enabled(valid,egui::Button::new(egui::RichText::new(t("Run", "运行")).color(egui::Color32::WHITE)).min_size(egui::vec2(60.0,24.0)).fill(egui::Color32::from_rgb(0,105,190))).clicked() {request=Some(self.request("fit_model_run"));}
                                });
                                ui.horizontal(|ui| {
                                    if ui.add_enabled(!self.recall.is_null(),egui::Button::new(t("Recall", "重新调用"))).clicked() {self.restore(&self.recall.clone());}
                                    ui.checkbox(&mut self.keep_open,t("Keep dialog open", "保持对话框打开"));
                                });
                                if ui.add_enabled(self.role_selection.is_some() || !self.selected_effects.is_empty(),egui::Button::new(t("Remove", "删除"))).clicked() {self.remove();}
                            });
                        });
                        ui.label(t("Construct Model Effects", "构造模型效应"));
                        egui::Frame::group(ui.style()).show(ui, |ui| {
                            ui.horizontal_top(|ui| {
                                ui.vertical(|ui| {
                                    ui.set_width(105.0);
                                    let chosen = self.chosen();
                                    let eligible = !chosen.is_empty() && chosen.iter().all(|n|!self.y.contains(n) && !self.by.contains(n) && !self.random.contains(n));
                                    let btn = |label|egui::Button::new(label).min_size(egui::vec2(100.0,24.0));
                                    if ui.add_enabled(eligible,btn(t("Add","添加"))).clicked() {self.add_effects(chosen.iter().map(|c|vec![c.clone()]).collect());}
                                    if ui.add_enabled(eligible && (chosen.len()>=2 || !self.selected_effects.is_empty()),btn(t("Cross","交叉"))).clicked() {self.cross();}
                                    ui.add_enabled(false,btn(t("Nest","嵌套")))
                                        .on_disabled_hover_text(t("Nested effects are not yet supported.","暂未支持嵌套效应。"));
                                    ui.add_enabled_ui(eligible, |ui| {ui.menu_button(t("Macros","宏"), |ui| {
                                        for (action,en,zh) in [("full","Full Factorial","完全析因"),("degree","Factorial to Degree","析因次数"),("sorted","Factorial Sorted","析因排序")] {
                                            if ui.button(t(en,zh)).clicked() {self.macro_effects(action);ui.close();}
                                        }
                                        ui.add_enabled(false,egui::Button::new(t("Response Surface","响应曲面"))).on_disabled_hover_text(t("Response surface attributes and curvature reports are not yet supported.","响应曲面特性及曲率报告尚未实现。"));
                                        ui.add_enabled(false,egui::Button::new(t("Mixture Response Surface","混料响应曲面")));
                                        if ui.add_enabled(!self.random.is_empty(), egui::Button::new(t("Mixture × Process", "混料 × 工艺"))).clicked() {
                                            let components: Vec<_> = chosen.iter().map(|name| self.columns.iter().any(|col| col.name == *name && col.mixture)).collect();
                                            if components.iter().filter(|&&mix| mix).count() < 2 || chosen.iter().any(|name| !self.continuous(name)) {
                                                self.error = t("Select two or more mixture components and optional continuous process factors.", "请选择至少两个混料组分，可同时选择连续工艺因子。").into();
                                            } else {
                                                let terms = crate::custom_design::mixture_process_terms(&components).into_iter()
                                                    .map(|indices| indices.into_iter().map(|index| chosen[index].clone()).collect()).collect();
                                                self.add_effects(terms);
                                                if self.error.is_empty() { self.no_intercept = true; }
                                            }
                                            ui.close();
                                        }
                                        if ui.button(t("Polynomial to Degree","多项式次数")).clicked() {self.macro_effects("polynomial");ui.close();}
                                    });});
                                    ui.horizontal(|ui| {ui.label(t("Degree","次数"));ui.add(egui::DragValue::new(&mut self.degree).range(1..=6));});
                                    ui.horizontal(|ui| {
                                        ui.label(t("Attributes","特性"));
                                        Self::triangle_menu(ui, "effect_attributes", |ui| {
                                            for (en,zh) in [
                                                ("Response Surface Effect","响应曲面效应"),("LogVariance Effect","对数方差效应"),
                                                ("Excluded Effect","排除效应"),("Knotted Spline Effect","纽结样条效应"),
                                            ] {
                                                ui.add_enabled(false,egui::Button::new(t(en,zh)))
                                                    .on_disabled_hover_text(t("Effect attributes are not yet supported.","暂未支持效应特性。"));
                                            }
                                        });
                                    });
                                    ui.horizontal(|ui| {
                                        ui.label(t("Transform","变换"));
                                        Self::triangle_menu(ui, "effect_transforms", |ui| {
                                            ui.add_enabled(false,egui::Button::new(t("Log","对数")));
                                            ui.add_enabled(false,egui::Button::new(t("Sqrt","平方根")));
                                            ui.separator();
                                            ui.label(t("Create the transformed column with Formula, then assign it here.","先通过“公式”创建变换列，再在此分配。"));
                                        });
                                    });
                                    ui.add_enabled(!self.random.is_empty(),egui::Checkbox::new(&mut self.no_intercept,t("No Intercept","无截距")))
                                        .on_disabled_hover_text(t("Assign a random effect to use REML.","请指定随机效应以使用 REML。"));
                                });
                                egui::Frame::group(ui.style()).fill(ui.visuals().extreme_bg_color).show(ui, |ui| {
                                    ui.vertical(|ui| {
                                    let height=(ctx.content_rect().height()-440.0).clamp(180.0,202.0);
                                    egui::ScrollArea::both().id_salt("fit_effects").max_width(365.0).max_height(height).auto_shrink([false,false]).scroll_source(egui::scroll_area::ScrollSource {drag:false,..Default::default()}).show(ui, |ui| {
                                        ui.set_min_size(egui::vec2(365.0,height));
                                        let mut remove = false;
                                        for (i,e) in self.effects.iter().enumerate() {
                                            let was_selected=self.selected_effects.contains(&i);
                                            let r=ui.selectable_label(was_selected,e.join(" * "));
                                            if r.clicked() {
                                                self.role_selection=None;let m=ui.input(|i|i.modifiers);
                                                if m.shift {let a=self.effect_anchor.unwrap_or(i);self.selected_effects.extend(a.min(i)..=a.max(i));}
                                                else if m.command || m.ctrl {if !self.selected_effects.remove(&i) {self.selected_effects.insert(i);}self.effect_anchor=Some(i);}
                                                else {self.selected_effects=HashSet::from([i]);self.effect_anchor=Some(i);}
                                            }
                                            if was_selected && r.double_clicked() {self.selected_effects=HashSet::from([i]);remove=true;}
                                        }
                                        if remove {self.remove();}
                                    });
                                    });
                                });
                            });
                        });
                    });
                });
                if !ui.ctx().wants_keyboard_input() && ui.input(|i|i.key_pressed(egui::Key::Delete) || i.key_pressed(egui::Key::Backspace)) {self.remove();}
            });
            if stale {ui.colored_label(egui::Color32::DARK_RED,t("The table changed. Reopen Fit Model.","数据表已更换，请重新打开拟合模型。"));}
            if !self.error.is_empty() {ui.colored_label(egui::Color32::DARK_RED,&self.error);}
            if self.pending {ui.label(t("Working…","正在处理…"));}
            });
        if request.is_some() {self.pending=true;self.error.clear();}
        request
    }
}
