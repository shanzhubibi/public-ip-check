#![cfg_attr(
    all(not(debug_assertions), target_os = "windows"),
    windows_subsystem = "windows"
)]

mod lookup;
mod model;
mod network;

use model::{Model, Preferences, Snapshot};
use std::{
    fs,
    io::Read,
    path::{Path, PathBuf},
    sync::{Mutex, MutexGuard},
    time::Duration,
};
use tauri::{
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    AppHandle, Manager, State, WindowEvent,
};
use tauri_plugin_autostart::ManagerExt as AutostartExt;
use tauri_plugin_clipboard_manager::ClipboardExt;

const MAIN: &str = "main";
const INTERVALS: [u64; 3] = [30, 60, 300];

struct Desktop {
    model: Mutex<Model>,
    settings: PathBuf,
    tray_available: bool,
}

impl Desktop {
    fn model(&self) -> MutexGuard<'_, Model> {
        self.model.lock().unwrap_or_else(|error| error.into_inner())
    }
}

fn preferences(path: &Path) -> Preferences {
    let stored = (|| {
        let mut bytes = Vec::new();
        fs::File::open(path)
            .ok()?
            .take(4097)
            .read_to_end(&mut bytes)
            .ok()?;
        if bytes.len() > 4096 {
            return None;
        }
        serde_json::from_slice::<Preferences>(&bytes).ok()
    })();
    let mut options = stored.unwrap_or_default();
    if !INTERVALS.contains(&options.interval) {
        options.interval = 60;
    }
    options
}

fn save_preferences(path: &Path, options: Preferences) -> Result<(), &'static str> {
    let folder = path.parent().ok_or("无法保存设置")?;
    fs::create_dir_all(folder).map_err(|_| "无法保存设置")?;
    let temporary = path.with_extension("tmp");
    let body = serde_json::to_vec(&options).map_err(|_| "无法保存设置")?;
    fs::write(&temporary, body).map_err(|_| "无法保存设置")?;
    fs::rename(&temporary, path).map_err(|_| "无法保存设置")
}

fn open_panel(app: &AppHandle) {
    if let Some(window) = app.get_webview_window(MAIN) {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
    }
}

#[cfg(target_os = "linux")]
fn tray_host_available() -> bool {
    zbus::blocking::Connection::session()
        .ok()
        .and_then(|bus| {
            bus.call_method(
                Some("org.freedesktop.DBus"),
                "/org/freedesktop/DBus",
                Some("org.freedesktop.DBus"),
                "NameHasOwner",
                &("org.kde.StatusNotifierWatcher",),
            )
            .ok()?
            .body()
            .deserialize::<bool>()
            .ok()
        })
        .unwrap_or(false)
}

#[cfg(not(target_os = "linux"))]
fn tray_host_available() -> bool {
    true
}

fn install_tray(app: &AppHandle) -> bool {
    if !tray_host_available() {
        return false;
    }
    let Some(icon) = app.default_window_icon().cloned() else {
        return false;
    };
    let create = || -> tauri::Result<()> {
        let show = MenuItem::with_id(app, "show", "打开 Public IP Check", true, None::<&str>)?;
        let quit = MenuItem::with_id(app, "quit", "退出 Public IP Check", true, None::<&str>)?;
        let menu = Menu::with_items(app, &[&show, &quit])?;
        let tray = TrayIconBuilder::with_id("public-ip-check")
            .icon(icon)
            .tooltip("Public IP Check")
            .menu(&menu)
            .on_menu_event(|app, event| match event.id().as_ref() {
                "show" => open_panel(app),
                "quit" => app.exit(0),
                _ => {}
            });
        #[cfg(not(target_os = "linux"))]
        let tray = tray
            .show_menu_on_left_click(false)
            .on_tray_icon_event(|tray, event| {
                use tauri::tray::{MouseButton, MouseButtonState, TrayIconEvent};
                if let TrayIconEvent::Click {
                    button: MouseButton::Left,
                    button_state: MouseButtonState::Up,
                    ..
                } = event
                {
                    open_panel(tray.app_handle());
                }
            });
        tray.build(app)?;
        Ok(())
    };
    create().is_ok()
}

fn start_refresh(app: &AppHandle, force: bool) {
    let desktop = app.state::<Desktop>();
    let mut model = desktop.model();
    let Some(generation) = model.start(force) else {
        return;
    };
    let app = app.clone();
    model.refresh_task = Some(tauri::async_runtime::spawn(async move {
        let address = lookup::address().await;
        let updated = app.state::<Desktop>().model().finish(generation, address);
        if updated {
            start_location(&app);
        }
    }));
}

fn start_location(app: &AppHandle) {
    let desktop = app.state::<Desktop>();
    let mut model = desktop.model();
    let Some(address) = model.geo_address() else {
        return;
    };
    let generation = model.geo_generation;
    let app = app.clone();
    model.geo_task = Some(tauri::async_runtime::spawn(async move {
        let location = lookup::location(address).await;
        app.state::<Desktop>()
            .model()
            .finish_geo(generation, address, location);
    }));
}

#[tauri::command]
fn snapshot(app: AppHandle, state: State<'_, Desktop>) -> Snapshot {
    state.model().snapshot(app.autolaunch().is_enabled().ok())
}

#[tauri::command]
fn refresh_now(app: AppHandle) {
    start_refresh(&app, true);
}

#[tauri::command]
fn update_preferences(
    app: AppHandle,
    state: State<'_, Desktop>,
    options: Preferences,
) -> Result<(), &'static str> {
    if !INTERVALS.contains(&options.interval) {
        return Err("刷新间隔无效");
    }
    {
        let mut model = state.model();
        save_preferences(&state.settings, options)?;
        model.set_preferences(options);
    }
    start_location(&app);
    Ok(())
}

#[tauri::command]
fn copy_ip(app: AppHandle, state: State<'_, Desktop>) -> Result<(), &'static str> {
    let model = state.model();
    let value = model.visible_address().ok_or("没有可复制的地址")?;
    app.clipboard()
        .write_text(value)
        .map_err(|_| "无法写入剪贴板")
}

#[tauri::command]
fn set_autostart(app: AppHandle, enabled: bool) -> Result<(), &'static str> {
    let manager = app.autolaunch();
    let result = if enabled {
        manager.enable()
    } else {
        manager.disable()
    };
    result.map_err(|_| "无法更改登录启动设置")
}

#[tauri::command]
fn quit(app: AppHandle) {
    app.exit(0);
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            open_panel(app)
        }))
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(
            tauri_plugin_autostart::Builder::new()
                .arg("--autostart")
                .build(),
        )
        .invoke_handler(tauri::generate_handler![
            snapshot,
            refresh_now,
            update_preferences,
            copy_ip,
            set_autostart,
            quit
        ])
        .setup(|app| {
            let handle = app.handle().clone();
            let settings = app.path().app_config_dir()?.join("preferences.json");
            let tray_available = install_tray(&handle);
            app.manage(Desktop {
                model: Mutex::new(Model::new(preferences(&settings))),
                settings,
                tray_available,
            });
            if !tray_available || !std::env::args().any(|arg| arg == "--autostart") {
                open_panel(&handle);
            }
            tauri::async_runtime::spawn(async move {
                let mut network = network::current();
                start_refresh(&handle, false);
                loop {
                    tokio::time::sleep(Duration::from_secs(1)).await;
                    let current = network::current();
                    if network != current {
                        network = current;
                        handle.state::<Desktop>().model().network_changed();
                    }
                    start_refresh(&handle, false);
                }
            });
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                if window.state::<Desktop>().tray_available {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .run(tauri::generate_context!())
        .expect("Could not start Public IP Check");
}
