mod app;
mod augment_design;
mod custom_design;
mod screening;
mod easy_doe;
mod engine;
mod files;
mod i18n;
mod icons;
mod menu_bar;
mod model;
mod native_bridge;
mod native_dialog;
mod payload;
mod offscreen;
mod preferences;
mod recent_files;
mod row_filter;
mod data_filter;
mod evaluate_design;
mod fit_model;
mod fit_profilers;
mod fit_report;
mod interactive_plot;
mod oc_curve;
mod tables_dialog;
mod classical_doe;
mod sample_size;
mod documents;
mod file_dialogs;
mod productivity_dialogs;
mod bayesopt_platform;
mod bayesopt_sim;
mod workspace_tools;
mod excel_import;
mod scripts;
mod table_menu;
mod table_layout;
mod table_filter;
mod row_editor;
mod row_statistics;
mod table_statistics;
mod text_menu;
mod table_corner;
mod row_menu;
mod formula_editor;
mod frame_pacer;
mod column_menu;
mod window_list;

use std::time::Duration;

fn crash_log_path() -> std::path::PathBuf {
    if let Some(root) = std::env::var_os("QF_ROOT").filter(|v| !v.is_empty()) {
        std::path::PathBuf::from(root).join(".runtime").join("crash.log")
    } else {
        std::env::temp_dir().join("qingfeng-crash.log")
    }
}

fn install_crash_hook() {
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let bt = std::backtrace::Backtrace::force_capture();
        let path = crash_log_path();
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let thread_name = std::thread::current()
            .name()
            .unwrap_or("unnamed")
            .to_owned();
        let ts = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let msg = format!(
            "=== QingFeng panic at unix={ts} (thread={thread_name}) ===\n{info}\n{bt}\n\n"
        );
        if let Ok(mut file) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(&path)
        {
            use std::io::Write;
            let _ = file.write_all(msg.as_bytes());
        }
        eprintln!("[crash] Panic details written to {}", path.display());
        default_hook(info);
    }));
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    install_crash_hook();
    let args: Vec<_> = std::env::args().skip(1).collect();
    if args.iter().any(|a| a == "--help") {
        println!(
            "QingFeng desktop\n  --demo        Open built-in data after startup\n  --startup-check  Measure actual engine startup, New and first input\n  --smoke-test  Exercise the actual jlrs / Julia bridge without a window\n  --render-check DIR  Render the actual egui UI with Julia data to PNGs\n  --render-table-check DIR  Check a new empty table at multiple window sizes\nUse scripts/run_egui.py to locate Julia and configure the project."
        );
        return Ok(());
    }
    let (engine, worker) = engine::Engine::start();
    if args.iter().any(|a| a == "--startup-check") {
        let result = startup_check(&engine);
        drop(engine);
        worker.join().map_err(|_| "Engine thread panicked")?;
        return result;
    }
    if args.iter().any(|a| a == "--smoke-test") {
        let result = smoke(&engine);
        drop(engine);
        worker.join().map_err(|_| "Engine thread panicked")?;
        return result;
    }
    if let Some(index) = args.iter().position(|a| a == "--render-check") {
        let path = args
            .get(index + 1)
            .ok_or("--render-check requires an output directory")?;
        let result = app::render_check(engine, std::path::Path::new(path));
        worker.join().map_err(|_| "Engine thread panicked")?;
        return result.map_err(|error| error.into());
    }
    let demo = args.iter().any(|a| a == "--demo");
    let startup_path = args.windows(2).find(|a| a[0] == "--open").map(|a| a[1].clone());
    if let Some(index) = args.iter().position(|a| a == "--render-table-check") {
        let path = args
            .get(index + 1)
            .ok_or("--render-table-check requires an output directory")?;
        let result = app::render_table_check(engine, std::path::Path::new(path));
        worker.join().map_err(|_| "Engine thread panicked")?;
        return result.map_err(|error| error.into());
    }
    // A hidden Wayland window must not be able to stall the UI thread in a
    // buffer swap; see frame_pacer.rs.
    let vsync = frame_pacer::swap_waits_for_vsync();
    let options = eframe::NativeOptions {
        vsync,
        viewport: eframe::egui::ViewportBuilder::default()
            .with_icon(icons::application_icon())
            .with_app_id("org.qingfeng.QingFeng")
            .with_title("QingFeng Home")
            .with_inner_size([1360.0, 850.0])
            .with_min_inner_size([820.0, 500.0])
            .with_maximized(true),
        ..Default::default()
    };
    let result = eframe::run_native(
        "QingFeng",
        options,
        Box::new(move |creation| {
            app::configure(&creation.egui_ctx);
            let ctx = creation.egui_ctx.clone();
            engine.set_waker(move || ctx.request_repaint());
            let mut app = app::Workbench::new(engine, demo);
            app.frame_pacer = frame_pacer::FramePacer::for_swap(vsync);
            if let Some(path) = startup_path { app.open_path(path); }
            Ok(Box::new(app))
        }),
    );
    worker.join().map_err(|_| "Engine thread panicked")?;
    result.map_err(|e| e.into())
}

fn startup_check(engine: &engine::Engine) -> Result<(), Box<dyn std::error::Error>> {
    let started = std::time::Instant::now();
    let call = |request| -> Result<model::Reply, Box<dyn std::error::Error>> {
        engine.submit(request)?;
        let reply = engine
            .events
            .recv_timeout(Duration::from_secs(600))?
            .result?;
        if !reply.ok {
            return Err(reply.error.into());
        }
        Ok(reply)
    };
    let initial = call(native!({"op":"init"}))?;
    assert!(!initial.snapshot.unwrap().loaded);
    let ready = started.elapsed().as_secs_f64();
    let fresh = call(native!({"op":"new"}))?.snapshot.unwrap();
    assert_eq!(fresh.page.total, 0);
    let new_table = started.elapsed().as_secs_f64();
    let edited =
        call(native!({"op":"set_cell", "row":1, "column":"Column 1", "value":"12.5", "grow":true}))?
            .snapshot
            .unwrap();
    assert_eq!(edited.page.rows[0][0], "12.5");
    let entered = started.elapsed().as_secs_f64();
    println!(
        "{}",
        // Preserve the machine-readable CLI timing report; this is not sent to Julia.
        serde_json::json!({
            "engine_ready_seconds": ready,
            "new_table_seconds": new_table - ready,
            "first_input_seconds": entered - new_table,
            "ready_to_entered_seconds": entered,
        })
    );
    Ok(())
}

fn smoke(engine: &engine::Engine) -> Result<(), Box<dyn std::error::Error>> {
    let call = |request| -> Result<model::Reply, Box<dyn std::error::Error>> {
        engine.submit(request)?;
        let event = engine.events.recv_timeout(Duration::from_secs(600))?;
        let reply = event.result?;
        if !reply.ok {
            return Err(reply.error.into());
        }
        Ok(reply)
    };
    let initial = call(native!({"op":"init"}))?;
    assert!(!initial.snapshot.unwrap().loaded);
    let fresh = call(native!({"op":"new"}))?.snapshot.unwrap();
    assert_eq!(fresh.page.total, 0);
    assert_eq!(fresh.columns.len(), 1);
    assert_eq!(fresh.columns[0].name, "Column 1");
    let sample = call(native!({"op":"sample"}))?;
    let sample = sample.snapshot.unwrap();
    assert_eq!(sample.page.total, 8);
    assert_ne!(fresh.table_generation, sample.table_generation);
    let script =
        call(native!({"op":"run_julia_script", "source":"println(\"Julia bridge\"); 6 * 7"}))?;
    assert!(
        script.data.as_ref().unwrap()["output"]
            .as_str()
            .unwrap()
            .contains("Julia bridge")
    );
    assert_eq!(script.data.as_ref().unwrap()["result"], "42");
    assert_eq!(
        script.snapshot.unwrap().table_generation,
        sample.table_generation
    );
    let edited = call(native!({"op":"set_cell","row":1,"column":"Yield","value":"91.5"}))?;
    assert_eq!(edited.snapshot.unwrap().page.rows[0][1], "91.5");
    let report = call(native!({"op":"launch","platform":"Distribution","roles":{"y":["Yield"]}}))?;
    let snapshot = report.snapshot.unwrap();
    assert!(snapshot.report.ok);
    assert!(snapshot.report.nodes.iter().any(|n| n.kind == "table"));
    assert!(!snapshot.plot_paths.is_empty());
    assert!(
        snapshot
            .plot_paths
            .iter()
            .all(|p| std::path::Path::new(p.strip_prefix("file://").unwrap_or(p)).is_file())
    );
    let refreshed = call(native!({"op":"refresh"}))?;
    assert_eq!(snapshot.plot_paths, refreshed.snapshot.unwrap().plot_paths);
    engine.submit(native!({"op":"set_cell","row":999,"column":"Yield","value":"1"}))?;
    assert!(
        !engine
            .events
            .recv_timeout(Duration::from_secs(30))?
            .result?
            .ok
    );
    call(native!({"op":"refresh"}))?;
    let temporary = std::env::temp_dir().join(format!("qingfeng-smoke-{}", std::process::id()));
    std::fs::create_dir_all(&temporary)?;
    let native = temporary.join("sample.qf");
    let csv = temporary.join("export.csv");
    call(native!({"op":"save", "path":native}))?;
    call(native!({"op":"set_cell","row":1,"column":"Yield","value":"17"}))?;
    call(native!({"op":"export", "path":csv}))?;
    assert!(csv.is_file());
    let restored = call(native!({"op":"revert", "path":native}))?
        .snapshot
        .unwrap();
    assert_eq!(restored.page.rows[0][1], "91.5");
    assert_ne!(restored.table_generation, sample.table_generation);
    std::fs::remove_dir_all(temporary)?;
    println!(
        "PASS: jlrs startup, empty table, Julia script/output, sample, edit, analysis, report, PNG plots, cache, error recovery, save/export/revert"
    );
    Ok(())
}
