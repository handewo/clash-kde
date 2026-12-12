#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""
Checks what the application sends to the notification server.

    scripts/notify-check.py

Runs `clash-kde --notify` and compares the Notify call it makes with what the
specification and Plasma expect. Where the call is observed depends on the
session:

- No notification server yet (a session without a desktop, continuous
  integration): this script stands in for the server and takes the call.
- A real server is running (a Plasma session): the call is read off the
  session bus with `dbus-monitor`, so the notification is really shown.
  One notification appears on the desktop each time.

Exit code 0 pass, 1 fail.
"""

import json
import subprocess
import sys

import gi

gi.require_version("GLib", "2.0")
gi.require_version("Gio", "2.0")
from gi.repository import GLib, Gio  # noqa: E402

BINARY = "./target/debug/clash-kde"
NAME = "org.freedesktop.Notifications"
PATH = "/org/freedesktop/Notifications"
SUMMARY = "clash-kde check"
BODY = "If you can read this, notifications work."

INTROSPECTION = Gio.DBusNodeInfo.new_for_xml(
    f"""
    <node>
      <interface name="{NAME}">
        <method name="Notify">
          <arg type="s" name="app_name" direction="in"/>
          <arg type="u" name="replaces_id" direction="in"/>
          <arg type="s" name="app_icon" direction="in"/>
          <arg type="s" name="summary" direction="in"/>
          <arg type="s" name="body" direction="in"/>
          <arg type="as" name="actions" direction="in"/>
          <arg type="a{{sv}}" name="hints" direction="in"/>
          <arg type="i" name="expire_timeout" direction="in"/>
          <arg type="u" name="id" direction="out"/>
        </method>
        <method name="CloseNotification">
          <arg type="u" name="id" direction="in"/>
        </method>
        <method name="GetCapabilities">
          <arg type="as" name="capabilities" direction="out"/>
        </method>
        <signal name="NotificationClosed">
          <arg type="u"/>
          <arg type="u"/>
        </signal>
      </interface>
    </node>
    """
)

# The id the stand-in answers with; the application has to report it back.
NOTIFICATION_ID = 42

# Asked on the session bus, like everything else here.
dbus_daemon = Gio.DBusProxy.new_for_bus_sync(
    Gio.BusType.SESSION,
    Gio.DBusProxyFlags.NONE,
    None,
    "org.freedesktop.DBus",
    "/org/freedesktop/DBus",
    "org.freedesktop.DBus",
    None,
)


def name_has_owner() -> bool:
    """Whether a notification server is running, asked on the bus the check uses."""
    try:
        Gio.DBusProxy.call_sync(
            dbus_daemon,
            "GetNameOwner",
            GLib.Variant("(s)", (NAME,)),
            Gio.DBusCallFlags.NONE,
            -1,
            None,
        )
    except GLib.Error:
        return False
    return True


class StandIn:
    """Takes the place of the notification server."""

    def __init__(self) -> None:
        self.received: list[dict] = []
        self.owner_id: int | None = None
        self.ready = False
        self.lost = False
        self.error: Exception | None = None

    def start(self) -> bool:
        def on_name_acquired(connection: Gio.DBusConnection, name: str) -> None:
            def on_method_call(conn, sender, path, interface, method, parameters, invocation) -> bool:
                self.handle(conn, sender, path, interface, method, parameters, invocation)
                return True

            try:
                connection.register_object_with_closures2(
                    PATH, INTROSPECTION.lookup_interface(NAME), on_method_call, None, None
                )
            except Exception as error:  # reported by start()
                self.error = error
                return
            self.ready = True

        def on_name_lost(connection, name) -> None:
            # Someone else owns the name: a real notification server.
            self.lost = True

        self.owner_id = Gio.bus_own_name(
            Gio.BusType.SESSION, NAME, Gio.BusNameOwnerFlags.NONE, on_name_acquired, None, on_name_lost
        )
        if self.owner_id == 0:
            return False

        # Give the bus a moment to hand out the name, or to refuse it.
        deadline = GLib.get_monotonic_time() + 5_000_000
        while not self.ready and not self.lost and self.error is None and GLib.get_monotonic_time() < deadline:
            GLib.MainContext.default().iteration(False)
        if self.error is not None:
            raise self.error
        return self.ready

    def stop(self) -> None:
        if self.owner_id is not None:
            Gio.bus_unown_name(self.owner_id)

    def handle(self, connection, sender, path, interface, method, parameters, invocation) -> None:
        # With this API the method arrives as its name.
        if method != "Notify":
            invocation.return_value(None)
            return
        app, replaces, icon, summary, body, actions, hints, timeout = parameters.unpack()
        self.received.append(
            {
                "app_name": app,
                "replaces_id": replaces,
                "app_icon": icon,
                "summary": summary,
                "body": body,
                "actions": actions,
                # `unpack` has already resolved the variants in the hints.
                "hints": dict(hints),
                "expire_timeout": timeout,
            }
        )
        invocation.return_value(GLib.Variant("(u)", (NOTIFICATION_ID,)))


class BusReader:
    """Reads the Notify calls that pass on the session bus."""

    def __init__(self) -> None:
        self.calls: list[dict] = []
        self.monitor = subprocess.Popen(
            [
                "dbus-monitor",
                "--session",
                f"type='method_call',interface='{NAME}'",
            ],
            stdout=subprocess.PIPE,
            text=True,
        )
        self.buffer: list[str] = []

    def drain(self) -> None:
        import select

        while True:
            ready, _, _ = select.select([self.monitor.stdout], [], [], 0)
            if not ready:
                return
            line = self.monitor.stdout.readline()
            if not line:
                return
            self.buffer.append(line.rstrip("\n"))
            self.take_calls()

    def take_calls(self) -> None:
        """Parses every complete call at the start of the buffer."""
        while True:
            start = next((i for i, line in enumerate(self.buffer) if "member=Notify" in line), None)
            if start is None:
                del self.buffer[: max(0, len(self.buffer) - 1)]
                return
            arguments, used = parse_values(self.buffer[start + 1 :])
            if arguments is None:
                # Not all of the call has arrived yet.
                del self.buffer[:start]
                return
            del self.buffer[: start + 1 + used]
            self.record(arguments)

    def record(self, arguments: list) -> None:
        app, replaces, icon, summary, body, actions, hints, timeout = arguments
        self.calls.append(
            {
                "app_name": app,
                "replaces_id": replaces,
                "app_icon": icon,
                "summary": summary,
                "body": body,
                "actions": actions,
                "hints": dict(hints),
                "expire_timeout": timeout,
            }
        )

    def stop(self) -> None:
        # `dbus-monitor` buffers what it prints on a pipe: the listing is
        # complete only once it has exited.
        self.monitor.terminate()
        self.monitor.wait()
        self.drain()


def parse_values(lines: list[str]):
    """The arguments of a method call, as `dbus-monitor` lists them.

    Returns `(values, number of lines used)`, or `(None, 0)` when the listing
    is not complete yet.
    """
    position = 0

    def fail_incomplete() -> None:
        raise EOFError

    def value() -> object:
        nonlocal position
        if position >= len(lines):
            fail_incomplete()
        line = lines[position].strip()
        position += 1
        kind, _, rest = line.partition(" ")
        rest = rest.strip()
        if kind == "array":
            if not rest.startswith("["):
                fail_incomplete()
            items = []
            while True:
                if position >= len(lines):
                    fail_incomplete()
                if lines[position].strip() == "]":
                    position += 1
                    return items
                items.append(value())
        if kind == "dict":
            if not rest.startswith("entry("):
                fail_incomplete()
            key = value()
            item = value()
            if position >= len(lines):
                fail_incomplete()
            if lines[position].strip() != ")":
                fail_incomplete()
            position += 1
            return (key, item)
        if kind == "variant":
            kind, _, rest = rest.partition(" ")
            rest = rest.strip()
        if kind == "string":
            return unquote(rest)
        if kind in ("uint32", "int32", "uint64", "int64", "byte", "uint16", "int16"):
            return int(rest)
        if kind == "boolean":
            return rest == "true"
        if kind == "double":
            return float(rest)
        raise ValueError(f"cannot read a D-Bus value of kind {kind!r}")

    try:
        arguments = [value() for _ in range(8)]
    except EOFError:
        return None, 0
    return arguments, position


def unquote(text: str) -> str:
    if len(text) < 2 or not (text.startswith('"') and text.endswith('"')):
        raise ValueError(f"not a string as dbus-monitor writes it: {text!r}")
    return text[1:-1].replace('\\"', '"').replace("\\\\", "\\")


def check_call(call: dict) -> list[str]:
    expected = {
        "app_name": "Clash KDE",
        "replaces_id": 0,
        "app_icon": "io.github.handewo.clash-kde",
        "summary": SUMMARY,
        "body": BODY,
        "actions": [],
        "expire_timeout": -1,
    }
    failures = [f"{key} is {call[key]!r}, expected {value!r}" for key, value in expected.items() if call[key] != value]
    if call["hints"].get("desktop-entry") != "io.github.handewo.clash-kde":
        failures.append(f"hints are {call['hints']!r}, expected a desktop-entry of 'io.github.handewo.clash-kde'")
    return failures


def main() -> int:
    real_server = name_has_owner()
    reader = None
    stand_in = None
    if real_server:
        reader = BusReader()
    else:
        stand_in = StandIn()
        if not stand_in.start():
            print("notify-check: FAIL: could not take the place of the notification server")
            return 1

    process = subprocess.Popen(
        [BINARY, "--notify", SUMMARY, BODY],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )

    if real_server:
        # The call is shown by the real server; nothing to serve here.
        try:
            _, stderr = process.communicate(timeout=30)
        except subprocess.TimeoutExpired:
            process.kill()
            _, stderr = process.communicate()
        reader.stop()
        calls = reader.calls
        mode = "as seen on the session bus"
    else:
        # Serve the bus while the application runs; the child watch wakes the loop
        # when it exits, and the timeout keeps a hang from becoming a stuck check.
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, process.pid, lambda *unused: None)

        def give_up() -> bool:
            process.kill()
            return False

        GLib.timeout_add_seconds(30, give_up)
        while process.poll() is None:
            GLib.MainContext.default().iteration(True)
        _, stderr = process.communicate()
        stand_in.stop()
        calls = [call for call in stand_in.received if call["summary"] == SUMMARY]
        mode = "as taken by the stand-in server"

    failures = []
    if process.returncode != 0:
        failures.append(f"clash-kde --notify exited with {process.returncode}: {stderr.strip()}")
    if len(calls) != 1:
        failures.append(f"expected exactly one Notify call, got {len(calls)}")
    else:
        failures.extend(check_call(calls[0]))
        if not real_server and f"notification {NOTIFICATION_ID} shown" not in stderr:
            failures.append(f"the application did not report the server's id: {stderr.strip()!r}")

    if failures:
        for failure in failures:
            print(f"notify-check: FAIL: {failure}")
        return 1
    print(f"notify-check: PASS ({mode}): {json.dumps(calls[0])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
