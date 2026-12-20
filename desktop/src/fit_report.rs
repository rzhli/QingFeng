//! Standard Least Squares report: whole-model column and effect panels.
use crate::{i18n::t, model::{Column, ReportNode, subtree_end}};
use eframe::egui::{self, Color32, RichText, Ui};
use std::collections::{HashMap, HashSet};

#[derive(Default)]
pub struct Action {
    pub response: String,
    pub delete: bool,
    pub effects: Vec<usize>,
    pub save_column: Option<String>,
    pub open_profiler: bool,
    pub open_contour: bool,
    pub open_optimization: bool,
    pub open_validation: bool,
    pub edit_effects: Option<Vec<Vec<String>>>,
}

pub fn label(value: &str) -> String {
    let translated = match value {
        "Fit Group" => t("Fit Group", "拟合组"),
        "Whole Model" => t("Whole Model", "整体模型"),
        "Effect Summary" => t("Effect Summary", "效应汇总"),
        "Actual by Predicted Plot" => t("Actual by Predicted Plot", "“预测值-实际值”图"),
        "Residual by Predicted Plot" => t("Residual by Predicted Plot", "“预测值-残差”图"),
        "Residual by Row Plot" => t("Residual by Row Plot", "“行号-残差”图"),
        "Studentized Residuals" => t("Studentized Residuals", "学生化残差"),
        "Residual Normal Quantile Plot" => t("Residual Normal Quantile Plot", "残差正态分位数图"),
        "Response Surface" => t("Response Surface", "响应曲面"),
        "Solution" => t("Solution", "解"),
        "Canonical Curvature" => t("Canonical Curvature", "典则曲率"),
        "Variable" => t("Variable", "变量"),
        "Critical Value" => t("Critical Value", "临界值"),
        "Eigenvalues and Eigenvectors" => t("Eigenvalues and Eigenvectors", "特征值和特征向量"),
        "Eigenvalue" => t("Eigenvalue", "特征值"),
        "Residual" => t("Residual", "残差"),
        "Ordinary" => t("Ordinary", "普通"),
        "Prob<DW" => t("Prob<DW", "概率<DW"),
        "Leverage Plot" => t("Leverage Plot", "杠杆图"),
        "Summary of Fit" => t("Summary of Fit", "拟合汇总"),
        "Analysis of Variance" => t("Analysis of Variance", "方差分析"),
        "Lack Of Fit" => t("Lack Of Fit", "失拟"),
        "Parameter Estimates" => t("Parameter Estimates", "参数估计值"),
        "Uncoded Estimate" => t("Uncoded Estimate", "未编码的估计值"),
        "Effect Tests" => t("Effect Tests", "效应检验"),
        "Correlation of Estimates" => t("Correlation of Estimates", "估计值相关性"),
        "Durbin-Watson" => t("Durbin-Watson", "Durbin-Watson"),
        "Number of Obs." => t("Number of Obs.", "观测数"),
        "AutoCorrelation" => t("AutoCorrelation", "自相关"),
        "Press" => t("Press", "PRESS"),
        "Press RMSE" => t("Press RMSE", "PRESS 均方根误差"),
        "Max RSq" => t("Max RSq", "最大 R 方"),
        "Corr" => t("Corr", "相关性"),
        "Source" => t("Source", "源"),
        "Term" => t("Term", "项"),
        "Estimate" => t("Estimate", "估计值"),
        "Std Error" => t("Std Error", "标准误差"),
        "RSquare" => t("RSquare", "R 方"),
        "RSquare Adj" => t("RSquare Adj", "调整 R 方"),
        "Root Mean Square Error" => t("Root Mean Square Error", "均方根误差"),
        "Mean of Response" => t("Mean of Response", "响应均值"),
        "Observations (or Sum Wgts)" => t("Observations (or Sum Wgts)", "观测数（或权重和）"),
        "Model" => t("Model", "模型"),
        "Error" => t("Error", "误差"),
        "C. Total" => t("C. Total", "校正总和"),
        "Pure Error" => t("Pure Error", "纯误差"),
        "Total Error" => t("Total Error", "总误差"),
        "DF" => t("DF", "自由度"),
        "Sum of Squares" => t("Sum of Squares", "平方和"),
        "Mean Square" => t("Mean Square", "均方"),
        "F Ratio" => t("F Ratio", "F 比"),
        "Prob > F" => t("Prob > F", "概率 > F"),
        "PValue" => t("p-Value", "p 值"),
        "Validation Set Comparison" => t("Validation Set Comparison", "独立验证集对照"),
        "Step History" => t("Step History", "逐步历史"),
        _ => value,
    };
    if let Some(y) = value.strip_prefix("Response ") {
        format!("{} “{}”", t("Response", "响应"), y.trim_matches('"'))
    } else { translated.to_owned() }
}

#[inline]
fn effect_summary_id(report_id: egui::Id, node_id: usize) -> egui::Id {
    report_id.with(("effect_summary", node_id))
}

/// Estimate the natural flat width needed for a single outline section (so each child
/// section under Whole Model sizes its own header band snugly without huge empty bars).
fn estimate_section_width(ctx: &egui::Context, report_id: egui::Id, nodes: &[ReportNode]) -> f32 {
    let mut need = 220.0_f32;
    if let Some(head) = nodes.first() {
        need = need.max(label(&head.text).chars().count() as f32 * 8.5 + 70.0);
    }
    for node in nodes {
        if node.kind == "plot" {
            need = need.max(375.0);
            continue;
        }
        if node.kind != "table" {
            continue;
        }
        if node.meta["presentation"] == "effect_summary" {
            let max_src = node
                .rows
                .iter()
                .filter_map(|r| r.first())
                .map(|s| s.chars().count())
                .max()
                .unwrap_or(10);
            let es_id = effect_summary_id(report_id, node.id);
            let (inline_mode, fdr) = ctx.data(|d| {
                (
                    d.get_temp::<u8>(es_id.with("inline_mode")).unwrap_or(0),
                    d.get_temp::<bool>(es_id.with("fdr")).unwrap_or(false),
                )
            });
            let w = (max_src as f32 * 8.0).max(74.0) + if fdr { 365.0 } else { 325.0 };
            let min_w = if inline_mode == 2 { 550.0 } else { 0.0 };
            need = need.max(w.max(min_w));
            continue;
        }
        if node.columns == ["Statistic", "Value"]
            && node.rows.iter().any(|r| r.first().is_some_and(|v| v == "RSquare"))
        {
            need = need.max(360.0);
            continue;
        }
        let ncols = node.columns.len().max(node.rows.first().map_or(0, Vec::len));
        if ncols == 0 {
            continue;
        }
        let mut col_chars = vec![0usize; ncols];
        for (ci, h) in node.columns.iter().enumerate() {
            col_chars[ci] = col_chars[ci].max(label(h).chars().count());
        }
        for row in &node.rows {
            for (ci, cell) in row.iter().enumerate().take(ncols) {
                col_chars[ci] = col_chars[ci].max(cell.chars().count());
            }
        }
        let row_w: f32 = col_chars
            .iter()
            .map(|&c| (c as f32 * 6.9).max(34.0))
            .sum::<f32>()
            + (ncols.saturating_sub(1) as f32) * 12.0
            + 36.0;
        need = need.max(row_w);
    }
    need.min(920.0)
}

/// Paint a crisp small downward triangle (avoids missing Unicode ▾ glyph tofu boxes).
fn paint_down_triangle(p: &egui::Painter, center: egui::Pos2, color: Color32) {
    p.add(egui::Shape::convex_polygon(
        vec![
            center + egui::vec2(-3.5, -2.0),
            center + egui::vec2(3.5, -2.0),
            center + egui::vec2(0.0, 2.5),
        ],
        color,
        egui::Stroke::NONE,
    ));
}

/// Paint crisp vector modeling-type icons (blue triangle, 3 red bars, 3 green bars).
fn paint_modeling_icon(ui: &mut Ui, modeling: &str) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(13.0, 13.0), egui::Sense::hover());
    let p = ui.painter();
    match modeling {
        "Continuous" => {
            let fill = Color32::from_rgb(56, 154, 236);
            p.add(egui::Shape::convex_polygon(
                vec![
                    egui::pos2(rect.left() + 1.0, rect.bottom() - 1.5),
                    egui::pos2(rect.right() - 1.0, rect.bottom() - 1.5),
                    egui::pos2(rect.right() - 1.0, rect.top() + 1.5),
                ],
                fill,
                egui::Stroke::NONE,
            ));
        }
        "Ordinal" => {
            let fill = Color32::from_rgb(48, 166, 84);
            let heights = [4.0_f32, 7.0, 10.5];
            for (k, h) in heights.into_iter().enumerate() {
                let x = rect.left() + 1.0 + k as f32 * 4.0;
                let bar = egui::Rect::from_min_max(
                    egui::pos2(x, rect.bottom() - 1.5 - h),
                    egui::pos2(x + 2.8, rect.bottom() - 1.5),
                );
                p.rect_filled(bar, 0.0, fill);
            }
        }
        _ => {
            let fill = Color32::from_rgb(212, 52, 62);
            let heights = [6.5_f32, 10.5, 4.5];
            for (k, h) in heights.into_iter().enumerate() {
                let x = rect.left() + 1.0 + k as f32 * 4.0;
                let bar = egui::Rect::from_min_max(
                    egui::pos2(x, rect.bottom() - 1.5 - h),
                    egui::pos2(x + 2.8, rect.bottom() - 1.5),
                );
                p.rect_filled(bar, 0.0, fill);
            }
        }
    }
}

pub fn show(ui: &mut Ui, report_seq: u64, nodes: &[ReportNode], columns: &[Column], paths: &[String],
    textures: &mut HashMap<String, Result<egui::TextureHandle, String>>, busy: bool) -> (Option<Action>, Vec<usize>) {
    let mut action = None;
    let mut missing_plots = Vec::new();
    // New analysis gets independent selection/FDR/collapse state; lazy plot arrivals keep report_seq unchanged.
    ui.push_id(("fit_report", report_seq), |ui| {
        let report_id = ui.id();
        render(ui, report_id, nodes, columns, paths, textures, 0, nodes.len(), "", busy, &mut action, &mut missing_plots);
    });
    (action, missing_plots)
}

#[allow(clippy::too_many_arguments)]
fn render(ui: &mut Ui, report_id: egui::Id, nodes: &[ReportNode], columns: &[Column], paths: &[String],
    textures: &mut HashMap<String, Result<egui::TextureHandle, String>>, start: usize,
    end: usize, response: &str, busy: bool, action: &mut Option<Action>, missing_plots: &mut Vec<usize>) {
    let mut i = start;
    while i < end {
        let node = &nodes[i];
        if node.kind == "outline" {
            let next = subtree_end(nodes, i, end);
            let layout = node.meta["layout"].as_str().unwrap_or("");
            let response = node.meta["response"].as_str().unwrap_or(response);
            let id = ui.make_persistent_id(("outline", node.id));
            let default_open = node.meta["default_open"].as_bool().unwrap_or(true);
            let heading_width = if matches!(layout, "fit_group" | "fit_response" | "whole_model" | "fit_effect") {
                ui.available_width()
            } else {
                estimate_section_width(ui.ctx(), report_id, &nodes[i..next]).min(ui.available_width())
            };
            egui::collapsing_header::CollapsingState::load_with_default_open(ui.ctx(), id, default_open)
                .show_header(ui, |ui| {
                    let band = egui::Rect::from_min_size(ui.cursor().min,
                        egui::vec2((heading_width-20.0).max(1.0),ui.spacing().interact_size.y));
                    ui.painter().rect_filled(band,0.0,if ui.visuals().dark_mode {ui.visuals().faint_bg_color} else {Color32::from_gray(235)});
                    if matches!(layout, "fit_group" | "fit_response" | "fit_effect") {
                        let menu = ui.menu_button("  ", |ui| {
                            if matches!(layout, "fit_group" | "fit_response") {
                                ui.menu_button(t("Factor Profiling", "因子刻画"), |ui| {
                                    if ui.add_enabled(!busy, egui::Button::new(t("Profiler", "刻画器"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_profiler: true, ..Default::default() });
                                        ui.close();
                                    }
                                    if ui.add_enabled(!busy, egui::Button::new(t("Contour Profiler", "等高线刻画器"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_contour: true, ..Default::default() });
                                        ui.close();
                                    }
                                    if ui.add_enabled(!busy, egui::Button::new(t("Optimization", "合意性优化"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_profiler: true, open_optimization: true, ..Default::default() });
                                        ui.close();
                                    }
                                    if ui.add_enabled(!busy, egui::Button::new(t("Validation Set Comparison", "独立验证集对照"))).clicked() {
                                        *action = Some(Action { response: response.into(), open_validation: true, ..Default::default() });
                                        ui.close();
                                    }
                                });
                                ui.menu_button(t("Save Columns", "保存列"), |ui| {
                                    for (kind, en, zh) in [
                                        ("prediction_formula", "Prediction Formula", "预测公式"),
                                        ("residuals", "Residuals", "残差"),
                                        ("studentized_residuals", "Studentized Residuals", "学生化残差"),
                                        ("mean_ci", "Mean Confidence Interval", "均值置信区间"),
                                        ("indiv_ci", "Indiv Confidence Interval", "单值置信区间"),
                                        ("pred_var", "Prediction Variance Formula", "预测方差"),
                                        ("cooks_d", "Cook's D Influence", "Cook 距离影响"),
                                        ("hats", "Hats", "帽子值"),
                                    ] {
                                        if ui.add_enabled(!busy, egui::Button::new(t(en, zh))).clicked() {
                                            *action = Some(Action {
                                                response: response.into(),
                                                save_column: Some(kind.into()),
                                                ..Default::default()
                                            });
                                            ui.close();
                                        }
                                    }
                                });
                                ui.separator();
                            }
                            if !response.is_empty() && ui.add_enabled(!busy, egui::Button::new(t("Relaunch", "重新启动"))).clicked() {
                                *action = Some(Action { response: response.into(), ..Default::default() }); ui.close();
                            }
                            if ui.button(t("Copy Section Text", "复制节文本")).clicked() {
                                let text = nodes[i..next].iter().map(|n| if n.kind == "table" {
                                    n.rows.iter().map(|r|r.join("\t")).collect::<Vec<_>>().join("\n")
                                } else {n.text.clone()}).collect::<Vec<_>>().join("\n");
                                ui.ctx().copy_text(text); ui.close();
                            }
                        });
                        let c = menu.response.rect.center();
                        ui.painter().add(egui::Shape::convex_polygon(vec![c+egui::vec2(-4.,-2.),c+egui::vec2(4.,-2.),c+egui::vec2(0.,3.)],Color32::from_rgb(190,40,40),egui::Stroke::NONE));
                    }
                    ui.strong(if layout == "fit_effect" {node.text.clone()} else {label(&node.text)});
                }).body(|ui| {
                    if layout == "fit_response" {
                        let mut whole_range = None;
                        let mut leverage_ranges = Vec::new();
                        let mut extra_ranges = Vec::new();
                        let mut child = i + 1;
                        while child < next {
                            let tail = subtree_end(nodes, child, next);
                            if whole_range.is_none() && nodes[child].meta["layout"] == "whole_model" {
                                whole_range = Some((child, tail));
                            } else if nodes[child].meta["layout"] == "fit_effect" {
                                leverage_ranges.push((child, tail));
                            } else {
                                extra_ranges.push((child, tail));
                            }
                            child = tail;
                        }
                        if let Some((ws, we)) = whole_range {
                            // Split Whole Model into compact upper sections (Effect Summary + Actual by Predicted)
                            // that sit beside the multi-column Effect Leverage Plots panel on Row 1, and full-width
                            // lower tables/diagnostics (Summary of Fit, ANOVA, Lack Of Fit, Parameter Estimates, ...)
                            // on Row 2 so wide tables never push the Leverage Plots off-screen.
                            let mut upper_end = ws + 1;
                            while upper_end < we {
                                let c_tail = subtree_end(nodes, upper_end, we);
                                if nodes[upper_end].kind == "outline"
                                    && matches!(nodes[upper_end].text.as_str(), "Effect Summary" | "Actual by Predicted Plot")
                                {
                                    upper_end = c_tail;
                                } else {
                                    break;
                                }
                            }
                            let editing_inline = nodes[ws..upper_end].iter().any(|n| {
                                n.kind == "table"
                                    && n.meta["presentation"] == "effect_summary"
                                    && ui
                                        .ctx()
                                        .data(|d| d.get_temp::<u8>(effect_summary_id(report_id, n.id).with("inline_mode")))
                                        .unwrap_or(0)
                                        == 2
                            });
                            let min_top_w = if editing_inline { 575.0 } else { 380.0 };
                            let top_w = estimate_section_width(ui.ctx(), report_id, &nodes[ws..upper_end]).max(min_top_w);
                            let whole_id = ui.make_persistent_id(("outline", nodes[ws].id));
                            let mut whole_open = true;
                            let card_w = 288.0_f32;
                            let gap = 10.0_f32;
                            // Estimate how many rows of leverage plots fit within the exact vertical height
                            // of the left Whole Model upper section (Effect Summary + Actual by Predicted).
                            // Use that row budget so the bottom of Effect Leverage Plots aligns with the
                            // bottom of Actual by Predicted Plot, and grow columns horizontally as needed.
                            let left_h_key = ui.make_persistent_id(("whole_upper_height", report_id, nodes[ws].id));
                            let left_upper_h = ui
                                .ctx()
                                .data(|d| d.get_temp::<f32>(left_h_key))
                                .unwrap_or(620.0)
                                .max(300.0);
                            let header_h = ui.spacing().interact_size.y + 8.0;
                            let body_budget_h = (left_upper_h - header_h).max(240.0);
                            let est_card_h = 244.0_f32;
                            let max_rows = (((body_budget_h + 24.0) / est_card_h).floor() as usize).max(1);
                            let n_lev = leverage_ranges.len();
                            let cols = if n_lev == 0 {
                                1
                            } else {
                                n_lev.div_ceil(max_rows).max(1)
                            };
                            let grid_w = (cols as f32 * card_w + cols.saturating_sub(1) as f32 * gap + 12.0)
                                .max(card_w);
                            ui.horizontal_top(|ui| {
                                ui.spacing_mut().item_spacing.x = 12.0;
                                let left_resp = ui.vertical(|ui| {
                                    ui.set_width(top_w);
                                    ui.set_max_width(top_w);
                                    let whole_default_open = nodes[ws].meta["default_open"].as_bool().unwrap_or(true);
                                    let state = egui::collapsing_header::CollapsingState::load_with_default_open(
                                        ui.ctx(),
                                        whole_id,
                                        whole_default_open,
                                    );
                                    whole_open = state.is_open();
                                    state
                                        .show_header(ui, |ui| {
                                            let band = egui::Rect::from_min_size(
                                                ui.cursor().min,
                                                egui::vec2((top_w - 20.0).max(1.0), ui.spacing().interact_size.y),
                                            );
                                            ui.painter().rect_filled(
                                                band,
                                                0.0,
                                                if ui.visuals().dark_mode { ui.visuals().faint_bg_color } else { Color32::from_gray(235) },
                                            );
                                            ui.strong(label(&nodes[ws].text));
                                        })
                                        .body(|ui| {
                                            render(ui, report_id, nodes, columns, paths, textures, ws + 1, upper_end, response, busy, action, missing_plots);
                                        });
                                });
                                let measured_h = left_resp.response.rect.height();
                                if measured_h > 120.0 && (measured_h - left_upper_h).abs() > 2.0 {
                                    ui.ctx().data_mut(|d| d.insert_temp(left_h_key, measured_h));
                                }
                                if !leverage_ranges.is_empty() {
                                    ui.vertical(|ui| {
                                        ui.set_width(grid_w);
                                        ui.set_max_width(grid_w);
                                        let lev_id = ui.make_persistent_id(("effect_leverage_group", node.id));
                                        let group_title = format!(
                                            "{} ({})",
                                            t("Effect Leverage Plots", "效应杠杆图"),
                                            leverage_ranges.len()
                                        );
                                        egui::collapsing_header::CollapsingState::load_with_default_open(
                                            ui.ctx(),
                                            lev_id,
                                            true,
                                        )
                                        .show_header(ui, |ui| {
                                            let band = egui::Rect::from_min_size(
                                                ui.cursor().min,
                                                egui::vec2((grid_w - 24.0).max(1.0), ui.spacing().interact_size.y),
                                            );
                                            ui.painter().rect_filled(
                                                band,
                                                0.0,
                                                if ui.visuals().dark_mode { ui.visuals().faint_bg_color } else { Color32::from_gray(235) },
                                            );
                                            ui.strong(group_title);
                                        })
                                        .body(|ui| {
                                            for row_chunk in leverage_ranges.chunks(cols) {
                                                ui.horizontal_top(|ui| {
                                                    ui.spacing_mut().item_spacing.x = gap;
                                                    for &(cs, ce) in row_chunk {
                                                        ui.vertical(|ui| {
                                                            ui.set_width(card_w);
                                                            ui.set_max_width(card_w);
                                                            render(ui, report_id, nodes, columns, paths, textures, cs, ce, response, busy, action, missing_plots);
                                                        });
                                                    }
                                                });
                                                ui.add_space(4.0);
                                            }
                                        });
                                    });
                                }
                            });
                            if whole_open && upper_end < we {
                                ui.indent(("whole_lower", nodes[ws].id), |ui| {
                                    render(ui, report_id, nodes, columns, paths, textures, upper_end, we, response, busy, action, missing_plots);
                                });
                            }
                        } else if !leverage_ranges.is_empty() {
                            let card_w = 288.0_f32;
                            let gap = 10.0_f32;
                            let avail_w = (ui.clip_rect().width() - 36.0).max(card_w);
                            let cols = (((avail_w + gap) / (card_w + gap)).floor() as usize)
                                .clamp(1, leverage_ranges.len().clamp(1, 4));
                            for row_chunk in leverage_ranges.chunks(cols) {
                                ui.horizontal_top(|ui| {
                                    ui.spacing_mut().item_spacing.x = gap;
                                    for &(cs, ce) in row_chunk {
                                        ui.vertical(|ui| {
                                            ui.set_width(card_w);
                                            ui.set_max_width(card_w);
                                            render(ui, report_id, nodes, columns, paths, textures, cs, ce, response, busy, action, missing_plots);
                                        });
                                    }
                                });
                                ui.add_space(4.0);
                            }
                        }
                        for &(cs, ce) in &extra_ranges {
                            render(ui, report_id, nodes, columns, paths, textures, cs, ce, response, busy, action, missing_plots);
                        }
                    } else if layout == "fit_effect" {
                        // Skip the redundant "Leverage Plot" sub-outline directly under each effect
                        // card so more rows of leverage plots fit cleanly beside Actual by Predicted.
                        let mut c = i + 1;
                        while c < next {
                            let c_tail = subtree_end(nodes, c, next);
                            if nodes[c].kind == "outline" && nodes[c].text == "Leverage Plot" {
                                render(ui, report_id, nodes, columns, paths, textures, c + 1, c_tail, response, busy, action, missing_plots);
                            } else {
                                render(ui, report_id, nodes, columns, paths, textures, c, c_tail, response, busy, action, missing_plots);
                            }
                            c = c_tail;
                        }
                    } else {render(ui, report_id, nodes, columns, paths, textures, i + 1, next, response, busy, action, missing_plots);}
                });
            i = next; continue;
        }
        match node.kind.as_str() {
            "table" if node.meta["presentation"] == "effect_summary" => effect_summary(ui, report_id, node, columns, response, busy, action),
            "table" => table(ui, node),
            "plot" => plot(ui, report_id, node, paths, textures, missing_plots),
            "title" | "text" => {ui.label(label(&node.text));},
            _ => {},
        }
        i += 1;
    }
}

fn number(row: &[String], index: usize) -> f64 {
    row.get(index).and_then(|v|v.parse::<f64>().ok()).unwrap_or(f64::NAN)
}

fn is_strict_subeffect(sub: &[String], sup: &[String]) -> bool {
    if sub.is_empty() || sub.len() >= sup.len() {
        return false;
    }
    let mut remaining: Vec<&str> = sup.iter().map(String::as_str).collect();
    for term in sub {
        if let Some(pos) = remaining.iter().position(|t| *t == term.as_str()) {
            remaining.swap_remove(pos);
        } else {
            return false;
        }
    }
    true
}

#[allow(clippy::too_many_arguments)]
fn effect_summary(ui: &mut Ui, report_id: egui::Id, node: &ReportNode, columns: &[Column], response: &str, busy: bool, action: &mut Option<Action>) {
    let id = effect_summary_id(report_id, node.id);
    let mut fdr = ui.ctx().data_mut(|d|d.get_temp::<bool>(id.with("fdr"))).unwrap_or(false);
    let mut selected = ui.ctx().data_mut(|d|d.get_temp::<HashSet<usize>>(id.with("selected"))).unwrap_or_default();
    let log_col = if fdr {2} else {1}; let p_col = if fdr {4} else {3};
    let mut order: Vec<_> = (0..node.rows.len()).collect();
    order.sort_by(|a,b|number(&node.rows[*b],log_col).total_cmp(&number(&node.rows[*a],log_col)));
    let max = node.rows.iter().map(|r|number(r,log_col)).filter(|v|v.is_finite()).fold(2.0_f64, f64::max) * 1.08;
    let excl_key = egui::Id::new(("fit_excluded_effects", response));
    let mut excluded_terms: Vec<Vec<String>> = ui
        .ctx()
        .data_mut(|d| d.get_temp::<Vec<Vec<String>>>(excl_key))
        .unwrap_or_default();
    let mut selected_excluded: HashSet<usize> = ui
        .ctx()
        .data_mut(|d| d.get_temp::<HashSet<usize>>(id.with("selected_excluded")))
        .unwrap_or_default();
    let active_row_terms: Vec<Vec<String>> = {
        let from_meta: Vec<Vec<String>> = node.meta["effect_terms"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|arr| {
                arr.as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .collect();
        if from_meta.len() == node.rows.len() {
            from_meta
        } else {
            node.rows
                .iter()
                .map(|r| {
                    r.first()
                        .map(|s| s.split('*').map(|p| p.trim().to_owned()).filter(|p| !p.is_empty()).collect())
                        .unwrap_or_default()
                })
                .collect()
        }
    };
    // Drop any excluded effect that is now back in the active model.
    excluded_terms.retain(|et| !active_row_terms.contains(et));
    selected_excluded.retain(|&idx| idx < excluded_terms.len());
    let row_terms = active_row_terms;
    let mut any_contained = false;
    let src_hdr = t("Source", "源");
    let lw_hdr = if fdr { "FDR LogWorth" } else { "LogWorth" };
    let p_hdr = if fdr { t("FDR PValue", "FDR p 值") } else { t("PValue", "p 值") };
    let btn_pad = ui.spacing().button_padding.x * 2.0 + 4.0;
    let mut es_w0 = measure_text(ui, src_hdr, true) + btn_pad;
    let es_w1 = measure_text(ui, lw_hdr, true).max(measure_text(ui, "99.999", false));
    let es_w2 = 104.0_f32;
    let es_w3 = measure_text(ui, p_hdr, true).max(measure_text(ui, "0.00000 ^", false));
    for row in &node.rows {
        if let Some(s) = row.first() {
            es_w0 = es_w0.max(measure_text(ui, s, false) + btn_pad);
        }
    }
    for et in &excluded_terms {
        let lbl = format!("{} ({})", et.join("*"), t("Excluded", "已排除"));
        es_w0 = es_w0.max(measure_text(ui, &lbl, false) + btn_pad);
    }
    egui::ScrollArea::horizontal()
        .id_salt(("effect_summary_scroll", node.id))
        .auto_shrink([false, true])
        .show(ui, |ui| {
            egui::Grid::new(id).spacing([0.0, 0.0]).show(ui, |ui| {
                header_cell(ui, src_hdr, es_w0);
                header_cell(ui, lw_hdr, es_w1);
                header_cell(ui, "", es_w2);
                header_cell(ui, p_hdr, es_w3);
                ui.end_row();
                let mut seen_above: Vec<&[String]> = Vec::new();
                for index in order {
                    let row = &node.rows[index]; let Some(source) = row.first() else {continue};
                    let effect_index = node.meta["effect_indices"].as_array().and_then(|v|v.get(index)).and_then(|v|v.as_u64()).unwrap_or((index+1) as u64) as usize;
                    let is_sel = selected.contains(&effect_index);
                    let hit = egui::Frame::NONE
                        .fill(if is_sel { ui.visuals().selection.bg_fill } else { label_cell_fill(ui) })
                        .inner_margin(egui::Margin::symmetric(6, 2))
                        .show(ui, |ui| {
                            ui.set_width(es_w0);
                            ui.selectable_label(is_sel, source)
                        })
                        .inner;
                    if hit.clicked() {
                        if !ui.input(|i|i.modifiers.ctrl || i.modifiers.command) {
                            selected.clear();
                            selected_excluded.clear();
                        }
                        if !selected.insert(effect_index) {selected.remove(&effect_index);}
                    }
                    num_cell(ui, format!("{:.3}", number(row,log_col)), es_w1);
                    egui::Frame::NONE
                        .inner_margin(egui::Margin::symmetric(4, 1))
                        .show(ui, |ui| {
                            ui.set_width(es_w2 - 8.0);
                            let (rect, _) = ui.allocate_exact_size(egui::vec2(96.0,17.0), egui::Sense::hover());
                            let painter = ui.painter();
                            painter.rect_filled(rect,0.0,ui.visuals().extreme_bg_color);
                            for step in 0..=10 {
                                let x = rect.left()+rect.width()*step as f32/10.;
                                painter.line_segment([egui::pos2(x,rect.top()),egui::pos2(x,rect.bottom())],egui::Stroke::new(0.5_f32,Color32::LIGHT_GRAY));
                            }
                            let value = number(row,log_col);
                            if value.is_finite() {
                                let bar = egui::Rect::from_min_size(rect.min+egui::vec2(0.,2.),egui::vec2((value/max).clamp(0.,1.) as f32*rect.width(),rect.height()-4.));
                                painter.rect_filled(bar,0.0,Color32::from_rgb(187,187,179));
                                painter.rect_stroke(bar,0.0,egui::Stroke::new(0.6_f32,Color32::GRAY),egui::StrokeKind::Inside);
                            }
                            let threshold = rect.left()+(-0.05_f64.log10()/max) as f32*rect.width();
                            painter.line_segment([egui::pos2(threshold,rect.top()),egui::pos2(threshold,rect.bottom())],egui::Stroke::new(1.0_f32,Color32::from_rgb(70,120,240)));
                        });
                    let terms_here = row_terms.get(index).map(Vec::as_slice).unwrap_or(&[]);
                    let contained = seen_above.iter().any(|sup| is_strict_subeffect(terms_here, sup));
                    if contained { any_contained = true; }
                    seen_above.push(terms_here);
                    let ptxt = if contained {
                        format!("{:.5} ^", number(row, p_col))
                    } else {
                        format!("{:.5}", number(row, p_col))
                    };
                    num_cell(ui, ptxt, es_w3);
                    ui.end_row();
                }
                for (ei, et) in excluded_terms.iter().enumerate() {
                    let is_sel = selected_excluded.contains(&ei);
                    let lbl = format!("{} ({})", et.join("*"), t("Excluded", "已排除"));
                    let hit = egui::Frame::NONE
                        .fill(if is_sel { ui.visuals().selection.bg_fill } else { label_cell_fill(ui) })
                        .inner_margin(egui::Margin::symmetric(6, 2))
                        .show(ui, |ui| {
                            ui.set_width(es_w0);
                            ui.selectable_label(is_sel, RichText::new(&lbl).italics().weak())
                        })
                        .inner;
                    if hit.clicked() {
                        if !ui.input(|i| i.modifiers.ctrl || i.modifiers.command) {
                            selected.clear();
                            selected_excluded.clear();
                        }
                        if !selected_excluded.insert(ei) {
                            selected_excluded.remove(&ei);
                        }
                    }
                    weak_num_cell(ui, ".", es_w1);
                    egui::Frame::NONE
                        .inner_margin(egui::Margin::symmetric(4, 1))
                        .show(ui, |ui| {
                            ui.set_width(es_w2 - 8.0);
                            ui.allocate_exact_size(egui::vec2(96.0, 17.0), egui::Sense::hover());
                        });
                    weak_num_cell(ui, ".", es_w3);
                    ui.end_row();
                }
            });
        });
    // 0 = closed, 1 = inline Add (starts empty, appends to current_terms on Commit), 2 = inline Edit Model (starts with current_terms, replaces on Commit)
    let mut inline_mode: u8 = ui.ctx().data_mut(|d| d.get_temp::<u8>(id.with("inline_mode"))).unwrap_or(0);
    let current_terms: Vec<Vec<String>> = {
        let from_meta: Vec<Vec<String>> = node.meta["effect_terms"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|arr| {
                arr.as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .filter(|v: &Vec<String>| !v.is_empty())
            .collect();
        if !from_meta.is_empty() {
            from_meta
        } else {
            node.rows
                .iter()
                .filter_map(|r| r.first())
                .map(|s| s.split('*').map(|p| p.trim().to_owned()).filter(|p| !p.is_empty()).collect::<Vec<_>>())
                .filter(|v| !v.is_empty())
                .collect()
        }
    };
    ui.horizontal(|ui| {
        let can_remove_active = !selected.is_empty() && selected.len() < node.rows.len();
        let can_remove = !busy && (can_remove_active || !selected_excluded.is_empty());
        if ui.add_enabled(can_remove, egui::Button::new(RichText::new(t("Remove","移除")).underline()).frame(false)).clicked() {
            if !selected_excluded.is_empty() {
                let mut keep = Vec::new();
                for (idx, et) in excluded_terms.iter().enumerate() {
                    if !selected_excluded.contains(&idx) {
                        keep.push(et.clone());
                    }
                }
                excluded_terms = keep;
                selected_excluded.clear();
            }
            if can_remove_active {
                *action = Some(Action {response:response.into(),delete:true,effects:selected.iter().cloned().collect(),..Default::default()});
            }
        }
        if ui.add_enabled(!busy,egui::Button::new(RichText::new(t("Add","添加")).underline()).frame(false)).clicked() {
            if inline_mode == 1 {
                inline_mode = 0;
            } else {
                inline_mode = 1;
                ui.ctx().data_mut(|d| {
                    d.insert_temp(id.with("draft_effects"), Vec::<Vec<String>>::new());
                    d.insert_temp(id.with("sel_effs"), HashSet::<usize>::new());
                });
            }
        }
        if ui.add_enabled(!busy,egui::Button::new(RichText::new(t("Edit","编辑")).underline()).frame(false)).clicked() {
            if inline_mode == 2 {
                inline_mode = 0;
            } else {
                inline_mode = 2;
                ui.ctx().data_mut(|d| {
                    d.insert_temp(id.with("draft_effects"), current_terms.clone());
                    d.insert_temp(id.with("sel_effs"), HashSet::<usize>::new());
                });
            }
        }
        let restoring = !selected_excluded.is_empty() && selected.is_empty();
        let excl_label = if restoring {
            t("Include", "恢复")
        } else {
            t("Exclude", "排除")
        };
        let can_exclude = !busy && (restoring || can_remove_active);
        if ui.add_enabled(can_exclude, egui::Button::new(RichText::new(excl_label).underline()).frame(false)).clicked() {
            if restoring {
                let mut next_effects = current_terms.clone();
                let mut remaining_excl = Vec::new();
                for (idx, et) in excluded_terms.iter().enumerate() {
                    if selected_excluded.contains(&idx) {
                        if !next_effects.contains(et) {
                            next_effects.push(et.clone());
                        }
                    } else {
                        remaining_excl.push(et.clone());
                    }
                }
                excluded_terms = remaining_excl;
                selected_excluded.clear();
                *action = Some(Action {
                    response: response.into(),
                    edit_effects: Some(next_effects),
                    ..Default::default()
                });
            } else if can_remove_active {
                for (row_i, row) in node.rows.iter().enumerate() {
                    let _ = row;
                    let eff_idx = node.meta["effect_indices"]
                        .as_array()
                        .and_then(|v| v.get(row_i))
                        .and_then(|v| v.as_u64())
                        .unwrap_or((row_i + 1) as u64) as usize;
                    if selected.contains(&eff_idx) {
                        if let Some(term) = row_terms.get(row_i) {
                            if !term.is_empty() && !excluded_terms.contains(term) {
                                excluded_terms.push(term.clone());
                            }
                        }
                    }
                }
                *action = Some(Action {
                    response: response.into(),
                    delete: true,
                    effects: selected.iter().cloned().collect(),
                    ..Default::default()
                });
                selected.clear();
            }
        }
        ui.checkbox(&mut fdr,"FDR");
        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_mode"), inline_mode));
    });
    if inline_mode != 0 {
        let is_add = inline_mode == 1;
        let mut draft: Vec<Vec<String>> = ui.ctx().data_mut(|d| {
            d.get_temp::<Vec<Vec<String>>>(id.with("draft_effects"))
                .unwrap_or_else(|| if is_add { Vec::new() } else { current_terms.clone() })
        });
        let mut col_filter = ui.ctx().data_mut(|d| d.get_temp::<String>(id.with("col_filter"))).unwrap_or_default();
        let mut sel_cols: Vec<String> = ui.ctx().data_mut(|d| d.get_temp::<Vec<String>>(id.with("sel_cols"))).unwrap_or_default();
        let mut sel_effs: HashSet<usize> = ui.ctx().data_mut(|d| d.get_temp::<HashSet<usize>>(id.with("sel_effs"))).unwrap_or_default();
        let mut degree: usize = ui.ctx().data_mut(|d| d.get_temp::<usize>(id.with("degree"))).unwrap_or(2);

        let push_unique = |list: &mut Vec<Vec<String>>, term: Vec<String>| {
            if !term.is_empty() && !list.contains(&term) {
                list.push(term);
            }
        };

        let render_select_columns = |ui: &mut Ui,
                                     col_filter: &mut String,
                                     sel_cols: &mut Vec<String>,
                                     node_id: usize| {
            ui.vertical(|ui| {
                ui.set_width(172.0);
                ui.label(t("Select Columns", "选择列"));
                ui.add_space(2.0);
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 3.0;
                    let (tri, _) = ui.allocate_exact_size(egui::vec2(10.0, 12.0), egui::Sense::hover());
                    paint_down_triangle(ui.painter(), tri.center(), Color32::from_rgb(190, 40, 40));
                    ui.label(format!("{}{}", columns.len(), t(" Columns", "列")));
                });
                ui.horizontal(|ui| {
                    let fr = ui.add(
                        egui::TextEdit::singleline(col_filter)
                            .hint_text(RichText::new(t("Enter column name", "输入列名")).italics())
                            .frame(false)
                            .desired_width(146.0),
                    );
                    crate::text_menu::attach(&fr, col_filter, true);
                    ui.weak("🔍");
                });
                egui::Frame::NONE
                    .fill(Color32::WHITE)
                    .stroke(egui::Stroke::new(0.8_f32, Color32::from_gray(205)))
                    .inner_margin(egui::Margin::symmetric(3, 3))
                    .show(ui, |ui| {
                        egui::ScrollArea::vertical()
                            .id_salt(("em_cols_scroll", node_id))
                            .max_height(198.0)
                            .min_scrolled_height(198.0)
                            .auto_shrink([false, false])
                            .show(ui, |ui| {
                                let needle = col_filter.to_lowercase();
                                for col in columns {
                                    if !needle.is_empty() && !col.name.to_lowercase().contains(&needle) {
                                        continue;
                                    }
                                    let is_sel = sel_cols.contains(&col.name);
                                    ui.horizontal(|ui| {
                                        ui.spacing_mut().item_spacing.x = 3.0;
                                        paint_modeling_icon(ui, col.modeling.as_str());
                                        let r = ui
                                            .add(
                                                egui::Button::selectable(
                                                    is_sel,
                                                    RichText::new(&col.name),
                                                )
                                                .truncate(),
                                            )
                                            .on_hover_text(&col.name);
                                        if r.clicked() {
                                            if ui.input(|i| i.modifiers.ctrl || i.modifiers.command || i.modifiers.shift) {
                                                if let Some(p) = sel_cols.iter().position(|c| c == &col.name) {
                                                    sel_cols.remove(p);
                                                } else {
                                                    sel_cols.push(col.name.clone());
                                                }
                                            } else {
                                                *sel_cols = vec![col.name.clone()];
                                            }
                                        }
                                    });
                                }
                            });
                    });
            });
        };

        ui.add_space(6.0);
        if is_add {
            // Clicking "Add" shows ONLY the Select Columns picker + Commit / Close (no Effects panel)
            ui.label(t("Add Columns", "添加列"));
            ui.add_space(2.0);
            ui.horizontal_top(|ui| {
                render_select_columns(ui, &mut col_filter, &mut sel_cols, node.id);
                ui.add_space(10.0);
                ui.vertical(|ui| {
                    ui.set_min_width(62.0);
                    ui.add_space(24.0);
                    if ui
                        .add_enabled(
                            !busy && !sel_cols.is_empty(),
                            egui::Button::new(t("Commit", "提交"))
                                .wrap_mode(egui::TextWrapMode::Extend)
                                .frame(false)
                                .min_size(egui::vec2(58.0, 22.0)),
                        )
                        .clicked()
                    {
                        let mut merged = current_terms.clone();
                        for c in &sel_cols {
                            push_unique(&mut merged, vec![c.clone()]);
                        }
                        *action = Some(Action {
                            response: response.into(),
                            edit_effects: Some(merged),
                            ..Default::default()
                        });
                        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_mode"), 0u8));
                    }
                    if ui
                        .add(
                            egui::Button::new(t("Close", "关闭"))
                                .wrap_mode(egui::TextWrapMode::Extend)
                                .frame(false)
                                .min_size(egui::vec2(58.0, 22.0)),
                        )
                        .clicked()
                    {
                        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_mode"), 0u8));
                    }
                });
            });
        } else {
            // Clicking "Edit" shows the flat 3-column Edit Model panel
            ui.label(t("Edit Model", "编辑模型"));
            ui.add_space(2.0);
            ui.horizontal_top(|ui| {
                // Left column: Select Columns
                render_select_columns(ui, &mut col_filter, &mut sel_cols, node.id);

                ui.add_space(10.0);

                // Middle column: Effects (flat button stack on left + white bordered vertical Effects list on right)
                ui.vertical(|ui| {
                    ui.label(t("Effects", "效应"));
                    ui.add_space(4.0);
                    ui.horizontal_top(|ui| {
                        ui.vertical(|ui| {
                            ui.set_width(78.0);
                            ui.spacing_mut().item_spacing.y = 4.0;
                            if ui
                                .add_enabled(
                                    !sel_cols.is_empty(),
                                    egui::Button::new(t("Add", "添加")).frame(false).min_size(egui::vec2(72.0, 20.0)),
                                )
                                .clicked()
                            {
                                for c in &sel_cols {
                                    push_unique(&mut draft, vec![c.clone()]);
                                }
                            }
                            let can_cross = sel_cols.len() >= 2 || (!sel_cols.is_empty() && !sel_effs.is_empty());
                            if ui
                                .add_enabled(
                                    can_cross,
                                    egui::Button::new(t("Cross", "交叉")).frame(false).min_size(egui::vec2(72.0, 20.0)),
                                )
                                .clicked()
                            {
                                if !sel_effs.is_empty() {
                                    let chosen: Vec<Vec<String>> = sel_effs
                                        .iter()
                                        .filter_map(|&idx| draft.get(idx).cloned())
                                        .collect();
                                    for eff in chosen {
                                        for c in &sel_cols {
                                            let mut next = eff.clone();
                                            next.push(c.clone());
                                            push_unique(&mut draft, next);
                                        }
                                    }
                                } else {
                                    push_unique(&mut draft, sel_cols.clone());
                                }
                            }
                            let can_nest = !sel_cols.is_empty() && !sel_effs.is_empty();
                            if ui
                                .add_enabled(
                                    can_nest,
                                    egui::Button::new(t("Nest", "嵌套")).frame(false).min_size(egui::vec2(72.0, 20.0)),
                                )
                                .clicked()
                            {
                                let chosen: Vec<Vec<String>> = sel_effs
                                    .iter()
                                    .filter_map(|&idx| draft.get(idx).cloned())
                                    .collect();
                                for eff in chosen {
                                    for c in &sel_cols {
                                        let mut next = eff.clone();
                                        next.push(c.clone());
                                        push_unique(&mut draft, next);
                                    }
                                }
                            }
                            // Flat Macros dropdown with crisp vector triangle (no Unicode tofu box)
                            let macros_menu = ui.menu_button(format!("{}   ", t("Macros", "宏")), |ui| {
                                let enabled = !sel_cols.is_empty();
                                fn combos(cols: &[String], k: usize, start: usize, cur: &mut Vec<String>, out: &mut Vec<Vec<String>>) {
                                    if cur.len() == k { out.push(cur.clone()); return; }
                                    for i in start..cols.len() {
                                        cur.push(cols[i].clone());
                                        combos(cols, k, i + 1, cur, out);
                                        cur.pop();
                                    }
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Full Factorial", "完全析因"))).clicked() {
                                    let mut out = Vec::new();
                                    for k in 1..=sel_cols.len().min(6) {
                                        let mut cur = Vec::new();
                                        combos(&sel_cols, k, 0, &mut cur, &mut out);
                                    }
                                    for item in out { push_unique(&mut draft, item); }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Factorial to Degree", "析因次数"))).clicked() {
                                    let max_d = degree.min(sel_cols.len()).max(1);
                                    let mut out = Vec::new();
                                    for k in 1..=max_d {
                                        let mut cur = Vec::new();
                                        combos(&sel_cols, k, 0, &mut cur, &mut out);
                                    }
                                    for item in out { push_unique(&mut draft, item); }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Factorial Sorted", "析因排序"))).clicked() {
                                    let mut out = Vec::new();
                                    for k in 1..=sel_cols.len().min(6) {
                                        let mut cur = Vec::new();
                                        combos(&sel_cols, k, 0, &mut cur, &mut out);
                                    }
                                    out.sort_by_key(Vec::len);
                                    for item in out { push_unique(&mut draft, item); }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Response Surface", "响应曲面"))).clicked() {
                                    for c in &sel_cols { push_unique(&mut draft, vec![c.clone()]); }
                                    for i in 0..sel_cols.len() {
                                        for j in (i + 1)..sel_cols.len() {
                                            push_unique(&mut draft, vec![sel_cols[i].clone(), sel_cols[j].clone()]);
                                        }
                                        let is_cont = columns.iter().any(|col| col.name == sel_cols[i] && col.modeling == "Continuous");
                                        if is_cont {
                                            push_unique(&mut draft, vec![sel_cols[i].clone(), sel_cols[i].clone()]);
                                        }
                                    }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Mixture Response Surface", "混料响应曲面"))).clicked() {
                                    for c in &sel_cols { push_unique(&mut draft, vec![c.clone()]); }
                                    for i in 0..sel_cols.len() {
                                        for j in (i + 1)..sel_cols.len() {
                                            push_unique(&mut draft, vec![sel_cols[i].clone(), sel_cols[j].clone()]);
                                        }
                                    }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Polynomial to Degree", "多项式次数"))).clicked() {
                                    for c in &sel_cols {
                                        let is_cont = columns.iter().any(|col| col.name == *c && col.modeling == "Continuous");
                                        let max_p = if is_cont { degree.clamp(1, 5) } else { 1 };
                                        for p in 1..=max_p {
                                            push_unique(&mut draft, vec![c.clone(); p]);
                                        }
                                    }
                                    ui.close();
                                }
                                if ui.add_enabled(enabled, egui::Button::new(t("Scheffe Cubic", "Scheffe 三次项"))).clicked() {
                                    let mut out = Vec::new();
                                    for k in 1..=sel_cols.len().min(3) {
                                        let mut cur = Vec::new();
                                        combos(&sel_cols, k, 0, &mut cur, &mut out);
                                    }
                                    for item in out { push_unique(&mut draft, item); }
                                    ui.close();
                                }
                            });
                            paint_down_triangle(
                                ui.painter(),
                                egui::pos2(macros_menu.response.rect.right() - 8.0, macros_menu.response.rect.center().y + 1.0),
                                Color32::from_gray(55),
                            );
                            let can_remove = !sel_effs.is_empty() && sel_effs.len() < draft.len();
                            if ui
                                .add_enabled(
                                    can_remove,
                                    egui::Button::new(t("Remove", "移除")).frame(false).min_size(egui::vec2(72.0, 20.0)),
                                )
                                .clicked()
                            {
                                let mut keep = Vec::new();
                                for (i, eff) in std::mem::take(&mut draft).into_iter().enumerate() {
                                    if !sel_effs.contains(&i) {
                                        keep.push(eff);
                                    }
                                }
                                draft = keep;
                                sel_effs.clear();
                            }
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing.x = 4.0;
                                ui.small(t("Degree", "次数"));
                                ui.add(egui::DragValue::new(&mut degree).range(1..=5));
                            });
                            // Transform (变换) dropdown with crisp red vector triangle (Image #50)
                            let mut transform = ui.ctx().data_mut(|d| d.get_temp::<String>(id.with("transform"))).unwrap_or_else(|| "None".to_owned());
                            ui.horizontal(|ui| {
                                ui.spacing_mut().item_spacing.x = 4.0;
                                ui.small(t("Transform", "变换"));
                                let tf_menu = ui.menu_button("   ", |ui| {
                                    for (key, en, zh) in [
                                        ("None", "None", "无"),
                                        ("Log", "Log", "对数"),
                                        ("Sqrt", "Sqrt", "平方根"),
                                        ("Square", "Square", "平方"),
                                        ("Reciprocal", "Reciprocal", "倒数"),
                                        ("Exp", "Exp", "指数"),
                                        ("Arrhenius", "Arrhenius", "Arrhenius"),
                                        ("ArrheniusInv", "ArrheniusInv", "ArrheniusInv"),
                                        ("Logit", "Logit", "Logit"),
                                        ("Logistic", "Logistic", "Logistic"),
                                    ] {
                                        if ui.selectable_label(transform == key, t(en, zh)).clicked() {
                                            transform = key.to_owned();
                                            ui.close();
                                        }
                                    }
                                });
                                paint_down_triangle(
                                    ui.painter(),
                                    tf_menu.response.rect.center(),
                                    Color32::from_rgb(196, 40, 46),
                                );
                            });
                            if transform != "None" {
                                ui.weak(&transform);
                            }
                            ui.ctx().data_mut(|d| d.insert_temp(id.with("transform"), transform));
                        });

                        egui::Frame::NONE
                            .fill(Color32::WHITE)
                            .stroke(egui::Stroke::new(0.8_f32, Color32::from_gray(205)))
                            .inner_margin(egui::Margin::symmetric(4, 3))
                            .show(ui, |ui| {
                                ui.set_width(166.0);
                                egui::ScrollArea::vertical()
                                    .id_salt(("em_effs_scroll", node.id))
                                    .max_height(216.0)
                                    .min_scrolled_height(216.0)
                                    .auto_shrink([false, false])
                                    .show(ui, |ui| {
                                        // Explicit vertical layout so each effect sits on its own row (Image #49/#50)
                                        ui.vertical(|ui| {
                                            ui.spacing_mut().item_spacing.y = 2.0;
                                            for (i, eff) in draft.iter().enumerate() {
                                                let is_sel = sel_effs.contains(&i);
                                                let txt = eff.join("*");
                                                let r = ui
                                                    .add(egui::Button::selectable(is_sel, &txt).truncate())
                                                    .on_hover_text(&txt);
                                                if r.clicked() {
                                                    if !ui.input(|inp| inp.modifiers.ctrl || inp.modifiers.command) {
                                                        sel_effs.clear();
                                                    }
                                                    if !sel_effs.insert(i) {
                                                        sel_effs.remove(&i);
                                                    }
                                                }
                                            }
                                        });
                                    });
                            });
                    });
                });

                ui.add_space(10.0);

                // Far-right column: Commit / Close
                ui.vertical(|ui| {
                    ui.set_min_width(62.0);
                    ui.add_space(24.0);
                    ui.spacing_mut().item_spacing.y = 4.0;
                    if ui
                        .add_enabled(
                            !busy && !draft.is_empty(),
                            egui::Button::new(t("Commit", "提交"))
                                .wrap_mode(egui::TextWrapMode::Extend)
                                .frame(false)
                                .min_size(egui::vec2(58.0, 22.0)),
                        )
                        .clicked()
                    {
                        *action = Some(Action {
                            response: response.into(),
                            edit_effects: Some(draft.clone()),
                            ..Default::default()
                        });
                        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_mode"), 0u8));
                    }
                    if ui
                        .add(
                            egui::Button::new(t("Close", "关闭"))
                                .wrap_mode(egui::TextWrapMode::Extend)
                                .frame(false)
                                .min_size(egui::vec2(58.0, 22.0)),
                        )
                        .clicked()
                    {
                        ui.ctx().data_mut(|d| d.insert_temp(id.with("inline_mode"), 0u8));
                    }
                });
            });
        }
        ui.ctx().data_mut(|d| {
            d.insert_temp(id.with("draft_effects"), draft);
            d.insert_temp(id.with("col_filter"), col_filter);
            d.insert_temp(id.with("sel_cols"), sel_cols);
            d.insert_temp(id.with("sel_effs"), sel_effs);
            d.insert_temp(id.with("degree"), degree);
        });
    }
    ui.ctx().data_mut(|d| {
        d.insert_temp(id.with("fdr"), fdr);
        d.insert_temp(id.with("selected"), selected);
        d.insert_temp(id.with("selected_excluded"), selected_excluded);
        d.insert_temp(excl_key, excluded_terms);
    });
    if any_contained {
        ui.small(t(
            "('^' denotes effects with containing effects above them)",
            "（“^”表示上方存在包含该效应的高阶效应）",
        ));
    }
}

fn label_cell_fill(ui: &Ui) -> Color32 {
    if ui.visuals().dark_mode {
        Color32::from_gray(48)
    } else {
        Color32::from_gray(236)
    }
}

fn measure_text(ui: &Ui, text: &str, strong: bool) -> f32 {
    let font = egui::TextStyle::Body.resolve(ui.style());
    let w = ui
        .painter()
        .layout_no_wrap(text.to_owned(), font, Color32::BLACK)
        .size()
        .x;
    (if strong { w * 1.06 } else { w }).ceil().max(18.0)
}

fn header_cell(ui: &mut Ui, text: impl Into<RichText>, width: f32) {
    egui::Frame::NONE
        .fill(label_cell_fill(ui))
        .inner_margin(egui::Margin::symmetric(6, 3))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.vertical_centered(|ui| {
                ui.strong(text);
            });
        });
}

fn name_cell(ui: &mut Ui, text: impl Into<egui::WidgetText>, width: f32) {
    egui::Frame::NONE
        .fill(label_cell_fill(ui))
        .inner_margin(egui::Margin::symmetric(6, 2))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.label(text);
        });
}

fn num_cell(ui: &mut Ui, text: impl Into<egui::WidgetText>, width: f32) {
    egui::Frame::NONE
        .inner_margin(egui::Margin::symmetric(6, 2))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.vertical_centered(|ui| {
                ui.label(text);
            });
        });
}

fn colored_num_cell(ui: &mut Ui, color: Color32, text: impl Into<RichText>, width: f32) {
    egui::Frame::NONE
        .inner_margin(egui::Margin::symmetric(6, 2))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.vertical_centered(|ui| {
                ui.colored_label(color, text);
            });
        });
}

fn weak_num_cell(ui: &mut Ui, text: impl Into<RichText>, width: f32) {
    egui::Frame::NONE
        .inner_margin(egui::Margin::symmetric(6, 2))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.vertical_centered(|ui| {
                ui.weak(text);
            });
        });
}

fn text_cell(ui: &mut Ui, text: impl Into<egui::WidgetText>, width: f32) {
    egui::Frame::NONE
        .inner_margin(egui::Margin::symmetric(6, 2))
        .show(ui, |ui| {
            ui.set_width(width);
            ui.vertical_centered(|ui| {
                ui.label(text);
            });
        });
}

fn table(ui: &mut Ui, node: &ReportNode) {
    let pres = node.meta["presentation"].as_str().unwrap_or("");
    if node.columns == ["Statistic", "Value"] && node.rows.iter().any(|r|r.first().is_some_and(|v|v=="RSquare")) {
        ui.horizontal_top(|ui| {
            ui.spacing_mut().item_spacing.x = 12.0;
            for information in [false,true] {
                let mut w0 = 36.0_f32;
                let mut w1 = 44.0_f32;
                for row in &node.rows {
                    if row.len() >= 2 && matches!(row[0].as_str(), "AICc" | "BIC") == information {
                        w0 = w0.max(measure_text(ui, &label(&row[0]), false));
                        w1 = w1.max(measure_text(ui, &row[1], false));
                    }
                }
                egui::Grid::new(("fit_summary",node.id,information)).spacing([0., 0.]).show(ui, |ui| {
                    for row in &node.rows {
                        if row.len()>=2 && matches!(row[0].as_str(),"AICc"|"BIC") == information {
                            name_cell(ui, label(&row[0]), w0);
                            num_cell(ui, &row[1], w1);
                            ui.end_row();
                        }
                    }
                });
            }
        });
    } else if pres == "corr_matrix" {
        let ncols = node.columns.len();
        let mut widths = vec![48.0_f32; ncols];
        for (ci, col) in node.columns.iter().enumerate() {
            widths[ci] = widths[ci].max(measure_text(ui, &label(col), true));
        }
        for row in &node.rows {
            for (ci, cell) in row.iter().enumerate().take(ncols) {
                let s = if ci == 0 { cell.as_str() } else { "-0.0000" };
                widths[ci] = widths[ci].max(measure_text(ui, s, false));
            }
        }
        egui::ScrollArea::horizontal()
            .id_salt(("corr_matrix_scroll", node.id))
            .auto_shrink([false, true])
            .show(ui, |ui| {
                egui::Grid::new(("fit_table", node.id)).spacing([0.0, 0.0]).show(ui, |ui| {
                    for (ci, col) in node.columns.iter().enumerate() { header_cell(ui, label(col), widths[ci]); }
                    ui.end_row();
                    for (ri, row) in node.rows.iter().enumerate() {
                        for (ci, cell) in row.iter().enumerate() {
                            let w = widths.get(ci).copied().unwrap_or(56.0);
                            if ci == 0 {
                                name_cell(ui, cell, w);
                            } else if let Ok(v) = cell.parse::<f64>() {
                                let txt = format!("{v:.4}");
                                if ci == ri + 1 {
                                    colored_num_cell(ui, Color32::from_rgb(35, 105, 169), txt, w);
                                } else {
                                    num_cell(ui, txt, w);
                                }
                            } else {
                                num_cell(ui, cell, w);
                            }
                        }
                        ui.end_row();
                    }
                });
            });
    } else if pres == "rs_coef" {
        let ncols = node.columns.len();
        let mut widths = vec![42.0_f32; ncols];
        for (ci, col) in node.columns.iter().enumerate() {
            widths[ci] = widths[ci].max(measure_text(ui, &label(col), true));
        }
        for row in &node.rows {
            for (ci, cell) in row.iter().enumerate().take(ncols) {
                widths[ci] = widths[ci].max(measure_text(ui, cell, false));
            }
        }
        egui::ScrollArea::horizontal()
            .id_salt(("rs_coef_scroll", node.id))
            .auto_shrink([false, true])
            .show(ui, |ui| {
                egui::Grid::new(("fit_table", node.id)).spacing([0.0, 0.0]).show(ui, |ui| {
                    for (ci, col) in node.columns.iter().enumerate() { header_cell(ui, label(col), widths[ci]); }
                    ui.end_row();
                    for row in &node.rows {
                        for (ci, cell) in row.iter().enumerate() {
                            let w = widths.get(ci).copied().unwrap_or(56.0);
                            if ci == 0 {
                                name_cell(ui, cell, w);
                            } else if cell.trim().is_empty() {
                                weak_num_cell(ui, ".", w);
                            } else if let Ok(v) = cell.parse::<f64>() {
                                if v == 0.0 {
                                    num_cell(ui, "0", w);
                                } else {
                                    num_cell(ui, format!("{v:.7}").trim_end_matches('0').trim_end_matches('.'), w);
                                }
                            } else {
                                num_cell(ui, cell, w);
                            }
                        }
                        ui.end_row();
                    }
                });
            });
    } else if pres == "canonical_curvature" {
        let ncols = node.rows.first().map_or(0, Vec::len);
        let mut widths = vec![54.0_f32; ncols];
        for row in &node.rows {
            for (ci, cell) in row.iter().enumerate().take(ncols) {
                let s = if ci == 0 { label(cell) } else { cell.clone() };
                widths[ci] = widths[ci].max(measure_text(ui, &s, false));
            }
        }
        egui::ScrollArea::horizontal()
            .id_salt(("canonical_scroll", node.id))
            .auto_shrink([false, true])
            .show(ui, |ui| {
                ui.strong(label("Eigenvalues and Eigenvectors"));
                egui::Grid::new(("fit_table", node.id)).spacing([0.0, 0.0]).show(ui, |ui| {
                    for (ri, row) in node.rows.iter().enumerate() {
                        for (ci, cell) in row.iter().enumerate() {
                            let w = widths.get(ci).copied().unwrap_or(56.0);
                            if ci == 0 {
                                name_cell(ui, label(cell), w);
                            } else if let Ok(v) = cell.parse::<f64>() {
                                if ri == 0 {
                                    num_cell(ui, format!("{v:.4}"), w);
                                } else {
                                    num_cell(ui, format!("{v:.5}"), w);
                                }
                            } else {
                                num_cell(ui, cell, w);
                            }
                        }
                        ui.end_row();
                    }
                });
            });
    } else {
        let has_name_col = node.rows.iter().any(|r| {
            r.first().is_some_and(|c| {
                let s = c.trim();
                !s.is_empty() && s.parse::<f64>().is_err()
            })
        });
        let ncols = node.columns.len().max(node.rows.first().map_or(0, Vec::len));
        let mut widths = vec![34.0_f32; ncols];
        for (ci, col) in node.columns.iter().enumerate() {
            widths[ci] = widths[ci].max(measure_text(ui, &label(col), true));
        }
        for row in &node.rows {
            for (ci, cell) in row.iter().enumerate().take(ncols) {
                let txt = if ci == 0 && has_name_col && (node.columns.get(1).is_some_and(|c| c == "DF") || node.columns.first().is_some_and(|c| c == "Residual")) {
                    label(cell)
                } else if node.columns.get(ci).is_some_and(|s| s.starts_with("Prob")) {
                    "<.0001*".into()
                } else {
                    cell.clone()
                };
                widths[ci] = widths[ci].max(measure_text(ui, &txt, false));
            }
        }
        egui::ScrollArea::horizontal()
            .id_salt(("fit_table_scroll", node.id))
            .auto_shrink([false, true])
            .show(ui, |ui| {
                egui::Grid::new(("fit_table",node.id)).spacing([0.0, 0.0]).show(ui, |ui| {
                    for (ci, col) in node.columns.iter().enumerate() { header_cell(ui, label(col), widths[ci]); }
                    ui.end_row();
                    for row in &node.rows {
                        for (i,cell) in row.iter().enumerate() {
                            let w = widths.get(i).copied().unwrap_or(56.0);
                            if i == 0 && has_name_col {
                                let lbl = if node.columns.get(1).is_some_and(|c| c == "DF") || node.columns.first().is_some_and(|c| c == "Residual") {
                                    label(cell)
                                } else {
                                    cell.clone()
                                };
                                name_cell(ui, lbl, w);
                                continue;
                            }
                            let is_prob = node.columns.get(i).is_some_and(|s| s.starts_with("Prob"));
                            if is_prob {
                                if let Ok(pv) = cell.parse::<f64>() {
                                    if pv < 0.0001 {
                                        colored_num_cell(ui, Color32::from_rgb(200, 38, 52), "<.0001*", w);
                                    } else if pv < 0.01 {
                                        colored_num_cell(ui, Color32::from_rgb(200, 38, 52), format!("{pv:.4}*"), w);
                                    } else if pv < 0.05 {
                                        colored_num_cell(ui, Color32::from_rgb(198, 92, 24), format!("{pv:.4}*"), w);
                                    } else {
                                        num_cell(ui, format!("{pv:.4}"), w);
                                    }
                                    continue;
                                }
                            }
                            if cell.trim().is_empty() && node.columns.get(i).is_some_and(|c| c == "VIF") {
                                weak_num_cell(ui, ".", w);
                            } else if cell.trim().parse::<f64>().is_ok() {
                                num_cell(ui, cell, w);
                            } else {
                                text_cell(ui, cell, w);
                            }
                        }
                        ui.end_row();
                    }
                });
            });
        // Lack Of Fit carries its Max RSq beside the table, as in the reference report.
        if let Some(v) = node.meta["max_rsq"].as_f64() {
            let lbl = label("Max RSq");
            let wl = measure_text(ui, &lbl, true);
            let wv = measure_text(ui, "0.9999", false);
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 0.0;
                header_cell(ui, lbl, wl);
                num_cell(ui, format!("{v:.4}"), wv);
            });
        }
    }
    ui.add_space(5.0);
}

fn plot(
    ui: &mut Ui,
    report_id: egui::Id,
    node: &ReportNode,
    paths: &[String],
    textures: &mut HashMap<String,Result<egui::TextureHandle,String>>,
    missing_plots: &mut Vec<usize>,
) {
    if crate::interactive_plot::show(ui, report_id.with(("iplot", node.id)), &node.meta, 400.0) {
        return;
    }
    let Some(plot_idx) = node.plot else { return };
    let Some(path) = paths.get(plot_idx) else { return };
    if path.is_empty() {
        missing_plots.push(plot_idx);
        let (rect, _) = ui.allocate_exact_size(egui::vec2(300.0, 200.0), egui::Sense::hover());
        ui.painter().rect_filled(rect, 3.0, ui.visuals().faint_bg_color);
        ui.painter().rect_stroke(
            rect,
            3.0,
            egui::Stroke::new(0.8_f32, ui.visuals().widgets.noninteractive.bg_stroke.color),
            egui::StrokeKind::Inside,
        );
        ui.painter().text(
            rect.center(),
            egui::Align2::CENTER_CENTER,
            t("Rendering plot...", "正在渲染图形..."),
            egui::FontId::proportional(12.5),
            ui.visuals().weak_text_color(),
        );
        return;
    }
    if !textures.contains_key(path) {
        let result = std::fs::read(path.strip_prefix("file://").unwrap_or(path)).map_err(|e|e.to_string())
            .and_then(|bytes|image::load_from_memory(&bytes).map_err(|e|e.to_string())).map(|img| {
                let rgba=img.to_rgba8();ui.ctx().load_texture(path,egui::ColorImage::from_rgba_unmultiplied(
                    [rgba.width() as usize,rgba.height() as usize],&rgba),egui::TextureOptions::LINEAR)
            });
        textures.insert(path.clone(),result);
    }
    match &textures[path] {
        Ok(texture) => {ui.add(egui::Image::new(texture).fit_to_original_size(1.0).max_width(400.0));},
        Err(error) => {ui.colored_label(Color32::RED,error);},
    }
}
