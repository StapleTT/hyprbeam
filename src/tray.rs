//! The item in the desktop's bar: whether somebody watches, the way to the dashboard, and an end to hyprbeam.
use crate::server::Host;
use ksni::menu::StandardItem;
use ksni::{Icon, MenuItem, ToolTip, Tray, TrayMethods};
use std::sync::Arc;

struct Item {
    dashboard: String,
    /// The name of the device that shows the stream.
    watching: Option<String>,
}

impl Item {
    fn open(&self) {
        // Not a helper, as the browser stays when hyprbeam ends.
        let open = tokio::process::Command::new("xdg-open").arg(&self.dashboard).spawn();
        if let Err(error) = open {
            eprintln!("cannot open the dashboard: {error}");
        }
    }
}

impl Tray for Item {
    fn id(&self) -> String {
        "hyprbeam".into()
    }

    fn title(&self) -> String {
        "hyprbeam".into()
    }

    fn icon_pixmap(&self) -> Vec<Icon> {
        let data = include_bytes!("../logo/tray.argb").to_vec(); // logo/make.py makes it
        vec![Icon { width: 64, height: 64, data }]
    }

    fn tool_tip(&self) -> ToolTip {
        ToolTip {
            title: "hyprbeam".into(),
            description: self
                .watching
                .as_ref()
                .map_or("Nobody is watching".into(), |name| format!("{name} is watching")),
            ..Default::default()
        }
    }

    fn activate(&mut self, _x: i32, _y: i32, _token: Option<String>) {
        self.open();
    }

    fn menu(&self) -> Vec<MenuItem<Self>> {
        let open = StandardItem {
            label: "Open dashboard".into(),
            activate: Box::new(|item: &mut Self, _| item.open()),
            ..Default::default()
        };
        // A viewer sees the bar as well, and could not come back after stopping it.
        if let Some(name) = &self.watching {
            let state = StandardItem {
                label: format!("{} is watching", name.replace('_', "__")), // one alone would underline the next letter
                enabled: false,
                ..Default::default()
            };
            return vec![state.into(), MenuItem::Separator, open.into()];
        }
        let stop = StandardItem {
            label: "Stop hyprbeam".into(),
            // As systemd does it, which then does not start it again.
            activate: Box::new(|_, _| {
                let _ = rustix::process::kill_process(rustix::process::getpid(), rustix::process::Signal::TERM);
            }),
            ..Default::default()
        };
        vec![open.into(), stop.into()]
    }
}

/// Keeps the item up to date. It appears once there is a bar for it.
pub async fn show(host: Arc<Host>, dashboard: String) {
    let watching = || {
        let id = host.watching()?;
        host.devices.all().into_iter().find(|d| d.id == id).map(|d| d.name)
    };
    let mut viewers = host.viewers();
    let item = Item {
        dashboard,
        watching: watching(),
    };
    let handle = match item.assume_sni_available(true).spawn().await {
        Ok(handle) => handle,
        Err(error) => return eprintln!("no item in the bar: {error}"),
    };
    while viewers.changed().await.is_ok() {
        let now = watching();
        handle.update(|item| item.watching = now).await;
    }
}
