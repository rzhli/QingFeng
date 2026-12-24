//! Dedicated Bayesian Optimization Platform UI:
//! - Launch Dialog (Y Responses, X Factors of any modeling type, Iteration,
//!   Correlation Kernels, Auto Batch, Minimum RSquare, Candidate Set Size,
//!   Include Non-Conforming, External Candidate Set Table).
//! - Interactive Tabbed Report Window:
//!   * Batch Selection (Current Batch + Make Table Options, Batch Customizer
//!     with 6 acquisition functions & interactive tradeoff scatter plot,
//!     Candidate Set viewer/loader + Hit-and-Run Constrained Candidate Generator).
//!   * Current Model (Replicate alerts, Optimization Progress plot, Model
//!     Diagnostics Summary, Interactive GP Prediction Profiler with 95% CI).
//!   * Per-Response Model Tabs (LOO Actual vs Predicted plot, Model Summary,
//!     Factor Sensitivity & Theta table with inline bars).

use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;
use std::collections::BTreeMap;

// ---------------------------------------------------------------------------
// 1. Launch Dialog
// ---------------------------------------------------------------------------

pub struct BayesOptLaunchDialog {
    pub selected_col: Option<String>,
    pub y_cols: Vec<String>,
    pub x_cols: Vec<String>,
    pub iter_col: String,
    pub cont_kernel: String,
    pub nom_kernel: String,
    pub ord_kernel: String,
    pub auto_batch: bool,
    pub batch_size: i32,
    pub min_r2: String,
    pub candidate_size: i32,
    pub include_nonconforming: bool,
    pub candidate_path: String,
    pub seed: i32,
    pub open_simulator_requested: bool,
    pub browse_candidate_requested: bool,
}

impl BayesOptLaunchDialog {
    pub fn new(snapshot: &Snapshot) -> Self {
        let mut y_cols = Vec::new();
        let mut x_cols = Vec::new();
        let mut iter_col = String::new();
        for c in &snapshot.columns {
            let props = &snapshot.column_options["properties"][c.name.as_str()];
            let has_rl = props
                .as_array()
                .is_some_and(|a| a.iter().any(|v| v.as_str() == Some("response_limits")));
            let has_dr = props
                .as_array()
                .is_some_and(|a| a.iter().any(|v| v.as_str() == Some("design_role")));
            let is_formula = snapshot.column_options["formula_columns"][c.name.as_str()] == true;
            if c.name == "Iteration" {
                iter_col = c.name.clone();
            } else if c.name == "Reason Added"
                || c.name == "Desirability"
                || c.name.starts_with("Pred ")
                || c.name.starts_with("Predicted ")
                || is_formula
            {
                continue;
            } else if has_rl && c.kind == "continuous" {
                y_cols.push(c.name.clone());
            } else if has_dr {
                x_cols.push(c.name.clone());
            }
        }
        Self {
            selected_col: snapshot.columns.first().map(|c| c.name.clone()),
            y_cols,
            x_cols,
            iter_col,
            cont_kernel: "Matern 5/2".into(),
            nom_kernel: "Equal Correlations".into(),
            ord_kernel: "Equal Correlations".into(),
            auto_batch: true,
            batch_size: 4,
            min_r2: "0.25".into(),
            candidate_size: 3000,
            include_nonconforming: false,
            candidate_path: String::new(),
            seed: 42,
            open_simulator_requested: false,
            browse_candidate_requested: false,
        }
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;

        egui::Window::new(t("Bayesian Optimization", "贝叶斯优化"))
            .id(egui::Id::new("bayesopt_launch_window"))
            .open(&mut open)
            .default_size([760.0, 520.0])
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, snapshot, busy);
                request = r;
                keep = k;
            });

        (request, open && keep)
    }

    pub fn show_ui(
        &mut self,
        ui: &mut egui::Ui,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        self.open_simulator_requested = false;
        self.browse_candidate_requested = false;

        ui.add_enabled_ui(!busy, |ui| {
                    ui.horizontal_top(|ui| {
                        // Left: Column picker
                        ui.vertical(|ui| {
                            ui.strong(t("Select Columns", "选择列"));
                            egui::ScrollArea::vertical()
                                .id_salt("bo_launch_cols")
                                .max_height(330.0)
                                .min_scrolled_width(210.0)
                                .show(ui, |ui| {
                                    for c in &snapshot.columns {
                                        let badge = match c.modeling.as_str() {
                                            "Continuous" => "[C]",
                                            "Ordinal" => "[O]",
                                            _ => "[N]",
                                        };
                                        let label = format!("{badge} {}", c.name);
                                        let sel = self.selected_col.as_deref() == Some(c.name.as_str());
                                        if ui.selectable_label(sel, label).clicked() {
                                            self.selected_col = Some(c.name.clone());
                                        }
                                    }
                                });
                        });

                        ui.separator();

                        // Middle: Role assignment
                        ui.vertical(|ui| {
                            ui.strong(t("Cast Selected Columns into Roles", "将所选列指定到角色"));
                            ui.horizontal(|ui| {
                                if ui.button(t("Y, Responses", "Y，响应")).clicked() {
                                    if let Some(c) = &self.selected_col {
                                        if snapshot.columns.iter().any(|col| col.name == *c && col.kind == "continuous")
                                            && !self.y_cols.contains(c)
                                        {
                                            self.y_cols.push(c.clone());
                                        }
                                    }
                                }
                                if ui.button(t("X, Factors", "X，因子")).clicked() {
                                    if let Some(c) = &self.selected_col {
                                        if !self.x_cols.contains(c) {
                                            self.x_cols.push(c.clone());
                                        }
                                    }
                                }
                                if ui.button(t("Iteration", "迭代列")).clicked() {
                                    if let Some(c) = &self.selected_col {
                                        self.iter_col = c.clone();
                                    }
                                }
                            });
                            ui.add_space(4.0);
                            role_box(ui, t("Y, Responses (Continuous)", "Y，响应（连续）"), &mut self.y_cols, 76.0);
                            ui.add_space(4.0);
                            role_box(ui, t("X, Factors (Continuous / Mixture / Categorical)", "X，因子（连续 / 混料 / 分类）"), &mut self.x_cols, 132.0);
                            ui.add_space(4.0);
                            ui.horizontal(|ui| {
                                ui.label(t("Iteration (optional):", "迭代列（可选）:"));
                                ui.add(egui::TextEdit::singleline(&mut self.iter_col).desired_width(140.0));
                                if !self.iter_col.is_empty() && ui.small_button("×").clicked() {
                                    self.iter_col.clear();
                                }
                            });
                        });

                        ui.separator();

                        // Right: Model & Batch options
                        ui.vertical(|ui| {
                            ui.strong(t("Model & Batch Options", "模型与批量选项"));
                            egui::Grid::new("bo_launch_opts")
                                .num_columns(2)
                                .spacing([8.0, 5.0])
                                .show(ui, |ui| {
                                    ui.label(t("Continuous Kernel:", "连续核函数:"));
                                    egui::ComboBox::from_id_salt("bo_ck")
                                        .selected_text(&self.cont_kernel)
                                        .width(155.0)
                                        .show_ui(ui, |ui| {
                                            for k in ["Matern 5/2", "Matern 3/2", "Gaussian", "Exponential", "Cubic"] {
                                                ui.selectable_value(&mut self.cont_kernel, k.into(), k);
                                            }
                                        });
                                    ui.end_row();

                                    ui.label(t("Nominal Kernel:", "名义核函数:"));
                                    egui::ComboBox::from_id_salt("bo_nk")
                                        .selected_text(&self.nom_kernel)
                                        .width(155.0)
                                        .show_ui(ui, |ui| {
                                            for k in ["Equal Correlations", "All Pairwise Correlations"] {
                                                ui.selectable_value(&mut self.nom_kernel, k.into(), k);
                                            }
                                        });
                                    ui.end_row();

                                    ui.label(t("Ordinal Kernel:", "有序核函数:"));
                                    egui::ComboBox::from_id_salt("bo_ok")
                                        .selected_text(&self.ord_kernel)
                                        .width(155.0)
                                        .show_ui(ui, |ui| {
                                            for k in ["Equal Correlations", "Gaussian", "All Pairwise Correlations"] {
                                                ui.selectable_value(&mut self.ord_kernel, k.into(), k);
                                            }
                                        });
                                    ui.end_row();

                                    ui.label(t("Batch Size:", "批量大小:"));
                                    ui.add(egui::DragValue::new(&mut self.batch_size).range(1..=50));
                                    ui.end_row();

                                    ui.label(t("Min RSquare:", "最小 R² 阈值:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.min_r2).desired_width(72.0));
                                    ui.end_row();

                                    ui.label(t("Candidate Size:", "候选集规模:"));
                                    ui.add(egui::DragValue::new(&mut self.candidate_size).range(100..=20000).speed(100));
                                    ui.end_row();

                                    ui.label(t("Random Seed:", "随机种子:"));
                                    ui.add(egui::DragValue::new(&mut self.seed).range(0..=999999));
                                    ui.end_row();
                                });
                            ui.add_space(4.0);
                            ui.checkbox(
                                &mut self.auto_batch,
                                t("Automatically Generate a Batch", "自动生成下一批实验"),
                            );
                            ui.checkbox(
                                &mut self.include_nonconforming,
                                t("Include Runs that Do Not Conform to Constraints", "包含不符合约束的运行"),
                            );
                            ui.add_space(6.0);
                            ui.label(t("Candidate Set File (optional):", "外部候选集文件（可选）:"));
                            ui.horizontal(|ui| {
                                ui.add(
                                    egui::TextEdit::singleline(&mut self.candidate_path)
                                        .hint_text(t("Leave blank to auto-generate", "留空则自动生成"))
                                        .desired_width(155.0),
                                );
                                if ui.button(t("Browse...", "浏览...")).clicked() {
                                    self.browse_candidate_requested = true;
                                }
                            });
                        });
                    });

                    ui.separator();
                    ui.horizontal(|ui| {
                        let valid = !self.y_cols.is_empty() && !self.x_cols.is_empty();
                        if ui
                            .add_enabled(valid, egui::Button::new(t("OK", "确定")).min_size(egui::vec2(84.0, 28.0)))
                            .clicked()
                        {
                            let min_r2_val: f64 = self.min_r2.trim().parse().unwrap_or(0.25);
                            request = Some(native!({
                                "op": "bo_launch",
                                "y": self.y_cols.clone(),
                                "x": self.x_cols.clone(),
                                "iteration": self.iter_col.clone(),
                                "cont_kernel": self.cont_kernel.clone(),
                                "nom_kernel": self.nom_kernel.clone(),
                                "ord_kernel": self.ord_kernel.clone(),
                                "auto_batch": self.auto_batch,
                                "batch_size": self.batch_size,
                                "min_r2": min_r2_val,
                                "candidate_size": self.candidate_size,
                                "include_nonconforming": self.include_nonconforming,
                                "candidate_path": self.candidate_path.clone(),
                                "seed": self.seed,
                            }));
                            close = true;
                        }
                        if ui.button(t("Remove All", "清空角色")).clicked() {
                            self.y_cols.clear();
                            self.x_cols.clear();
                            self.iter_col.clear();
                        }
                        if ui.button(t("Cancel", "取消")).clicked() {
                            close = true;
                        }
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.button(t("Open Bayes Opt Simulator...", "打开贝叶斯优化模拟器...")).clicked() {
                                self.open_simulator_requested = true;
                                close = true;
                            }
                        });
                    });
                });

        (request, !close)
    }
}

fn role_box(ui: &mut egui::Ui, label: &str, items: &mut Vec<String>, height: f32) {
    ui.label(egui::RichText::new(label).strong().size(12.0));
    egui::Frame::group(ui.style())
        .fill(egui::Color32::WHITE)
        .show(ui, |ui| {
            egui::ScrollArea::vertical()
                .id_salt(label)
                .max_height(height)
                .min_scrolled_width(210.0)
                .show(ui, |ui| {
                    let mut remove_idx = None;
                    for (idx, item) in items.iter().enumerate() {
                        ui.horizontal(|ui| {
                            ui.label(item);
                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                if ui.small_button("×").clicked() {
                                    remove_idx = Some(idx);
                                }
                            });
                        });
                    }
                    if let Some(i) = remove_idx {
                        items.remove(i);
                    }
                    if items.is_empty() {
                        ui.weak(t("(empty)", "（空）"));
                    }
                });
        });
}

// ---------------------------------------------------------------------------
// 2. Hit-and-Run Constrained Candidate Generator Popup
// ---------------------------------------------------------------------------

#[derive(Clone)]
struct ConstrainedVarRow {
    name: String,
    low: String,
    high: String,
    group: i32,
}

#[derive(Clone)]
struct ConstrainedLinRow {
    coeffs: Vec<String>,
    sense: String, // "=", "<=", ">="
    rhs: String,
}

pub struct ConstrainedCandDialog {
    pub open: bool,
    pub n_points: i32,
    pub warmup: i32,
    pub stride: i32,
    pub seed: i32,
    vars: Vec<ConstrainedVarRow>,
    cat_vars: Vec<(String, Vec<String>)>,
    constraints: Vec<ConstrainedLinRow>,
    card_bounds: Vec<(i32, i32)>, // per group 1..K: (LC, UC)
    pub error: String,
}

impl ConstrainedCandDialog {
    pub fn from_bo(bo: &Value) -> Self {
        let mut vars = Vec::new();
        let mut cat_vars = Vec::new();
        let mut mix_indices = Vec::new();
        if let Some(arr) = bo["factors"].as_array() {
            for f in arr {
                let name = f["name"].as_str().unwrap_or("").to_owned();
                let kind = f["kind"].as_str().unwrap_or("continuous");
                if kind == "continuous" || kind == "mixture" {
                    let lo = f["low"].as_f64().unwrap_or(0.0);
                    let hi = f["high"].as_f64().unwrap_or(1.0);
                    let mg = f["mixture_group"].as_i64().unwrap_or(0) as i32;
                    if kind == "mixture" {
                        mix_indices.push(vars.len());
                    }
                    vars.push(ConstrainedVarRow {
                        name,
                        low: format!("{lo:.6}").trim_end_matches('0').trim_end_matches('.').to_owned(),
                        high: format!("{hi:.6}").trim_end_matches('0').trim_end_matches('.').to_owned(),
                        group: if mg > 0 { mg } else { 0 },
                    });
                } else {
                    let levels = f["levels"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(|v| v.as_str().map(str::to_owned))
                        .collect();
                    cat_vars.push((name, levels));
                }
            }
        }
        let d = vars.len();
        let mut constraints = Vec::new();
        if mix_indices.len() >= 2 {
            let mut coeffs = vec!["0".to_owned(); d];
            for &idx in &mix_indices {
                coeffs[idx] = "1".to_owned();
            }
            constraints.push(ConstrainedLinRow {
                coeffs,
                sense: "=".into(),
                rhs: "1".into(),
            });
        }
        let max_g = vars.iter().map(|v| v.group).max().unwrap_or(0).max(0) as usize;
        let mut card_bounds = Vec::new();
        for g in 1..=max_g {
            let cnt = vars.iter().filter(|v| v.group == g as i32).count() as i32;
            card_bounds.push((1.min(cnt), cnt.max(1)));
        }
        Self {
            open: true,
            n_points: 5000,
            warmup: 40,
            stride: 20,
            seed: 42,
            vars,
            cat_vars,
            constraints,
            card_bounds,
            error: String::new(),
        }
    }

    fn show(&mut self, ctx: &egui::Context, bo_id: &str, busy: bool) -> Option<Value> {
        if !self.open {
            return None;
        }
        let mut request = None;
        let mut still_open = self.open;
        let mut close_clicked = false;
        egui::Window::new(t("Generate Constrained Candidate Set (Hit-and-Run)", "生成复杂约束候选集（Hit-and-Run 采样）"))
            .id(egui::Id::new("bo_constrained_cand_window"))
            .open(&mut still_open)
            .default_size([720.0, 500.0])
            .resizable(true)
            .show(ctx, |ui| {
                ui.add_enabled_ui(!busy, |ui| {
                    ui.horizontal(|ui| {
                        ui.label(t("Points:", "点数:"));
                        ui.add(egui::DragValue::new(&mut self.n_points).range(50..=50000).speed(100));
                        ui.label(t("Warmup:", "预热步:"));
                        ui.add(egui::DragValue::new(&mut self.warmup).range(1..=500));
                        ui.label(t("Stride:", "步长:"));
                        ui.add(egui::DragValue::new(&mut self.stride).range(1..=200));
                        ui.label(t("Seed:", "种子:"));
                        ui.add(egui::DragValue::new(&mut self.seed).range(0..=999999));
                    });
                    ui.separator();

                    ui.strong(t("Numeric Factor Bounds & Cardinality Subgroups (0 = unconstrained)", "数值因子边界与基数子组（0 = 无基数约束）"));
                    egui::ScrollArea::vertical()
                        .id_salt("bo_hr_vars")
                        .max_height(160.0)
                        .show(ui, |ui| {
                            egui::Grid::new("bo_hr_vars_grid").striped(true).spacing([10.0, 4.0]).show(ui, |ui| {
                                ui.strong(t("Factor", "因子"));
                                ui.strong(t("Lower (L)", "下界 L"));
                                ui.strong(t("Upper (U)", "上界 U"));
                                ui.strong(t("Subgroup (G)", "子组编号 G"));
                                ui.end_row();
                                for v in &mut self.vars {
                                    ui.label(&v.name);
                                    ui.add(egui::TextEdit::singleline(&mut v.low).desired_width(80.0));
                                    ui.add(egui::TextEdit::singleline(&mut v.high).desired_width(80.0));
                                    ui.add(egui::DragValue::new(&mut v.group).range(0..=6));
                                    ui.end_row();
                                }
                            });
                        });

                    // Sync cardinality bounds to active groups 1..max_g
                    let max_g = self.vars.iter().map(|v| v.group).max().unwrap_or(0).max(0) as usize;
                    while self.card_bounds.len() < max_g {
                        let g = (self.card_bounds.len() + 1) as i32;
                        let cnt = self.vars.iter().filter(|v| v.group == g).count().max(1) as i32;
                        self.card_bounds.push((1, cnt));
                    }
                    self.card_bounds.truncate(max_g);
                    if max_g > 0 {
                        ui.add_space(4.0);
                        ui.strong(t("Subgroup Cardinality Limits (Min / Max Active Components)", "子组基数限制（最少 / 最多活跃组分个数）"));
                        ui.horizontal_wrapped(|ui| {
                            for g in 0..max_g {
                                let cnt = self.vars.iter().filter(|v| v.group == (g + 1) as i32).count().max(1) as i32;
                                ui.label(format!("G{}:", g + 1));
                                ui.add(egui::DragValue::new(&mut self.card_bounds[g].0).range(0..=cnt).prefix("LC="));
                                ui.add(egui::DragValue::new(&mut self.card_bounds[g].1).range(1..=cnt).prefix("UC="));
                                if self.card_bounds[g].0 > self.card_bounds[g].1 {
                                    self.card_bounds[g].0 = self.card_bounds[g].1;
                                }
                            }
                        });
                    }

                    ui.separator();
                    ui.horizontal(|ui| {
                        ui.strong(t("Linear Constraints (Ax = b, Ax <= b, Ax >= b)", "线性约束（Ax = b, Ax <= b, Ax >= b）"));
                        if ui.small_button(t("+ Add Constraint", "+ 添加约束")).clicked() {
                            self.constraints.push(ConstrainedLinRow {
                                coeffs: vec!["0".to_owned(); self.vars.len()],
                                sense: "=".into(),
                                rhs: "100".into(),
                            });
                        }
                    });
                    let mut remove_con = None;
                    egui::ScrollArea::horizontal().id_salt("bo_hr_cons").max_height(130.0).show(ui, |ui| {
                        egui::Grid::new("bo_hr_cons_grid").striped(true).spacing([6.0, 4.0]).show(ui, |ui| {
                            for v in &self.vars {
                                ui.small(&v.name);
                            }
                            ui.small(t("Op", "符号"));
                            ui.small("RHS");
                            ui.small("");
                            ui.end_row();
                            for (ci, con) in self.constraints.iter_mut().enumerate() {
                                if con.coeffs.len() < self.vars.len() {
                                    con.coeffs.resize(self.vars.len(), "0".into());
                                }
                                for coeff in &mut con.coeffs {
                                    ui.add(egui::TextEdit::singleline(coeff).desired_width(46.0));
                                }
                                egui::ComboBox::from_id_salt(format!("bo_hr_op_{ci}"))
                                    .selected_text(&con.sense)
                                    .width(48.0)
                                    .show_ui(ui, |ui| {
                                        for op in ["=", "<=", ">="] {
                                            ui.selectable_value(&mut con.sense, op.into(), op);
                                        }
                                    });
                                ui.add(egui::TextEdit::singleline(&mut con.rhs).desired_width(60.0));
                                if ui.small_button("×").clicked() {
                                    remove_con = Some(ci);
                                }
                                ui.end_row();
                            }
                        });
                    });
                    if let Some(ci) = remove_con {
                        self.constraints.remove(ci);
                    }

                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::from_rgb(190, 35, 35), &self.error);
                    }
                    ui.separator();
                    ui.horizontal(|ui| {
                        if ui.button(t("Generate & Attach to BO", "生成并载入当前 BO")).clicked() {
                            match self.build_request(Some(bo_id)) {
                                Ok(req) => {
                                    self.error.clear();
                                    request = Some(req);
                                    close_clicked = true;
                                }
                                Err(e) => self.error = e,
                            }
                        }
                        if ui.button(t("Generate as New Data Table", "生成为新数据表")).clicked() {
                            match self.build_request(None) {
                                Ok(req) => {
                                    self.error.clear();
                                    request = Some(req);
                                    close_clicked = true;
                                }
                                Err(e) => self.error = e,
                            }
                        }
                        if ui.button(t("Close", "关闭")).clicked() {
                            close_clicked = true;
                        }
                    });
                });
            });
        self.open = still_open && !close_clicked;
        request
    }

    fn build_request(&self, attach_bo_id: Option<&str>) -> Result<Value, String> {
        let mut names = Vec::new();
        let mut lows = Vec::new();
        let mut highs = Vec::new();
        let mut groups = Vec::new();
        for v in &self.vars {
            let lo: f64 = v.low.trim().parse().map_err(|_| format!("Invalid lower bound for {}", v.name))?;
            let hi: f64 = v.high.trim().parse().map_err(|_| format!("Invalid upper bound for {}", v.name))?;
            if lo > hi {
                return Err(format!("Lower bound > upper bound for {}", v.name));
            }
            names.push(v.name.clone());
            lows.push(lo);
            highs.push(hi);
            groups.push(v.group);
        }
        // Order constraints: eq first, then le, then ge
        let mut eq_rows = Vec::new();
        let mut le_rows = Vec::new();
        let mut ge_rows = Vec::new();
        for con in &self.constraints {
            let mut row = Vec::with_capacity(self.vars.len());
            for (j, cs) in con.coeffs.iter().enumerate() {
                let c: f64 = cs.trim().parse().map_err(|_| format!("Invalid coefficient for {}", self.vars[j].name))?;
                row.push(c);
            }
            let rhs: f64 = con.rhs.trim().parse().map_err(|_| "Invalid constraint RHS".to_owned())?;
            match con.sense.as_str() {
                "=" => eq_rows.push((row, rhs)),
                "<=" => le_rows.push((row, rhs)),
                _ => ge_rows.push((row, rhs)),
            }
        }
        let neq = eq_rows.len();
        let nle = le_rows.len();
        let nge = ge_rows.len();
        let mut a_mat = Vec::new();
        let mut b_vec = Vec::new();
        for (r, rhs) in eq_rows.into_iter().chain(le_rows).chain(ge_rows) {
            a_mat.push(r);
            b_vec.push(rhs);
        }
        let lc: Vec<i32> = self.card_bounds.iter().map(|p| p.0).collect();
        let uc: Vec<i32> = self.card_bounds.iter().map(|p| p.1).collect();
        let cats: Vec<Value> = self
            .cat_vars
            .iter()
            .map(|(nm, lvs)| native!({"name": nm.clone(), "levels": lvs.clone()}))
            .collect();
        Ok(native!({
            "op": "bo_generate_constrained",
            "n_points": self.n_points,
            "warmup": self.warmup,
            "stride": self.stride,
            "seed": self.seed,
            "names": names,
            "L": lows,
            "U": highs,
            "A": a_mat,
            "b": b_vec,
            "neq": neq,
            "nle": nle,
            "nge": nge,
            "groups": groups,
            "lower_card": lc,
            "upper_card": uc,
            "categoricals": cats,
            "attach_bo_id": attach_bo_id.unwrap_or(""),
        }))
    }
}

// ---------------------------------------------------------------------------
// 3. Interactive Tabbed Report Window
// ---------------------------------------------------------------------------

#[derive(Clone, PartialEq, Eq)]
enum BoTab {
    BatchSelection,
    CurrentModel,
    Response(usize),
}

pub struct BayesOptPlatformWindow {
    pub bo: Value,
    tab: BoTab,
    // Batch controls
    batch_size: i32,
    min_r2_text: String,
    augmentation_method: String,
    include_nonconforming: bool,
    // Customizer controls
    custom_criterion: String,
    ucb_eta_text: String,
    scatter_x: String,
    scatter_y: String,
    show_aug_profilers: bool,
    // Candidate controls
    cand_path_input: String,
    cand_size_input: i32,
    sort_by: String,
    // Export / Make Table options
    export_location: String, // "append" or "new_table"
    export_randomize: bool,
    export_include_cand_idx: bool,
    export_include_reason: bool,
    export_include_pred_y: bool,
    export_include_pred_sd: bool,
    export_save_desirability: bool,
    export_save_script: bool,
    // Collapsible states
    open_current_batch: bool,
    open_customizer: bool,
    open_candidates: bool,
    // Profiler editable states
    profiler_settings: BTreeMap<String, Value>,
    customizer_settings: BTreeMap<String, Value>,
    // Sub-dialogs & cross-window signals
    constrained_dialog: Option<ConstrainedCandDialog>,
    pub browse_candidate_requested: bool,
    pub open_launch_requested: bool,
    pub open_simulator_requested: bool,
    pub status: String,
    pub error: String,
}

impl BayesOptPlatformWindow {
    pub fn from_payload(bo: Value) -> Self {
        let batch_size = bo["batch_size"].as_i64().unwrap_or(4).clamp(1, 50) as i32;
        let min_r2 = bo["min_r2"].as_f64().unwrap_or(0.25);
        let ucb_eta = bo["ucb_eta"].as_f64().unwrap_or(1.96);
        let include_nonconforming = bo["include_nonconforming"].as_bool().unwrap_or(false);
        let cand_path_input = bo["candidate_path"].as_str().unwrap_or("").to_owned();
        let cand_size_input = bo["candidate_size"].as_i64().unwrap_or(3000).clamp(50, 25000) as i32;
        let sort_by = bo["sort_by"].as_str().unwrap_or("expected_improvement").to_owned();
        let mut win = Self {
            bo,
            tab: BoTab::BatchSelection,
            batch_size,
            min_r2_text: format!("{min_r2:.2}"),
            augmentation_method: "Automatic".into(),
            include_nonconforming,
            custom_criterion: "Expected Improvement".into(),
            ucb_eta_text: format!("{ucb_eta:.2}"),
            scatter_x: "des".into(),
            scatter_y: "sd".into(),
            show_aug_profilers: true,
            cand_path_input,
            cand_size_input,
            sort_by,
            export_location: "append".into(),
            export_randomize: true,
            export_include_cand_idx: false,
            export_include_reason: true,
            export_include_pred_y: false,
            export_include_pred_sd: false,
            export_save_desirability: true,
            export_save_script: true,
            open_current_batch: true,
            open_customizer: true,
            open_candidates: true,
            profiler_settings: BTreeMap::new(),
            customizer_settings: BTreeMap::new(),
            constrained_dialog: None,
            browse_candidate_requested: false,
            open_launch_requested: false,
            open_simulator_requested: false,
            status: String::new(),
            error: String::new(),
        };
        win.sync_profiler_settings();
        win
    }

    pub fn update_bo(&mut self, bo: Value) {
        let keep_profiler = bo["profiler"].is_null() && !self.bo["profiler"].is_null();
        let old_prof = if keep_profiler { self.bo["profiler"].clone() } else { Value::Null };
        let keep_cprof = bo["customizer_profiler"].is_null() && !self.bo["customizer_profiler"].is_null();
        let old_cprof = if keep_cprof { self.bo["customizer_profiler"].clone() } else { Value::Null };
        self.bo = bo;
        if keep_profiler {
            self.bo["profiler"] = old_prof;
        }
        if keep_cprof {
            self.bo["customizer_profiler"] = old_cprof;
        }
        self.sync_profiler_settings();
        self.batch_size = self.bo["batch_size"].as_i64().unwrap_or(self.batch_size as i64).clamp(1, 50) as i32;
        if let Some(p) = self.bo["candidate_path"].as_str() {
            if !p.is_empty() {
                self.cand_path_input = p.to_owned();
            }
        }
        self.error.clear();
    }

    pub fn update_profiler(&mut self, profiler: Value) {
        self.bo["profiler"] = profiler;
        self.sync_profiler_settings();
        self.error.clear();
    }

    pub fn update_customizer_profiler(&mut self, cprof: Value) {
        self.bo["customizer_profiler"] = cprof;
        self.sync_profiler_settings();
        self.error.clear();
    }

    pub fn set_candidate_path(&mut self, path: String) -> Value {
        self.cand_path_input = path.clone();
        native!({
            "op": "bo_load_candidates",
            "bo_id": self.bo_id(),
            "candidate_path": path,
            "auto_batch": true,
        })
    }

    fn sync_profiler_settings(&mut self) {
        if let Value::Object(map) = &self.bo["profiler"]["current_factors"] {
            self.profiler_settings.clear();
            for (k, v) in map {
                self.profiler_settings.insert(k.clone(), v.clone());
            }
        }
        if let Value::Object(map) = &self.bo["customizer_profiler"]["current_factors"] {
            self.customizer_settings.clear();
            for (k, v) in map {
                self.customizer_settings.insert(k.clone(), v.clone());
            }
        }
    }

    pub fn bo_id(&self) -> String {
        self.bo["bo_id"].as_str().unwrap_or("").to_owned()
    }

    pub fn show(&mut self, ctx: &egui::Context, busy: bool) -> (Option<Value>, bool) {
        let mut open = true;
        let mut request: Option<Value> = None;

        let title = format!(
            "{} — {}",
            t("Bayesian Optimization", "贝叶斯优化"),
            self.bo["table_name"].as_str().unwrap_or("Data Table")
        );

        egui::Window::new(title)
            .id(egui::Id::new("bayesopt_platform_window"))
            .open(&mut open)
            .default_size([1080.0, 740.0])
            .min_size([760.0, 520.0])
            .resizable(true)
            .show(ctx, |ui| {
                request = self.show_ui(ctx, ui, busy);
            });

        (request, open)
    }

    pub fn show_ui(&mut self, ctx: &egui::Context, ui: &mut egui::Ui, busy: bool) -> Option<Value> {
        let mut request: Option<Value> = None;
        self.browse_candidate_requested = false;
        self.open_launch_requested = false;
        self.open_simulator_requested = false;

        ui.add_enabled_ui(!busy, |ui| {
            // Header bar with Red Triangle menu & live badges
            self.show_header(ui, &mut request);
            ui.separator();

            // Tab bar: Batch Selection | Current Model | Response tabs...
            self.show_tab_bar(ui);
            ui.separator();

            egui::ScrollArea::vertical()
                .id_salt("bo_main_scroll")
                .auto_shrink([false, false])
                .show(ui, |ui| match self.tab.clone() {
                    BoTab::BatchSelection => self.show_batch_selection_tab(ui, &mut request),
                    BoTab::CurrentModel => self.show_current_model_tab(ui, &mut request),
                    BoTab::Response(idx) => self.show_response_tab(ui, idx, &mut request),
                });
        });

        // Optional Hit-and-Run Constrained Candidate Generator popup
        if let Some(mut dlg) = self.constrained_dialog.take() {
            if let Some(req) = dlg.show(ctx, &self.bo_id(), busy) {
                request = Some(req);
            }
            if dlg.open {
                self.constrained_dialog = Some(dlg);
            }
        }

        request
    }

    fn show_header(&mut self, ui: &mut egui::Ui, request: &mut Option<Value>) {
        let bo_id = self.bo_id();
        ui.horizontal_wrapped(|ui| {
            // Red triangle menu
            ui.menu_button(
                egui::RichText::new("▼").color(egui::Color32::from_rgb(196, 36, 48)).strong(),
                |ui| {
                    if ui.button(t("Load Candidate Set from Data Table...", "从数据表加载候选集...")).clicked() {
                        self.browse_candidate_requested = true;
                        ui.close();
                    }
                    if ui.button(t("Generate Constrained Candidate Set (Hit-and-Run)...", "生成复杂约束候选集（Hit-and-Run）...")).clicked() {
                        self.constrained_dialog = Some(ConstrainedCandDialog::from_bo(&self.bo));
                        ui.close();
                    }
                    if ui.button(t("Regenerate Candidate Set", "重新生成候选集")).clicked() {
                        *request = Some(native!({
                            "op": "bo_load_candidates",
                            "bo_id": bo_id.clone(),
                            "candidate_path": "",
                            "candidate_size": self.cand_size_input,
                            "auto_batch": true,
                        }));
                        ui.close();
                    }
                    if ui.button(t("Export Candidate Set to Data Table", "导出候选集到数据表")).clicked() {
                        *request = Some(native!({"op": "bo_export_candidates", "bo_id": bo_id.clone()}));
                        ui.close();
                    }
                    ui.separator();
                    if ui.button(t("Save Prediction Formulas (All Responses)", "保存全部响应预测公式")).clicked() {
                        *request = Some(native!({"op": "bo_save_formulas", "bo_id": bo_id.clone(), "include_variance": false}));
                        ui.close();
                    }
                    if ui.button(t("Save Prediction & Variance Formulas", "保存预测与方差公式")).clicked() {
                        *request = Some(native!({"op": "bo_save_formulas", "bo_id": bo_id.clone(), "include_variance": true}));
                        ui.close();
                    }
                    ui.separator();
                    if ui.button(t("Save Startup Script to Data Table", "保存启动脚本到数据表")).clicked() {
                        *request = Some(native!({"op": "bo_save_script", "bo_id": bo_id.clone()}));
                        ui.close();
                    }
                    if ui.button(t("Relaunch Dialog...", "重新打开启动对话框...")).clicked() {
                        self.open_launch_requested = true;
                        ui.close();
                    }
                    if ui.button(t("Open Bayes Opt Simulator...", "打开贝叶斯优化模拟器...")).clicked() {
                        self.open_simulator_requested = true;
                        ui.close();
                    }
                },
            );
            ui.label(egui::RichText::new(t("Bayesian Optimization", "贝叶斯优化")).strong().size(15.0));

            let phase = self.bo["phase"].as_str().unwrap_or("Space Filling");
            let phase_color = match phase {
                "Space Filling" => egui::Color32::from_rgb(38, 102, 168),
                "Refine Model" => egui::Color32::from_rgb(184, 110, 18),
                _ => egui::Color32::from_rgb(35, 134, 72),
            };
            egui::Frame::NONE
                .fill(phase_color)
                .corner_radius(4.0)
                .inner_margin(egui::Margin::symmetric(8, 2))
                .show(ui, |ui| {
                    ui.label(egui::RichText::new(format!("Phase: {phase}")).color(egui::Color32::WHITE).size(11.5).strong());
                });

            let n_train = self.bo["train_rows"].as_array().map_or(0, Vec::len);
            let best_d = self.bo["best_obs_des"].as_f64().unwrap_or(0.0);
            let c_tot = self.bo["candidate_total"].as_u64().unwrap_or(0);
            let c_ok = self.bo["candidate_conforming"].as_u64().unwrap_or(0);
            let c_used = self.bo["candidate_used"].as_u64().unwrap_or(0);
            ui.label(
                egui::RichText::new(format!(
                    "Training: {n_train}  |  Best Desirability: {best_d:.4}  |  Candidates: {c_ok}/{c_tot} feasible ({c_used} used)  |  Kernel: {}",
                    self.bo["cont_kernel"].as_str().unwrap_or("Matern 5/2")
                ))
                .size(12.0)
                .color(egui::Color32::from_rgb(60, 68, 78)),
            );
        });

        // Show detected constraints if any
        if let Some(cons) = self.bo["constraints"].as_array() {
            if !cons.is_empty() {
                let text = cons
                    .iter()
                    .filter_map(|v| v.as_str())
                    .collect::<Vec<_>>()
                    .join("   ;   ");
                ui.horizontal_wrapped(|ui| {
                    ui.label(egui::RichText::new(t("Active Constraints:", "生效约束:")).strong().size(11.5));
                    ui.label(egui::RichText::new(text).size(11.5).color(egui::Color32::from_rgb(35, 92, 138)));
                });
            }
        }
        if !self.status.is_empty() {
            ui.label(egui::RichText::new(&self.status).color(egui::Color32::from_rgb(28, 120, 60)).size(12.0));
        }
        if !self.error.is_empty() {
            ui.label(egui::RichText::new(&self.error).color(egui::Color32::from_rgb(190, 35, 35)).size(12.0));
        }
    }

    fn show_tab_bar(&mut self, ui: &mut egui::Ui) {
        ui.horizontal_wrapped(|ui| {
            ui.selectable_value(&mut self.tab, BoTab::BatchSelection, t("Batch Selection", "批次选择"));
            ui.selectable_value(&mut self.tab, BoTab::CurrentModel, t("Current Model", "当前模型"));
            if let Some(models) = self.bo["models"].as_array() {
                for (i, m) in models.iter().enumerate() {
                    let rname = m["response"].as_str().unwrap_or("Y");
                    let r2 = m["loo_r2"].as_f64().unwrap_or(0.0);
                    let lbl = format!("{rname} (R²={r2:.2})");
                    ui.selectable_value(&mut self.tab, BoTab::Response(i), lbl);
                }
            }
        });
    }

    // -----------------------------------------------------------------------
    // Tab 1: Batch Selection
    // -----------------------------------------------------------------------

    fn show_batch_selection_tab(&mut self, ui: &mut egui::Ui, request: &mut Option<Value>) {
        let bo_id = self.bo_id();

        // 1. Current Batch section
        if section_header(ui, &mut self.open_current_batch, t("Current Batch", "当前候选批次")) {
            ui.indent("bo_cur_batch_body", |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.label(t("Batch Size:", "批量大小:"));
                    ui.add(egui::DragValue::new(&mut self.batch_size).range(1..=50));
                    ui.label(t("Min RSquare:", "最小 R²:"));
                    ui.add(egui::TextEdit::singleline(&mut self.min_r2_text).desired_width(50.0));
                    ui.label(t("Method:", "策略:"));
                    egui::ComboBox::from_id_salt("bo_aug_method")
                        .selected_text(&self.augmentation_method)
                        .width(155.0)
                        .show_ui(ui, |ui| {
                            for m in ["Automatic", "Space Filling Exploration", "Refine Model", "Confirm & Challenge"] {
                                ui.selectable_value(&mut self.augmentation_method, m.into(), m);
                            }
                        });
                    ui.checkbox(&mut self.include_nonconforming, t("Include Non-Conforming", "含超约束点"));
                    if ui.button(t("Autoselect Batch", "自动选择批次")).clicked() {
                        let mr2: f64 = self.min_r2_text.trim().parse().unwrap_or(0.25);
                        let eta: f64 = self.ucb_eta_text.trim().parse().unwrap_or(1.96);
                        *request = Some(native!({
                            "op": "bo_autoselect",
                            "bo_id": bo_id.clone(),
                            "batch_size": self.batch_size,
                            "min_r2": mr2,
                            "augmentation_method": self.augmentation_method.clone(),
                            "include_nonconforming": self.include_nonconforming,
                            "ucb_eta": eta,
                        }));
                    }
                    if ui.button(t("Clear Batch", "清空批次")).clicked() {
                        *request = Some(native!({"op": "bo_batch_clear", "bo_id": bo_id.clone()}));
                    }
                });
                ui.add_space(4.0);

                // Batch rows table
                let factor_names: Vec<String> = self.bo["factors"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|f| f["name"].as_str().map(str::to_owned))
                    .collect();
                let batch_rows = self.bo["batch"].as_array().cloned().unwrap_or_default();
                if batch_rows.is_empty() {
                    ui.weak(t("No runs selected yet. Click 'Autoselect Batch' or add candidates below.", "尚未选择实验点。可点击“自动选择批次”或从下方候选集手动添加。"));
                } else {
                    egui::ScrollArea::horizontal().id_salt("bo_batch_tbl_h").show(ui, |ui| {
                        egui::Grid::new("bo_batch_grid")
                            .striped(true)
                            .spacing([10.0, 4.0])
                            .show(ui, |ui| {
                                ui.strong("#");
                                ui.strong(t("Reason Added", "加入原因"));
                                ui.strong(t("Bayes Des", "期望度"));
                                ui.strong(t("Des SD", "期望度标准差"));
                                ui.strong("EI");
                                for fnm in &factor_names {
                                    ui.strong(fnm);
                                }
                                ui.strong("");
                                ui.end_row();

                                for (bi, row) in batch_rows.iter().enumerate() {
                                    ui.label(format!("{}", bi + 1));
                                    ui.label(row["reason"].as_str().unwrap_or(""));
                                    ui.label(format!("{:.4}", row["bayes_desirability"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.4}", row["bayes_desirability_sd"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.5}", row["expected_improvement"].as_f64().unwrap_or(0.0)));
                                    if let Some(xs) = row["x"].as_array() {
                                        for v in xs {
                                            ui.label(fmt_cell(v));
                                        }
                                    }
                                    if ui.small_button("×").on_hover_text(t("Remove from batch", "从批次移除")).clicked() {
                                        *request = Some(native!({
                                            "op": "bo_batch_remove",
                                            "bo_id": bo_id.clone(),
                                            "index": (bi + 1) as i64,
                                        }));
                                    }
                                    ui.end_row();
                                }
                            });
                    });
                }

                ui.add_space(6.0);
                // Make Table / Export bar
                egui::Frame::group(ui.style())
                    .fill(egui::Color32::from_rgb(248, 250, 252))
                    .show(ui, |ui| {
                        ui.horizontal_wrapped(|ui| {
                            ui.strong(t("Make Table Options:", "导出选项:"));
                            egui::ComboBox::from_id_salt("bo_export_loc")
                                .selected_text(if self.export_location == "append" {
                                    t("Append to Current Table", "追加到当前数据表")
                                } else {
                                    t("Create New Data Table", "生成新数据表")
                                })
                                .show_ui(ui, |ui| {
                                    ui.selectable_value(&mut self.export_location, "append".into(), t("Append to Current Table", "追加到当前数据表"));
                                    ui.selectable_value(&mut self.export_location, "new_table".into(), t("Create New Data Table", "生成新数据表"));
                                });
                            ui.checkbox(&mut self.export_randomize, t("Randomize Runs", "随机化顺序"));
                            ui.checkbox(&mut self.export_include_cand_idx, t("Candidate Row Index", "候选集行号"));
                            ui.checkbox(&mut self.export_include_reason, t("Reason Added", "加入原因"));
                            ui.checkbox(&mut self.export_include_pred_y, t("Predicted Y", "预测响应"));
                            ui.checkbox(&mut self.export_include_pred_sd, t("Pred Std Dev", "预测标准差"));
                            ui.checkbox(&mut self.export_save_desirability, t("Save Desirability", "保存期望度"));
                            ui.checkbox(&mut self.export_save_script, t("Save Startup Script", "保存续跑脚本"));
                            let can_export = !batch_rows.is_empty();
                            if ui
                                .add_enabled(
                                    can_export,
                                    egui::Button::new(
                                        egui::RichText::new(if self.export_location == "append" {
                                            t("Append Batch to Table", "追加批次到数据表")
                                        } else {
                                            t("Make Batch Table", "生成批次数据表")
                                        })
                                        .strong(),
                                    ),
                                )
                                .clicked()
                            {
                                *request = Some(native!({
                                    "op": "bo_export_batch",
                                    "bo_id": bo_id.clone(),
                                    "location": self.export_location.clone(),
                                    "randomize": self.export_randomize,
                                    "include_candidate_index": self.export_include_cand_idx,
                                    "include_reason": self.export_include_reason,
                                    "include_pred_responses": self.export_include_pred_y,
                                    "include_pred_sd": self.export_include_pred_sd,
                                    "save_desirability": self.export_save_desirability,
                                    "save_startup_script": self.export_save_script,
                                }));
                            }
                        });
                    });
            });
        }

        ui.add_space(6.0);

        // 2. Batch Customizer section
        if section_header(ui, &mut self.open_customizer, t("Bayesian Optimization Batch Customizer", "贝叶斯优化批次定制器")) {
            ui.indent("bo_customizer_body", |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.label(t("Acquisition Function:", "采集函数:"));
                    egui::ComboBox::from_id_salt("bo_custom_crit")
                        .selected_text(&self.custom_criterion)
                        .width(220.0)
                        .show_ui(ui, |ui| {
                            for crit in [
                                "Expected Improvement",
                                "Bayesian Desirability",
                                "Bayesian Desirability Std Dev",
                                "Upper Confidence Bound",
                                "Multimodel Prediction Variance",
                                "MaxPro Space Filling",
                            ] {
                                ui.selectable_value(&mut self.custom_criterion, crit.into(), crit);
                            }
                        });
                    ui.label("UCB η:");
                    ui.add(egui::TextEdit::singleline(&mut self.ucb_eta_text).desired_width(48.0));
                    if ui.button(t("Add Best by Criterion", "按采集函数加入最优点")).clicked() {
                        let eta: f64 = self.ucb_eta_text.trim().parse().unwrap_or(1.96);
                        *request = Some(native!({
                            "op": "bo_custom_add",
                            "bo_id": bo_id.clone(),
                            "criterion": self.custom_criterion.clone(),
                            "ucb_eta": eta,
                            "include_nonconforming": self.include_nonconforming,
                        }));
                    }
                    ui.separator();
                    ui.checkbox(&mut self.show_aug_profilers, t("Augmented Profilers", "增广刻画器"));
                    ui.label("Plot X:");
                    axis_combo(ui, "bo_sc_x", &mut self.scatter_x);
                    ui.label("Y:");
                    axis_combo(ui, "bo_sc_y", &mut self.scatter_y);
                });
                if self.show_aug_profilers {
                    ui.add_space(4.0);
                    self.show_customizer_profilers(ui, request);
                }
                ui.add_space(4.0);
                if let Some(clicked_idx) = self.draw_acquisition_scatter(ui) {
                    *request = Some(native!({
                        "op": "bo_custom_add",
                        "bo_id": bo_id.clone(),
                        "cand_idx": clicked_idx,
                        "reason": "Custom Scatter Click",
                    }));
                }
            });
        }

        ui.add_space(6.0);

        // 3. Candidate Set section
        if section_header(ui, &mut self.open_candidates, t("Candidate Set", "候选集")) {
            ui.indent("bo_cand_body", |ui| {
                ui.horizontal_wrapped(|ui| {
                    let src = self.bo["candidate_source"].as_str().unwrap_or("generated");
                    ui.label(egui::RichText::new(format!("Source: {src}")).strong().size(12.0));
                    if ui.button(t("Load Candidate Set...", "加载外部候选集...")).clicked() {
                        self.browse_candidate_requested = true;
                    }
                    if ui.button(t("Generate Constrained (Hit-and-Run)...", "生成复杂约束候选集...")).clicked() {
                        self.constrained_dialog = Some(ConstrainedCandDialog::from_bo(&self.bo));
                    }
                    if ui.button(t("Export Candidate Set", "导出候选集表")).clicked() {
                        *request = Some(native!({"op": "bo_export_candidates", "bo_id": bo_id.clone()}));
                    }
                    ui.separator();
                    ui.label(t("Sort By:", "排序依据:"));
                    let prev_sort = self.sort_by.clone();
                    egui::ComboBox::from_id_salt("bo_cand_sort")
                        .selected_text(metric_label(&self.sort_by))
                        .width(190.0)
                        .show_ui(ui, |ui| {
                            for (k, lbl) in [
                                ("expected_improvement", "Expected Improvement"),
                                ("bayes_desirability", "Bayesian Desirability"),
                                ("bayes_desirability_sd", "Desirability Std Dev"),
                                ("ucb", "Upper Confidence Bound"),
                                ("multimodel_var", "Multimodel Variance"),
                                ("maxpro_score", "MaxPro Space Filling"),
                            ] {
                                ui.selectable_value(&mut self.sort_by, k.into(), lbl);
                            }
                        });
                    if self.sort_by != prev_sort {
                        let eta: f64 = self.ucb_eta_text.trim().parse().unwrap_or(1.96);
                        *request = Some(native!({
                            "op": "bo_sort_candidates",
                            "bo_id": bo_id.clone(),
                            "sort_by": self.sort_by.clone(),
                            "descending": true,
                            "ucb_eta": eta,
                        }));
                    }
                });
                ui.add_space(4.0);

                // Path quick-load bar
                ui.horizontal(|ui| {
                    ui.label(t("Candidate File Path:", "候选集路径:"));
                    ui.add(
                        egui::TextEdit::singleline(&mut self.cand_path_input)
                            .desired_width(360.0)
                            .hint_text(t(".qf / .csv / .txt path", ".qf / .csv / .txt 文件路径")),
                    );
                    if ui.button(t("Load Path", "加载路径")).clicked() && !self.cand_path_input.trim().is_empty() {
                        *request = Some(native!({
                            "op": "bo_load_candidates",
                            "bo_id": bo_id.clone(),
                            "candidate_path": self.cand_path_input.trim().to_owned(),
                            "auto_batch": true,
                        }));
                    }
                });
                ui.add_space(4.0);

                let factor_names: Vec<String> = self.bo["factors"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|f| f["name"].as_str().map(str::to_owned))
                    .collect();
                let resp_names: Vec<String> = self.bo["responses"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|r| r["name"].as_str().map(str::to_owned))
                    .collect();
                let batch_ids: Vec<i64> = self.bo["batch"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|r| r["cand_idx"].as_i64())
                    .collect();
                let cands = self.bo["candidates"].as_array().cloned().unwrap_or_default();

                egui::ScrollArea::both()
                    .id_salt("bo_cand_table_scroll")
                    .max_height(260.0)
                    .show(ui, |ui| {
                        egui::Grid::new("bo_cand_grid")
                            .striped(true)
                            .spacing([10.0, 3.0])
                            .show(ui, |ui| {
                                ui.strong(t("Action", "操作"));
                                ui.strong("ID");
                                ui.strong("Bayes Des");
                                ui.strong("Des SD");
                                ui.strong("EI");
                                ui.strong("UCB");
                                ui.strong("MM Var");
                                ui.strong("MaxPro");
                                for rnm in &resp_names {
                                    ui.strong(format!("Pred {rnm}"));
                                }
                                for fnm in &factor_names {
                                    ui.strong(fnm);
                                }
                                ui.end_row();

                                for row in cands.iter().take(120) {
                                    let cid = row["cand_idx"].as_i64().unwrap_or(0);
                                    let in_batch = batch_ids.contains(&cid);
                                    let used = row["used"].as_bool().unwrap_or(false);
                                    if in_batch {
                                        ui.colored_label(egui::Color32::from_rgb(190, 35, 45), t("In Batch", "已在批次"));
                                    } else if used {
                                        ui.weak(t("Used", "已用"));
                                    } else if ui.small_button("+ Add").clicked() {
                                        *request = Some(native!({
                                            "op": "bo_custom_add",
                                            "bo_id": bo_id.clone(),
                                            "cand_idx": cid,
                                            "reason": "Custom Candidate Selection",
                                        }));
                                    }
                                    ui.label(format!("{cid}"));
                                    ui.label(format!("{:.4}", row["bayes_desirability"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.4}", row["bayes_desirability_sd"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.5}", row["expected_improvement"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.4}", row["ucb"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.3}", row["multimodel_var"].as_f64().unwrap_or(0.0)));
                                    ui.label(format!("{:.3}", row["maxpro_score"].as_f64().unwrap_or(0.0)));
                                    if let Some(pm) = row["pred_means"].as_array() {
                                        for v in pm {
                                            ui.label(fmt_cell(v));
                                        }
                                    }
                                    if let Some(xs) = row["x"].as_array() {
                                        for v in xs {
                                            ui.label(fmt_cell(v));
                                        }
                                    }
                                    ui.end_row();
                                }
                            });
                    });
            });
        }
    }

    fn show_customizer_profilers(&mut self, ui: &mut egui::Ui, request: &mut Option<Value>) {
        let bo_id = self.bo_id();
        let cprof = self.bo["customizer_profiler"].clone();
        if cprof.is_null() {
            return;
        }
        let slices = cprof["slices"].as_array().cloned().unwrap_or_default();
        let cur_acqs = &cprof["current_acquisitions"];
        if slices.is_empty() {
            return;
        }
        let eta: f64 = self.ucb_eta_text.trim().parse().unwrap_or(1.96);

        egui::Frame::group(ui.style())
            .fill(egui::Color32::from_rgb(250, 251, 253))
            .show(ui, |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.strong(t("Augmented Acquisition Profiler:", "增广采集函数刻画器:"));
                    for (lbl, crit) in [
                        ("Max EI", "Expected Improvement"),
                        ("Max Des", "Bayesian Desirability"),
                        ("Max Des SD", "Bayesian Desirability Std Dev"),
                        ("Max UCB", "Upper Confidence Bound"),
                        ("Max MM SD", "Multimodel Prediction Variance"),
                        ("Max MaxPro", "MaxPro Space Filling"),
                    ] {
                        if ui.small_button(lbl).clicked() {
                            *request = Some(native!({
                                "op": "bo_customizer_profile",
                                "bo_id": bo_id.clone(),
                                "maximize_criterion": crit,
                                "ucb_eta": eta,
                            }));
                        }
                    }
                    ui.separator();
                    if ui
                        .button(egui::RichText::new(t("Add Current Profiler Settings to Batch", "将当前刻画器设置加入批次")).strong())
                        .clicked()
                    {
                        *request = Some(native!({
                            "op": "bo_add_profiler_point",
                            "bo_id": bo_id.clone(),
                            "settings": Value::Object(self.customizer_settings.clone()),
                            "reason": "Profiler Custom Point",
                        }));
                    }
                    if ui.small_button(t("Restore Best Training Point", "恢复最优训练点")).clicked() {
                        *request = Some(native!({
                            "op": "bo_customizer_profile",
                            "bo_id": bo_id.clone(),
                            "restore_best": true,
                            "ucb_eta": eta,
                        }));
                    }
                });
                ui.add_space(4.0);

                let acq_rows: [(&str, &str, &str, egui::Color32); 6] = [
                    ("Bayes Des", "desirability", "bayes_desirability", egui::Color32::from_rgb(38, 102, 168)),
                    ("Des SD", "desirability_sd", "bayes_desirability_sd", egui::Color32::from_rgb(168, 92, 24)),
                    ("EI", "ei", "expected_improvement", egui::Color32::from_rgb(28, 134, 72)),
                    ("UCB", "ucb", "ucb", egui::Color32::from_rgb(126, 62, 162)),
                    ("MM SD", "multimodel_sd", "multimodel_sd", egui::Color32::from_rgb(186, 56, 68)),
                    ("MaxPro", "maxpro", "maxpro", egui::Color32::from_rgb(46, 128, 132)),
                ];
                let mut changed = false;
                let cell_w = 112.0_f32;
                let cell_h = 46.0_f32;
                egui::ScrollArea::horizontal().id_salt("bo_cprof_scroll").show(ui, |ui| {
                    for (lbl, slice_key, cur_key, color) in acq_rows {
                        let cur_val = cur_acqs[cur_key].as_f64().unwrap_or(0.0);
                        let (mut ylo, mut yhi) = (f64::INFINITY, f64::NEG_INFINITY);
                        for sl in &slices {
                            if let Some(arr) = sl[slice_key].as_array() {
                                for v in arr {
                                    if let Some(f) = v.as_f64() {
                                        if f.is_finite() {
                                            ylo = ylo.min(f);
                                            yhi = yhi.max(f);
                                        }
                                    }
                                }
                            }
                        }
                        if !ylo.is_finite() || (yhi - ylo).abs() < 1e-12 {
                            ylo = (cur_val - 0.1).max(0.0);
                            yhi = cur_val + 0.1;
                        }
                        let pad = (yhi - ylo) * 0.08;
                        ylo = (ylo - pad).max(0.0);
                        yhi += pad;

                        ui.horizontal(|ui| {
                            ui.allocate_ui_with_layout(egui::vec2(96.0, cell_h), egui::Layout::top_down(egui::Align::RIGHT), |ui| {
                                ui.label(egui::RichText::new(lbl).strong().size(10.5));
                                ui.label(egui::RichText::new(format!("{cur_val:.4}")).color(color).size(10.0));
                            });
                            for sl in &slices {
                                if let Some((fnm, nv)) = draw_acq_cell(ui, sl, slice_key, ylo, yhi, color, cell_w, cell_h) {
                                    self.customizer_settings.insert(fnm, nv);
                                    changed = true;
                                }
                            }
                        });
                    }
                    // Factor names footer
                    ui.horizontal(|ui| {
                        ui.add_space(104.0);
                        for sl in &slices {
                            let fnm = sl["factor"].as_str().unwrap_or("");
                            ui.allocate_ui_with_layout(egui::vec2(cell_w, 18.0), egui::Layout::centered_and_justified(egui::Direction::LeftToRight), |ui| {
                                ui.label(egui::RichText::new(fnm).strong().size(10.0));
                            });
                        }
                    });
                });

                if changed {
                    *request = Some(native!({
                        "op": "bo_customizer_profile",
                        "bo_id": bo_id,
                        "settings": Value::Object(self.customizer_settings.clone()),
                        "ucb_eta": eta,
                    }));
                }
            });
    }

    fn draw_acquisition_scatter(&self, ui: &mut egui::Ui) -> Option<i64> {
        let pts = self.bo["scatter"].as_array()?;
        if pts.is_empty() {
            return None;
        }
        let avail_w = ui.available_width().clamp(360.0, 960.0);
        let size = egui::vec2(avail_w, 220.0);
        let (rect, resp) = ui.allocate_exact_size(size, egui::Sense::click());
        let p = ui.painter_at(rect);
        p.rect_filled(rect, 3.0, egui::Color32::WHITE);
        p.rect_stroke(rect, 3.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(200)), egui::StrokeKind::Inside);

        let pad_l = 58.0;
        let pad_r = 16.0;
        let pad_t = 14.0;
        let pad_b = 32.0;
        let plot = egui::Rect::from_min_max(
            egui::pos2(rect.left() + pad_l, rect.top() + pad_t),
            egui::pos2(rect.right() - pad_r, rect.bottom() - pad_b),
        );
        p.rect_stroke(plot, 0.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(170)), egui::StrokeKind::Inside);

        let mut xmin = f64::INFINITY;
        let mut xmax = f64::NEG_INFINITY;
        let mut ymin = f64::INFINITY;
        let mut ymax = f64::NEG_INFINITY;
        for pt in pts {
            let x = pt[self.scatter_x.as_str()].as_f64().unwrap_or(0.0);
            let y = pt[self.scatter_y.as_str()].as_f64().unwrap_or(0.0);
            if x.is_finite() && y.is_finite() {
                xmin = xmin.min(x);
                xmax = xmax.max(x);
                ymin = ymin.min(y);
                ymax = ymax.max(y);
            }
        }
        if !xmin.is_finite() || (xmax - xmin).abs() < 1e-12 {
            xmin = 0.0;
            xmax = 1.0;
        }
        if !ymin.is_finite() || (ymax - ymin).abs() < 1e-12 {
            ymin = 0.0;
            ymax = 1.0;
        }
        let xpad = (xmax - xmin) * 0.06;
        let ypad = (ymax - ymin) * 0.08;
        xmin -= xpad;
        xmax += xpad;
        ymin = (ymin - ypad).max(0.0);
        ymax += ypad;

        let map_pt = |x: f64, y: f64| -> egui::Pos2 {
            let fx = ((x - xmin) / (xmax - xmin)).clamp(0.0, 1.0) as f32;
            let fy = ((y - ymin) / (ymax - ymin)).clamp(0.0, 1.0) as f32;
            egui::pos2(plot.left() + fx * plot.width(), plot.bottom() - fy * plot.height())
        };

        // Ticks
        for i in 0..=4 {
            let frac = i as f64 / 4.0;
            let xv = xmin + frac * (xmax - xmin);
            let yv = ymin + frac * (ymax - ymin);
            let xp = plot.left() + frac as f32 * plot.width();
            let yp = plot.bottom() - frac as f32 * plot.height();
            p.line_segment([egui::pos2(xp, plot.top()), egui::pos2(xp, plot.bottom())], egui::Stroke::new(0.5_f32, egui::Color32::from_gray(236)));
            p.line_segment([egui::pos2(plot.left(), yp), egui::pos2(plot.right(), yp)], egui::Stroke::new(0.5_f32, egui::Color32::from_gray(236)));
            p.text(egui::pos2(xp, plot.bottom() + 4.0), egui::Align2::CENTER_TOP, format!("{xv:.3}"), egui::FontId::proportional(10.0), egui::Color32::from_gray(80));
            p.text(egui::pos2(plot.left() - 4.0, yp), egui::Align2::RIGHT_CENTER, format!("{yv:.3}"), egui::FontId::proportional(10.0), egui::Color32::from_gray(80));
        }
        p.text(
            egui::pos2(plot.center().x, rect.bottom() - 3.0),
            egui::Align2::CENTER_BOTTOM,
            format!("{}   (click a candidate point to add to batch)", scatter_axis_label(&self.scatter_x)),
            egui::FontId::proportional(11.0),
            egui::Color32::from_gray(50),
        );

        let hover_pos = resp.hover_pos();
        let mut nearest: Option<(i64, f32, egui::Pos2, f64, f64, f64)> = None;

        // First draw regular candidates, then batch points on top
        for pt in pts {
            let in_batch = pt["in_batch"].as_bool().unwrap_or(false);
            if in_batch {
                continue;
            }
            let x = pt[self.scatter_x.as_str()].as_f64().unwrap_or(0.0);
            let y = pt[self.scatter_y.as_str()].as_f64().unwrap_or(0.0);
            let used = pt["used"].as_bool().unwrap_or(false);
            let pos = map_pt(x, y);
            let col = if used {
                egui::Color32::from_gray(185)
            } else {
                egui::Color32::from_rgba_unmultiplied(54, 118, 186, 150)
            };
            p.circle_filled(pos, 3.0, col);
            if let Some(hp) = hover_pos {
                let d = hp.distance(pos);
                if d < 10.0 && nearest.map_or(true, |n| d < n.1) {
                    nearest = Some((
                        pt["cand_idx"].as_i64().unwrap_or(0),
                        d,
                        pos,
                        pt["des"].as_f64().unwrap_or(0.0),
                        pt["sd"].as_f64().unwrap_or(0.0),
                        pt["ei"].as_f64().unwrap_or(0.0),
                    ));
                }
            }
        }
        // Highlight Current Batch
        if let Some(batch) = self.bo["batch"].as_array() {
            for (bi, row) in batch.iter().enumerate() {
                let key_x = match self.scatter_x.as_str() {
                    "des" => "bayes_desirability",
                    "sd" => "bayes_desirability_sd",
                    "ei" => "expected_improvement",
                    "ucb" => "ucb",
                    "mvar" => "multimodel_var",
                    _ => "maxpro_score",
                };
                let key_y = match self.scatter_y.as_str() {
                    "des" => "bayes_desirability",
                    "sd" => "bayes_desirability_sd",
                    "ei" => "expected_improvement",
                    "ucb" => "ucb",
                    "mvar" => "multimodel_var",
                    _ => "maxpro_score",
                };
                let pos = map_pt(
                    row[key_x].as_f64().unwrap_or(0.0),
                    row[key_y].as_f64().unwrap_or(0.0),
                );
                p.circle_filled(pos, 5.5, egui::Color32::from_rgb(208, 38, 52));
                p.circle_stroke(pos, 5.5, egui::Stroke::new(1.2_f32, egui::Color32::WHITE));
                p.text(
                    egui::pos2(pos.x + 7.0, pos.y - 6.0),
                    egui::Align2::LEFT_CENTER,
                    format!("#{}", bi + 1),
                    egui::FontId::proportional(11.0),
                    egui::Color32::from_rgb(185, 25, 40),
                );
            }
        }

        if let Some((cid, _, pos, des, sd, ei)) = nearest {
            p.circle_stroke(pos, 6.0, egui::Stroke::new(1.5_f32, egui::Color32::from_rgb(25, 25, 25)));
            egui::Tooltip::always_open(ui.ctx().clone(), ui.layer_id(), egui::Id::new("bo_sc_tip"), egui::PopupAnchor::Pointer).show(|ui| {
                ui.label(format!("Candidate #{cid}"));
                ui.label(format!("Desirability: {des:.4}  |  SD: {sd:.4}  |  EI: {ei:.5}"));
            });
            if resp.clicked() {
                return Some(cid);
            }
        }
        None
    }

    // -----------------------------------------------------------------------
    // Tab 2: Current Model (Progress Plot + Diagnostics + GP Prediction Profiler)
    // -----------------------------------------------------------------------

    fn show_current_model_tab(&mut self, ui: &mut egui::Ui, request: &mut Option<Value>) {
        // Replicate warnings banner
        if let Some(warns) = self.bo["replicate_warnings"].as_array() {
            if !warns.is_empty() {
                egui::Frame::group(ui.style())
                    .fill(egui::Color32::from_rgb(255, 246, 224))
                    .stroke(egui::Stroke::new(1.0_f32, egui::Color32::from_rgb(218, 150, 32)))
                    .show(ui, |ui| {
                        ui.label(egui::RichText::new(t("Replicate Variability Detected:", "检测到重复实验点波动较大:")).strong().color(egui::Color32::from_rgb(155, 92, 0)));
                        for w in warns {
                            if let Some(s) = w.as_str() {
                                ui.label(s);
                            }
                        }
                    });
                ui.add_space(6.0);
            }
        }

        // Optimization Progress Plot
        ui.label(egui::RichText::new(t("Optimization Progress (Observed Joint Desirability)", "优化进度（观测联合期望度）")).strong().size(13.5));
        self.draw_progress_plot(ui);
        ui.add_space(8.0);

        // Model Diagnostics Summary
        ui.label(egui::RichText::new(t("Model Diagnostics Summary", "代理模型诊断汇总")).strong().size(13.5));
        let min_r2 = self.bo["min_r2"].as_f64().unwrap_or(0.25);
        egui::Grid::new("bo_diag_grid").striped(true).spacing([14.0, 4.0]).show(ui, |ui| {
            ui.strong(t("Response", "响应"));
            ui.strong(t("Goal", "目标"));
            ui.strong("LOO R²");
            ui.strong("LOO RMSE");
            ui.strong(t("Nugget", "块金值"));
            ui.strong(t("Residual Var", "残差方差"));
            ui.strong(t("Intercept", "截距"));
            ui.strong(t("Status", "拟合状态"));
            ui.end_row();
            if let Some(models) = self.bo["models"].as_array() {
                for m in models {
                    let r2 = m["loo_r2"].as_f64().unwrap_or(0.0);
                    ui.label(m["response"].as_str().unwrap_or(""));
                    ui.label(m["goal"].as_str().unwrap_or(""));
                    ui.label(format!("{r2:.4}"));
                    ui.label(format!("{:.4}", m["loo_rmse"].as_f64().unwrap_or(0.0)));
                    ui.label(format!("{:.5}", m["nugget"].as_f64().unwrap_or(0.0)));
                    ui.label(format!("{:.4}", m["sigma2"].as_f64().unwrap_or(0.0)));
                    ui.label(format!("{:.4}", m["intercept"].as_f64().unwrap_or(0.0)));
                    if r2 >= min_r2 {
                        ui.colored_label(egui::Color32::from_rgb(28, 130, 62), t("Ready for Optimization", "达到优化阈值"));
                    } else {
                        ui.colored_label(egui::Color32::from_rgb(190, 110, 18), t("Needs Space Filling", "建议空间填充"));
                    }
                    ui.end_row();
                }
            }
        });

        ui.add_space(10.0);
        // Interactive GP Prediction Profiler
        self.show_gp_profiler(ui, request);
    }

    fn draw_progress_plot(&self, ui: &mut egui::Ui) {
        let obs = self.bo["obs_desirability"].as_array();
        let best = self.bo["best_so_far"].as_array();
        let (Some(obs), Some(best)) = (obs, best) else { return; };
        if obs.is_empty() {
            return;
        }
        let w = ui.available_width().clamp(360.0, 960.0);
        let (rect, _) = ui.allocate_exact_size(egui::vec2(w, 170.0), egui::Sense::hover());
        let p = ui.painter_at(rect);
        p.rect_filled(rect, 3.0, egui::Color32::WHITE);
        p.rect_stroke(rect, 3.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(200)), egui::StrokeKind::Inside);

        let plot = egui::Rect::from_min_max(
            egui::pos2(rect.left() + 50.0, rect.top() + 14.0),
            egui::pos2(rect.right() - 16.0, rect.bottom() - 26.0),
        );
        p.rect_stroke(plot, 0.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(170)), egui::StrokeKind::Inside);

        let n = obs.len();
        let map_p = |i: usize, y: f64| -> egui::Pos2 {
            let fx = if n <= 1 { 0.5 } else { i as f32 / (n - 1) as f32 };
            let fy = y.clamp(0.0, 1.0) as f32;
            egui::pos2(plot.left() + fx * plot.width(), plot.bottom() - fy * plot.height())
        };
        for tick in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let yp = plot.bottom() - tick as f32 * plot.height();
            p.line_segment([egui::pos2(plot.left(), yp), egui::pos2(plot.right(), yp)], egui::Stroke::new(0.5_f32, egui::Color32::from_gray(236)));
            p.text(egui::pos2(plot.left() - 5.0, yp), egui::Align2::RIGHT_CENTER, format!("{tick:.2}"), egui::FontId::proportional(10.0), egui::Color32::from_gray(80));
        }
        let mut best_pts = Vec::with_capacity(n);
        for i in 0..n {
            let yv = obs[i].as_f64().unwrap_or(0.0);
            let bv = best.get(i).and_then(Value::as_f64).unwrap_or(yv);
            p.circle_filled(map_p(i, yv), 3.5, egui::Color32::from_rgb(54, 118, 186));
            best_pts.push(map_p(i, bv));
        }
        if best_pts.len() >= 2 {
            p.add(egui::Shape::line(best_pts, egui::Stroke::new(2.0_f32, egui::Color32::from_rgb(208, 42, 54))));
        }
        p.text(
            egui::pos2(plot.center().x, rect.bottom() - 3.0),
            egui::Align2::CENTER_BOTTOM,
            format!("Training Run (1..{n})   —   Blue: Observed Desirability, Red: Best So Far"),
            egui::FontId::proportional(10.5),
            egui::Color32::from_gray(65),
        );
    }

    fn show_gp_profiler(&mut self, ui: &mut egui::Ui, request: &mut Option<Value>) {
        let bo_id = self.bo_id();
        let prof = self.bo["profiler"].clone();
        if prof.is_null() {
            return;
        }
        let slices = prof["slices"].as_array().cloned().unwrap_or_default();
        let responses = self.bo["responses"].as_array().cloned().unwrap_or_default();
        let cur_means = prof["current_means"].as_array().cloned().unwrap_or_default();
        let cur_sds = prof["current_sds"].as_array().cloned().unwrap_or_default();
        let cur_des = prof["current_joint_desirability"].as_f64().unwrap_or(0.0);
        if slices.is_empty() || responses.is_empty() {
            return;
        }

        ui.horizontal(|ui| {
            ui.label(egui::RichText::new(t("Prediction Profiler (Gaussian Process Surrogate)", "预测刻画器（高斯过程代理模型）")).strong().size(13.5));
            ui.separator();
            ui.label(egui::RichText::new(format!("Joint Desirability: {cur_des:.4}")).strong().color(egui::Color32::from_rgb(192, 32, 46)));
            if ui.button(t("Maximize Desirability", "最大化意愿")).clicked() {
                *request = Some(native!({
                    "op": "bo_profile_update",
                    "bo_id": bo_id.clone(),
                    "maximize": true,
                }));
            }
        });
        ui.add_space(4.0);

        let mut changed = false;
        let cell_w = 135.0_f32;
        let cell_h = 84.0_f32;
        egui::ScrollArea::horizontal().id_salt("bo_prof_scroll").show(ui, |ui| {
            // Response rows
            for (ri, r) in responses.iter().enumerate() {
                let rname = r["name"].as_str().unwrap_or("Y");
                let mean_v = cur_means.get(ri).and_then(Value::as_f64).unwrap_or(0.0);
                let sd_v = cur_sds.get(ri).and_then(Value::as_f64).unwrap_or(0.0);
                // Global y range across all factor slices for this response
                let (mut ylo, mut yhi) = (f64::INFINITY, f64::NEG_INFINITY);
                for sl in &slices {
                    for key in ["lo95", "hi95", "means"] {
                        if let Some(arr) = sl[key][ri].as_array() {
                            for v in arr {
                                if let Some(f) = v.as_f64() {
                                    if f.is_finite() {
                                        ylo = ylo.min(f);
                                        yhi = yhi.max(f);
                                    }
                                }
                            }
                        }
                    }
                }
                if !ylo.is_finite() || (yhi - ylo).abs() < 1e-9 {
                    ylo = mean_v - 1.0;
                    yhi = mean_v + 1.0;
                }
                let pad = (yhi - ylo) * 0.08;
                ylo -= pad;
                yhi += pad;

                ui.horizontal(|ui| {
                    ui.allocate_ui_with_layout(egui::vec2(125.0, cell_h), egui::Layout::top_down(egui::Align::RIGHT), |ui| {
                        ui.label(egui::RichText::new(rname).strong().size(11.5));
                        ui.label(egui::RichText::new(format!("{mean_v:.3}")).color(egui::Color32::from_rgb(192, 32, 46)).size(11.0));
                        ui.weak(format!("± {:.3}", 1.96 * sd_v));
                    });
                    for sl in &slices {
                        let clicked_x = draw_profiler_cell(ui, sl, Some(ri), ylo, yhi, cell_w, cell_h);
                        if let Some((fname, new_val)) = clicked_x {
                            self.profiler_settings.insert(fname, new_val);
                            changed = true;
                        }
                    }
                });
            }

            // Desirability row
            ui.horizontal(|ui| {
                ui.allocate_ui_with_layout(egui::vec2(125.0, cell_h), egui::Layout::top_down(egui::Align::RIGHT), |ui| {
                    ui.label(egui::RichText::new(t("Desirability", "意愿度")).strong().size(11.5));
                    ui.label(egui::RichText::new(format!("{cur_des:.4}")).color(egui::Color32::from_rgb(192, 32, 46)).size(11.0));
                });
                for sl in &slices {
                    let clicked_x = draw_profiler_cell(ui, sl, None, 0.0, 1.0, cell_w, cell_h);
                    if let Some((fname, new_val)) = clicked_x {
                        self.profiler_settings.insert(fname, new_val);
                        changed = true;
                    }
                }
            });

            // Factor controls footer row
            ui.horizontal(|ui| {
                ui.add_space(133.0);
                for sl in &slices {
                    let fname = sl["factor"].as_str().unwrap_or("").to_owned();
                    let kind = sl["kind"].as_str().unwrap_or("continuous");
                    ui.allocate_ui_with_layout(egui::vec2(cell_w, 42.0), egui::Layout::top_down(egui::Align::Center), |ui| {
                        if kind == "continuous" || kind == "mixture" {
                            let lo = sl["low"].as_f64().unwrap_or(0.0);
                            let hi = sl["high"].as_f64().unwrap_or(1.0);
                            let mut cur = self
                                .profiler_settings
                                .get(&fname)
                                .and_then(Value::as_f64)
                                .unwrap_or_else(|| sl["current"].as_f64().unwrap_or(lo));
                            let speed = ((hi - lo) / 100.0).max(1e-4);
                            let resp = ui.add(egui::DragValue::new(&mut cur).range(lo..=hi).speed(speed).max_decimals(4));
                            if resp.changed() {
                                self.profiler_settings.insert(fname.clone(), native!(cur));
                                changed = true;
                            }
                        } else {
                            let levels: Vec<String> = sl["levels"]
                                .as_array()
                                .into_iter()
                                .flatten()
                                .filter_map(|v| v.as_str().map(str::to_owned))
                                .collect();
                            let mut cur = self
                                .profiler_settings
                                .get(&fname)
                                .and_then(Value::as_str)
                                .unwrap_or_else(|| sl["current"].as_str().unwrap_or(""))
                                .to_owned();
                            let before = cur.clone();
                            egui::ComboBox::from_id_salt(format!("bo_prof_cat_{fname}"))
                                .selected_text(&cur)
                                .width(cell_w - 14.0)
                                .show_ui(ui, |ui| {
                                    for lv in &levels {
                                        ui.selectable_value(&mut cur, lv.clone(), lv);
                                    }
                                });
                            if cur != before {
                                self.profiler_settings.insert(fname.clone(), native!(cur));
                                changed = true;
                            }
                        }
                        ui.label(egui::RichText::new(&fname).strong().size(11.0));
                    });
                }
            });
        });

        if changed {
            *request = Some(native!({
                "op": "bo_profile_update",
                "bo_id": bo_id,
                "settings": Value::Object(self.profiler_settings.clone()),
            }));
        }
    }

    // -----------------------------------------------------------------------
    // Tab 3+: Per-Response Model Tab
    // -----------------------------------------------------------------------

    fn show_response_tab(&self, ui: &mut egui::Ui, idx: usize, request: &mut Option<Value>) {
        let Some(models) = self.bo["models"].as_array() else { return; };
        let Some(m) = models.get(idx) else { return; };
        let rname = m["response"].as_str().unwrap_or("Response");
        let r2 = m["loo_r2"].as_f64().unwrap_or(0.0);
        let rmse = m["loo_rmse"].as_f64().unwrap_or(0.0);
        let bo_id = self.bo_id();

        ui.horizontal_wrapped(|ui| {
            ui.label(egui::RichText::new(format!("Response Gaussian Process Model: {rname}")).strong().size(14.0));
            ui.separator();
            if ui.button(t("Save Prediction Formula", "保存预测公式")).clicked() {
                *request = Some(native!({
                    "op": "bo_save_formulas",
                    "bo_id": bo_id.clone(),
                    "response": rname.to_owned(),
                    "include_variance": false,
                }));
            }
            if ui.button(t("Save Prediction & Variance Formulas", "保存预测与方差公式")).clicked() {
                *request = Some(native!({
                    "op": "bo_save_formulas",
                    "bo_id": bo_id.clone(),
                    "response": rname.to_owned(),
                    "include_variance": true,
                }));
            }
        });
        ui.add_space(4.0);

        ui.horizontal_top(|ui| {
            // Left: Actual by Predicted (LOO) plot
            ui.vertical(|ui| {
                ui.strong(format!("Actual by Predicted (LOO R² = {r2:.4}, RMSE = {rmse:.4})"));
                draw_actual_vs_pred_plot(ui, m);
            });
            ui.add_space(14.0);
            // Right: Model Parameter Summary
            ui.vertical(|ui| {
                ui.strong(t("Model Summary", "模型参数汇总"));
                egui::Grid::new(format!("bo_resp_sum_{idx}")).striped(true).spacing([14.0, 4.0]).show(ui, |ui| {
                    for (k, v) in [
                        ("Goal", m["goal"].as_str().unwrap_or("").to_owned()),
                        ("LOO RSquare", format!("{r2:.4}")),
                        ("LOO RMSE", format!("{rmse:.4}")),
                        ("Intercept (μ)", format!("{:.4}", m["intercept"].as_f64().unwrap_or(0.0))),
                        ("Residual Variance (σ²)", format!("{:.4}", m["sigma2"].as_f64().unwrap_or(0.0))),
                        ("Nugget (η)", format!("{:.6}", m["nugget"].as_f64().unwrap_or(0.0))),
                    ] {
                        ui.label(k);
                        ui.label(v);
                        ui.end_row();
                    }
                });
            });
        });

        ui.add_space(10.0);
        ui.strong(t("Model Report: Factor Theta & Sensitivity", "模型报告：因子相关性参数与灵敏度"));
        let factors = self.bo["factors"].as_array().cloned().unwrap_or_default();
        let thetas = m["theta"].as_array().cloned().unwrap_or_default();
        let mains = m["main_effects"].as_array().cloned().unwrap_or_default();
        let tots = m["total_sensitivities"].as_array().cloned().unwrap_or_default();

        // Sort display order by total sensitivity descending
        let mut order: Vec<usize> = (0..factors.len()).collect();
        order.sort_by(|&a, &b| {
            let ta = tots.get(a).and_then(Value::as_f64).unwrap_or(0.0);
            let tb = tots.get(b).and_then(Value::as_f64).unwrap_or(0.0);
            tb.partial_cmp(&ta).unwrap_or(std::cmp::Ordering::Equal)
        });

        egui::Grid::new(format!("bo_resp_theta_{idx}")).striped(true).spacing([14.0, 4.0]).show(ui, |ui| {
            ui.strong(t("Column", "因子"));
            ui.strong(t("Type", "类型"));
            ui.strong("Theta");
            ui.strong(t("Main Effect", "主效应"));
            ui.strong(t("Total Sensitivity", "总灵敏度"));
            ui.strong(".2  .4  .6  .8");
            ui.end_row();
            for j in order {
                let fnm = factors[j]["name"].as_str().unwrap_or("");
                let fk = factors[j]["kind"].as_str().unwrap_or("");
                let th = thetas.get(j).and_then(Value::as_f64).unwrap_or(0.0);
                let me = mains.get(j).and_then(Value::as_f64).unwrap_or(0.0);
                let ts = tots.get(j).and_then(Value::as_f64).unwrap_or(0.0);
                ui.label(fnm);
                ui.label(fk);
                ui.label(format!("{th:.4}"));
                ui.label(format!("{me:.3}"));
                ui.label(format!("{ts:.3}"));
                let (bar_rect, _) = ui.allocate_exact_size(egui::vec2(120.0, 14.0), egui::Sense::hover());
                let bp = ui.painter_at(bar_rect);
                bp.rect_filled(bar_rect, 1.0, egui::Color32::from_gray(242));
                let tw = (ts.clamp(0.0, 1.0) as f32) * bar_rect.width();
                let mw = (me.clamp(0.0, 1.0) as f32) * bar_rect.width();
                bp.rect_filled(
                    egui::Rect::from_min_size(bar_rect.min, egui::vec2(tw, bar_rect.height())),
                    1.0,
                    egui::Color32::from_rgb(175, 185, 198),
                );
                bp.rect_filled(
                    egui::Rect::from_min_size(bar_rect.min, egui::vec2(mw, bar_rect.height())),
                    1.0,
                    egui::Color32::from_rgb(76, 124, 178),
                );
                ui.end_row();
            }
        });
    }
}

// ---------------------------------------------------------------------------
// Small UI & Plotting Helpers
// ---------------------------------------------------------------------------

fn section_header(ui: &mut egui::Ui, open: &mut bool, title: &str) -> bool {
    let arrow = if *open { "▼" } else { "▶" };
    let resp = ui.horizontal(|ui| {
        if ui
            .add(egui::Button::new(egui::RichText::new(format!("{arrow} {title}")).strong().size(13.5)).frame(false))
            .clicked()
        {
            *open = !*open;
        }
    });
    let _ = resp;
    *open
}

fn fmt_cell(v: &Value) -> String {
    if let Some(f) = v.as_f64() {
        if f.abs() >= 1000.0 {
            format!("{f:.1}")
        } else if f.abs() >= 10.0 {
            format!("{f:.3}")
        } else {
            format!("{f:.4}")
        }
    } else if let Some(s) = v.as_str() {
        s.to_owned()
    } else {
        String::new()
    }
}

fn metric_label(k: &str) -> &'static str {
    match k {
        "bayes_desirability" => "Bayesian Desirability",
        "bayes_desirability_sd" => "Desirability Std Dev",
        "ucb" => "Upper Confidence Bound",
        "multimodel_var" => "Multimodel Variance",
        "maxpro_score" => "MaxPro Space Filling",
        _ => "Expected Improvement",
    }
}

fn scatter_axis_label(k: &str) -> &'static str {
    match k {
        "des" => "Bayesian Desirability",
        "sd" => "Desirability Std Dev",
        "ei" => "Expected Improvement",
        "ucb" => "UCB",
        "mvar" => "Multimodel Variance",
        _ => "MaxPro",
    }
}

fn axis_combo(ui: &mut egui::Ui, id: &str, val: &mut String) {
    egui::ComboBox::from_id_salt(id)
        .selected_text(scatter_axis_label(val))
        .width(120.0)
        .show_ui(ui, |ui| {
            for k in ["des", "sd", "ei", "ucb", "mvar", "maxpro"] {
                ui.selectable_value(val, k.into(), scatter_axis_label(k));
            }
        });
}

fn draw_acq_cell(
    ui: &mut egui::Ui,
    sl: &Value,
    key: &str,
    ylo: f64,
    yhi: f64,
    color: egui::Color32,
    w: f32,
    h: f32,
) -> Option<(String, Value)> {
    let (rect, resp) = ui.allocate_exact_size(egui::vec2(w, h), egui::Sense::click_and_drag());
    let p = ui.painter_at(rect);
    p.rect_filled(rect, 0.0, egui::Color32::WHITE);
    p.rect_stroke(rect, 0.0, egui::Stroke::new(0.7_f32, egui::Color32::from_gray(190)), egui::StrokeKind::Inside);
    let plot = rect.shrink2(egui::vec2(4.0, 4.0));
    let fname = sl["factor"].as_str().unwrap_or("").to_owned();
    let kind = sl["kind"].as_str().unwrap_or("continuous");
    let vals = sl[key].as_array()?;
    let map_y = |v: f64| -> f32 {
        let f = ((v - ylo) / (yhi - ylo).max(1e-12)).clamp(0.0, 1.0) as f32;
        plot.bottom() - f * plot.height()
    };
    if kind == "continuous" || kind == "mixture" {
        let lo = sl["low"].as_f64().unwrap_or(0.0);
        let hi = sl["high"].as_f64().unwrap_or(1.0);
        let cur = sl["current"].as_f64().unwrap_or(lo);
        let xs = sl["x"].as_array()?;
        let n = xs.len().min(vals.len());
        if n < 2 {
            return None;
        }
        let map_x = |v: f64| -> f32 {
            let f = ((v - lo) / (hi - lo).max(1e-12)).clamp(0.0, 1.0) as f32;
            plot.left() + f * plot.width()
        };
        let pts: Vec<egui::Pos2> = (0..n)
            .map(|i| egui::pos2(map_x(xs[i].as_f64().unwrap_or(lo)), map_y(vals[i].as_f64().unwrap_or(0.0))))
            .collect();
        p.add(egui::Shape::line(pts, egui::Stroke::new(1.4_f32, color)));
        let cx = map_x(cur);
        p.line_segment(
            [egui::pos2(cx, plot.top()), egui::pos2(cx, plot.bottom())],
            egui::Stroke::new(1.0_f32, egui::Color32::from_rgb(205, 36, 48)),
        );
        if resp.clicked() || resp.drag_stopped() {
            if let Some(pos) = resp.interact_pointer_pos() {
                let frac = ((pos.x - plot.left()) / plot.width().max(1.0)).clamp(0.0, 1.0) as f64;
                return Some((fname, native!(lo + frac * (hi - lo))));
            }
        }
    } else {
        let levels = sl["levels"].as_array()?;
        let cur = sl["current"].as_str().unwrap_or("");
        let nl = levels.len().min(vals.len());
        if nl == 0 {
            return None;
        }
        let step = plot.width() / nl as f32;
        for li in 0..nl {
            let cx = plot.left() + (li as f32 + 0.5) * step;
            let is_cur = levels[li].as_str() == Some(cur);
            p.circle_filled(
                egui::pos2(cx, map_y(vals[li].as_f64().unwrap_or(0.0))),
                if is_cur { 3.5 } else { 2.5 },
                if is_cur { egui::Color32::from_rgb(205, 36, 48) } else { color },
            );
        }
        if resp.clicked() {
            if let Some(pos) = resp.interact_pointer_pos() {
                let li = (((pos.x - plot.left()) / step).floor() as isize).clamp(0, (nl - 1) as isize) as usize;
                if let Some(s) = levels[li].as_str() {
                    return Some((fname, native!(s.to_owned())));
                }
            }
        }
    }
    None
}

fn draw_profiler_cell(
    ui: &mut egui::Ui,
    sl: &Value,
    resp_idx: Option<usize>,
    ylo: f64,
    yhi: f64,
    w: f32,
    h: f32,
) -> Option<(String, Value)> {
    let (rect, resp) = ui.allocate_exact_size(egui::vec2(w, h), egui::Sense::click_and_drag());
    let p = ui.painter_at(rect);
    p.rect_filled(rect, 0.0, egui::Color32::WHITE);
    p.rect_stroke(rect, 0.0, egui::Stroke::new(0.8_f32, egui::Color32::from_gray(180)), egui::StrokeKind::Inside);

    let plot = rect.shrink2(egui::vec2(6.0, 6.0));
    let fname = sl["factor"].as_str().unwrap_or("").to_owned();
    let kind = sl["kind"].as_str().unwrap_or("continuous");
    let map_y = |v: f64| -> f32 {
        let f = ((v - ylo) / (yhi - ylo).max(1e-12)).clamp(0.0, 1.0) as f32;
        plot.bottom() - f * plot.height()
    };

    if kind == "continuous" || kind == "mixture" {
        let lo = sl["low"].as_f64().unwrap_or(0.0);
        let hi = sl["high"].as_f64().unwrap_or(1.0);
        let cur = sl["current"].as_f64().unwrap_or(lo);
        let xs = sl["x"].as_array()?;
        let n = xs.len();
        if n < 2 {
            return None;
        }
        let map_x = |v: f64| -> f32 {
            let f = ((v - lo) / (hi - lo).max(1e-12)).clamp(0.0, 1.0) as f32;
            plot.left() + f * plot.width()
        };

        if let Some(ri) = resp_idx {
            let means = sl["means"][ri].as_array()?;
            let lo95 = sl["lo95"][ri].as_array()?;
            let hi95 = sl["hi95"][ri].as_array()?;
            // Shaded 95% CI polygon (quad strips)
            let fill_c = egui::Color32::from_rgba_unmultiplied(150, 185, 225, 80);
            for i in 0..(n - 1) {
                let x0 = map_x(xs[i].as_f64().unwrap_or(lo));
                let x1 = map_x(xs[i + 1].as_f64().unwrap_or(hi));
                let poly = vec![
                    egui::pos2(x0, map_y(hi95[i].as_f64().unwrap_or(0.0))),
                    egui::pos2(x1, map_y(hi95[i + 1].as_f64().unwrap_or(0.0))),
                    egui::pos2(x1, map_y(lo95[i + 1].as_f64().unwrap_or(0.0))),
                    egui::pos2(x0, map_y(lo95[i].as_f64().unwrap_or(0.0))),
                ];
                p.add(egui::Shape::convex_polygon(poly, fill_c, egui::Stroke::NONE));
            }
            let pts: Vec<egui::Pos2> = (0..n)
                .map(|i| egui::pos2(map_x(xs[i].as_f64().unwrap_or(lo)), map_y(means[i].as_f64().unwrap_or(0.0))))
                .collect();
            p.add(egui::Shape::line(pts, egui::Stroke::new(1.5_f32, egui::Color32::from_rgb(20, 28, 40))));
        } else {
            let ds = sl["desirability"].as_array()?;
            let pts: Vec<egui::Pos2> = (0..n)
                .map(|i| egui::pos2(map_x(xs[i].as_f64().unwrap_or(lo)), map_y(ds[i].as_f64().unwrap_or(0.0))))
                .collect();
            p.add(egui::Shape::line(pts, egui::Stroke::new(1.5_f32, egui::Color32::from_rgb(38, 102, 168))));
        }

        // Current X crosshair
        let cx = map_x(cur);
        p.line_segment(
            [egui::pos2(cx, plot.top()), egui::pos2(cx, plot.bottom())],
            egui::Stroke::new(1.2_f32, egui::Color32::from_rgb(205, 36, 48)),
        );

        if resp.clicked() || resp.drag_stopped() {
            if let Some(pos) = resp.interact_pointer_pos() {
                let frac = ((pos.x - plot.left()) / plot.width().max(1.0)).clamp(0.0, 1.0) as f64;
                let nv = lo + frac * (hi - lo);
                return Some((fname, native!(nv)));
            }
        }
    } else {
        let levels = sl["levels"].as_array()?;
        let cur = sl["current"].as_str().unwrap_or("");
        let nl = levels.len();
        if nl == 0 {
            return None;
        }
        let step = plot.width() / nl as f32;
        for (li, lv) in levels.iter().enumerate() {
            let cx = plot.left() + (li as f32 + 0.5) * step;
            let is_cur = lv.as_str() == Some(cur);
            if let Some(ri) = resp_idx {
                let mv = sl["means"][ri][li].as_f64().unwrap_or(0.0);
                let l95 = sl["lo95"][ri][li].as_f64().unwrap_or(mv);
                let h95 = sl["hi95"][ri][li].as_f64().unwrap_or(mv);
                p.line_segment(
                    [egui::pos2(cx, map_y(l95)), egui::pos2(cx, map_y(h95))],
                    egui::Stroke::new(1.5_f32, egui::Color32::from_rgb(80, 130, 195)),
                );
                p.circle_filled(
                    egui::pos2(cx, map_y(mv)),
                    if is_cur { 4.0 } else { 3.0 },
                    if is_cur { egui::Color32::from_rgb(205, 36, 48) } else { egui::Color32::from_rgb(25, 35, 50) },
                );
            } else {
                let dv = sl["desirability"][li].as_f64().unwrap_or(0.0);
                p.circle_filled(
                    egui::pos2(cx, map_y(dv)),
                    if is_cur { 4.0 } else { 3.0 },
                    if is_cur { egui::Color32::from_rgb(205, 36, 48) } else { egui::Color32::from_rgb(38, 102, 168) },
                );
            }
            if is_cur {
                p.line_segment(
                    [egui::pos2(cx, plot.top()), egui::pos2(cx, plot.bottom())],
                    egui::Stroke::new(1.0_f32, egui::Color32::from_rgba_unmultiplied(205, 36, 48, 140)),
                );
            }
        }
        if resp.clicked() {
            if let Some(pos) = resp.interact_pointer_pos() {
                let li = (((pos.x - plot.left()) / step).floor() as isize).clamp(0, (nl - 1) as isize) as usize;
                if let Some(s) = levels[li].as_str() {
                    return Some((fname, native!(s.to_owned())));
                }
            }
        }
    }
    None
}

fn draw_actual_vs_pred_plot(ui: &mut egui::Ui, m: &Value) {
    let (Some(ya), Some(yp)) = (m["y_actual"].as_array(), m["y_loo"].as_array()) else {
        return;
    };
    let n = ya.len().min(yp.len());
    if n == 0 {
        return;
    }
    let (rect, _) = ui.allocate_exact_size(egui::vec2(300.0, 220.0), egui::Sense::hover());
    let p = ui.painter_at(rect);
    p.rect_filled(rect, 3.0, egui::Color32::WHITE);
    p.rect_stroke(rect, 3.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(200)), egui::StrokeKind::Inside);

    let plot = egui::Rect::from_min_max(
        egui::pos2(rect.left() + 48.0, rect.top() + 12.0),
        egui::pos2(rect.right() - 14.0, rect.bottom() - 28.0),
    );
    p.rect_stroke(plot, 0.0, egui::Stroke::new(1.0_f32, egui::Color32::from_gray(170)), egui::StrokeKind::Inside);

    let (mut lo, mut hi) = (f64::INFINITY, f64::NEG_INFINITY);
    for i in 0..n {
        let a = ya[i].as_f64().unwrap_or(0.0);
        let b = yp[i].as_f64().unwrap_or(0.0);
        if a.is_finite() {
            lo = lo.min(a);
            hi = hi.max(a);
        }
        if b.is_finite() {
            lo = lo.min(b);
            hi = hi.max(b);
        }
    }
    if !lo.is_finite() || (hi - lo).abs() < 1e-9 {
        lo = 0.0;
        hi = 1.0;
    }
    let pad = (hi - lo) * 0.08;
    lo -= pad;
    hi += pad;
    let map = |x: f64, y: f64| -> egui::Pos2 {
        let fx = ((x - lo) / (hi - lo)).clamp(0.0, 1.0) as f32;
        let fy = ((y - lo) / (hi - lo)).clamp(0.0, 1.0) as f32;
        egui::pos2(plot.left() + fx * plot.width(), plot.bottom() - fy * plot.height())
    };
    // 45-degree reference line
    p.line_segment([map(lo, lo), map(hi, hi)], egui::Stroke::new(1.2_f32, egui::Color32::from_rgb(205, 50, 60)));
    for i in 0..n {
        let a = ya[i].as_f64().unwrap_or(0.0);
        let b = yp[i].as_f64().unwrap_or(0.0);
        p.circle_filled(map(b, a), 3.5, egui::Color32::from_rgb(44, 108, 178));
    }
    p.text(
        egui::pos2(plot.center().x, rect.bottom() - 3.0),
        egui::Align2::CENTER_BOTTOM,
        "Predicted (LOO)",
        egui::FontId::proportional(10.5),
        egui::Color32::from_gray(70),
    );
}
