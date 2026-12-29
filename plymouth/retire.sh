#!/bin/bash
# Removes the boot curtain: takes out of the current files what installe.sh added (the saved grub.cfg would
# lose the kernels added since), then rebuilds the usual boot image. Works from any step of installe.sh.
set -euo pipefail
saved=/var/backups/pleamar-plymouth
image=/boot/initramfs-linux-zen.img
[ "$(id -u)" = 0 ] || { echo "à lancer en administrateur" >&2; exit 1; }
[ -e $saved/complet ] || { echo "aucune copie d'origine : rien à retirer" >&2; exit 1; }
config=/boot/grub/grub.cfg
preset=/etc/mkinitcpio.d/linux-zen.preset
defaults=/etc/default/grub
trap 'rm -f $image.neuf $config.neuf' EXIT

# GRUB: " splash" goes from the zen entries, unless the saved file already had it on an entry of the same
# kind (normal or recovery).
awk '
    function zen() { return /^[ \t]*linux[ \t].*vmlinuz-linux-zen / }
    function kind() { return / single( |$)/ ? "recovery" : "normal" }
    FNR == NR { if (zen() && / splash( |$)/) had[kind()] = 1; next }
    zen() && / splash( |$)/ && !had[kind()] {
        $0 = $0 " "
        while (sub(/ splash /, " ")) { }
        sub(/ $/, "")
    }
    { print }
' $saved/grub.cfg $config > $config.neuf
grub-script-check $config.neuf
chmod 600 $config.neuf
mv $config.neuf $config
grep -qE '^GRUB_CMDLINE_LINUX_DEFAULT=.*splash' $saved/default-grub ||
    sed -i -E "/^GRUB_CMDLINE_LINUX_DEFAULT=/s/ splash([ \"'])/\1/g" $defaults
line='default_config="/etc/mkinitcpio-plymouth.conf"'
grep -qxF "$line" $saved/linux-zen.preset || sed -i "\\|^$line\$|d" $preset
cp -p $saved/plymouthd.conf /etc/plymouth/plymouthd.conf
rm -f /etc/local.d/plymouth-relais.start /etc/mkinitcpio-plymouth.conf
rm -rf /usr/share/plymouth/themes/pleamar
# Rebuilt rather than copied back: the kernel may have been updated since
mkinitcpio -c /etc/mkinitcpio.conf -k /boot/vmlinuz-linux-zen -g $image.neuf
chmod 600 $image.neuf
mv $image.neuf $image
sync
echo "Retiré. Les originaux restent dans $saved"
echo "Les lignes « Loading… » retirées de GRUB ne reviennent qu'au prochain grub-mkconfig."
