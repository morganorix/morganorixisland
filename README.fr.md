# morganorixisland

[English](README.md) · **Français**

**Un seul menu pour un bureau Hyprland** : une pilule en haut de l'écran qui s'ouvre en panneau avec vos applications, vos notifications et vos réglages.

Il parle directement aux services du système (`iwd`, BlueZ, PipeWire, WireGuard), sans NetworkManager ni systemd, et remplace la barre, le lanceur, le démon de notifications et l'écran de verrouillage. Il est écrit pour le moteur [pleamar](https://github.com/k4ditano/pleamar).

[![Licence: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/morganorix/morganorixisland?include_prereleases)](https://github.com/morganorix/morganorixisland/releases)
![Artix Linux](https://img.shields.io/badge/Artix_Linux-10A0CC?logo=artixlinux&logoColor=white)
![Hyprland](https://img.shields.io/badge/Hyprland-0.57+-58E1FF?logo=hyprland&logoColor=white)

https://github.com/user-attachments/assets/744008d3-a10e-451b-b1dd-3c80704e8f6f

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

Un script dans [`dots/`](dots) installe le tout sur Artix Linux :

- **Une commande** : `dots/install.sh` montre les paquets, la commande `sudo`, les services, les changements du démarrage
  de l'ordinateur et les fichiers qu'il va remplacer, puis demande votre accord. Il n'écrit aucune règle `sudo` et ne
  touche à aucun fichier PAM.
- **Vos fichiers à l'abri** : chacun est sauvegardé avant d'être remplacé, puis rendu à la désinstallation. Un fichier
  modifié ensuite n'est jamais écrasé : la nouvelle version est posée à côté (`.new`).
- **Rien à moitié fait** : le nouveau menu et le nouveau moteur sont essayés avant de remplacer ceux en service, et la
  configuration vient en dernier. Relancer la commande pour reprendre.

## Sommaire

- [Installation](#installation)
- [Premiers pas](#premiers-pas)
- [Compatibilité](#compatibilité)
- [Construit avec](#construit-avec)
- [Pourquoi un moteur expérimental](#pourquoi-un-moteur-expérimental)
- [Utilisation](#utilisation)
- [Vos propres réglages](#vos-propres-réglages)
- [Fichiers](#fichiers)
- [Droits administrateur](#droits-administrateur)
- [Couleurs (matugen)](#couleurs-matugen)
- [Traductions](#traductions)
- [Mise à jour et désinstallation](#mise-à-jour-et-désinstallation)
- [Organisation du code](#organisation-du-code)
- [Développement](#développement)
- [À propos de ce projet](#à-propos-de-ce-projet)
- [Licence](#licence)

## Installation

### Prérequis

- Artix ou Arch Linux, avec `sudo` et `git`.
- Hyprland 0.57 ou plus récent (installé s'il manque).
- 10 Go libres sur le disque pendant la compilation.
- 4 Go de mémoire ; s'il n'y a pas plus, ajouter de la mémoire d'échange (swap).
- Du temps : la compilation prend environ 11 minutes avec 8 tâches sur un portable, une demi-heure ou plus sur une
  petite machine.
- Une carte graphique avec Vulkan. Si aucun pilote n'est là, celui de la carte (Intel, AMD, NVIDIA avec le pilote
  libre) est installé, sinon la version logicielle, lente.

### Avec l'installateur

Récupérer le dépôt avec `git clone`, pas par l'archive ZIP : l'installateur refuse un dossier sans git.

```sh
git clone https://github.com/morganorix/morganorixisland.git
cd morganorixisland
./dots/install.sh --dry-run   # montre tout, n'écrit rien
./dots/install.sh
```

L'installateur télécharge et compile le moteur, installe les paquets (matugen est compilé si vos dépôts n'en ont pas),
le menu et la configuration de Hyprland et de foot. Si `pacman` demande de choisir entre `jack2` et `pipewire-jack`,
appuyer sur Entrée : les deux conviennent.

Sur Artix avec runit, il s'occupe aussi de ce qui fait un bureau prêt à l'emploi :

- l'ordinateur démarre directement sur l'écran de verrouillage de pleamar, sans mot de passe à taper dans la console
  (bash, zsh ou fish) ;
- avec GRUB et mkinitcpio, un écran de chargement (Plymouth) remplace les textes du démarrage ;
- les services `bluetoothd` et `iwd` sont activés, ainsi que `dbus` et `elogind` s'ils manquent ;
- un gestionnaire de fichiers (Thunar) est installé s'il n'y en a aucun, et les dossiers Images, Téléchargements…
  sont créés ;
- `iwd` demande l'adresse réseau (`/etc/iwd/main.conf`, seulement si ce fichier n'existe pas).

`./dots/install.sh --no-boot` laisse le démarrage tel qu'il est : ni écran de chargement, ni ouverture automatique. À
choisir si d'autres personnes ont accès à l'ordinateur : la session est ouverte derrière le verrou, et une interruption au
bon moment du démarrage pourrait laisser une console ouverte.

Écran de chargement bloqué ? Dans le menu de GRUB, appuyer sur `e`, enlever `splash`, puis Ctrl + X.

Le wifi est laissé tel quel si NetworkManager, ConnMan ou wpa_supplicant est déjà activé.

### Sans l'installateur

Récupérer ce dépôt et le moteur (`pleamar`, dans le `PATH`, dans `~/.local/bin`, ou désigné par `PLEAMAR`). Charger
ensuite le fichier ci-dessous depuis `hyprland.lua`, par son chemin absolu :

```lua
dofile(os.getenv("HOME") .. "/chemin/vers/morganorixisland/share/hypr/pleamar.lua")
```

Au démarrage de Hyprland, il montre le rideau de chargement (`bin/curtain`), verrouille l'écran (`bin/lock`), lance
`awww-daemon` et remet le dernier fond d'écran, puis lance le menu. Il règle aussi la couleur de fond de Hyprland et les
options du verrou, et lit les réglages de clavier et d'écran enregistrés par le menu.

## Premiers pas

Après l'installateur :

1. Redémarrer (avec `--no-boot`, se connecter ensuite sur la première console).
2. L'**écran de verrouillage** s'ouvre : taper son mot de passe.
3. **Super + Espace** ouvre le menu.
4. Dans **Thème**, choisir un fond d'écran : les couleurs suivent.

Bloqué par le verrou ? Ctrl + Alt + F2 ouvre une autre console.

## Compatibilité

| | Statut |
|---|---|
| Artix Linux avec runit | La cible. **Bêta.** |
| Arch Linux, Artix avec un autre init | L'installateur peut marcher, non testé. Les services sont à activer soi-même. |
| Autres distributions | Non prises en charge par l'installateur : il utilise `pacman`. |
| Hyprland | 0.57 ou plus récent, configuré en Lua |
| Moteur | pleamar `v0.9.0-exp.19` |
| Menu utilisé chaque jour sur | Artix (runit), Hyprland 0.57.2, Intel UHD 620 |

### Limites connues

- Le wifi passe uniquement par `iwd`. NetworkManager et wpa_supplicant ne doivent pas gérer la même carte.
- Avec l'installateur, un `hyprland.conf` existant reste en place, mais `hyprland.lua` est lu en priorité.
- Le moteur doit être compilé : voir [pourquoi](#pourquoi-un-moteur-expérimental).
- Certaines pages demandent `sudo` sans mot de passe : voir [Droits administrateur](#droits-administrateur).
- `share/pam.d/pleamar` est facultatif et se pose à la main : un fichier faux peut empêcher de déverrouiller.
- `plymouth/` (rideau dès le chargeur de démarrage) est facultatif. L'installateur emploie `plymouth/theme` avec ses
  propres scripts de `dots/boot/`, et ne lance jamais `plymouth/installe.sh` ni `plymouth/retire.sh`, faits pour le noyau
  `linux-zen`, une carte Intel et l'utilisateur 1000.

## Construit avec

Le moteur parle lui-même au système par D-Bus et d'autres interfaces directes : `iwd`, BlueZ, le protocole PulseAudio (PipeWire par `pipewire-pulse`), les lecteurs MPRIS, les notifications, polkit, `/sys` pour la batterie et la luminosité, les prises de Hyprland, PAM pour l'écran de verrouillage. Le menu lance en plus les programmes ci-dessous.

| Domaine | Programme ou interface | Nécessaire ? |
| --- | --- | --- |
| Affichage du menu | moteur pleamar, Hyprland (`hyprctl`) | obligatoire |
| Terminal | foot | installé et configuré par l'installateur |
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
| Veille, redémarrage, arrêt | elogind (`loginctl`) | obligatoire pour ces boutons |
| Demandes de droits administrateur | polkit | facultatif |
| Scripts | `sh`, `bash`, Python 3 | obligatoire (Python : égaliseur, voix, choix de dossier, suivi du clavier) |
| Touches de volume et de luminosité | fish | obligatoire pour ces touches |
| Liste des polices, ouverture de fichiers et de liens | `fc-list` (fontconfig), `xdg-open` | facultatif |

## Pourquoi un moteur expérimental

Le menu est écrit pour [pleamar](https://github.com/k4ditano/pleamar) `v0.9.0-exp.19`. La version stable, 0.8.16
(langage 0.15), ne charge ni le menu ni le verrou. Aucune version expérimentale n'est publiée prête à l'emploi : sans
l'installateur, vous la compilez vous-même ; l'installateur compile exactement celle-ci, après avoir contrôlé son commit,
dans son propre dossier, à part de tout autre pleamar.

## Utilisation

### Raccourcis

`share/hypr/pleamar.lua` pose ces touches, avec ou sans l'installateur :

| Touches | Action |
|---|---|
| `Super` + `Espace` | Ouvrir ou fermer le menu |
| `Super` + `P` | Écrans |
| `Ctrl` + `Maj` + `3` `4` `5` | Capture : zone, fenêtre, écran |
| `Ctrl` + `Maj` + `6` `7` `8` | Vidéo : zone, fenêtre, écran ; de nouveau pour arrêter |
| Touches multimédia | Volume, sourdine, luminosité de l'écran et du clavier |

La configuration de Hyprland de l'installateur ajoute :

| Touches | Action |
|---|---|
| `Super` + `Tab` | Terminal |
| `Super` + `E` | Fichiers |
| `Super` + `Q` | Fermer la fenêtre |
| `Super` + `V` | Flottante ou en mosaïque |
| `Super` + `1`…`5` | Aller à un bureau ; avec `Maj`, y envoyer la fenêtre |
| `Super` + flèches | Changer de fenêtre ; avec `Maj`, la déplacer ; avec `Alt`, la redimensionner |
| `Super` + `S` | Bureau caché |
| `Super` + `M` | Quitter Hyprland |

Dans le menu ouvert, `Haut` et `Bas` choisissent une ligne, `Entrée` l'ouvre, `Retour arrière` ou `Échap` reviennent en arrière.

### Notifications

Le menu reçoit les notifications de vos programmes : arrêter tout autre démon de notifications. La plus récente s'affiche en bulle ; les autres attendent dans la liste, groupées par application. En mode « ne pas déranger », seules les demandes de mot de passe affichent une bulle.

### Captures et vidéos

Une nouvelle capture s'affiche en vignette sur l'accueil : l'enregistrer, la copier, la retoucher ou l'abandonner. Les images vont dans `~/Pictures/Captures` et les vidéos dans `~/Videos/Captures`, sauf si vous choisissez d'autres dossiers.

### Écran de verrouillage

La session s'ouvre verrouillée ; taper son mot de passe. Après trop d'échecs, le compte est bloqué un moment (`pam_faillock`). Si l'écran de verrouillage s'arrête, `bin/lock` le relance et l'écran reste verrouillé.

## Vos propres réglages

Avec l'installateur :

- **Hyprland** : les écrire dans `~/.config/hypr/local.lua`. Il est lu en dernier et n'est jamais touché.
- **Couleurs de vos applications** : ajouter un modèle dans `~/.config/matugen/config.toml`, comme celui de foot.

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
| `~/.config/hypr/hyprland.lua` | Installateur : configuration de Hyprland (remplacée, la vôtre est sauvegardée) |
| `~/.config/hypr/local.lua` | Installateur : vos réglages, jamais touchés |
| `~/.config/foot/`, `~/.config/matugen/` | Installateur : terminal et couleurs (remplacés, les vôtres sont sauvegardés) |
| `~/.local/share/pleamar-dots/` | Installateur : menu, moteur et compilation |
| `~/.local/state/pleamar-dots/original/` | Installateur : vos fichiers d'avant |
| `~/.local/state/pleamar-dots/manifest` | Installateur : liste de ce qui a été posé |

`XDG_DATA_HOME` et `XDG_STATE_HOME` déplacent les dossiers du menu placés sous `~/.local/share` et `~/.local/state`.
L'installateur ne prend pas encore en charge un autre `XDG_DATA_HOME` ou `XDG_CONFIG_HOME`.

## Droits administrateur

Ces pages ne marchent que si `sudo` accepte la commande sans mot de passe. Le reste du menu n'en a pas besoin.

| Page | Commande |
|---|---|
| Mode d'énergie, limite de charge, délai d'extinction du clavier rétroéclairé | `tee` sur quelques fichiers de `/sys` |
| VPN | `wg`, `wg-quick` |
| Adresse fixe d'un réseau wifi | `test`, `cat`, `sh`, `mv` sur `/var/lib/iwd` |

Aucune règle n'est fournie. Autoriser `sh`, ou `wg-quick` avec des fichiers modifiables par vous, revient à donner tous
les droits administrateur sans mot de passe : c'est votre décision.

La page VPN lit et écrit aussi dans `/etc/wireguard`, par un groupe nommé `wireguard`. Se reconnecter ensuite :

```sh
sudo groupadd -f wireguard && sudo usermod -aG wireguard "$USER"
sudo chgrp -R wireguard /etc/wireguard && sudo chmod 2770 /etc/wireguard
sudo find /etc/wireguard -name '*.conf' -exec chmod 660 {} +
```

Avec `wg-quick` autorisé sans mot de passe, tout programme lancé sous votre nom peut alors devenir administrateur.

## Couleurs (matugen)

Choisir une image dans la page Thèmes : [matugen](https://github.com/InioX/matugen) en tire une palette et écrit `palette.json`, que le menu relit aussitôt. Le modèle est `share/matugen/menu.json`, sa configuration `share/matugen/config.toml`. Sans `palette.json`, les couleurs par défaut sont utilisées. La configuration de l'installateur colore aussi foot.

## Traductions

Les textes sont écrits en anglais ; `translations/fr.plm` contient leur version française, pour la scène et pour la logique. Pour ajouter une langue :

1. Copier `translations/fr.plm` et le traduire (`translations <code>`).
2. Importer le nouveau fichier dans `menu.plm` et `lock.plm`.
3. Ajouter le code et son nom à `CODES` et `NAMES` dans `src/Service/Appearance.luau`.

## Mise à jour et désinstallation

Avec l'installateur, dans le dossier du dépôt :

```sh
git pull && ./dots/install.sh   # mise à jour
./dots/uninstall.sh             # rend vos fichiers
```

`dots/uninstall.sh` rend aussi le démarrage d'origine, et dit ce qu'il laisse : paquets, services, menu, moteur et
réglages du menu.

## Organisation du code

```
menu.plm  menu.luau        le menu (écran, logique)
lock.plm  lock.luau        écran de verrouillage, programme à part
curtain.plm curtain.luau   rideau de chargement
src/                       Core, Service, Controller, Model, View
bin/                       scripts qui agissent sur le système
share/                     fichiers Hyprland, matugen et PAM
dots/                      installateur : scripts, fichiers de configuration, ses essais
assets/  translations/     polices, musiques, effets graphiques ; textes français
```

Détails : [docs/architecture.md](docs/architecture.md).

## Développement

```sh
pleamar --check menu.plm && pleamar --check lock.plm && pleamar --check curtain.plm
pleamar-lint --all
dots/tests/install.sh   # installateur : dossier temporaire, faux sudo, pacman et cargo ; doit finir par ALL OK
```

Voir [CONTRIBUTING.md](CONTRIBUTING.md) (en anglais).

## À propos de ce projet

« Vibe coded » : le code a été écrit par une IA ([Claude Code](https://claude.com/claude-code)) sous la direction de l'auteur, qui a fixé ses règles de structure et de sécurité et utilise le menu chaque jour sur son propre ordinateur.
Les rapports de bugs et retours sont bienvenus dans les [issues](https://github.com/morganorix/morganorixisland/issues).

## Licence

[MIT](LICENSE). Les polices de `assets/fonts` (OFL) et les musiques de [assets/music](assets/music/LICENCES.md) ont leurs propres licences. Le moteur (BSD 3-Clause) est téléchargé, pas inclus.
