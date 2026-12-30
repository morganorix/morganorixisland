#!/bin/sh
# Tries install.sh and uninstall.sh in a temporary home, with fake sudo, pacman and cargo and local
# repositories: nothing is downloaded, nothing is installed on this computer.
# Usage: ./dots/tests/install.sh
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
failures=0

check() { # check LABEL COMMAND…
    label=$1; shift
    if "$@"; then echo "ok    $label"; else echo "FAIL  $label"; failures=$((failures + 1)); fi
}
has() { grep -qF -- "$1" "$2"; }
lacks() { ! grep -qF -- "$1" "$2"; }

# ---- Fake commands and repositories ----
mkdir -p "$T/bin" "$T/root/etc" "$T/root/usr/share/vulkan/icd.d" "$T/engine" "$T/menu/share/hypr"
: > "$T/root/usr/share/vulkan/icd.d/x.json"
echo 'KEYMAP=fr-latin9' > "$T/root/etc/vconsole.conf"
cat > "$T/bin/sudo" <<'E'
#!/bin/sh
echo "$*" >> "$T/sudo.log"
[ ! -e "$T/sudo-fails" ] || exit 1
: > "$T/packages-installed"
E
cat > "$T/bin/pacman" <<'E'
#!/bin/sh
case $1 in
    -T) [ -e "$T/packages-installed" ] || [ "$2" = git ] ;;
    -Si) exit 1 ;;
    *) exit 1 ;;
esac
E
cat > "$T/bin/cargo" <<'E'
#!/bin/sh
echo "$*" >> "$T/cargo.log"
[ ! -e "$T/cargo-fails" ] || exit 101
if [ "$1" = install ]; then : > "$HOME/.local/share/pleamar-dots/bin/matugen"; chmod +x "$HOME/.local/share/pleamar-dots/bin/matugen"; exit; fi
mkdir -p target/release && cp pleamar target/release/pleamar
E
cat > "$T/engine/pleamar" <<'E'
#!/bin/sh
[ "$1" = --version ] && echo "pleamar 9.9.9"
[ "$1" != --check ] || [ ! -e "$T/check-fails" ]
E
chmod +x "$T"/bin/* "$T/engine/pleamar"
echo 'return true' > "$T/menu/share/hypr/pleamar.lua"
echo menu > "$T/menu/menu.plm"
repository() { # repository FOLDER TAG
    git -C "$1" init -q -b main && git -C "$1" add -A &&
        git -C "$1" -c user.name=t -c user.email=t@example.org commit -qm t && git -C "$1" tag "$2"
}
use_menu() { git -C "$T/menu" -c advice.detachedHead=false checkout -q "$1"; }
repository "$T/engine" v9.9.9 && repository "$T/menu" v1 && echo menu2 > "$T/menu/menu.plm" && repository "$T/menu" v2 && use_menu v1 || exit 1

# PATH without the real matugen and cargo of this computer: only links to what the scripts use.
mkdir "$T/system"
for c in sh awk cat chmod cmp cp cut df dirname fold git grep head id mkdir mktemp mv nproc printf readlink rm \
    sed sha256sum sort tail tr; do ln -s "$(command -v $c)" "$T/system/$c"; done

new_home() { # a home with files of the user, one of them a link
    H=$T/$1; mkdir -p "$H/.config/hypr" "$H/.config/foot"
    echo 'my hyprland' > "$H/.config/hypr/hyprland.lua"
    echo 'my personal' > "$H/.config/hypr/local.lua"
    echo 'my foot' > "$H/my-foot.ini"; ln -s "$H/my-foot.ini" "$H/.config/foot/foot.ini"
    echo 'my profile' > "$H/.bash_profile"
    rm -f "$T/packages-installed" "$T/sudo.log" "$T/cargo.log" "$T/sudo-fails" "$T/cargo-fails"
}
run() { # run SCRIPT ARGUMENTS…, output in $T/out, code in $code
    script=$1; shift
    env -i HOME="$H" SHELL="/bin/${LOGIN_SHELL:-bash}" T="$T" PATH="$T/bin:$T/system" DOTS_TEST_ROOT="$T/root" \
        MENU_REPO="$T/menu" ENGINE_REPO="$T/engine" ENGINE_VERSION=v9.9.9 \
        ENGINE_COMMIT="${COMMIT:-$(git -C "$T/engine" rev-parse HEAD)}" \
        sh "${DOTS:-$HERE}/$script" "$@" > "$T/out" 2>&1 < /dev/null
    code=$?
}
# Every file and link of the home, without the inside of git, which notes each download.
snapshot() { (cd "$H" && find . -name .git -prune -o \( -type f -exec sha256sum {} + -o -type l -printf '%p -> %l\n' \) | sort); }

# ---- Dry run ----
new_home a; before=$(snapshot)
run install.sh --dry-run
check "dry run: success" [ "$code" = 0 ]
check "dry run: nothing written" [ "$before" = "$(snapshot)" ]
check "dry run: no sudo" [ ! -e "$T/sudo.log" ]
check "dry run: sudo command shown" has "sudo pacman -Syu --needed" "$T/out"
check "dry run: keyboard of the console" has "Keyboard  fr" "$T/out"
run install.sh
check "no terminal and no --yes: refused, nothing written" [ "$code" = 1 -a "$before" = "$(snapshot)" ]

mkdir -p "$T/root/usr/share/X11/xkb/symbols"; run install.sh --dry-run
check "keyboard unknown to xkb: us" has "Keyboard  us" "$T/out"
: > "$T/root/usr/share/X11/xkb/symbols/fr"

# ---- Failures before the configuration ----
: > "$T/sudo-fails"; run install.sh --yes
check "packages refused: stops, home untouched" [ "$code" != 0 -a "$before" = "$(snapshot)" ]
rm "$T/sudo-fails"; : > "$T/cargo-fails"; run install.sh --yes
check "build failed: stops" [ "$code" != 0 ]
check "build failed: configuration untouched" [ "$(cat "$H/.config/hypr/hyprland.lua")" = "my hyprland" ]
COMMIT=0000 run install.sh --yes
check "engine tag moved: refused" has "not the expected commit" "$T/out"

# ---- Installation, again, then uninstallation ----
rm "$T/cargo-fails"; run install.sh --yes
check "resumed after failure: success" [ "$code" = 0 ]
check "keyboard written" has 'kb_layout = "fr"' "$H/.config/hypr/hyprland.lua"
check "personal file untouched" [ "$(cat "$H/.config/hypr/local.lua")" = "my personal" ]
check "target of the user's link untouched" [ "$(cat "$H/my-foot.ini")" = "my foot" ]
check "bash: Hyprland starts at login, once" [ "$(grep -c 'exec dbus-run-session start-hyprland' "$H/.bash_profile")" = 1 ]
check "bash: profile of the user kept" has "my profile" "$H/.bash_profile"
check "build folder removed" [ ! -e "$H/.local/share/pleamar-dots/build" ]
check "matugen built when no package" has "install --locked" "$T/cargo.log"
rm "$T/cargo.log" "$T/sudo.log"; before2=$(snapshot); run install.sh --yes
check "second run: success, nothing changes" [ "$code" = 0 -a "$before2" = "$(snapshot)" ]
check "second run: no build, no sudo" [ ! -e "$T/cargo.log" -a ! -e "$T/sudo.log" ]
echo 'background=123456' > "$H/.config/foot/colors.ini"; run install.sh --yes
check "colors of matugen kept" has 123456 "$H/.config/foot/colors.ini"
run uninstall.sh
rm -rf "$H/.local/share/pleamar-dots"
check "uninstall: home as before" [ "$before" = "$(snapshot)" ]
run uninstall.sh
check "uninstall twice: success" [ "$code" = 0 -a "$before" = "$(snapshot)" ]

# ---- Other login shells ----
new_home e; before=$(snapshot); LOGIN_SHELL=fish run install.sh --yes
F=$H/.config/fish/conf.d/pleamar-dots.fish
check "fish: Hyprland starts at login" has "exec dbus-run-session start-hyprland" "$F"
! command -v fish >/dev/null || check "fish: syntax" fish --no-execute "$F"
LOGIN_SHELL=fish run uninstall.sh; rm -rf "$H/.local/share/pleamar-dots"
check "fish: uninstall, home as before" [ "$before" = "$(snapshot)" ]
echo 'exec start-hyprland' > "$H/.config/fish/config.fish"; LOGIN_SHELL=fish run install.sh --yes
check "fish: started by the user already, nothing added" [ ! -e "$F" ]

# ---- Graphics card ----
new_home h; mv "$T/root/usr/share/vulkan" "$T/vulkan"; run install.sh --dry-run
check "no driver, no card known: software Vulkan" has vulkan-swrast "$T/out"
D=$T/root/sys/bus/pci/devices/0; mkdir -p "$D"; echo 0x030000 > "$D/class"; echo 0x1002 > "$D/vendor"; run install.sh --dry-run
check "no driver, AMD card: its driver" has vulkan-radeon "$T/out"
mv "$T/vulkan" "$T/root/usr/share/vulkan"

# ---- Services ----
R=$T/root/etc/runit/runsvdir/current; mkdir -p "$R"; touch "$R/dbus" "$R/logind"
new_home f; run install.sh --yes
check "services: bluetooth and wifi enabled" [ "$(grep -c '^ln -s /etc/runit/sv/\(bluetoothd\|iwd\) ' "$T/sudo.log")" = 2 ]
check "services: those already there left alone" lacks "sv/dbus" "$T/sudo.log"
check "services: iwd asks for an address" has "etc/iwd/main.conf" "$T/sudo.log"
check "start: not without /etc/local.d" lacks boot.sh "$T/sudo.log"
mkdir -p "$T/root/etc/local.d" "$T/root/boot/grub"; : > "$T/root/boot/grub/grub.cfg"; echo 'HOOKS=(base udev)' > "$T/root/etc/mkinitcpio.conf"
new_home i; run install.sh --yes
check "start: loading screen and session" has "boot.sh install" "$T/sudo.log"
check "start: Plymouth installed" has plymouth "$T/sudo.log"
new_home j; run install.sh --yes --no-boot
check "start: --no-boot leaves it alone" lacks "boot.sh" "$T/sudo.log"
check "start: --no-boot, no Plymouth" lacks plymouth "$T/sudo.log"
rm -r "$T/root/etc/local.d"
touch "$R/NetworkManager" "$R/bluetoothd"; new_home g; run install.sh --yes
check "services: wifi managed by another program, left alone" lacks "sv/iwd" "$T/sudo.log"
rm -r "$T/root/etc/runit"

# ---- File changed by the user, new version of the dots ----
new_home b; run install.sh --yes
echo '-- mine' >> "$H/.config/hypr/hyprland.lua"
cp -R "$HERE" "$T/dots2"; echo '-- v2' >> "$T/dots2/config/hypr/hyprland.lua"; echo '# v2' >> "$T/dots2/config/foot/foot.ini"
DOTS=$T/dots2 run install.sh --yes
check "update: changed file kept" lacks '-- v2' "$H/.config/hypr/hyprland.lua"
check "update: new version beside it" has '-- v2' "$H/.config/hypr/hyprland.lua.new"
check "update: unchanged file updated" has '# v2' "$H/.config/foot/foot.ini"
run uninstall.sh
check "uninstall: changed file kept and said" has "kept, changed by you: $H/.config/hypr/hyprland.lua" "$T/out"
check "uninstall: file from before still saved" [ "$(cat "$H/.local/state/pleamar-dots/original/hypr/hyprland.lua")" = "my hyprland" ]
check "uninstall: the link is back" [ "$(readlink "$H/.config/foot/foot.ini")" = "$H/my-foot.ini" ]

run install.sh --dry-run
check "changed file, uninstalled: said kept" has "hypr/hyprland.lua: changed by you: kept" "$T/out"

# ---- New menu that does not work, then that works ----
new_home d; run install.sh --yes; M=$H/.local/share/pleamar-dots/menu
use_menu v2; : > "$T/check-fails"; run install.sh --yes
check "new menu refused: the one in use stays" [ "$code" != 0 -a "$(cat "$M/menu.plm")" = menu ]
rm "$T/check-fails"; run install.sh --yes
check "new menu: in place, nothing left beside" [ "$code" = 0 -a "$(cat "$M/menu.plm")" = menu2 -a ! -e "$M.new" -a ! -e "$M.old" ]
use_menu v1; echo mine > "$M/menu.plm"; run install.sh --yes
check "menu changed by the user: refused, kept" [ "$code" != 0 -a "$(cat "$M/menu.plm")" = mine ]

# ---- Without git, the menu cannot be followed from one version to the next ----
new_home k; before=$(snapshot); mv "$T/menu/.git" "$T/menu.git"; run install.sh --yes
check "archive instead of a clone: refused, nothing written" [ "$code" = 1 -a "$before" = "$(snapshot)" ]
mv "$T/menu.git" "$T/menu/.git"

# ---- Update interrupted between the record and the file ----
new_home c; run install.sh --yes
echo "$(sha256sum < "$T/dots2/config/foot/foot.ini" | cut -d' ' -f1) foot/foot.ini" >> "$H/.local/state/pleamar-dots/manifest"
DOTS=$T/dots2 run install.sh --yes
check "interrupted update: finished, not taken for a change" has '# v2' "$H/.config/foot/foot.ini"
check "interrupted update: one line per file" [ "$(grep -c 'foot/foot.ini$' "$H/.local/state/pleamar-dots/manifest")" = 1 ]

echo; if [ "$failures" != 0 ]; then echo "$failures FAILED (last output below)"; cat "$T/out"; exit 1; fi
echo "ALL OK"
