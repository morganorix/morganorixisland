# Contributing

Issues and pull requests are welcome, in English or French.

Open pull requests against `develop`; `main` holds the versions that were tried on a clean Artix.

## Menu

Before sending, run these checks with the engine `pleamar` and [pleamar-lint](https://github.com/morganorix/pleamar-lint):

```sh
pleamar --check menu.plm
pleamar --check lock.plm
pleamar --check curtain.plm
pleamar-lint --all
```

Set `PLEAMAR` to the path of the engine if it is not in your `PATH`.

The code conventions and the structure of the project are in [docs/architecture.md](docs/architecture.md) (in French).

Do not run `bin/lock` or `lock.plm` in your real session to try them: they lock it.

## Installer (`dots/`)

- Run `dots/tests/install.sh`: it works in a temporary home, with fake `sudo`, `pacman` and `cargo`, and must end with `ALL OK`. A change of the installer comes with its check.
- Run `shellcheck -x -s sh dots/install.sh dots/uninstall.sh dots/lib/files.sh dots/tests/install.sh dots/config/matugen/hooks/foot-reload.sh`: no fault.
- Check the Hyprland configuration with `Hyprland --verify-config -c dots/config/hypr/hyprland.lua`: it must print `config ok`. Never call `hl.timer` while the file loads, that command crashes on it.

For a problem, give your distribution, the version of Hyprland, your graphics card and the last lines printed.
