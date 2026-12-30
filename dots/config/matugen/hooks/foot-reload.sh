#!/bin/sh
# Gives the new colors to the foot windows already open: foot does not read its files again,
# so they are sent as OSC sequences (10 text, 11 background, 4;N palette).
colors=${1:-$HOME/.config/foot/colors.ini}
[ -r "$colors" ] || exit 0
sequences=$(awk -F= '
    $2 !~ /^[0-9a-fA-F]+$/ || length($2) != 6 { next }
    $1 == "foreground" { printf "\033]10;#%s\033\\", $2 }
    $1 == "background" { printf "\033]11;#%s\033\\", $2 }
    $1 ~ /^regular[0-7]$/ { printf "\033]4;%s;#%s\033\\", substr($1, 8), $2 }
' "$colors")
[ -n "$sequences" ] || exit 0
for terminal in $(pgrep -u "$(id -u)" -x foot); do
    for child in $(pgrep -P "$terminal"); do
        tty=$(readlink "/proc/$child/fd/0")
        case $tty in /dev/pts/*) [ -w "$tty" ] && printf '%s' "$sequences" > "$tty" ;; esac
    done
done
exit 0
