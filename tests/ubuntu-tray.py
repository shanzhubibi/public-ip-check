"""Exercise the packaged application's tray menu in an isolated Xfce session."""

import os
import subprocess
import time
from contextlib import ExitStack
from pathlib import Path

import dbus

WATCHER = "org.kde.StatusNotifierWatcher"
PROPERTIES = "org.freedesktop.DBus.Properties"
MENU = "com.canonical.dbusmenu"
WINDOW_TITLE = "^Public IP Check$"
OPEN = "打开 Public IP Check"
QUIT = "退出 Public IP Check"


def wait_until(description, check, seconds=20):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            result = check()
            if result:
                return result
        except dbus.DBusException:
            pass
        time.sleep(0.2)
    raise AssertionError(description)


def start(stack, *args):
    process = subprocess.Popen(args)

    def stop():
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()

    stack.callback(stop)
    return process


def configure_panel():
    config = Path(os.environ["XDG_CONFIG_HOME"]) / "xfce4/xfconf/xfce-perchannel-xml"
    config.mkdir(parents=True)
    (config / "xfce4-panel.xml").write_text(
        """<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="p=6;x=0;y=0"/>
      <property name="plugin-ids" type="array"><value type="int" value="1"/></property>
    </property>
  </property>
  <property name="plugins" type="empty">
    <property name="plugin-1" type="string" value="systray"/>
  </property>
</channel>
""",
        encoding="utf-8",
    )


def window():
    result = subprocess.run(
        ["xdotool", "search", "--onlyvisible", "--name", WINDOW_TITLE],
        capture_output=True,
        text=True,
        timeout=5,
    )
    return next(iter(result.stdout.splitlines()), None)


def tray_items(watcher):
    return watcher.Get(WATCHER, "RegisteredStatusNotifierItems")


def app_menu(bus, watcher):
    for item in tray_items(watcher):
        name, sep, path = str(item).partition("/")
        item_path = f"/{path}" if sep else "/StatusNotifierItem"
        try:
            obj = bus.get_object(name, item_path, introspect=False)
            menu_path = dbus.Interface(obj, PROPERTIES).Get(
                "org.kde.StatusNotifierItem", "Menu"
            )
            menu = dbus.Interface(bus.get_object(name, menu_path, introspect=False), MENU)
            layout = menu.GetLayout(dbus.Int32(0), dbus.Int32(1), ["label"])
        except dbus.DBusException:
            continue
        commands = {
            str(props.get("label", "")).replace("_", ""): menu_id
            for menu_id, props, _ in layout[1][2]
        }
        if OPEN in commands and QUIT in commands:
            return item, menu, commands


def choose(menu, command):
    menu.Event(command, "clicked", dbus.Int32(0, variant_level=1), dbus.UInt32(0))


def main():
    configure_panel()
    bus = dbus.SessionBus()
    with ExitStack() as stack:
        start(stack, "xfwm4", "--compositor=off")
        start(stack, "xfce4-panel", "--disable-wm-check")
        wait_until(
            "Xfce StatusNotifier watcher did not start",
            lambda: bus.name_has_owner(WATCHER),
        )
        watcher = dbus.Interface(
            bus.get_object(WATCHER, "/StatusNotifierWatcher", introspect=False),
            PROPERTIES,
        )
        wait_until(
            "Xfce StatusNotifier host did not start",
            lambda: watcher.Get(WATCHER, "IsStatusNotifierHostRegistered"),
        )

        app = start(stack, "public-ip-check")
        first_window = wait_until("Application window did not open", window)
        item, menu, commands = wait_until(
            "App tray item or expected menu entries did not register",
            lambda: app_menu(bus, watcher),
        )
        print("Application opens and registers its menu with the Xfce tray.")

        subprocess.run(
            ["xdotool", "windowactivate", "--sync", first_window, "key", "--clearmodifiers", "alt+F4"],
            check=True,
            timeout=8,
        )
        wait_until("Window stayed visible after close", lambda: not window())
        assert app.poll() is None and item in tray_items(watcher), "App exited on window close"
        print("Closing the window leaves the application and tray item running.")

        choose(menu, commands[OPEN])
        wait_until("Tray menu failed to reopen the window", window)
        print("The tray menu reopens the window.")

        choose(menu, commands[QUIT])
        assert app.wait(timeout=15) == 0, "Tray exit returned a failure"
        wait_until("Tray item was not removed on exit", lambda: item not in tray_items(watcher))
        assert not window(), "Window remained after exit"
        print("The tray menu exits the process and removes the icon.")


if __name__ == "__main__":
    main()
