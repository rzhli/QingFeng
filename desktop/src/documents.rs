//! Desktop document windows (Journal, Notebook, Workflow, Project, App/Dashboard, Add-In)
//! and multi-driver Database Open/Save dialog (SQLite, PostgreSQL, ODBC).
use crate::{i18n::t, native, payload::Value};
use eframe::egui;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum DocKind {
    Journal,
    Notebook,
    Workflow,
    Project,
    App,
    Dashboard,
    AddIn,
    DbOpen,
    DbSave,
}

impl DocKind {
    pub fn title(self) -> &'static str {
        match self {
            Self::Journal => t("Journal", "记录"),
            Self::Notebook => t("QingFeng Notebook", "QingFeng 笔记本"),
            Self::Workflow => t("Workflow Builder", "工作流生成器"),
            Self::Project => t("Project", "项目"),
            Self::App => t("Application", "应用程序"),
            Self::Dashboard => t("Dashboard", "仪表板"),
            Self::AddIn => t("Add-In Builder", "插件生成器"),
            Self::DbOpen => t("Open Database Table", "打开数据库表"),
            Self::DbSave => t("Save Table to Database", "保存表至数据库"),
        }
    }
}

pub struct JournalEntry {
    pub title: String,
    pub text: String,
}

fn journal_sections(ui: &mut egui::Ui, entries: &[Value], catalog_id: u64, request: &mut Option<Value>) {
    for (index, entry) in entries.iter().enumerate() {
        let title = entry["title"].as_str().unwrap_or_default();
        if let Some(children) = entry["children"].as_array() {
            egui::CollapsingHeader::new(egui::RichText::new(title).strong().size(16.0))
                .id_salt(("journal_section", catalog_id, index))
                .show_background(true)
                .default_open(entry["open"].as_bool().unwrap_or(true))
                .show(ui, |ui| journal_sections(ui, children, catalog_id, request));
        } else if let Some(table) = entry["table"].as_u64() {
            if ui.button(title).on_hover_text(t("Open embedded data table", "打开内嵌数据表")).clicked() {
                *request = Some(native!({"op":"doc_journal", "action":"open_table", "catalog_id":catalog_id, "table":table}));
            }
        } else if let Some(text) = entry["text"].as_str() {
            ui.label(text);
        }
    }
}

pub struct NotebookCell {
    pub kind: String, // "script" or "text" or "section"
    pub source: String,
    pub output: String,
}

pub struct WorkflowEntry {
    pub name: String,
    pub script: String,
}

pub struct DocDialog {
    pub kind: DocKind,
    pub title: String,
    pub path: String,
    pub pending: bool,
    pub status: String,
    pub error: String,
    // Journal
    pub journal_items: Vec<JournalEntry>,
    journal_catalog: Option<(u64, Vec<Value>)>,
    pub new_section_title: String,
    // Notebook
    pub notebook_blocks: Vec<NotebookCell>,
    pub selected_block: usize,
    // Workflow
    pub workflow_steps: Vec<WorkflowEntry>,
    // Project
    pub project_tables: Vec<(String, String)>,
    pub new_table_path: String,
    // App / Dashboard
    pub app_description: String,
    pub dashboard_template: String,
    pub templates: Vec<(String, String)>,
    // Add-In
    pub addin_id: String,
    pub addin_script: String,
    // DB Open / Save
    pub db_driver: String,
    pub db_spec: String,
    pub db_user: String,
    pub db_password: String,
    db_override_timeout: bool,
    db_read_timeout: i32,
    pub db_tables: Vec<String>,
    pub db_table: String,
    pub db_sql: String,
}

impl DocDialog {
    pub fn new(kind: DocKind, active_table_name: &str) -> Self {
        let mut d = Self {
            kind,
            title: match kind {
                DocKind::Journal => "Journal".into(),
                DocKind::Notebook => "Notebook".into(),
                DocKind::Workflow => "Workflow".into(),
                DocKind::Project => "Project".into(),
                DocKind::App => "Application".into(),
                DocKind::Dashboard => "Dashboard".into(),
                DocKind::AddIn => "Custom Add-In".into(),
                DocKind::DbOpen | DocKind::DbSave => active_table_name.into(),
            },
            path: String::new(),
            pending: false,
            status: String::new(),
            error: String::new(),
            journal_items: Vec::new(),
            journal_catalog: None,
            new_section_title: String::new(),
            notebook_blocks: vec![NotebookCell {
                kind: "script".into(),
                source: String::new(),
                output: String::new(),
            }],
            selected_block: 0,
            workflow_steps: vec![WorkflowEntry {
                name: "Step 1".into(),
                script: String::new(),
            }],
            project_tables: Vec::new(),
            new_table_path: String::new(),
            app_description: String::new(),
            dashboard_template: "2x2".into(),
            templates: vec![
                ("2x1".into(), "2x1 Dashboard".into()),
                ("2x2".into(), "2x2 Dashboard".into()),
                ("3x1+1".into(), "3x1+1 Dashboard".into()),
                ("3x2".into(), "3x2 Dashboard".into()),
                ("selection_filter".into(), "Selection Filter".into()),
                (
                    "hierarchical_filter".into(),
                    "Hierarchical Selection Filter".into(),
                ),
                ("blank".into(), "Blank Dashboard".into()),
            ],
            addin_id: "org.qingfeng.custom".into(),
            addin_script: String::new(),
            db_driver: "sqlite".into(),
            db_spec: String::new(),
            db_user: String::new(),
            db_password: String::new(),
            db_override_timeout: false,
            db_read_timeout: 60,
            db_tables: Vec::new(),
            db_table: active_table_name.into(),
            db_sql: String::new(),
        };
        if kind == DocKind::App {
            d.dashboard_template.clear();
        }
        d
    }

    pub fn add_notebook_block(&mut self, kind: &str, source: String) {
        self.notebook_blocks.push(NotebookCell {
            kind: kind.into(),
            source,
            output: String::new(),
        });
        self.selected_block = self.notebook_blocks.len().saturating_sub(1);
    }

    pub fn remove_selected_notebook_block(&mut self) {
        if self.notebook_blocks.len() > 1 && self.selected_block < self.notebook_blocks.len() {
            self.notebook_blocks.remove(self.selected_block);
            self.selected_block = self
                .selected_block
                .min(self.notebook_blocks.len().saturating_sub(1));
        }
    }

    pub fn receive(&mut self, op: &str, data: &Value) {
        self.pending = false;
        self.error.clear();
        match op {
            "doc_journal" => {
                if let (Some(id), Some(entries)) = (data["catalog_id"].as_u64(), data["entries"].as_array()) {
                    self.title = data["title"].as_str().unwrap_or("Journal").into();
                    self.journal_catalog = Some((id, entries.clone()));
                    self.status.clear();
                } else if let Some(name) = data["opened_table"].as_str() {
                    self.status = format!("{}: {name} ({} × {})", t("Opened", "已打开"),
                        data["rows"].as_u64().unwrap_or_default(), data["columns"].as_u64().unwrap_or_default());
                } else if let Some(st) = data["section_title"].as_str() {
                    self.journal_catalog = None;
                    if self.path.to_lowercase().ends_with(".jrn") { self.path.clear(); }
                    self.journal_items.push(JournalEntry {
                        title: st.into(),
                        text: data["text"].as_str().unwrap_or_default().into(),
                    });
                    self.status = t(
                        "Added current output to journal.",
                        "已将当前内容添加到记录。",
                    )
                    .into();
                } else if let Some(items) = data["items"].as_array() {
                    self.journal_catalog = None;
                    if let Some(title) = data["title"].as_str() {
                        self.title = title.into();
                    }
                    self.journal_items = items
                        .iter()
                        .map(|it| JournalEntry {
                            title: it["title"].as_str().unwrap_or("Section").into(),
                            text: it["text"].as_str().unwrap_or_default().into(),
                        })
                        .collect();
                    self.status = t("Loaded journal.", "已加载记录。").into();
                } else if let Some(p) = data["path"].as_str() {
                    self.status = format!("{}: {p}", t("Saved", "已保存"));
                }
            }
            "doc_notebook" => {
                if let Some(blocks) = data["blocks"].as_array() {
                    if let Some(title) = data["title"].as_str() {
                        self.title = title.into();
                    }
                    self.notebook_blocks = blocks
                        .iter()
                        .map(|b| NotebookCell {
                            kind: b["kind"].as_str().unwrap_or("script").into(),
                            source: b["source"].as_str().unwrap_or_default().into(),
                            output: b["output"].as_str().unwrap_or_default().into(),
                        })
                        .collect();
                    if self.notebook_blocks.is_empty() {
                        self.add_notebook_block("script", String::new());
                    }
                    self.status = t("Notebook updated.", "笔记本已更新。").into();
                } else if let Some(p) = data["path"].as_str() {
                    self.status = format!("{}: {p}", t("Saved", "已保存"));
                } else if let Some(scr) = data["script"].as_str() {
                    self.status = format!(
                        "{} ({} chars)",
                        t("Exported script", "已导出脚本"),
                        scr.len()
                    );
                }
            }
            "doc_workflow" => {
                if let Some(steps) = data["steps"].as_array() {
                    self.workflow_steps = steps
                        .iter()
                        .map(|s| WorkflowEntry {
                            name: s["name"].as_str().unwrap_or("Step").into(),
                            script: s["script"].as_str().unwrap_or_default().into(),
                        })
                        .collect();
                    self.status = t("Loaded workflow.", "已加载工作流。").into();
                } else if let Some(n) = data["steps_ran"].as_u64() {
                    self.status = format!("{} ({n})", t("Workflow completed", "工作流已运行完成"));
                } else if let Some(p) = data["path"].as_str() {
                    self.status = format!("{}: {p}", t("Saved", "已保存"));
                }
            }
            "doc_project" => {
                if let Some(tables) = data["tables"].as_array() {
                    if let Some(n) = data["name"].as_str() {
                        self.title = n.into();
                    }
                    self.project_tables = tables
                        .iter()
                        .filter_map(|t| {
                            Some((
                                t["name"].as_str()?.to_owned(),
                                t["path"].as_str()?.to_owned(),
                            ))
                        })
                        .collect();
                    self.status = t("Loaded project.", "已加载项目。").into();
                } else if let Some(p) = data["path"].as_str() {
                    self.status = format!("{}: {p}", t("Saved", "已保存"));
                }
            }
            "doc_app" => {
                if let Some(tmpls) = data["templates"].as_array() {
                    self.templates = tmpls
                        .iter()
                        .filter_map(|t| {
                            Some((
                                t["key"].as_str()?.to_owned(),
                                t["name"].as_str()?.to_owned(),
                            ))
                        })
                        .collect();
                } else if let Some(p) = data["path"].as_str() {
                    if let Some(n) = data["name"].as_str() {
                        self.title = n.into();
                    }
                    if let Some(d) = data["description"].as_str() {
                        self.app_description = d.into();
                    }
                    self.status = format!("{}: {p}", t("Document ready", "文档已处理"));
                }
            }
            "doc_addin" => {
                if let Some(id) = data["id"].as_str() {
                    self.addin_id = id.into();
                }
                if let Some(n) = data["name"].as_str() {
                    self.title = n.into();
                }
                if let Some(s) = data["script"].as_str() {
                    self.addin_script = s.into();
                }
                if let Some(p) = data["path"].as_str() {
                    self.status = format!("{}: {p}", t("Add-In ready", "插件包已处理"));
                }
            }
            "db_conn_tables" => {
                self.db_tables = data["tables"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect();
                if let Some(first) = self.db_tables.first() {
                    self.db_table = first.clone();
                }
                self.status = format!(
                    "{}: {}",
                    t("Tables found", "发现数据表"),
                    self.db_tables.len()
                );
            }
            "db_conn_open" | "db_conn_save" => {
                self.status = t("Database operation completed.", "数据库操作已完成。").into();
            }
            _ => {}
        }
    }

    pub fn fail(&mut self, error: &str) {
        self.pending = false;
        self.error = error.into();
    }

    fn database_request(&mut self, op: &str) -> Value {
        let mut request = native!({"op": op, "driver": self.db_driver, "spec": self.db_spec});
        if self.db_driver != "sqlite" {
            request["user"] = native!(self.db_user);
            request["password"] = native!(self.db_password);
        }
        if self.db_driver == "postgres" && self.db_override_timeout {
            request["read_timeout"] = native!(self.db_read_timeout);
        }
        if op != "db_conn_tables" {
            request["table"] = native!(self.db_table);
        }
        if op == "db_conn_open" && self.db_driver != "sqlite" {
            request["sql"] = native!(self.db_sql);
        }
        self.pending = true;
        self.error.clear();
        self.status.clear();
        request
    }

    pub fn show(
        &mut self,
        ctx: &egui::Context,
        busy: bool,
        session_script: &str,
    ) -> (Option<Value>, bool) {
        let mut open = true;
        let mut keep = true;
        let mut request = None;
        egui::Window::new(self.kind.title())
            .id(egui::Id::new(("doc_dialog", self.kind as u8)))
            .open(&mut open)
            .default_size([620.0, 500.0])
            .resizable(true)
            .show(ctx, |ui| {
                let (r, k) = self.show_ui(ui, busy, session_script);
                request = r;
                keep = k;
            });
        (request, open && keep)
    }

    pub fn show_ui(
        &mut self,
        ui: &mut egui::Ui,
        busy: bool,
        session_script: &str,
    ) -> (Option<Value>, bool) {
        let mut close = false;
        let mut request = None;
        ui.add_enabled_ui(!self.pending && !busy, |ui| {
                    match self.kind {
                        DocKind::Journal if self.journal_catalog.is_some() => {
                            if let Some((id, entries)) = &self.journal_catalog {
                                ui.weak(t("Read-only journal · Buttons import data without running JSL.",
                                    "只读记录 · 点击按钮导入数据，不自动执行 JSL。"));
                                ui.separator();
                                journal_sections(ui, entries, *id, &mut request);
                            }
                        }
                        DocKind::Journal => {
                            ui.horizontal(|ui| {
                                ui.label(t("Title:", "标题:"));
                                ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(180.0));
                                if ui.button(t("Append Current Report/Table", "追加当前报表/表")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_journal", "action": "capture_current"}));
                                }
                            });
                            ui.horizontal(|ui| {
                                ui.add(egui::TextEdit::singleline(&mut self.new_section_title)
                                    .hint_text(t("New section title", "新节标题"))
                                    .desired_width(220.0));
                                if ui.button(t("Add Section", "添加节")).clicked() {
                                    let st = if self.new_section_title.trim().is_empty() {
                                        "Section".into()
                                    } else {
                                        self.new_section_title.trim().to_owned()
                                    };
                                    self.journal_items.push(JournalEntry { title: st, text: String::new() });
                                    self.new_section_title.clear();
                                }
                            });
                            egui::ScrollArea::vertical().auto_shrink([false, true]).id_salt("jrn_items").max_height(240.0).show(ui, |ui| {
                                let mut rm = None;
                                for (i, entry) in self.journal_items.iter_mut().enumerate() {
                                    ui.horizontal(|ui| {
                                        ui.strong(&entry.title);
                                        if ui.small_button("×").clicked() { rm = Some(i); }
                                    });
                                    ui.add(egui::TextEdit::multiline(&mut entry.text).desired_rows(3).desired_width(f32::INFINITY));
                                }
                                if let Some(i) = rm { self.journal_items.remove(i); }
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                ui.add(egui::TextEdit::singleline(&mut self.path).hint_text(t("Path (.qfjrn / .jrn)", "路径 (.qfjrn / .jrn)")).desired_width(280.0));
                                if ui.button(t("Save", "保存")).clicked() {
                                    let items: Vec<Value> = self.journal_items.iter()
                                        .map(|e| native!({"title": e.title.clone(), "text": e.text.clone()})).collect();
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_journal", "action": "save", "path": self.path.clone(), "title": self.title.clone(), "items": Value::Array(items)}));
                                }
                                if ui.button(t("Load", "加载")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_journal", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::Notebook => {
                            ui.horizontal(|ui| {
                                ui.label(t("Notebook:", "笔记本:"));
                                ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(160.0));
                                if ui.button(t("+ Script Block", "+ 脚本块")).clicked() { self.add_notebook_block("script", String::new()); }
                                if ui.button(t("+ Text Block", "+ 文本块")).clicked() { self.add_notebook_block("text", String::new()); }
                                if ui.button(t("+ Section", "+ 节")).clicked() { self.add_notebook_block("section", String::new()); }
                                if ui.button(t("Remove Block", "删除块")).clicked() { self.remove_selected_notebook_block(); }
                            });
                            egui::ScrollArea::vertical().auto_shrink([false, true]).id_salt("nb_blocks").max_height(260.0).show(ui, |ui| {
                                for (i, cell) in self.notebook_blocks.iter_mut().enumerate() {
                                    let sel = self.selected_block == i;
                                    ui.horizontal(|ui| {
                                        if ui.selectable_label(sel, format!("#{} [{}]", i + 1, cell.kind)).clicked() {
                                            self.selected_block = i;
                                        }
                                    });
                                    ui.add(egui::TextEdit::multiline(&mut cell.source).desired_rows(3).desired_width(f32::INFINITY));
                                    if !cell.output.is_empty() {
                                        ui.weak(&cell.output);
                                    }
                                }
                            });
                            ui.horizontal(|ui| {
                                let blocks_val = || -> Value {
                                    Value::Array(self.notebook_blocks.iter().map(|b| native!({
                                        "kind": b.kind.clone(), "source": b.source.clone(), "output": b.output.clone(),
                                    })).collect())
                                };
                                if ui.button(t("Run All Blocks", "运行全部块")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_notebook", "action": "run_all", "title": self.title.clone(), "blocks": blocks_val()}));
                                }
                                ui.add(egui::TextEdit::singleline(&mut self.path).hint_text(t("Path (.qfnb)", "路径 (.qfnb)")).desired_width(220.0));
                                if ui.button(t("Save", "保存")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_notebook", "action": "save", "path": self.path.clone(), "title": self.title.clone(), "blocks": blocks_val()}));
                                }
                                if ui.button(t("Load", "加载")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_notebook", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::Workflow => {
                            ui.horizontal(|ui| {
                                if ui.button(t("+ Add Step", "+ 添加步骤")).clicked() {
                                    let n = self.workflow_steps.len() + 1;
                                    self.workflow_steps.push(WorkflowEntry { name: format!("Step {n}"), script: String::new() });
                                }
                                if !session_script.trim().is_empty() && ui.button(t("Record Session Script", "录制当前会话脚本")).clicked() {
                                    let n = self.workflow_steps.len() + 1;
                                    self.workflow_steps.push(WorkflowEntry { name: format!("Session Step {n}"), script: session_script.into() });
                                }
                                if ui.button(t("Run Workflow", "运行工作流")).clicked() {
                                    let steps: Vec<Value> = self.workflow_steps.iter()
                                        .map(|s| native!({"name": s.name.clone(), "script": s.script.clone()})).collect();
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_workflow", "action": "run", "steps": Value::Array(steps)}));
                                }
                            });
                            egui::ScrollArea::vertical().auto_shrink([false, true]).id_salt("wf_steps").max_height(240.0).show(ui, |ui| {
                                let mut rm = None;
                                for (i, s) in self.workflow_steps.iter_mut().enumerate() {
                                    ui.horizontal(|ui| {
                                        ui.add(egui::TextEdit::singleline(&mut s.name).desired_width(200.0));
                                        if ui.small_button("×").clicked() { rm = Some(i); }
                                    });
                                    ui.add(egui::TextEdit::multiline(&mut s.script).desired_rows(3).desired_width(f32::INFINITY));
                                }
                                if let Some(i) = rm { self.workflow_steps.remove(i); }
                            });
                            ui.horizontal(|ui| {
                                ui.add(egui::TextEdit::singleline(&mut self.path).hint_text(t("Path (.qfflow)", "路径 (.qfflow)")).desired_width(280.0));
                                if ui.button(t("Save", "保存")).clicked() {
                                    let steps: Vec<Value> = self.workflow_steps.iter()
                                        .map(|s| native!({"name": s.name.clone(), "script": s.script.clone()})).collect();
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_workflow", "action": "save", "path": self.path.clone(), "steps": Value::Array(steps)}));
                                }
                                if ui.button(t("Load", "加载")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_workflow", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::Project => {
                            ui.horizontal(|ui| {
                                ui.label(t("Project Name:", "项目名称:"));
                                ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(220.0));
                            });
                            ui.horizontal(|ui| {
                                ui.add(egui::TextEdit::singleline(&mut self.new_table_path).hint_text(t("Table path to add", "添加数据表路径")).desired_width(280.0));
                                if ui.button(t("Add Table", "添加表")).clicked() && !self.new_table_path.trim().is_empty() {
                                    let p = self.new_table_path.trim().to_owned();
                                    let name = std::path::Path::new(&p).file_name().and_then(|s| s.to_str()).unwrap_or("Table").to_owned();
                                    self.project_tables.push((name, p));
                                    self.new_table_path.clear();
                                }
                            });
                            egui::ScrollArea::vertical().auto_shrink([false, true]).id_salt("prj_tbls").max_height(160.0).show(ui, |ui| {
                                let mut rm = None;
                                for (i, (n, p)) in self.project_tables.iter().enumerate() {
                                    ui.horizontal(|ui| {
                                        ui.label(format!("{n}  ({p})"));
                                        if ui.small_button("×").clicked() { rm = Some(i); }
                                    });
                                }
                                if let Some(i) = rm { self.project_tables.remove(i); }
                            });
                            ui.horizontal(|ui| {
                                ui.add(egui::TextEdit::singleline(&mut self.path).hint_text(t("Path (.qfprj)", "路径 (.qfprj)")).desired_width(280.0));
                                if ui.button(t("Save", "保存")).clicked() {
                                    let tables: Vec<Value> = self.project_tables.iter()
                                        .map(|(n, p)| native!({"name": n.clone(), "path": p.clone()})).collect();
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_project", "action": "save", "path": self.path.clone(), "name": self.title.clone(), "tables": Value::Array(tables)}));
                                }
                                if ui.button(t("Load", "加载")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_project", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::App | DocKind::Dashboard => {
                            egui::Grid::new("app_doc_grid").num_columns(2).spacing([8.0, 6.0]).show(ui, |ui| {
                                ui.label(t("Name:", "名称:"));
                                ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(260.0));
                                ui.end_row();
                                if self.kind == DocKind::Dashboard {
                                    ui.label(t("Template:", "模板:"));
                                    egui::ComboBox::from_id_salt("dash_tmpl").width(240.0)
                                        .selected_text(&self.dashboard_template)
                                        .show_ui(ui, |ui| {
                                            for (k, label) in &self.templates {
                                                ui.selectable_value(&mut self.dashboard_template, k.clone(), label);
                                            }
                                        });
                                    ui.end_row();
                                }
                                ui.label(t("Description:", "说明:"));
                                ui.add(egui::TextEdit::singleline(&mut self.app_description).desired_width(260.0));
                                ui.end_row();
                                ui.label(t("Path (.qfapp):", "路径 (.qfapp):"));
                                ui.add(egui::TextEdit::singleline(&mut self.path).desired_width(260.0));
                                ui.end_row();
                            });
                            ui.horizontal(|ui| {
                                if ui.button(t("Save", "保存")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({
                                        "op": "doc_app", "action": "save", "path": self.path.clone(),
                                        "name": self.title.clone(), "description": self.app_description.clone(),
                                        "template": self.dashboard_template.clone(),
                                    }));
                                }
                                if ui.button(t("Load", "加载")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_app", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::AddIn => {
                            egui::Grid::new("addin_grid").num_columns(2).spacing([8.0, 6.0]).show(ui, |ui| {
                                ui.label(t("Add-In ID:", "插件 ID:"));
                                ui.add(egui::TextEdit::singleline(&mut self.addin_id).desired_width(260.0));
                                ui.end_row();
                                ui.label(t("Display Name:", "显示名称:"));
                                ui.add(egui::TextEdit::singleline(&mut self.title).desired_width(260.0));
                                ui.end_row();
                                ui.label(t("Path (.qfaddin):", "路径 (.qfaddin):"));
                                ui.add(egui::TextEdit::singleline(&mut self.path).desired_width(260.0));
                                ui.end_row();
                            });
                            ui.label(t("Entry Script:", "入口脚本:"));
                            ui.add(egui::TextEdit::multiline(&mut self.addin_script).desired_rows(5).desired_width(f32::INFINITY));
                            ui.horizontal(|ui| {
                                if ui.button(t("Save Package", "保存插件包")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({
                                        "op": "doc_addin", "action": "save", "path": self.path.clone(),
                                        "id": self.addin_id.clone(), "name": self.title.clone(),
                                        "script": self.addin_script.clone(),
                                    }));
                                }
                                if ui.button(t("Load Package", "加载插件包")).clicked() {
                                    self.pending = true;
                                    request = Some(native!({"op": "doc_addin", "action": "load", "path": self.path.clone()}));
                                }
                            });
                        }
                        DocKind::DbOpen | DocKind::DbSave => {
                            egui::Grid::new("db_conn_grid").num_columns(2).spacing([8.0, 6.0]).show(ui, |ui| {
                                ui.label(t("Driver:", "驱动:"));
                                ui.horizontal(|ui| {
                                    ui.radio_value(&mut self.db_driver, "sqlite".into(), "SQLite");
                                    ui.radio_value(&mut self.db_driver, "postgres".into(), "PostgreSQL");
                                    ui.radio_value(&mut self.db_driver, "odbc".into(), "ODBC");
                                });
                                ui.end_row();
                                ui.label(if self.db_driver == "sqlite" {
                                    t("Database File:", "数据库文件:")
                                } else {
                                    t("Connection / DSN:", "连接串 / DSN:")
                                });
                                ui.add(egui::TextEdit::singleline(&mut self.db_spec).desired_width(300.0));
                                ui.end_row();
                                if self.db_driver != "sqlite" {
                                    ui.label(t("User (optional):", "用户（可选）:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.db_user).desired_width(180.0));
                                    ui.end_row();
                                    ui.label(t("Password (optional):", "密码（可选）:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.db_password).password(true).desired_width(180.0));
                                    ui.end_row();
                                }
                                if self.db_driver == "postgres" {
                                    ui.label(t("Read timeout (s):", "读取超时（秒）："));
                                    ui.horizontal(|ui| {
                                        ui.checkbox(&mut self.db_override_timeout, t("Override DSN", "覆盖连接串设置"));
                                        if self.db_override_timeout {
                                            ui.add(egui::DragValue::new(&mut self.db_read_timeout).range(0..=i32::MAX));
                                            ui.weak(t("0 = unlimited", "0 表示不限"));
                                        } else {
                                            ui.weak(t("Unlimited if unset", "连接串未设置则不限"));
                                        }
                                    }).response.on_hover_text(t(
                                        "Limits each wait for more data, not total query time. A timeout closes the connection. Verify writes before retrying.",
                                        "限制每次等待数据的时间，而非查询总时长。超时会断开连接，重试前请先确认写入结果。",
                                    ));
                                    ui.end_row();
                                }
                                ui.label(t("Table Name:", "表名:"));
                                ui.add(egui::TextEdit::singleline(&mut self.db_table).desired_width(220.0));
                                ui.end_row();
                                if self.kind == DocKind::DbOpen && self.db_driver != "sqlite" {
                                    ui.label(t("SQL Query (optional):", "SQL 查询（可选）:"));
                                    ui.add(egui::TextEdit::singleline(&mut self.db_sql).desired_width(300.0));
                                    ui.end_row();
                                }
                            });
                            if !self.db_tables.is_empty() {
                                ui.horizontal_wrapped(|ui| {
                                    for tbl in &self.db_tables {
                                        if ui.selectable_label(self.db_table == *tbl, tbl).clicked() {
                                            self.db_table = tbl.clone();
                                        }
                                    }
                                });
                            }
                            ui.horizontal(|ui| {
                                if ui.button(t("List Tables", "列出数据表")).clicked() {
                                    request = Some(self.database_request("db_conn_tables"));
                                }
                                if self.kind == DocKind::DbOpen {
                                    if ui.button(t("Open Table", "打开表")).clicked() {
                                        request = Some(self.database_request("db_conn_open"));
                                    }
                                } else if ui.button(t("Save Active Table", "保存当前表")).clicked() {
                                    request = Some(self.database_request("db_conn_save"));
                                }
                            });
                        }
                    }

                    if !self.status.is_empty() {
                        ui.colored_label(egui::Color32::from_rgb(20, 110, 50), &self.status);
                    }
                    if !self.error.is_empty() {
                        ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    }
                    ui.separator();
                    if ui.button(t("Close", "关闭")).clicked() {
                        close = true;
                    }
                });
        (request, !close)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn embedded_table_catalog_stays_open_after_import() {
        let mut dialog = DocDialog::new(DocKind::Journal, "");
        dialog.receive("doc_journal", &native!({"catalog_id":7, "title":"Teaching",
            "entries":[{"title":"Tablet Production.jmp", "table":1}]}));
        dialog.receive("doc_journal", &native!({"opened_table":"Tablet Production", "rows":90, "columns":24}));
        assert_eq!(dialog.title, "Teaching");
        let (id, entries) = dialog.journal_catalog.as_ref().unwrap();
        assert_eq!(*id, 7);
        assert_eq!(entries[0]["table"], 1);
        assert!(dialog.status.contains("90 × 24"));
        dialog.receive("doc_journal", &native!({"title":"Native", "items":[]}));
        assert!(dialog.journal_catalog.is_none());
    }

    #[test]
    fn postgres_timeout_is_an_optional_driver_specific_override() {
        let mut dialog = DocDialog::new(DocKind::DbOpen, "sample");
        dialog.db_driver = "postgres".into();
        dialog.db_spec = "host=localhost read_timeout=25".into();
        let inherited = dialog.database_request("db_conn_tables");
        assert!(inherited.get("read_timeout").is_none());
        assert_eq!(inherited["spec"], "host=localhost read_timeout=25");
        dialog.db_override_timeout = true;
        for op in ["db_conn_tables", "db_conn_open", "db_conn_save"] {
            dialog.db_read_timeout = 12;
            assert_eq!(dialog.database_request(op)["read_timeout"], 12);
            dialog.db_read_timeout = 0;
            assert_eq!(dialog.database_request(op)["read_timeout"], 0);
        }
        for driver in ["odbc", "sqlite"] {
            dialog.db_driver = driver.into();
            assert!(dialog.database_request("db_conn_open").get("read_timeout").is_none());
        }
    }
}
