use crate::i18n::t;
use crate::native_dialog::{Dialog, Helper, Outcome, Request};
use eframe::egui;
use std::path::{Path, PathBuf};

/// Native system file picker, with an embedded fallback for headless systems.
pub struct FilePicker {
    pub save: bool,
    directory: PathBuf,
    path: String,
    entries: Vec<(bool, String)>,
    error: String,
    overwrite: Option<PathBuf>,
    script: bool,
    extension: String,
    extensions: Vec<&'static str>,
    export: bool,
    table_command: Option<crate::table_menu::Command>,
    augment: bool,
    easy_title: Option<String>,
    native: Option<Helper>,
    dialog: Option<Dialog>,
    native_pending: Option<PathBuf>,
}
impl FilePicker {
    pub fn new(save: bool, directory: &Path, name: &str) -> Self {
        let mut picker = Self {
            save,
            directory: directory.into(),
            path: if save {
                directory.join(name).to_string_lossy().into()
            } else {
                String::new()
            },
            entries: vec![],
            error: String::new(),
            overwrite: None,
            script: false,
            extension: "qf".into(),
            extensions: vec!["qf"],
            export: false,
            table_command: None,
            augment: false,
            easy_title: None,
            native: if cfg!(test) || std::env::var("QF_FILE_DIALOG").as_deref() == Ok("embedded")
            {
                None
            } else {
                Helper::find()
            },
            dialog: None,
            native_pending: None,
        };
        picker.refresh();
        picker
    }
    pub fn for_script(&mut self) {
        self.for_code("jsl", "session.jsl");
    }
    pub fn for_table_command(&mut self, command: crate::table_menu::Command) {
        self.table_command = Some(command);
        self.refresh();
    }

    pub fn for_augmentation(&mut self) {
        self.augment = true;
        self.refresh();
    }

    pub fn for_easy_doe(&mut self, title: &str, name: &str) {
        self.easy_title = Some(title.into());
        if self.save {
            self.path = self.directory.join(name).to_string_lossy().into_owned();
        }
        self.refresh();
    }

    fn accepts(&self, path: &Path) -> bool {
        if self.easy_title.is_some() {
            return path
                .extension()
                .and_then(|ext| ext.to_str())
                .is_some_and(|ext| ext.eq_ignore_ascii_case("qf"));
        }
        (self.table_command.is_none() && !self.augment)
            || path
                .extension()
                .and_then(|ext| ext.to_str())
                .is_some_and(|ext| {
                    matches!(
                        ext.to_ascii_lowercase().as_str(),
                        "qf"
                            | "jmp"
                            | "csv"
                            | "txt"
                            | "tsv"
                            | "xlsx"
                            | "xlsm"
                            | "parquet"
                            | "h5"
                            | "hdf5"
                            | "sqlite"
                            | "sqlite3"
                            | "db"
                    )
                })
    }
    pub fn for_code(&mut self, extension: &'static str, name: &str) {
        self.script = true;
        self.extension = extension.into();
        self.extensions = vec![extension];
        self.path = self.directory.join(name).to_string_lossy().into_owned();
    }
    pub fn for_export(&mut self, name: &str) {
        self.export = true;
        self.extension = "csv".into();
        self.extensions = vec!["csv", "tsv", "txt", "xlsx", "xlsm", "parquet"];
        self.path = self
            .directory
            .join(name)
            .with_extension("csv")
            .to_string_lossy()
            .into_owned();
    }
    fn navigate(&mut self, directory: PathBuf) {
        self.directory = directory;
        self.path.clear();
        self.overwrite = None;
        self.refresh();
    }
    fn refresh(&mut self) {
        if self.native.is_some() {
            return;
        }
        match std::fs::read_dir(&self.directory) {
            Ok(entries) => {
                self.error.clear();
                self.entries = entries
                    .filter_map(Result::ok)
                    .filter_map(|e| {
                        Some((
                            e.file_type().ok()?.is_dir(),
                            e.file_name().to_string_lossy().into_owned(),
                        ))
                    })
                    .filter(|(_, name)| !name.starts_with('.'))
                    .filter(|(directory, name)| *directory || self.accepts(Path::new(name)))
                    .collect();
                self.entries.sort_by(|a, b| {
                    b.0.cmp(&a.0)
                        .then_with(|| a.1.to_lowercase().cmp(&b.1.to_lowercase()))
                });
            }
            Err(e) => {
                self.entries.clear();
                self.error = e.to_string();
            }
        }
    }
    fn title(&self) -> String {
        if let Some(title) = &self.easy_title {
            title.clone()
        } else if self.augment {
            t("Augment Design — Open Data File", "扩充设计 — 打开数据文件").into()
        } else if let Some(command) = self.table_command {
            format!(
                "{} — {}",
                command.label(),
                t("Open Data File", "打开数据文件")
            )
        } else if self.script {
            t("Save Script", "保存脚本").into()
        } else if self.export {
            t("Export", "导出").into()
        } else if self.save {
            t("Save As", "另存为").into()
        } else {
            t("Open", "打开").into()
        }
    }

    fn native_request(&self) -> Request {
        let filters = if self.save || self.easy_title.is_some() {
            self.extensions
                .iter()
                .map(|ext| {
                    (
                        format!("{} (*.{ext})", ext.to_uppercase()),
                        vec![format!("*.{ext}")],
                    )
                })
                .collect()
        } else {
            let mut filters: Vec<(String, Vec<String>)> = vec![(
                t("Data files", "数据文件").into(),
                [
                    "qf", "jmp", "csv", "txt", "tsv", "xlsx", "xlsm", "parquet", "h5", "hdf5",
                    "sqlite", "sqlite3", "db",
                ]
                .iter()
                .map(|ext| format!("*.{ext}"))
                .collect(),
            )];
            if self.table_command.is_none() && !self.augment {
                filters.insert(
                    0,
                    (
                        t("Data, journals and scripts", "数据、记录与脚本").into(),
                        filters[0]
                            .1
                            .iter()
                            .cloned()
                            .chain(["*.jl".into(), "*.jsl".into(), "*.jrn".into(), "*.qfjrn".into()])
                            .collect(),
                    ),
                );
                filters.push((
                    t("Scripts", "脚本").into(),
                    vec!["*.jl".into(), "*.jsl".into()],
                ));
                filters.push((t("Journals", "记录").into(), vec!["*.jrn".into(), "*.qfjrn".into()]));
                filters.push((t("All files", "所有文件").into(), vec!["*".into()]));
            }
            filters
        };
        let initial = if self.path.is_empty() {
            // The trailing slash also makes GTK treat this as a directory.
            self.directory.join("")
        } else {
            PathBuf::from(&self.path)
        };
        Request {
            title: self.title(),
            initial,
            save: self.save,
            filters,
        }
    }

    fn accept_native(&mut self, mut path: PathBuf) -> Result<Option<String>, String> {
        if self.save && path.extension().is_none() {
            path.set_extension(&self.extension);
        }
        let extension = path
            .extension()
            .and_then(|x| x.to_str())
            .unwrap_or("")
            .to_lowercase();
        if !self.accepts(&path) {
            return Err(t("Choose a supported data file.", "请选择受支持的数据文件。").into());
        }
        if self.save && !self.extensions.contains(&extension.as_str()) {
            return Err(format!(
                "{}: {}",
                t("Supported extensions", "支持的扩展名"),
                self.extensions.join(", ")
            ));
        }
        if !self.save && !path.is_file() {
            return Err(t("File not found.", "文件不存在。").into());
        }
        if self.save && path.is_dir() {
            return Err(t("Choose a file, not a folder.", "请选择文件名。").into());
        }
        if self.save && path.exists() {
            let message = format!(
                "{}\n{}",
                t("The file exists. Replace it?", "文件已存在，是否替换？"),
                path.display()
            );
            self.dialog = Some(
                self.native
                    .as_ref()
                    .unwrap()
                    .confirm(&self.title(), &message)?,
            );
            self.native_pending = Some(path);
            return Ok(None);
        }
        Ok(Some(path.to_string_lossy().into_owned()))
    }

    pub fn show(&mut self, ctx: &egui::Context, open: &mut bool) -> Option<String> {
        if self.native.is_some() {
            if self.dialog.is_none() && self.error.is_empty() {
                match self.native.as_ref().unwrap().open(&self.native_request()) {
                    Ok(dialog) => self.dialog = Some(dialog),
                    Err(error) => self.error = error,
                }
            }
            if let Some(result) = self.dialog.as_mut().and_then(Dialog::poll) {
                self.dialog = None;
                match result {
                    Ok(Outcome::Cancelled) => {
                        *open = false;
                        return None;
                    }
                    Ok(Outcome::Confirmed) => {
                        *open = false;
                        return self
                            .native_pending
                            .take()
                            .map(|p| p.to_string_lossy().into_owned());
                    }
                    Ok(Outcome::Selected(path)) => {
                        self.path = path.to_string_lossy().into_owned();
                        match self.accept_native(path) {
                            Ok(Some(path)) => {
                                *open = false;
                                return Some(path);
                            }
                            Ok(None) => {}
                            Err(error) => self.error = error,
                        }
                    }
                    Err(error) => self.error = error,
                }
            }
            if self.error.is_empty() {
                ctx.request_repaint_after(std::time::Duration::from_millis(50));
                return None;
            }
            // Never replace a native cancellation with a fallback chooser.
            // Actual launch/validation failures are visible and allow retry.
            egui::Window::new(self.title())
                .open(open)
                .collapsible(false)
                .show(ctx, |ui| {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                    if ui
                        .button(t("Retry system dialog", "重新打开系统对话框"))
                        .clicked()
                    {
                        self.error.clear();
                    }
                    if ui
                        .button(t("Use built-in file browser", "使用内置文件浏览器"))
                        .clicked()
                    {
                        self.native = None;
                        self.error.clear();
                        self.refresh();
                    }
                });
            return None;
        }
        self.show_embedded(ctx, open)
    }

    fn show_embedded(&mut self, ctx: &egui::Context, open: &mut bool) -> Option<String> {
        let mut chosen = None;
        let mut close = false;
        let title = self.title();
        egui::Window::new(title)
            .id(egui::Id::new("file_picker"))
            .open(open)
            .default_width(690.0)
            .collapsible(false)
            .show(ctx, |ui| {
                ui.horizontal(|ui| {
                    if ui.button(t("↑ Parent Folder", "↑ 上一级")).clicked() {
                        if let Some(parent) = self.directory.parent() {
                            self.navigate(parent.to_path_buf());
                        }
                    }
                    ui.label(self.directory.to_string_lossy());
                });
                ui.separator();
                let mut next_dir = None;
                egui::ScrollArea::vertical()
                    .max_height(340.0)
                    .show(ui, |ui| {
                        ui.set_min_width(640.0);
                        for (is_dir, name) in &self.entries {
                            let full = self.directory.join(name).to_string_lossy().into_owned();
                            let response = ui.selectable_label(
                                self.path == full,
                                format!("{}  {}", if *is_dir { "▸" } else { "▦" }, name),
                            );
                            if response.clicked() {
                                self.path = full.clone();
                                self.overwrite = None;
                            }
                            if response.double_clicked() {
                                if *is_dir {
                                    next_dir = Some(PathBuf::from(full));
                                } else if !self.save {
                                    chosen = Some(full);
                                }
                            }
                        }
                    });
                if let Some(directory) = next_dir {
                    self.navigate(directory);
                }
                ui.separator();
                ui.label(t("File name / Full path", "文件名 / 完整路径"));
                let edited =
                    ui.add(egui::TextEdit::singleline(&mut self.path).id(egui::Id::new("file_picker_path")).desired_width(f32::INFINITY));
                if edited.changed() {
                    self.overwrite = None;
                }
                if self.save {
                    egui::ComboBox::from_id_salt("save_format")
                        .selected_text(format!("*.{}", self.extension))
                        .show_ui(ui, |ui| {
                            for extension in &self.extensions {
                                if ui
                                    .selectable_value(
                                        &mut self.extension,
                                        extension.to_string(),
                                        format!("*.{extension}"),
                                    )
                                    .changed()
                                {
                                    let mut path = PathBuf::from(&self.path);
                                    if !self.path.is_empty() {
                                        path.set_extension(extension);
                                        self.path = path.to_string_lossy().into_owned();
                                    }
                                    self.overwrite = None;
                                }
                            }
                        });
                } else if self.table_command.is_some() || self.augment {
                    ui.weak(t(
                        "Data files: .qf, .jmp, .csv, .txt, .tsv, .xlsx, .xlsm, .parquet, .h5, .hdf5, .sqlite",
                        "数据文件：.qf, .jmp, .csv, .txt, .tsv, .xlsx, .xlsm, .parquet, .h5, .hdf5, .sqlite",
                    ));
                } else {
                    ui.weak(t(
                        "Tables: .qf, .jmp, .csv, .txt, .tsv, .xlsx, .sqlite, .h5 · Journals: .jrn, .qfjrn · Scripts: .jl, .jsl",
                        "数据表：.qf, .jmp, .csv, .txt, .tsv, .xlsx, .sqlite, .h5 · 记录：.jrn, .qfjrn · 脚本：.jl, .jsl",
                    ));
                }
                if !self.error.is_empty() {
                    ui.colored_label(egui::Color32::DARK_RED, &self.error);
                }
                if self.overwrite.is_some() {
                    ui.colored_label(
                        egui::Color32::DARK_RED,
                        t("The file exists. Replace it?", "文件已存在，是否替换？"),
                    );
                }
                ui.horizontal(|ui| {
                    if ui
                        .add_enabled(
                            !self.path.trim().is_empty(),
                            egui::Button::new(if self.overwrite.is_some() {
                                t("Replace", "替换")
                            } else if self.save {
                                t("Save", "保存")
                            } else {
                                t("Open", "打开")
                            }),
                        )
                        .clicked()
                    {
                        let mut path = PathBuf::from(self.path.trim());
                        if path.is_relative() {
                            path = self.directory.join(path);
                        }
                        if path.is_dir() {
                            self.navigate(path);
                        } else {
                            if self.save && path.extension().is_none() {
                                path.set_extension(&self.extension);
                            }
                            let extension = path
                                .extension()
                                .and_then(|x| x.to_str())
                                .unwrap_or("")
                                .to_lowercase();
                            if !self.accepts(&path) {
                                self.error =
                                    t("Choose a supported data file.", "请选择受支持的数据文件。")
                                        .into();
                            } else if self.save && !self.extensions.contains(&extension.as_str()) {
                                self.error = format!(
                                    "{}: {}",
                                    t("Supported extensions", "支持的扩展名"),
                                    self.extensions.join(", ")
                                );
                            } else if self.save
                                && path.exists()
                                && self.overwrite.as_ref() != Some(&path)
                            {
                                self.overwrite = Some(path);
                            } else if !self.save && !path.is_file() {
                                self.error = t("File not found.", "文件不存在。").into();
                            } else {
                                chosen = Some(path.to_string_lossy().into_owned());
                            }
                        }
                    }
                    if ui.button(t("Cancel", "取消")).clicked() {
                        close = true;
                    }
                });
            });
        if close || chosen.is_some() {
            *open = false;
        }
        chosen
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(unix)]
    fn run(picker: &mut FilePicker) -> (bool, Option<String>) {
        let ctx = egui::Context::default();
        let mut open = true;
        let mut result = None;
        let start = std::time::Instant::now();
        while open && picker.error.is_empty() {
            let _ = ctx.run(Default::default(), |ctx| {
                result = picker.show(ctx, &mut open)
            });
            assert!(start.elapsed() < std::time::Duration::from_secs(5));
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        (open, result)
    }
    #[cfg(unix)]
    #[test]
    fn native_selection_preserves_unicode_whitespace_and_embedded_newlines() {
        let dir = std::env::temp_dir();
        let path = dir.join(format!(" 中文-{}\ncase.jmp ", std::process::id()));
        std::fs::write(&path, "fixture").unwrap();
        let (fixture, helper) = crate::native_dialog::test_helper(&path, 0, 0);
        let mut picker = FilePicker::new(false, &dir, "");
        picker.native = Some(helper);
        let (open, chosen) = run(&mut picker);
        assert!(!open);
        assert_eq!(chosen, Some(path.to_string_lossy().into_owned()));
        std::fs::remove_file(path).unwrap();
        std::fs::remove_dir_all(fixture).unwrap();
    }
    #[cfg(unix)]
    #[test]
    fn native_cancel_and_failure_never_return_a_selected_file() {
        for code in [1, 2] {
            let dir = std::env::temp_dir();
            let (fixture, helper) =
                crate::native_dialog::test_helper(&dir.join("ignored.jmp"), code, 0);
            let mut picker = FilePicker::new(false, &dir, "");
            picker.native = Some(helper);
            let (open, chosen) = run(&mut picker);
            assert!(chosen.is_none());
            assert_eq!(open, code == 2);
            assert_eq!(picker.error.is_empty(), code == 1);
            assert!(picker.native.is_some());
            std::fs::remove_dir_all(fixture).unwrap();
        }
    }
    #[cfg(unix)]
    #[test]
    fn helper_launch_error_with_exit_one_is_visible_instead_of_cancellation() {
        let (fixture, helper) = crate::native_dialog::test_helper(Path::new(""), 1, 0);
        std::fs::write(&helper.program,
            "#!/usr/bin/python3\nimport sys\nsys.stderr.write(\"kdialog: Unknown option 'qwindowicon'.\\n\")\nsys.exit(1)\n").unwrap();
        let mut picker = FilePicker::new(false, &fixture, "");
        picker.for_augmentation();
        picker.native = Some(helper);
        let (open, chosen) = run(&mut picker);
        assert!(open && chosen.is_none());
        assert!(picker.error.contains("Unknown option"));
        std::fs::remove_dir_all(fixture).unwrap();
    }
    #[cfg(unix)]
    #[test]
    fn native_save_confirms_the_final_path_after_adding_its_extension() {
        for confirm in [0, 1] {
            let (fixture, helper) = crate::native_dialog::test_helper(
                &std::env::temp_dir().join(format!("native-save-{}", std::process::id())),
                0,
                confirm,
            );
            let base = std::env::temp_dir().join(format!("native-save-{}", std::process::id()));
            let destination = base.with_extension("qf");
            std::fs::write(&destination, "original data").unwrap();
            let mut picker = FilePicker::new(true, &fixture, "table.qf");
            picker.native = Some(helper);
            let (open, chosen) = run(&mut picker);
            assert!(!open);
            assert_eq!(
                chosen,
                (confirm == 0).then(|| destination.to_string_lossy().into_owned())
            );
            assert_eq!(
                std::fs::read_to_string(&destination).unwrap(),
                "original data"
            );
            let calls = std::fs::read_to_string(fixture.join("calls.jsonl")).unwrap();
            assert_eq!(calls.lines().count(), 2);
            assert!(calls.contains("--getsavefilename") && calls.contains("--warningyesno"));
            std::fs::remove_file(destination).unwrap();
            std::fs::remove_dir_all(fixture).unwrap();
        }
    }
    #[test]
    fn changing_directory_revokes_the_old_overwrite_confirmation() {
        let dir = std::env::temp_dir();
        let mut picker = FilePicker::new(true, &dir, "result.qf");
        picker.overwrite = Some(dir.join("result.qf"));
        picker.navigate(dir.join("another-directory"));
        assert!(picker.overwrite.is_none());
        assert!(picker.path.is_empty());
    }
}
