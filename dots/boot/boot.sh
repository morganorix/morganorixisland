#!/bin/bash
# Start of the computer: Plymouth (loading screen), then the session without typing a password on the console.
# Usage, as root: boot.sh install USER THEME_FOLDER | boot.sh remove
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
saved=/var/lib/pleamar-dots
start=/etc/local.d/pleamar-dots.start
hooks=/etc/mkinitcpio.conf.d/pleamar-dots.conf
theme=/usr/share/plymouth/themes/pleamar
plymouth=/etc/plymouth/plymouthd.conf
defaults=/etc/default/grub
config=/boot/grub/grub.cfg
[ "$(id -u)" = 0 ] || { echo "run it as root" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# put_config: the new GRUB menu, checked, in place in one move with the rights of the one before.
put_config() {
    grub-script-check "$work/grub.cfg"
    cp -p $config $config.new
    cat "$work/grub.cfg" > $config.new
    mv $config.new $config
}

# try_image KERNEL: the boot image, built aside, holds Plymouth and its pictures.
try_image() {
    mkinitcpio -k "$1" -g "$work/image" >"$work/log" 2>&1 && lsinitcpio "$work/image" > "$work/content" &&
        grep -q 'bin/plymouthd$' "$work/content" && grep -q themes/pleamar/pleamar.script "$work/content"
}

install_boot() {
    user=$1; pictures=$2
    mkdir -p $saved /etc/local.d
    sed "s/@USER@/$user/; s/@UID@/$(id -u "$user")/" "$here/start.sh" > "$work/start"
    install -m755 "$work/start" $start

    command -v plymouthd mkinitcpio grub-script-check >/dev/null && [ -f $config ] || return 0
    [ -e $saved/plymouthd.conf ] || cp -p $plymouth $saved/plymouthd.conf
    [ -e $saved/default-grub ] || cp -p $defaults $saved/default-grub
    install -d $theme
    install -m644 "$pictures"/* $theme/
    printf '[Daemon]\nTheme=pleamar\nShowDelay=0\n' > $plymouth
    install -Dm644 "$here/mkinitcpio.conf" $hooks

    # Tried aside first: the boot images in use are replaced only if this one holds everything.
    for kernel in /boot/vmlinuz-*; do break; done
    if ! try_image "$kernel"; then
        tail -n 15 "$work/log" >&2
        echo "the boot image could not be built with Plymouth: boot left as it was" >&2
        remove_plymouth
        return 1
    fi
    mkinitcpio -P

    # GRUB: only the entries of this system. "e" in its menu, then "splash" removed: boots without Plymouth.
    awk '
        /^### BEGIN .*10_linux/ { ours = 1 }
        /^### END / { ours = 0 }
        ours && /^[ \t]*echo[ \t]/ { next }
        ours && /^[ \t]*linux[ \t]/ && !/ single( |$)/ {
            if (!/ quiet( |$)/) $0 = $0 " quiet"
            if (!/ splash( |$)/) $0 = $0 " splash"
        }
        { print }
    ' $config > "$work/grub.cfg"
    put_config
    for word in quiet splash; do
        grep -qE "^GRUB_CMDLINE_LINUX_DEFAULT=.*[\"' ]${word}[\"' ]" $defaults ||
            sed -i -E "s/^(GRUB_CMDLINE_LINUX_DEFAULT=)([\"'])(.*)\2/\1\2\3 $word\2/" $defaults
    done
}

remove_plymouth() {
    rm -f $hooks
    rm -rf $theme
    [ ! -e $saved/plymouthd.conf ] || cp -p $saved/plymouthd.conf $plymouth
}

remove_boot() {
    rm -f $start
    sed -i 's/ --autologin [^ "]*//' /etc/runit/sv/agetty-tty1/conf
    if [ -e $hooks ]; then
        remove_plymouth
        for word in quiet splash; do
            ! grep -qE "^GRUB_CMDLINE_LINUX_DEFAULT=.*[\"' ]${word}[\"' ]" $saved/default-grub || continue
            sed -i -E "/^GRUB_CMDLINE_LINUX_DEFAULT=/s/ $word([\"' ])/\1/" $defaults
            awk -v word="$word" '
                /^### BEGIN .*10_linux/ { ours = 1 }
                /^### END / { ours = 0 }
                ours && /^[ \t]*linux[ \t]/ { $0 = $0 " "; sub(" " word " ", " "); sub(/ $/, "") }
                { print }
            ' $config > "$work/grub.cfg"
            put_config
        done
        mkinitcpio -P
    fi
    rm -rf $saved
}

case ${1:-} in
    install) install_boot "$2" "$3" ;;
    remove) remove_boot ;;
    *) echo "usage: boot.sh install USER THEME_FOLDER | remove" >&2; exit 1 ;;
esac
sync
