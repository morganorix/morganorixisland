#!/bin/sh
# pleamar-dots: login without the console, then the screen handed over from Plymouth to Hyprland.
# Run by /etc/runit/2 just before the login services.

# Written at each start: an update of runit puts its own file back. The session opens on the lock screen.
conf=/etc/runit/sv/agetty-tty1/conf
grep -q -- --autologin "$conf" || sed -i 's/--noclear/--noclear --autologin @USER@/' "$conf"

wayland=/run/user/@UID@/wayland-1
ask() { timeout -k 1 2 plymouth "$@" 2>/dev/null; }
daemon=$(pgrep -o plymouthd) || exit 0
# Frees the graphics card and keeps the last picture; a daemon that no longer answers must not block the login.
ask deactivate || { kill -9 "$daemon"; exit 0; }
(
    n=0
    while [ $n -lt 75 ] && [ ! -S "$wayland" ]; do sleep 0.2; n=$((n + 1)); done
    # Hyprland is there: leave the screen alone. It never came: give the text console back.
    if [ -S "$wayland" ]; then sleep 1; ask quit --retain-splash; else ask quit; fi || kill -9 "$daemon"
) </dev/null >/dev/null 2>&1 &
