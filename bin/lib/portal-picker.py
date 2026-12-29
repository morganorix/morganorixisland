#!/usr/bin/env python3
"""Desktop portal window (org.freedesktop.portal.FileChooser), shared by bin/capture, bin/vpn and bin/film.

Usage: portal-picker.py folder START TITLE   prints the chosen folder ("~/…" under home)
       portal-picker.py conf START TITLE     prints the chosen .conf files, one absolute path per line
       portal-picker.py audio START TITLE    prints the chosen sound file
Exit codes: 0 chosen, 1 failure, 2 unknown kind, 3 no portal, 4 cancelled.
"""
import os, sys, secrets
from urllib.parse import unquote, urlparse
try:
    import gi
    gi.require_version("Gio", "2.0")
    from gi.repository import Gio, GLib
except (ImportError, ValueError):
    print("portal-picker : python-gobject absent", file=sys.stderr); sys.exit(3)
kind, start, title = sys.argv[1:4]
if kind not in ("folder", "conf", "audio"):
    print("portal-picker : genre inconnu : " + kind, file=sys.stderr); sys.exit(2)
WAIT_S = 300  # s: past this, the picker window is given up
try:
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
except GLib.Error as e:
    print("portal-picker : " + e.message, file=sys.stderr); sys.exit(3)
token = "pleamar_" + secrets.token_hex(8)
sender = bus.get_unique_name()[1:].replace(".", "_")
handle = "/org/freedesktop/portal/desktop/request/%s/%s" % (sender, token)
loop, got = GLib.MainLoop(), {}
def answered(_c, _s, _p, _i, _n, params):
    got["code"], got["res"] = params.unpack()
    loop.quit()
bus.signal_subscribe("org.freedesktop.portal.Desktop", "org.freedesktop.portal.Request", "Response",
                     handle, None, Gio.DBusSignalFlags.NONE, answered)
opts = {"handle_token": GLib.Variant("s", token), "modal": GLib.Variant("b", True)}
if kind == "folder":
    opts["directory"] = GLib.Variant("b", True)
elif kind == "audio":
    opts["filters"] = GLib.Variant("a(sa(us))", [("Audio", [(1, "audio/*")])])
else:
    opts["multiple"] = GLib.Variant("b", True)
    opts["filters"] = GLib.Variant("a(sa(us))", [("WireGuard (.conf)", [(0, "*.conf")])])
if os.path.isdir(start):
    opts["current_folder"] = GLib.Variant("ay", os.fsencode(start) + b"\0")
try:
    bus.call_sync("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                  "org.freedesktop.portal.FileChooser", "OpenFile",
                  GLib.Variant("(ssa{sv})", ("", title, opts)), GLib.VariantType("(o)"),
                  Gio.DBusCallFlags.NONE, -1, None)
except GLib.Error as e:
    print("portal-picker : " + e.message, file=sys.stderr); sys.exit(3)
def expired():
    # Window never closed or silent portal: remove it and give control back to the menu.
    try:
        bus.call_sync("org.freedesktop.portal.Desktop", handle, "org.freedesktop.portal.Request", "Close",
                      None, None, Gio.DBusCallFlags.NONE, -1, None)
    except GLib.Error:
        pass
    got["code"] = None
    loop.quit()
GLib.timeout_add_seconds(WAIT_S, expired)
loop.run()
if got["code"] is None:
    print("portal-picker : aucune réponse de la fenêtre de choix", file=sys.stderr); sys.exit(1)
if got["code"] == 1:
    sys.exit(4)
uris = [urlparse(uri) for uri in got["res"].get("uris") or []]
if got["code"] != 0 or not uris or any(uri.scheme != "file" for uri in uris):
    print("portal-picker : aucun choix utilisable", file=sys.stderr); sys.exit(1)
paths = [unquote(uri.path) for uri in uris]
home = os.path.expanduser("~")
if kind == "folder" and (paths[0] == home or paths[0].startswith(home + "/")):
    paths[0] = "~" + paths[0][len(home):]
print("\n".join(paths))
