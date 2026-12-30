#!/bin/sh
# Installs the pleamar desktop: packages, menu, engine, then the configuration, last.
# Until that last step none of your files is modified; run it again after a failure, it resumes.
# An update replaces the menu and the engine together, once the new ones work.
# Usage: ./install.sh [--dry-run] [--yes] [--no-boot]   (--no-boot: no loading screen, no automatic login)
# shellcheck source-path=SCRIPTDIR
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/versions.env"
. "$HERE/lib/files.sh"
BASE=$HOME/.local/share/pleamar-dots
MENU_REPO=${MENU_REPO:-$(dirname "$HERE")}   # the menu comes from the repository of this script
ROOT=${DOTS_TEST_ROOT:-}   # tests only: another /etc and /usr/share

FILES="matugen/config.toml matugen/templates/foot-colors.ini matugen/hooks/foot-reload.sh
foot/colors.ini foot/foot.ini hypr/hyprland.lua"

# What the desktop needs, then what single pages of the menu need, then what the build needs.
PACKAGES="hyprland foot fish ttf-jetbrains-mono-nerd xdg-utils xdg-desktop-portal-hyprland
xdg-desktop-portal-gtk polkit dbus xdg-user-dirs noto-fonts noto-fonts-emoji
pipewire pipewire-pulse pipewire-alsa wireplumber libpulse sof-firmware awww imagemagick jq curl
python libnotify vulkan-icd-loader fontconfig libxkbcommon pam procps-ng util-linux
iwd bluez bluez-utils wireguard-tools openresolv brightnessctl hyprsunset hypridle playerctl python-gobject socat
grim slurp gpu-screen-recorder ffmpeg zbar wl-clipboard
base-devel git"

is_dry=''
is_yes=''
is_boot=1
for option; do
    case $option in
        --dry-run) is_dry=1 ;;
        --yes) is_yes=1 ;;
        --no-boot) is_boot='' ;;
        *) die "unknown option: $option (./install.sh [--dry-run] [--yes] [--no-boot])" ;;
    esac
done

# Keyboard layout of the system: X11 first, then the console; "us" if xkb does not know it.
keyboard_layout() {
    found=$(cat "$ROOT"/etc/X11/xorg.conf.d/*.conf 2>/dev/null |
        sed -n 's/.*"XkbLayout"[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
    if [ -z "$found" ]; then
        found=$(cat "$ROOT/etc/vconsole.conf" "$ROOT/etc/rc.conf" 2>/dev/null |
            sed -n "s/^KEYMAP=[\"']*\([A-Za-z]*\).*/\1/p" | head -n 1)
        case $found in uk) found=gb ;; la) found=latam ;; esac
    fi
    case $found in *[!a-z,]*) found='' ;; esac
    for name in $(printf '%s' "$found" | tr ',' ' '); do
        # Folder missing: xkb comes with the packages, the name is checked once they are there.
        [ ! -d "$ROOT/usr/share/X11/xkb/symbols" ] || [ -f "$ROOT/usr/share/X11/xkb/symbols/$name" ] || found=''
    done
    printf '%s\n' "${found:-us}"
}

# Version of an engine ("0.9.0-exp.19"), empty if it is not there.
engine_version() { "$1" --version 2>/dev/null | awk '{ print $2 }'; }

# ---- Checks: nothing is written ----

[ "$(id -u)" != 0 ] || die "run it as your user, not as root: it asks for sudo when needed"
[ -e "$MENU_REPO/.git" ] || die "$MENU_REPO is not a git repository: get it with git clone, not as an archive"
command -v pacman >/dev/null || die "pacman not found: only Artix is tested, Arch may work"
if [ "${XDG_CONFIG_HOME:-$CONFIG}" != "$CONFIG" ] || [ "${XDG_DATA_HOME:-$HOME/.local/share}" != "$HOME/.local/share" ]; then
    die "XDG_CONFIG_HOME or XDG_DATA_HOME is not the usual folder: not supported yet"
fi

command -v cargo >/dev/null || PACKAGES="$PACKAGES rust"
is_matugen_built=''
if ! command -v matugen >/dev/null && [ ! -x "$BASE/bin/matugen" ]; then
    if pacman -Si matugen >/dev/null 2>&1; then PACKAGES="$PACKAGES matugen"; else is_matugen_built=1; fi
fi
# Services of Artix with runit.
[ ! -d "$ROOT/etc/runit/sv" ] || PACKAGES="$PACKAGES dbus-runit elogind-runit iwd-runit bluez-runit"
# Super + E opens the file manager: one is added only if there is none.
grep -qs '^MimeType=.*inode/directory' "$ROOT"/usr/share/applications/*.desktop \
    "$HOME"/.local/share/applications/*.desktop || PACKAGES="$PACKAGES thunar"
# Vulkan: a computer without driver gets the one of its graphics card, or the software one, slow but sure.
set -- "$ROOT"/usr/share/vulkan/icd.d/*.json
if [ ! -e "$1" ]; then
    vulkan=''
    for device in "$ROOT"/sys/bus/pci/devices/*; do
        case $(cat "$device/class" 2>/dev/null) in 0x03*) ;; *) continue ;; esac
        case $(cat "$device/vendor") in
            0x8086) vulkan="$vulkan vulkan-intel" ;;
            0x1002) vulkan="$vulkan vulkan-radeon" ;;
            0x10de) vulkan="$vulkan vulkan-nouveau" ;;
        esac
    done
    PACKAGES="$PACKAGES ${vulkan:-vulkan-swrast}"
fi

# Services to enable, only with runit. Wifi is left alone if another program manages it.
SERVICES=$ROOT/etc/runit/runsvdir/current
is_on() { for name; do ! exists "$SERVICES/$name" || return 0; done; return 1; }
services=''
is_iwd_conf=''
if [ -d "$SERVICES" ]; then
    is_on dbus || services="$services dbus"
    is_on logind elogind || services="$services elogind"
    is_on bluetoothd || services="$services bluetoothd"
    if ! is_on iwd NetworkManager connmand wpa_supplicant; then
        services="$services iwd"
        # Alone, iwd connects without asking for an address: it has to be told.
        is_on dhcpcd dhclient || exists "$ROOT/etc/iwd/main.conf" || is_iwd_conf=1
    fi
fi

# Start of the computer: only with runit, and Plymouth only with mkinitcpio and GRUB.
[ -d "$SERVICES" ] && [ -d "$ROOT/etc/local.d" ] || is_boot=''
is_plymouth=''
if [ -n "$is_boot" ] && [ -f "$ROOT/boot/grub/grub.cfg" ] && grep -qs '^HOOKS=.*[( ]udev' "$ROOT/etc/mkinitcpio.conf"; then
    is_plymouth=1
    PACKAGES="$PACKAGES plymouth"
fi
is_boot_ready() {
    grep -qs "/run/user/$(id -u)/" "$ROOT/etc/local.d/pleamar-dots.start" || return 1
    [ -z "$is_plymouth" ] || [ -f "$ROOT/etc/mkinitcpio.conf.d/pleamar-dots.conf" ]
}
! is_boot_ready || is_boot=''

missing=''
for package in $PACKAGES; do
    pacman -T "$package" >/dev/null 2>&1 || missing="$missing $package"
done

is_engine_ready=''
[ "$(engine_version "$BASE/bin/pleamar")" != "${ENGINE_VERSION#v}" ] || is_engine_ready=1
if [ -z "$is_engine_ready" ]; then
    free=$(df -Pk "$HOME" | awk 'NR == 2 { print int($4 / 1048576) }')
    [ "$free" -ge 8 ] || die "8 GB free are needed to build the engine, $free found"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
# The files to put in place, with the keyboard of this computer.
prepare() {
    layout=$(keyboard_layout)
    for file in $FILES; do
        mkdir -p "$work/$(dirname "$file")"
        sed "s/@KB_LAYOUT@/$layout/" "$HERE/config/$file" > "$work/$file"
    done
}
prepare

# ---- What will be done ----

say "morganorixisland: what will be done"
say ""
if [ -n "$missing" ]; then
    say "Packages, with a full upgrade of the system:"
    say "  sudo pacman -Syu --needed$missing" | fold -s -w 100
else
    say "Packages  all there"
fi
say "Menu      $(git -C "$MENU_REPO" describe --tags --always) from $MENU_REPO"
if [ -n "$is_engine_ready" ]; then say "Engine    pleamar $ENGINE_VERSION, already built"
else say "Engine    pleamar $ENGINE_VERSION from $ENGINE_REPO, built here (10 minutes or much more)"; fi
[ -z "$is_matugen_built" ] || say "matugen   $MATUGEN_VERSION, built with cargo: no package in your repositories"
say "Folder    $BASE"
say "Keyboard  $layout"
say ""
say "Configuration, in $CONFIG:"
for file in $FILES; do
    if [ "$file" = foot/colors.ini ] && is_ours "$file"; then what="kept"
    elif is_ours "$file"; then
        if cmp -s "$work/$file" "$CONFIG/$file"; then what="up to date"; else what="updated"; fi
    elif ! exists "$CONFIG/$file"; then what="created"
    elif is_saved "$file" && ! is_original "$file"; then what="changed by you: kept, new version beside it (.new)"
    else what="replaced, yours is saved in $STATE/original"; fi
    say "  $file: $what"
done
say ""
[ -z "$services" ] || say "Services  enabled with sudo:$services"
[ -z "$is_iwd_conf" ] || say "Wifi      iwd will ask for the network address (/etc/iwd/main.conf, created)"
login=$(login_file)
if [ -z "$login" ]; then say "Login     shell not known: start Hyprland yourself with: dbus-run-session start-hyprland"
elif is_start_there "$login"; then say "Login     Hyprland already starts by itself"
else say "Login     Hyprland will start by itself on the first console, from $login"; fi
if [ -n "$is_boot" ]; then
    say "Start     with sudo: the session opens by itself, on the lock screen (no password on the console)"
    [ -z "$is_plymouth" ] || say "          loading screen (Plymouth): boot images built again, GRUB menu changed"
    say "          to leave all this as it is: --no-boot"
fi
say ""
say "Hyprland reads its configuration as soon as it changes: if it is running, it will change at once."
say "Not done for you: sudo rules, PAM (see README.md)."

[ -z "$is_dry" ] || { say "Dry run: nothing was written."; exit 0; }
if [ -z "$is_yes" ]; then
    [ -t 0 ] || die "no terminal to ask for your agreement: use --yes"
    printf 'Continue? [y/N] '
    read -r answer
    case $answer in y | Y | yes) ;; *) say "Nothing was changed."; exit 0 ;; esac
fi

# ---- Packages, menu, engine: your configuration is not touched ----

if [ -n "$missing" ]; then
    # shellcheck disable=SC2086 # one word per package
    sudo pacman -Syu --needed ${is_yes:+--noconfirm} $missing
    prepare
fi

mkdir -p "$BASE/bin"
if [ -d "$BASE/menu" ]; then
    [ -z "$(git -C "$BASE/menu" status --porcelain)" ] || die "you changed files in $BASE/menu: put them aside, then run again"
fi
# The new menu waits beside the one in use until everything is known to work.
menu=$BASE/menu
rm -rf "$BASE/menu.new" "$BASE/menu.old"
if [ "$(git -C "$menu" rev-parse HEAD 2>/dev/null)" != "$(git -C "$MENU_REPO" rev-parse HEAD)" ]; then
    menu=$BASE/menu.new
    git clone --quiet --depth 1 "file://$MENU_REPO" "$menu"
fi

# One build job per GB of memory, at most one per processor.
jobs=$(awk -v n="$(nproc)" '/^MemTotal/ { j = int($2 / 1000000); if (j < 1) j = 1; print j < n ? j : n }' /proc/meminfo)

engine=$BASE/bin/pleamar
if [ -z "$is_engine_ready" ]; then
    # An interrupted build of the same version goes on from where it stopped.
    if [ "$(git -C "$BASE/build" rev-parse HEAD 2>/dev/null)" != "$ENGINE_COMMIT" ]; then
        rm -rf "$BASE/build"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$ENGINE_VERSION" "$ENGINE_REPO" "$BASE/build"
        [ "$(git -C "$BASE/build" rev-parse HEAD)" = "$ENGINE_COMMIT" ] ||
            die "$ENGINE_VERSION of the engine is not the expected commit: not built"
    fi
    (cd "$BASE/build" && cargo build --release --locked -j "$jobs")
    engine=$BASE/build/target/release/pleamar
    [ "$(engine_version "$engine")" = "${ENGINE_VERSION#v}" ] || die "the engine was built but does not answer ${ENGINE_VERSION#v}"
fi
[ -z "$is_matugen_built" ] || cargo install --locked --root "$BASE" -j "$jobs" matugen --version "$MATUGEN_VERSION"

"$engine" --check "$menu/menu.plm" > "$work/check" 2>&1 || {
    tail -n 5 "$work/check" >&2
    die "the menu does not compile with this engine: nothing in use was changed"
}

if [ "$engine" != "$BASE/bin/pleamar" ]; then
    cp "$engine" "$BASE/bin/pleamar.tmp"
    mv -f "$BASE/bin/pleamar.tmp" "$BASE/bin/pleamar"
fi
if [ "$menu" != "$BASE/menu" ]; then
    [ ! -d "$BASE/menu" ] || mv -T "$BASE/menu" "$BASE/menu.old"
    mv -T "$menu" "$BASE/menu"
fi
rm -rf "$BASE/menu.old" "$BASE/build"   # the build: several GB, useless once the program is there

# ---- Configuration ----

mkdir -p "$STATE/original"
kept=''
for file in $FILES; do
    # Before the first installation of this file: yours is saved, once.
    if ! is_recorded "$file" && ! exists "$STATE/original/$file" && ! grep -qxF "$file" "$STATE/absent" 2>/dev/null; then
        if exists "$CONFIG/$file"; then put "$CONFIG/$file" "$STATE/original/$file"
        else printf '%s\n' "$file" >> "$STATE/absent"; fi
    fi
    if [ "$file" = foot/colors.ini ] && is_ours "$file"; then continue; fi
    if is_ours "$file" || is_original "$file" || ! exists "$CONFIG/$file"; then
        deliver "$work/$file" "$file"
    elif ! cmp -s "$work/$file" "$CONFIG/$file"; then
        put "$work/$file" "$CONFIG/$file.new"
        kept="$kept $file"
    fi
done

# ---- Services, then Hyprland at login ----

if [ -n "$is_iwd_conf" ]; then
    printf '[General]\nEnableNetworkConfiguration=true\n\n[Network]\nNameResolvingService=resolvconf\n' > "$work/iwd.conf"
    sudo install -Dm644 "$work/iwd.conf" "$ROOT/etc/iwd/main.conf"
fi
for service in $services; do sudo ln -s "/etc/runit/sv/$service" "$SERVICES/$service"; done
# Downloads, Pictures…: created in the language of the system, if that was never done.
if [ ! -e "$CONFIG/user-dirs.dirs" ] && command -v xdg-user-dirs-update >/dev/null; then xdg-user-dirs-update; fi
if [ -n "$login" ] && ! is_start_there "$login"; then add_start "$login"; fi
[ -z "$is_boot" ] || sudo "$HERE/boot/boot.sh" install "$(id -un)" "$BASE/menu/plymouth/theme"

say ""
say "Installed."
[ -z "$kept" ] || say "Changed by you and kept, the new version is beside each one (.new):$kept"
say "Next: restart, Hyprland opens by itself."
say "Super + Space opens the menu. ./uninstall.sh gives your files back."
