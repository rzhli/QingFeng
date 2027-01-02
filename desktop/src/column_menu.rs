//! Column red-triangle commands and dialogs shared by the grid and sidebar.
use crate::{i18n::t, model::Snapshot, native, payload::Value};
use eframe::egui;

pub fn visible_indices(snapshot: &Snapshot) -> Vec<usize> {
    let mut groups = std::collections::HashSet::new();
    let mut indices: Vec<_> = snapshot
        .columns
        .iter()
        .enumerate()
        .filter_map(|(i, c)| {
            let attrs = &snapshot.column_options["attributes"][c.name.as_str()];
            if attrs["hidden"] == true {
                return None;
            }
            if let Some(group) = attrs["group"].as_str() {
                if snapshot.column_options["groups"][group]["collapsed"] == true
                    && !groups.insert(group.to_owned())
                {
                    return None;
                }
            }
            Some(i)
        })
        .collect();
    indices.sort_by_key(|i| {
        snapshot.column_options["attributes"][snapshot.columns[*i].name.as_str()]["frozen"] != true
    });
    indices
}

// A frozen cell keeps its own data index, while its viewport rectangle stays
// beside the row gutter as the remaining columns scroll horizontally.
pub fn cell_ui(
    ui: &mut egui::Ui,
    left: f32,
    frozen: bool,
    frozen_right: f32,
    draw: impl FnOnce(&mut egui::Ui),
) {
    let original = ui.max_rect();
    let rect = if frozen {
        egui::Rect::from_min_size(egui::pos2(left, original.top()), original.size())
    } else {
        original
    };
    let mut clip = ui.clip_rect();
    if frozen {
        clip.min.x = rect.left();
        clip.max.x = rect.right();
    } else {
        clip.min.x = clip.min.x.max(frozen_right);
    }
    ui.scope_builder(
        egui::UiBuilder::new().max_rect(rect).layout(*ui.layout()),
        |ui| {
            ui.set_clip_rect(clip);
            draw(ui);
        },
    );
}

pub enum Action {
    Request(Value),
    Dialog(&'static str),
    Select(&'static str),
    New,
    Formula,
    Delete,
    ResetWidth,
}

fn item(ui: &mut egui::Ui, filter: &str, label: &str, enabled: bool) -> bool {
    if !filter.is_empty() && !label.to_lowercase().contains(&filter.to_lowercase()) {
        return false;
    }
    let clicked = ui
        .add_enabled(
            enabled,
            egui::Button::new(label)
                .frame(false)
                .min_size(egui::vec2(210.0, 22.0)),
        )
        .clicked();
    if clicked {
        ui.close();
    }
    clicked
}

pub fn menu(
    ui: &mut egui::Ui,
    snapshot: &Snapshot,
    names: &[String],
    filter: &mut String,
) -> Option<Action> {
    ui.set_min_width(230.0);
    ui.add(
        egui::TextEdit::singleline(filter)
            .hint_text(t("Filter", "过滤器"))
            .desired_width(210.0),
    );
    let mut result = None;
    let selected = !names.is_empty();
    let request = |action: &str| {
        native!({"op":"column_menu", "action":action,
        "table_generation":snapshot.table_generation, "columns":names})
    };
    if item(ui, filter, t("New Column...", "新建列..."), true) {
        result = Some(Action::New);
    }
    ui.menu_button(t("Column Selection", "列选择"), |ui| {
        if item(
            ui,
            filter,
            t("Go To...", "转至..."),
            !snapshot.columns.is_empty(),
        ) {
            result = Some(Action::Dialog("goto"));
        }
        for (label, action) in [
            (t("Next Selected Column", "下一个选定列"), "next"),
            (t("Previous Selected Column", "上一个选定列"), "previous"),
            (t("Invert Column Selection", "反转列选择"), "invert"),
        ] {
            if item(ui, filter, label, true) {
                result = Some(Action::Select(action));
            }
        }
    });
    ui.menu_button(t("Reorder Columns", "列重新排序"), |ui| {
        if item(
            ui,
            filter,
            t("Move Selected Columns...", "移动选定列..."),
            selected,
        ) {
            result = Some(Action::Dialog("move"));
        }
        for (label, order) in [
            (t("Original Order", "原始顺序"), "original"),
            (t("By Name", "按名称重新排序"), "name"),
            (t("By Data Type", "按数据类型重新排序"), "data_type"),
            (t("By Modeling Type", "按建模类型重新排序"), "modeling"),
            (t("Reverse", "倒序"), "reverse"),
        ] {
            if item(ui, filter, label, true) {
                let mut r = request("reorder");
                r["order"] = native!(order);
                result = Some(Action::Request(r));
            }
        }
    });
    for (label, kind, enabled) in [
        (t("Column Info...", "列信息..."), "info", selected),
        (
            t("Columns Manager", "列管理器"),
            "manager",
            !snapshot.columns.is_empty(),
        ),
        (
            t("Standardize Attributes...", "标准化特性..."),
            "attributes",
            selected,
        ),
    ] {
        if item(ui, filter, label, enabled) {
            result = Some(Action::Dialog(kind));
        }
    }
    ui.menu_button(t("Preselect Role", "预选择角色"), |ui| {
        for (label, role) in [
            (t("None", "无"), "none"),
            ("X", "x"),
            ("Y", "y"),
            (t("Weight", "权重"), "weight"),
            (t("Frequency", "频数"), "freq"),
            (t("Validation", "验证"), "validation"),
        ] {
            if item(ui, filter, label, selected) {
                let mut r = request("role");
                r["role"] = native!(role);
                result = Some(Action::Request(r));
            }
        }
    });
    if item(ui, filter, t("Formula...", "公式..."), true) {
        result = Some(Action::Formula);
    }
    ui.separator();
    for (label, flag) in [
        (t("Label / Unlabel", "添加标签/撤销标签"), "label"),
        (t("Scroll Lock / Unlock", "滚动锁定/撤销锁定"), "frozen"),
        (t("Hide / Unhide", "隐藏/撤销隐藏"), "hidden"),
        (t("Exclude / Unexclude", "排除/撤销排除"), "excluded"),
        (t("Use for Marker", "用于标记"), "marker"),
    ] {
        let on = selected
            && names
                .iter()
                .all(|n| snapshot.column_options["attributes"][n.as_str()][flag] == true);
        if item(
            ui,
            filter,
            &format!("{}{}", if on { "✓ " } else { "" }, label),
            selected,
        ) {
            let mut r = request("flag");
            r["flag"] = native!(flag);
            result = Some(Action::Request(r));
        }
    }
    if item(ui, filter, t("Recode...", "重新编码..."), names.len() == 1) {
        result = Some(Action::Dialog("recode"));
    }
    ui.menu_button(t("Utilities", "实用工具"), |ui| {
        for (label, action) in [
            (t("Compress Columns", "压缩列"), "compress"),
            (t("Make Text Columns", "创建文本列"), "text"),
            (t("Make Indicator Columns", "创建指示列"), "indicator"),
            (t("Labels to Codes", "标签转换为代码"), "labels_to_codes"),
            (t("Codes to Labels", "代码转换为标签"), "codes_to_labels"),
        ] {
            if item(ui, filter, label, selected) {
                result = Some(Action::Request(request(action)));
            }
        }
        for (label, kind) in [
            (t("Combine Columns...", "合并列..."), "combine"),
            (t("Make Binning Formula...", "创建分箱公式..."), "bins"),
            (t("Text Match...", "文本匹配..."), "text_match"),
        ] {
            if item(ui, filter, label, selected) {
                result = Some(Action::Dialog(kind));
            }
        }
    });
    ui.menu_button(t("Column Names", "列名称"), |ui| {
        for (label, action) in [
            (t("Move Up", "上移"), "promote"),
            (t("Move Up and Append", "上移和追加"), "promote_append"),
            (t("Move Down", "下移"), "demote"),
        ] {
            if item(ui, filter, label, selected) {
                result = Some(Action::Request(request(action)));
            }
        }
        if item(
            ui,
            filter,
            t("Recode Column Names...", "重新编码列名称..."),
            selected,
        ) {
            result = Some(Action::Dialog("rename"));
        }
    });
    if item(
        ui,
        filter,
        t("Clear Cell Colors", "清除单元格颜色"),
        selected,
    ) {
        result = Some(Action::Request(request("clear_colors")));
    }
    if item(
        ui,
        filter,
        t("Reset Display Width", "重置显示宽度"),
        selected,
    ) {
        result = Some(Action::ResetWidth);
    }
    if item(ui, filter, t("Group Columns", "组合列"), selected) {
        result = Some(Action::Dialog("group"));
    }
    for (label, action) in [
        (t("Ungroup Columns", "取消组合列"), "ungroup"),
        (t("Expand All Groups", "展开所有列组"), "expand_groups"),
        (t("Collapse All Groups", "折叠所有列组"), "collapse_groups"),
    ] {
        if item(ui, filter, label, selected) {
            result = Some(Action::Request(request(action)));
        }
    }
    ui.separator();
    if item(ui, filter, t("Delete Columns", "删除列"), selected) {
        result = Some(Action::Delete);
    }
    result
}

/// The column-heading context menu is deliberately distinct from the Cols
/// red-triangle menu. Its order and property hierarchy follow the supplied
/// column-header screenshot.
pub fn property_menu_entry(id: &str) -> (&'static str, Action) {
    match id {
        "coding" => (t("Coding", "编码"), Action::Dialog("property_coding")),
        "design_role" => (t("Design Role", "设计角色"), Action::Dialog("property_design_role")),
        "factor_changes" => (t("Factor Changes", "因子更改"), Action::Dialog("info")),
        "units" => (t("Units", "单位"), Action::Dialog("property_units")),
        "response_limits" => (t("Response Limits", "响应限"), Action::Dialog("property_response_limits")),
        "spec_limits" => (t("Spec Limits", "规格限"), Action::Dialog("property_spec_limits")),
        "formula" => (t("Formula", "公式"), Action::Formula),
        "value_labels" => (t("Value Labels", "值标签"), Action::Dialog("property_value_labels")),
        "value_order" => (t("Value Order", "值顺序"), Action::Dialog("property_value_order")),
        "value_colors" => (t("Value Colors", "值颜色"), Action::Dialog("property_value_colors")),
        "notes" => (t("Notes", "注释"), Action::Dialog("property_notes")),
        "forced_values" => (t("Forced Values", "强制值"), Action::Dialog("property_forced_values")),
        _ => (t("Column Info", "列信息"), Action::Dialog("info")),
    }
}

pub fn header_menu(
    ui: &mut egui::Ui,
    snapshot: &Snapshot,
    names: &[String],
    filter: &mut String,
) -> Option<crate::menu_bar::Cmd> {
    use crate::{
        menu_bar::{Cmd, Glyph, Mark, Node, Sep, item},
        nodes,
    };
    ui.set_min_width(230.0);
    ui.add(
        egui::TextEdit::singleline(filter)
            .hint_text(t("Filter", "过滤器"))
            .desired_width(220.0),
    );
    ui.add_space(3.0);
    let selected = !names.is_empty();
    let single = names.len() == 1;
    let request = |action: &str| {
        native!({"op":"column_menu", "action":action,
            "table_generation":snapshot.table_generation, "columns":names})
    };
    let dialog = |kind: &'static str| Cmd::Col(Action::Dialog(kind));
    let property = |entry: crate::menu_bar::Item, kind: &'static str| {
        entry.cmd(dialog(kind)).when(selected)
    };
    let labeled = selected
        && names.iter().all(|name| {
            snapshot.column_options["attributes"][name.as_str()]["label"] == true
        });
    let mut label_request = request("flag");
    label_request["flag"] = native!("label");
    let column = names.first().cloned().unwrap_or_default();
    let color_palette = || {
        let mut entries: Vec<Node> = vec![item("Default", "默认")
            .cmd(Cmd::Col(Action::Request(native!({
                "op": "color_cells",
                "table_generation": snapshot.table_generation,
                "columns": names,
                "color": "",
            }))))
            .when(selected)
            .into()];
        for index in 1..=12 {
            let c = crate::row_menu::color(index);
            let hex = format!("#{:02X}{:02X}{:02X}", c.r(), c.g(), c.b());
            entries.push(
                item("", "")
                    .glyph(Glyph::Swatch(c))
                    .cmd(Cmd::Col(Action::Request(native!({
                        "op": "color_cells",
                        "table_generation": snapshot.table_generation,
                        "columns": names,
                        "color": hex,
                    }))))
                    .when(selected)
                    .into(),
            );
        }
        entries
    };
    // Order, separators and wording follow the reference column-heading menu
    // and its Column Properties list (labels from the reference string table).
    let properties = nodes![
        item("Formula", "公式").cmd(Cmd::Col(Action::Formula)).when(selected),
        property(item("Notes", "注释"), "property_notes"),
        item("Tags", "标记"),
        Sep,
        item("Range Check", "范围检查"),
        item("List Check", "列表检查"),
        item("Missing Value Codes", "缺失值代码"),
        Sep,
        property(item("Value Labels", "值标签"), "property_value_labels"),
        item("Value Scores", "值得分"),
        property(item("Value Order", "值顺序"), "property_value_order"),
        property(item("Value Colors", "值颜色"), "property_value_colors"),
        item("Color Gradient", "颜色渐变"),
        property(item("Forced Values", "强制值"), "property_forced_values"),
        Sep,
        item("Axis", "轴"),
        property(item("Units", "单位"), "property_units"),
        Sep,
        property(item("Response Limits", "响应限"), "property_response_limits"),
        property(item("Design Role", "设计角色"), "property_design_role"),
        property(item("Coding", "编码"), "property_coding"),
        item("Mixture", "混料"),
        item("Factor Changes", "因子更改"),
        item("Detection Limits", "检测限值"),
        Sep,
        property(item("Spec Limits", "规格限"), "property_spec_limits"),
        item("Control Limits", "控制限"),
        item("Process Screening", "过程筛选"),
        item("Sigma", "Sigma"),
        item("Process Capability Distribution", "过程能力分布"),
        item("MSA", "MSA"),
        Sep,
        item("Distribution", "分布"),
        item("Time Frequency", "时间频率"),
        item("Map Role", "地图角色"),
        item("Supercategories", "超类别"),
        item("Multiple Response", "多重响应"),
        item("Target Level", "目标水平"),
        item("Control Level", "控制水平"),
        item("Profit Matrix", "收益矩阵"),
        item("Informative Missing", "信息性缺失"),
        Sep,
        item("Expression Role", "表达式角色"),
        item("Event Handler", "事件处理程序"),
        item("Link ID", "链接 ID"),
        item("Link Reference", "链接引用"),
        item("Next in Hierarchy", "层次中的下一个"),
        item("Other...", "其他..."),
    ];
    let mut entries = nodes![
        item("Column Info...", "列信息...")
            .cmd(dialog("info"))
            .when(selected),
        item("Standardize Attributes...", "标准化特性...")
            .cmd(dialog("attributes"))
            .when(selected),
        item("Column Properties", "列属性").sub(properties),
        item("Formula...", "公式...")
            .glyph(Glyph::Letter('+'))
            .cmd(Cmd::Col(Action::Formula))
            .when(selected),
        item("Recode...", "重新编码...")
            .glyph(Glyph::Pencil)
            .cmd(dialog("recode"))
            .when(single),
        Sep,
        item("New Formula Column", "新建公式列").sub(nodes![
            item("Formula...", "公式...").cmd(Cmd::Col(Action::Formula)).when(selected),
        ]),
        item("Insert Columns", "插入列").cmd(Cmd::Col(Action::New)),
        item("Delete Columns", "删除列").cmd(Cmd::Col(Action::Delete)).when(selected),
        Sep,
        item("Label/Unlabel", "添加标签/撤销标签")
            .glyph(Glyph::Tag)
            .mark(if labeled { Mark::Check } else { Mark::Space })
            .cmd(Cmd::Col(Action::Request(label_request)))
            .when(selected),
        Sep,
        item("Link ID", "链接 ID").glyph(Glyph::Pin),
        Sep,
        item("Sort", "排序").sub(nodes![
            item("Sort Ascending", "升序排序")
                .cmd(Cmd::Sort { column: column.clone(), descending: false })
                .when(single),
            item("Sort Descending", "降序排序")
                .cmd(Cmd::Sort { column, descending: true })
                .when(single),
        ]),
        Sep,
        item("Header Background Color", "标题背景颜色").sub(color_palette()),
        item("Header Text Color", "标题文本颜色").sub(color_palette()),
        Sep,
        item("Paste Column Properties", "粘贴列属性"),
        item("Copy Columns", "复制列"),
        item("Paste Columns", "粘贴列"),
    ];
    let query = filter.trim().to_lowercase();
    if !query.is_empty() {
        entries.retain(|node| match node {
            Node::Sep => true,
            Node::Item(entry) => entry.label.to_lowercase().contains(&query),
        });
        entries.dedup_by(|a, b| matches!(a, Node::Sep) && matches!(b, Node::Sep));
        if matches!(entries.first(), Some(Node::Sep)) {
            entries.remove(0);
        }
        if matches!(entries.last(), Some(Node::Sep)) {
            entries.pop();
        }
    }
    crate::menu_bar::show(ui, entries)
}

pub struct Dialog {
    pub kind: &'static str,
    pub generation: u64,
    pub names: Vec<String>,
    pub pending: bool,
    pub error: String,
    source: Vec<Value>,
    index: usize,
    name: String,
    data_type: String,
    modeling: String,
    units: String,
    notes: String,
    limits: [String; 3],
    show_spec_lines: bool,
    process_importance: String,
    forced_values: String,
    name_locked: bool,
    thousands_separator: bool,
    format: String,
    placement: String,
    after: String,
    separator: String,
    bins: usize,
    pattern: String,
    replacements: Vec<String>,
    missing: Vec<bool>,
    ready: bool,
    close: bool,
    close_after_apply: bool,
    pub(crate) property_panels: [bool; PANELS],
    requested_property: Option<usize>,
    /// Level, its value label and its value color (`#RRGGBB` or empty).
    level_rows: Vec<(String, String, String)>,
    order: Vec<String>,
    /// The column's saved order completed with unlisted levels; empty without the property.
    order_before: Vec<String>,
    coding: [String; 2],
    design_role: String,
    goal: String,
    /// Lower, middle, upper, importance.
    response: [String; 4],
}

const PANELS: usize = 10;
const PROPERTY_ORDER: [usize; PANELS] = [6, 7, 1, 8, 2, 3, 4, 5, 0, 9];
const DESIGN_ROLES: [(&str, &str); 11] = [
    ("Continuous", "连续"), ("Discrete Numeric", "离散数值"), ("Categorical", "分类"),
    ("Blocking", "区组"), ("Covariate", "协变量"), ("Mixture", "混料"), ("Constant", "常数"),
    ("Uncontrolled", "不可控"), ("Random Block", "随机区组"), ("Signal", "信号"), ("Noise", "噪声"),
];
const GOALS: [(&str, &str); 4] = [
    ("Maximize", "最大化"), ("Match Target", "匹配目标"), ("Minimize", "最小化"), ("None", "无"),
];

fn panel_title(i: usize) -> &'static str {
    match i {
        0 => t("Notes", "注释"),
        1 => t("Units", "单位"),
        2 => t("Spec Limits", "规格限"),
        3 => t("Value Labels", "值标签"),
        4 => t("Value Order", "值顺序"),
        5 => t("Value Colors", "值颜色"),
        6 => t("Coding", "编码"),
        7 => t("Design Role", "设计角色"),
        8 => t("Response Limits", "响应限"),
        _ => t("Forced Values", "强制值"),
    }
}

fn hex(c: egui::Color32) -> String {
    format!("#{:02X}{:02X}{:02X}", c.r(), c.g(), c.b())
}

fn parse_hex(text: &str) -> Option<egui::Color32> {
    let v = u32::from_str_radix(text.strip_prefix('#')?, 16).ok()?;
    (text.len() == 7).then(|| egui::Color32::from_rgb((v >> 16) as u8, (v >> 8) as u8, v as u8))
}

fn string_map(v: &Value) -> std::collections::BTreeMap<String, String> {
    match v {
        Value::Object(map) => map
            .iter()
            .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_owned())))
            .collect(),
        _ => Default::default(),
    }
}

fn number_text(v: &Value) -> String {
    v.as_f64().map(|x| x.to_string()).unwrap_or_default()
}

fn forced_text(attributes: &Value) -> String {
    attributes["forced_values"].as_array().into_iter().flatten().map(Value::to_string).collect::<Vec<_>>().join("\n")
}

fn optional_number(text: &str, message: &'static str) -> Result<Option<f64>, String> {
    if matches!(text.trim(), "" | ".") { return Ok(None); }
    text.trim().parse::<f64>().ok().filter(|value| value.is_finite()).map(Some).ok_or_else(|| message.to_owned())
}

impl Dialog {
    pub fn new(kind: &'static str, snapshot: &Snapshot, names: Vec<String>) -> Self {
        let requested_property = match kind {
            "property_notes" => Some(0),
            "property_units" => Some(1),
            "property_spec_limits" => Some(2),
            "property_value_labels" => Some(3),
            "property_value_order" => Some(4),
            "property_value_colors" => Some(5),
            "property_coding" => Some(6),
            "property_design_role" => Some(7),
            "property_response_limits" => Some(8),
            "property_forced_values" => Some(9),
            _ => None,
        };
        let kind = if requested_property.is_some() { "info" } else { kind };
        Self {
            kind,
            generation: snapshot.table_generation,
            names,
            pending: true,
            error: String::new(),
            source: vec![],
            index: 0,
            name: String::new(),
            data_type: "Numeric".into(),
            modeling: "Continuous".into(),
            units: String::new(),
            notes: String::new(),
            limits: Default::default(),
            show_spec_lines: false,
            process_importance: String::new(),
            forced_values: String::new(),
            name_locked: false,
            thousands_separator: false,
            format: String::new(),
            placement: "last".into(),
            after: snapshot
                .columns
                .first()
                .map(|c| c.name.clone())
                .unwrap_or_default(),
            separator: " ".into(),
            bins: 5,
            pattern: String::new(),
            replacements: vec![],
            missing: vec![],
            ready: false,
            close: false,
            close_after_apply: true,
            property_panels: [false; PANELS],
            requested_property,
            level_rows: vec![],
            order: vec![],
            order_before: vec![],
            coding: Default::default(),
            design_role: String::new(),
            goal: "Maximize".into(),
            response: Default::default(),
        }
    }
    pub fn source_request(&self) -> Value {
        native!({"op":"column_menu","action":"read","columns":self.names,"table_generation":self.generation})
    }
    fn load_column(&mut self) {
        let c = &self.source[self.index];
        self.name = c["name"].as_str().unwrap_or("").into();
        self.data_type = c["data_type"].as_str().unwrap_or("Numeric").into();
        self.modeling = c["modeling"].as_str().unwrap_or("Continuous").into();
        self.units = c["units"].as_str().unwrap_or("").into();
        self.notes = c["notes"].as_str().unwrap_or("").into();
        self.format = c["attributes"]["format"].as_str().unwrap_or("").into();
        self.name_locked = c["attributes"]["name_locked"] == true;
        self.thousands_separator = c["attributes"]["thousands_separator"] == true;
        self.show_spec_lines = c["attributes"]["show_spec_lines"] == true;
        self.process_importance = number_text(&c["attributes"]["process_importance"]);
        self.forced_values = forced_text(&c["attributes"]);
        for (i, k) in ["lsl", "usl", "target"].iter().enumerate() {
            self.limits[i] = if c[*k].is_null() {
                String::new()
            } else {
                c[*k].to_string()
            };
        }
        let labels = string_map(&c["value_labels"]);
        let colors = string_map(&c["value_colors"]);
        let levels: Vec<String> = c["levels"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|l| l["missing"] != true)
            .filter_map(|l| l["value"].as_str().map(str::to_owned))
            .collect();
        self.level_rows = levels
            .iter()
            .map(|l| {
                (l.clone(), labels.get(l).cloned().unwrap_or_default(), colors.get(l).cloned().unwrap_or_default())
            })
            .collect();
        let saved: Vec<String> = c["value_order"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(str::to_owned))
            .collect();
        self.order = saved.clone();
        self.order.extend(levels.iter().filter(|l| !saved.contains(l)).cloned());
        self.order_before = if saved.is_empty() { vec![] } else { self.order.clone() };
        self.coding = [number_text(&c["coding"][0]), number_text(&c["coding"][1])];
        self.design_role = c["design_role"].as_str().unwrap_or("").into();
        let limits = &c["response_limits"];
        self.goal = limits["goal"].as_str().unwrap_or("Maximize").into();
        self.response = ["lower", "middle", "upper", "importance"].map(|k| number_text(&limits[k]));
        self.property_panels = [
            !self.notes.is_empty(),
            !self.units.is_empty(),
            self.limits.iter().any(|v| !v.is_empty()),
            !labels.is_empty(),
            !saved.is_empty(),
            !colors.is_empty(),
            !c["coding"].is_null(),
            !self.design_role.is_empty(),
            !limits.is_null(),
            !self.forced_values.is_empty(),
        ];
        if self.kind == "recode" {
            let levels = c["levels"].as_array().cloned().unwrap_or_default();
            self.replacements = levels
                .iter()
                .map(|l| l["value"].as_str().unwrap_or("").into())
                .collect();
            self.missing = levels.iter().map(|l| l["missing"] == true).collect();
        }
    }
    pub fn receive(&mut self, data: &Value) {
        if data["table_generation"].as_u64() != Some(self.generation) {
            return;
        }
        self.pending = false;
        self.error.clear();
        if data["action"] == "read" {
            self.source = data["columns"].as_array().cloned().unwrap_or_default();
            self.ready = !self.source.is_empty();
            if self.ready {
                self.load_column();
                if let Some(index) = self.requested_property {
                    self.property_panels[index] = true;
                }
            }
            if self.kind == "rename" {
                self.replacements = self.names.clone();
            }
            if matches!(self.kind, "group" | "combine" | "bins" | "text_match") {
                self.name.clear();
            }
        } else if data["action"] == "attributes" && !self.close_after_apply {
            let updated = data["columns"].as_array().cloned().unwrap_or_default();
            if self.kind == "manager" && !updated.is_empty() {
                self.source[self.index] = updated[0].clone();
            } else {
                self.source = updated;
            }
            self.names = self
                .source
                .iter()
                .filter_map(|c| c["name"].as_str().map(str::to_owned))
                .collect();
            self.ready = !self.source.is_empty();
            if self.ready {
                self.index = self.index.min(self.source.len() - 1);
                self.load_column();
            }
        } else {
            self.close = true;
        }
    }
    fn request(&self) -> Result<Value, String> {
        let action = match self.kind {
            "info" | "manager" | "attributes" => "attributes",
            "move" => "reorder",
            other => other,
        };
        let names = if self.kind == "manager" {
            vec![
                self.source[self.index]["name"]
                    .as_str()
                    .unwrap_or("")
                    .to_owned(),
            ]
        } else {
            self.names.clone()
        };
        let mut r = native!({"op":"column_menu","action":action,"columns":names,"table_generation":self.generation});
        match action {
            "attributes" => {
                let source = &self.source[self.index];
                let mut changes = native!({});
                for (key, value, before) in [
                    ("data_type", &self.data_type, &source["data_type"]),
                    ("modeling", &self.modeling, &source["modeling"]),
                    ("units", &self.units, &source["units"]),
                    ("notes", &self.notes, &source["notes"]),
                    ("format", &self.format, &source["attributes"]["format"]),
                ] {
                    if value != before.as_str().unwrap_or("") {
                        changes[key] = native!(value);
                    }
                }
                let attributes = &source["attributes"];
                for (key, flag) in [("name_locked", self.name_locked), ("thousands_separator", self.thousands_separator),
                    ("show_spec_lines", self.show_spec_lines)] {
                    if flag != (attributes[key] == true) { changes[key] = native!(flag); }
                }
                for (index, key) in ["lsl", "usl", "target"].into_iter().enumerate() {
                    let value = optional_number(&self.limits[index], t("Enter numeric specification limits.", "请输入数值规格限。"))?;
                    if value != source[key].as_f64() { changes[key] = native!(value); }
                }
                let importance = optional_number(&self.process_importance, t("Enter numeric process importance.", "请输入数值型过程重要性。"))?;
                if importance != attributes["process_importance"].as_f64() {
                    changes["process_importance"] = native!(importance);
                }
                if self.forced_values != forced_text(attributes) {
                    let mut values = Vec::new();
                    for line in self.forced_values.lines().filter(|line| !line.is_empty()) {
                        if self.data_type == "Numeric" {
                            let value = line.trim().parse::<f64>().ok().filter(|value| value.is_finite())
                                .ok_or_else(|| t("Enter one finite number per line.", "每行请输入一个有限数值。").to_owned())?;
                            values.push(native!(value));
                        } else {
                            values.push(native!(line));
                        }
                    }
                    changes["forced_values"] = Value::Array(values);
                }
                // Whole-property edits: sent only when they differ from the column.
                let on = self.property_panels;
                let pick = |index: usize| -> std::collections::BTreeMap<String, String> {
                    self.level_rows
                        .iter()
                        .map(|row| (row.0.clone(), if index == 1 { row.1.trim().to_owned() } else { row.2.clone() }))
                        .filter(|(_, v)| !v.is_empty())
                        .collect()
                };
                let labels = if on[3] { pick(1) } else { Default::default() };
                if labels != string_map(&source["value_labels"]) {
                    changes["value_labels"] = Value::Object(labels.into_iter().map(|(k, v)| (k, native!(v))).collect());
                }
                let colors = if on[5] { pick(2) } else { Default::default() };
                if colors != string_map(&source["value_colors"]) {
                    changes["value_colors"] = Value::Object(colors.into_iter().map(|(k, v)| (k, native!(v))).collect());
                }
                let order = if on[4] { self.order.clone() } else { vec![] };
                if order != self.order_before {
                    changes["value_order"] = native!(order);
                }
                let number = |text: &str, message: &'static str| -> Result<Option<f64>, String> {
                    if text.trim().is_empty() { return Ok(None); }
                    text.trim().parse::<f64>().ok().filter(|v| v.is_finite()).map(Some).ok_or_else(|| message.to_owned())
                };
                let coding_error = t("Enter numeric low and high coding values.", "请输入数值型的编码低值和高值。");
                let coding = if on[6] {
                    match (number(&self.coding[0], coding_error)?, number(&self.coding[1], coding_error)?) {
                        (Some(low), Some(high)) => Some([low, high]),
                        _ => return Err(coding_error.to_owned()),
                    }
                } else { None };
                let before = source["coding"][0].as_f64().zip(source["coding"][1].as_f64()).map(|(a, b)| [a, b]);
                if coding != before {
                    changes["coding"] = coding.map_or(Value::Null, |c| native!([c[0], c[1]]));
                }
                let role = if on[7] { self.design_role.clone() } else { String::new() };
                if role != source["design_role"].as_str().unwrap_or("") {
                    changes["design_role"] = native!(role);
                }
                let limit_error = t("Enter numeric response limits.", "请输入数值型的响应限。");
                let limits = if on[8] {
                    let mut values = [None; 4];
                    for (i, text) in self.response.iter().enumerate() { values[i] = number(text, limit_error)?; }
                    Some((self.goal.clone(), values))
                } else { None };
                let old = &source["response_limits"];
                let before = (!old.is_null()).then(|| (old["goal"].as_str().unwrap_or("").to_owned(),
                    ["lower", "middle", "upper", "importance"].map(|k| old[k].as_f64())));
                if limits != before {
                    changes["response_limits"] = match limits {
                        None => Value::Null,
                        Some((goal, v)) => {
                            let cell = |x: Option<f64>| x.map_or(Value::Null, |x| native!(x));
                            native!({"goal":goal,"lower":cell(v[0]),"middle":cell(v[1]),"upper":cell(v[2]),"importance":cell(v[3])})
                        }
                    };
                }
                r["changes"] = changes;
                if matches!(self.kind, "info" | "manager") && names.len() == 1 {
                    r["name"] = native!(self.name);
                }
            }
            "reorder" => {
                r["order"] = native!("move");
                r["placement"] = native!(self.placement);
                r["after"] = native!(self.after);
            }
            "recode" => {
                let levels = self.source[self.index]["levels"]
                    .as_array()
                    .cloned()
                    .unwrap_or_default();
                let maps:Vec<_>=levels.iter().enumerate().map(|(i,l)|native!({"from":l["value"],"missing":l["missing"],"to":self.replacements[i],"to_missing":self.missing[i]})).collect();
                r["mappings"] = native!(maps);
                r["name"] = native!(self.name);
                r["data_type"] = native!(self.data_type);
            }
            "rename" => {
                let maps: Vec<_> = self
                    .names
                    .iter()
                    .zip(&self.replacements)
                    .map(|(from, to)| native!({"from":from,"to":to}))
                    .collect();
                r["mappings"] = native!(maps);
            }
            _ => {
                r["name"] = native!(self.name);
                r["separator"] = native!(self.separator);
                r["bins"] = native!(self.bins);
                r["pattern"] = native!(self.pattern);
            }
        }
        Ok(r)
    }
    pub fn show(
        &mut self,
        ctx: &egui::Context,
        snapshot: &Snapshot,
        busy: bool,
    ) -> (Option<Value>, Option<String>, bool) {
        let mut open = true;
        let mut request = None;
        let mut focus = None;
        let title = match self.kind {
            "goto" => t("Go To Column", "转至列"),
            "move" => t("Move Selected Columns", "移动选定列"),
            "info" => t("Column Info", "列信息"),
            "manager" => t("Columns Manager", "列管理器"),
            "attributes" => t("Standardize Attributes", "标准化特性"),
            "recode" => t("Recode", "重新编码"),
            "rename" => t("Recode Column Names", "重新编码列名称"),
            "group" => t("Group Columns", "组合列"),
            "combine" => t("Combine Columns", "合并列"),
            "bins" => t("Binning Formula", "分箱公式"),
            _ => t("Text Match", "文本匹配"),
        };
        let info = self.kind == "info";
        let window_title = if info && self.names.len() == 1 { self.names[0].as_str() } else { title };
        egui::Window::new(window_title.to_owned())
            .id(egui::Id::new("column_menu_dialog"))
            .open(&mut open)
            .default_width(if info { 635.0 } else { 560.0 })
            .show(ctx, |ui| {
                let stale = self.generation != snapshot.table_generation;
                let enabled = self.ready && !busy && !self.pending && !stale;
                if info {
                    ui.horizontal_top(|ui| {
                        ui.vertical(|ui| {
                            ui.set_width((ui.available_width() - 90.0).max(475.0));
                            ui.label(format!("'{}' {} '{}'", self.names.join(", "), t("in table", "所在数据表"), snapshot.title));
                            ui.add_space(12.0);
                            egui::ScrollArea::vertical().id_salt("column_info_body")
                                .max_height((ctx.content_rect().height() - 155.0).max(220.0))
                                .auto_shrink([false, true]).show(ui, |ui| {
                                    if self.ready { ui.add_enabled_ui(enabled, |ui| self.attributes_ui(ui)); }
                                    if let Some(column) = self.source.get(self.index)
                                        && let Some(formula) = column["formula"].as_str().filter(|text| !text.is_empty()) {
                                        ui.label(formula);
                                    }
                                });
                        });
                        ui.vertical(|ui| {
                            ui.set_width(76.0);
                            let ok = egui::Button::new(egui::RichText::new(t("OK", "确定")).color(egui::Color32::WHITE))
                                .fill(egui::Color32::from_rgb(28, 117, 215)).min_size(egui::vec2(74.0, 24.0));
                            let accept = ui.add_enabled(enabled, ok).clicked();
                            if ui.add_sized([74.0, 24.0], egui::Button::new(t("Cancel", "取消"))).clicked() { self.close = true; }
                            let apply = ui.add_enabled(enabled, egui::Button::new(t("Apply", "应用")).min_size(egui::vec2(74.0, 24.0))).clicked();
                            if accept || apply { request = self.apply(accept); }
                            ui.menu_button("?", |ui| {
                                ui.set_width(210.0);
                                ui.label(t("Choose a property to edit. Apply saves without closing; Cancel discards unapplied changes.",
                                    "选择属性进行编辑。应用后保留窗口；取消仅放弃尚未应用的修改。"));
                            });
                        });
                    });
                    self.dialog_status(ui, stale);
                    return;
                }
                ui.add_enabled_ui(enabled, |ui| {
                    if matches!(self.kind, "goto" | "manager") {
                        let old = self.index;
                        egui::ComboBox::from_id_salt("column_dialog_pick")
                            .selected_text(&self.name)
                            .show_ui(ui, |ui| {
                                for (i, c) in self.source.iter().enumerate() {
                                    ui.selectable_value(
                                        &mut self.index,
                                        i,
                                        c["name"].as_str().unwrap_or(""),
                                    );
                                }
                            });
                        if old != self.index {
                            self.load_column();
                        }
                    } else {
                        ui.label(self.names.join(", "));
                    }
                    if matches!(self.kind, "manager" | "attributes") {
                        if self.kind == "attributes" {
                            ui.label(t(
                                "Apply these attributes to every selected column.",
                                "将以下特性应用于所有选定列。",
                            ));
                        }
                        self.attributes_ui(ui);
                        if let Some(c) = self.source.get(self.index) {
                            ui.label(format!(
                                "{}: {}   {}: {}",
                                t("Rows", "行数"),
                                c["rows"],
                                t("Missing", "缺失"),
                                c["missing"]
                            ));
                            if let Some(formula) = c["formula"].as_str().filter(|s| !s.is_empty()) {
                                ui.label(formula);
                            }
                        }
                    } else if self.kind == "move" {
                        for (key, label) in [
                            ("first", t("To First", "至最前")),
                            ("last", t("To Last", "至最后")),
                            ("after", t("After Column", "以下选定列之后")),
                        ] {
                            ui.radio_value(&mut self.placement, key.into(), label);
                        }
                        egui::ComboBox::from_id_salt("column_move_after")
                            .selected_text(&self.after)
                            .show_ui(ui, |ui| {
                                for c in &snapshot.columns {
                                    if !self.names.contains(&c.name) {
                                        ui.selectable_value(
                                            &mut self.after,
                                            c.name.clone(),
                                            &c.name,
                                        );
                                    }
                                }
                            });
                    } else if self.kind == "rename" {
                        egui::ScrollArea::vertical()
                            .max_height(380.0)
                            .show(ui, |ui| {
                                for (from, to) in self.names.iter().zip(&mut self.replacements) {
                                    ui.horizontal(|ui| {
                                        ui.label(from);
                                        ui.text_edit_singleline(to);
                                    });
                                }
                            });
                    } else if self.kind == "recode" {
                        ui.horizontal(|ui| {
                            ui.label(t("Output column", "输出列"));
                            ui.text_edit_singleline(&mut self.name);
                            self.type_picker(ui);
                        });
                        let levels = self
                            .source
                            .get(self.index)
                            .map(|c| c["levels"].as_array().cloned().unwrap_or_default())
                            .unwrap_or_default();
                        egui::ScrollArea::vertical()
                            .max_height(380.0)
                            .show(ui, |ui| {
                                egui::Grid::new("column_recode").show(ui, |ui| {
                                    for (i, l) in levels.iter().enumerate() {
                                        ui.label(if l["missing"] == true {
                                            "."
                                        } else {
                                            l["value"].as_str().unwrap_or("")
                                        });
                                        ui.text_edit_singleline(&mut self.replacements[i]);
                                        ui.checkbox(&mut self.missing[i], t("Missing", "缺失"));
                                        ui.end_row();
                                    }
                                });
                            });
                    } else if self.kind != "goto" {
                        ui.horizontal(|ui| {
                            ui.label(t("Name", "名称"));
                            ui.text_edit_singleline(&mut self.name);
                        });
                        if self.kind == "combine" {
                            ui.horizontal(|ui| {
                                ui.label(t("Separator", "分隔符"));
                                ui.text_edit_singleline(&mut self.separator);
                            });
                        }
                        if self.kind == "bins" {
                            ui.horizontal(|ui| {
                                ui.label(t("Bins", "区间数"));
                                ui.add(egui::DragValue::new(&mut self.bins).range(2..=1000));
                            });
                        }
                        if self.kind == "text_match" {
                            ui.horizontal(|ui| {
                                ui.label(t("Contains text", "包含文本"));
                                ui.text_edit_singleline(&mut self.pattern);
                            });
                        }
                    }
                });
                ui.separator();
                ui.horizontal(|ui| {
                    for (label, close_after) in
                        [(t("OK", "确定"), true), (t("Apply", "应用"), false)]
                    {
                        if !close_after && !matches!(self.kind, "manager" | "attributes") {
                            continue;
                        }
                        if ui.add_enabled(enabled, egui::Button::new(label)).clicked() {
                            if self.kind == "goto" {
                                focus = Some(self.name.clone());
                                self.close = true;
                            } else {
                                request = self.apply(close_after);
                            }
                        }
                    }
                    if ui.button(t("Cancel", "取消")).clicked() {
                        self.close = true;
                    }
                });
                self.dialog_status(ui, stale);
            });
        (request, focus, open && !self.close)
    }
    fn dialog_status(&self, ui: &mut egui::Ui, stale: bool) {
        if self.pending { ui.label(t("Working…", "正在处理…")); }
        if stale {
            ui.colored_label(egui::Color32::DARK_RED,
                t("Reopen this dialog for the current table.", "数据表已更换，请重新打开此窗口。"));
        }
        if !self.error.is_empty() { ui.colored_label(egui::Color32::DARK_RED, &self.error); }
    }
    fn apply(&mut self, close_after: bool) -> Option<Value> {
        match self.request() {
            Ok(request) => {
                self.close_after_apply = close_after;
                self.pending = true;
                self.error.clear();
                Some(request)
            }
            Err(error) => { self.error = error; None }
        }
    }
    fn type_picker(&mut self, ui: &mut egui::Ui) {
        egui::ComboBox::from_id_salt("column_data_type")
            .selected_text(match self.data_type.as_str() {
                "Numeric" => t("Numeric", "数值型"),
                "Character" => t("Character", "字符型"),
                other => other,
            })
            .show_ui(ui, |ui| {
                ui.selectable_value(
                    &mut self.data_type,
                    "Numeric".into(),
                    t("Numeric", "数值型"),
                );
                if ui
                    .selectable_value(
                        &mut self.data_type,
                        "Character".into(),
                        t("Character", "字符型"),
                    )
                    .changed()
                {
                    self.modeling = "Nominal".into();
                }
            });
    }

    fn attributes_ui(&mut self, ui: &mut egui::Ui) {
        let single = self.kind == "manager" || self.names.len() == 1;
        if self.kind == "info" && !single {
            ui.label(t(
                "Changes apply to all selected columns.",
                "修改将应用于所有选定列。",
            ));
        }
        egui::Grid::new("column_attributes")
            .num_columns(2)
            .show(ui, |ui| {
                if matches!(self.kind, "info" | "manager") {
                    ui.label(t("Column Name", "列名"));
                    ui.add_enabled(
                        single && !self.name_locked,
                        egui::TextEdit::singleline(&mut self.name).desired_width(280.0),
                    );
                    ui.end_row();
                    ui.label("");
                    ui.checkbox(&mut self.name_locked, t("Lock", "锁定")).on_hover_text(t("Lock column name", "锁定列名"));
                    ui.end_row();
                }
                ui.label(t("Data Type", "数据类型"));
                self.type_picker(ui);
                ui.end_row();
                ui.label(t("Modeling Type", "建模类型"));
                egui::ComboBox::from_id_salt("column_modeling")
                    .selected_text(match self.modeling.as_str() {
                        "Continuous" => t("Continuous", "连续型"),
                        "Ordinal" => t("Ordinal", "有序型"),
                        "Nominal" => t("Nominal", "名义型"),
                        other => other,
                    })
                    .show_ui(ui, |ui| {
                        for (key, label) in [
                            ("Continuous", t("Continuous", "连续型")),
                            ("Ordinal", t("Ordinal", "有序型")),
                            ("Nominal", t("Nominal", "名义型")),
                        ] {
                            ui.add_enabled_ui(
                                key != "Continuous" || self.data_type == "Numeric",
                                |ui| {
                                    ui.selectable_value(&mut self.modeling, key.into(), label);
                                },
                            );
                        }
                    });
                ui.end_row();
                if self.data_type == "Numeric" {
                    ui.label(t("Format", "格式"));
                    ui.horizontal(|ui| {
                        let best = self.format.is_empty() || self.format == "Best" || self.format.starts_with("Best ");
                        let label = if best { t("Best", "最佳") } else { self.format.as_str() };
                        egui::ComboBox::from_id_salt("column_format").selected_text(label.to_owned()).show_ui(ui, |ui| {
                            if ui.selectable_label(best, t("Best", "最佳")).clicked() && !best { self.format.clear(); }
                            for format in ["Fixed Dec 0", "Fixed Dec 2", "Fixed Dec 4"] {
                                ui.selectable_value(&mut self.format, format.into(), format);
                            }
                        });
                        if best {
                            let mut width = self.format.strip_prefix("Best ").and_then(|text| text.parse::<usize>().ok()).unwrap_or(12);
                            ui.label(t("Width", "宽度"));
                            if ui.add(egui::DragValue::new(&mut width).range(3..=32)).changed() { self.format = format!("Best {width}"); }
                        }
                    });
                    ui.end_row();
                    ui.label("");
                    ui.checkbox(&mut self.thousands_separator, t("Use thousands separator (,)", "使用千位分隔符 (,)"));
                    ui.end_row();
                }
            });
        ui.add_space(9.0);
        let numeric = self.data_type == "Numeric";
        ui.menu_button(t("Column Properties", "列属性"), |ui| {
            for i in 0..PANELS {
                if ui
                    .add_enabled(!matches!(i, 2 | 6 | 8) || numeric, egui::Button::new(panel_title(i)))
                    .clicked()
                {
                    self.property_panels[i] = true;
                    self.requested_property = Some(i);
                    if i == 7 && self.design_role.is_empty() { self.design_role = "Continuous".into(); }
                    ui.close();
                }
            }
        });
        if self.requested_property.is_none_or(|index| !self.property_panels[index]) {
            self.requested_property = PROPERTY_ORDER.into_iter().find(|&index| self.property_panels[index]);
        }
        ui.horizontal_top(|ui| {
            ui.vertical(|ui| {
                ui.set_width(145.0);
                egui::Frame::group(ui.style()).fill(ui.visuals().extreme_bg_color).inner_margin(2).show(ui, |ui| {
                    ui.set_width(139.0);
                    ui.set_min_height(150.0);
                    ui.spacing_mut().item_spacing.y = 0.0;
                    for index in PROPERTY_ORDER {
                        if self.property_panels[index] {
                            let selected = self.requested_property == Some(index);
                            if ui.add_sized([139.0, 23.0], egui::Button::selectable(selected, panel_title(index)).truncate()).clicked() {
                                self.requested_property = Some(index);
                            }
                        }
                    }
                });
                if ui.add_enabled(self.requested_property.is_some(), egui::Button::new(t("Remove", "移除"))).clicked()
                    && let Some(index) = self.requested_property.take() {
                        self.property_panels[index] = false;
                        match index {
                            0 => self.notes.clear(),
                            1 => self.units.clear(),
                            2 => {
                                self.limits = Default::default();
                                self.show_spec_lines = false;
                                self.process_importance.clear();
                            }
                            3 => self.level_rows.iter_mut().for_each(|r| r.1.clear()),
                            5 => self.level_rows.iter_mut().for_each(|r| r.2.clear()),
                            6 => self.coding = Default::default(),
                            7 => self.design_role.clear(),
                            8 => self.response = Default::default(),
                            9 => self.forced_values.clear(),
                            _ => {}
                        }
                }
            });
            let Some(index) = self.requested_property else { return; };
            ui.vertical(|ui| {
                ui.set_width(ui.available_width().max(290.0));
                ui.strong(panel_title(index));
                match index {
                    0 => {
                        ui.add(
                            egui::TextEdit::multiline(&mut self.notes)
                                .desired_rows(5)
                                .desired_width(f32::INFINITY),
                        );
                    }
                    1 => {
                        ui.text_edit_singleline(&mut self.units);
                    }
                    3 => {
                        egui::ScrollArea::vertical().id_salt("value_labels").max_height(170.0).show(ui, |ui| {
                            egui::Grid::new("column_value_labels").show(ui, |ui| {
                                ui.strong(t("Value", "值")); ui.strong(t("Label", "标签")); ui.end_row();
                                for row in &mut self.level_rows {
                                    ui.label(&row.0);
                                    ui.add(egui::TextEdit::singleline(&mut row.1).desired_width(200.0));
                                    ui.end_row();
                                }
                            });
                        });
                    }
                    4 => {
                        let mut swap = None;
                        egui::ScrollArea::vertical().id_salt("value_order").max_height(170.0).show(ui, |ui| {
                            egui::Grid::new("column_value_order").show(ui, |ui| {
                                for (k, level) in self.order.iter().enumerate() {
                                    ui.label(level);
                                    if ui.add_enabled(k > 0, egui::Button::new(t("Move Up", "上移")).small()).clicked() {
                                        swap = Some((k, k - 1));
                                    }
                                    if ui.add_enabled(k + 1 < self.order.len(), egui::Button::new(t("Move Down", "下移")).small()).clicked() {
                                        swap = Some((k, k + 1));
                                    }
                                    ui.end_row();
                                }
                            });
                        });
                        if let Some((a, b)) = swap { self.order.swap(a, b); }
                        if ui.small_button(t("Reverse", "倒序")).clicked() { self.order.reverse(); }
                    }
                    5 => {
                        egui::ScrollArea::vertical().id_salt("value_colors").max_height(170.0).show(ui, |ui| {
                            egui::Grid::new("column_value_colors").show(ui, |ui| {
                                for (k, row) in self.level_rows.iter_mut().enumerate() {
                                    ui.label(&row.0);
                                    let mut color = parse_hex(&row.2)
                                        .unwrap_or_else(|| crate::row_menu::color(k + 1));
                                    if ui.color_edit_button_srgba(&mut color).changed() || row.2.is_empty() {
                                        row.2 = hex(color);
                                    }
                                    ui.end_row();
                                }
                            });
                        });
                    }
                    6 => {
                        ui.add_enabled_ui(numeric, |ui| {
                            egui::Grid::new("column_coding").show(ui, |ui| {
                                ui.label(t("Low Value", "低值"));
                                ui.text_edit_singleline(&mut self.coding[0]);
                                ui.end_row();
                                ui.label(t("High Value", "高值"));
                                ui.text_edit_singleline(&mut self.coding[1]);
                                ui.end_row();
                            });
                        });
                    }
                    7 => {
                        if self.design_role.is_empty() { self.design_role = "Continuous".into(); }
                        let shown = DESIGN_ROLES.iter().find(|r| r.0 == self.design_role)
                            .map_or(self.design_role.as_str(), |r| t(r.0, r.1)).to_owned();
                        egui::ComboBox::from_id_salt("column_design_role").selected_text(shown).show_ui(ui, |ui| {
                            for (role, chinese) in DESIGN_ROLES {
                                ui.selectable_value(&mut self.design_role, role.into(), t(role, chinese));
                            }
                        });
                    }
                    8 => {
                        ui.add_enabled_ui(numeric, |ui| {
                            let shown = GOALS.iter().find(|g| g.0 == self.goal)
                                .map_or(self.goal.as_str(), |g| t(g.0, g.1)).to_owned();
                            egui::Grid::new("column_response_limits").show(ui, |ui| {
                                ui.label(t("Goal", "目标"));
                                egui::ComboBox::from_id_salt("column_response_goal").selected_text(shown).show_ui(ui, |ui| {
                                    for (goal, chinese) in GOALS {
                                        ui.selectable_value(&mut self.goal, goal.into(), t(goal, chinese));
                                    }
                                });
                                ui.end_row();
                                for (k, label) in [t("Lower", "下限"), t("Middle", "中间"), t("Upper", "上限"),
                                    t("Importance", "重要性")].iter().enumerate() {
                                    ui.label(*label);
                                    ui.text_edit_singleline(&mut self.response[k]);
                                    ui.end_row();
                                }
                            });
                        });
                    }
                    9 => {
                        ui.label(t("One value per line. Editing this property does not change data rows.",
                            "每行一个值。编辑此属性不会改动表中的观测值。"));
                        egui::ScrollArea::vertical().id_salt("forced_values_editor").max_height(195.0).show(ui, |ui| {
                            ui.add(egui::TextEdit::multiline(&mut self.forced_values).desired_width(f32::INFINITY).desired_rows(8));
                        });
                    }
                    _ => {
                        ui.add_enabled_ui(self.data_type == "Numeric", |ui| {
                            ui.add_space(10.0);
                            ui.label(t("Spec Limits define acceptable values for Process Capability, Distribution, and Process Screening. They are not statistical control limits. Leave blank or enter . for no limit.",
                                "规格限定义可接受的数值范围，用于过程能力、分布和过程筛选等分析，不是统计控制限。留空或输入 . 表示不设置。"));
                            ui.add_space(8.0);
                            egui::Grid::new("column_spec_limits").show(ui, |ui| {
                                for (i, label) in [
                                    (0, t("Lower Spec Limit", "规格下限")),
                                    (2, t("Target", "目标值")),
                                    (1, t("Upper Spec Limit", "规格上限")),
                                ] {
                                    ui.label(label);
                                    ui.add(egui::TextEdit::singleline(&mut self.limits[i]).desired_width(115.0).horizontal_align(egui::Align::RIGHT).hint_text("."));
                                    ui.end_row();
                                }
                            });
                            ui.checkbox(&mut self.show_spec_lines, t("Show as Graph Reference Lines", "显示为图形参考线"));
                            ui.horizontal(|ui| {
                                ui.label(t("Process Importance", "过程重要性"));
                                ui.add(egui::TextEdit::singleline(&mut self.process_importance).desired_width(115.0).horizontal_align(egui::Align::RIGHT).hint_text("."));
                            });
                        });
                    }
                }
            });
        });
    }
}

#[cfg(test)]
mod property_tests {
    use super::*;

    fn dialog(kind: &'static str, column: Value) -> Dialog {
        let snapshot = Snapshot::default();
        let mut dialog = Dialog::new(kind, &snapshot, vec!["Block".into()]);
        dialog.receive(&native!({"action":"read","table_generation":snapshot.table_generation,"columns":[column]}));
        dialog
    }

    fn block() -> Value {
        native!({"name":"Block","data_type":"Character","modeling":"Nominal","units":"","notes":"",
            "lsl":null,"usl":null,"target":null,"attributes":{},
            "levels":[{"value":"0","missing":false},{"value":"1","missing":false},{"value":"","missing":true}],
            "value_labels":{},"value_order":["1"],"value_colors":{},"coding":null,"design_role":"Blocking",
            "response_limits":null})
    }

    #[test]
    fn untouched_properties_send_no_changes_and_requested_panel_opens() {
        let d = dialog("property_value_labels", block());
        assert_eq!(d.kind, "info");
        assert!(d.property_panels[3] && d.property_panels[4] && d.property_panels[7]);
        assert_eq!(d.order, vec!["1".to_owned(), "0".to_owned()]);
        assert_eq!(d.request().unwrap()["changes"], native!({}));
    }

    #[test]
    fn badge_actions_select_each_property_without_overwriting_the_others() {
        let column = native!({"name":"Block","data_type":"Numeric","modeling":"Continuous","lsl":70.0,
            "notes":"lower bound","attributes":{"format":"Best 10","forced_values":[64.15,80.0]}});
        for (key, index) in [("spec_limits", 2), ("notes", 0), ("forced_values", 9)] {
            let (_, Action::Dialog(kind)) = property_menu_entry(key) else { panic!("missing editor: {key}"); };
            let editor = dialog(kind, column.clone());
            assert_eq!(editor.requested_property, Some(index));
            assert_eq!(editor.request().unwrap()["changes"], native!({}));
        }
        let mut editor = dialog("property_forced_values", column);
        assert_eq!(editor.forced_values, "64.15\n80");
        editor.forced_values = "64.15\ninvalid".into();
        assert!(editor.request().is_err());
        editor.forced_values = "64.15\n79".into();
        assert_eq!(editor.request().unwrap()["changes"], native!({"forced_values":[64.15,79.0]}));
        editor.limits[0] = ".".into();
        assert!(editor.request().unwrap()["changes"]["lsl"].is_null());
    }

    #[test]
    fn edited_and_removed_properties_are_sent_whole() {
        let mut d = dialog("info", block());
        d.level_rows[0].1 = " zero ".into();
        d.property_panels[3] = true;
        d.order.swap(0, 1);
        d.property_panels[7] = false;
        let changes = d.request().unwrap()["changes"].clone();
        assert_eq!(changes, native!({"value_labels":{"0":"zero"},"value_order":["0","1"],"design_role":""}));
    }

    #[test]
    fn coding_and_response_limits_validate_numbers() {
        let mut column = block();
        column["data_type"] = native!("Numeric");
        column["coding"] = native!([-1.0, 1.0]);
        let mut d = dialog("property_response_limits", column);
        assert_eq!(d.request().unwrap()["changes"], native!({"response_limits":
            {"goal":"Maximize","lower":null,"middle":null,"upper":null,"importance":null}}));
        d.response = ["0".into(), String::new(), "2.5".into(), "1".into()];
        d.goal = "Minimize".into();
        d.coding[1] = "3".into();
        assert_eq!(d.request().unwrap()["changes"], native!({"coding":[-1.0, 3.0], "response_limits":
            {"goal":"Minimize","lower":0.0,"middle":null,"upper":2.5,"importance":1.0}}));
        d.coding[0] = "low".into();
        assert!(d.request().is_err());
    }
}
