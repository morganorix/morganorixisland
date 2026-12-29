#!/bin/bash
# Installs the boot curtain (Plymouth) for the linux-zen kernel only; linux-lts is left as it is.
# Can be run again safely. Undo: retire.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
saved=/var/backups/pleamar-plymouth
image=/boot/initramfs-linux-zen.img
config=/boot/grub/grub.cfg
preset=/etc/mkinitcpio.d/linux-zen.preset

[ "$(id -u)" = 0 ] || { echo "à lancer en administrateur" >&2; exit 1; }
for f in $image $config $preset /etc/default/grub /etc/plymouth/plymouthd.conf /etc/mkinitcpio.conf; do
    [ -f "$f" ] || { echo "absent : $f, rien n'a été changé" >&2; exit 1; }
done

# 1. The originals, once only
if [ ! -e $saved/complet ]; then
    mkdir -p $saved
    chmod 700 $saved
    cp -p $image $config $preset /etc/plymouth/plymouthd.conf $saved/
    cp -p /etc/default/grub $saved/default-grub
    touch $saved/complet
fi
trap 'echo "ÉCHEC : remise en état" >&2; rm -f $image.neuf $config.neuf; "$here/retire.sh"' ERR

# 2. Theme, settings, hand-over
install -d /usr/share/plymouth/themes/pleamar
install -m644 "$here"/theme/* /usr/share/plymouth/themes/pleamar/
install -m644 "$here/plymouthd.conf" /etc/plymouth/plymouthd.conf
install -m644 "$here/mkinitcpio-plymouth.conf" /etc/mkinitcpio-plymouth.conf
install -m755 "$here/plymouth-relais.start" /etc/local.d/plymouth-relais.start

# 3. Boot image: built aside, checked, then put in place
mkinitcpio -c /etc/mkinitcpio-plymouth.conf -k /boot/vmlinuz-linux-zen -g $image.neuf
content=$(lsinitcpio $image.neuf)
for piece in plymouthd script.so themes/pleamar/pleamar.script themes/pleamar/ring-35.png i915.ko; do
    grep -q "$piece" <<<"$content" || { echo "manque dans l'image : $piece" >&2; false; }
done
chmod 600 $image.neuf
mv $image.neuf $image
grep -q '^default_config=' $preset || echo 'default_config="/etc/mkinitcpio-plymouth.conf"' >> $preset

# 4. GRUB, zen entries only: "splash" added, "Loading..." lines removed
awk '
    /menuentry / { zen = 0 }
    /^[ \t]*echo[ \t]/ && /linux-zen/ { zen = 1; next }
    zen && /^[ \t]*echo[ \t]/ { next }
    /^[ \t]*linux[ \t].*vmlinuz-linux-zen / && !/ splash( |$)/ { $0 = $0 " splash" }
    { print }
' $config > $config.neuf
grub-script-check $config.neuf
[ "$(grep -cE 'vmlinuz-linux-zen .* splash( |$)' $config.neuf)" -gt 0 ]
chmod 600 $config.neuf
mv $config.neuf $config
grep -qE '^GRUB_CMDLINE_LINUX_DEFAULT=.*splash' /etc/default/grub ||
    sed -i -E 's/^(GRUB_CMDLINE_LINUX_DEFAULT=".*)"/\1 splash"/' /etc/default/grub
trap - ERR
sync
echo "Installé. Retour en arrière : sudo $here/retire.sh"
