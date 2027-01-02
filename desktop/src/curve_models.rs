use crate::{i18n::t, native, payload::Value};
use eframe::egui::{self, Ui};

#[derive(Clone, PartialEq)]
pub(super) struct Options {
    stability: bool,
    display: &'static str,
    lower: String,
    upper: String,
    pooled: bool,
    confidence: String,
    threshold: String,
    interval: &'static str,
    reference: String,
    ratio_low: String,
    ratio_high: String,
    alpha: String,
    mode: &'static str,
    times: String,
    samples: String,
    seed: String,
    bootstrap_alpha: String,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            stability: true, display: "auto", lower: String::new(), upper: String::new(), pooled: false,
            confidence: "0.95".into(), threshold: "0.25".into(), interval: "confidence",
            reference: String::new(), ratio_low: "0.8".into(), ratio_high: "1.25".into(), alpha: "0.05".into(),
            mode: "f2", times: String::new(), samples: "2500".into(),
            seed: "1".into(), bootstrap_alpha: "0.1".into(),
        }
    }
}

fn entry(ui: &mut Ui, label: &str, text: &mut String) {
    ui.label(label);
    ui.add(egui::TextEdit::singleline(text).desired_width(128.0));
    ui.end_row();
}

fn numbers(values: &Value) -> Vec<f64> {
    values.as_array().into_iter().flatten().filter_map(Value::as_f64).collect()
}

struct Profile<'a> {
    meta: &'a Value,
    low: Vec<f64>,
    high: Vec<f64>,
    mixture: Vec<usize>,
    terms: Vec<Vec<usize>>,
}

impl Profile<'_> {
    fn adjusted(&self, settings: &[f64], index: usize, value: f64) -> Vec<f64> {
        let mut point = settings.to_vec();
        let mut change = value - point[index];
        if self.mixture.contains(&index) {
            for &other in &self.mixture {
                if index == other { continue; }
                let next = (point[other] - change).clamp(self.low[other], self.high[other]);
                change += next - point[other];
                point[other] = next;
            }
            point[index] = value - change;
        } else {
            point[index] = value;
        }
        point
    }

    fn basis(&self, point: &[f64]) -> Vec<f64> {
        let coded: Vec<_> = point.iter().enumerate().map(|(index, value)| {
            (value - self.meta["origin"][index].as_f64().unwrap_or_default()) / self.meta["scale"][index].as_f64().unwrap_or(1.0)
        }).collect();
        self.terms.iter().map(|term| term.iter().map(|&index| coded[index]).product()).collect()
    }

    fn half_width(&self, response: usize, basis: &[f64]) -> Option<f64> {
        let critical = self.meta["critical"][response].as_f64()?;
        let covariance = &self.meta["covariance"][response];
        let mut variance = 0.0;
        for (row, left) in basis.iter().enumerate() {
            for (col, right) in basis.iter().enumerate() {
                variance += left * right * covariance[row][col].as_f64()?;
            }
        }
        Some(variance.max(0.0).sqrt() * critical)
    }
}

fn predict(beta: &[f64], basis: &[f64]) -> f64 {
    beta.iter().zip(basis).map(|(coef, term)| coef * term).sum()
}

fn desirability(target: &[f64], estimate: f64) -> f64 {
    let (bound, height) = if estimate <= target[1] { (target[0], target[3]) } else { (target[2], target[5]) };
    let peak = target[4].max(1e-12);
    let distance = (estimate - target[1]) / (bound - target[1]).abs().max(1e-12);
    peak * (height.max(1e-12) / peak).clamp(1e-12, 1.0).powf(distance * distance)
}

pub(super) fn profile(ui: &mut Ui, id: egui::Id, meta: &Value) {
    let indices = |value: &Value| -> Vec<usize> {
        value.as_array().into_iter().flatten().filter_map(Value::as_u64).map(|index| index as usize).collect()
    };
    let profile = Profile {
        meta, low: numbers(&meta["low"]), high: numbers(&meta["high"]), mixture: indices(&meta["mixture"]),
        terms: meta["terms"].as_array().into_iter().flatten().map(indices).collect(),
    };
    let initial = numbers(&meta["point"]);
    let mut point = ui.data_mut(|data| data.get_temp::<Vec<f64>>(id)).unwrap_or_else(|| initial.clone());
    if point.len() != initial.len() || point.len() != profile.low.len() || point.len() != profile.high.len()
        || profile.terms.iter().flatten().chain(&profile.mixture).any(|&index| index >= point.len())
        || profile.low.iter().zip(&profile.high).any(|(low, high)| !low.is_finite() || !high.is_finite() || low > high) {
        ui.label(t("Invalid profiler settings", "刻画器设置无效"));
        return;
    }
    let optimized = meta["targets"].is_array();
    if ui.button(if optimized { t("Restore optimized settings", "恢复优化设置") } else { t("Reset", "重置") }).clicked() {
        point = initial;
    }
    egui::Grid::new(id).striped(true).show(ui, |ui| {
        ui.strong(t("Response", "响应"));
        for (index, (&low, &high)) in profile.low.iter().zip(&profile.high).enumerate() {
            ui.vertical(|ui| {
                ui.label(meta["factors"][index].as_str().unwrap_or_default());
                let mut value = point[index];
                if ui.add(egui::Slider::new(&mut value, low..=high).max_decimals(6)).changed() {
                    point = profile.adjusted(&point, index, value);
                }
            });
        }
        if optimized { ui.strong(t("Desirability", "意愿值")); }
        ui.end_row();
        let basis = profile.basis(&point);
        let traces: Vec<Vec<_>> = (0..point.len()).map(|index| (0..=32).map(|step| {
            let value = profile.low[index] + (profile.high[index] - profile.low[index]) * f64::from(step) / 32.0;
            profile.basis(&profile.adjusted(&point, index, value))
        }).collect()).collect();
        let mut log_sum = 0.0;
        let mut weight = 0.0;
        for (response, coefficients) in meta["beta"].as_array().into_iter().flatten().enumerate() {
            let beta = numbers(coefficients);
            let estimate = predict(&beta, &basis);
            ui.vertical(|ui| {
                ui.label(meta["responses"][response].as_str().unwrap_or_default());
                ui.strong(format!("{estimate:.4}"));
                if let Some(delta) = profile.half_width(response, &basis) {
                    ui.label(format!("[{:.3}, {:.3}]", estimate - delta, estimate + delta));
                }
            });
            let values: Vec<Vec<_>> = traces.iter().map(|trace| trace.iter().map(|terms| predict(&beta, terms)).collect()).collect();
            let min = values.iter().flatten().copied().fold(estimate, f64::min);
            let max = values.iter().flatten().copied().fold(estimate, f64::max);
            for (index, trace) in values.iter().enumerate() {
                let (rect, _) = ui.allocate_exact_size(egui::vec2(144.0, 64.0), egui::Sense::hover());
                let position = |fraction: f64, value: f64| egui::pos2(rect.left() + rect.width() * fraction as f32,
                    rect.bottom() - 4.0 - (rect.height() - 8.0) * ((value - min) / (max - min).max(1e-12)) as f32);
                let line: Vec<_> = trace.iter().enumerate().map(|(step, &value)| position(step as f64 / 32.0, value)).collect();
                ui.painter().add(egui::Shape::line(line, egui::Stroke::new(1.5_f32, super::BLUE)));
                let fraction = (point[index] - profile.low[index]) / (profile.high[index] - profile.low[index]).max(1e-12);
                ui.painter().circle_filled(position(fraction, estimate), 3.0, super::RED);
            }
            let target = numbers(&meta["targets"][response]);
            if target.len() == 7 {
                let score = desirability(&target, estimate);
                log_sum += score.max(1e-300).ln() * target[6];
                weight += target[6];
                ui.label(format!("{score:.5}"));
            }
            ui.end_row();
        }
        if weight > 0.0 {
            ui.strong(format!("{}: {:.6}", t("Overall desirability", "综合意愿值"), (log_sum / weight).exp()));
            ui.end_row();
        }
    });
    ui.data_mut(|data| data.insert_temp(id, point));
}

fn choice(ui: &mut Ui, label: &str, current: &mut &'static str, items: &[(&'static str, &str)]) {
    ui.label(label);
    egui::ComboBox::from_id_salt(label)
        .selected_text(items.iter().find(|item| item.0 == *current).map_or("", |item| item.1))
        .show_ui(ui, |ui| {
            for &(value, caption) in items {
                ui.selectable_value(current, value, caption);
            }
        });
    ui.end_row();
}

impl Options {
    pub(super) fn fields(&mut self, ui: &mut Ui, platform: &str, grouped: bool, multiple: bool) {
        ui.separator();
        match platform {
            "Degradation" => {
                ui.horizontal_wrapped(|ui| {
                    ui.selectable_value(&mut self.stability, false, t("Repeated Measures", "重复测量退化"));
                    ui.selectable_value(&mut self.stability, true, t("Stability Test", "稳定性检验"));
                });
                egui::Grid::new("degradation_options").show(ui, |ui| {
                    entry(ui, t("Lower Spec Limit", "规格下限"), &mut self.lower);
                    entry(ui, t("Upper Spec Limit", "规格上限"), &mut self.upper);
                    if self.stability {
                        entry(ui, t("Pooling α", "批次合并显著性水平"), &mut self.threshold);
                        entry(ui, t("One-sided confidence", "单侧置信水平"), &mut self.confidence);
                        choice(ui, t("Display model", "显示模型"), &mut self.display, &[
                            ("auto", t("Automatic", "自动选择")), ("separate", t("Separate lines", "不同截距和斜率")),
                            ("parallel", t("Parallel lines", "不同截距、共同斜率")), ("common", t("Common line", "共同截距和斜率")),
                        ]);
                    }
                    choice(ui, t("Inverse prediction", "逆预测"), &mut self.interval, &[
                        ("none", t("No interval", "无区间")), ("confidence", t("Confidence", "置信区间")),
                        ("prediction", t("Prediction", "预测区间")),
                    ]);
                    entry(ui, t("Interval α", "逆预测显著性水平"), &mut self.alpha);
                });
                ui.checkbox(&mut self.pooled, t("Pool MSE for separate lines", "不同斜率模型使用合并均方误差"));
                if self.stability && self.lower.trim().is_empty() && self.upper.trim().is_empty() {
                    ui.weak(t("Enter at least one specification limit.", "请至少填写一个规格限。"));
                }
            }
            "FitCurve" if grouped && !multiple => {
                ui.strong(t("Logistic 4P · Parallelism and relative potency", "四参数 Logistic · 平行性与相对效价"));
                ui.label(t("X must be log10(dose). Blank reference uses the first group.", "X 须为剂量的常用对数。参比留空使用首组。"));
                egui::Grid::new("assay_options").show(ui, |ui| {
                    entry(ui, t("Reference group", "参比组"), &mut self.reference);
                    entry(ui, t("Lower ratio", "等效比下限"), &mut self.ratio_low);
                    entry(ui, t("Upper ratio", "等效比上限"), &mut self.ratio_high);
                    entry(ui, "α", &mut self.alpha);
                });
            }
            "FitCurve" if !multiple => {
                ui.label(t("One Y and X: compare models, or assign Group for Logistic 4P. Multiple Y columns: row profiles.", "单个 Y、X：比较模型，指定组列可拟合四参数 Logistic。多个 Y：按行拟合曲线。"));
            }
            _ => {
                ui.strong(t("Data Format: Row", "数据格式：行"));
                ui.label(t("Assign Y in time order, Group and optional Z factors. Blank times use numeric Y suffixes, or column order for F2.", "按时间顺序指定至少三个 Y、一个组列和可选 Z 因子。时间留空取列名末尾数值；没有数值时 F2 按列顺序计算。"));
                egui::Grid::new("profile_options").show(ui, |ui| {
                    choice(ui, t("Analysis", "分析"), &mut self.mode, &[
                        ("f2", t("F2 Analysis", "F2 分析")), ("weibull", t("Weibull Growth", "Weibull 生长曲线")),
                    ]);
                    entry(ui, t("Time points", "时间点"), &mut self.times);
                    if self.mode == "f2" {
                        entry(ui, t("Reference level", "参比水平"), &mut self.reference);
                        entry(ui, t("Bootstrap samples", "自助抽样次数"), &mut self.samples);
                        entry(ui, t("Seed", "随机种子"), &mut self.seed);
                        entry(ui, "α", &mut self.bootstrap_alpha);
                    }
                });
            }
        }
    }

    pub(super) fn request(&self, platform: &str, grouped: bool, multiple: bool) -> Value {
        match platform {
            "Degradation" => native!({"application": if self.stability { "stability" } else { "repeated_measures" },
                "lower_spec": self.lower, "upper_spec": self.upper, "pooled": self.pooled, "interval": self.interval,
                "alpha": self.alpha, "confidence": self.confidence, "stability_alpha": self.threshold, "display_model": self.display}),
            "FitCurve" if multiple && self.mode == "weibull" => native!({"mode": self.mode, "times": self.times}),
            "FitCurve" if multiple => native!({"mode": self.mode, "times": self.times, "reference": self.reference,
                "samples": self.samples, "seed": self.seed, "alpha": self.bootstrap_alpha}),
            "FitCurve" if grouped => native!({"reference": self.reference, "lower_ratio": self.ratio_low,
                "upper_ratio": self.ratio_high, "alpha": self.alpha}),
            _ => native!({}),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profiler_respects_mixture_bounds_and_response_targets() {
        let meta = native!({"origin":[0.1, 0.2, 0.0], "scale":[0.7, 0.7, 1.0],
            "critical":[2.0], "covariance":[[[1.0, 0.0], [0.0, 4.0]]]});
        let profile = Profile { meta: &meta, low: vec![0.1, 0.2, -1.0], high: vec![0.9, 0.8, 1.0],
            mixture: vec![0, 1], terms: vec![vec![0], vec![1, 2]] };
        let point = profile.adjusted(&[0.5, 0.5, -1.0], 0, 0.9);
        assert!((point[0] - 0.8).abs() < 1e-12 && (point[1] - 0.2).abs() < 1e-12);
        let basis = profile.basis(&point);
        assert!((predict(&[3.0, 7.0], &basis) - 3.0).abs() < 1e-12);
        assert!((profile.half_width(0, &basis).unwrap() - 2.0).abs() < 1e-12);
        let target = [10.0, 12.0, 14.0, 0.02, 1.0, 0.02, 1.0];
        assert_eq!(desirability(&target, 12.0), 1.0);
        assert!((desirability(&target, 14.0) - 0.02).abs() < 1e-12);
    }
}
