// A bar for tests, with nothing but the items that programs put there.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets

PanelWindow {
    id: bar
    readonly property var item: SystemTray.items.values.find((i) => i.id === "hyprbeam") ?? null
    anchors { top: true; left: true }
    implicitWidth: 40
    implicitHeight: 40
    color: "black"
    IconImage {
        anchors.centerIn: parent
        implicitSize: 20
        source: bar.item?.icon ?? ""
    }
    QsMenuOpener { id: menu; menu: bar.item?.menu ?? null }
    IpcHandler {
        target: "tray"
        function look(): string {
            const entries = menu.children.values.map((e) => e.isSeparator ? "-" : `${e.text}${e.enabled ? "" : " (off)"}`);
            return JSON.stringify(bar.item && { title: bar.item.title, tip: `${bar.item.tooltipTitle}: ${bar.item.tooltipDescription}`, icon: bar.item.icon !== "", entries });
        }
        function click(): void { bar.item.activate(); }
        function choose(text: string): void { menu.children.values.find((e) => e.text === text).triggered(); }
    }
}
