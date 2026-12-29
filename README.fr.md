# pleamar-menu

[English](README.md) · **Français**

**Un seul menu pour un bureau Hyprland** : une pilule en haut de l'écran qui s'ouvre en panneau avec vos applications, vos notifications et vos réglages.

Il parle directement aux services du système (`iwd`, BlueZ, PipeWire, WireGuard), sans NetworkManager ni systemd, et remplace la barre, le lanceur, le démon de notifications et l'écran de verrouillage. Il est écrit pour le moteur [pleamar](https://github.com/k4ditano/pleamar).

[![Licence: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/morganorix/pleamar-menu?include_prereleases)](https://github.com/morganorix/pleamar-menu/releases)
![Artix Linux](https://img.shields.io/badge/Artix_Linux-10A0CC?logo=artixlinux&logoColor=white)
![Hyprland](https://img.shields.io/badge/Hyprland-0.57+-58E1FF?logo=hyprland&logoColor=white)

- **Accueil** : passer d'un bureau à l'autre (5), lire l'heure, commander le lecteur, voir la batterie, verrouiller, mettre en veille, redémarrer ou éteindre.
- **Applications et recherche** : ouvrir les applications par dossier, garder des favorites, choisir le navigateur ou la messagerie par défaut, taper pour trouver une entrée du menu.
- **Notifications** : le menu est le serveur de notifications : cartes groupées par application, historique, ne pas déranger.
- **Réseau** : rejoindre un wifi (avec adresse fixe et DNS au besoin), activer ou couper des tunnels WireGuard, appairer des appareils Bluetooth.
- **Son** : choisir sorties et micros, régler le volume de chaque application, voir et changer le routage, utiliser un égaliseur.
- **Écrans** : régler luminosité, définition et disposition des écrans, veilleuse sur une plage horaire, délai avant l'extinction de l'écran.
- **Énergie** : mode d'énergie, limite de charge, alertes et mise en veille à batterie faible.
- **Apparence** : fond d'écran tiré de vos images ou de Wallhaven, couleurs tirées du fond, police et taille du texte, anglais ou français.
- **Clavier** : disposition, répétition des touches, rétroéclairage.
- **Capture** : images et vidéos de l'écran, montage simple (flou, flèches, commentaires, recadrage, musique), lecture de codes QR.
- **Écran de verrouillage**, demande de mot de passe pour les programmes qui veulent des droits administrateur (polkit), rideau de chargement à l'ouverture de session.

## Sommaire

- [Compatibilité](#compatibilité)
- [Construit avec](#construit-avec)
- [Pourquoi un moteur expérimental](#pourquoi-un-moteur-expérimental)
- [Installation](#installation)
- [Utilisation](#utilisation)
- [Fichiers](#fichiers)
- [Couleurs (matugen)](#couleurs-matugen)
- [Traductions](#traductions)
- [Organisation du code](#organisation-du-code)
- [Développement](#développement)
- [À propos de ce projet](#à-propos-de-ce-projet)
- [Licence](#licence)

## Compatibilité

| | Statut |
|---|---|
| Artix Linux avec runit | La cible. **Bêta.** |
| Hyprland | 0.57 ou plus récent, configuré en Lua |
| Moteur | pleamar `v0.9.0-exp.19` |

### Limites connues

- Les réglages wifi marchent avec `iwd`, pas avec NetworkManager.
- Certaines pages demandent `sudo` sans mot de passe : batterie (mode d'énergie, limite de charge), rétroéclairage du clavier, VPN, adresse fixe d'un réseau wifi. Aucune règle n'est fournie.
- `share/pam.d/pleamar` est facultatif et se pose à la main : un fichier faux peut empêcher de déverrouiller.
- `plymouth/` (rideau dès le chargeur de démarrage) est facultatif et n'est jamais lancé par l'installateur des dots. Il est prévu pour Artix (runit, GRUB, mkinitcpio), le noyau `linux-zen`, une carte Intel et l'utilisateur 1000.

## Construit avec

Le moteur parle lui-même au système par D-Bus et d'autres interfaces directes : `iwd`, BlueZ, le protocole PulseAudio (PipeWire par `pipewire-pulse`), les lecteurs MPRIS, les notifications, polkit, `/sys` pour la batterie et la luminosité, les prises de Hyprland, PAM pour l'écran de verrouillage. Le menu lance en plus les programmes ci-dessous.

| Domaine | Programme ou interface | Nécessaire ? |
| --- | --- | --- |
| Affichage du menu | moteur pleamar, Hyprland (`hyprctl`) | obligatoire |
| Icônes | JetBrainsMono Nerd Font | obligatoire |
| Messages du menu | `notify-send` (libnotify) | obligatoire |
| Wifi | `iwd` (`iwctl`) ; resolvconf pour les DNS du réseau | obligatoire pour le wifi |
| Bluetooth | BlueZ (`bluetoothctl`, `busctl`) | obligatoire pour le Bluetooth |
| Lecteur du téléphone | python-gobject | facultatif : sans lui, le téléphone n'est pas relayé |
| Son | PipeWire (`pw-cli`, `pactl`, `parec`), WirePlumber (`wpctl`) | obligatoire pour le son |
| VPN | WireGuard (`wg`, `wg-quick`) | facultatif |
| Couleurs du fond d'écran | matugen, `jq` | obligatoire pour changer de thème |
| Fond d'écran | awww, ImageMagick | obligatoire pour changer de fond |
| Fonds en ligne, pochettes des lecteurs | `curl` | facultatif |
| Images de l'écran | grim, slurp, ImageMagick, `jq` | facultatif |
| Vidéos | gpu-screen-recorder, ffmpeg | facultatif |
| Codes QR | zbar (`zbarimg`) | facultatif |
| Presse-papiers | wl-clipboard (`wl-copy`) | facultatif |
| Touches de luminosité et rétroéclairage du clavier | `brightnessctl` | facultatif |
| Veilleuse | hyprsunset | facultatif |
| Mise en veille de l'écran | hypridle | facultatif : sans lui, le menu signale qu'il manque |
| Secours de l'écran de verrouillage | hyprlock | facultatif : utilisé si le verrou pleamar échoue |
| Veille, redémarrage, arrêt | elogind (`loginctl`) | obligatoire pour ces boutons |
| Demandes de droits administrateur | polkit | facultatif |
| Scripts | `sh`, `bash`, Python 3 | obligatoire (Python : égaliseur, voix, choix de dossier, suivi du clavier) |
| Touches de volume et de luminosité | fish | obligatoire pour ces touches |
| Liste des polices, ouverture de fichiers et de liens | `fc-list` (fontconfig), `xdg-open` | facultatif |

## Pourquoi un moteur expérimental

La version stable de pleamar, 0.8.16 (langage 0.15), ne charge ni le menu ni le verrou. Le menu demande `v0.9.0-exp.19`, à compiler soi-même : aucune version prête à l'emploi n'est publiée.

## Installation

### Avec les dots

[pleamar-dots](https://github.com/morganorix/pleamar-dots) installe le moteur, le menu et la configuration de Hyprland. Suivre son README.

### Sans les dots

Récupérer ce dépôt et le moteur (`pleamar`, dans le `PATH`, dans `~/.local/bin`, ou désigné par `PLEAMAR`). Charger ensuite le fichier ci-dessous depuis `hyprland.lua`, par son chemin absolu :

```lua
dofile(os.getenv("HOME") .. "/chemin/vers/menu/share/hypr/pleamar.lua")
```

Au démarrage de Hyprland, il montre le rideau de chargement (`bin/curtain`), verrouille l'écran (`bin/lock`), lance `awww-daemon` et remet le dernier fond d'écran, puis lance le menu. Il règle aussi la couleur de fond de Hyprland et les options du verrou, et lit les réglages de clavier et d'écran enregistrés par le menu.

## Utilisation

### Raccourcis

`share/hypr/pleamar.lua` pose ces touches :

| Touches | Action |
|---|---|
| `Super` + `Espace` | Ouvrir ou fermer le menu |
| `Super` + `P` | Écrans |
| `Ctrl` + `Maj` + `3` `4` `5` | Capture : zone, fenêtre, écran |
| `Ctrl` + `Maj` + `6` `7` `8` | Vidéo : zone, fenêtre, écran ; de nouveau pour arrêter |
| Touches multimédia | Volume, sourdine, luminosité de l'écran et du clavier |

Dans le menu ouvert, `Haut` et `Bas` choisissent une ligne, `Entrée` l'ouvre, `Retour arrière` ou `Échap` reviennent en arrière.

### Notifications

Le menu reçoit les notifications de vos programmes : arrêter tout autre démon de notifications. La plus récente s'affiche en bulle ; les autres attendent dans la liste, groupées par application. En mode « ne pas déranger », seules les demandes de mot de passe affichent une bulle.

### Captures et vidéos

Une nouvelle capture s'affiche en vignette sur l'accueil : l'enregistrer, la copier, la retoucher ou l'abandonner. Les images vont dans `~/Pictures/Captures` et les vidéos dans `~/Videos/Captures`, sauf si vous choisissez d'autres dossiers.

### Écran de verrouillage

La session s'ouvre verrouillée ; taper son mot de passe. Après trop d'échecs, le compte est bloqué un moment (`pam_faillock`). Si l'écran de verrouillage du menu échoue, `bin/lock` utilise `hyprlock`.

## Fichiers

| Chemin | Contenu |
|---|---|
| `~/.local/share/pleamar/menu/settings.json` | Réglages |
| `~/.local/share/pleamar/menu/palette.json` | Couleurs du menu |
| `~/.local/share/pleamar/menu/` | Aussi les favorites, le routage du son, les choix de veilleuse et de VPN |
| `~/Pictures/` | Vos fonds d'écran |
| `~/Pictures/.current/current.png` | Fond d'écran actuel |
| `~/.config/hypr/menu-keyboard.lua`, `~/.config/hypr/menu-monitors.lua` | Réglages de clavier et d'écran lus par Hyprland |
| `~/.local/state/pleamar/lock.log` | Journal de l'écran de verrouillage |

`XDG_DATA_HOME` et `XDG_STATE_HOME` déplacent les dossiers placés sous `~/.local/share` et `~/.local/state`.

## Couleurs (matugen)

Choisir une image dans la page Thèmes : [matugen](https://github.com/InioX/matugen) en tire une palette et écrit `palette.json`, que le menu relit aussitôt. Le modèle est `share/matugen/menu.json`, sa configuration `share/matugen/config.toml`. Sans `palette.json`, les couleurs par défaut sont utilisées.

## Traductions

Les textes sont écrits en anglais ; `translations/fr.plm` contient leur version française, pour la scène et pour la logique. Pour ajouter une langue :

1. Copier `translations/fr.plm` et le traduire (`translations <code>`).
2. Importer le nouveau fichier dans `menu.plm` et `lock.plm`.
3. Ajouter le code et son nom à `CODES` et `NAMES` dans `src/Service/Appearance.luau`.

## Organisation du code

```
menu.plm  menu.luau        le menu (écran, logique)
lock.plm  lock.luau        écran de verrouillage, programme à part
curtain.plm curtain.luau   rideau de chargement
src/                       Core, Service, Controller, Model, View
bin/                       scripts qui agissent sur le système
share/                     fichiers Hyprland, matugen et PAM
assets/  translations/     polices, musiques, effets graphiques ; textes français
```

Détails : [docs/architecture.md](docs/architecture.md).

## Développement

```sh
pleamar --check menu.plm && pleamar --check lock.plm && pleamar --check curtain.plm
pleamar-lint --all
```

Voir [CONTRIBUTING.md](CONTRIBUTING.md) (en anglais).

## À propos de ce projet

« Vibe coded » : le code a été écrit par une IA ([Claude Code](https://claude.com/claude-code)) sous la direction de l'auteur, qui utilise le menu chaque jour sur son propre ordinateur.
Les rapports de bugs et retours sont bienvenus dans les [issues](https://github.com/morganorix/pleamar-menu/issues).

## Licence

[MIT](LICENSE). Les polices de `assets/fonts` (OFL) et les musiques de [assets/music](assets/music/LICENCES.md) ont leurs propres licences. Le moteur (BSD 3-Clause) n'est pas inclus.
