# Denial Thor shell

This branch adds a selectable two-panel shell plugin for the AYN Thor (sm8550),
targeting Pocknix and other Arch Linux ARM systems with the two built-in DSI
panels. The stock Denial shell remains the reference desktop; the Thor shell
lives in `plugins/denial_thor` and is selected through the plugin manager.

## What is included

- **Two independent panels:** the top panel is the primary/home surface and
  the bottom panel hosts the app grid, quick settings, notifications, lock
  keypad and on-screen keyboard. Apps fill their panel; the window menu moves
  an app to the other panel or closes it, with launch and close animations.
- **Launch defaults:** new apps open on the top panel by default. Thor Settings
  can list apps that open on the bottom panel instead; apps remain movable.
- **Input:** `packaging/thor/inputplumber/denial.yaml` maps the Thor pad to
  shell keys. `thor-input-profile-watch.py` switches to `denial-game.yaml` for
  games and Android (Droidloom) windows, and back when the shell owns input.
  For Game Mode, `inputplumber/denial-game-ayn.yaml` keeps the stock Deck
  controller and keyboard targets while routing only AYN to InputPlumber's
  DBus target; `denial-game-input.service` loads and re-applies it for the
  `pocknix-game-session.target` lifetime. `tools/denial-pc
  install-thor-session` installs the profile under
  `/etc/inputplumber/profiles/`, the watcher under
  `/usr/local/lib/denial-thor/`, and the user unit under
  `/usr/local/lib/systemd/user/` with the game-session target wants link.
- **Controller unlock:** an optional 4–12 button pattern (A B X Y U D L R S E H
  Q N) stored as an Argon2id hash in `$XDG_STATE_HOME/denial/lock-combo`.
- **Dual touch mapping and display layout:** `packaging/thor/outputs.conf`
  describes the two rotated 2x panels and maps each touchscreen to its panel.
- **Keyboard and insets:** the software keyboard lives on the bottom panel,
  resizes only windows on that panel, and the compositor follows the shell's
  status-bar reservations instead of a fixed 48-pixel inset.
- **Plugin boundary:** `plugins/denial_thor` implements `ShellApplication` and
  is a built-in, non-default plugin. `plugins/denial_desktop` and the stock
  `dart_shell/lib/main.dart` stay on the reference shell; the Thor shell does
  not replace the normal Denial composition.

## Build

From the repository root on the Thor:

```sh
tools/denial-pc doctor
tools/denial-pc bootstrap
tools/denial-pc build
```

The first build is long (Flutter engine, Dart shell, Rust compositor, Settings).
The stock shell still builds with:

```sh
tools/denial-pc bundle
```

Building the plugin manager once also prepares the plugin build kit:

```sh
tools/denial-pc plugin-manager
```

Compositor changes need `tools/denial-pc compositor` and a Denial session
restart. Settings changes need `tools/denial-pc settings`.

## Install

1. Install the user integration (InputPlumber profiles, game-profile watcher,
   default Thor output layout, and Thor plugin shortcut defaults):

   ```sh
   packaging/thor/install-user.sh
   ```

   The watcher service runs as the session user and uses `busctl` against
   InputPlumber; no root access is needed. If you already have a custom
   `~/.config/denial/outputs.conf`, the script keeps it and prints the path to
   compare with `packaging/thor/outputs.conf`.

2. Install the display-manager session and Thor's privileged helpers (needs
   `sudo` for the session file, portals, and the LED helper):

   ```sh
   tools/denial-pc install-thor-session
   ```

   Run this as your desktop user, not under `sudo`: it prompts for `sudo`
   internally for the system files and needs your user build cache and desktop
   entries. This also installs `/usr/bin/denial-thor-led` and its promptless
   Polkit rule, which the Thor quick-settings LED tile and Stick LEDs settings
   use to apply Pocknix's `/etc/pocknix/led.json` and sysfs LED state. It also
   installs the Game Mode AYN InputPlumber profile and `denial-game-input.service`
   unit for `pocknix-game-session.target`. If the Thor session is already
   installed, `tools/denial-pc install-thor-helper` installs only the LED helper
   and rule. Rerun `packaging/thor/install-user.sh` after upgrading from the
   earlier user-side Game Mode install so its legacy unit/profile copies are
   removed.

   `Denial (development)` runs `DENIAL_SHELL_PROFILE=mobile` with
   `/dev/dri/card0` and this checkout's `dev/denial-outputs.conf`. Override the
   DRM device with `DENIAL_THOR_DRM_DEVICE=/dev/dri/...` if needed. The session
   profile keeps the compositor's native mobile behavior; the Flutter shell is
   selected by the plugin manager, not by `DENIAL_SHELL_PROFILE`.

3. Log out and choose **Denial (development)** in Pocknix's session selector or
   the display manager. Existing apps are closed by the session switch.

4. Inside the Denial session, select, build and activate the Thor plugin:

   ```sh
   tools/denial-pc install-thor-plugin
   ```

   This switches the running session to Thor Shell. It replaces Reference
   Desktop and its bar and clock, keeps the selected theme, and preserves
   other add-ons in a custom selection. If you use another shell, turn it off
   in Plugins first. Open **Settings → Plugins → Mix** when Mix is selected.
   To rebuild without switching shells, use `tools/denial-plugins apply`.
   To return to the stock shell, run `tools/denial-plugins off`.

To uninstall, stop and disable `thor-input-profile-watch.service`, remove the
files installed by `install-user.sh`, run `denial-plugins off` to restore the
reference shell, and run `tools/denial-pc remove-session` (which also removes
the root-installed Game Mode profile, watcher, and unit).

## Notes

- `tools/denial-pc` loads `~/.config/inputplumber/profiles/denial.yaml` when
  present and otherwise falls back to the copy in this repository.
- The session prints no desktop bar on the top panel; the bottom panel reserves
  its 34-pixel status strip.
- `~/.config/denial/plugin-shortcuts.json` supplies Thor's default controller
  key bindings (`F14`, `F15`, `F17`, `F18`, `F21`) without hardcoding plugin
  action IDs in the compositor. Existing user bindings are kept.
- `plugins/denial_thor` currently carries the shared reference UI pieces it
  uses; these can later be promoted to public SDK/shared UI APIs without
  changing the plugin boundary.
- Packaging and prebuilt distribution are not part of this branch yet; the
  source build above is the supported installation path.
