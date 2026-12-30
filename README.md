# morganorixisland

**English** · [Français](README.fr.md)

**One menu for a Hyprland desktop**: a pill at the top of the screen that opens into a panel with your applications, notifications and settings.

It talks directly to the system services (`iwd`, BlueZ, PipeWire, WireGuard), with no NetworkManager and no systemd, and takes the place of the bar, the launcher, the notification daemon and the lock screen. It is written for the [pleamar](https://github.com/k4ditano/pleamar) engine.

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/morganorix/morganorixisland?include_prereleases)](https://github.com/morganorix/morganorixisland/releases)
![Artix Linux](https://img.shields.io/badge/Artix_Linux-10A0CC?logo=artixlinux&logoColor=white)
![Hyprland](https://img.shields.io/badge/Hyprland-0.57+-58E1FF?logo=hyprland&logoColor=white)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-Support-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/morganorix)

https://github.com/user-attachments/assets/744008d3-a10e-451b-b1dd-3c80704e8f6f

- **Home**: switch between 5 workspaces, read the time, control the media player, see the battery, and lock, suspend, restart or shut down.
- **Applications and search**: open applications by folder, keep favorites, choose the default browser or mail program, type to find a menu entry.
- **Notifications**: the menu is the notification server: cards grouped by application, history, do not disturb.
- **Network**: join a wifi network (with a fixed address and DNS if you want), bring WireGuard tunnels up or down, pair Bluetooth devices.
- **Sound**: choose outputs and microphones, set the volume of each application, see and change the routing, use an equalizer.
- **Screens**: set brightness, resolution and placement of the screens, night light on a schedule, delay before the screen turns off.
- **Energy**: power mode, charge limit, alerts and sleep on low battery.
- **Look**: wallpaper from your pictures or from Wallhaven, colors taken from it, font and text size, English or French.
- **Keyboard**: layout, key repeat, backlight.
- **Capture**: screenshots and screen videos, simple editing (blur, arrows, comments, crop, music), QR code reading.
- **Lock screen**, password prompts for programs that need administrator rights (polkit), loading curtain at session start.

A script in [`dots/`](dots) installs it all on Artix Linux:

- **One command**: `dots/install.sh` shows the packages, the `sudo` command, the services, the changes to the start of the
  computer and the files it will replace, then asks for your agreement. It writes no `sudo` rule and touches no PAM file.
- **Your files are safe**: each one is saved before being replaced, and given back when you uninstall. A file you change
  afterwards is never overwritten: the new version is put beside it (`.new`).
- **Failures leave nothing half done**: the new menu and engine are tried before replacing those in use, and the
  configuration comes last. Run it again to resume.

## Contents

- [Installation](#installation)
- [Getting started](#getting-started)
- [Compatibility](#compatibility)
- [Built with](#built-with)
- [Why an experimental engine](#why-an-experimental-engine)
- [Usage](#usage)
- [Your own settings](#your-own-settings)
- [Files](#files)
- [Administrator rights](#administrator-rights)
- [Colors (matugen)](#colors-matugen)
- [Translations](#translations)
- [Update and uninstall](#update-and-uninstall)
- [Code layout](#code-layout)
- [Development](#development)
- [About this project](#about-this-project)
- [Support](#support)
- [License](#license)

## Installation

### Requirements

- Artix or Arch Linux, with `sudo` and `git`.
- Hyprland 0.57 or later (installed if missing).
- 10 GB of free disk during the build.
- 4 GB of memory; with no more than that, add swap.
- Time: the build takes about 11 minutes with 8 jobs on a laptop, half an hour or more on a small machine.
- A graphics card with Vulkan. If no driver is there, the one of the card (Intel, AMD, NVIDIA with the open driver) is
  installed, otherwise the software one, which is slow.

### With the installer

Get the repository with `git clone`, not as a ZIP archive: the installer refuses a folder without git.

```sh
git clone https://github.com/morganorix/morganorixisland.git
cd morganorixisland
./dots/install.sh --dry-run   # shows everything, writes nothing
./dots/install.sh
```

The installer downloads and compiles the engine, installs the packages (matugen is compiled if your repositories have
none), the menu and the configuration of Hyprland and foot. If `pacman` asks to choose between `jack2` and
`pipewire-jack`, press Enter: both work.

On Artix with runit, it also does what makes the desktop ready to use:

- the computer starts directly on the pleamar lock screen, without a password on the console (bash, zsh or fish);
- with GRUB and mkinitcpio, a loading screen (Plymouth) replaces the text of the start;
- the services `bluetoothd` and `iwd` are enabled, and `dbus` and `elogind` if they are missing;
- a file manager (Thunar) is installed if there is none, and the folders Pictures, Downloads… are created;
- `iwd` asks for the network address (`/etc/iwd/main.conf`, only if that file does not exist).

`./dots/install.sh --no-boot` leaves the start as it is: no loading screen, no automatic login. Choose it if other people
have access to the computer: the session is open behind the lock, and an interruption at the right moment of the start
could leave a console open.

Loading screen stuck? In the GRUB menu, press `e`, remove `splash`, then Ctrl + X.

Wifi is left as it is if NetworkManager, ConnMan or wpa_supplicant is already enabled.

### Without the installer

Get this repository and the engine (`pleamar`, in your `PATH`, in `~/.local/bin`, or named by `PLEAMAR`). Then load the
file below from your `hyprland.lua`, by its absolute path:

```lua
dofile(os.getenv("HOME") .. "/path/to/morganorixisland/share/hypr/pleamar.lua")
```

At the start of Hyprland it shows the loading curtain (`bin/curtain`), locks the screen (`bin/lock`), starts `awww-daemon`
and puts back the last wallpaper, then starts the menu. It also sets Hyprland's background color and lock screen options,
and reads the keyboard and screen settings saved by the menu.

## Getting started

After the installer:

1. Restart (with `--no-boot`, then log in on the first console).
2. The **lock screen** opens: type your password.
3. Press **Super + Space** to open the menu.
4. In **Theme**, choose a wallpaper: the colors follow.

Locked out? Ctrl + Alt + F2 opens another console.

## Compatibility

| | Status |
|---|---|
| Artix Linux with runit | The target. **Beta.** |
| Arch Linux, Artix with another init | The installer may work, not tested. The services are yours to enable. |
| Other distributions | Not supported by the installer: it uses `pacman`. |
| Hyprland | 0.57 or later, configured in Lua |
| Engine | pleamar `v0.9.0-exp.19` |
| Menu used daily on | Artix (runit), Hyprland 0.57.2, Intel UHD 620 |

### Known limits

- Wifi goes through `iwd` only. NetworkManager and wpa_supplicant must not manage the same card.
- With the installer, an existing `hyprland.conf` stays in place, but `hyprland.lua` is read first.
- The engine has to be compiled: see [why](#why-an-experimental-engine).
- Some pages need `sudo` without a password: see [Administrator rights](#administrator-rights).
- `share/pam.d/pleamar` is optional and installed by hand only: a wrong file can prevent unlocking.
- `plymouth/` (curtain from the boot loader) is optional. The installer uses `plymouth/theme` with its own scripts in
  `dots/boot/`, and never runs `plymouth/installe.sh` or `plymouth/retire.sh`, which are meant for the `linux-zen` kernel,
  an Intel graphics card and user 1000.

## Built with

The engine itself talks to the system by D-Bus and other direct interfaces: `iwd`, BlueZ, the PulseAudio protocol (PipeWire through `pipewire-pulse`), MPRIS players, notifications, polkit, `/sys` for battery and brightness, Hyprland's sockets, PAM for the lock screen. The menu also runs the programs below.

| Area | Program or interface | Needed? |
| --- | --- | --- |
| Display of the menu | pleamar engine, Hyprland (`hyprctl`) | required |
| Terminal | foot | installed and configured by the installer |
| Icons | JetBrainsMono Nerd Font | required |
| Messages of the menu | `notify-send` (libnotify) | required |
| Wifi | `iwd` (`iwctl`); resolvconf for the network's DNS | required for wifi |
| Bluetooth | BlueZ (`bluetoothctl`, `busctl`) | required for Bluetooth |
| Phone player | python-gobject | optional: without it, the phone is not relayed |
| Sound | PipeWire (`pw-cli`, `pactl`, `parec`), WirePlumber (`wpctl`) | required for sound |
| VPN | WireGuard (`wg`, `wg-quick`) | optional |
| Colors of the wallpaper | matugen, `jq` | required to change the theme |
| Wallpaper | awww, ImageMagick | required to change the wallpaper |
| Online wallpapers, player covers | `curl` | optional |
| Screenshots | grim, slurp, ImageMagick, `jq` | optional |
| Videos | gpu-screen-recorder, ffmpeg | optional |
| QR codes | zbar (`zbarimg`) | optional |
| Clipboard | wl-clipboard (`wl-copy`) | optional |
| Brightness keys and keyboard backlight | `brightnessctl` | optional |
| Night light | hyprsunset | optional |
| Screen sleep | hypridle | optional: without it, the menu says it is missing |
| Suspend, restart, power off | elogind (`loginctl`) | required for these buttons |
| Administrator prompts | polkit | optional |
| Scripts | `sh`, `bash`, Python 3 | required (Python: equalizer, voice, folder chooser, keyboard watch) |
| Volume and brightness keys | fish | required for these keys |
| Fonts list, open files and links | `fc-list` (fontconfig), `xdg-open` | optional |

## Why an experimental engine

The menu is written for [pleamar](https://github.com/k4ditano/pleamar) `v0.9.0-exp.19`. The stable version, 0.8.16
(language 0.15), loads neither the menu nor the lock screen. No experimental version is published ready to use: without
the installer you compile it yourself; the installer compiles this exact one, after checking its commit, in its own
folder, apart from any other pleamar you have.

## Usage

### Shortcuts

`share/hypr/pleamar.lua` binds these keys, with or without the installer:

| Keys | Action |
|---|---|
| `Super` + `Space` | Open or close the menu |
| `Super` + `P` | Screens |
| `Ctrl` + `Shift` + `3` `4` `5` | Screenshot: area, window, screen |
| `Ctrl` + `Shift` + `6` `7` `8` | Video: area, window, screen; again to stop |
| Media keys | Volume, mute, screen and keyboard brightness |

The Hyprland configuration of the installer adds:

| Keys | Action |
|---|---|
| `Super` + `Tab` | Terminal |
| `Super` + `E` | Files |
| `Super` + `Q` | Close the window |
| `Super` + `V` | Floating or tiled |
| `Super` + `1`…`5` | Go to a workspace; with `Shift`, send the window there |
| `Super` + arrows | Change window; with `Shift`, move it; with `Alt`, resize it |
| `Super` + `S` | Hidden workspace |
| `Super` + `M` | Leave Hyprland |

In the open menu, `Up` and `Down` choose a line, `Enter` opens it, `Backspace` or `Esc` go back.

### Notifications

The menu receives the notifications of your programs: stop any other notification daemon. The newest one shows as a bubble; the others wait in the list, grouped by application. Under do not disturb, only password requests show a bubble.

### Screenshots and videos

A new capture shows as a tile on the home page: save it, copy it, edit it or drop it. Screenshots are saved in `~/Pictures/Captures` and videos in `~/Videos/Captures` unless you choose other folders.

### Lock screen

The session starts locked; type your password. After too many failures the account is blocked for a while (`pam_faillock`). If the lock screen stops, `bin/lock` starts it again and the screen stays locked.

## Your own settings

With the installer:

- **Hyprland**: write them in `~/.config/hypr/local.lua`. It is read last and never touched.
- **Colors of your applications**: add a template to `~/.config/matugen/config.toml`, like the one of foot.

## Files

| Path | Content |
|---|---|
| `~/.local/share/pleamar/menu/settings.json` | Settings |
| `~/.local/share/pleamar/menu/palette.json` | Colors of the menu |
| `~/.local/share/pleamar/menu/` | Also favorites, sound routing, night light and VPN choices |
| `~/Pictures/` | Your wallpapers |
| `~/Pictures/.current/current.png` | Current wallpaper |
| `~/.config/hypr/menu-keyboard.lua`, `~/.config/hypr/menu-monitors.lua` | Keyboard and screen settings read by Hyprland |
| `~/.local/state/pleamar/lock.log` | Log of the lock screen |
| `~/.config/hypr/hyprland.lua` | Installer: Hyprland configuration (replaced, yours is saved) |
| `~/.config/hypr/local.lua` | Installer: your settings, never touched |
| `~/.config/foot/`, `~/.config/matugen/` | Installer: terminal and colors (replaced, yours are saved) |
| `~/.local/share/pleamar-dots/` | Installer: menu, engine and build |
| `~/.local/state/pleamar-dots/original/` | Installer: your files from before |
| `~/.local/state/pleamar-dots/manifest` | Installer: list of what was installed |

`XDG_DATA_HOME` and `XDG_STATE_HOME` move the menu's folders under `~/.local/share` and `~/.local/state`.
The installer does not support another `XDG_DATA_HOME` or `XDG_CONFIG_HOME` yet.

## Administrator rights

These pages work only if `sudo` accepts the command without a password. The rest of the menu does not need it.

| Page | Command |
|---|---|
| Power mode, charge limit, turn-off delay of the keyboard backlight | `tee` on a few files of `/sys` |
| VPN | `wg`, `wg-quick` |
| Fixed address of a wifi network | `test`, `cat`, `sh`, `mv` on `/var/lib/iwd` |

No rule is provided. Allowing `sh`, or `wg-quick` with files you can edit, amounts to giving full administrator rights
without a password: it is your decision.

The VPN page also reads and writes `/etc/wireguard`, through a group named `wireguard`. Log in again afterwards:

```sh
sudo groupadd -f wireguard && sudo usermod -aG wireguard "$USER"
sudo chgrp -R wireguard /etc/wireguard && sudo chmod 2770 /etc/wireguard
sudo find /etc/wireguard -name '*.conf' -exec chmod 660 {} +
```

With `wg-quick` allowed without a password, any program running under your name can then become administrator.

## Colors (matugen)

Choose a picture on the Themes page: [matugen](https://github.com/InioX/matugen) takes a palette from it and writes `palette.json`, which the menu reads again at once. The template is `share/matugen/menu.json`, its configuration `share/matugen/config.toml`. Without `palette.json`, the default colors are used. The installer's configuration also colors foot.

## Translations

The texts are written in English; `translations/fr.plm` holds the French ones, for the scene and for the logic. To add a language:

1. Copy `translations/fr.plm` and translate it (`translations <code>`).
2. Import the new file in `menu.plm` and `lock.plm`.
3. Add the code and its name to `CODES` and `NAMES` in `src/Service/Appearance.luau`.

## Update and uninstall

With the installer, in the folder of the repository:

```sh
git pull && ./dots/install.sh   # update
./dots/uninstall.sh             # gives your files back
```

`dots/uninstall.sh` also restores the original start, and lists what it leaves: packages, services, menu, engine and
settings of the menu.

## Code layout

```
menu.plm  menu.luau        the menu (screen, logic)
lock.plm  lock.luau        lock screen, a separate program
curtain.plm curtain.luau   loading curtain
src/                       Core, Service, Controller, Model, View
bin/                       scripts that act on the system
share/                     Hyprland, matugen and PAM files
dots/                      installer: scripts, configuration files, its tests
assets/  translations/     fonts, music, shaders; French texts
```

Details (in French): [docs/architecture.md](docs/architecture.md).

## Development

```sh
pleamar --check menu.plm && pleamar --check lock.plm && pleamar --check curtain.plm
pleamar-lint --all
dots/tests/install.sh   # installer: temporary home, fake sudo, pacman and cargo; must end with ALL OK
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## About this project

"Vibe coded": the code was written by an AI ([Claude Code](https://claude.com/claude-code)) under the direction of the author, who set its rules of structure and security and uses the menu every day on their own computer.
Bug reports and feedback are welcome in [issues](https://github.com/morganorix/morganorixisland/issues).

## Support

If this menu is useful to you, you can support it:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/morganorix)

## License

[MIT](LICENSE). The fonts in `assets/fonts` (OFL) and the music in [assets/music](assets/music/LICENCES.md) have their own licenses. The engine (BSD 3-Clause) is downloaded, not included.
