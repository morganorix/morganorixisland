#!/bin/sh
# Gives back the configuration files that were there before install.sh. A file you changed since is kept.
# Usage: ./dots/uninstall.sh
# shellcheck source-path=SCRIPTDIR
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib/files.sh"

[ -f "$STATE/manifest" ] || { say "Nothing to give back: no installation found in $STATE."; exit 0; }

kept=''
# shellcheck disable=SC2013 # one path per line, without space
for file in $(cut -d' ' -f2 "$STATE/manifest" | sort -u); do
    if is_ours "$file" || is_original "$file" || ! exists "$CONFIG/$file"; then
        if exists "$STATE/original/$file"; then
            put "$STATE/original/$file" "$CONFIG/$file"
            say "given back: $CONFIG/$file"
        elif exists "$CONFIG/$file"; then
            rm "$CONFIG/$file"
            say "removed: $CONFIG/$file"
        fi
        forget "$file"
    else
        kept=1
        say "kept, changed by you: $CONFIG/$file"
        ! exists "$STATE/original/$file" || say "  your file from before: $STATE/original/$file"
    fi
done
remove_start
[ ! -e /etc/local.d/pleamar-dots.start ] || sudo "$HERE/boot/boot.sh" remove
[ -n "$kept" ] || rm -rf "$STATE"

say ""
say "Left in place: the packages, the services and /etc/iwd/main.conf; ~/.local/share/pleamar-dots (menu and engine); ~/.local/share/pleamar"
say "(settings of the menu); what the menu wrote in ~/.config/hypr (menu-keyboard.lua, menu-monitors.lua)."
