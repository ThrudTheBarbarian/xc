#!/usr/bin/env python3
# fake_idle.py — a fake session-bus idle service for run_system_state.sh
# (#2113). It owns org.gnome.Mutter.IdleMonitor (GetIdletime, u64
# milliseconds) and/or org.freedesktop.ScreenSaver (GetSessionIdleTime, u32
# seconds) on the session bus in DBUS_SESSION_BUS_ADDRESS, and answers each
# call with the integer in the file named by FAKE_IDLE_FILE, so the test can
# move the idle time between calls.
#
#   fake_idle.py gnome|screen|both
import os
import sys

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

mode = sys.argv[1] if len(sys.argv) > 1 else "gnome"


def value():
    with open(os.environ["FAKE_IDLE_FILE"]) as f:
        return int(f.read().strip())


class IdleMonitor(dbus.service.Object):
    @dbus.service.method("org.gnome.Mutter.IdleMonitor", in_signature="", out_signature="t")
    def GetIdletime(self):
        return value()


class ScreenSaver(dbus.service.Object):
    @dbus.service.method("org.freedesktop.ScreenSaver", in_signature="", out_signature="u")
    def GetSessionIdleTime(self):
        return value()


DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
keep = []
if mode in ("gnome", "both"):
    keep.append(dbus.service.BusName("org.gnome.Mutter.IdleMonitor", bus))
    IdleMonitor(bus, "/org/gnome/Mutter/IdleMonitor/Core")
if mode in ("screen", "both"):
    keep.append(dbus.service.BusName("org.freedesktop.ScreenSaver", bus))
    ScreenSaver(bus, "/ScreenSaver")
print("ready", flush=True)
GLib.MainLoop().run()
