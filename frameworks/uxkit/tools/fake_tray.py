#!/usr/bin/env python3
# fake_tray.py — a fake StatusNotifierWatcher and tray host for run_gtk_tray.sh (#2115).
#
# Owns org.kde.StatusNotifierWatcher on the session bus (DBUS_SESSION_BUS_ADDRESS) and waits for an
# item to call RegisterStatusNotifierItem.  Then it acts as the tray host: it checks the item's
# org.kde.StatusNotifierItem properties and its picture, reads its com.canonical.dbusmenu layout, sends
# Event for menu items (picked, disabled, separator, submenu, missing), Activate, SecondaryActivate and
# ContextMenu, has the app hide, show and redraw the item, and watches the signals (LayoutUpdated,
# NewToolTip, NewStatus, NewIcon, PropertiesChanged).  The app (test_sni.xc) is the other half: both
# sides print ok/FAIL lines, and the script prints PASS or FAIL and exits 0 only when every check held.
import sys
import time
import warnings

import gi

warnings.filterwarnings("ignore", category=DeprecationWarning)  # register_object still works, quieter

from gi.repository import Gio, GLib

WATCHER = "org.kde.StatusNotifierWatcher"
SNI = "org.kde.StatusNotifierItem"
MENU = "com.canonical.dbusmenu"
PROPS = "org.freedesktop.DBus.Properties"

WATCHER_XML = """<node>
  <interface name="org.kde.StatusNotifierWatcher">
    <method name="RegisterStatusNotifierItem"><arg name="service" type="s" direction="in"/></method>
    <method name="RegisterStatusNotifierHost"><arg name="service" type="s" direction="in"/></method>
    <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
    <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
    <property name="ProtocolVersion" type="i" access="read"/>
    <signal name="StatusNotifierItemRegistered"><arg name="service" type="s"/></signal>
    <signal name="StatusNotifierItemUnregistered"><arg name="service" type="s"/></signal>
    <signal name="StatusNotifierHostRegistered"/>
  </interface>
</node>"""

fails = 0


def ck(ok, what):
    global fails
    print(("  ok   " if ok else "  FAIL ") + what, flush=True)
    if not ok:
        fails += 1


def deep(v):
    if isinstance(v, GLib.Variant):
        return deep(v.unpack())
    if isinstance(v, tuple):
        return tuple(deep(x) for x in v)
    if isinstance(v, list):
        return [deep(x) for x in v]
    if isinstance(v, dict):
        return {deep(k): deep(x) for k, x in v.items()}
    return v


def as_bytes(x):
    if isinstance(x, bytes):
        return x
    if isinstance(x, str):
        return x.encode("latin-1")
    return bytes(x)


bus = None
ctx = None
events = []  # every signal seen: (name, deep-unpacked parameters)


def on_signal(conn, sender, path, iface, signal, params):
    try:
        val = deep(params) if params is not None else ()
    except Exception:
        val = ()
    events.append((signal, val))


def pump(seconds):
    end = time.time() + seconds
    while True:
        while ctx.pending():
            ctx.iteration(False)
        if time.time() >= end:
            return
        time.sleep(0.01)


def wait_pred(pred, timeout=4.0):
    """Pump the main context until pred() is true, or timeout; True when it held."""
    end = time.time() + timeout
    while True:
        while ctx.pending():
            ctx.iteration(False)
        if pred():
            return True
        if time.time() >= end:
            return False
        time.sleep(0.01)


def call(dest, path, iface, method, sig, args, reply):
    v = GLib.Variant(sig, args) if sig else None
    r = bus.call_sync(dest, path, iface, method, v, GLib.VariantType.new(reply), Gio.DBusCallFlags.NONE, 5000, None)
    return deep(r.unpack()) if r is not None else ()


def get_prop(busname, path, iface, name):
    return call(busname, path, PROPS, "Get", "(ss)", (iface, name), "(v)")[0]


def get_all(busname, path, iface):
    return call(busname, path, PROPS, "GetAll", "(s)", (iface,), "(a{sv})")[0]


def main():
    global bus, ctx
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    ctx = GLib.MainContext.default()
    res = call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName", "(su)", (WATCHER, 0), "(u)")
    if res[0] not in (1, 4):
        print("FAIL: could not own %s" % WATCHER, flush=True)
        return 1
    reg = {}

    def watcher_call(conn, sender, path, iface, method, params, invocation):
        if method == "RegisterStatusNotifierItem":
            service = params.unpack()[0]
            if service.startswith("/"):
                reg["bus"], reg["path"] = sender, service
            else:
                reg["bus"], reg["path"] = service, "/StatusNotifierItem"
        invocation.return_value(None)

    def watcher_get(conn, sender, path, iface, prop, error):
        if prop == "RegisteredStatusNotifierItems":
            return GLib.Variant("as", ["%s/StatusNotifierItem" % reg["bus"]] if "bus" in reg else [])
        if prop == "IsStatusNotifierHostRegistered":
            return GLib.Variant("b", True)
        if prop == "ProtocolVersion":
            return GLib.Variant("i", 0)
        return None

    node = Gio.DBusNodeInfo.new_for_xml(WATCHER_XML)
    bus.register_object("/StatusNotifierWatcher", node.interfaces[0], watcher_call, watcher_get, None)
    print("ready", flush=True)
    if not wait_pred(lambda: "bus" in reg, 25.0):
        print("FAIL: no item registered with the watcher", flush=True)
        return 1
    busname, path = reg["bus"], reg["path"]
    ck(path == "/StatusNotifierItem", "RegisterStatusNotifierItem: the item's object path /StatusNotifierItem")

    for iface, name in [(SNI, "NewIcon"), (SNI, "NewToolTip"), (SNI, "NewTitle"), (SNI, "NewStatus"),
                        (MENU, "LayoutUpdated"), (PROPS, "PropertiesChanged")]:
        bus.signal_subscribe(busname, iface, name, None, None, Gio.DBusSignalFlags.NONE, on_signal)
    pump(0.15)  # let the subscription's AddMatch go out

    def since(mark, name):
        return [e for e in events[mark:] if e[0] == name]

    # ── the item's properties ─────────────────────────────────────────────────
    props = get_all(busname, path, SNI)
    ck(isinstance(props.get("Id"), str) and len(props["Id"]) > 0, "Id: a name (%r)" % props.get("Id"))
    ck(props.get("Category") == "ApplicationStatus", "Category: ApplicationStatus")
    ck(props.get("Status") == "Active", "Status: Active")
    ck(props.get("Title") == "Mail", "Title: the accessibility label, Mail")
    ck(props.get("Menu") == "/MenuBar", "Menu: /MenuBar")
    ck(props.get("ItemIsMenu") is True, "ItemIsMenu: true (a menu, and no onClick yet)")
    ck(props.get("IconName") == "", "IconName: empty (the picture is an IconPixmap)")
    pix = props.get("IconPixmap") or []
    okpix = (len(pix) == 1 and pix[0][0] == 16 and pix[0][1] == 16 and len(as_bytes(pix[0][2])) == 16 * 16 * 4
             and as_bytes(pix[0][2])[:4] == b"\xff\x20\x40\x80" and as_bytes(pix[0][2])[-4:] == b"\xff\x20\x40\x80")
    ck(okpix, "IconPixmap: a 16x16 ARGB32 picture, 0xAARRGGBB sent as the bytes A, R, G, B (ff 20 40 80)")
    tip = props.get("ToolTip")
    oktip = (isinstance(tip, tuple) and len(tip) == 4 and tip[0] == "" and len(tip[1]) == 1
             and tip[1][0][0] == 16 and as_bytes(tip[1][0][2])[:4] == b"\xff\x20\x40\x80"
             and tip[2] == "Mail" and tip[3] == "3 unread (3)")
    ck(oktip, "ToolTip: icon '', the picture, title Mail, text \"3 unread (3)\" (the badge in brackets)")

    # ── the DBusMenu ──────────────────────────────────────────────────────────
    def layout(depth=-1, parent=0, names=()):
        r = call(busname, "/MenuBar", MENU, "GetLayout", "(iias)", (parent, depth, list(names)), "(u(ia{sv}av))")
        return r[0], r[1]

    def ev(nid, evid="clicked"):
        call(busname, "/MenuBar", MENU, "Event", "(isvu)", (nid, evid, GLib.Variant("s", ""), 0), "()")

    rev, root = layout()
    kids = root[2]
    labels = [c[1].get("label") if c[1].get("type") != "separator" else "-" for c in kids]
    ck(root[0] == 0 and labels == ["Open", "-", "Show Count", "More", "Arm Click", "Hide", "Show", "New Icon", "Quit"],
       "GetLayout: the root and its nine items in order (%r)" % (labels,))
    open_it, sep_it, sc, more = kids[0], kids[1], kids[2], kids[3]
    ck([c[0] for c in kids] == [1, 2, 3, 4, 8, 9, 10, 11, 12], "the DBusMenu ids are the pre-order positions (1..12)")
    ck(open_it[1].get("enabled") is True and open_it[1].get("visible") is True and "toggle-type" not in open_it[1],
       "Open: an enabled plain item")
    ck(sep_it[1].get("type") == "separator" and "label" not in sep_it[1], "the separator: type separator")
    ck(sc[1].get("label") == "Show Count" and sc[1].get("toggle-type") == "checkmark" and sc[1].get("toggle-state") == 1,
       "Show Count: a checked toggle (checkmark, state 1)")
    ck(more[1].get("children-display") == "submenu" and more[1].get("enabled") is True, "More: a submenu")
    subk = more[2]
    ck([c[1].get("label") if c[1].get("type") != "separator" else "-" for c in subk] == ["Details", "-", "Locked"]
       and [c[0] for c in subk] == [5, 6, 7], "More's children: Details (5), a separator (6), Locked (7)")
    ck(subk[0][1].get("enabled") is True and subk[2][1].get("enabled") is False, "Details enabled; Locked disabled")
    rev1, root1 = layout(depth=1)
    k1 = root1[2]
    ck(len(k1) == 9 and len(k1[3][2]) == 0, "GetLayout depth 1: the top-level items, the submenu without its children")
    revn, rootn = layout(names=("label",))
    ck(rootn[2][0][1] == {"label": "Open"}, "GetLayout with propertyNames [label]: only the labels")
    revn, rootn = layout(names=("enabled", "toggle-state"))
    ck(rootn[2][0][1] == {"enabled": True} and rootn[2][2][1] == {"enabled": True, "toggle-state": 1},
       "GetLayout with propertyNames [enabled, toggle-state]: just those")
    r = call(busname, "/MenuBar", MENU, "GetProperty", "(is)", (1, "label"), "(v)")
    ck(r[0] == "Open", "GetProperty(1, label): Open")
    r = call(busname, "/MenuBar", MENU, "GetGroupProperties", "(aias)", ([3, 4], []), "(a(ia{sv}))")
    gp = dict(r[0])
    ck(gp.get(3, {}).get("label") == "Show Count" and gp.get(4, {}).get("children-display") == "submenu",
       "GetGroupProperties([3, 4]): their labels and roles")
    r = call(busname, "/MenuBar", MENU, "AboutToShow", "(i)", (0,), "(b)")
    ck(r[0] is False, "AboutToShow(0): no update (the menu is as last pushed)")

    # ── picking Show Count: checked off, pushed again → LayoutUpdated ─────────
    mark = len(events)
    ev(3)
    got = wait_pred(lambda: bool(since(mark, "LayoutUpdated")), 4.0)
    layout_ev = since(mark, "LayoutUpdated")
    ck(got and layout_ev[0][1][1] == 0 and layout_ev[0][1][0] >= rev + 1,
       "Event(Show Count, clicked): LayoutUpdated (revision %s, parent 0)" % (layout_ev[0][1][0] if layout_ev else "none"))
    rev2, root2 = layout()
    sc2 = root2[2][2]
    ck(sc2[1].get("label") == "Show Count" and "toggle-type" not in sc2[1] and "toggle-state" not in sc2[1],
       "the layout read again: Show Count is no longer a checked toggle")

    # ── Open: tooltip and count change; the Quit item's title changes in place ─
    mark = len(events)
    ev(1)
    got = wait_pred(lambda: bool(since(mark, "NewToolTip")), 4.0)
    pump(0.1)  # let the rest of this action's signals land before the next mark
    tip = get_prop(busname, path, SNI, "ToolTip")
    ck(got, "Event(Open, clicked): NewToolTip")
    ck(tip[2] == "Mail" and tip[3] == "opened once (4)", "ToolTip text: \"opened once (4)\" (the new tooltip, then the count 4)")
    r = call(busname, "/MenuBar", MENU, "AboutToShow", "(i)", (0,), "(b)")
    ck(r[0] is True, "AboutToShow(0): needUpdate true (Quit's title changed in place: the menu is asked again)")
    rev3, root3 = layout()
    last = root3[2][-1]
    ck(last[0] == 12 and last[1].get("label") == "Quit Now", "the layout read again: the last item is \"Quit Now\"")

    # ── Details (in the submenu) ───────────────────────────────────────────────
    mark = len(events)
    ev(5)
    got = wait_pred(lambda: bool(since(mark, "NewToolTip")), 4.0)
    pump(0.1)
    tip = get_prop(busname, path, SNI, "ToolTip")
    ck(got, "Event(Details, clicked): NewToolTip")
    ck(tip[3] == "details (4)", "ToolTip text: \"details (4)\" (a submenu's item fired)")

    # ── the ones that must not fire ────────────────────────────────────────────
    pump(0.15)
    mark = len(events)
    ev(7)  # Locked: disabled
    ev(2)  # a separator
    ev(4)  # a submenu
    ev(99)  # no such item
    pump(0.5)
    tip = get_prop(busname, path, SNI, "ToolTip")
    ck(tip[3] == "details (4)" and not since(mark, "NewToolTip"),
       "Event on a disabled item, a separator, a submenu and a missing id: nothing fires")

    # ── Arm Click: onClick set → ItemIsMenu false; Activate and SecondaryActivate call it ──
    ev(8)
    ck(get_prop(busname, path, SNI, "ItemIsMenu") is False, "Event(Arm Click): onClick set: ItemIsMenu reads false")
    pump(0.15)
    mark = len(events)
    call(busname, path, SNI, "Activate", "(ii)", (0, 0), "()")
    got = wait_pred(lambda: bool(since(mark, "NewToolTip")), 4.0)
    pump(0.1)
    tip = get_prop(busname, path, SNI, "ToolTip")
    ck(got and tip[2] == "Mail" and tip[3] == "clicked 1",
       "Activate(0, 0): onClick ran: tooltip \"clicked 1\", the count cleared")
    mark = len(events)
    call(busname, path, SNI, "SecondaryActivate", "(ii)", (0, 0), "()")
    got = wait_pred(lambda: bool(since(mark, "NewToolTip")), 4.0)
    pump(0.1)
    tip = get_prop(busname, path, SNI, "ToolTip")
    ck(got and tip[3] == "clicked 2", "SecondaryActivate(0, 0): onClick ran again: tooltip \"clicked 2\"")
    call(busname, path, SNI, "ContextMenu", "(ii)", (0, 0), "()")
    pump(0.2)
    ck(get_prop(busname, path, SNI, "Status") == "Active", "ContextMenu(0, 0): the item is still there and Active")

    # ── hide and show: Status Active/Passive, PropertiesChanged and NewStatus ───
    pump(0.15)
    mark = len(events)
    ev(9)
    got = wait_pred(lambda: any(isinstance(e[1], tuple) and len(e[1]) > 1 and isinstance(e[1][1], dict)
                                and e[1][1].get("Status") == "Passive" for e in since(mark, "PropertiesChanged")), 4.0)
    ck(got, "Event(Hide): PropertiesChanged Status Passive")
    got = wait_pred(lambda: any(e[1] == ("Passive",) for e in since(mark, "NewStatus")), 2.0)
    ck(got, "...and NewStatus Passive")
    ck(get_prop(busname, path, SNI, "Status") == "Passive", "Status reads Passive")
    mark = len(events)
    ev(10)
    got = wait_pred(lambda: any(isinstance(e[1], tuple) and len(e[1]) > 1 and isinstance(e[1][1], dict)
                                and e[1][1].get("Status") == "Active" for e in since(mark, "PropertiesChanged")), 4.0)
    ck(got, "Event(Show): PropertiesChanged Status Active")
    got = wait_pred(lambda: any(e[1] == ("Active",) for e in since(mark, "NewStatus")), 2.0)
    ck(got, "...and NewStatus Active")
    ck(get_prop(busname, path, SNI, "Status") == "Active", "Status reads Active")

    # ── a new picture: NewIcon and IconPixmap ───────────────────────────────────
    pump(0.15)
    mark = len(events)
    ev(11)
    got = wait_pred(lambda: any(isinstance(e[1], tuple) and len(e[1]) > 1 and isinstance(e[1][1], dict)
                                and "IconPixmap" in e[1][1] for e in since(mark, "PropertiesChanged")), 4.0)
    ck(got, "Event(New Icon): PropertiesChanged IconPixmap")
    got = wait_pred(lambda: bool(since(mark, "NewIcon")), 2.0)
    ck(got, "...and NewIcon")
    pix = get_prop(busname, path, SNI, "IconPixmap")
    okpix = (pix and len(pix) == 1 and pix[0][0] == 16 and as_bytes(pix[0][2])[:4] == b"\xff\x11\x22\x33"
             and as_bytes(pix[0][2])[-4:] == b"\xff\x11\x22\x33")
    ck(bool(okpix), "IconPixmap reads the new colour (ff 11 22 33)")

    # ── Quit: the app prints its side and exits ─────────────────────────────────
    ev(12)
    gone = wait_pred(lambda: call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner",
                                  "(s)", (busname,), "(b)")[0] is False, 6.0)
    ck(gone, "Event(Quit): the app removed the item and exited (its bus name is gone)")

    print("PASS: tray host" if fails == 0 else "FAIL: %d check(s)" % fails, flush=True)
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
