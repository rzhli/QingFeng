//! Interaction regressions and optional screenshots from actual egui output.
use super::*;
use crate::recent_files::Sort;
use crate::window_list::Target;

// Source-list clicks: ordinary click replaces, Ctrl adds, Shift extends.
fn fit_click(probe: &mut Probe, app: &mut Workbench, label: &str) {
    let pos = probe.modal_text(label).center(); probe.click(app,Tab::Data,pos);
}
fn fit_columns(probe: &mut Probe, app: &mut Workbench, names: &[&str]) {
    for (i,name) in names.iter().enumerate() {
        for _ in 0..3 {probe.draw(app,Tab::Data,vec![]);}
        let heading = probe.modal_text("Select Columns");
        let pos = probe.output.shapes.iter().rev().find_map(|s| match &s.shape {
            egui::Shape::Text(t) if t.galley.text() == *name => {
                let r=t.galley.rect.translate(t.pos.to_vec2());
                (r.left()>=heading.left() && r.left()<heading.left()+185.0 && r.top()>heading.bottom()).then_some(r.center())
            }, _=>None,
        }).unwrap_or_else(||panic!("Missing source column {name}"));
        for pressed in [true,false] {
            probe.draw(app,Tab::Data,vec![egui::Event::PointerMoved(pos),egui::Event::PointerButton {
                pos,button:egui::PointerButton::Primary,pressed,
                modifiers:if i==0 {egui::Modifiers::NONE} else {egui::Modifiers {ctrl:true,command:true,..Default::default()}},
            }]);
        }
        probe.draw(app,Tab::Data,vec![]);
    }
}
#[test]
fn fit_model_spec_layout_cross_macros_remove_and_failure() {
    let (engine,requests,replies)=Engine::mock();let mut app=Workbench::new(engine,false);
    requests.try_recv().unwrap();app.ready=true;app.busy=false;
    let mut probe=Probe::new(&mut app);probe.size=[1138,860];grid_fixture(&mut app,3,20);app.tab=Tab::Data;
    app.launch_dialog("FitModel");assert!(app.launcher.is_none());
    assert_eq!(requests.try_recv().unwrap()["op"],"fit_model_source");
    replies.send(crate::engine::Event {op:"fit_model_source".into(),result:Ok(Reply {
        ok:true,message:String::new(),error:String::new(),snapshot:None,data:Some(native!({
            "table_generation":app.snapshot.table_generation,"columns":[
            {"name":"x","continuous":true},{"name":"z","continuous":true},{"name":"y","continuous":true}]
        }))})}).unwrap();app.receive(&probe.ctx);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    for label in ["Model Specification","Pick Role Variables","Construct Model Effects","Run","Macros","Degree"] {assert!(probe.modal_text(label).bottom()<860.0);}
    fit_columns(&mut probe,&mut app,&["y"]);fit_click(&mut probe,&mut app,"Y");
    fit_columns(&mut probe,&mut app,&["x","z"]);fit_click(&mut probe,&mut app,"Add");
    assert_eq!(app.fit_model.as_ref().unwrap().effects,vec![vec!["x"],vec!["z"]]);
    fit_click(&mut probe,&mut app,"Cross");
    assert_eq!(app.fit_model.as_ref().unwrap().effects[2],vec!["x","z"]);
    fit_columns(&mut probe,&mut app,&["x"]);
    fit_click(&mut probe,&mut app,"x");
    fit_click(&mut probe,&mut app,"Cross");
    assert_eq!(app.fit_model.as_ref().unwrap().effects[3],vec!["x","x"]);
    fit_click(&mut probe,&mut app,"x * x");fit_click(&mut probe,&mut app,"Remove");
    assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),3);
    fit_click(&mut probe,&mut app,"Macros");fit_click(&mut probe,&mut app,"Polynomial to Degree");
    assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),4);
    fit_click(&mut probe,&mut app,"Run");
    let req=requests.try_recv().unwrap();assert_eq!(req["op"],"fit_model_run");assert_eq!(req["save_setup"],false);
    replies.send(crate::engine::Event {op:"fit_model_run".into(),result:Err("Fit failed".into())}).unwrap();app.receive(&probe.ctx);
    assert!(!app.fit_model.as_ref().unwrap().pending);assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),4);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.modal_text("Fit failed");
    // Window close discards the draft without submitting another request.
    app.fit_model=None;assert!(requests.try_recv().is_err());
}

#[test]
fn fit_report_horizontal_panels_fdr_delete_and_edit() {
    let (mut app,requests)=app();let mut probe=Probe::new(&mut app);probe.size=[1600,1100];
    grid_fixture(&mut app,3,20);app.tab=Tab::Report;
    let outline=|id,depth,text:&str,meta|ReportNode {id,depth,kind:"outline".into(),text:text.into(),meta,..Default::default()};
    app.snapshot.report=Report {ok:true,title:"Fit Group".into(),platform:"FitModel".into(),nodes:vec![
        outline(0,0,"Fit Group",native!({"layout":"fit_group"})),
        outline(1,1,"Response y",native!({"layout":"fit_response","response":"y"})),
        outline(2,2,"Whole Model",native!({"layout":"whole_model"})),
        outline(3,3,"Effect Summary",Value::Null),
        ReportNode {id:4,depth:4,kind:"table".into(),columns:vec![],
            rows:vec![vec!["x".into(),"3".into(),"2.69897".into(),".001".into(),".002".into()],
                vec!["z".into(),"1".into(),"1".into(),".1".into(),".1".into()]],
            meta:native!({"presentation":"effect_summary"}),..Default::default()},
        outline(5,2,"x",native!({"layout":"fit_effect"})),
        outline(6,3,"Leverage Plot",Value::Null),
        outline(7,2,"z",native!({"layout":"fit_effect"})),
        outline(8,3,"Leverage Plot",Value::Null),
    ],..Default::default()};
    for _ in 0..5 {probe.draw(&mut app,Tab::Report,vec![]);}
    let wm_rect=probe.modal_text("Whole Model");
    let lev_group=probe.modal_text("Effect Leverage Plots (2)");
    assert!(lev_group.left()>wm_rect.right(),"Expected Effect Leverage Plots panel beside Whole Model");
    let lev_x=probe.output.shapes.iter().find_map(|s|match &s.shape {
        egui::Shape::Text(t) if t.galley.text()=="x" && t.pos.x>wm_rect.right() => Some(t.galley.rect.translate(t.pos.to_vec2())), _=>None,
    }).unwrap();
    let lev_z=probe.output.shapes.iter().find_map(|s|match &s.shape {
        egui::Shape::Text(t) if t.galley.text()=="z" && t.pos.x>wm_rect.right() => Some(t.galley.rect.translate(t.pos.to_vec2())), _=>None,
    }).unwrap();
    assert!(lev_z.left()>lev_x.right(),"Expected leverage plot cards arranged side-by-side in right grid");
    let fdr=probe.modal_text("FDR").center();probe.click(&mut app,Tab::Report,fdr);
    probe.modal_text("FDR LogWorth");probe.modal_text("2.699");
    let x=probe.output.shapes.iter().find_map(|s|match &s.shape {
        egui::Shape::Text(t) if t.galley.text()=="x" && t.pos.x<400.0 => Some(t.galley.rect.translate(t.pos.to_vec2()).center()), _=>None,
    }).unwrap();probe.click(&mut app,Tab::Report,x);
    let remove=probe.modal_text("Remove").center();probe.click(&mut app,Tab::Report,remove);
    let req=requests.try_recv().unwrap();assert_eq!(req["op"],"fit_model_delete");assert_eq!(req["effect_indices"],native!([1]));
    app.busy=false;app.pending.clear();for _ in 0..3 {probe.draw(&mut app,Tab::Report,vec![]);}
    let edit=probe.modal_text("Edit").center();probe.click(&mut app,Tab::Report,edit);
    for _ in 0..3 {probe.draw(&mut app,Tab::Report,vec![]);}
    probe.modal_text("Select Columns");
    let commit=probe.modal_text("Commit").center();probe.click(&mut app,Tab::Report,commit);
    let req=requests.try_recv().unwrap();assert_eq!(req["op"],"fit_model_edit_effects");assert_eq!(req["response"],"y");
}

#[test]
#[ignore = "requires the embedded Julia engine and the author 78-row reproduction"]
fn real_julia_fit_model_author78_report_and_relaunch() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);
    let mut probe=Probe::new(&mut app);probe.size=[1800,1200];probe.settle(&mut app);
    let path=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../examples/bioprocess-timing/04_Log_Lactate_JMP全78行.qf");
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    assert_eq!(app.snapshot.columns.len(),100);assert_eq!(app.snapshot.page.total,78);assert_eq!(app.snapshot.rows_panel.excluded,0);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    app.tab=Tab::Data;app.launch_dialog("FitModel");probe.settle(&mut app);
    assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),14);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}probe.modal_text("验证");probe.modal_text("100列");
    probe.capture("author78-fit-model-zh.png");
    let run=probe.modal_text("运行").center();probe.click(&mut app,Tab::Data,run);probe.settle(&mut app);
    assert!(app.snapshot.plot_error.is_empty(),"{}",app.snapshot.plot_error);
    assert_eq!(app.snapshot.plot_paths.len(),16);
    for n in ["0.909459","0.503173","138.469","167.259"] {assert!(app.snapshot.report_text.contains(n),"{}",app.snapshot.report_text);}
    app.tab=Tab::Report;for _ in 0..5 {probe.draw(&mut app,Tab::Report,vec![]);}
    probe.modal_text("整体模型");probe.modal_text("效应汇总");
    probe.modal_text("14.637");
    probe.capture("author78-report-zh.png");
    let fdr=probe.modal_text("FDR").center();probe.click(&mut app,Tab::Report,fdr);probe.modal_text("FDR LogWorth");
    probe.capture("author78-report-fdr-zh.png");
    let edit=probe.modal_text("编辑").center();probe.click(&mut app,Tab::Report,edit);
    for _ in 0..3 {probe.draw(&mut app,Tab::Report,vec![]);}
    probe.modal_text("编辑模型");probe.modal_text("选择列");
    drop(app);worker.join().unwrap();
}

#[test]
#[ignore = "requires the embedded Julia engine and the local project environment"]
fn real_julia_fit_model_lactate_interactions_and_saved_model() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);
    let mut probe=Probe::new(&mut app);probe.settle(&mut app);
    let path=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../examples/bioprocess-timing/02_训练与验证划分.qf");
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total,78);assert_eq!(app.snapshot.columns.len(),20);assert_eq!(app.snapshot.rows_panel.excluded,4);
    let raw=app.snapshot.page.rows.clone();let states=app.snapshot.page.states.clone();
    app.tab=Tab::Data;app.show_view(Tab::Data);
    app.selected_column.clear();app.selected_columns.clear();app.open_formula_editor();probe.settle(&mut app);
    let editor=app.formula_editor.as_mut().unwrap();editor.name="Log Lactate".into();editor.formula="Log(:Lactate)".into();
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    fit_click(&mut probe,&mut app,"OK");probe.settle(&mut app);
    app.tab=Tab::Data;app.show_view(Tab::Data);app.launch_dialog("FitModel");probe.settle(&mut app);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    // Filter allows reaching the appended response in a long column list.
    let search_pos=probe.modal_text("Enter column name").center();probe.replace_text(&mut app,Tab::Data,search_pos,"Log Lactate");
    fit_columns(&mut probe,&mut app,&["Log Lactate"]);fit_click(&mut probe,&mut app,"Y");
    // Search field geometry is fixed under Select Columns.
    probe.replace_text(&mut app,Tab::Data,search_pos,"");
    probe.draw(&mut app,Tab::Data,vec![egui::Event::Key {key:egui::Key::Backspace,physical_key:None,
        pressed:true,repeat:false,modifiers:egui::Modifiers::NONE}]);
    probe.draw(&mut app,Tab::Data,vec![]);
    fit_columns(&mut probe,&mut app,&["T1","T2","T3","DO1","DO2","SCD","Feed"]);fit_click(&mut probe,&mut app,"Add");
    for pair in [["T1","DO1"],["T2","DO1"],["T3","DO1"],["DO2","SCD"],["T1","Feed"]] {
        fit_columns(&mut probe,&mut app,&pair);fit_click(&mut probe,&mut app,"Cross");
    }
    fit_columns(&mut probe,&mut app,&["DO1","Feed"]);fit_click(&mut probe,&mut app,"Macros");fit_click(&mut probe,&mut app,"Polynomial to Degree");
    assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),14,"{:?}",app.fit_model.as_ref().unwrap().effects);
    probe.capture("fit-model-effects-en.png");
    // Save specification from Model Specification menu, without running it.
    let pos=probe.modal_text("Model Specification").left_center()-egui::vec2(20.0,0.0);probe.click(&mut app,Tab::Data,pos);
    fit_click(&mut probe,&mut app,"Save to Data Table");probe.settle(&mut app);
    assert!(app.fit_model.is_some());assert!(app.dirty);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    fit_click(&mut probe,&mut app,"Run");probe.settle(&mut app);
    assert!(app.fit_model.is_none());assert!(app.snapshot.report.ok);
    assert!(app.snapshot.report_text.contains("74"));assert!(app.snapshot.report_text.contains("0.910377"),"{}",app.snapshot.report_text);
    assert_eq!(app.snapshot.rows_panel.excluded,4);assert_eq!(app.snapshot.page.states,states);
    for (a,b) in app.snapshot.page.rows.iter().zip(&raw) {assert_eq!(&a[..20],b);}
    let saved=probe.config_dir.join("lactate.qf");app.submit(native!({"op":"save","path":saved}));probe.settle(&mut app);
    app.submit(native!({"op":"open","path":saved}));probe.settle(&mut app);
    app.tab=Tab::Data;app.show_view(Tab::Data);app.launch_dialog("FitModel");probe.settle(&mut app);
    assert_eq!(app.fit_model.as_ref().unwrap().effects.len(),14);assert_eq!(app.fit_model.as_ref().unwrap().y,vec!["Log Lactate"]);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.modal_text("选择角色变量");probe.modal_text("构造模型效应");probe.capture("fit-model-restored-zh.png");
    if let Some(dir)=std::env::var_os("QF_UI_EVIDENCE") {
        let output=PathBuf::from(dir).parent().unwrap().join("lactate.qf");std::fs::copy(&saved,output).unwrap();
    }
    app.fit_model=None;drop(app);worker.join().unwrap();
}

#[test]
fn sidebar_hidden_badge_unhides_only_its_column() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 3, 3);
    app.snapshot.column_options = native!({"attributes":{"Column 2":{"hidden":true,"tags":["Supplier"]},
        "Column 3":{"tags":["Supplier"]}},"properties":{"Column 2":["notes"]}});
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    let tags = probe.text("Tags");
    probe.click(&mut app, Tab::Data, tags.center());
    let supplier = probe.modal_text("Supplier (2)");
    probe.click(&mut app, Tab::Data, supplier.center());
    assert_eq!(app.selected_columns, HashSet::from(["Column 2".into(), "Column 3".into()]));
    let column = probe.text("Column 2");
    probe.click(&mut app, Tab::Data, column.right_center() + egui::vec2(10.0, 0.0));
    let request = requests.try_recv().unwrap();
    assert_eq!(request["columns"], native!(["Column 2"]));
    assert_eq!(request["flag"], "hidden");
    assert_eq!(request["enabled"], false);
}

#[test]
fn sidebar_property_badge_opens_requested_property_and_switches_editors() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 2, 3);
    app.snapshot.column_options = native!({"properties":{"Column 2":["spec_limits","notes","forced_values"]}});
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    let column = probe.texts("Column 2").into_iter().min_by(|left, right| left.left().total_cmp(&right.left())).unwrap();
    probe.click(&mut app, Tab::Data, column.right_center() + egui::vec2(10.0, 0.0));
    let limits = probe.modal_text("Spec Limits");
    let notes = probe.modal_text("Notes");
    assert!(limits.bottom() <= notes.top() && notes.bottom() <= probe.modal_text("Forced Values").top());
    probe.capture("column-property-menu.png");
    let forced = probe.modal_text("Forced Values");
    probe.click(&mut app, Tab::Data, forced.center());
    let request = requests.try_recv().unwrap();
    assert_eq!(request["columns"], native!(["Column 2"]));
    app.column_dialog.as_mut().unwrap().receive(&native!({"action":"read","table_generation":app.snapshot.table_generation,
        "columns":[{"name":"Column 2","data_type":"Numeric","modeling":"Continuous","lsl":70.0,
            "notes":"weight","attributes":{"format":"Best 10","forced_values":[60.0,80.0]}}]}));
    app.busy = false;
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.modal_text("60\n80");
    let spec = probe.modal_text("Spec Limits");
    probe.click(&mut app, Tab::Data, spec.center());
    probe.modal_text("Lower Spec Limit");
    probe.modal_text("70");
    probe.modal_text("Show as Graph Reference Lines");
    probe.modal_text("Process Importance");
    probe.capture("column-spec-limits.png");
    let notes = probe.modal_text("Notes");
    probe.click(&mut app, Tab::Data, notes.center());
    probe.modal_text("weight");
}

#[test]
fn column_info_applies_only_changed_attributes_to_all_selected_columns() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 2, 3);
    app.modal_view = Tab::Data;
    let mut dialog = crate::column_menu::Dialog::new("info", &app.snapshot, vec!["A".into(), "B".into()]);
    dialog.receive(&native!({"action":"read","table_generation":app.snapshot.table_generation,"columns":[
        {"name":"A","data_type":"Numeric","modeling":"Continuous","units":"kg","notes":"first","rows":3,"missing":0,"attributes":{}},
        {"name":"B","data_type":"Numeric","modeling":"Ordinal","units":"m","notes":"second","rows":3,"missing":0,"attributes":{}}
    ]}));
    app.column_dialog = Some(dialog);
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.modal_text("kg").center();
    probe.replace_text(&mut app, Tab::Data, pos, "cm");
    let pos = probe.modal_text("Apply").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["columns"], native!(["A", "B"]));
    assert_eq!(request["changes"], native!({"units":"cm"}));
    assert!(request["name"].is_null());
    assert!(app.column_dialog.is_some());
    app.column_dialog.as_mut().unwrap().receive(&native!({"action":"attributes","table_generation":app.snapshot.table_generation,"changed":true,"columns":[
        {"name":"A","data_type":"Numeric","modeling":"Continuous","units":"cm","notes":"first","rows":3,"missing":0,"attributes":{}},
        {"name":"B","data_type":"Numeric","modeling":"Ordinal","units":"cm","notes":"second","rows":3,"missing":0,"attributes":{}}
    ]}));
    app.busy = false;
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    assert!(app.column_dialog.is_some());
    let pos = probe.modal_text("Cancel").center();
    probe.click(&mut app, Tab::Data, pos);
    assert!(app.column_dialog.is_none());
    assert!(requests.try_recv().is_err());
}

#[test]
#[ignore = "requires the embedded Julia engine and the local project environment"]
fn real_julia_column_info_apply_rename_failure_and_persistence() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../examples/bioprocess-timing/02_训练与验证划分.qf");
    app.submit(native!({"op":"open","path":path}));
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 78);
    assert_eq!(app.snapshot.columns.len(), 20);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.data_filter["terms"][0]["column"], "Block");
    let rows = app.snapshot.page.rows.clone();
    let states = app.snapshot.page.states.clone();
    app.show_stats = false; app.show_graphs = false;
    app.selected_column = "Block".into();
    app.selected_columns = HashSet::from(["Block".into()]);
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.corner_controls(&app).columns.center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("Column Info...").center(); probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    let mut prefs = app.prefs.clone(); prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.modal_text("字符型"); probe.modal_text("名义型");
    probe.capture("column-info-block-zh.png");

    let pos = probe.modal_text("字符型").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("数值型").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("应用").center(); probe.click(&mut app, Tab::Data, pos);
    let started = std::time::Instant::now();
    while app.loading() || app.busy || !app.pending.is_empty() {
        app.receive(&probe.ctx);
        assert!(started.elapsed() < Duration::from_secs(120));
        std::thread::sleep(Duration::from_millis(10));
    }
    assert!(!app.error.is_empty());
    assert!(app.column_dialog.is_some());
    assert!(!app.column_dialog.as_ref().unwrap().pending);
    assert!(!app.column_dialog.as_ref().unwrap().error.is_empty());
    assert_eq!(app.snapshot.page.rows, rows);
    assert_eq!(app.snapshot.columns[0].data_type, "Character");
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.capture("column-info-conversion-error-zh.png");
    let pos = probe.modal_text("数值型").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("字符型").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("Block").center(); probe.replace_text(&mut app, Tab::Data, pos, "区组");
    let pos = probe.modal_text("列属性").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("注释").center(); probe.click(&mut app, Tab::Data, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.modal_text("注释").left_bottom() + egui::vec2(40.0, 20.0);
    probe.replace_text(&mut app, Tab::Data, pos, "训练与验证区组");
    probe.modal_text("训练与验证区组");
    let pos = probe.modal_text("应用").center(); probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    assert!(app.column_dialog.is_some());
    assert_eq!(app.snapshot.columns[0].name, "区组");
    assert_eq!(app.selected_column, "区组");
    assert_eq!(app.snapshot.data_filter["terms"][0]["column"], "区组");
    assert_eq!(app.snapshot.page.rows, rows);
    assert_eq!(app.snapshot.page.states, states);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.modal_text("训练与验证区组");
    probe.capture("column-info-applied-zh.png");
    let saved = probe.config_dir.join("column-info.qf");
    app.submit(native!({"op":"save","path":saved})); probe.settle(&mut app);
    let script = app.snapshot.script.clone();
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.modal_text("应用").center(); probe.click(&mut app, Tab::Data, pos); probe.settle(&mut app);
    assert!(!app.dirty);
    assert_eq!(app.snapshot.script, script);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.modal_text("区组").center(); probe.replace_text(&mut app, Tab::Data, pos, "不提交");
    let pos = probe.modal_text("取消").center(); probe.click(&mut app, Tab::Data, pos);
    assert!(app.column_dialog.is_none());
    assert_eq!(app.snapshot.columns[0].name, "区组");
    app.submit(native!({"op":"open","path":saved})); probe.settle(&mut app);
    assert_eq!(app.snapshot.columns[0].name, "区组");
    assert_eq!(app.snapshot.columns[0].modeling, "Nominal");
    assert_eq!(app.snapshot.data_filter["terms"][0]["column"], "区组");
    assert_eq!(app.snapshot.page.rows, rows);
    assert_eq!(app.snapshot.page.states, states);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.grid_text("区组").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.corner_controls(&app).columns.center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("列信息...").center(); probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    assert!(app.column_dialog.is_some());
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.modal_text("训练与验证区组");
    let pos = probe.modal_text("确定").center(); probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    assert!(app.column_dialog.is_none());
    assert!(!app.dirty);
    drop(app); worker.join().unwrap();
}

#[test]
fn formula_editor_keeps_actions_visible_in_small_window() {
    let (mut app,requests)=app();let mut probe=Probe::new(&mut app);probe.size=[1138,860];
    grid_fixture(&mut app,1,3);app.modal_view=Tab::Data;
    let mut editor=crate::formula_editor::FormulaEditor::new(&app.snapshot,None);
    editor.receive_source(&native!({"table_generation":app.snapshot.table_generation,"column":"","name":"Result","formula":":x * 2",
        "data_type":"Numeric","modeling_type":"Continuous","columns":[{"name":"x","reference":":x","type":"Numeric"}],
        "catalog":[{"name":"Log","group":"Mathematical","template":"Log(«x»)","help":"Log(x)"}]}));
    app.formula_editor=Some(editor);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    for label in ["Preview","Apply","OK","Cancel"] {let rect=probe.modal_text(label);assert!(rect.bottom()<860.0,"{label}: {rect:?}");}
    probe.capture("formula-small-window.png");
    let pos=probe.modal_text("Preview").center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(requests.try_recv().unwrap()["op"],"formula_preview");
}

#[test]
fn column_group_titles_span_visible_members_above_the_grid() {
    let (mut app, _requests) = app();
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 6, 3);
    app.snapshot.column_options = native!({"attributes": {
        "Column 2": {"group": "Factors"},
        "Column 3": {"group": "Factors"},
        "Column 4": {"group": "Factors"},
        "Column 5": {"group": "Responses"},
        "Column 6": {"group": "Responses"}
    }});
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    for (name, first, last) in [("Factors", "Column 2", "Column 4"), ("Responses", "Column 5", "Column 6")] {
        let heading = probe.grid_text(name);
        let left = probe.grid_text(first);
        let right = probe.grid_text(last);
        assert!(heading.bottom() <= left.top());
        assert!((heading.center().x - (left.center().x + right.center().x) * 0.5).abs() < 2.0);
        assert!(probe.output.shapes.iter().any(|shape| matches!(&shape.shape,
            egui::Shape::Text(text) if text.galley.text() == name && shape.clip_rect.contains_rect(heading))));
    }
    let before = probe.grid_text("Column 1");
    app.snapshot.table_options["header_groups"] = native!(false);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    assert!(probe.texts("Factors").is_empty() && probe.texts("Responses").is_empty());
    assert!(probe.grid_text("Column 1").top() < before.top());
}

#[test]
fn hidden_and_frozen_columns_keep_original_cell_indices() {
    let (mut app, requests)=app();
    let mut probe=Probe::new(&mut app);probe.size=[950,740];
    grid_fixture(&mut app,14,3);
    app.show_stats=false;app.show_graphs=false;
    let first=app.snapshot.columns[0].name.clone();
    let hidden=app.snapshot.columns[1].name.clone();
    app.snapshot.column_options=native!({"attributes":{},"groups":{}});
    app.snapshot.column_options["attributes"][first.as_str()]=native!({"frozen":true});
    app.snapshot.column_options["attributes"][hidden.as_str()]=native!({"hidden":true});
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    let before=probe.grid_text(&first);
    let other=app.snapshot.columns[2].name.clone();
    let pos=probe.grid_text(&other).center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(app.selected_column,other);assert!(app.selected_columns.contains(&other));
    let pointer=egui::pos2(600.0,400.0);
    probe.draw(&mut app,Tab::Data,vec![egui::Event::PointerMoved(pointer),egui::Event::MouseWheel {
        unit:egui::MouseWheelUnit::Point,delta:egui::vec2(-480.0,0.0),modifiers:egui::Modifiers::NONE}]);
    for _ in 0..20 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert!((probe.grid_text(&first).center().x-before.center().x).abs()<1.0);
    probe.capture("frozen-columns.png");
    assert!(requests.try_recv().is_err());
}

#[test]
#[ignore = "requires the embedded Julia engine and the local project environment"]
fn real_julia_red_triangle_menus_formula_and_persistence() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);
    let mut probe=Probe::new(&mut app);probe.settle(&mut app);
    app.submit(native!({"op":"new","title":"Triangle menus","column":"x"}));probe.settle(&mut app);
    app.submit(native!({"op":"add_rows","count":3}));probe.settle(&mut app);
    for row in 1..=3 {app.submit(native!({"op":"set_cell","row":row,"column":"x","value":row.to_string()}));probe.settle(&mut app);}
    app.show_stats=false;app.show_graphs=false;app.selected_column.clear();app.selected_columns.clear();
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.corner_controls(&app).columns.center();probe.click(&mut app,Tab::Data,pos);
    probe.text("Column Selection");probe.text("Utilities");probe.capture("columns-menu.png");
    let pos=probe.text("Formula...").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    let editor=app.formula_editor.as_mut().unwrap();editor.name="Result".into();editor.formula=":x * 2 + Row()".into();
    assert!(!editor.pending && editor.error.is_empty(),"{}",editor.error);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("formula-before-preview.png");
    let pos=probe.modal_text("Preview").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert_eq!(app.formula_editor.as_ref().unwrap().preview["preview"][0]["value"],3.0);
    assert_eq!(app.snapshot.columns.len(),1);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("formula-preview.png");
    let pos=probe.modal_text("OK").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert!(app.formula_editor.is_none());assert_eq!(app.snapshot.columns.len(),2);
    assert_eq!(app.snapshot.page.rows[2][1],"9.0");
    let generation=app.snapshot.table_generation;
    app.submit(native!({"op":"column_menu","action":"reorder","columns":[],"order":"reverse","table_generation":generation}));probe.settle(&mut app);
    assert_eq!(app.snapshot.columns[0].name,"Result");assert_eq!(app.selected_cell.unwrap().1,0);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.corner_controls(&app).rows.center();probe.click(&mut app,Tab::Data,pos);
    probe.text("Row Selection");probe.capture("rows-menu.png");
    probe.draw(&mut app,Tab::Data,vec![egui::Event::Key {key:egui::Key::Escape,physical_key:None,
        pressed:true,repeat:false,modifiers:egui::Modifiers::NONE}]);
    assert_eq!(app.snapshot.page.total,3);
    app.submit(native!({"op":"row_menu","action":"select_all","table_generation":generation}));probe.settle(&mut app);
    app.submit(native!({"op":"row_menu","action":"color","value":2,"table_generation":generation}));probe.settle(&mut app);
    assert_eq!(app.snapshot.page.colors,vec![2,2,2]);
    app.submit(native!({"op":"table_options","action":"set","key":"compress","value":true,"table_generation":generation}));probe.settle(&mut app);
    let path=probe.config_dir.join("triangles.qf");
    app.submit(native!({"op":"save","path":path}));probe.settle(&mut app);
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);assert!(!app.dirty);
    assert_eq!(app.snapshot.columns[0].name,"Result");assert_eq!(app.snapshot.page.colors,vec![2,2,2]);
    app.submit(native!({"op":"set_cell","row":1,"column":"x","value":"10"}));probe.settle(&mut app);
    assert_eq!(app.snapshot.page.rows[0][0],"21.0");
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    app.selected_column="Result".into();app.open_formula_editor();probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("formula-editor-zh.png");
    let pos=probe.modal_text("取消").center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let y=probe.text("Triangle menus").center().y;
    probe.click(&mut app,Tab::Data,egui::pos2(12.0,y));
    probe.text("禁止公式计算");probe.text("重新运行公式");
    probe.capture("table-menu-zh.png");
    let pos=probe.text("锁定数据表").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert_eq!(app.snapshot.table_options["locked"],true);
    assert!(app.snapshot.columns.iter().all(|c|!c.editable));
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("table-locked-result-zh.png");
    drop(app);worker.join().unwrap();
}

struct Probe {
    ctx: egui::Context,
    frame: u32,
    output: egui::FullOutput,
    pending_textures: egui::TexturesDelta,
    textures: HashMap<egui::TextureId, egui::ColorImage>,
    native_scale: f32,
    config_dir: PathBuf,
    size: [u32; 2],
}
impl Probe {
    /// Render the same central surface as the independent Data Filter viewport.
    fn draw_data_filter(&mut self, app: &mut Workbench, events: Vec<egui::Event>) {
        self.draw_child(app, "data_filter_window", Workbench::data_filter_surface, events);
    }

    fn draw_child(&mut self, app: &mut Workbench, viewport: &str, surface: fn(&mut Workbench, &egui::Context), events: Vec<egui::Event>) {
        let scale = app.prefs.ui_scale * self.native_scale;
        let [width, height] = self.size;
        let mut input = table_preview_input(width, height, self.frame);
        input.viewport_id = egui::ViewportId::from_hash_of(viewport);
        input.screen_rect = Some(egui::Rect::from_min_size(egui::Pos2::ZERO,
            egui::vec2(width as f32, height as f32) / scale));
        input.focused = false;
        input.events = events;
        input.viewports.entry(input.viewport_id).or_default().native_pixels_per_point = Some(self.native_scale);
        self.frame += 1;
        self.output = self.ctx.run(input, |ctx| surface(app, ctx));
        self.pending_textures.append(self.output.textures_delta.clone());
    }

    fn draw_control_builder(&mut self, app: &mut Workbench, events: Vec<egui::Event>) {
        self.draw_child(app, "control_chart_builder", Workbench::control_builder_surface, events);
    }

    fn control_gesture(&mut self, app: &mut Workbench, source: &str, target: &str) {
        let start = self.text(source).center();
        let end = self.text(target).center();
        for (pos, pressed) in [(start, Some(true)), (start.lerp(end, 0.5), None), (end, None), (end, Some(false))] {
            let mut events = vec![egui::Event::PointerMoved(pos)];
            if let Some(pressed) = pressed {
                events.push(egui::Event::PointerButton { pos, button: egui::PointerButton::Primary,
                    pressed, modifiers: egui::Modifiers::NONE });
            }
            self.draw_control_builder(app, events);
        }
        self.draw_control_builder(app, vec![]);
    }

    fn click_data_filter(&mut self, app: &mut Workbench, label: &str) {
        let pos = self.text(label).center();
        self.click_data_filter_at(app, pos);
    }

    fn redraw_data_filter(&mut self, app: &mut Workbench) {
        for _ in 0..3 { self.draw_data_filter(app, vec![]); self.settle(app); }
    }

    fn click_data_filter_at(&mut self, app: &mut Workbench, pos: egui::Pos2) {
        for pressed in [true, false] {
            self.draw_data_filter(app, vec![egui::Event::PointerMoved(pos),
                egui::Event::PointerButton { pos, button: egui::PointerButton::Primary,
                    pressed, modifiers: egui::Modifiers::NONE }]);
        }
        self.settle(app);
        for _ in 0..3 { self.draw_data_filter(app, vec![]); self.settle(app); }
    }

    fn new(app: &mut Workbench) -> Self {
        let config_dir = std::env::temp_dir().join(format!(
            "qingfeng-ui-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&config_dir).unwrap();
        app.prefs_path = Ok(config_dir.join("desktop.json"));
        let ctx = egui::Context::default();
        configure(&ctx);
        app.apply_preferences(&ctx, Prefs::default());
        Self {
            ctx,
            frame: 0,
            output: Default::default(),
            pending_textures: Default::default(),
            textures: HashMap::new(),
            native_scale: 1.0,
            config_dir,
            size: [1800, 1200],
        }
    }
    fn draw(&mut self, app: &mut Workbench, view: Tab, events: Vec<egui::Event>) {
        let scale = app.prefs.ui_scale * self.native_scale;
        let [width, height] = self.size;
        let rect = egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(width as f32, height as f32) / scale);
        let mut input = table_preview_input(width, height, self.frame);
        if view == Tab::Home {
            input.viewport_id = egui::ViewportId::ROOT;
        }
        input.screen_rect = Some(rect);
        input.focused = false;
        input.modifiers = events.iter().rev().find_map(|event| match event {
            egui::Event::PointerButton { modifiers, .. } | egui::Event::Key { modifiers, .. } => Some(*modifiers),
            _ => None,
        }).unwrap_or_default();

        input.events = events;
        input
            .viewports
            .entry(input.viewport_id)
            .or_default()
            .native_pixels_per_point = Some(self.native_scale);
        self.frame += 1;
        self.output = self.ctx.run(input, |ctx| app.surface(ctx, view));
        self.pending_textures
            .append(self.output.textures_delta.clone());
    }
    fn click(&mut self, app: &mut Workbench, view: Tab, pos: egui::Pos2) {
        for pressed in [true, false] {
            self.draw(
                app,
                view,
                vec![
                    egui::Event::PointerMoved(pos),
                    egui::Event::PointerButton {
                        pos,
                        button: egui::PointerButton::Primary,
                        pressed,
                        modifiers: egui::Modifiers::NONE,
                    },
                ],
            );
        }
        self.draw(app, view, vec![]);
    }
    fn right_click(&mut self, app: &mut Workbench, view: Tab, pos: egui::Pos2) {
        for pressed in [true, false] {
            self.draw(
                app,
                view,
                vec![
                    egui::Event::PointerMoved(pos),
                    egui::Event::PointerButton {
                        pos,
                        button: egui::PointerButton::Secondary,
                        pressed,
                        modifiers: egui::Modifiers::NONE,
                    },
                ],
            );
        }
        self.draw(app, view, vec![]);
    }
    fn replace_text(&mut self, app: &mut Workbench, view: Tab, pos: egui::Pos2, text: &str) {
        self.click(app, view, pos);
        self.draw(app, view, vec![egui::Event::Key {
            key: egui::Key::A, physical_key: None, pressed: true, repeat: false,
            modifiers: egui::Modifiers { ctrl: true, command: true, ..Default::default() },
        }]);
        self.draw(app, view, vec![egui::Event::Key {
            key: egui::Key::A, physical_key: None, pressed: false, repeat: false,
            modifiers: egui::Modifiers { ctrl: true, command: true, ..Default::default() },
        }, egui::Event::Text(text.into())]);
    }
    fn double_click(&mut self, app: &mut Workbench, view: Tab, pos: egui::Pos2) {
        for pressed in [true, false, true, false] {
            self.draw(app, view, vec![egui::Event::PointerMoved(pos), egui::Event::PointerButton {
                pos, button:egui::PointerButton::Primary, pressed, modifiers:egui::Modifiers::NONE,
            }]);
        }
        for _ in 0..2 { self.draw(app, view, vec![]); }
    }
    fn text(&self, label: &str) -> egui::Rect {
        self.output
            .shapes
            .iter()
            .find_map(|s| match &s.shape {
                egui::Shape::Text(text) if text.galley.text().trim() == label => {
                    Some(text.galley.rect.translate(text.pos.to_vec2()))
                }
                _ => None,
            })
            .unwrap_or_else(|| panic!("Missing visible text: {label}"))
    }
    fn texts(&self, label: &str) -> Vec<egui::Rect> {
        self.output.shapes.iter().filter_map(|s| match &s.shape {
            egui::Shape::Text(text) if text.galley.text().trim() == label => {
                Some(text.galley.rect.translate(text.pos.to_vec2()))
            }
            _ => None,
        }).collect()
    }
    #[track_caller]
    fn modal_text(&self, label: &str) -> egui::Rect {
        let found = self.output.shapes.iter().rev().find_map(|s| match &s.shape {
            egui::Shape::Text(text) if text.galley.text().trim() == label =>
                Some(text.galley.rect.translate(text.pos.to_vec2())),
            _ => None,
        });
        match found {
            Some(rect) => rect,
            None => panic!("Missing modal text: {label}"),
        }
    }
    fn grid_text(&self, label: &str) -> egui::Rect {
        let edge =
            egui::containers::panel::PanelState::load(&self.ctx, egui::Id::new("table_panels_v2"))
                .unwrap()
                .rect
                .right();
        self.output
            .shapes
            .iter()
            .find_map(|s| match &s.shape {
                egui::Shape::Text(text) if text.galley.text().trim() == label => {
                    let rect = text.galley.rect.translate(text.pos.to_vec2());
                    (rect.left() >= edge).then_some(rect)
                }
                _ => None,
            })
            .unwrap_or_else(|| panic!("Missing grid text: {label}"))
    }
    fn corner_controls(&self, app: &Workbench) -> crate::table_corner::Regions {
        let style=self.ctx.style();
        let title_height=self.ctx.fonts_mut(|fonts|fonts.row_height(&egui::TextStyle::Body.resolve(&style))).max(16.0)+14.0;
        let graph_height=(self.ctx.fonts_mut(|fonts|fonts.row_height(&egui::TextStyle::Small.resolve(&style))).max(14.0)+2.0)*6.0;
        let height=title_height+if app.show_graphs {graph_height} else {0.0};
        let width=if app.show_stats {TABLE_ROW_GUTTER.max(90.0)} else {TABLE_ROW_GUTTER};
        let origin=self.text("Σ").center()-egui::vec2(23.5,height-7.5);
        crate::table_corner::regions(egui::Rect::from_min_size(origin,egui::vec2(width,height)),title_height)
    }
    fn capture(&mut self, name: &str) {
        if let Some(path) = std::env::var_os("QF_UI_EVIDENCE") {
            let path = PathBuf::from(path);
            std::fs::create_dir_all(&path).unwrap();
            let mut output = self.output.clone();
            output.textures_delta = std::mem::take(&mut self.pending_textures);
            crate::offscreen::render(
                &self.ctx,
                output,
                &mut self.textures,
                &path.join(name),
                self.size[0],
                self.size[1],
            )
            .unwrap();
        }
    }
}

fn app() -> (Workbench, std::sync::mpsc::Receiver<Value>) {
    let (engine, requests, _events) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    assert_eq!(requests.try_recv().unwrap()["op"], "init");
    app.ready = true;
    app.busy = false;
    (app, requests)
}

fn open_evaluation(probe: &mut Probe, app: &mut Workbench) {
    for _ in 0..3 { probe.draw(app, Tab::Data, vec![]); }
    let pos=probe.text("DOE").center(); probe.click(app, Tab::Data, pos);
    let pos=probe.text("Design Diagnostics").center(); probe.click(app, Tab::Data, pos);
    let pos=probe.text("Evaluate Design").center(); probe.click(app, Tab::Data, pos);
    assert!(app.evaluate_design.is_some());
}

#[test]
fn header_boundary_autofit_uses_offscreen_values_and_keeps_manual_resize() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app); grid_fixture(&mut app, 3, 80);
    app.snapshot.columns[0].name = "Sample".into(); app.snapshot.columns[0].data_type = "Character".into();
    app.snapshot.page.rows[79][0] = "A long sample identifier below the visible portion of the table".into();
    app.snapshot.columns[2].name = "培养阶段与反应器编号".into();
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    let original = app.column_widths["Sample"];
    let other = app.column_widths["Column 2"];
    let pos = probe.grid_text("Sample").center() + egui::vec2(original / 2.0, 0.0);
    probe.double_click(&mut app, Tab::Data, pos);
    let fitted = app.column_widths["Sample"];
    assert!(fitted > original + 150.0, "offscreen text was not measured: {original} -> {fitted}");
    assert_eq!(app.column_widths["Column 2"], other);
    assert!(app.rename.is_none() && app.selected_columns.is_empty() && requests.try_recv().is_err());
    let pos = probe.grid_text("Sample").center() + egui::vec2(fitted / 2.0, 0.0);
    for (pos, pressed) in [(pos,Some(true)),(pos+egui::vec2(110.0,0.0),None),(pos+egui::vec2(110.0,0.0),Some(false))] {
        let mut events=vec![egui::Event::PointerMoved(pos)];
        if let Some(pressed)=pressed {events.push(egui::Event::PointerButton {pos,button:egui::PointerButton::Primary,pressed,modifiers:egui::Modifiers::NONE});}
        probe.draw(&mut app,Tab::Data,events);
    }
    for _ in 0..4 { probe.draw(&mut app, Tab::Data, vec![]); }
    assert!(app.column_widths["Sample"] > fitted + 80.0, "manual resize no longer works");
    let pos = probe.grid_text("Sample").center() + egui::vec2(app.column_widths["Sample"] / 2.0, 0.0);
    probe.double_click(&mut app, Tab::Data, pos);
    assert!((app.column_widths["Sample"] - fitted).abs() < 1.0, "auto fit must shrink as well as grow");
    let pos=probe.grid_text("培养阶段与反应器编号").center()+egui::vec2(app.column_widths["培养阶段与反应器编号"]/2.0,0.0);
    probe.double_click(&mut app,Tab::Data,pos);
    assert!(app.column_widths["培养阶段与反应器编号"] >= probe.grid_text("培养阶段与反应器编号").width()+15.0);
    assert!(requests.try_recv().is_err() && !app.dirty);
}

#[test]
fn paged_column_autofit_reads_later_pages_without_changing_table_or_selection() {
    let (engine, requests, replies)=Engine::mock();
    let mut app=Workbench::new(engine,false);requests.try_recv().unwrap();app.ready=true;app.busy=false;
    let mut probe=Probe::new(&mut app);grid_fixture(&mut app,2,100);app.snapshot.page.total=2050;
    app.snapshot.columns[0].data_type="Character".into();app.snapshot.table_generation=8;
    app.snapshot.report.ok=true;app.saved_path=Some("/tmp/keep.qf".into());
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    let before=app.column_widths["Column 1"];
    let pos=probe.grid_text("Column 1").center()+egui::vec2(before/2.0,0.0);
    probe.double_click(&mut app,Tab::Data,pos);
    for offset in [0,1000,2000] {
        let request=requests.try_recv().unwrap();assert_eq!(request["op"],"column_width_values");
        assert_eq!(request["offset"].as_u64(),Some(offset));
        let next=(offset+1000).min(2050);
        let mut values=vec!["short"; (next-offset) as usize];
        if next==2050 {*values.last_mut().unwrap()="A long identifier stored in the final row on a later page";}
        replies.send(crate::engine::Event {op:"column_width_values".into(),result:Ok(Reply {
            ok:true,message:String::new(),error:String::new(),snapshot:None,
            data:Some(native!({"column":"Column 1","table_generation":8,"offset":offset,"next_offset":next,"total":2050,"values":values})),
        })}).unwrap();app.receive(&probe.ctx);
        for _ in 0..2 {probe.draw(&mut app,Tab::Data,vec![]);}
        if next<2050 {assert_eq!(app.column_widths["Column 1"],before);}
    }
    assert!(app.column_widths["Column 1"]>before+100.0);
    assert!(requests.try_recv().is_err() && !app.busy && app.column_autofit.is_none());
    assert_eq!(app.snapshot.page.offset,0);assert_eq!(app.snapshot.page.rows.len(),100);
    assert!(app.snapshot.report.ok && !app.dirty && app.saved_path.is_some() && app.selected_columns.is_empty());
}

#[test]
fn preview_autofit_preserves_width_after_column_count_changes() {
    let (mut app, requests)=app();let mut probe=Probe::new(&mut app);
    let mut wizard=crate::excel_import::ExcelImport::new("/data/raw.xlsx".into(),0);
    wizard.receive_source(&native!({"path":"/data/raw.xlsx","table_generation":0,"sheets":["Data"]}));
    let mut data=wizard.request_preview().unwrap();
    let mut rows=vec![vec!["A".to_owned(),"1".to_owned()];80];
    rows[79][0]="A longer group name below the visible preview rows".into();
    data["columns"]=native!(["Group","Response"]);data["rows"]=native!(rows);
    data["total_rows"]=native!(80);data["total_columns"]=native!(2);wizard.receive_preview(&data);
    app.excel_import=Some(wizard);app.modal_view=Tab::Home;
    for _ in 0..4 {probe.draw(&mut app,Tab::Home,vec![]);}
    let initial=probe.text("Response").left();
    let pos=egui::pos2(initial-probe.ctx.style().spacing.item_spacing.x*0.5,probe.text("Group").center().y);
    probe.double_click(&mut app,Tab::Home,pos);
    let fitted=probe.text("Response").left();
    assert!(fitted>initial+100.0,"preview auto width not applied: {initial} -> {fitted}");
    let wizard=app.excel_import.as_mut().unwrap();let mut changed=wizard.request_preview().unwrap();
    changed["columns"]=native!(["Group","Response","Blank"]);changed["rows"]=native!([["A","1",""]]);
    changed["total_rows"]=native!(1);changed["total_columns"]=native!(3);wizard.receive_preview(&changed);
    for _ in 0..4 {probe.draw(&mut app,Tab::Home,vec![]);}
    assert_eq!(probe.text("Response").left(),fitted);
    assert!(requests.try_recv().is_err() && !app.dirty);
}

#[test]
fn table_geometry_stays_fixed_while_column_and_row_requests_complete() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false); requests.try_recv().unwrap();
    app.ready = true; app.busy = false;
    let mut probe = Probe::new(&mut app); grid_fixture(&mut app, 8, 80);
    let mut prefs = app.prefs.clone(); prefs.ui_scale = 1.5; app.apply_preferences(&probe.ctx, prefs);
    probe.native_scale = 1.25;
    for _ in 0..5 { probe.draw(&mut app, Tab::Data, vec![]); }
    let positions = |probe: &Probe| [probe.grid_text("Column 1"), probe.text("Scripts"), probe.text("Filter"), probe.text("All Rows")];
    let baseline = positions(&probe);
    for request in [native!({"op":"column_stats","column":"Column 1"}),
        native!({"op":"row_state","kind":"select","row":2,"on":true})] {
        let op = request["op"].as_str().unwrap().to_owned();
        app.submit(request); requests.try_recv().unwrap();
        for _ in 0..3 {
            probe.draw(&mut app, Tab::Data, vec![]);
            assert_eq!(positions(&probe), baseline, "layout changed while {op} was pending");
        }
        replies.send(crate::engine::Event { op, result: Ok(Reply { ok:true, message:String::new(),
            error:String::new(), snapshot:Some(app.snapshot.clone()), data:None }) }).unwrap();
        app.receive(&probe.ctx);
        for _ in 0..3 {
            probe.draw(&mut app, Tab::Data, vec![]);
            assert_eq!(positions(&probe), baseline, "layout changed after completion");
        }
    }
}

#[test]
fn excel_geometry_stays_fixed_during_refresh_and_error() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false); requests.try_recv().unwrap();
    app.ready = true; app.busy = false;
    let mut probe = Probe::new(&mut app);
    let mut wizard = crate::excel_import::ExcelImport::new("/data/raw.xlsx".into(), 0);
    wizard.receive_source(&native!({"path":"/data/raw.xlsx","table_generation":0,"sheets":["Data"]}));
    let mut data = wizard.request_preview().unwrap();
    data["columns"]=native!(["Group","Response"]); data["rows"]=native!([["A","2"]]);
    data["total_rows"]=native!(1); data["total_columns"]=native!(2);
    wizard.receive_preview(&data); app.excel_import=Some(wizard); app.modal_view=Tab::Home;
    for _ in 0..5 { probe.draw(&mut app, Tab::Home, vec![]); }
    let positions = |probe: &Probe| [probe.text("Excel Import Wizard"), probe.text("Individual Worksheet Settings"), probe.modal_text("Cancel")];
    let baseline=positions(&probe);
    let request=app.excel_import.as_mut().unwrap().request_preview().unwrap();
    app.submit(request); requests.try_recv().unwrap();
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
        assert_eq!(positions(&probe), baseline, "wizard moved while refreshing");
    }
    replies.send(crate::engine::Event {op:"excel_import_preview".into(), result:Ok(Reply {
        ok:false, message:String::new(), error:"Invalid range".into(), snapshot:Some(app.snapshot.clone()), data:None,
    })}).unwrap(); app.receive(&probe.ctx);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
        assert_eq!(positions(&probe), baseline, "wizard moved while showing an error");
    }
}

#[test]
fn excel_refresh_stays_interactive_and_coalesces_edits_and_stale_errors() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap(); app.ready = true; app.busy = false;
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 2, 8); app.snapshot.table_generation = 41; app.tab = Tab::Data;
    app.open_path("/data/raw.xlsx".into()); requests.try_recv().unwrap();
    let reply = |ok, data, snapshot| crate::engine::Event {
        op: "excel_import_preview".into(), result: Ok(Reply { ok, message: String::new(),
            error: if ok { String::new() } else { "Old preview failed".into() }, snapshot: Some(snapshot), data }),
    };
    replies.send(crate::engine::Event { op: "excel_import_source".into(),
        result: Ok(Reply { ok: true, message: String::new(), error: String::new(),
            snapshot: Some(app.snapshot.clone()), data: Some(native!({"path":"/data/raw.xlsx",
                "table_generation":41,"sheets":["Data"]})) }) }).unwrap();
    app.receive(&probe.ctx);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let old = requests.try_recv().unwrap();
    assert!(app.busy);
    // While the first read is outstanding, page navigation and every edit work.
    let pos = probe.modal_text("Next").center(); probe.click(&mut app, Tab::Data, pos);
    for _ in 0..3 {
        let pos = probe.modal_text("Suppress empty columns").center();
        probe.click(&mut app, Tab::Data, pos);
    }
    let pos = probe.modal_text("Update settings on any change").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("Update Now").center(); probe.click(&mut app, Tab::Data, pos);
    assert!(requests.try_recv().is_err());
    // An old error must neither undo those edits nor discard a manual refresh.
    replies.send(reply(false, None, app.snapshot.clone())).unwrap(); app.receive(&probe.ctx);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let latest = requests.try_recv().unwrap();
    assert_eq!(latest["op"], "excel_import_preview");
    assert_eq!(latest["settings"]["suppress_empty_columns"], false);
    assert!(latest["revision"].as_u64() > old["revision"].as_u64());
    assert!(requests.try_recv().is_err());
    let pos = probe.modal_text("Cancel").center(); probe.click(&mut app, Tab::Data, pos);
    assert!(app.excel_import.is_none() && app.busy);
    let mut data = latest;
    data["columns"] = native!(["x"]); data["rows"] = native!([["1"]]);
    data["total_rows"] = native!(1); data["total_columns"] = native!(1);
    replies.send(reply(true, Some(data), app.snapshot.clone())).unwrap(); app.receive(&probe.ctx);
    assert!(app.excel_import.is_none() && !app.busy && !app.dirty);
    assert_eq!(app.snapshot.page.total, 8);
}

#[test]
fn excel_import_keeps_current_document_until_import_and_preserves_failed_settings() {
    let (engine, requests, replies) = Engine::mock();
    let mut app=Workbench::new(engine,false);requests.try_recv().unwrap();app.ready=true;app.busy=false;
    let mut probe=Probe::new(&mut app);grid_fixture(&mut app,2,8);
    app.snapshot.table_generation=41;app.dirty=true;app.tab=Tab::Data;
    app.open_path("/data/raw.xlsx".into());
    assert!(app.excel_import.is_some() && app.confirm_replace.is_none());
    assert_eq!(requests.try_recv().unwrap()["op"],"excel_import_source");
    let reply=|op:&str,ok:bool,data:Option<Value>,snapshot:Snapshot| crate::engine::Event {op:op.into(), result:Ok(Reply {ok,message:String::new(),error:if ok {String::new()} else {"Excel test failure".into()},snapshot:Some(snapshot),data})};
    replies.send(reply("excel_import_source",true,Some(native!({"path":"/data/raw.xlsx","table_generation":41,"sheets":["Data"]})),app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let preview=requests.try_recv().unwrap();assert_eq!(preview["op"],"excel_import_preview");
    let mut data=preview.clone();data["columns"]=native!(["x"]);data["rows"]=native!([["1"],["2"]]);data["total_rows"]=native!(2);data["total_columns"]=native!(1);
    replies.send(reply("excel_import_preview",true,Some(data.clone()),app.snapshot.clone())).unwrap();app.receive(&probe.ctx);
    assert!(app.dirty && app.snapshot.page.total==8 && app.excel_import.as_ref().unwrap().is_ready());
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.modal_text("Import").center();probe.click(&mut app,Tab::Data,pos);
    assert!(app.confirm_replace.is_some() && requests.try_recv().is_err());
    app.resolve_replace(ReplaceChoice::Cancel);
    assert!(app.dirty && app.excel_import.as_ref().unwrap().is_ready());
    let req=app.excel_import.as_ref().unwrap().request_import().unwrap();app.dirty=false;app.submit(req);
    assert_eq!(requests.try_recv().unwrap()["op"],"excel_import_run");
    for _ in 0..3 { probe.draw(&mut app,Tab::Data,vec![]); }
    let pos=probe.modal_text("Cancel").center();probe.click(&mut app,Tab::Data,pos);
    assert!(app.excel_import.is_some(), "an accepted import must not be presented as cancelled");
    replies.send(reply("excel_import_run",false,None,app.snapshot.clone())).unwrap();app.receive(&probe.ctx);
    assert!(app.excel_import.is_some() && !app.excel_import.as_ref().unwrap().is_ready());
    assert_eq!(app.snapshot.page.total,8);
    // Cancelling a failed wizard does not submit a document-changing operation.
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.modal_text("Cancel").center();probe.click(&mut app,Tab::Data,pos);
    assert!(app.excel_import.is_none() && requests.try_recv().is_err());
    app.open_path("/data/raw.xlsx".into());requests.try_recv().unwrap();
    let mut changed=app.snapshot.clone();changed.table_generation+=1;
    replies.send(reply("open",true,None,changed)).unwrap();app.receive(&probe.ctx);
    assert!(app.excel_import.is_none());
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_excel_import_two_pages_save_reopen() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);let mut probe=Probe::new(&mut app);
    probe.settle(&mut app);
    let path=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../examples/bioprocess-timing/day14-raw.xlsx");
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    let pos=probe.text("文件(F)").center();probe.click(&mut app,Tab::Home,pos);
    let pos=probe.text("打开(O)...").center();probe.click(&mut app,Tab::Home,pos);
    assert!(app.picker.is_some());
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.ctx.memory_mut(|m|m.request_focus(egui::Id::new("file_picker_path")));
    probe.draw(&mut app,Tab::Home,vec![egui::Event::Text(path.to_string_lossy().into_owned())]);
    probe.capture("excel-picker-before-open.png");
    // The file dialog title is also “打开”; choose the bottom action button.
    let pos=probe.output.shapes.iter().filter_map(|s| match &s.shape {
        egui::Shape::Text(text) if text.galley.text().trim()=="打开" => Some(text.galley.rect.translate(text.pos.to_vec2()).center()),
        _=>None,
    }).max_by(|a,b|a.y.total_cmp(&b.y)).unwrap();
    probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    probe.capture("excel-picker-after-open.png");
    assert!(app.excel_import.is_some() && !app.snapshot.loaded,"wizard={} picker={} loaded={} status={} error={} gen={}",app.excel_import.is_some(),app.picker.is_some(),app.snapshot.loaded,app.status,app.error,app.snapshot.table_generation);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.settle(&mut app);
    assert!(app.excel_import.as_ref().unwrap().is_ready() && !app.dirty);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.text("显示的行: 78 / 78    列数: 20");probe.capture("excel-import-page1-zh.png");
    let pos=probe.modal_text("下一步").center();probe.click(&mut app,Tab::Home,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.text("数据结束于列");probe.capture("excel-import-page2-zh.png");
    let pos=probe.modal_text("隐藏空列").center();probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.text("显示的行: 78 / 78    列数: 95");
    let pos=probe.modal_text("隐藏空列").center();probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);}
    probe.text("显示的行: 78 / 78    列数: 20");
    let pos=probe.modal_text("导入").center();probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    assert!(app.excel_import.is_none() && app.data_open && app.dirty && app.saved_path.is_none());
    assert_eq!(app.snapshot.page.total,78);assert_eq!(app.snapshot.columns.len(),20);assert_eq!(app.snapshot.rows_panel.excluded,0);
    assert_eq!(app.snapshot.columns[0].modeling,"Nominal");assert_eq!(app.snapshot.columns[1].modeling,"Nominal");
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("excel-import-table-zh.png");
    let geometry = |probe: &Probe| [probe.grid_text("T1"), probe.text("过滤器"), probe.text("所有行")];
    let before = geometry(&probe);
    let pos=probe.grid_text("Block").center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(geometry(&probe),before,"table shifted while column statistics were pending");
    probe.capture("column-click-pending-zh.png");
    probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert_eq!(geometry(&probe),before);
    probe.capture("column-click-complete-zh.png");
    let pos=probe.grid_text("2").center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(geometry(&probe),before,"table shifted while row selection was pending");
    probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert_eq!(geometry(&probe),before);assert_eq!(app.snapshot.rows_panel.selected,1);
    let width=app.column_widths["Block"];
    let pos=probe.grid_text("Block").center()+egui::vec2(width/2.0,0.0);
    probe.double_click(&mut app,Tab::Data,pos);
    assert!(app.rename.is_none() && app.column_widths["Block"]<width);
    probe.capture("table-autofit-zh.png");
    let saved=probe.config_dir.join("raw-imported.qf");
    app.submit(native!({"op":"save","path":saved}));probe.settle(&mut app);
    let rows=app.snapshot.page.rows.clone();
    app.open_path(saved.to_string_lossy().into_owned());probe.settle(&mut app);
    assert_eq!(app.snapshot.page.rows,rows);assert_eq!(app.snapshot.columns.len(),20);assert!(!app.dirty);
    // Exercise the complete-column path with the widest value beyond page 1.
    let csv=probe.config_dir.join("paged-width.csv");
    let mut content=String::from("Sample,Response\n");
    for i in 0..2050 {content.push_str(&format!("{},{}\n",if i==2049 {"最终培养阶段反应器 — a long identifier on the last page"}else{"A"},i));}
    std::fs::write(&csv,content).unwrap();
    app.open_path(csv.to_string_lossy().into_owned());probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let page=app.snapshot.page.rows.clone();
    let pos=probe.grid_text("Sample").center()+egui::vec2(app.column_widths["Sample"]/2.0,0.0);
    probe.double_click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert!(app.column_widths["Sample"]>300.0 && app.column_autofit.is_none());
    assert_eq!(app.snapshot.page.rows,page);assert_eq!(app.snapshot.page.offset,0);assert!(!app.dirty);
    probe.capture("paged-column-autofit-zh.png");
    drop(app);worker.join().unwrap();
}

#[test]
fn existing_design_menu_failure_read_only_result_and_stale_source() {
    let (engine, requests, replies) = Engine::mock();
    let mut app=Workbench::new(engine,false); requests.try_recv().unwrap(); app.ready=true; app.busy=false;
    let mut probe=Probe::new(&mut app);
    grid_fixture(&mut app,8,2); app.snapshot.table_generation=9;
    app.snapshot.columns[0].name="x".into(); app.snapshot.columns[1].name="Block".into();
    open_evaluation(&mut probe,&mut app);
    assert_eq!(requests.try_recv().unwrap(),native!({"op":"evaluate_design_source","table_generation":9}));
    let source=native!({"table_generation":9,"columns":[{"name":"x","numeric":true,"eligible":true,"low":-1,"high":1}],"saved_setup":null});
    replies.send(crate::engine::Event {op:"evaluate_design_source".into(), result:Ok(Reply {ok:true,message:String::new(),error:String::new(),snapshot:Some(app.snapshot.clone()),data:Some(source.clone())})}).unwrap();
    app.receive(&probe.ctx); assert!(!app.dirty);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.modal_text("x").center();probe.click(&mut app,Tab::Data,pos);
    let pos=probe.modal_text("Evaluate Design").center();probe.click(&mut app,Tab::Data,pos);
    let request=requests.try_recv().unwrap();
    assert_eq!(request["factors"][0]["name"],"x");assert_eq!(request["model"],"rsm");assert_eq!(request["power_mode"],"effect");
    replies.send(crate::engine::Event {op:"evaluate_design_run".into(),result:Ok(Reply {ok:false,message:String::new(),error:"Rank deficient".into(),snapshot:Some(app.snapshot.clone()),data:None})}).unwrap();
    app.receive(&probe.ctx);
    assert!(!app.dirty && app.evaluate_design.as_ref().unwrap().factors[0].selected);
    app.error.clear();
    app.submit(request);requests.try_recv().unwrap();
    let mut snapshot=app.snapshot.clone();snapshot.report.ok=true;
    replies.send(crate::engine::Event {op:"evaluate_design_run".into(),result:Ok(Reply {ok:true,message:String::new(),error:String::new(),snapshot:Some(snapshot),data:Some(native!({"setup_saved":false}))})}).unwrap();
    app.receive(&probe.ctx);
    assert!(app.evaluate_design.is_none() && app.report_open && !app.dirty);
    let mut dialog=crate::evaluate_design::EvaluateDesign::new(&app.snapshot);
    let mut stale=source;stale["table_generation"]=native!(8);dialog.receive_source(&stale);
    assert!(dialog.factors.is_empty());
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_existing_design_paper_evaluation_and_saved_setup() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);let mut probe=Probe::new(&mut app);
    probe.settle(&mut app);
    let path=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../examples/bioprocess-timing/author-day14.jmp");
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    app.submit(native!({"op":"row_filter_apply","column":"Type","comparison":"eq","value":"Validation","action":"exclude"}));probe.settle(&mut app);
    let saved=probe.config_dir.join("paper-evaluation.qf");
    app.submit(native!({"op":"save","path":saved}));probe.settle(&mut app);
    open_evaluation(&mut probe,&mut app);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    for name in ["T1","T2","T3","DO1","DO2","DO3","SCD","Feed"] {
        let pos=probe.modal_text(name).center();probe.click(&mut app,Tab::Data,pos);
    }
    assert_eq!(app.evaluate_design.as_ref().unwrap().factors.iter().filter(|c|c.selected).count(),8);
    let pos=probe.modal_text("Selected bounds: −1 to +1").center();probe.click(&mut app,Tab::Data,pos);
    let pos=probe.modal_text("None").center();probe.click(&mut app,Tab::Data,pos);
    let pos=probe.modal_text("Block").center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(app.evaluate_design.as_ref().unwrap().block,"Block");
    let pos=probe.modal_text("Save evaluation settings with the table").center();probe.click(&mut app,Tab::Data,pos);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.text("已选因子: 8");probe.capture("existing-design-setup-zh.png");
    let pos=probe.modal_text("评估设计").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert!(app.evaluate_design.is_none() && app.report_open && app.dirty);
    assert!(app.snapshot.plot_error.is_empty(),"{}",app.snapshot.plot_error);
    assert_eq!(app.snapshot.plot_paths.len(),3);
    let metric=|label:&str| app.snapshot.report.nodes.iter().flat_map(|n|&n.rows).find(|r|r.first().is_some_and(|s|s==label)).unwrap()[1].clone();
    assert_eq!(metric("实际使用试验数"),"74");assert_eq!(metric("模型秩"),"47");assert_eq!(metric("残差自由度"),"27");
    assert_eq!(app.snapshot.page.total,78);assert_eq!(app.snapshot.rows_panel.excluded,4);
    for _ in 0..3 {probe.draw(&mut app,Tab::Report,vec![]);}
    probe.capture("existing-design-report-zh.png");
    if let Some(directory)=std::env::var_os("QF_UI_EVIDENCE") {
        let directory=PathBuf::from(directory);
        for (path,name) in app.snapshot.plot_paths.iter().zip(["existing-design-leverage.png","existing-design-fds.png","existing-design-correlations.png"]) {
            std::fs::copy(path.strip_prefix("file://").unwrap_or(path),directory.join(name)).unwrap();
        }
    }
    app.submit(native!({"op":"save","path":saved}));probe.settle(&mut app);
    app.submit(native!({"op":"open","path":saved}));probe.settle(&mut app);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::English;app.apply_preferences(&probe.ctx,prefs);
    open_evaluation(&mut probe,&mut app);probe.settle(&mut app);
    let restored=app.evaluate_design.as_ref().unwrap();
    assert_eq!(restored.factors.iter().filter(|c|c.selected).count(),8);
    assert_eq!(restored.block,"Block");assert_eq!(restored.model,"rsm");assert_eq!(restored.magnitude,"3");
    assert!(!app.dirty);
    drop(app);worker.join().unwrap();
}

#[test]
fn row_filter_menu_preview_apply_failure_and_table_replacement() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 3, 1);
    app.snapshot.table_generation = 42;
    app.snapshot.columns[0].name = "Type".into();
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("Rows").center();
    probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("Row Selection").center();
    probe.draw(&mut app, Tab::Data, vec![egui::Event::PointerMoved(pos)]);
    for _ in 0..3 {probe.draw(&mut app, Tab::Data, vec![egui::Event::PointerMoved(pos)]);}
    let pos = probe.text("Select Where...").center();
    probe.click(&mut app, Tab::Data, pos);
    assert!(app.row_filter.is_some());
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let label = probe.text("Value");
    probe.replace_text(&mut app, Tab::Data, egui::pos2(label.right() + 80.0, label.center().y), "Validation");
    assert_eq!(app.row_filter.as_ref().unwrap().value, "Validation");
    let pos = probe.text("Exclude Matches").center();
    probe.click(&mut app, Tab::Data, pos);
    assert!(requests.try_recv().is_err(), "Apply requires a preview");
    let pos = probe.text("Preview Matches").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request, native!({"op":"row_filter_preview","column":"Type","comparison":"eq","value":"Validation","table_generation":42}));
    let data = native!({"matched_count":1,"total_rows":3,"matching_rows":[3],"excluded_matches":0});
    let reply = |op: &str, ok: bool, data: Option<Value>, snapshot: Snapshot| crate::engine::Event {
        op: op.into(), result: Ok(Reply { ok, message: String::new(), error: if ok {String::new()} else {"Rejected filter".into()}, data, snapshot: Some(snapshot) }),
    };
    replies.send(reply("row_filter_preview", true, Some(data.clone()), app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    assert!(!app.dirty);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.text("Matched: 1 / 3   Already excluded: 0");
    let pos = probe.text("Exclude Matches").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "row_filter_apply");
    assert_eq!(request["action"], "exclude");
    replies.send(reply("row_filter_apply", false, None, app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    assert!(!app.dirty);
    assert_eq!(app.row_filter.as_ref().unwrap().result.as_ref().unwrap(), &data);
    assert_eq!(app.error, "Rejected filter");
    app.error.clear();
    app.submit(request.clone());
    requests.try_recv().unwrap();
    let mut applied = data.clone(); applied["changed_count"] = native!(1); applied["action"] = native!("exclude");
    replies.send(reply("row_filter_apply", true, Some(applied), app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    assert!(app.dirty);
    app.dirty = false;
    // Editing the condition invalidates its preview, including late replies to the old request.
    let dialog = app.row_filter.as_mut().unwrap();
    dialog.value = "absent".into(); dialog.invalidate_if_changed();
    assert!(dialog.result.is_none());
    dialog.receive(&request, data.clone()); assert!(dialog.result.is_none());
    let absent = dialog.request(None);
    app.submit(absent); requests.try_recv().unwrap();
    let zero = native!({"matched_count":0,"total_rows":3,"matching_rows":[],"excluded_matches":0});
    replies.send(reply("row_filter_preview", true, Some(zero.clone()), app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("Exclude Matches").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["value"], "absent"); assert_eq!(request["op"], "row_filter_apply");
    let mut zero = zero; zero["changed_count"] = native!(0); zero["action"] = native!("exclude");
    replies.send(reply("row_filter_apply", true, Some(zero), app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    assert!(!app.dirty);
    // A replacement table cannot inherit the condition/result from the previous table.
    let mut snapshot = app.snapshot.clone(); snapshot.table_generation += 1;
    replies.send(reply("open", true, None, snapshot)).unwrap();
    app.receive(&probe.ctx);
    assert!(app.row_filter.is_none());
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_row_filter_validation_save_reopen_and_fit() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let path = std::env::var_os("QF_JMP_CASE_PATH").map(PathBuf::from).unwrap_or_else(||
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../packages/QFData/test/fixtures/jmp_format7_subset.jmp"));
    app.submit(native!({"op":"open","path":path})); probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 78);
    assert_eq!(app.snapshot.rows_panel.excluded, 0);
    app.selected_column = "Type".into();
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("Rows").center(); probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("Row Selection").center();
    probe.draw(&mut app, Tab::Data, vec![egui::Event::PointerMoved(pos)]);
    for _ in 0..3 {probe.draw(&mut app, Tab::Data, vec![egui::Event::PointerMoved(pos)]);}
    let pos = probe.text("Select Where...").center(); probe.click(&mut app, Tab::Data, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let label = probe.text("Value");
    probe.replace_text(&mut app, Tab::Data, egui::pos2(label.right() + 80.0, label.center().y), "Validation");
    let pos = probe.text("Preview Matches").center(); probe.click(&mut app, Tab::Data, pos); probe.settle(&mut app);
    let result = app.row_filter.as_ref().unwrap().result.as_ref().unwrap();
    assert_eq!(result["matched_count"], 4); assert_eq!(result["matching_rows"], native!([75,76,77,78]));
    assert!(!app.dirty);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("Exclude Matches").center(); probe.click(&mut app, Tab::Data, pos); probe.settle(&mut app);
    assert_eq!(app.snapshot.rows_panel.excluded, 4); assert_eq!(app.snapshot.page.total, 78); assert!(app.dirty);
    let mut prefs = app.prefs.clone(); prefs.locale = crate::i18n::Locale::SimplifiedChinese; app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.text("匹配: 4 / 78   已排除: 4"); probe.capture("row-filter-validation-zh.png");
    let pos = probe.text("关闭").center(); probe.click(&mut app, Tab::Data, pos);
    assert!(app.row_filter.is_none());
    let saved = probe.config_dir.join("validation-excluded.qf");
    app.submit(native!({"op":"save","path":saved})); probe.settle(&mut app);
    app.submit(native!({"op":"open","path":saved})); probe.settle(&mut app);
    assert_eq!(app.snapshot.rows_panel.excluded, 4); assert_eq!(app.snapshot.page.total, 78);
    // The bundled fixture has no Titer column. Its fit uses T1 as the response, so
    // T1 cannot also be an effect; this checks training-row membership only, as
    // the Julia row-filter test does.
    let (y, x): (&str, &[&str]) = if app.snapshot.columns.iter().any(|c| c.name == "Titer") {
        ("Titer", &["T1", "Block"])
    } else {
        ("T1", &["Block"])
    };
    app.submit(native!({"op":"launch","platform":"FitModel","roles":{"y":[y],"x":x}}));
    probe.settle(&mut app);
    assert!(app.snapshot.report.ok);
    assert!(app.snapshot.report.nodes.iter().flat_map(|n| &n.rows).any(|r|
        r.first().is_some_and(|s| s == "Observations (or Sum Wgts)") && r.get(1).is_some_and(|s| s == "74")),
        "{}", app.snapshot.report_text);
    for _ in 0..3 { probe.draw(&mut app, Tab::Report, vec![]); }
    probe.capture("row-filter-training-fit.png");
    drop(app); worker.join().unwrap();
}

#[test]
fn log_startup_setting_can_be_disabled_in_the_log_window() {
    let (mut app, _) = app();
    let mut probe = Probe::new(&mut app);
    app.prefs.start_log = true;
    app.script_open = true;
    for _ in 0..3 { probe.draw(&mut app, Tab::Script, vec![]); }
    let pos = probe.text("Open the log window at startup").center();
    probe.click(&mut app, Tab::Script, pos);
    assert!(!app.prefs.start_log);
    let saved: serde_json::Value = serde_json::from_slice(&std::fs::read(app.prefs_path.as_ref().unwrap()).unwrap()).unwrap();
    assert_eq!(saved["start_log"], false);
    probe.capture("log-startup-disabled.png");
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    probe.capture("home-application-logo.png");
}

#[test]
fn sidebar_selection_uses_full_width_and_counts_have_padding_at_fractional_scale() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    app.snapshot.loaded = true;
    app.snapshot.title = "Untitled".into();
    app.snapshot.columns = (1..=9)
        .map(|i| Column {
            name: format!("Column {i}"),
            data_type: "Numeric".into(),
            modeling: "Continuous".into(),
            editable: true,
            ..Default::default()
        })
        .collect();
    app.snapshot.rows_panel.rows = 15;
    app.snapshot.page.total = 15;
    app.snapshot.page.limit = 100;
    app.snapshot.page.rows = vec![vec![String::new(); 9]; 15];
    let mut prefs = app.prefs.clone();
    prefs.ui_scale = 1.5;
    app.apply_preferences(&probe.ctx, prefs);
    probe.native_scale = 1.25;
    probe.ctx.data_mut(|data| {
        data.insert_persisted(
            egui::Id::new("table_panels_v2"),
            egui::containers::panel::PanelState {
                rect: egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(350.0, 550.0)),
            },
        )
    });
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let y = probe.text("Column 2").center().y;
    probe.click(&mut app, Tab::Data, egui::pos2(325.0, y));
    assert_eq!(app.selected_column, "Column 2");
    assert!(requests.try_recv().is_err(), "Column selection should not request a summary");
    app.busy = false;
    app.column_stats = Value::Null;
    probe.draw(&mut app, Tab::Data, vec![]);
    let rows_heading = probe.text(t("Rows", "行"));
    let count = probe
        .output
        .shapes
        .iter()
        .find_map(|s| match &s.shape {
            egui::Shape::Text(text)
                if text.galley.text() == "15"
                    && text.pos.x < 350.0
                    && text.pos.y > rows_heading.bottom() =>
            {
                Some(text.galley.rect.translate(text.pos.to_vec2()))
            }
            _ => None,
        })
        .expect("Rows count missing");
    let panel =
        egui::containers::panel::PanelState::load(&probe.ctx, egui::Id::new("table_panels_v2"))
            .unwrap()
            .rect;
    assert!(
        count.right() <= panel.right() - 8.0,
        "Count touches panel edge: {count:?}"
    );
    let purple = Color32::from_rgb(149, 88, 178);
    for s in &probe.output.shapes {
        if matches!(&s.shape, egui::Shape::Circle(c) if c.fill == purple) {
            assert!(s.clip_rect.contains_rect(s.shape.visual_bounding_rect()));
        }
    }
    probe.capture("wide-sidebar-150-dpi125.png");
}

#[test]
fn sidebar_shrinks_with_long_script_names_and_title() {
    let (mut app, _requests) = app();
    let mut probe = Probe::new(&mut app);
    app.snapshot.loaded = true;
    app.snapshot.title = "Bioprocess Timing — Phase-Dependent DoDE (Very Long Table Title)".into();
    app.snapshot.table_scripts = vec![
        crate::model::TableScript {
            name: "Model: Phase-Dependent WITHOUT Outliers (Table S4, 7Y) Extra Long Script Name".into(),
            source: "Fit Model();".into(),
        },
        crate::model::TableScript {
            name: "Model: Second Very Long Script Name For Grouping Check".into(),
            source: "Fit Model();".into(),
        },
    ];
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let panel = egui::containers::panel::PanelState::load(&probe.ctx, egui::Id::new("table_panels_v2"))
        .unwrap()
        .rect;
    assert!(
        panel.width() <= 190.0,
        "Long script name expanded sidebar to {} instead of truncating",
        panel.width()
    );
}

#[test]
fn window_list_groups_hides_and_home_splitter_drags() {
    let (mut app, _requests) = app();
    let mut probe = Probe::new(&mut app);
    app.show_view(Tab::Data);
    app.snapshot.loaded = true;
    app.snapshot.title = "Zinc".into();
    app.show_view(Tab::Report);
    app.snapshot.report.ok = true;
    app.snapshot.report.title = "Fit of Zinc".into();
    app.show_view(Tab::Design);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    // The report is newer than its table but is listed beneath it, indented.
    let order: Vec<_> = app.window_entries().iter().map(|e| e.target).collect();
    assert_eq!(order, [Target::Design, Target::Data, Target::Report]);
    let report = probe.text("Fit of Zinc");
    let design = probe.text(t("DOE - Custom Design", "实验设计 - 定制设计"));
    assert!(report.left() > design.left() + 15.0);

    probe.right_click(&mut app, Tab::Home, report.center());
    probe.text(t("Select Siblings", "选择平级项(B)"));
    probe.capture("window-list-group-menu.png");
    let pos = probe.text(t("Select Group", "选择组(G)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_pane.selected, [Target::Data, Target::Report]);

    // Hide keeps the window in the list; viewing it brings it back.
    probe.right_click(&mut app, Tab::Home, report.center());
    let pos = probe.text(t("Hide", "隐藏(H)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.window_hidden.contains(&Tab::Report) && app.window_hidden.contains(&Tab::Data));
    assert!(app.report_open && app.window_entries().iter().filter(|e| e.hidden).count() == 2);
    probe.right_click(&mut app, Tab::Home, report.center());
    assert!(probe.texts(t("Minimize", "最小化(N)")).is_empty());
    let pos = probe.text(t("Unhide", "撤销隐藏(U)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.window_hidden.is_empty());
    probe.right_click(&mut app, Tab::Home, design.center());
    let pos = probe.text(t("Minimize", "最小化(N)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_minimize.get(&Tab::Design), Some(&true));

    // Dragging the gap between the panes resizes them and is remembered.
    let start = app.home_splitter.center();
    let end = start - egui::vec2(300.0, 0.0);
    let button = |pos, pressed| egui::Event::PointerButton {
        pos, button: egui::PointerButton::Primary, pressed, modifiers: egui::Modifiers::NONE,
    };
    probe.draw(&mut app, Tab::Home, vec![egui::Event::PointerMoved(start), button(start, true)]);
    probe.draw(&mut app, Tab::Home, vec![egui::Event::PointerMoved(start - egui::vec2(150.0, 0.0))]);
    probe.draw(&mut app, Tab::Home, vec![egui::Event::PointerMoved(end)]);
    probe.draw(&mut app, Tab::Home, vec![button(end, false)]);
    probe.draw(&mut app, Tab::Home, vec![]);
    assert!(app.prefs.window_list.split < 0.4);
    assert!((app.home_splitter.center().x - end.x).abs() < 12.0);
    let saved: Prefs =
        serde_json::from_slice(&std::fs::read(app.prefs_path.as_ref().unwrap()).unwrap()).unwrap();
    assert_eq!(saved.window_list.split, app.prefs.window_list.split);
}

#[test]
fn status_bar_offers_home_and_associated_data() {
    let (mut app, _requests) = app();
    let mut probe = Probe::new(&mut app);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    assert_eq!(app.status_tools, [egui::Rect::NOTHING; 2]);
    app.show_view(Tab::Data);
    app.snapshot.loaded = true;
    app.show_view(Tab::Report);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Report, vec![]);
    }
    let [home, data] = app.status_tools;
    // Both sit at the right edge of the status bar, data outermost.
    assert!(home.left() > 1500.0 && data.left() > home.right() && home.top() > 1150.0);
    probe.capture("status-bar-tools.png");
    let before = app.window_used[&Tab::Data];
    probe.click(&mut app, Tab::Report, data.center());
    assert!(app.window_used[&Tab::Data] > before);
    probe.click(&mut app, Tab::Report, home.center());
    assert!(app.window_used.contains_key(&Tab::Home));
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    assert!(app.status_tools[0].is_positive() && !app.status_tools[1].is_positive());
}

#[test]
fn window_list_filters_kinds_selects_and_closes() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    app.show_view(Tab::Data);
    app.snapshot.loaded = true;
    app.snapshot.title = "Zinc".into();
    app.show_view(Tab::Script);
    app.show_view(Tab::Design);
    let design = t("DOE - Custom Design", "实验设计 - 定制设计");
    let log = t("Log", "日志");
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    assert_eq!(app.window_entries().len(), 3);

    // The filter tool narrows the list to one kind of window, then widens it.
    let tool = app.window_pane.filter_tool.center();
    probe.click(&mut app, Tab::Home, tool);
    probe.text(t("All Windows", "所有窗口(A)"));
    probe.capture("window-list-filter.png");
    let pos = probe.text(t("Designed Experiments", "设计的实验(E)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_pane.kinds, crate::window_list::DOE);
    probe.draw(&mut app, Tab::Home, vec![]);
    probe.text(design);
    // "Zinc" also names the current table in the toolbar, so look inside the list.
    let list_top = probe.text(t("Window List", "窗口列表")).bottom();
    let listed = |label: &str| probe.texts(label).iter().any(|r| r.top() > list_top && r.left() > 900.0);
    assert!(listed(design) && !listed(log) && !listed("Zinc"));
    probe.click(&mut app, Tab::Home, tool);
    let pos = probe.text(t("All Windows", "所有窗口(A)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_pane.kinds, crate::window_list::ALL);

    // Right-click selects the row; Close All But This leaves only that window.
    let pos = probe.text(log).center();
    probe.right_click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_pane.selected, [Target::Log]);
    probe.text(t("View", "查看(V)"));
    probe.text(t("Select All", "全选(S)"));
    probe.capture("window-list-menu.png");
    let pos = probe.text(t("Close All But This", "关闭其他所有(B)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(!app.design_open && app.script_open);
    assert_eq!(requests.try_recv().unwrap()["op"], "close");

    let pos = probe.text(log).center();
    probe.right_click(&mut app, Tab::Home, pos);
    let pos = probe.text(t("Close", "关闭(C)")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(!app.script_open);
}

#[test]
fn recent_files_pin_filter_menu_and_remove() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    let directory = std::env::temp_dir().join(format!("qingfeng-recent-{}", std::process::id()));
    std::fs::create_dir_all(&directory).unwrap();
    let file = |name: &str| directory.join(name).to_string_lossy().into_owned();
    for name in ["Zinc.csv", "alpha.csv", "fit.jl"] {
        std::fs::write(directory.join(name), "x\n1\n").unwrap();
    }
    // gone.csv is listed but absent from disk.
    app.snapshot.recent_files = ["Zinc.csv", "alpha.csv", "fit.jl", "gone.csv"].map(file).to_vec();
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    assert!(probe.text("Zinc.csv").top() < probe.text("alpha.csv").top());

    // Right-click selects the row and offers the file commands.
    let pos = probe.text("fit.jl").center();
    probe.right_click(&mut app, Tab::Home, pos);
    probe.text(t("Open", "打开(O)"));
    probe.text(t("Copy As Path", "复制为路径(C)"));
    probe.text(t("Remove Missing Items", "删除缺失项"));
    probe.capture("recent-files-menu.png");
    let pin = probe.text(t("Pin File", "固定文件")).center();
    probe.click(&mut app, Tab::Home, pin);
    assert_eq!(app.prefs.recent_files.pinned, [file("fit.jl")]);
    probe.draw(&mut app, Tab::Home, vec![]);
    assert!(probe.text("fit.jl").top() < probe.text("Zinc.csv").top());
    assert_eq!(
        serde_json::from_slice::<Prefs>(&std::fs::read(app.prefs_path.as_ref().unwrap()).unwrap())
            .unwrap()
            .recent_files,
        app.prefs.recent_files
    );

    // The filter narrows the list and reports how much is shown.
    app.filter = "-zinc .a".into();
    probe.draw(&mut app, Tab::Home, vec![]);
    probe.text(&t("Showing ^N of ^MAX", "显示 ^N 个，共 ^MAX 个").replace("^N", "1").replace("^MAX", "4"));
    probe.text("alpha.csv");
    probe.capture("recent-files-filtered.png");
    app.filter.clear();
    probe.draw(&mut app, Tab::Home, vec![]);

    // Opening a vanished file asks instead of calling Julia.
    let pos = probe.text("gone.csv").center();
    probe.double_click(&mut app, Tab::Home, pos);
    probe.draw(&mut app, Tab::Home, vec![]);
    assert!(requests.try_recv().is_err());
    probe.modal_text(t("Would you like to remove it from the list?", "是否要将其从列表中删除？"));
    let yes = probe.modal_text(t("Yes", "是")).center();
    probe.click(&mut app, Tab::Home, yes);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "recent_remove");
    assert_eq!(request["paths"][0], file("gone.csv"));
    assert_eq!(app.snapshot.recent_files.len(), 3);

    // Removing a pinned file also forgets the pin.
    app.busy = false;
    let pos = probe.text("fit.jl").center();
    probe.right_click(&mut app, Tab::Home, pos);
    probe.text(t("Unpin File", "取消固定文件"));
    let remove = probe.text(t("Remove From List", "从列表中删除(M)")).center();
    probe.click(&mut app, Tab::Home, remove);
    assert_eq!(requests.try_recv().unwrap()["paths"][0], file("fit.jl"));
    assert!(app.prefs.recent_files.pinned.is_empty());
    std::fs::remove_dir_all(&directory).unwrap();
}

#[test]
fn window_list_settings_clicks_sort_switch_layout_resize_icons_and_focus_scripts() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    app.show_view(Tab::Data);
    app.snapshot.loaded = true;
    app.snapshot.title = "Zinc".into();
    app.show_view(Tab::Script);
    let script = app
        .scripts
        .new_document(ScriptLanguage::Julia, String::new());
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    let recent = probe.text(t("Recent Files", "最近使用的文件"));
    let windows = probe.text(t("Window List", "窗口列表"));
    assert!(windows.left() > recent.right());
    // The Settings tool closes the Recent Files title row, beside the window list.
    let gear = app.recent_pane.gear.center();
    assert!(gear.x > recent.right() && gear.x < windows.left());
    probe.click(&mut app, Tab::Home, gear);
    probe.capture("window-settings-en.png");
    let pos = probe.text(t("Show", "显示")).center();
    for _ in 0..4 {
        probe.draw(&mut app, Tab::Home, vec![egui::Event::PointerMoved(pos)]);
    }
    probe.text(t("All Files", "全部文件(F)"));
    probe.capture("window-display-en.png");
    let sort = probe.text(t("Sort by Name", "按名称排序(N)")).center();
    probe.click(&mut app, Tab::Home, sort);
    assert_eq!(app.prefs.recent_files.sort, Sort::Name);
    // The window list ignores that setting: Log first, then newest window first.
    let order = |app: &Workbench| -> Vec<_> { app.window_entries().iter().map(|e| e.target).collect() };
    assert_eq!(order(&app), [Target::Log, Target::Script(script), Target::Data]);
    probe.click(&mut app, Tab::Home, gear);
    let sort = probe
        .text(t("Sort by Recently Used", "按最近使用排序"))
        .center();
    probe.click(&mut app, Tab::Home, sort);
    assert_eq!(app.prefs.recent_files.sort, Sort::Recent);
    assert_eq!(order(&app), [Target::Log, Target::Script(script), Target::Data]);
    probe.click(&mut app, Tab::Home, gear);
    let pos = probe.text(t("Toggle Layout", "切换布局")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.prefs.window_list.stacked);
    let recent = probe.text(t("Recent Files", "最近使用的文件"));
    let windows = probe.text(t("Window List", "窗口列表"));
    assert!(windows.top() > recent.bottom() + 400.0);
    assert!(windows.left() < 160.0);
    let gear = app.recent_pane.gear.center();
    assert!(gear.x > 1000.0 && gear.y < windows.top());
    probe.click(&mut app, Tab::Home, gear);
    let pos = probe.text(t("Show Large Icons", "显示大图标")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.prefs.recent_files.large_icons);
    probe.click(&mut app, Tab::Home, gear);
    probe.text(t("Show Small Icons", "显示小图标"));
    probe.draw(&mut app, Tab::Home, vec![egui::Event::Key {
        key: egui::Key::Escape, physical_key: None, pressed: true, repeat: false,
        modifiers: egui::Modifiers::NONE,
    }]);
    probe.draw(&mut app, Tab::Home, vec![]);
    probe.capture("home-stacked-large-icons.png");
    let before = app
        .window_entries()
        .into_iter()
        .find(|e| e.target == Target::Script(script))
        .unwrap()
        .used;
    let title = app.scripts.window_entries()[0].title.clone();
    let pos = probe.text(&title).center();
    // A click selects; a double-click brings the window forward.
    probe.click(&mut app, Tab::Home, pos);
    assert_eq!(app.window_pane.selected, [Target::Script(script)]);
    probe.double_click(&mut app, Tab::Home, pos);
    assert!(
        app.window_entries()
            .into_iter()
            .find(|e| e.target == Target::Script(script))
            .unwrap()
            .used
            > before
    );
    app.script_open = false;
    probe.click(&mut app, Tab::Home, gear);
    let pos = probe.text(t("Refresh", "刷新")).center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.window_entries().iter().all(|e| e.target != Target::Log));
    assert!(
        requests.try_recv().is_err(),
        "Window settings must not call Julia"
    );
    assert_eq!(
        serde_json::from_slice::<Prefs>(&std::fs::read(app.prefs_path.as_ref().unwrap()).unwrap())
            .unwrap()
            .window_list,
        app.prefs.window_list
    );
}

#[test]
fn every_tables_menu_entry_opens_a_data_picker_and_cancel_preserves_table() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    app.snapshot.title = "Keep this table".into();
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    for command in crate::table_menu::Command::ALL {
        let tables = probe.text(t("Tables", "表(T)")).center();
        probe.click(&mut app, Tab::Home, tables);
        if command == crate::table_menu::Command::Summary {
            probe.capture("tables-menu-en.png");
        }
        let pos = probe.text(command.label()).center();
        probe.click(&mut app, Tab::Home, pos);
        assert!(app.picker.is_some(), "No picker for {command:?}");
        probe.text(&format!(
            "{} — {}",
            command.label(),
            t("Open Data File", "打开数据文件")
        ));
        if command == crate::table_menu::Command::Summary {
            probe.capture("summary-file-picker.png");
        }
        let pos = probe.text(t("Cancel", "取消")).center();
        probe.click(&mut app, Tab::Home, pos);
        assert!(app.picker.is_none());
        assert_eq!(app.snapshot.title, "Keep this table");
        assert!(requests.try_recv().is_err());
    }
}

impl Drop for Probe {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.config_dir);
    }
}

fn grid_fixture(app: &mut Workbench, columns: usize, rows: usize) {
    app.snapshot.loaded = true;
    app.snapshot.title = "Batch editing".into();
    app.snapshot.columns = (1..=columns)
        .map(|i| Column {
            name: format!("Column {i}"),
            data_type: "Numeric".into(),
            modeling: "Continuous".into(),
            editable: true,
            ..Default::default()
        })
        .collect();
    app.snapshot.page.rows = vec![vec![String::new(); columns]; rows];
    app.snapshot.page.states = vec![String::new(); rows];
    app.snapshot.page.total = rows;
    app.snapshot.page.limit = 100;
    app.snapshot.rows_panel.rows = rows;
}

#[test]
fn distant_blank_cell_adds_through_column_eight_and_repeat_does_not_add_more() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 2, 5);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let before = probe.grid_text("Column 2").center();
    let border = probe.grid_text("Column 1").center() + egui::vec2(TABLE_COLUMN_WIDTH / 2.0, 0.0);
    for (pos, pressed) in [
        (border, Some(true)),
        (border + egui::vec2(145.0, 0.0), None),
        (border + egui::vec2(145.0, 0.0), Some(false)),
    ] {
        let mut events = vec![egui::Event::PointerMoved(pos)];
        if let Some(pressed) = pressed {
            events.push(egui::Event::PointerButton {
                pos,
                button: egui::PointerButton::Primary,
                pressed,
                modifiers: egui::Modifiers::NONE,
            });
        }
        probe.draw(&mut app, Tab::Data, events);
    }
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    assert!(
        probe.grid_text("Column 2").center().x > before.x + 20.0,
        "Column resize was not exercised"
    );
    let pos = egui::pos2(
        probe.grid_text("Column 2").center().x + 6.0 * TABLE_COLUMN_WIDTH,
        probe.grid_text("3").center().y,
    );
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "ensure_columns");
    assert_eq!(request["count"], 8);
    assert_eq!(request["entry_row"], 3);
    // Another click while Julia is working cannot enqueue an extra column.
    probe.click(&mut app, Tab::Data, pos);
    assert!(requests.try_recv().is_err());
    let mut snapshot = app.snapshot.clone();
    for i in 3..=8 {
        snapshot.columns.push(Column {
            name: format!("Column {i}"),
            editable: true,
            ..Default::default()
        });
    }
    for row in &mut snapshot.page.rows {
        row.resize(8, String::new());
    }
    replies
        .send(crate::engine::Event {
            op: "ensure_columns".into(),
            result: Ok(Reply {
                ok: true,
                message: String::new(),
                error: String::new(),
                snapshot: Some(snapshot),
                data: None,
            }),
        })
        .unwrap();
    app.receive(&probe.ctx);
    assert_eq!(app.selected_cell, Some((3, 7)));
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    // Repeating at the eighth real cell now selects/edits it, with no growth.
    assert!(
        (probe.grid_text("Column 8").center().x - pos.x).abs() < 2.0,
        "Adding columns changed the widths of existing columns"
    );
    probe.click(&mut app, Tab::Data, pos);
    assert!(requests.try_recv().is_err());
    assert_eq!(app.snapshot.columns.len(), 8);
    probe.draw(&mut app, Tab::Data, vec![egui::Event::Text("88".into())]);
    assert_eq!(app.edit.as_ref().unwrap().column, "Column 8");
    probe.capture("clicked-eighth-column.png");
}

#[test]
fn column_header_context_matches_reference_and_runs_commands() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 3, 5);
    app.show_stats = false;
    app.show_graphs = false;
    app.select_column_header(2, egui::Modifiers::NONE);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }

    let pos = probe.grid_text("Column 2").center();
    probe.right_click(&mut app, Tab::Data, pos);
    assert_eq!(app.selected_column, "Column 2");
    assert_eq!(app.selected_columns, HashSet::from(["Column 2".into()]));
    let labels = [
        "Filter",
        "Standardize Attributes...",
        "Column Properties",
        "Formula...",
        "Recode...",
        "New Formula Column",
        "Insert Columns",
        "Delete Columns",
        "Label/Unlabel",
        "Link ID",
        "Sort",
        "Header Background Color",
        "Header Text Color",
        "Paste Column Properties",
        "Copy Columns",
        "Paste Columns",
    ];
    for pair in labels[1..].windows(2) {
        assert!(
            probe.modal_text(pair[0]).top() < probe.modal_text(pair[1]).top(),
            "{} before {}",
            pair[0],
            pair[1]
        );
    }
    probe.capture("column-header-menu.png");

    let pos = probe.modal_text("Sort").center();
    probe.click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("Sort Descending").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "sort_rows");
    assert_eq!(request["column"], "Column 2");
    assert_eq!(request["descending"], true);

    app.busy = false;
    app.active_request = None;
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let pos = probe.grid_text("Column 2").center();
    probe.right_click(&mut app, Tab::Data, pos);
    let pos = probe.modal_text("Column Properties").center();
    probe.click(&mut app, Tab::Data, pos);
    let properties = [
        "Formula",
        "Notes",
        "Tags",
        "Range Check",
        "List Check",
        "Missing Value Codes",
        "Value Labels",
        "Value Scores",
        "Value Order",
        "Value Colors",
        "Color Gradient",
        "Forced Values",
        "Axis",
        "Units",
        "Response Limits",
        "Design Role",
        "Coding",
        "Mixture",
        "Factor Changes",
        "Detection Limits",
        "Spec Limits",
        "Control Limits",
        "Process Screening",
        "Sigma",
        "Process Capability Distribution",
        "MSA",
        "Distribution",
        "Time Frequency",
    ];
    for pair in properties.windows(2) {
        assert!(
            probe.modal_text(pair[0]).top() < probe.modal_text(pair[1]).top(),
            "{} before {}",
            pair[0],
            pair[1]
        );
    }
    probe.capture("column-header-properties-menu.png");
    let pos = probe.modal_text("Notes").center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "column_menu");
    assert_eq!(request["action"], "read");
    assert_eq!(request["columns"], native!(["Column 2"]));
    let dialog = app.column_dialog.as_mut().unwrap();
    assert_eq!(dialog.kind, "info");
    dialog.receive(&native!({
        "action":"read", "table_generation":app.snapshot.table_generation,
        "columns":[{
            "name":"Column 2", "data_type":"Numeric", "modeling":"Continuous",
            "units":"", "notes":"", "lsl":null, "usl":null, "target":null,
            "attributes":{"format":""}
        }]
    }));
    assert!(dialog.property_panels[0]);
}

#[test]
fn row_context_deletes_selection_and_remaps_active_cell_without_losing_save_path() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 2, 5);
    app.snapshot.page.states[1] = "S".into();
    app.snapshot.page.states[3] = "S".into();
    app.snapshot.rows_panel.selected = 2;
    app.saved_path = Some("existing.qf".into());
    app.select_cell(5, 1);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let pos = probe.grid_text("2").center();
    for pressed in [true, false] {
        probe.draw(
            &mut app,
            Tab::Data,
            vec![
                egui::Event::PointerMoved(pos),
                egui::Event::PointerButton {
                    pos,
                    button: egui::PointerButton::Secondary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                },
            ],
        );
    }
    probe.draw(&mut app, Tab::Data, vec![]);
    probe.capture("row-delete-menu.png");
    let pos = probe.text(t("Delete Selected Rows", "删除选定行")).center();
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request, native!({"op":"delete_rows","row":2}));
    let mut snapshot = app.snapshot.clone();
    snapshot.page.rows.truncate(3);
    snapshot.page.states = vec![String::new(); 3];
    snapshot.page.total = 3;
    snapshot.rows_panel.rows = 3;
    snapshot.rows_panel.selected = 0;
    replies
        .send(crate::engine::Event {
            op: "delete_rows".into(),
            result: Ok(Reply {
                ok: true,
                message: String::new(),
                error: String::new(),
                snapshot: Some(snapshot),
                data: Some(native!({"deleted_rows":[2,4]})),
            }),
        })
        .unwrap();
    app.receive(&probe.ctx);
    assert_eq!(app.selected_cell, Some((3, 1)));
    assert_eq!(app.saved_path.as_deref(), Some("existing.qf"));
    assert!(app.dirty);
    probe.draw(&mut app, Tab::Data, vec![]);
    probe.capture("deleted-rows.png");
}

impl Probe {
    fn drag(&mut self, app: &mut Workbench, view: Tab, start: egui::Pos2, end: egui::Pos2) {
        for (pos, pressed) in [
            (start, Some(true)),
            (start.lerp(end, 0.5), None),
            (end, None),
            (end, Some(false)),
        ] {
            let mut events = vec![egui::Event::PointerMoved(pos)];
            if let Some(pressed) = pressed {
                events.push(egui::Event::PointerButton {
                    pos,
                    button: egui::PointerButton::Primary,
                    pressed,
                    modifiers: egui::Modifiers::NONE,
                });
            }
            self.draw(app, view, events);
        }
        self.draw(app, view, vec![]);
    }
    fn settle(&mut self, app: &mut Workbench) {
        let started = std::time::Instant::now();
        while app.loading() || app.busy || !app.pending.is_empty() {
            app.receive(&self.ctx);
            assert!(app.error.is_empty(), "{}", app.error);
            assert!(
                started.elapsed() < Duration::from_secs(120),
                "Julia timed out"
            );
            std::thread::sleep(Duration::from_millis(10));
        }
    }
}

#[test]
fn click_blank_row_requests_immediate_growth_and_drag_headers_selects_ranges() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    let mut probe = Probe::new(&mut app);
    grid_fixture(&mut app, 8, 5);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let r4 = probe.grid_text("4").center();
    let r5 = probe.grid_text("5").center();
    let pos = egui::pos2(
        probe.grid_text("Column 2").center().x,
        r5.y + 3.0 * (r5.y - r4.y),
    );
    probe.click(&mut app, Tab::Data, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "ensure_rows");
    assert_eq!(request["count"], 8);
    let mut snapshot = app.snapshot.clone();
    snapshot.page.rows.resize(8, vec![String::new(); 8]);
    snapshot.page.states.resize(8, String::new());
    snapshot.page.total = 8;
    snapshot.rows_panel.rows = 8;
    replies
        .send(crate::engine::Event {
            op: "ensure_rows".into(),
            result: Ok(Reply {
                ok: true,
                message: String::new(),
                error: String::new(),
                snapshot: Some(snapshot),
                data: None,
            }),
        })
        .unwrap();
    app.receive(&probe.ctx);
    assert_eq!(app.selected_cell, Some((8, 1)));
    assert!(app.dirty);
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let first = probe.grid_text("2").center();
    let last = probe.grid_text("6").center();
    probe.drag(&mut app, Tab::Data, first, last);
    let request = requests.try_recv().unwrap();
    assert_eq!(
        request,
        native!({"op":"select_row_range","first":2,"last":6,"mode":"replace"})
    );
    assert!(requests.try_recv().is_err(), "A drag must submit only once");
    app.busy = false;
    app.active_request = None;
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let first = probe.grid_text("Column 6").center();
    let last = probe.grid_text("Column 2").center();
    probe.drag(&mut app, Tab::Data, first, last);
    assert_eq!(
        app.selected_columns,
        (2..=6).map(|i| format!("Column {i}")).collect()
    );
    assert!(requests.try_recv().is_err());
    probe.capture("column-drag-selection.png");
}

#[test]
fn custom_design_opens_from_home_and_continues_without_a_data_table() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    let pos = probe.text("Custom Design").center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.design_open);
    assert!(!app.snapshot.loaded);
    assert!(
        app.window_entries()
            .iter()
            .any(|e| e.target == Target::Design)
    );
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    probe.capture("custom-design-initial-en.png");
    let pos = probe.text("Add Factor").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.text("Continuous").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.text("Continue").center();
    probe.click(&mut app, Tab::Design, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "custom_design_spec");
    assert_eq!(request["factors"][0]["name"], "X1");
    assert_eq!(request["terms"], native!([[0], [1]]));
    assert_eq!(request["responses"][0]["name"], "Y");
    app.busy = false;
    app.custom_design.receive(
        "custom_design_spec",
        native!({"minimum_runs":2,"recommended_runs":4}),
    );
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    probe.capture("custom-design-model-en.png");
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    probe.text("定制设计");
    probe.capture("custom-design-model-zh.png");
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_click_grow_drag_select_and_custom_design_make_table() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    app.new_table();
    probe.settle(&mut app);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let header = probe.grid_text("Column 1").center();
    // Header is 30 points, data rows are 25 points at the default scale.
    let pos = egui::pos2(header.x, header.y + 15.0 + 7.5 * 25.0);
    probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 8);
    assert_eq!(app.selected_cell, Some((8, 0)));
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    let first = probe.grid_text("2").center();
    let last = probe.grid_text("6").center();
    probe.drag(&mut app, Tab::Data, first, last);
    probe.settle(&mut app);
    assert_eq!(app.snapshot.rows_panel.selected, 5);
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    probe.capture("row-drag-selection.png");
    app.submit(native!({"op":"save","path":probe.config_dir.join("keep.qf")}));
    probe.settle(&mut app);
    let generation = app.snapshot.table_generation;
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    let pos = probe.text("Add Factor").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.text("Continuous").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.text("Continue").center();
    probe.click(&mut app, Tab::Design, pos);
    probe.settle(&mut app);
    assert_eq!(app.custom_design.stage, 1);
    assert_eq!(app.custom_design.minimum_runs, 2);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    // Use the button (last occurrence), rather than its matching section heading.
    let pos = probe
        .output
        .shapes
        .iter()
        .filter_map(|s| match &s.shape {
            egui::Shape::Text(text) if text.galley.text() == "Make Design" => {
                Some(text.galley.rect.translate(text.pos.to_vec2()).center())
            }
            _ => None,
        })
        .last()
        .unwrap();
    probe.click(&mut app, Tab::Design, pos);
    probe.settle(&mut app);
    assert_eq!(app.custom_design.stage, 2);
    assert_eq!(app.snapshot.table_generation, generation);
    let preview = app.custom_design.preview.as_ref().unwrap();
    assert_eq!(preview["runs"], 4);
    assert_eq!(preview["diagnostics"]["d_efficiency"], 100.0);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    probe.capture("custom-design-result.png");
    for label in ["Responses", "Factors", "Model"] {
        let pos = probe.text(label).center();
        probe.click(&mut app, Tab::Design, pos);
        for _ in 0..3 {
            probe.draw(&mut app, Tab::Design, vec![]);
        }
    }
    for label in [
        "Power Analysis",
        "Prediction Variance Profile",
        "Fraction of Design Space Plot",
    ] {
        let pos = probe.text(label).center();
        probe.click(&mut app, Tab::Design, pos);
        for _ in 0..3 {
            probe.draw(&mut app, Tab::Design, vec![]);
        }
    }
    probe.capture("custom-design-evaluation.png");

    // Scroll far enough to reach the output panel at the recorded window height.
    probe.draw(
        &mut app,
        Tab::Design,
        vec![
            egui::Event::PointerMoved(egui::pos2(600.0, 800.0)),
            egui::Event::MouseWheel {
                unit: egui::MouseWheelUnit::Point,
                delta: egui::vec2(0.0, -700.0),
                modifiers: egui::Modifiers::NONE,
            },
        ],
    );
    for _ in 0..8 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    let pos = probe.text("Make Table").center();
    probe.click(&mut app, Tab::Design, pos);
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 4);
    assert_eq!(app.snapshot.columns.len(), 3);
    assert!(app.dirty);
    assert!(app.saved_path.is_none());
    assert!(app.data_open);
    app.submit(native!({"op":"save","path":probe.config_dir.join("custom.qf")}));
    probe.settle(&mut app);
    app.submit(native!({"op":"open","path":probe.config_dir.join("custom.qf")}));
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 4);
    assert!(
        app.snapshot
            .table_scripts
            .iter()
            .any(|s| s.name == "DOE Dialog")
    );
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Data, vec![]);
    }
    assert!(probe.grid_text("Factors").left() < probe.grid_text("Responses").left());
    probe.capture("custom-design-table-reopened.png");
    drop(app);
    worker.join().unwrap();
}

#[test]
fn making_a_design_table_preserves_unsaved_data_when_cancelled() {
    let (mut app, requests) = app();
    grid_fixture(&mut app, 2, 3);
    app.dirty = true;
    app.saved_path = Some("keep.qf".into());
    app.submit(native!({"op":"custom_design_table","preview_id":1}));
    assert!(app.confirm_replace.is_some());
    assert!(requests.try_recv().is_err());
    app.resolve_replace(ReplaceChoice::Cancel);
    assert!(requests.try_recv().is_err());
    assert_eq!(app.snapshot.page.total, 3);
    assert_eq!(app.saved_path.as_deref(), Some("keep.qf"));
    assert!(app.dirty);
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_custom_complete_constraints_simulation_and_reopen() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let fixture = native!({"definition":{
        "factors":[{"name":"Temperature","kind":"continuous","low":-1,"high":1},{"name":"Time","kind":"continuous","low":-1,"high":1}],
        "responses":[{"name":"Yield","goal":"maximize"}],"terms":[[0,0],[1,0],[0,1]],"alias_terms":[[1,1]],
        "runs":6,"run_choice":"user","center_points":2,"replicates":1,"starts":2,"seed":42,
        "linear_constraints":[{"coefficients":[1,1],"relation":"le","bound":0}]},
        "output":{"simulate_responses":true,"simulation_coefficients":[5,2,3],"simulation_rmse":0,"simulation_seed":71,"run_order":"sort_left_to_right","save_x":true,"include_order":true},
        "specification":{"minimum_runs":3,"recommended_runs":6}});
    assert!(app.custom_design.restore(&fixture));
    app.design_open = true;
    for _ in 0..3 {probe.draw(&mut app, Tab::Design, vec![]);}
    for label in ["Responses","Factors"] {
        let pos=probe.text(label).center();probe.click(&mut app,Tab::Design,pos);
        for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    }
    let pos=probe.text("Define Factor Constraints").center();probe.click(&mut app,Tab::Design,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    probe.capture("custom-constraints-and-runs.png");
    let pos=probe.output.shapes.iter().filter_map(|s|match &s.shape {
        egui::Shape::Text(text) if text.galley.text()=="Make Design" => Some(text.galley.rect.translate(text.pos.to_vec2()).center()),_=>None,
    }).last().unwrap();
    probe.click(&mut app,Tab::Design,pos);probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);
    assert_eq!(app.custom_design.stage,2);
    let preview=app.custom_design.preview.as_ref().unwrap();
    let preview_id=preview["preview_id"].clone();
    assert_eq!(preview["runs"],16);
    let original_rows=preview["rows"].clone();
    for row in preview["rows"].as_array().unwrap() {
        let sum:f64=row.as_array().unwrap().iter().map(|v|v.as_str().unwrap().parse::<f64>().unwrap()).sum();
        assert!(sum<=1e-8);
    }
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    for label in ["Define Factor Constraints","Model"] {
        let pos=probe.text(label).center();probe.click(&mut app,Tab::Design,pos);
        for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    }
    let pos=probe.text("Power Analysis").center();probe.click(&mut app,Tab::Design,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    let pos=probe.text("Apply Changes to Anticipated Coefficients").center();
    probe.click(&mut app,Tab::Design,pos);probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);
    assert_eq!(app.custom_design.preview.as_ref().unwrap()["rows"],original_rows);
    assert_eq!(app.custom_design.preview.as_ref().unwrap()["preview_id"],preview_id);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    let pos=probe.text("Design and Anticipated Responses").center();probe.click(&mut app,Tab::Design,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    let header=probe.text("Anticipated Response");
    probe.replace_text(&mut app,Tab::Design,egui::pos2(header.center().x,header.center().y+25.0),"2");
    let pos=probe.text("Apply Changes to Anticipated Responses").center();probe.click(&mut app,Tab::Design,pos);probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);
    assert_eq!(app.custom_design.preview.as_ref().unwrap()["rows"],original_rows);
    assert!(app.custom_design.preview.as_ref().unwrap()["coefficients"][0].as_f64().unwrap()>1.0);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    probe.capture("custom-power-and-expected-responses.png");
    probe.draw(&mut app,Tab::Design,vec![egui::Event::PointerMoved(egui::pos2(600.0,800.0)),egui::Event::MouseWheel {unit:egui::MouseWheelUnit::Point,delta:egui::vec2(0.0,-1800.0),modifiers:egui::Modifiers::NONE}]);
    for _ in 0..8 {probe.draw(&mut app,Tab::Design,vec![]);}
    probe.capture("custom-simulation-output.png");
    let pos=probe.text("Make Table").center();probe.click(&mut app,Tab::Design,pos);probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);
    assert_eq!(app.snapshot.page.total,16);
    let column_index=|name:&str|app.snapshot.columns.iter().position(|c|c.name==name).unwrap();
    let x=column_index("Temperature");let z=column_index("Time");let y=column_index("Yield");
    for row in &app.snapshot.page.rows {
        let parse=|i:usize|row[i].parse::<f64>().unwrap();
        assert!((parse(y)-(5.0+2.0*parse(x)+3.0*parse(z))).abs()<1e-8);
    }
    let path=probe.config_dir.join("custom-complete.qf");
    app.submit(native!({"op":"save","path":path}));probe.settle(&mut app);
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    let table_generation=app.snapshot.table_generation;
    let rows=app.snapshot.page.rows.clone();
    app.submit(native!({"op":"run_table_script","name":"DOE Dialog"}));probe.settle(&mut app);
    assert!(app.error.is_empty(),"{}",app.error);
    assert_eq!(app.custom_design.stage,1);assert!(app.custom_design.preview.is_none());
    assert_eq!(app.snapshot.table_generation,table_generation);assert_eq!(app.snapshot.page.rows,rows);assert!(!app.dirty);
    let request=app.custom_design.request("custom_design_preview");
    assert_eq!(request["center_points"],2);assert_eq!(request["replicates"],1);assert_eq!(request["linear_constraints"][0]["bound"],"0");
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("custom-complete-table.png");
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx,prefs);
    for _ in 0..3 {probe.draw(&mut app,Tab::Design,vec![]);}
    probe.draw(&mut app,Tab::Design,vec![egui::Event::PointerMoved(egui::pos2(600.0,500.0)),egui::Event::MouseWheel {unit:egui::MouseWheelUnit::Point,delta:egui::vec2(0.0,2000.0),modifiers:egui::Modifiers::NONE}]);
    for _ in 0..8 {probe.draw(&mut app,Tab::Design,vec![]);}
    probe.text("定制设计");probe.capture("custom-restored-zh.png");
    drop(app);worker.join().unwrap();
}

#[test]
fn easy_doe_opens_from_home_and_export_respects_unsaved_table() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Home, vec![]);
    }
    let menus = ["File", "Tables", "DOE", "Analyze", "Graph", "Tools", "View", "Window", "Help"];
    for pair in menus.windows(2) { assert!(probe.text(pair[0]).left() < probe.text(pair[1]).left()); }
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t) if ["Edit", "Rows", "Cols"].contains(&t.galley.text()))));
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    let pos = probe.text("Easy DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.easy_doe_open);
    assert!(!app.snapshot.loaded);
    assert!(
        app.window_entries()
            .iter()
            .any(|e| e.target == Target::EasyDoe)
    );
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    probe.capture("easy-doe-definition-en.png");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "easy_doe_spec");
    assert_eq!(request["factors"][0]["name"], "X1");
    app.busy = false;
    app.active_request = None;
    grid_fixture(&mut app, 2, 3);
    app.dirty = true;
    app.saved_path = Some("keep.qf".into());
    app.submit(native!({"op":"easy_doe_export","preview_id":1}));
    assert!(app.confirm_replace.is_some());
    assert!(requests.try_recv().is_err());
    app.resolve_replace(ReplaceChoice::Cancel);
    assert!(requests.try_recv().is_err());
    assert_eq!(app.snapshot.page.total, 3);
    assert_eq!(app.saved_path.as_deref(), Some("keep.qf"));
}

#[test]
fn easy_guided_choices_history_flexible_mode_and_small_window() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    probe.size = [1386, 1377];
    app.show_view(Tab::EasyDoe);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    probe.size = [2558, 1374];
    app.snapshot.recent_files = vec!["examples/sample.csv".into()];
    app.script_open = true;
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    probe.capture("home-menu-zh.png");
    probe.size = [1138, 1230];
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t) if t.galley.text() == "响应表")));
    probe.capture("easy-initial-zh.png");
    // Each factor tip expands without changing the definition or the other tips.
    let tip = probe.text("显示提示").center();
    probe.click(&mut app, Tab::EasyDoe, tip);
    let example = "例如，因子“温度”的范围在 30 到 50 之间。对于每次试验，该因子的最佳水平由 QingFeng 确定。";
    let expanded = probe.text(example).center();
    probe.text("显示提示");
    assert!(requests.try_recv().is_err());
    probe.click(&mut app, Tab::EasyDoe, expanded);
    probe.size = [1386, 1377];
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("响应").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.capture("easy-guided-zh.png");
    assert!(probe.text("限值").left() > probe.text("目标").right());
    assert!(probe.text("响应表").bottom() < probe.text("因子表").top());
    for label in ["添加具有“匹配目标值”目标的响应", "添加具有“最小化”目标的响应", "添加不带目标的响应",
        "添加离散数值因子", "添加分类因子"] {
        let pos = probe.text(label).center();
        probe.click(&mut app, Tab::EasyDoe, pos);
    }
    // Undo/redo the response addition using the real toolbar hit targets.
    let plus = probe.text("+").center();
    probe.click(&mut app, Tab::EasyDoe, plus + egui::vec2(36.0, 0.0));
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t) if t.galley.text() == "Y4")));
    probe.click(&mut app, Tab::EasyDoe, plus + egui::vec2(72.0, 0.0));
    probe.text("Y4");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["responses"].as_array().unwrap().len(), 4);
    for (i, goal) in ["maximize", "match_target", "minimize", "none"].into_iter().enumerate() {
        assert_eq!(request["responses"][i]["goal"], goal);
    }
    assert_eq!(request["factors"][1]["kind"], "discrete_numeric");
    assert_eq!(request["factors"][2]["kind"], "categorical");
    app.busy = false;
    app.active_request = None;
    let pos = probe.text("灵活模式").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.text("Y4");
    probe.text("X3");
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t) if t.galley.text() == "添加连续因子")));
    probe.capture("easy-flexible-zh.png");
    probe.size = [900, 760];
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    assert!(probe.text("▶").bottom() < 760.0);
    let pos = probe.text("引导模式").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    assert!(probe.text("▶").bottom() < 760.0);
    // Scroll the definition without moving its navigation outside the window.
    for _ in 0..6 {
        probe.draw(&mut app, Tab::EasyDoe, vec![egui::Event::PointerMoved(egui::pos2(600.0, 550.0)),
            egui::Event::MouseWheel { unit: egui::MouseWheelUnit::Point, delta: egui::vec2(0.0, -300.0), modifiers: egui::Modifiers::NONE }]);
    }
    for _ in 0..12 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.text("X3");
    probe.capture("easy-guided-small-scrolled.png");
}

#[test]
fn easy_flexible_bulk_add_uses_count_type_and_one_undo_step() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    probe.size = [1386, 1200];
    app.show_view(Tab::EasyDoe);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("灵活模式").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let pos = probe.text("响应").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.capture("flexible-bulk-controls-zh.png");
    let pos = probe.text("类型响应").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let pos = probe.text("最小化").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.text("Y5");
    let plus = probe.text("+").center();
    probe.click(&mut app, Tab::EasyDoe, plus + egui::vec2(36.0, 0.0));
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t) if t.galley.text() == "Y2")));
    probe.click(&mut app, Tab::EasyDoe, plus + egui::vec2(72.0, 0.0));
    probe.text("Y5");
    let menu = probe.text("类型因子");
    probe.replace_text(&mut app, Tab::EasyDoe, egui::pos2(menu.left() - 30.0, menu.center().y), "2");
    let pos = probe.text("类型因子").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let pos = probe.text("分类因子").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.text("X3");
    probe.capture("flexible-bulk-added-zh.png");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["responses"].as_array().unwrap().len(), 5);
    assert_eq!(request["responses"][4]["goal"], "minimize");
    assert_eq!(request["factors"].as_array().unwrap().len(), 3);
    assert_eq!(request["factors"][2]["kind"], "categorical");
    assert_eq!(request["factors"][2]["levels"], native!(["L1", "L2"]));
}

#[test]
fn easy_design_grid_accepts_keyboard_edits_and_retains_rejected_input() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    probe.size = [1138, 860];
    app.show_view(Tab::EasyDoe);
    app.easy_doe.receive("easy_doe_preview", native!({"preview_id":17,
        "columns":["X1"], "rows":[["-1"],["1"]]}));
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("-1").center();
    probe.replace_text(&mut app, Tab::EasyDoe, pos, "0.25");
    assert!(requests.try_recv().is_err());
    // A tab switch cannot discard a draft. Leaving the cell commits it.
    let pos = probe.text("Definition").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    assert_eq!(app.easy_doe.stage, 2);
    let request = requests.try_recv().unwrap();
    assert_eq!(request, native!({"op":"easy_doe_set_design_cell", "preview_id":17,
        "row":1, "column":"X1", "value":"0.25"}));
    app.easy_doe.receive("easy_doe_set_design_cell", native!({"preview_id":17,
        "preview":{"preview_id":17,"columns":["X1"],"rows":[["0.25"],["1"]]},
        "data":{"preview_id":17,"columns":["Y","X1"],"rows":[["","0.25"],["","1"]],"factors":["X1"],"responses":["Y"]}}));
    app.busy = false;
    app.active_request = None;
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("0.25").center();
    probe.replace_text(&mut app, Tab::EasyDoe, pos, "bad input");
    probe.draw(&mut app, Tab::EasyDoe, vec![egui::Event::Key {
        key: egui::Key::Enter, physical_key: None, pressed: true, repeat: false, modifiers: egui::Modifiers::NONE,
    }]);
    assert_eq!(requests.try_recv().unwrap()["value"], "bad input");
    app.easy_doe.receive_failure("easy_doe_set_design_cell");
    app.busy = false;
    app.active_request = None;
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.text("bad input");
    let pos = probe.text("Discard Edits").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.text("0.25");
    let pos = probe.text("0.25").center();
    probe.replace_text(&mut app, Tab::EasyDoe, pos, "0.75");
    probe.draw(&mut app, Tab::EasyDoe, vec![egui::Event::Key {
        key: egui::Key::Escape, physical_key: None, pressed: true, repeat: false, modifiers: egui::Modifiers::NONE,
    }]);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.text("0.25");
    assert!(requests.try_recv().is_err());
    let pos = probe.text("Data Entry").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    assert_eq!(app.easy_doe.stage, 3);
    probe.text("0.25");
    assert!(requests.try_recv().is_err());
}

#[test]
fn easy_doe_design_data_grids_and_simulation_controls() {
    let (mut app,requests)=app();
    let mut probe=Probe::new(&mut app);
    probe.size=[1540,1080];
    app.show_view(Tab::EasyDoe);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    app.easy_doe.receive("easy_doe_definition_load",native!({"part":"factors","factors":[
        {"name":"X1","kind":"continuous","low":"-1","high":"1","levels":[]},
        {"name":"X2","kind":"continuous","low":"-1","high":"1","levels":[]}
    ]}));
    app.easy_doe.receive("easy_doe_spec",native!({"models":[
        {"key":"main","parameters":3,"minimum_runs":4,"recommended_runs":8},
        {"key":"partial_interactions","parameters":3,"minimum_runs":5,"recommended_runs":8},
        {"key":"interactions","parameters":4,"minimum_runs":5,"recommended_runs":8},
        {"key":"rsm","parameters":6,"minimum_runs":7,"recommended_runs":12}
    ]}));
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    probe.capture("model-expanded-zh.png");
    let menus=["文件(F)","编辑(E)","表(T)","行(R)","列(C)","实验设计(D)","分析(A)","图形(G)","工具(O)","视图(V)","窗口(W)","帮助(H)"];
    for pair in menus.windows(2){assert!(probe.text(pair[0]).left()<probe.text(pair[1]).left());}
    probe.text("视图(V)");
    let rows=native!([["-1","-1"],["-1","-1"],["1","-1"],["1","-1"],["-1","1"],["1","1"],["-1","1"],["1","1"]]);
    app.easy_doe.receive("easy_doe_preview",native!({"preview_id":1,"columns":["X1","X2"],"rows":rows}));
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    probe.capture("design-grid-zh.png");
    assert!(probe.text("X1").top()<200.0);
    assert!(probe.text("导出数据").top()>750.0);
    assert!(probe.text("导出数据").bottom()<1000.0);
    // Actual grid corner menu exposes row navigation.
    let triangle=probe.output.shapes.iter().filter_map(|s|match &s.shape{
        egui::Shape::Text(t)if t.galley.text()=="▼"=>Some(t.galley.rect.translate(t.pos.to_vec2()).center()),_=>None
    }).max_by(|a,b|a.y.total_cmp(&b.y)).unwrap();
    probe.click(&mut app,Tab::EasyDoe,triangle);
    let pos=probe.text("转至行...").center();probe.click(&mut app,Tab::EasyDoe,pos);
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    probe.text("行号");
    let pos=probe.text("转至").center();probe.click(&mut app,Tab::EasyDoe,pos);
    let data_rows:Vec<Value>=rows.as_array().unwrap().iter().map(|r|native!(["",r[0],r[1]])).collect();
    app.easy_doe.receive("easy_doe_data",native!({"preview_id":1,"columns":["Y","X1","X2"],"rows":data_rows,
        "responses":["Y"],"factors":["X1","X2"],"simulation":{"terms":["Intercept","X1","X2"],
            "coefficients":{"Y":[0,0,0]},"sigma":1,"seed":37}}));
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    probe.capture("data-entry-simulation-zh.png");
    assert!(probe.text("Y").left()<probe.text("X1").left());
    assert!(probe.text("X2").right()<probe.text("模拟面板").left());
    assert!((probe.text("Y").center().y-probe.text("X1").center().y).abs()<2.0);
    assert!(probe.text("因子图").top()>probe.text("加载响应").bottom());
    let pos=probe.text("模拟响应").center();probe.click(&mut app,Tab::EasyDoe,pos);
    let request=requests.try_recv().unwrap();assert_eq!(request["op"],"easy_doe_simulate");
    assert_eq!(request["coefficients"]["Y"],native!(["0","0","0"]));assert_eq!(request["overwrite"],native!(false));
    app.busy=false;app.active_request=None;
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    let pos=probe.text("▼ 隐藏模拟面板").center();probe.click(&mut app,Tab::EasyDoe,pos);
    for _ in 0..3{probe.draw(&mut app,Tab::EasyDoe,vec![]);}
    probe.text("▶ 显示模拟面板");
    probe.capture("data-entry-panel-hidden-zh.png");
    assert!(requests.try_recv().is_err());
}

#[test]
fn easy_tips_collapse_independently_and_model_rows_keep_their_run_counts() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    probe.size = [1386, 1200];
    app.show_view(Tab::EasyDoe);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("响应").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let tips = [
        "若您想在给定水平或超过该水平之上尽可能地增大响应，则选择“最大化”。",
        "若您想在给定范围内达到响应的某个水平，则选择“匹配目标”。",
        "若您想在给定水平或低于该水平之下尽可能地减小响应，则选择“最小化”。",
        "若您的响应没有目标，则选择“无”。",
    ];
    // Both the arrow and the text are clickable; other tips retain their state.
    let tip = probe.text(tips[0]);
    probe.click(&mut app, Tab::EasyDoe, egui::pos2(tip.left() - 10.0, tip.top() + 9.0));
    probe.text("显示提示");
    probe.text(tips[1]);
    let pos = probe.text("显示提示").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.text(tips[0]);
    for tip in tips {
        let pos = probe.text(tip).center();
        probe.click(&mut app, Tab::EasyDoe, pos);
    }
    probe.capture("response-tips-collapsed-zh.png");
    assert!(requests.try_recv().is_err(), "Toggling help must not change the design");
    let heading = probe.text("响应").top();
    assert!(!probe.output.shapes.iter().any(|s| matches!(&s.shape, egui::Shape::Text(t)
        if t.galley.text() == "▼" && t.pos.y < heading)), "No Start Over menu beside mode controls");
    app.easy_doe.receive("easy_doe_spec", native!({"models":[
        {"key":"main","minimum_runs":5,"recommended_runs":8,"parameters":4},
        {"key":"partial_interactions","minimum_runs":5,"recommended_runs":10,"parameters":4},
        {"key":"interactions","minimum_runs":8,"recommended_runs":8,"parameters":7},
        {"key":"rsm","minimum_runs":11,"recommended_runs":12,"parameters":10}
    ]}));
    probe.size = [900, 760];
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    probe.capture("model-options-zh.png");
    let labels = ["主效应（筛选因子）", "带一些双因子交互作用的主效应", "所有二因子交互作用",
        "全部主效应、双因子交互作用和二次项（响应曲面设计）"];
    for pair in labels.windows(2) { assert!(probe.text(pair[0]).top() < probe.text(pair[1]).top()); }
    let eight = probe.text("8");
    assert!(eight.left() > probe.text(labels[0]).right());
    assert!((eight.center().x - probe.text("12").center().x).abs() < 2.0);
    probe.drag(&mut app, Tab::EasyDoe, eight.center(), eight.center() + egui::vec2(15.0, 0.0));
    let next = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, next);
    let first = requests.try_recv().unwrap();
    assert_eq!(first["model"], "main");
    assert!(first["runs"].as_u64().unwrap() > 8);
    app.busy = false;
    app.active_request = None;
    for label in [labels[2], labels[0], labels[1]] {
        for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
        let pos = probe.text(label).center();
        probe.click(&mut app, Tab::EasyDoe, pos);
        let next = probe.text("▶").center();
        probe.click(&mut app, Tab::EasyDoe, next);
        let request = requests.try_recv().unwrap();
        if label == labels[2] {
            assert_eq!(request["model"], "interactions");
            assert_eq!(request["runs"], 8);
        } else if label == labels[1] {
            assert_eq!(request["model"], "partial_interactions");
            assert_eq!(request["runs"], 10);
        } else {
            assert_eq!(request["model"], "main");
            assert_eq!(request["runs"], first["runs"]);
        }
        app.busy = false;
        app.active_request = None;
    }
}

#[test]
fn easy_definition_menus_open_five_file_actions_and_model_tab_submits() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    probe.size = [1386, 1200];
    grid_fixture(&mut app, 2, 3);
    app.dirty = true;
    app.show_view(Tab::EasyDoe);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("Responses").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("Flexible Mode").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let choices = [
        ("Save Responses", "easy_doe_definition_save", "responses"),
        ("Load Responses", "easy_doe_definition_load", "responses"),
        ("Save Factors", "easy_doe_definition_save", "factors"),
        ("Load Factors", "easy_doe_definition_load", "factors"),
        ("Load Design", "easy_doe_load_design", "design"),
    ];
    for table in ["Response Table", "Factor Table"] {
        for (label, op, part) in choices {
            for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
            let y = probe.text(table).center().y;
            let pos = probe.output.shapes.iter().find_map(|shape| match &shape.shape {
                egui::Shape::Text(text) if text.galley.text() == "▼" => {
                    let rect = text.galley.rect.translate(text.pos.to_vec2());
                    ((rect.center().y-y).abs() < 15.0).then_some(rect.center())
                }
                _ => None,
            }).unwrap();
            probe.click(&mut app, Tab::EasyDoe, pos);
            for (title, _, _) in choices { probe.text(title); }
            if table == "Response Table" && part == "design" { probe.capture("definition-menu.png"); }
            let pos = probe.text(label).center();
            probe.click(&mut app, Tab::EasyDoe, pos);
            for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
            assert!(app.picker.is_some());
            let frozen = app.picker_easy.as_ref().unwrap();
            assert_eq!(frozen["op"], op);
            assert_eq!(frozen["part"], part);
            assert_eq!(app.picker.as_ref().unwrap().save, op == "easy_doe_definition_save");
            if table == "Factor Table" && label == "Save Responses" {
                // Accepting a save must send the Easy DOE request, not save the active table.
                let pos = probe.text("Save").center();
                probe.click(&mut app, Tab::EasyDoe, pos);
                let sent = requests.try_recv().unwrap();
                assert_eq!(sent["op"], op);
                assert_eq!(sent["part"], part);
                assert!(sent["path"].as_str().unwrap().ends_with("responses.qf"));
                app.busy = false;
                app.active_request = None;
            } else {
                let pos = probe.text("Cancel").center();
                probe.click(&mut app, Tab::EasyDoe, pos);
                assert!(requests.try_recv().is_err());
            }
            assert!(app.picker.is_none() && app.picker_easy.is_none());
            assert!(app.dirty);
            assert_eq!(app.snapshot.page.total, 3);
        }
    }
    for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
    let pos = probe.text("Model").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "easy_doe_spec");
    assert_eq!(request["factors"][0]["name"], "X1");
}

#[test]
fn augment_menu_opens_file_picker_and_cancellation_preserves_data() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(probe.text("Custom Design").top() < probe.text("Augment Design").top());
    assert!(probe.text("Augment Design").top() < probe.text("Easy DOE").top());
    let pos = probe.text("Augment Design").center();
    probe.click(&mut app, Tab::Home, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    probe.text("Augment Design — Open Data File");
    assert!(app.picker.is_some() && app.picker_augment);
    assert!(!app.augment_open && !app.snapshot.loaded);
    probe.capture("augment-open-file.png");
    let pos = probe.text("Cancel").center();
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.picker.is_none());
    assert!(requests.try_recv().is_err());
    grid_fixture(&mut app, 2, 3);
    app.dirty = true;
    app.saved_path = Some("keep.qf".into());
    for request in [native!({"op":"augment_design_open","path":"design.csv"}),
                    native!({"op":"augment_design_table","source_id":1,"preview_id":1})] {
        app.submit(request);
        assert!(app.confirm_replace.is_some());
        assert!(requests.try_recv().is_err());
        app.resolve_replace(ReplaceChoice::Cancel);
        assert!(app.dirty);
        assert_eq!(app.snapshot.page.total, 3);
        assert_eq!(app.saved_path.as_deref(), Some("keep.qf"));
    }
}

#[test]
#[ignore = "requires the real embedded Julia runtime; run in its own process"]
fn real_julia_easy_partial_files_and_native_replies() {
    let (engine, worker) = Engine::start();
    let call = |request: Value| -> Value {
        engine.submit(request).unwrap();
        let event = engine.events.recv_timeout(Duration::from_secs(120)).unwrap();
        let reply = event.result.unwrap();
        assert!(reply.ok, "{}: {}", event.op, reply.error);
        reply.data.unwrap_or_default()
    };
    call(native!({"op":"init"}));
    let responses = native!([{"name":"Y", "goal":"maximize", "units":"kg"}]);
    let factors = native!([
        {"name":"X1", "kind":"continuous", "low":"-1", "high":"1"},
        {"name":"X2", "kind":"continuous", "low":"-1", "high":"1"}
    ]);
    let mut easy = crate::easy_doe::EasyDoe::default();
    let preview = call(native!({"op":"easy_doe_preview", "model":"partial_interactions",
        "responses":responses, "factors":factors, "runs":12, "starts":2, "seed":37}));
    let id = preview["preview_id"].clone();
    let data = call(native!({"op":"easy_doe_data", "preview_id":id}));
    for (i,row) in data["rows"].as_array().unwrap().iter().enumerate() {
        let x1: f64 = row[1].as_str().unwrap().parse().unwrap();
        let x2: f64 = row[2].as_str().unwrap().parse().unwrap();
        let y = 10.0 + 2.0*x1 - 3.0*x2 + 8.0*x1*x2 + 0.01*(i as f64).sin();
        call(native!({"op":"easy_doe_set_cell", "preview_id":id, "row":i+1,
            "column":"Y", "value":y.to_string()}));
    }
    let analysis = call(native!({"op":"easy_doe_analyze", "preview_id":id, "response":"Y"}));
    assert_eq!(analysis["selection"][1]["term"], "X1*X2");
    let prediction = call(native!({"op":"easy_doe_predict", "preview_id":id, "response":"Y",
        "settings":{"X1":"1", "X2":"1"}}));
    assert!((prediction["prediction"].as_f64().unwrap()-17.0).abs() < 0.03);
    let dir = std::env::temp_dir().join(format!("qingfeng-native-easy-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    for part in ["responses", "factors"] {
        let path = dir.join(format!("{part}.qf"));
        call(native!({"op":"easy_doe_definition_save", "part":part, "path":path,
            "responses":responses, "factors":factors}));
        let loaded = call(native!({"op":"easy_doe_definition_load", "part":part, "path":path,
            "responses":responses, "factors":factors}));
        assert_eq!(loaded[part], if part == "responses" { responses.clone() } else { factors.clone() });
        easy.receive("easy_doe_definition_load", loaded);
        assert_eq!(easy.stage, 0);
    }
    call(native!({"op":"easy_doe_export", "preview_id":id}));
    let path = dir.join("design.qf");
    call(native!({"op":"save", "path":path}));
    let loaded = call(native!({"op":"easy_doe_load_design", "path":path}));
    assert_eq!(loaded["preview"]["rows"], preview["rows"]);
    assert_eq!(loaded["definition"]["interaction_method"]["selection"], "forward_bic");
    let new_id = loaded["preview"]["preview_id"].clone();
    easy.receive("easy_doe_load_design", loaded);
    assert_eq!(easy.stage, 3);
    let after = call(native!({"op":"easy_doe_analyze", "preview_id":new_id, "response":"Y"}));
    assert_eq!(analysis["estimates"], after["estimates"]);
    drop(engine);
    worker.join().unwrap();
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_augment_file_to_appended_table() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let path = probe.config_dir.join("design.csv");
    std::fs::write(&path, "X,Y\n-1,10\n1,12\n").unwrap();
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    let pos = probe.text("Augment Design").center();
    probe.click(&mut app, Tab::Home, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    probe.ctx.memory_mut(|m| m.request_focus(egui::Id::new("file_picker_path")));
    probe.draw(&mut app, Tab::Home, vec![egui::Event::Text(path.to_string_lossy().into_owned())]);
    // The toolbar also has an Open button; activate the picker button.
    let pos = probe.output.shapes.iter().filter_map(|s| match &s.shape {
        egui::Shape::Text(text) if text.galley.text().trim() == "Open" => Some(text.galley.rect.translate(text.pos.to_vec2()).center()),
        _ => None,
    }).last().unwrap();
    probe.click(&mut app, Tab::Home, pos);
    probe.settle(&mut app);
    assert!(app.augment_open && app.data_open);
    assert_eq!(app.snapshot.page.total, 2);
    assert!(!app.dirty);
    assert!(app.window_entries().iter().any(|e| e.target == Target::Augment));
    for _ in 0..3 { probe.draw(&mut app, Tab::Augment, vec![]); }
    let pos = probe.text("Retain only").center();
    probe.click(&mut app, Tab::Augment, pos);
    let pos = probe.text("Factor").center();
    probe.click(&mut app, Tab::Augment, pos);
    let pos = probe.text("Retain only").center();
    probe.click(&mut app, Tab::Augment, pos);
    let pos = probe.text("Response").center();
    probe.click(&mut app, Tab::Augment, pos);
    probe.capture("augment-settings.png");
    let pos = probe.text("Make Augmentation").center();
    probe.click(&mut app, Tab::Augment, pos);
    probe.settle(&mut app);
    assert!(app.augment_design.preview.is_some());
    assert_eq!(app.snapshot.page.total, 2);
    for _ in 0..3 { probe.draw(&mut app, Tab::Augment, vec![]); }
    probe.capture("augment-preview.png");
    // Editing the setup revokes the old preview; then exercise I-optimal generation.
    let pos = probe.text("I-optimal").center();
    probe.click(&mut app, Tab::Augment, pos);
    assert!(app.augment_design.preview.is_none());
    let pos = probe.text("Make Augmentation").center();
    probe.click(&mut app, Tab::Augment, pos);
    probe.settle(&mut app);
    for _ in 0..3 { probe.draw(&mut app, Tab::Augment, vec![]); }
    let pos = probe.text("Make Data Table").center();
    probe.click(&mut app, Tab::Augment, pos);
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 6);
    assert!(app.dirty && app.saved_path.is_none());
    let yi = app.snapshot.page.columns.iter().position(|c| c == "Y").unwrap();
    assert_eq!(app.snapshot.page.rows[0][yi].parse::<f64>().unwrap(), 10.0);
    assert_eq!(app.snapshot.page.rows[1][yi].parse::<f64>().unwrap(), 12.0);
    assert!(app.snapshot.page.rows[2..].iter().all(|r| r[yi].is_empty()));
    let native = probe.config_dir.join("augmented.qf");
    app.submit(native!({"op":"save","path":native}));
    probe.settle(&mut app);
    app.submit(native!({"op":"open","path":native}));
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 6);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.capture("augment-table-reopened.png");
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::Augment, vec![]); }
    probe.capture("augment-preview-zh.png");
    drop(app);
    worker.join().unwrap();
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_easy_doe_entry_prediction_and_case() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    app.show_view(Tab::EasyDoe);
    for expected in 1..=3 {
        for _ in 0..3 {
            probe.draw(&mut app, Tab::EasyDoe, vec![]);
        }
        let started = std::time::Instant::now();
        let pos = probe.text(if expected == 1 { "Model" } else { "▶" }).center();
        probe.click(&mut app, Tab::EasyDoe, pos);
        probe.settle(&mut app);
        assert_eq!(app.easy_doe.stage, expected);
        eprintln!("Easy DOE stage {expected}: {:.3}s", started.elapsed().as_secs_f64());
        for _ in 0..3 {
            probe.draw(&mut app, Tab::EasyDoe, vec![]);
        }
        probe.capture(&format!("easy-doe-stage-{expected}.png"));
        if expected == 2 {
            let pos = probe.text("-1.0").center();
            probe.replace_text(&mut app, Tab::EasyDoe, pos, "0.25");
            probe.draw(&mut app, Tab::EasyDoe, vec![egui::Event::Key {
                key: egui::Key::Tab, physical_key: None, pressed: true,
                repeat: false, modifiers: egui::Modifiers::NONE,
            }]);
            probe.settle(&mut app);
            for _ in 0..3 { probe.draw(&mut app, Tab::EasyDoe, vec![]); }
            probe.text("0.25");
            probe.capture("easy-design-edited.png");
        }
    }
    assert!(!app.snapshot.loaded);
    let pos = probe.text("Export Data").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 4);
    let xi = app
        .snapshot
        .page
        .columns
        .iter()
        .position(|s| s == "X1")
        .unwrap();
    let xs: Vec<f64> = app
        .snapshot
        .page
        .rows
        .iter()
        .map(|row| row[xi].parse().unwrap())
        .collect();
    assert!(xs.contains(&0.25), "Factor edit must reach the exported table");
    for (i, x) in xs.iter().enumerate() {
        for _ in 0..3 {
            probe.draw(&mut app, Tab::EasyDoe, vec![]);
        }
        // The first remaining missing-cell hint belongs to the next response.
        let pos = probe.text("·").center();
        probe.click(&mut app, Tab::EasyDoe, pos);
        probe.draw(
            &mut app,
            Tab::EasyDoe,
            vec![egui::Event::Text(
                (10.0 + 2.0 * x + i as f64 * 0.1).to_string(),
            )],
        );
        probe.draw(
            &mut app,
            Tab::EasyDoe,
            vec![egui::Event::Key {
                key: egui::Key::Enter,
                physical_key: None,
                pressed: true,
                repeat: false,
                modifiers: egui::Modifiers::NONE,
            }],
        );
        probe.settle(&mut app);
        probe.draw(
            &mut app,
            Tab::EasyDoe,
            vec![egui::Event::Key {
                key: egui::Key::Enter,
                physical_key: None,
                pressed: false,
                repeat: false,
                modifiers: egui::Modifiers::NONE,
            }],
        );
    }
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    probe.capture("easy-doe-measured-responses.png");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    let pos = probe.text("Analyze Response").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.settle(&mut app);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    probe.capture("easy-doe-analysis.png");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    let pos = probe.text("Predict Response").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    probe.settle(&mut app);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    probe.capture("easy-doe-prediction.png");
    let pos = probe.text("▶").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    let pos = probe.text("Export Data").center();
    probe.click(&mut app, Tab::EasyDoe, pos);
    assert!(app.confirm_replace.is_some());
    app.resolve_replace(ReplaceChoice::Discard);
    probe.settle(&mut app);
    let yi = app
        .snapshot
        .page
        .columns
        .iter()
        .position(|s| s == "Y")
        .unwrap();
    assert!(app.snapshot.page.rows.iter().all(|r| !r[yi].is_empty()));
    let path = probe.config_dir.join("easy.qf");
    app.submit(native!({"op":"save","path":path}));
    probe.settle(&mut app);
    app.submit(native!({"op":"open","path":path}));
    probe.settle(&mut app);
    assert!(app.snapshot.table_scripts.iter().any(|s| s.name == "Fit Y"));
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    app.easy_doe.stage = 6;
    for _ in 0..3 {
        probe.draw(&mut app, Tab::EasyDoe, vec![]);
    }
    probe.capture("easy-doe-report-zh.png");
    if let Some(case) = std::env::var_os("QF_CASE_JMP") {
        app.submit(native!({"op":"open","path":PathBuf::from(case)}));
        probe.settle(&mut app);
        assert_eq!(app.snapshot.page.total, 78);
        assert_eq!(app.snapshot.columns.len(), 99);
        assert_eq!(app.snapshot.table_scripts.len(), 9);
        assert!(!app.snapshot.import_warnings.is_empty());
        for _ in 0..3 {
            probe.draw(&mut app, Tab::Data, vec![]);
        }
        probe.capture("bioprocess-jmp-case.png");
        app.submit(native!({"op":"save","path":probe.config_dir.join("case.qf")}));
        probe.settle(&mut app);
        app.submit(native!({"op":"open","path":probe.config_dir.join("case.qf")}));
        probe.settle(&mut app);
        assert_eq!(app.snapshot.columns.len(), 99);
        assert_eq!(app.snapshot.page.total, 78);
    }
    drop(app);
    worker.join().unwrap();
}

#[test]
fn screening_menu_definition_preview_and_unsaved_protection() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    probe.capture("home-single-native-branding.png");
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Home, pos);
    let pos = probe.text("Definitive Screening").center();
    probe.click(&mut app, Tab::Home, pos);
    let pos = probe.text("Definitive Screening Design").center();
    probe.capture("screening-menu-en.png");
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.screening_open && !app.snapshot.loaded);
    assert!(app.window_entries().iter().any(|e| e.target == Target::Screening));
    for _ in 0..3 { probe.draw(&mut app, Tab::Screening, vec![]); }
    probe.text("Detection Lower");
    probe.text("Categorical");
    probe.capture("screening-definition-en.png");
    let pos = probe.text("Continue").center();
    probe.click(&mut app, Tab::Screening, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "dsd_spec");
    assert_eq!(request["factors"].as_array().unwrap().len(), 5);
    assert_eq!(request["responses"][0]["goal"], "maximize");
    assert_eq!(request["factors"][4]["name"], "X5");
    app.busy = false;
    app.active_request = None;
    app.screening.receive("dsd_spec", native!({"orders":[6,8,12]}));
    for _ in 0..3 { probe.draw(&mut app, Tab::Screening, vec![]); }
    let pos = probe.text("Make Design").center();
    probe.click(&mut app, Tab::Screening, pos);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "dsd_preview");
    assert_eq!(request["order"], 6);
    app.busy = false;
    app.active_request = None;
    app.screening.receive("dsd_preview", native!({"preview_id":7,"runs":13,"rank":6,"parameters":6,"columns":["X1"],"rows":[["0"]]}));
    for _ in 0..3 { probe.draw(&mut app, Tab::Screening, vec![]); }
    let pos = probe.text("Keep the Same").center();
    probe.click(&mut app, Tab::Screening, pos);
    assert!(app.screening.preview.is_none(), "Changing order invalidates the preview");
    grid_fixture(&mut app, 2, 3);
    app.dirty = true;
    app.submit(native!({"op":"dsd_table","preview_id":7}));
    assert!(app.confirm_replace.is_some());
    assert!(requests.try_recv().is_err());
    app.resolve_replace(ReplaceChoice::Cancel);
    assert!(app.dirty);
    assert_eq!(app.snapshot.page.total, 3);
    app.screening.stage = 0;
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::Screening, vec![]); }
    probe.text("确定性筛选设计");
    probe.capture("screening-definition-zh.png");
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    let pos = probe.text("实验设计(D)").center();
    probe.click(&mut app, Tab::Home, pos);
    let labels = ["定制设计", "扩充设计", "轻松实验设计", "确定性筛选", "经典",
        "设计诊断", "消费者研究", "特殊目的", "样本大小分析器"];
    for pair in labels.windows(2) { assert!(probe.text(pair[0]).top() < probe.text(pair[1]).top()); }
    let pos = probe.text("确定性筛选").center();
    probe.click(&mut app, Tab::Home, pos);
    probe.text("确定性筛选设计");
    probe.text("拟合确定性筛选");
    probe.capture("doe-screening-menu-zh.png");
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_screening_design_to_fit() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    app.show_view(Tab::Screening);
    for label in ["Continue", "Make Design", "Make Data Table"] {
        for _ in 0..3 { probe.draw(&mut app, Tab::Screening, vec![]); }
        if label == "Make Data Table" { probe.capture("screening-preview-en.png"); }
        let pos = probe.text(label).center();
        probe.click(&mut app, Tab::Screening, pos);
        probe.settle(&mut app);
    }
    assert!(app.snapshot.loaded && app.data_open && app.dirty);
    assert_eq!(app.snapshot.page.total, 13);
    let xi = app.snapshot.columns.iter().position(|c| c.name == "X1").unwrap();
    let rows = app.snapshot.page.rows.clone();
    for (i, row) in rows.iter().enumerate() {
        let x = row[xi].parse::<f64>().unwrap();
        app.submit(native!({"op":"set_cell","row":i+1,"column":"Y","value":(2.0+3.0*x+0.2*x*x+0.0001*i as f64).to_string()}));
        probe.settle(&mut app);
    }
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("Definitive Screening").center();
    probe.click(&mut app, Tab::Data, pos);
    let pos = probe.text("Fit Definitive Screening").center();
    probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    assert!(app.screening_fit_open);
    for _ in 0..3 { probe.draw(&mut app, Tab::ScreeningFit, vec![]); }
    let pos = probe.text("Add Second-Order Terms by BIC").center();
    probe.click(&mut app, Tab::ScreeningFit, pos);
    let pos = probe.text("Fit Model").center();
    probe.click(&mut app, Tab::ScreeningFit, pos);
    probe.settle(&mut app);
    let result = app.screening_fit.result.as_ref().unwrap();
    assert_eq!(result["n"], 13);
    assert!(result["rmse"].as_f64().unwrap() < 0.002);
    assert!(result["df_error"].as_u64().unwrap() >= 2);
    for _ in 0..3 { probe.draw(&mut app, Tab::ScreeningFit, vec![]); }
    probe.capture("screening-fit-en.png");
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    for _ in 0..3 { probe.draw(&mut app, Tab::ScreeningFit, vec![]); }
    probe.capture("screening-fit-zh.png");
    app.submit(native!({"op":"set_cell","row":1,"column":"Y","value":""}));
    probe.settle(&mut app);
    assert!(app.screening_fit.result.is_none());
    drop(app);
    worker.join().unwrap();
}

#[test]
fn cell_focus_clears_column_selection_and_row_double_click_survives_pending_select() {
    let (engine,requests,replies)=Engine::mock();
    let mut app=Workbench::new(engine,false);requests.try_recv().unwrap();app.ready=true;app.busy=false;
    let mut probe=Probe::new(&mut app);grid_fixture(&mut app,4,25);
    app.selected_columns.insert("Column 1".into());app.selected_column="Column 1".into();
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let header=probe.grid_text("Column 3");let row=probe.grid_text("16");
    probe.click(&mut app,Tab::Data,egui::pos2(header.center().x,row.center().y));
    assert_eq!(app.selected_cell,Some((16,2)));assert!(app.selected_columns.is_empty());
    assert_eq!(app.selected_column,"Column 3");assert!(!app.column_is_selected(2));
    assert!(requests.try_recv().is_err());
    // The first click submits row selection, and the second must still reach
    // the gutter before Julia replies (rather than being lost to disabled UI).
    let pos=probe.grid_text("16").center();probe.double_click(&mut app,Tab::Data,pos);
    assert!(app.row_editor.is_some(), "active={:?} pending={:?} selected={:?} pos={:?}", app.active_request,app.pending,app.selected_cell,pos);
    let request=requests.try_recv().unwrap();assert_eq!(request["op"],"row_state");
    assert_eq!(app.pending.len(),1);assert_eq!(app.pending[0]["op"],"row_editor");
    replies.send(crate::engine::Event {op:"row_state".into(),result:Ok(Reply {ok:true,message:String::new(),error:String::new(),snapshot:Some(app.snapshot.clone()),data:None})}).unwrap();
    app.receive(&probe.ctx);
    let request=requests.try_recv().unwrap();assert_eq!(request["row"].as_u64(),Some(16));
    assert_eq!(request["op"],"row_editor");
}

#[test]
fn filtered_cell_edit_and_copy_use_source_row_ids() {
    let (mut app,_requests)=app();let mut probe=Probe::new(&mut app);grid_fixture(&mut app,2,80);
    let mut view=crate::table_filter::TableFilter::new(&app.snapshot,"Column 1");
    view.receive(&native!({"table_generation":app.snapshot.table_generation,"row_ids":[75,78],"groups":[],
        "page":{"offset":0,"limit":100,"total":2,"rows":[["later","75"],["last","78"]],"states":["","S"]}}));
    view.refresh=false;app.table_filter=Some(view);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.grid_text("last").center();probe.click(&mut app,Tab::Data,pos);
    assert_eq!(app.selected_cell,Some((78,0)));assert!(app.row_is_selected(78));
    app.start_cell_edit(78,0,None);assert_eq!(app.edit.as_ref().unwrap().value,"last");
    app.copy_cell(&probe.ctx);
    assert_eq!(app.display_index(78),Some(1));
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_table_filter_and_row_editor() {
    let (engine,worker)=Engine::start();let mut app=Workbench::new(engine,false);let mut probe=Probe::new(&mut app);
    probe.settle(&mut app);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;app.apply_preferences(&probe.ctx,prefs);
    let root=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..");
    app.open_path(root.join("examples/bioprocess-timing/day14-raw.xlsx").to_string_lossy().into_owned());probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);probe.settle(&mut app);}
    let pos=probe.modal_text("导入").center();probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert_eq!(app.snapshot.page.total,78);
    let pos=probe.grid_text("Block").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    for _ in 0..2 {probe.draw(&mut app,Tab::Data,vec![]);}
    let header=probe.grid_text("Block");
    let pos=egui::pos2(header.center().x+app.column_widths["Block"]/2.0-12.0,header.center().y-8.0);
    probe.click(&mut app,Tab::Data,pos);
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(app.table_filter.is_some());assert_eq!(app.display_page().total,78);
    probe.text("Block (4)");probe.capture("table-filter-block-zh.png");
    let pos=probe.text("Validation").center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert_eq!(app.table_filter.as_ref().unwrap().row_ids,vec![75,76,77,78]);
    assert_eq!(app.snapshot.rows_panel.excluded,0);assert_eq!(app.snapshot.rows_panel.hidden,0);
    probe.capture("table-filter-validation-zh.png");
    let request=app.table_filter.as_mut().unwrap().request(true);app.submit(request);probe.settle(&mut app);
    assert_eq!(app.snapshot.filter_views.len(),1);
    let pos=probe.text("清除").center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    let pos=probe.grid_text("T2").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    for _ in 0..2 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=egui::pos2(probe.grid_text("T2").center().x,probe.grid_text("16").center().y);
    probe.click(&mut app,Tab::Data,pos);
    assert!(app.selected_columns.is_empty());assert_eq!(app.selected_cell,Some((16,4)));
    probe.capture("cell-focus-zh.png");
    let pos=probe.grid_text("16").center();probe.double_click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert_eq!(app.row_editor.as_ref().unwrap().values[1],"16");
    assert_eq!(app.row_editor.as_ref().unwrap().values.len(),20);
    probe.capture("row-editor-16-zh.png");
    let label=probe.modal_text("T2");let pos=egui::pos2(label.right()+75.0,label.center().y);
    probe.replace_text(&mut app,Tab::Data,pos,"bad value");
    let pos=probe.modal_text("应用").center();probe.click(&mut app,Tab::Data,pos);
    let start=std::time::Instant::now();
    while app.loading() || app.busy {app.receive(&probe.ctx);assert!(start.elapsed()<Duration::from_secs(30));std::thread::sleep(Duration::from_millis(10));}
    assert!(!app.error.is_empty());assert_eq!(app.row_editor.as_ref().unwrap().values[4],"bad value");
    assert_eq!(app.snapshot.page.rows[15][4],"1.0");
    app.error.clear();
    for _ in 0..2 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    let label=probe.modal_text("T2");let pos=egui::pos2(label.right()+75.0,label.center().y);
    probe.replace_text(&mut app,Tab::Data,pos,"0.25");
    let pos=probe.modal_text("应用").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert_eq!(app.snapshot.page.rows[15][4],"0.25");
    let pos=probe.modal_text("▶").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert_eq!(app.row_editor.as_ref().unwrap().row,17);
    app.row_editor=None;app.table_filter=None;
    let path=probe.config_dir.join("edited-view.qf");
    app.submit(native!({"op":"save","path":path.to_string_lossy().as_ref()}));probe.settle(&mut app);
    app.open_path(path.to_string_lossy().into_owned());probe.settle(&mut app);
    assert_eq!(app.snapshot.page.rows[15][4],"0.25");assert_eq!(app.snapshot.filter_views.len(),1);
    let saved=app.snapshot.filter_views[0].clone();
    app.table_filter=Some(crate::table_filter::TableFilter::restore(&app.snapshot,&saved));
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert_eq!(app.display_page().total,4);assert_eq!(app.snapshot.rows_panel.excluded,0);
    drop(app);worker.join().unwrap();
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_new_table_clicked_while_the_engine_starts_opens_when_ready() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    // No settle: the toolbar is used before the first reply has been taken.
    for _ in 0..2 { probe.draw(&mut app, Tab::Home, vec![]); }
    assert!(app.loading() && !app.busy);
    let pos = probe.text("New Data Table").center();
    probe.click(&mut app, Tab::Home, pos);
    probe.click(&mut app, Tab::Home, pos);
    assert!(app.loading() && !app.snapshot.loaded);
    assert_eq!(app.pending.len(), 1);
    assert_eq!(app.pending[0]["op"], "new");
    probe.draw(&mut app, Tab::Home, vec![]);
    assert!(probe.output.shapes.iter().any(|s| matches!(&s.shape,
        egui::Shape::Text(text) if text.galley.text().contains("1 queued action"))));
    probe.settle(&mut app);
    assert!(app.ready && app.snapshot.loaded && app.data_open);
    assert_eq!(app.snapshot.columns.len(), 1);
    assert_eq!(app.snapshot.page.total, 0);
    for _ in 0..2 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.grid_text("Column 1");
    drop(app);
    worker.join().unwrap();
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_global_data_filter_from_raw_excel_save_reopen_fit_and_restore() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..");
    app.open_path(root.join("examples/bioprocess-timing/day14-raw.xlsx").to_string_lossy().into_owned());
    probe.settle(&mut app);
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); probe.settle(&mut app); }
    let pos = probe.modal_text("导入").center();
    probe.click(&mut app, Tab::Home, pos); probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 78);
    assert_eq!(app.snapshot.columns.len(), 20);
    let raw = app.snapshot.page.rows.clone();
    let saved = std::env::var_os("QF_DATA_FILTER_OUTPUT").map(PathBuf::from)
        .unwrap_or_else(|| probe.config_dir.join("02_训练与验证划分.qf"));
    // Start from a saved baseline so opening and previewing must keep it clean.
    app.submit(native!({"op":"save","path":saved})); probe.settle(&mut app);
    assert!(!app.dirty);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let pos = probe.text("行(R)").center(); probe.click(&mut app, Tab::Data, pos);
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.capture("data-filter-menu-zh.png");
    let pos = probe.text("数据过滤器").center(); probe.click(&mut app, Tab::Data, pos);
    probe.settle(&mut app);
    assert!(app.data_filter.is_some());
    probe.size = [460, 800];
    for _ in 0..3 { probe.draw_data_filter(&mut app, vec![]); probe.settle(&mut app); }
    probe.capture("data-filter-initial-zh.png");
    probe.click_data_filter(&mut app, "Block");
    probe.click_data_filter(&mut app, "添加");
    probe.text("Block (4)");
    assert!(!app.dirty);
    assert_eq!(app.snapshot.rows_panel.selected, 0);
    // A plain click selects one level; the others are added as Ctrl-click would.
    probe.click_data_filter(&mut app, "0");
    assert_eq!(app.snapshot.rows_panel.selected, 3);
    {
        let filter = app.data_filter.as_mut().unwrap();
        filter.terms[0].values = vec!["v:0".into(), "v:1".into(), "v:2".into()];
        filter.changed();
    }
    probe.redraw_data_filter(&mut app);
    assert_eq!(app.snapshot.rows_panel.selected, 74);
    assert_eq!(app.snapshot.rows_panel.excluded, 0, "Select must not exclude rows");
    probe.click_data_filter(&mut app, "包括");
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.rows_panel.hidden, 0);
    assert_eq!(app.snapshot.page.total, 78);
    assert_eq!(app.snapshot.page.rows, raw, "Filtering must preserve all raw data");
    assert!(app.snapshot.page.states[74..78].iter().all(|state| state.contains('E')));
    assert!(![0, 16, 29].iter().any(|&i| app.snapshot.page.states[i].contains('E')));
    probe.text("74 个匹配行");
    probe.capture("data-filter-training-zh.png");
    app.data_filter.as_mut().unwrap().request_close();
    probe.redraw_data_filter(&mut app);
    assert!(app.data_filter.is_none());
    probe.size = [1800, 1200];
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    probe.capture("data-table-training-zh.png");
    app.submit(native!({"op":"save","path":saved})); probe.settle(&mut app);
    app.submit(native!({"op":"open","path":saved})); probe.settle(&mut app);
    assert!(!app.dirty);
    assert_eq!(app.snapshot.page.total, 78);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.page.rows, raw);
    app.submit(native!({"op":"launch","platform":"FitModel","roles":{"y":["Titer"],"x":["T1","Block"]}}));
    probe.settle(&mut app);
    assert!(app.snapshot.report.ok);
    assert!(app.snapshot.report.nodes.iter().flat_map(|node| &node.rows).any(|row|
        row.first().is_some_and(|value| value == "Observations (or Sum Wgts)")
            && row.get(1).is_some_and(|value| value == "74")), "{}", app.snapshot.report_text);
    let report = app.snapshot.report_text.clone();
    for _ in 0..3 { probe.draw(&mut app, Tab::Report, vec![]); }
    probe.capture("training-membership-fit-zh.png");
    app.open_data_filter(); probe.settle(&mut app);
    assert_eq!(app.snapshot.report_text, report, "Read must preserve report");
    assert!(app.data_filter.as_ref().unwrap().include);
    assert_eq!(app.data_filter.as_ref().unwrap().terms[0].values.len(), 3);
    probe.size = [460, 800];
    for _ in 0..3 { probe.draw_data_filter(&mut app, vec![]); probe.settle(&mut app); }
    probe.capture("data-filter-reopened-zh.png");
    {
        // The restore baseline has no control in the window; it is a script-level option.
        let filter = app.data_filter.as_mut().unwrap();
        filter.restore = true;
        filter.changed();
    }
    probe.redraw_data_filter(&mut app);
    probe.click_data_filter(&mut app, "显示");
    assert_eq!(app.snapshot.rows_panel.hidden, 4);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.page.total, 78, "Show changes hidden flags, not grid membership");
    assert_eq!(app.snapshot.report_text, report, "Hidden flags do not change model membership");
    app.data_filter.as_mut().unwrap().request_close();
    probe.redraw_data_filter(&mut app);
    assert!(app.data_filter.is_none());
    assert_eq!(app.snapshot.rows_panel.hidden, 0, "Close must restore the captured hidden flags");
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.rows_panel.selected, 74);
    assert_eq!(app.snapshot.report_text, report);
    // Leave the exported table at the training split, before the restore demonstration.
    drop(app); worker.join().unwrap();
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_reference_table_filter_script_opens_the_data_filter_window() {
    let (engine, worker) = Engine::start();
    let mut app = Workbench::new(engine, false);
    let mut probe = Probe::new(&mut app);
    probe.settle(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..");
    app.open_path(root.join("examples/bioprocess-timing/author-day14.jmp").to_string_lossy().into_owned());
    probe.settle(&mut app);
    assert_eq!(app.snapshot.page.total, 78);
    app.submit(native!({"op":"run_table_script","name":"Data Filter:  - Validation"}));
    probe.settle(&mut app);
    assert!(app.error.is_empty(), "{}", app.error);
    let filter = app.data_filter.as_ref().expect("the script opens the filter window");
    assert!(filter.select && filter.show && filter.include);
    assert_eq!((filter.terms[0].low, filter.terms[0].high), (Some(14.0), Some(14.0)));
    assert_eq!(filter.terms[1].values.len(), 3);
    assert_eq!(app.snapshot.rows_panel.selected, 74);
    assert_eq!(app.snapshot.rows_panel.excluded, 4);
    assert_eq!(app.snapshot.rows_panel.hidden, 4);
    probe.size = [320, 600];
    probe.redraw_data_filter(&mut app);
    probe.text("74 matching rows");
    probe.text("Block (4)");
    probe.capture("data-filter-reference-en.png");
    probe.click_data_filter_at(&mut app, egui::pos2(20.0, 20.0));
    probe.text("Grouped by AND");
    probe.capture("data-filter-reference-menu-en.png");
    probe.click_data_filter(&mut app, "Show Counts");
    assert!(!app.data_filter.as_ref().unwrap().show_counts);
    assert_eq!(app.snapshot.data_filter["show_counts"], false);
    assert_eq!(app.snapshot.rows_panel.selected, 74);
    // Plain click replaces the selection of the column.
    probe.click_data_filter(&mut app, "Validation");
    assert_eq!(app.data_filter.as_ref().unwrap().terms[1].values, vec!["v:Validation".to_owned()]);
    assert_eq!(app.snapshot.rows_panel.selected, 4);
    probe.click_data_filter(&mut app, "OR");
    probe.text("Add Filter Columns");
    probe.capture("data-filter-reference-or-en.png");
    let script = app.data_filter.as_ref().unwrap().result.as_ref().unwrap()["script"].as_str().unwrap().to_owned();
    assert!(script.contains("Where(:Block == \"Validation\")"), "{script}");
    drop(app); worker.join().unwrap();
}

#[test]
fn table_statistics_cache_preserves_geometry_report_and_selection_without_requests() {
    let (engine,requests,replies)=Engine::mock();
    let mut app=Workbench::new(engine,false);
    requests.try_recv().unwrap();app.ready=true;app.busy=false;
    let mut probe=Probe::new(&mut app);grid_fixture(&mut app,4,12);
    app.show_stats=true;app.show_graphs=true;app.dirty=false;
    app.snapshot.report_text="Existing report".into();
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let request=requests.try_recv().unwrap();assert_eq!(request["op"],"table_summary");
    let before=probe.grid_text("Column 2");
    let generation=app.snapshot.table_generation;
    replies.send(crate::engine::Event {op:"table_summary".into(),result:Ok(crate::model::Reply {
        ok:true,data:Some(native!({"table_generation":generation,"rows":12,"columns":[
            {"name":"Column 2","kind":"continuous","n":12,"mean":7,"std":1,"median":7,"bars":[]}
        ]})),message:String::new(),error:String::new(),snapshot:None})}).unwrap();
    app.receive(&probe.ctx);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert_eq!(probe.grid_text("Column 2"),before);
    assert!(!app.dirty);assert_eq!(app.snapshot.report_text,"Existing report");
    probe.click(&mut app,Tab::Data,before.center());
    assert!(requests.try_recv().is_err());
    assert_eq!(app.selected_column,"Column 2");
    assert_eq!(probe.grid_text("Column 2"),before);
    app.header_summary.track_selection=true;
    for _ in 0..2 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert_eq!(requests.try_recv().unwrap()["track_selection"],true);
}

#[test]
fn corner_icons_toggle_graphs_and_statistics_independently() {
    let (mut app,requests)=app();let mut probe=Probe::new(&mut app);
    grid_fixture(&mut app,4,12);app.dirty=false;
    app.show_graphs=false;app.show_stats=false;
    app.header_summary.query=app.summary_query();app.header_summary.dirty=false;
    let before=app.snapshot.page.rows.clone();
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    for (statistics,expected_stats,expected_graphs) in [
        (true,true,false),(false,true,true),(true,false,true),(false,false,false),
        (false,false,true),(true,true,true),(false,true,false),(true,false,false),
    ] {
        let controls=probe.corner_controls(&app);
        assert!(!controls.statistics.intersects(controls.graphs));
        assert!(!controls.statistics.intersects(controls.sidebar));
        assert!(!controls.graphs.intersects(controls.sidebar));
        let pos=if statistics {controls.statistics.center()} else {controls.graphs.center()};
        probe.click(&mut app,Tab::Data,pos);
        for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
        assert_eq!((app.show_stats,app.show_graphs),(expected_stats,expected_graphs));
        assert_eq!((app.prefs.show_column_stats,app.prefs.show_header_graphs),(expected_stats,expected_graphs));
        assert!(app.show_table_sidebar);
    }
    let saved:serde_json::Value=serde_json::from_slice(&std::fs::read(app.prefs_path.as_ref().unwrap()).unwrap()).unwrap();
    assert_eq!(saved["show_column_stats"],false);assert_eq!(saved["show_header_graphs"],false);
    assert_eq!(app.snapshot.page.rows,before);assert!(!app.dirty && requests.try_recv().is_err());
    let pos=probe.corner_controls(&app).statistics.center();
    for pressed in [true,false] {
        probe.draw(&mut app,Tab::Data,vec![egui::Event::PointerMoved(pos),egui::Event::PointerButton {
            pos,button:egui::PointerButton::Secondary,pressed,modifiers:egui::Modifiers::NONE,
        }]);
    }
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.text("Show Header Statistics");
    assert!(!app.show_stats && !app.show_graphs && app.show_table_sidebar);
}

#[test]
fn corner_triangle_hides_and_restores_sidebar_without_changing_table_or_widths() {
    let (mut app,requests)=app();let mut probe=Probe::new(&mut app);
    grid_fixture(&mut app,5,20);app.dirty=false;
    app.show_graphs=true;app.show_stats=true;
    app.header_summary.query=app.summary_query();app.header_summary.dirty=false;
    app.column_widths.insert("Column 2".into(),175.0);
    app.select_cell(3,1);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let before=probe.grid_text("Column 1");
    let widths=app.column_widths.clone();let rows=app.snapshot.page.rows.clone();
    let pos=probe.corner_controls(&app).sidebar.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert!(!app.show_table_sidebar);
    assert!(probe.text("Column 1").left()<before.left()-100.0);
    assert_eq!(app.column_widths,widths);assert_eq!(app.selected_cell,Some((3,1)));
    probe.capture("table-sidebar-collapsed.png");
    let pos=probe.corner_controls(&app).sidebar.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    assert!(app.show_table_sidebar);assert_eq!(probe.grid_text("Column 1"),before);
    assert_eq!(app.column_widths,widths);assert_eq!(app.snapshot.page.rows,rows);
    assert!(app.show_stats && app.show_graphs && !app.dirty && requests.try_recv().is_err());
}

#[test]
#[ignore = "requires JULIA_PROJECT and the real embedded Julia runtime"]
fn real_julia_table_statistics_header_and_row_formula_save_reopen() {
    let (engine,worker)=Engine::start();
    let mut app=Workbench::new(engine,false);
    let mut probe=Probe::new(&mut app);probe.settle(&mut app);
    let mut prefs=app.prefs.clone();prefs.locale=crate::i18n::Locale::SimplifiedChinese;
    prefs.show_column_stats=false;prefs.show_header_graphs=false;app.apply_preferences(&probe.ctx,prefs);
    let root=PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..");
    app.open_path(root.join("examples/bioprocess-timing/day14-raw.xlsx").to_string_lossy().into_owned());
    probe.settle(&mut app);
    for _ in 0..3 {probe.draw(&mut app,Tab::Home,vec![]);probe.settle(&mut app);}
    let pos=probe.modal_text("导入").center();probe.click(&mut app,Tab::Home,pos);probe.settle(&mut app);
    app.submit(native!({"op":"cycle_modeling_type","column":"Bioreactor"}));probe.settle(&mut app);
    let path=probe.config_dir.join("table-statistics.qf");
    app.submit(native!({"op":"save","path":path}));probe.settle(&mut app);
    probe.size=[2400,1250];
    for col in &app.snapshot.columns {app.column_widths.insert(col.name.clone(),90.0);}
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.grid_text("Σ").center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(app.show_stats && !app.show_graphs);
    let pos=probe.corner_controls(&app).graphs.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(app.show_stats && app.show_graphs);assert!(!app.dirty);
    assert_eq!(app.header_summary.column("HMW")["n"],75);
    assert_eq!(app.header_summary.column("Block")["ncat"],4);
    assert_eq!(app.header_summary.column("Block")["mode"],"1");
    assert_eq!(app.header_summary.column("Bioreactor")["ncat"],78);
    assert_eq!(app.header_summary.column("Culture Day")["mean"].as_f64(),Some(14.0));
    assert_eq!(app.snapshot.rows_panel.rows,78);
    probe.capture("header-statistics-zh.png");
    // Both controls work independently, and column names stay above the graphs.
    let pos=probe.corner_controls(&app).graphs.center();probe.click(&mut app,Tab::Data,pos);
    assert!(!app.show_graphs && app.show_stats);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    probe.capture("header-statistics-only-zh.png");
    let pos=probe.corner_controls(&app).statistics.center();probe.click(&mut app,Tab::Data,pos);
    assert!(!app.show_stats && !app.show_graphs);
    let pos=probe.corner_controls(&app).graphs.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(!app.show_stats && app.show_graphs);
    probe.capture("header-graphs-only-zh.png");
    let widths=app.column_widths.clone();
    let pos=probe.corner_controls(&app).sidebar.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(!app.show_table_sidebar && app.show_graphs && !app.show_stats && !app.dirty);
    probe.capture("table-sidebar-collapsed-zh.png");
    let pos=probe.corner_controls(&app).sidebar.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert!(app.show_table_sidebar);assert_eq!(app.column_widths,widths);
    let pos=probe.corner_controls(&app).statistics.center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    let start=probe.grid_text("T1").center();let end=probe.grid_text("T2").center();
    probe.drag(&mut app,Tab::Data,start,end);
    assert!(app.selected_columns.contains("T1") && app.selected_columns.contains("T2"));
    let pos=probe.text("行(R)").center();probe.click(&mut app,Tab::Data,pos);
    let pos=probe.text("行统计...").center();probe.click(&mut app,Tab::Data,pos);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    let pos=probe.modal_text("预览").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert!(!app.dirty);assert_eq!(app.row_statistics.as_ref().unwrap().preview["rows"],78);
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);}
    probe.capture("row-statistics-preview-zh.png");
    let pos=probe.modal_text("生成公式列").center();probe.click(&mut app,Tab::Data,pos);probe.settle(&mut app);
    assert!(app.row_statistics.is_none() && app.dirty);
    assert_eq!(app.snapshot.columns.last().unwrap().name,"行均值");
    assert_eq!(app.snapshot.page.rows[0].last().unwrap(),"-1.0");
    app.submit(native!({"op":"set_cell","row":1,"column":"T1","value":"1"}));probe.settle(&mut app);
    assert_eq!(app.snapshot.page.rows[0].last().unwrap(),"0.0");
    app.submit(native!({"op":"save","path":path}));probe.settle(&mut app);
    app.submit(native!({"op":"open","path":path}));probe.settle(&mut app);
    assert!(!app.dirty);assert_eq!(app.snapshot.page.rows[0].last().unwrap(),"0.0");
    for col in &app.snapshot.columns {app.column_widths.insert(col.name.clone(),86.0);}
    for _ in 0..3 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    probe.capture("row-statistics-result-zh.png");
    app.open_table_filter("Block");
    app.table_filter.as_mut().unwrap().terms[0].values=vec!["v:Validation".into()];
    for _ in 0..4 {probe.draw(&mut app,Tab::Data,vec![]);probe.settle(&mut app);}
    assert_eq!(app.header_summary.data["rows"],4);
    assert_eq!(app.snapshot.rows_panel.rows,78);
    assert_eq!(app.header_summary.column("Culture Day")["n"],4);
    drop(app);worker.join().unwrap();
}

#[test]
fn global_filter_flushes_latest_modes_before_save_and_retains_failed_close() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap(); app.ready = true; app.busy = false;
    let probe = Probe::new(&mut app);
    grid_fixture(&mut app, 1, 3);
    app.snapshot.table_generation = 8;
    app.snapshot.columns[0].name = "Block".into();
    let response = |op: &str, ok: bool, data: Option<Value>, snapshot: Snapshot| {
        crate::engine::Event { op: op.into(), result: Ok(Reply { ok,
            message: String::new(), error: if ok { String::new() } else { "Cannot restore changed rows".into() },
            snapshot: Some(snapshot), data }) }
    };
    let result = |config: Value, changed: u64| native!({"table_generation":8,"config":config,
        "groups":[],"matched_count":2,"total_rows":3,"active":true,
        "changed_count":changed,"metadata_changed":changed > 0,"model_changed":changed > 0});
    app.open_data_filter();
    assert_eq!(requests.try_recv().unwrap()["action"], "read");
    let config = app.data_filter.as_ref().unwrap().config();
    replies.send(response("data_filter", true, Some(result(config, 0)), app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx); assert!(!app.dirty);
    app.submit(native!({"op":"refresh"}));
    assert_eq!(requests.try_recv().unwrap()["op"], "refresh");
    let filter = app.data_filter.as_mut().unwrap();
    filter.add("Block"); filter.include = true;
    filter.terms[0].values = vec!["v:0".into()]; filter.changed();
    filter.terms[0].values.push("v:1".into()); filter.changed();
    app.submit(native!({"op":"save","path":"saved.qf"}));
    assert!(requests.try_recv().is_err());
    replies.send(response("refresh", true, None, app.snapshot.clone())).unwrap();
    app.receive(&probe.ctx);
    let apply = requests.try_recv().unwrap();
    assert_eq!(apply["op"], "data_filter");
    assert_eq!(apply["action"], "apply");
    assert_eq!(apply["terms"][0]["values"], native!(["v:0","v:1"]));
    assert!(requests.try_recv().is_err(), "Save must wait for final row-state update");
    let mut updated = app.snapshot.clone();
    updated.rows_panel.excluded = 1; updated.page.states[2] = "E".into();
    let config = app.data_filter.as_ref().unwrap().config();
    replies.send(response("data_filter", true, Some(result(config, 1)), updated.clone())).unwrap();
    app.receive(&probe.ctx); assert!(app.dirty);
    assert_eq!(requests.try_recv().unwrap()["op"], "save");
    replies.send(response("save", true, None, updated.clone())).unwrap();
    app.receive(&probe.ctx); assert!(!app.dirty);
    app.data_filter.as_mut().unwrap().request_close(); app.send_next();
    assert_eq!(requests.try_recv().unwrap()["action"], "close");
    replies.send(response("data_filter", false, None, updated.clone())).unwrap();
    app.receive(&probe.ctx);
    assert!(app.data_filter.is_some());
    assert!(!app.data_filter.as_ref().unwrap().closing);
    assert!(!app.data_filter.as_ref().unwrap().error.is_empty());
    // A replacement document dismisses the old window instead of reusing its terms/baseline.
    updated.table_generation += 1;
    replies.send(response("open", true, None, updated)).unwrap(); app.receive(&probe.ctx);
    assert!(app.data_filter.is_none());
}

#[test]
fn reference_launchers_remain_available_without_a_table() {
    let (mut app, requests) = app();
    app.snapshot.platforms = ["Distribution", "DOE"]
        .into_iter()
        .map(|name| Platform {
            name: name.into(),
            label: name.into(),
            roles: vec![],
        })
        .collect();
    let mut probe = Probe::new(&mut app);
    app.tab = Tab::Design;
    app.show_view(Tab::Design);
    for _ in 0..3 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }

    let pos = probe.text("Analyze").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.modal_text("Distribution").center();
    probe.click(&mut app, Tab::Design, pos);
    assert_eq!(app.launcher.as_ref().unwrap().platform, "Distribution");

    app.launcher = None;
    for _ in 0..2 {
        probe.draw(&mut app, Tab::Design, vec![]);
    }
    let pos = probe.text("DOE").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.modal_text("Classical").center();
    probe.click(&mut app, Tab::Design, pos);
    let pos = probe.modal_text("Full Factorial Design").center();
    probe.click(&mut app, Tab::Design, pos);
    assert_eq!(app.classical_doe.as_ref().unwrap().kind.id(), "full_factorial");
    assert!(requests.try_recv().is_err());
}

#[test]
fn reference_view_shortcuts_do_not_conflict_with_samples() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    app.tab = Tab::Design;
    app.show_view(Tab::Design);
    let press = |key, modifiers| egui::Event::Key {
        key,
        physical_key: None,
        pressed: true,
        repeat: false,
        modifiers,
    };

    // Ctrl+L belongs to Recall Last Platform. It must not open a sample while
    // that command is unavailable; Ctrl+Shift+L opens the Log.
    probe.draw(
        &mut app,
        Tab::Design,
        vec![press(egui::Key::L, egui::Modifiers::CTRL)],
    );
    assert!(requests.try_recv().is_err());
    probe.draw(
        &mut app,
        Tab::Design,
        vec![press(
            egui::Key::L,
            egui::Modifiers::CTRL | egui::Modifiers::SHIFT,
        )],
    );
    assert!(app.script_open);

    app.show_view(Tab::Design);
    probe.draw(
        &mut app,
        Tab::Design,
        vec![press(egui::Key::Num2, egui::Modifiers::CTRL)],
    );
    assert_eq!(app.focus_view, Some(Tab::Home));

    app.show_view(Tab::Design);
    probe.draw(
        &mut app,
        Tab::Design,
        vec![press(egui::Key::D, egui::Modifiers::CTRL)],
    );
    assert_eq!(requests.try_recv().unwrap()["op"], "refresh");
}

#[test]
fn menu_bar_follows_reference_order_separators_and_states() {
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::SimplifiedChinese;
    app.apply_preferences(&probe.ctx, prefs);
    probe.size = [1304, 1000];
    app.show_view(Tab::Design);
    for _ in 0..3 { probe.draw(&mut app, Tab::Design, vec![]); }
    let ordered = |probe: &Probe, labels: &[&str]| {
        for pair in labels.windows(2) {
            assert!(probe.modal_text(pair[0]).top() < probe.modal_text(pair[1]).top(), "{} before {}", pair[0], pair[1]);
        }
    };
    let cases: [(&str, &str, &[&str], Option<(&str, &[&str])>); 12] = [
        ("文件(F)", "file", &["新建(N)", "打开(O)...", "快速打开(Q)", "导入多个文件...", "连接至", "关闭(C)", "保存(S)", "另存为(A)...", "恢复", "导出...", "发布", "从 Internet 打开...", "首选项(F)", "打印(P)...", "打印预览(V)", "页面设置(G)...", "最近使用的文件(E)", "保存会话脚本...", "退出 QingFeng(X)"], None),
        ("编辑(E)", "edit", &["撤销(U)", "恢复(R)", "剪切(T)", "复制(C)", "以全精度复制", "带列名一起复制", "粘贴(P)", "带列名一起粘贴", "清除", "编辑", "全选(A)", "将选定内容另存为...", "搜索(H)", "记录(J)"], None),
        ("表(T)", "tables", &["汇总", "子集", "排序", "堆叠", "拆分", "转置", "连接", "更新", "拼接", "QingFeng 查询生成器", "缺失数据模式", "比较数据表", "匿名"], None),
        ("行(R)", "rows", &["隐藏和排除", "排除/撤销排除", "隐藏/撤销隐藏", "添加标签/撤销标签", "着色", "标记", "下一选定行", "上一选定行", "行选择", "清除行状态", "清除选定行状态", "按列设定颜色或标记...", "行编辑器", "删除行", "添加行...", "移动行...", "数据过滤器"], None),
        ("列(C)", "cols", &["新建列...", "列选择", "列重新排序", "列信息...", "列管理器", "标准化特性...", "预选择角色", "公式...", "添加标签/撤销标签", "滚动锁定/撤销锁定", "隐藏/撤销隐藏", "排除/撤销排除", "用于标记", "重新编码...", "实用工具", "列名称", "清除单元格颜色", "重置显示宽度", "组合列", "取消组合列", "展开所有列组", "折叠所有列组", "删除列"],
            Some(("实用工具", &["压缩选定列", "生成文本列...", "生成指示符列...", "组合列...", "生成分箱公式...", "通过文本匹配新建列...", "标签转换为代码...", "代码转换为标签..."]))),
        ("实验设计(D)", "doe", &["定制设计", "扩充设计", "轻松实验设计", "确定性筛选", "经典", "设计诊断", "消费者研究", "特殊目的", "样本大小分析器"],
            Some(("特殊目的", &["覆盖阵列", "空间填充设计", "恒定应力 ALT 设计", "非线性设计", "平衡不完全区组设计", "MSA 设计", "组正交超饱和", "加速寿命试验设计"]))),
        ("分析(A)", "analyze", &["分布", "以 X 拟合 Y", "制表", "文本分析器", "拟合模型", "预测建模", "专业建模", "筛选", "多元方法", "聚类", "质量和过程", "可靠性和生存", "消费者研究", "生命科学"],
            Some(("质量和过程", &["控制图生成器", "控制图", "模型驱动的多元控制图", "过程筛选", "过程能力", "测量系统分析", "变异性/计数量具图", "Pareto 图", "关系图", "管理限值", "OC 曲线"]))),
        ("图形(G)", "graph", &["图形生成器", "气泡图", "散点图矩阵", "平行图", "方格图", "三维散点图", "等高线图", "三元图", "曲面图", "刻画器", "等高线刻画器", "混料刻画器", "定制刻画器", "Excel 刻画器"], None),
        ("工具(O)", "tools", &["箭头", "帮助", "选择", "抓手", "笔刷", "套索", "放大镜", "十字准线", "标尺", "注释", "线条", "多边形", "简单形状"], None),
        ("视图(V)", "view", &["QingFeng 起始页(J)", "主窗口(H)", "窗口列表(W)", "日志(L)", "重新调用最后一个平台(R)", "状态栏(S)", "工具栏(T)", "正在运行的查询", "插件(A)...", "定制"],
            Some(("工具栏(T)", &["SAS", "报表", "笔记本", "表", "分析", "工具", "脚本编辑器", "入门", "实验设计", "数据表", "数据表列表", "图形", "文件编辑", "项目", "应用程序生成器", "主窗口", "显示文本标签", "恢复工具栏(R)"]))),
        ("窗口(W)", "window", &["新建数据视图(N)", "显示", "全部关闭(C)", "全部最小化(M)", "全部还原(E)", "全部移至前面(F)", "排列(A)", "组合窗口...", "移至项目/从项目移动...", "刷新(R)", "字体大小", "设置标题(T)", "移至最后(B)", "隐藏(H)", "撤销隐藏(U)"], None),
        ("帮助(H)", "help", &["搜索 QingFeng", "QingFeng 联机帮助", "帮助工具", "快速入门", "QingFeng 功能", "学习 QingFeng", "QingFeng 用户社区", "QingFeng Marketplace", "QingFeng 中的新功能", "样本数据文件夹", "样本索引", "脚本索引", "My QingFeng", "取消授权...", "关于 QingFeng(A)"], None),
    ];
    for (title, name, labels, cascade) in cases {
        let pos = probe.text(title).center();
        probe.click(&mut app, Tab::Design, pos);
        ordered(&probe, labels);
        // Reference rows are 32 px apart, or 37–38 px across a separator.
        // At QingFeng's 13-point menu font those measurements map to 23 and 28.
        let gaps: &[(&str, &str, f32)] = match name {
            "file" => &[("新建(N)", "打开(O)...", 28.0), ("打开(O)...", "快速打开(Q)", 23.0)],
            "rows" => &[("标记", "下一选定行", 28.0), ("上一选定行", "行选择", 23.0)],
            "cols" => &[("列重新排序", "列信息...", 28.0), ("预选择角色", "公式...", 23.0), ("公式...", "添加标签/撤销标签", 28.0)],
            "doe" => &[("轻松实验设计", "确定性筛选", 28.0), ("确定性筛选", "经典", 23.0)],
            "analyze" => &[("以 X 拟合 Y", "制表", 28.0), ("拟合模型", "预测建模", 28.0)],
            "tools" => &[("选择", "抓手", 28.0)],
            "window" => &[("移至项目/从项目移动...", "刷新(R)", 28.0)],
            "help" => &[("搜索 QingFeng", "QingFeng 联机帮助", 28.0)],
            _ => &[],
        };
        for &(above, below, expected) in gaps {
            let gap = probe.modal_text(below).top() - probe.modal_text(above).top();
            assert!((gap - expected).abs() < 0.1, "{name}: {above} -> {below}: {gap}");
        }
        probe.capture(&format!("menu-{name}-zh.png"));
        if let Some((parent, children)) = cascade {
            let pos = probe.modal_text(parent).center();
            probe.click(&mut app, Tab::Design, pos);
            for _ in 0..2 { probe.draw(&mut app, Tab::Design, vec![egui::Event::PointerMoved(pos)]); }
            ordered(&probe, children);
            probe.capture(&format!("menu-{name}-sub-zh.png"));
        }
        let away = egui::pos2(1250.0, 950.0);
        probe.click(&mut app, Tab::Design, away);
        for _ in 0..2 { probe.draw(&mut app, Tab::Design, vec![]); }
    }
    // Opening and closing menus submits nothing.
    assert!(requests.try_recv().is_err());
    // A command entry still acts: DOE > Easy DOE opens its window.
    let pos = probe.text("实验设计(D)").center(); probe.click(&mut app, Tab::Design, pos);
    let pos = probe.modal_text("轻松实验设计").center(); probe.click(&mut app, Tab::Design, pos);
    assert!(app.easy_doe_open);
}

#[test]
fn menu_bar_window_class_visibility_cascades_and_window_commands() {
    use crate::menu_bar::Node;
    let labels = |nodes: &[Node]| -> Vec<String> {
        nodes
            .iter()
            .filter_map(|n| match n {
                Node::Item(i) => Some(i.label.clone()),
                Node::Sep => None,
            })
            .collect()
    };
    let find_sub = |nodes: &[Node], name: &str| -> Vec<String> {
        for n in nodes {
            if let Node::Item(i) = n
                && i.label == name
            {
                return labels(i.sub.as_deref().unwrap_or(&[]));
            }
        }
        panic!("submenu {name} not found");
    };
    let (mut app, _requests) = app();
    let mut probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);

    // 1. Clean QingFeng branding in File menu + completed cascades (Connect To, Internet Open, New).
    app.show_view(Tab::Data);
    app.tab = Tab::Data;
    let file = app.file_menu();
    let new_items = find_sub(&file, "New");
    assert!(new_items.iter().any(|l| l == "Script"));
    assert!(!new_items.iter().any(|l| l.contains("JSL")));
    let connect_to = match file.iter().find_map(|n| match n {
        Node::Item(i) if i.label == "Connect To" => i.sub.as_deref(),
        _ => None,
    }) {
        Some(sub) => sub,
        None => panic!("Connect To submenu missing"),
    };
    assert_eq!(
        find_sub(connect_to, "ODBC"),
        vec!["Query Builder", "Open Database Table", "Save Table..."]
    );
    assert_eq!(
        find_sub(connect_to, "Historian"),
        vec!["AspenTech IP.21 Server...", "PI Server..."]
    );
    let publish_items = find_sub(&file, "Publish");
    assert!(publish_items.iter().all(|l| !l.contains("JMP")));
    assert!(publish_items.iter().any(|l| l == "Publish Reports to QingFeng Live..."));
    assert_eq!(
        find_sub(&file, "Internet Open..."),
        vec!["Web Page...", "Google Sheets..."]
    );

    // 2. Edit > Search cascade.
    let edit_data = app.edit_menu();
    assert_eq!(
        find_sub(&edit_data, "Search"),
        vec![
            "Find...",
            "Find Next",
            "Find Next (Selected)",
            "Find Previous (Selected)",
            "Replace",
            "Replace and Find Next",
            "Replace All",
            "Use Selection For Find",
            "Use Selection For Replace",
        ]
    );
    let edit_data_labels = labels(&edit_data);
    assert!(edit_data_labels.iter().any(|l| l == "Copy With Full Precision"));
    assert!(!edit_data_labels.iter().any(|l| l == "Copy As Text"));
    assert!(!edit_data_labels.iter().any(|l| l == "Run Script"));

    // 3. View on Data Table includes Thumbnail Panel, excludes Associated Data.
    let view_data_labels = labels(&app.view_menu());
    assert!(view_data_labels.iter().any(|l| l == "Thumbnail Panel"));
    assert!(!view_data_labels.iter().any(|l| l == "Associated Data"));

    // 4. Analyze > Consumer Research cascade.
    let analyze_labels = labels(&app.analyze_menu());
    assert!(analyze_labels.iter().any(|l| l == "Consumer Research"));
    assert!(!analyze_labels.iter().any(|l| l == "Consumer Studies"));

    // 5. Script/Log window (MainMenuType 4): hides Rows/Cols in top bar, shows Script Edit items + SAS Log/Output.
    app.show_view(Tab::Script);
    app.tab = Tab::Script;
    for _ in 0..2 { probe.draw(&mut app, Tab::Script, vec![]); }
    assert!(!probe.texts("Edit").is_empty());
    assert!(probe.texts("Rows").is_empty());
    assert!(probe.texts("Cols").is_empty());
    let edit_script_labels = labels(&app.edit_menu());
    assert!(edit_script_labels.iter().any(|l| l == "Run Script"));
    assert!(edit_script_labels.iter().any(|l| l == "Go to Line..."));
    assert!(edit_script_labels.iter().any(|l| l == "Reformat Script"));
    assert!(!edit_script_labels.iter().any(|l| l == "Copy With Full Precision"));
    assert!(!edit_script_labels.iter().any(|l| l == "Journal"));
    let view_script_labels = labels(&app.view_menu());
    assert!(view_script_labels.iter().any(|l| l == "SAS Log"));
    assert!(view_script_labels.iter().any(|l| l == "SAS Output"));

    // 6. Report window (MainMenuType 3) with loaded table: Copy As Text + Properties + Associated Data + Arrange With Data Table.
    app.snapshot.loaded = true;
    app.snapshot.title = "Demo".into();
    app.data_open = true;
    app.snapshot.report.ok = true;
    app.snapshot.report.title = "Demo - Distribution".into();
    app.show_view(Tab::Report);
    app.tab = Tab::Report;
    let edit_report_labels = labels(&app.edit_menu());
    assert!(edit_report_labels.iter().any(|l| l == "Copy As Text"));
    assert!(edit_report_labels.iter().any(|l| l == "Capture to Notebook"));
    assert!(edit_report_labels.iter().any(|l| l == "Properties"));
    assert!(!edit_report_labels.iter().any(|l| l == "Copy With Full Precision"));
    let view_report_labels = labels(&app.view_menu());
    assert!(view_report_labels.iter().any(|l| l == "Associated Data"));
    let win_report = app.window_menu();
    assert!(labels(&win_report).iter().any(|l| l == "Reveal"));
    assert!(find_sub(&win_report, "Arrange").iter().any(|l| l == "Arrange With Data Table"));
    assert_eq!(
        find_sub(&win_report, "Font Sizes"),
        vec!["Increase Font Sizes", "Decrease Font Sizes"]
    );

    // 7. Home window (MainMenuType 6): hides Edit/Rows/Cols and Window > Redraw / Set Title.
    app.show_view(Tab::Home);
    app.tab = Tab::Home;
    let win_home_labels = labels(&app.window_menu());
    assert!(!win_home_labels.iter().any(|l| l == "Redraw"));
    assert!(!win_home_labels.iter().any(|l| l == "Set Title"));

    // 8. Window > Hide / Unhide / Unhide All commands work through run_menu.
    app.show_view(Tab::Report);
    app.tab = Tab::Report;
    app.run_menu(crate::menu_bar::Cmd::HideCurrent, &probe.ctx);
    assert!(app.window_hidden.contains(&Tab::Report));
    assert_eq!(app.tab, Tab::Home);
    let unhide_items = find_sub(&app.window_menu(), "Unhide");
    assert!(unhide_items.iter().any(|l| l == "Unhide All"));
    assert!(unhide_items.iter().any(|l| l == "Demo - Distribution"));
    app.run_menu(crate::menu_bar::Cmd::UnhideAll, &probe.ctx);
    assert!(!app.window_hidden.contains(&Tab::Report));
}

#[test]
fn control_chart_builder_drops_preview_in_its_own_window_and_only_done_launches() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    app.tab = Tab::Data;
    grid_fixture(&mut app, 3, 10);
    app.snapshot.table_generation = 11;
    app.snapshot.columns[0].kind = "continuous".into();
    app.snapshot.columns[1].kind = "categorical".into();
    app.snapshot.columns[1].modeling = "Nominal".into();
    let mut probe = Probe::new(&mut app);
    probe.size = [920, 640];
    app.run_menu(crate::menu_bar::Cmd::Launch("ControlChart"), &probe.ctx);
    assert!(app.launcher.is_none());
    assert!(app.window_entries().iter().any(|entry| entry.target == Target::ControlBuilder));
    for _ in 0..3 { probe.draw_control_builder(&mut app, vec![]); }
    let canvas = "Drop a continuous column here";
    probe.control_gesture(&mut app, "Column 2", canvas);
    probe.text("Y requires a continuous column.");
    assert!(requests.try_recv().is_err());
    probe.control_gesture(&mut app, "Column 1", canvas);
    let first = requests.try_recv().unwrap();
    assert_eq!(first["op"], "control_chart_preview");
    assert_eq!(first["table_generation"], 11);
    assert_eq!(first["roles"]["y"], native!(["Column 1"]));
    probe.control_gesture(&mut app, "Column 2", "Phase");
    assert!(requests.try_recv().is_err());
    replies.send(crate::engine::Event { op: "control_chart_preview".into(), result: Err("stale".into()) }).unwrap();
    app.receive(&probe.ctx);
    probe.draw_control_builder(&mut app, vec![]);
    let phased = requests.try_recv().unwrap();
    assert_eq!(phased["options"]["phase"], "Column 2");
    let respond = || {
        replies.send(crate::engine::Event { op: "control_chart_preview".into(), result: Ok(Reply {
            ok: true, message: String::new(), error: String::new(), snapshot: None,
            data: Some(native!({"table_generation":11,"preview_id":27,"chart":"imr","panels":[
                {"options":{"ylabel":"Column 1"},"data":{"labels":["A","B","C"],"statistic":[2,4,3],"center":[3,3,3],"lcl":[0,0,0],"ucl":[6,6,6]}},
                {"options":{"ylabel":"Moving Range of Column 1"},"data":{"labels":["A","B","C"],"statistic":[null,2,1],"center":[1,1,1]}}
            ]})),
        }) }).unwrap();
    };
    respond();
    app.receive(&probe.ctx);
    for _ in 0..3 { probe.draw_control_builder(&mut app, vec![]); }
    probe.text("Individual & Moving Range chart of Column 1");
    probe.text("Moving Range of Column 1");
    assert!(!app.report_open && !app.dirty);
    probe.control_gesture(&mut app, "Start Over", "Start Over");
    probe.text(canvas);
    probe.control_gesture(&mut app, "Undo", "Undo");
    assert_eq!(requests.try_recv().unwrap(), phased);
    respond();
    app.receive(&probe.ctx);
    for _ in 0..3 { probe.draw_control_builder(&mut app, vec![]); }
    probe.control_gesture(&mut app, "Show Connect Line", "Show Connect Line");
    probe.control_gesture(&mut app, "Done", "Done");
    let launch = requests.try_recv().unwrap();
    assert_eq!(launch["op"], "launch");
    assert_eq!(launch["roles"], phased["roles"]);
    assert_eq!(launch["options"], phased["options"]);
    assert_eq!(launch["display"]["connect_line"], false);
    assert_eq!(launch["display"]["secondary"]["connect_line"], true);
    assert!(app.control_builder.is_none());
    assert_eq!(launch["preview_id"], 27);
    let mut snapshot = app.snapshot.clone();
    snapshot.report = Report { ok: true, platform: "ControlChart".into(), title: "Control Chart".into(), ..Default::default() };
    snapshot.plot_paths = vec![String::new(); 2];
    replies.send(crate::engine::Event { op: "launch".into(), result: Ok(Reply {
        ok: true, message: String::new(), error: String::new(), snapshot: Some(snapshot),
        data: Some(native!({"reuse_preview": true})),
    }) }).unwrap();
    app.receive(&probe.ctx);
    assert!(app.report_open && app.control_report.is_some() && app.pending_control.is_none());
    probe.size = [1409, 800];
    for _ in 0..4 { probe.draw(&mut app, Tab::Report, vec![]); }
    assert!(probe.texts("Done").is_empty() && probe.texts("Phase: Column 2").is_empty());
    let heading = probe.text("Individual & Moving Range chart of Column 1");
    let start = egui::pos2(probe.text("A").center().x, heading.bottom() + 80.0);
    probe.drag(&mut app, Tab::Report, start, start + egui::vec2(40.0, 0.0));
    assert!(probe.text("A").center().x > start.x + 5.0);
    let spacing = probe.text("B").center().x - probe.text("A").center().x;
    probe.draw(&mut app, Tab::Report, vec![egui::Event::PointerMoved(start), egui::Event::MouseWheel {
        unit: egui::MouseWheelUnit::Point, delta: egui::vec2(0.0, 40.0), modifiers: egui::Modifiers::NONE,
    }]);
    assert!(probe.text("B").center().x - probe.text("A").center().x > spacing);
    probe.right_click(&mut app, Tab::Report, start);
    probe.text("Copy Graph");
    for label in ["Limits", "Sigma"] {
        let pointer = probe.text(label).center();
        for _ in 0..4 { probe.draw(&mut app, Tab::Report, vec![egui::Event::PointerMoved(pointer)]); }
    }
    probe.text("Moving Range");
    probe.text("Levey Jennings");
    probe.capture("control-report-sigma.png");
    assert!(requests.try_recv().is_err());
    let median = probe.text("Median Moving Range").center();
    probe.click(&mut app, Tab::Report, median);
    let update = requests.try_recv().unwrap();
    assert_eq!(update["op"], "launch");
    assert_eq!(update["preview_id"], 0);
    assert_eq!(update["options"]["median_moving_range"], true);
    assert!(requests.try_recv().is_err());
    replies.send(crate::engine::Event { op: "launch".into(), result: Err("failed to update".into()) }).unwrap();
    app.receive(&probe.ctx);
    assert!(app.control_report.is_some() && app.control_builder.is_some() && app.pending_control.is_none());
}

#[test]
fn control_builder_places_live_summary_beside_the_chart() {
    let (engine, requests, replies) = Engine::mock();
    let mut app = Workbench::new(engine, false);
    requests.try_recv().unwrap();
    app.ready = true;
    app.busy = false;
    grid_fixture(&mut app, 1, 4);
    app.snapshot.columns[0].kind = "continuous".into();
    let mut probe = Probe::new(&mut app);
    probe.size = [1549, 768];
    app.open_control_builder(BTreeMap::from([("y".into(), vec!["Column 1".into()])]));
    probe.draw_control_builder(&mut app, vec![]);
    let request = requests.try_recv().unwrap();
    assert_eq!(request["op"], "control_chart_preview");
    let summary = native!([
        {"id":0,"depth":0,"kind":"outline","text":"Column 1 Limit Summaries"},
        {"id":1,"depth":1,"kind":"table","columns":["Points plotted","LCL","Avg","UCL"],
            "rows":[["Individual","0","3","6"],["Moving Range","0","1","3"]],"meta":{"presentation":"control_summary"}},
        {"id":2,"depth":1,"kind":"outline","text":"Process Capability Analysis","meta":{"layout":"capability"}},
        {"id":3,"depth":2,"kind":"outline","text":"Histogram"},
        {"id":4,"depth":3,"kind":"plot","meta":{"column":"Column 1","within_sigma":1.0,"overall_sigma":1.2,"lsl":2.0,
            "control_histogram":{"low":2,"width":1,"counts":[1,2,1],"mean":3}}},
        {"id":5,"depth":2,"kind":"outline","text":"Process Summary"},
        {"id":6,"depth":3,"kind":"table","columns":["Statistic","Value"],"rows":[["N","4"]],"meta":{"presentation":"control_summary"}},
        {"id":7,"depth":2,"kind":"outline","text":"Within Sigma Capability"},
        {"id":8,"depth":2,"kind":"outline","text":"Overall Sigma Capability"},
        {"id":9,"depth":2,"kind":"outline","text":"Nonconformance"}
    ]);
    let data = native!({"table_generation":app.snapshot.table_generation,"chart":"imr","panels":[
        {"options":{"ylabel":"Column 1"},"data":{"labels":["1","2","3","4"],"statistic":[2,3,4,3]},"summary":summary},
        {"options":{"ylabel":"Moving Range of Column 1"},"data":{"labels":["1","2","3","4"],"statistic":[null,1,1,1]}}
    ]});
    replies.send(crate::engine::Event { op: "control_chart_preview".into(), result: Ok(Reply {
        ok: true, message: String::new(), error: String::new(), snapshot: None, data: Some(data),
    }) }).unwrap();
    app.receive(&probe.ctx);
    for _ in 0..4 { probe.draw_control_builder(&mut app, vec![]); }
    assert!(probe.text("Column 1 Limit Summaries").left() > probe.text("Phase").right());
    assert!(probe.text("Histogram").right() < probe.text("Process Summary").left());
    assert!(probe.text("Within Sigma Capability").right() < probe.text("Overall Sigma Capability").left());
    probe.text("Nonconformance");
    probe.text("Density");
    assert!(!app.report_open && requests.try_recv().is_err());
    probe.capture("control-builder-live-summary.png");
    probe.size = [920, 850];
    for _ in 0..4 { probe.draw_control_builder(&mut app, vec![]); }
    assert!(probe.text("Column 1 Limit Summaries").top() > probe.text("Subgroup").bottom());
    assert!(!app.report_open && requests.try_recv().is_err());
}

#[test]
fn analyze_28_entries_control_chart_presets_oc_curves_and_survival_fit_model() {
    use crate::menu_bar::Node;
    use crate::model::{Platform, Role};
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);
    probe.size = [1280, 900];
    grid_fixture(&mut app, 4, 15);
    app.tab = Tab::Data;

    // Populate platforms with all 23 Analyze platforms including MatchedPairs & ProcessCapability.
    let role = |k: &str, l: &str, min: i64, max: i64, kinds: &str| Role {
        key: k.into(), label: l.into(), min, max, kinds: kinds.into(),
    };
    app.snapshot.platforms = [
        ("Distribution", vec![role("y", "Y, Columns", 0, -1, "any")]),
        ("FitYbyX", vec![role("y", "Y", 1, 1, "any"), role("x", "X", 1, 1, "any")]),
        ("MatchedPairs", vec![role("y", "Y, Paired Response", 2, -1, "continuous")]),
        ("FitModel", vec![role("y", "Y", 1, -1, "any"), role("x", "X", 1, -1, "any")]),
        ("Partition", vec![role("y", "Y", 1, 1, "any"), role("x", "X", 1, -1, "any")]),
        ("Multivariate", vec![role("y", "Y", 0, -1, "continuous")]),
        ("PrincipalComponents", vec![role("y", "Y", 0, -1, "continuous")]),
        ("Discriminant", vec![role("y", "Y", 1, -1, "continuous"), role("x", "X", 1, 1, "categorical")]),
        ("PartialLeastSquares", vec![role("y", "Y", 1, -1, "continuous"), role("x", "X", 1, -1, "continuous")]),
        ("FactorAnalysis", vec![role("y", "Y", 0, -1, "continuous")]),
        ("HierarchicalCluster", vec![role("y", "Y", 0, -1, "continuous")]),
        ("KMeansCluster", vec![role("y", "Y", 0, -1, "continuous")]),
        ("ControlChart", vec![role("y", "Y, Columns", 1, -1, "continuous"), role("x", "X", 0, 1, "any")]),
        ("ProcessCapability", vec![role("y", "Y, Process", 1, -1, "continuous")]),
        ("Pareto", vec![role("y", "Y", 1, 1, "any")]),
        ("LifeDistribution", vec![role("y", "Y", 1, 2, "continuous")]),
        ("ReliabilityForecast", vec![role("y", "Y", 1, -1, "any")]),
        ("FitLifeByX", vec![role("y", "Y", 1, 2, "continuous"), role("x", "X", 1, 1, "any")]),
        ("Recurrence", vec![role("y", "Y", 1, 1, "continuous")]),
        ("ReliabilityGrowth", vec![role("y", "Y", 1, 2, "continuous")]),
        ("Survival", vec![role("y", "Y", 1, 1, "continuous")]),
        ("Degradation", vec![role("y", "Y", 1, 1, "continuous"), role("x", "X", 1, 1, "continuous")]),
    ]
    .into_iter()
    .map(|(n, roles)| Platform { name: n.into(), label: n.into(), roles })
    .collect();

    fn count_enabled(nodes: &[Node]) -> usize {
        nodes.iter().map(|n| match n {
            Node::Sep => 0,
            Node::Item(i) => {
                if let Some(sub) = &i.sub {
                    count_enabled(sub)
                } else if i.cmd.is_some() && i.enabled {
                    1
                } else {
                    0
                }
            }
        }).sum()
    }
    let analyze = app.analyze_menu();
    // 20 previously wired + 28 newly wired = 48 enabled Analyze leaves.
    assert_eq!(count_enabled(&analyze), 48);

    // 1. Control Chart preset (EWMA) launches with preset preselected and sends options.
    app.run_menu(crate::menu_bar::Cmd::LaunchControlChart("ewma"), &probe.ctx);
    {
        let launcher = app.launcher.as_mut().expect("control chart launcher open");
        assert_eq!(launcher.platform, "ControlChart");
        assert_eq!(launcher.options.cc_chart, "ewma");
        launcher.roles.insert("y".into(), vec!["C1".into()]);
    }
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let ok = probe.modal_text("OK").center();
    probe.click(&mut app, Tab::Data, ok);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "launch");
    assert_eq!(req["platform"], "ControlChart");
    assert_eq!(req["options"]["chart"], "ewma");
    assert_eq!(req["options"]["weight"], "0.2");
    app.busy = false;
    app.pending.clear();

    // 2. Process Capability launcher sends optional spec limit overrides.
    app.run_menu(crate::menu_bar::Cmd::Launch("ProcessCapability"), &probe.ctx);
    {
        let launcher = app.launcher.as_mut().expect("capability launcher open");
        launcher.roles.insert("y".into(), vec!["C1".into()]);
        launcher.options.pc_lsl = "1.0".into();
        launcher.options.pc_usl = "9.0".into();
    }
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let ok = probe.modal_text("OK").center();
    probe.click(&mut app, Tab::Data, ok);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "launch");
    assert_eq!(req["platform"], "ProcessCapability");
    assert_eq!(req["options"]["lsl"], "1.0");
    assert_eq!(req["options"]["usl"], "9.0");
    app.busy = false;
    app.pending.clear();

    // 3. Standalone OC Curves works even without an open data table.
    app.snapshot.loaded = false;
    app.tab = Tab::Home;
    app.run_menu(crate::menu_bar::Cmd::OcCurves, &probe.ctx);
    assert!(app.oc_curve.is_some());
    app.oc_curve.as_mut().unwrap().apply_defaults("p");
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    let btn = probe.modal_text("Compute OC Curve").center();
    probe.click(&mut app, Tab::Home, btn);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "oc_curve");
    assert_eq!(req["kind"], "p");
    assert_eq!(req["n"], "50");
    app.oc_curve = None;
    app.busy = false;
    app.pending.clear();

    // 4. Fit Parametric Survival opens FitModel preselected to parametric_survival and preserves personality over SLS saved_setup.
    app.snapshot.loaded = true;
    app.tab = Tab::Data;
    app.run_menu(crate::menu_bar::Cmd::LaunchFitModel("parametric_survival"), &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "fit_model_source");
    app.busy = false;
    app.pending.clear();
    let table_gen = app.snapshot.table_generation;
    app.fit_model.as_mut().unwrap().receive_source(&native!({
        "table_generation": table_gen,
        "columns": [
            {"name": "Time", "continuous": true, "numeric": true},
            {"name": "Cens", "continuous": false, "numeric": true},
            {"name": "X", "continuous": true, "numeric": true},
        ],
        "saved_setup": {
            "personality": "standard_least_squares",
            "y": ["Time"],
            "by": [],
            "effects": [["X"]],
        },
    }));
    {
        let fm = app.fit_model.as_mut().unwrap();
        assert_eq!(fm.personality, "parametric_survival");
        fm.y = vec!["Time".into()];
        fm.censor = vec!["Cens".into()];
        fm.effects = vec![vec!["X".into()]];
    }
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let run_btn = probe.modal_text("Run").center();
    probe.click(&mut app, Tab::Data, run_btn);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "fit_model_run");
    assert_eq!(req["personality"], "parametric_survival");
    assert_eq!(req["censor"], "Cens");
    assert_eq!(req["distribution"], "weibull");
}

#[test]
fn priority1_tables_doe_sample_size_documents_and_edit_menus() {
    use crate::menu_bar::Node;
    use crate::table_menu::Command;
    let (mut app, requests) = app();
    let mut probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);
    probe.size = [1280, 900];
    grid_fixture(&mut app, 4, 10);
    app.tab = Tab::Data;

    fn count_enabled(nodes: &[Node]) -> usize {
        nodes.iter().map(|n| match n {
            Node::Sep => 0,
            Node::Item(i) => {
                if let Some(sub) = &i.sub {
                    count_enabled(sub)
                } else if i.cmd.is_some() && i.enabled {
                    1
                } else {
                    0
                }
            }
        }).sum()
    }

    // 1. DOE menu now has all 51 of 51 entries enabled (100% including Covering Array).
    assert_eq!(count_enabled(&app.doe_menu()), 51);

    // 2. Tables 9 implemented commands open parameter dialogs when a table is loaded.
    for cmd in [
        Command::Summary,
        Command::Subset,
        Command::Sort,
        Command::Stack,
        Command::Split,
        Command::Transpose,
        Command::Join,
        Command::Concatenate,
        Command::MissingPattern,
    ] {
        app.open_table_command(cmd);
        assert!(app.tables_dialog.is_some(), "Expected TablesDialog for {cmd:?}");
        assert_eq!(app.tables_dialog.as_ref().unwrap().command, cmd);
        app.tables_dialog = None;
    }
    // Exercise Summary dialog submit.
    app.open_table_command(Command::Summary);
    app.tables_dialog.as_mut().unwrap().group = vec!["Column 1".into()];
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let ok = probe.modal_text("OK").center();
    probe.click(&mut app, Tab::Data, ok);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "table_op_run");
    assert_eq!(req["kind"], "summary");
    app.tables_dialog = None;
    app.busy = false;
    app.pending.clear();

    // 3. Classical DOE dialog (Response Surface) builds preview request.
    app.run_menu(
        crate::menu_bar::Cmd::ClassicalDoe(crate::classical_doe::ClassicalKind::ResponseSurface),
        &probe.ctx,
    );
    assert!(app.classical_doe.is_some());
    for _ in 0..3 { probe.draw(&mut app, Tab::Data, vec![]); }
    let btn = probe.modal_text("Make Design").center();
    probe.click(&mut app, Tab::Data, btn);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "classical_doe_preview");
    assert_eq!(req["kind"], "rsm");
    app.classical_doe = None;
    app.busy = false;
    app.pending.clear();

    // 4. Sample Size Explorer works without a loaded table.
    app.snapshot.loaded = false;
    app.tab = Tab::Home;
    app.run_menu(crate::menu_bar::Cmd::SampleSize("power_one_mean"), &probe.ctx);
    assert!(app.sample_size.is_some());
    for _ in 0..3 { probe.draw(&mut app, Tab::Home, vec![]); }
    let btn = probe.modal_text("Compute").center();
    probe.click(&mut app, Tab::Home, btn);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "sample_size_explorer");
    assert_eq!(req["calculator"], "power_one_mean");
    app.sample_size = None;
    app.busy = false;
    app.pending.clear();

    // 5. File > New document dialogs & Edit > Capture to Notebook / Journal / Run Script.
    app.snapshot.loaded = true;
    app.snapshot.script = "x = 1;".into();
    app.tab = Tab::Data;
    app.run_menu(crate::menu_bar::Cmd::CaptureJournal, &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "doc_journal");
    app.busy = false;
    app.pending.clear();
    app.run_menu(crate::menu_bar::Cmd::CaptureNotebook, &probe.ctx);
    assert!(app.doc_dialog.as_ref().is_some_and(|d| d.kind == crate::documents::DocKind::Notebook));
    assert!(app.doc_dialog.as_ref().unwrap().notebook_blocks.len() >= 2);
    app.doc_dialog = None;
    app.run_menu(crate::menu_bar::Cmd::RunActiveScript, &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "run_script");
    app.busy = false;
    app.pending.clear();
    app.run_menu(crate::menu_bar::Cmd::Doc(crate::documents::DocKind::DbSave), &probe.ctx);
    assert!(app.doc_dialog.as_ref().is_some_and(|d| d.kind == crate::documents::DocKind::DbSave));
}

#[test]
fn priority2_graph_13_tables_12_and_analyze_55_wired() {
    use crate::menu_bar::Node;
    use crate::model::{Platform, Role};
    use crate::table_menu::Command;
    let (mut app, _requests) = app();
    let probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);
    grid_fixture(&mut app, 4, 12);
    app.tab = Tab::Data;

    let all_platforms = [
        "Distribution", "FitYbyX", "MatchedPairs", "FitModel", "Partition",
        "Multivariate", "PrincipalComponents", "Discriminant", "PartialLeastSquares",
        "FactorAnalysis", "HierarchicalCluster", "KMeansCluster", "ControlChart",
        "ProcessCapability", "Pareto", "LifeDistribution", "ReliabilityForecast",
        "FitLifeByX", "Recurrence", "ReliabilityGrowth", "Survival", "Degradation",
        "Profiler", "ContourProfiler",
        "GraphBuilder", "BubblePlot", "ScatterplotMatrix", "ParallelPlot", "CellPlot",
        "Scatterplot3D", "ContourPlot", "TernaryPlot", "SurfacePlot", "MixtureProfiler",
        "CustomProfiler",
        "Tabulate", "ExploreOutliers", "ExploreMissingValues", "MSA", "VariabilityGauge",
        "TimeSeries", "FitCurve",
        "ResponseScreening", "PredictorScreening", "ExplorePatterns", "ProcessScreening",
        "ManageLimits", "NormalMixtures", "ClusterVariables", "ItemAnalysis",
        "MultipleCorrespondence", "Categorical",
        "TextExplorer", "Nonlinear", "GaussianProcess", "TimeSeriesForecast",
        "MultidimensionalScaling", "LatentClassAnalysis", "ModelDrivenMCC",
        "ShortRunChart", "LaneyPChart", "LaneyUChart", "FitTwoLevelScreening", "FitGroupOrthogonal",
        "Neural", "NaiveBayes", "ModelComparison", "AssociationAnalysis", "MultivariateEmbedding",
        "ThreeWayChart", "RareEventChart", "Diagram",
        "CumulativeDamage", "FatigueModel", "RepeatedMeasuresDegradation", "DestructiveDegradation",
        "Choice", "MaxDiff", "MultipleFactorAnalysis",
        "BootstrapForest", "BoostedTree", "KNearestNeighbors", "SupportVectorMachines",
        "ModelScreening", "MakeValidationColumn", "FormulaDepot", "BayesianOptimization",
        "FunctionalDataExplorer", "ProcessHistoryExplorer", "StructuralEquationModels",
        "ReliabilityBlockDiagram", "RepairableSystemsSimulation", "Uplift",
        "MarkerStatistics", "MarkerSimulation", "MarkerRelatedness", "MarkerAdmixture",
        "MarkerImputation", "LifeSciencesNormalization", "DistanceMatrix",
    ];
    app.snapshot.platforms = all_platforms
        .iter()
        .map(|n| Platform {
            name: (*n).into(),
            label: (*n).into(),
            roles: vec![Role { key: "y".into(), label: "Y".into(), min: 0, max: -1, kinds: "any".into() }],
        })
        .collect();

    fn count_enabled(nodes: &[Node]) -> usize {
        nodes.iter().map(|n| match n {
            Node::Sep => 0,
            Node::Item(i) => {
                if let Some(sub) = &i.sub {
                    count_enabled(sub)
                } else if i.cmd.is_some() && i.enabled {
                    1
                } else {
                    0
                }
            }
        }).sum()
    }

    // Graph menu: 13 of 14 enabled (everything except Windows-only Excel Profiler).
    assert_eq!(count_enabled(&app.graph_menu()), 13);
    // Analyze menu: all 111 of 111 enabled (100% including all 21 Pro platforms).
    assert_eq!(count_enabled(&app.analyze_menu()), 111);
    // Bayes Opt Simulator modal opens cleanly.
    app.run_menu(crate::menu_bar::Cmd::BayesOptSimulator, &probe.ctx);
    assert!(app.bayesopt_sim.is_some());
    app.bayesopt_sim = None;
    // Compare Designs modal opens and submits compare_designs request.
    app.run_menu(crate::menu_bar::Cmd::CompareDesigns, &probe.ctx);
    assert!(app.compare_designs.is_some());
    app.compare_designs = None;
    // Tables menu: 12 of 13 open dedicated parameter dialogs when a table is loaded.
    for cmd in [
        Command::Summary, Command::Subset, Command::Sort, Command::Stack,
        Command::Split, Command::Transpose, Command::Join, Command::Update,
        Command::Concatenate, Command::MissingPattern, Command::Compare, Command::Anonymize,
    ] {
        app.open_table_command(cmd);
        assert!(app.tables_dialog.as_ref().is_some_and(|d| d.command == cmd));
        app.tables_dialog = None;
    }
}

#[test]
fn workspace_edit_tools_view_window_and_platform_wired() {
    use crate::menu_bar::{Cmd, Node};
    use crate::workspace_tools::{PlatformAction, ToolMode};
    let (mut app, requests) = app();
    let probe = Probe::new(&mut app);
    let mut prefs = app.prefs.clone();
    prefs.locale = crate::i18n::Locale::English;
    app.apply_preferences(&probe.ctx, prefs);
    grid_fixture(&mut app, 3, 6);
    app.show_view(Tab::Data);
    app.tab = Tab::Data;
    app.select_cell(1, 0);

    fn count_enabled(nodes: &[Node]) -> usize {
        nodes.iter().map(|n| match n {
            Node::Sep => 0,
            Node::Item(i) => {
                if let Some(sub) = &i.sub {
                    count_enabled(sub)
                } else if i.cmd.is_some() && i.enabled {
                    1
                } else {
                    0
                }
            }
        }).sum()
    }

    // 1. Tools menu: all 13 tools enabled and selectable.
    assert_eq!(count_enabled(&app.tools_menu()), 13);
    app.run_menu(Cmd::SelectTool(ToolMode::Crosshairs), &probe.ctx);
    assert_eq!(app.plot_tools.mode, ToolMode::Crosshairs);
    app.run_menu(Cmd::SelectTool(ToolMode::Ruler), &probe.ctx);
    assert_eq!(app.plot_tools.mode, ToolMode::Ruler);

    // 2. Edit menu: Cut, CopyWithColumnNames, PasteWithColumnNames, Clear, Find/Replace.
    app.run_menu(Cmd::CopyWithColumnNames, &probe.ctx);
    assert!(app.last_copied_tsv.contains("Column 1"));
    app.run_menu(Cmd::OpenFind { replace: true, goto_line: false }, &probe.ctx);
    assert!(app.find_replace.as_ref().is_some_and(|d| d.show_replace));
    app.find_replace.as_mut().unwrap().query = "r1".into();
    app.run_menu(Cmd::FindStep { backward: false }, &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "find_cell");
    app.busy = false;
    app.pending.clear();
    app.find_replace = None;

    app.run_menu(Cmd::ClearSelection, &probe.ctx);
    let req = requests.try_recv().unwrap();
    assert_eq!(req["op"], "set_cell");
    assert_eq!(req["value"], "");
    app.busy = false;
    app.pending.clear();

    // 3. View menu: Starter, StatusBar, ThumbnailPanel, ToolbarLabels, RestoreToolbars, FactoryDefaults.
    assert!(app.show_status_bar && !app.show_thumbnail_panel && app.show_toolbar_labels);
    app.run_menu(Cmd::ToggleStatusBar, &probe.ctx);
    app.run_menu(Cmd::ToggleThumbnailPanel, &probe.ctx);
    app.run_menu(Cmd::ToggleToolbarLabels, &probe.ctx);
    assert!(!app.show_status_bar && app.show_thumbnail_panel && !app.show_toolbar_labels);
    app.run_menu(Cmd::RestoreToolbars, &probe.ctx);
    assert!(app.show_status_bar && !app.show_thumbnail_panel && app.show_toolbar_labels);
    app.run_menu(Cmd::OpenStarter, &probe.ctx);
    assert!(app.starter.is_some());
    app.starter = None;

    // 4. Window menu: SetTableTitle, Arrange selection, RevealAll.
    app.run_menu(Cmd::SetTableTitle, &probe.ctx);
    assert!(app.set_title.is_some());
    app.set_title = None;
    app.run_menu(Cmd::ArrangeSelectAll, &probe.ctx);
    assert!(!app.arrange_selected.is_empty());
    app.run_menu(Cmd::ArrangeClearSelection, &probe.ctx);
    assert!(app.arrange_selected.is_empty());

    // 5. Platform Red-Triangle actions: SaveScriptToTable, RedoAnalysis, SaveScriptToWindow.
    app.snapshot.report.ok = true;
    app.snapshot.report.platform = "Distribution".into();
    app.snapshot.script = "Distribution( Y( :Column 1 ) );".into();
    app.last_launch_request = Some(native!({"op":"launch","platform":"Distribution","roles":{"y":["Column 1"]}}));
    app.run_menu(Cmd::Platform(PlatformAction::SaveScriptToTable), &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "save_report_script");
    app.busy = false;
    app.pending.clear();
    app.run_menu(Cmd::Platform(PlatformAction::RedoAnalysis), &probe.ctx);
    assert_eq!(requests.try_recv().unwrap()["op"], "launch");
    app.busy = false;
    app.pending.clear();
    app.run_menu(Cmd::Platform(PlatformAction::SaveScriptToWindow), &probe.ctx);
    assert!(app.window_entries().iter().any(|e| matches!(e.target, crate::window_list::Target::Script(_))));

    // 6. File > Import Multiple, Publish to File, Print Preview, Page Setup (video audit fixes).
    app.run_menu(Cmd::ImportMultiple, &probe.ctx);
    assert!(app.import_multiple.is_some());
    app.import_multiple = None;
    app.run_menu(Cmd::PublishToFile, &probe.ctx);
    assert!(app.publish_file.is_some());
    app.publish_file = None;
    app.run_menu(Cmd::PrintPreview, &probe.ctx);
    assert!(app.print_preview_open);
    app.print_preview_open = false;
    app.run_menu(Cmd::PageSetup, &probe.ctx);
    assert!(app.preferences_open);
    app.preferences_open = false;
}
