# pleamar-menu

**English** · [Français](README.fr.md)

**One menu for a Hyprland desktop**: a pill at the top of the screen that opens into a panel with your applications, notifications and settings.

It talks directly to the system services (`iwd`, BlueZ, PipeWire, WireGuard), with no NetworkManager and no systemd, and takes the place of the bar, the launcher, the notification daemon and the lock screen. It is written for the [pleamar](https://github.com/k4ditano/pleamar) engine.

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/morganorix/pleamar-menu?include_prereleases)](https://github.com/morganorix/pleamar-menu/releases)
![Artix Linux](https://img.shields.io/badge/Artix_Linux-10A0CC?logo=artixlinux&logoColor=white)
![Hyprland](https://img.shields.io/badge/Hyprland-0.57+-58E1FF?logo=hyprland&logoColor=white)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-Support-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/morganorix)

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

## Contents

- [Compatibility](#compatibility)
- [Built with](#built-with)
- [Why an experimental engine](#why-an-experimental-engine)
- [Installation](#installation)
- [Usage](#usage)
- [Files](#files)
- [Colors (matugen)](#colors-matugen)
- [Translations](#translations)
- [Code layout](#code-layout)
- [Development](#development)
- [About this project](#about-this-project)
- [Support](#support)
- [License](#license)

## Compatibility

| | Status |
|---|---|
| Artix Linux with runit | The target. **Beta.** |
| Hyprland | 0.57 or later, configured in Lua |
| Engine | pleamar `v0.9.0-exp.19` |

### Known limits

- Wifi settings work with `iwd`, not NetworkManager.
- Some pages need `sudo` without a password: battery (power mode, charge limit), keyboard backlight, VPN, fixed address of a wifi network. No rule is provided.
- `share/pam.d/pleamar` is optional and installed by hand only: a wrong file can prevent unlocking.
- `plymouth/` (curtain from the boot loader) is optional and never run by the installer of the dots. It is meant for Artix (runit, GRUB, mkinitcpio), the `linux-zen` kernel, an Intel graphics card and user 1000.

## Built with

The engine itself talks to the system by D-Bus and other direct interfaces: `iwd`, BlueZ, the PulseAudio protocol (PipeWire through `pipewire-pulse`), MPRIS players, notifications, polkit, `/sys` for battery and brightness, Hyprland's sockets, PAM for the lock screen. The menu also runs the programs below.

| Area | Program or interface | Needed? |
| --- | --- | --- |
| Display of the menu | pleamar engine, Hyprland (`hyprctl`) | required |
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
| Lock screen fallback | hyprlock | optional: used if the pleamar lock fails |
| Suspend, restart, power off | elogind (`loginctl`) | required for these buttons |
| Administrator prompts | polkit | optional |
| Scripts | `sh`, `bash`, Python 3 | required (Python: equalizer, voice, folder chooser, keyboard watch) |
| Volume and brightness keys | fish | required for these keys |
| Fonts list, open files and links | `fc-list` (fontconfig), `xdg-open` | optional |

## Why an experimental engine

The stable version of pleamar, 0.8.16 (language 0.15), loads neither the menu nor the lock screen. The menu needs `v0.9.0-exp.19`, which you compile yourself: no ready-made version is published.

## Installation

### With the dots

[pleamar-dots](https://github.com/morganorix/pleamar-dots) installs the engine, the menu and the Hyprland configuration. Follow its README.

### Without the dots

Get this repository and the engine (`pleamar`, in your `PATH`, in `~/.local/bin`, or named by `PLEAMAR`). Then load the file below from your `hyprland.lua`, by its absolute path:

```lua
dofile(os.getenv("HOME") .. "/path/to/menu/share/hypr/pleamar.lua")
```

At the start of Hyprland it shows the loading curtain (`bin/curtain`), locks the screen (`bin/lock`), starts `awww-daemon` and puts back the last wallpaper, then starts the menu. It also sets Hyprland's background color and lock screen options, and reads the keyboard and screen settings saved by the menu.

## Usage

### Shortcuts

`share/hypr/pleamar.lua` binds these keys:

| Keys | Action |
|---|---|
| `Super` + `Space` | Open or close the menu |
| `Super` + `P` | Screens |
| `Ctrl` + `Shift` + `3` `4` `5` | Screenshot: area, window, screen |
| `Ctrl` + `Shift` + `6` `7` `8` | Video: area, window, screen; again to stop |
| Media keys | Volume, mute, screen and keyboard brightness |

In the open menu, `Up` and `Down` choose a line, `Enter` opens it, `Backspace` or `Esc` go back.

### Notifications

The menu receives the notifications of your programs: stop any other notification daemon. The newest one shows as a bubble; the others wait in the list, grouped by application. Under do not disturb, only password requests show a bubble.

### Screenshots and videos

A new capture shows as a tile on the home page: save it, copy it, edit it or drop it. Screenshots are saved in `~/Pictures/Captures` and videos in `~/Videos/Captures` unless you choose other folders.

### Lock screen

The session starts locked; type your password. After too many failures the account is blocked for a while (`pam_faillock`). If the lock screen of the menu fails, `bin/lock` uses `hyprlock`.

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

`XDG_DATA_HOME` and `XDG_STATE_HOME` move the folders under `~/.local/share` and `~/.local/state`.

## Colors (matugen)

Choose a picture on the Themes page: [matugen](https://github.com/InioX/matugen) takes a palette from it and writes `palette.json`, which the menu reads again at once. The template is `share/matugen/menu.json`, its configuration `share/matugen/config.toml`. Without `palette.json`, the default colors are used.

## Translations

The texts are written in English; `translations/fr.plm` holds the French ones, for the scene and for the logic. To add a language:

1. Copy `translations/fr.plm` and translate it (`translations <code>`).
2. Import the new file in `menu.plm` and `lock.plm`.
3. Add the code and its name to `CODES` and `NAMES` in `src/Service/Appearance.luau`.

## Code layout

```
menu.plm  menu.luau        the menu (screen, logic)
lock.plm  lock.luau        lock screen, a separate program
curtain.plm curtain.luau   loading curtain
src/                       Core, Service, Controller, Model, View
bin/                       scripts that act on the system
share/                     Hyprland, matugen and PAM files
assets/  translations/     fonts, music, shaders; French texts
```

Details (in French): [docs/architecture.md](docs/architecture.md).

## Development

```sh
pleamar --check menu.plm && pleamar --check lock.plm && pleamar --check curtain.plm
pleamar-lint --all
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## About this project

"Vibe coded": the code was written by an AI ([Claude Code](https://claude.com/claude-code)) under the direction of the author, who uses the menu every day on their own computer.
Bug reports and feedback are welcome in [issues](https://github.com/morganorix/pleamar-menu/issues).

## Support

If this menu is useful to you, you can support it:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/morganorix)

## License

[MIT](LICENSE). The fonts in `assets/fonts` (OFL) and the music in [assets/music](assets/music/LICENCES.md) have their own licenses. The engine (BSD 3-Clause) is not included.
