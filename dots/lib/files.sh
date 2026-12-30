# shellcheck shell=sh
# Configuration files put in ~/.config, shared by install.sh and uninstall.sh.
# State (in $STATE):
#   manifest        "<sha256> <path>" of every file put in place, written before the file itself
#   original/<path> file that was there before the first installation
#   absent          paths where there was nothing
CONFIG=$HOME/.config
STATE=$HOME/.local/state/pleamar-dots

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

sum_of() { sha256sum < "$1" | cut -d' ' -f1; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }

# is_recorded PATH: put in place by an earlier run, whatever happened to it since.
is_recorded() { [ -f "$STATE/manifest" ] && cut -d' ' -f2 "$STATE/manifest" | grep -qxF "$1"; }

# forget PATH [SUM]: removes its lines, except one with SUM. The manifest is replaced in one move.
forget() {
    awk -v path="$1" -v sum="${2:-}" '$2 != path || ($1 == sum && !kept++)' "$STATE/manifest" > "$STATE/manifest.tmp" &&
        mv "$STATE/manifest.tmp" "$STATE/manifest"
}

# is_saved PATH: its state before the first installation is known.
is_saved() { exists "$STATE/original/$1" || grep -qxF "$1" "$STATE/absent" 2>/dev/null; }

# is_original PATH: as it was before the first installation.
is_original() {
    if grep -qxF "$1" "$STATE/absent" 2>/dev/null; then ! exists "$CONFIG/$1"; return; fi
    exists "$STATE/original/$1" || return 1
    if [ -L "$STATE/original/$1" ] || [ -L "$CONFIG/$1" ]; then
        [ "$(readlink "$STATE/original/$1")" = "$(readlink "$CONFIG/$1")" ]
    else
        cmp -s "$STATE/original/$1" "$CONFIG/$1"
    fi
}

# is_ours PATH: as the installer left it. The colors are written again by matugen: always ours.
is_ours() {
    is_recorded "$1" && [ ! -L "$CONFIG/$1" ] && [ -f "$CONFIG/$1" ] || return 1
    [ "$1" = foot/colors.ini ] || grep -qxF "$(sum_of "$CONFIG/$1") $1" "$STATE/manifest"
}

# put SOURCE DEST: in place in one move, whole or not at all. A link is replaced, not followed.
put() {
    mkdir -p "$(dirname "$2")" && cp -P "$1" "$2.pleamar-tmp" && mv -fT "$2.pleamar-tmp" "$2"
}

# deliver SOURCE PATH: puts a file of the dots. Both sums stay recorded until it is there, so that
# an interrupted update is not taken for a change by the user.
deliver() {
    sum=$(sum_of "$1")
    if is_ours "$2" && cmp -s "$1" "$CONFIG/$2"; then forget "$2" "$sum"; return; fi
    printf '%s %s\n' "$sum" "$2" >> "$STATE/manifest" && put "$1" "$CONFIG/$2" && forget "$2" "$sum"
}

# ---- Hyprland at login: a marked block in the file read by the login shell ----

START_BEGIN='# >>> pleamar-dots: Hyprland at login >>>'
START_END='# <<< pleamar-dots <<<'

# login_file: the one read by the login shell of the user, empty if the shell is not known.
login_file() {
    case ${SHELL##*/} in
        bash)
            for name in .bash_profile .bash_login .profile; do
                [ ! -e "$HOME/$name" ] || { printf '%s\n' "$HOME/$name"; return; }
            done
            printf '%s\n' "$HOME/.bash_profile" ;;
        zsh) printf '%s\n' "$HOME/.zprofile" ;;
        fish) printf '%s\n' "$CONFIG/fish/conf.d/pleamar-dots.fish" ;;
    esac
}

# is_start_there FILE: Hyprland is already started from there, by the dots or by the user.
is_start_there() {
    grep -qsi '^[^#]*hyprland' "$1" ||
        { [ "${SHELL##*/}" = fish ] && grep -qsi '^[^#]*hyprland' "$CONFIG/fish/config.fish"; }
}

# shellcheck disable=SC2016 # written as is: the login shell expands it
# add_start FILE: only on the first console, so that the others stay usable. A link is followed.
add_start() {
    mkdir -p "$(dirname "$1")"
    [ ! -s "$1" ] || [ -z "$(tail -c 1 "$1")" ] || echo >> "$1"
    {
        printf '%s\n' "$START_BEGIN"
        if [ "${SHELL##*/}" = fish ]; then
            printf '%s\n' 'if status is-login; and test -z "$WAYLAND_DISPLAY$DISPLAY"; and test (tty) = /dev/tty1' \
                '    exec dbus-run-session start-hyprland' 'end'
        else
            printf '%s\n' 'if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && [ "$(tty)" = /dev/tty1 ]; then' \
                '    exec dbus-run-session start-hyprland' 'fi'
        fi
        printf '%s\n' "$START_END"
    } >> "$1"
}

# remove_start: takes the block out, and the file if nothing else is in it.
remove_start() {
    for name in .bash_profile .bash_login .profile .zprofile .config/fish/conf.d/pleamar-dots.fish; do
        grep -qsxF "$START_BEGIN" "$HOME/$name" || continue
        grep -qsxF "$START_END" "$HOME/$name" || continue
        rest=$(mktemp)
        sed "/^$START_BEGIN\$/,/^$START_END\$/d" "$HOME/$name" > "$rest"
        if [ -s "$rest" ]; then cat "$rest" > "$HOME/$name"; else rm "$HOME/$name"; fi
        rm "$rest"
        say "Hyprland no longer starts at login: $HOME/$name"
    done
}
