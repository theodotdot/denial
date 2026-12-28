#!/usr/bin/env bash
# Install the per-user pieces of the Thor shell on Pocknix/Arch Linux ARM:
# desktop InputPlumber profiles, the desktop game-profile watcher, and the
# default dual-panel output layout. Build Denial first with tools/denial-pc
# build, then run tools/denial-pc install-thor-session as the desktop user;
# it prompts for sudo for the root-owned session files and Game Mode AYN
# InputPlumber profile/watcher.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME:?HOME is required}/.config}"
PROFILE_DIR="$CONFIG_HOME/inputplumber/profiles"
DENIAL_CONFIG="$CONFIG_HOME/denial/outputs.conf"
USER_SERVICE_DIR="$CONFIG_HOME/systemd/user"
WATCHER_DIR="$HOME/.local/lib/denial-thor"

# Older revisions installed the Game Mode AYN profile/watcher under the user
# account. Those files now live under root and would shadow the system unit.
if [ -e "$USER_SERVICE_DIR/denial-game-input.service" ]; then
  systemctl --user disable --now denial-game-input.service >/dev/null 2>&1 || true
  if grep -Fqx 'ExecStart=/usr/bin/python3 %h/.local/lib/denial-thor/thor-game-ayn-watch.py' \
      "$USER_SERVICE_DIR/denial-game-input.service"; then
    rm -f "$USER_SERVICE_DIR/denial-game-input.service" \
      "$USER_SERVICE_DIR/pocknix-game-session.target.wants/denial-game-input.service"
  else
    printf 'warning: leaving unrecognized %s; remove it so the system unit can load\n' \
      "$USER_SERVICE_DIR/denial-game-input.service" >&2
  fi
fi
if [ -f "$PROFILE_DIR/denial-game-ayn.yaml" ]; then
  if cmp -s "$ROOT/packaging/thor/inputplumber/denial-game-ayn.yaml" \
      "$PROFILE_DIR/denial-game-ayn.yaml"; then
    rm -f "$PROFILE_DIR/denial-game-ayn.yaml"
  else
    printf 'warning: leaving modified %s; Game Mode now uses /etc/inputplumber/profiles/denial-game-ayn.yaml\n' \
      "$PROFILE_DIR/denial-game-ayn.yaml" >&2
  fi
fi
if [ -f "$WATCHER_DIR/thor-game-ayn-watch.py" ]; then
  if grep -Fq 'Keep the Denial Game Mode AYN-only InputPlumber profile applied' \
      "$WATCHER_DIR/thor-game-ayn-watch.py"; then
    rm -f "$WATCHER_DIR/thor-game-ayn-watch.py"
  else
    printf 'warning: leaving unrecognized %s\n' \
      "$WATCHER_DIR/thor-game-ayn-watch.py" >&2
  fi
fi

install -d -m 755 "$PROFILE_DIR" "$(dirname -- "$DENIAL_CONFIG")" \
  "$USER_SERVICE_DIR" "$WATCHER_DIR"
install -m 644 "$ROOT/packaging/thor/inputplumber/denial.yaml" \
  "$PROFILE_DIR/denial.yaml"
install -m 644 "$ROOT/packaging/thor/inputplumber/denial-game.yaml" \
  "$PROFILE_DIR/denial-game.yaml"
install -m 755 "$ROOT/packaging/thor/thor-input-profile-watch.py" \
  "$WATCHER_DIR/thor-input-profile-watch.py"
install -m 644 "$ROOT/packaging/thor/thor-input-profile-watch.service" \
  "$USER_SERVICE_DIR/thor-input-profile-watch.service"
WATCHER_DROPIN_DIR="$USER_SERVICE_DIR/thor-input-profile-watch.service.d"
install -d -m 755 "$WATCHER_DROPIN_DIR"
cat > "$WATCHER_DROPIN_DIR/10-paths.conf" <<EOF
[Service]
Environment="XDG_CONFIG_HOME=$CONFIG_HOME"
EOF
install -m 644 "$ROOT/packaging/thor/plugin-shortcuts.json" \
  "$(dirname -- "$DENIAL_CONFIG")/plugin-shortcuts.json"
# The Thor shell draws Denial's dialogs as its own popup. Give the Polkit
# agent and portal the desktop dialog kind (a 520-wide pinned window) instead
# of the full-width mobile layer sheet; the shell renders that window.
for unit in denial-polkit-agent denial-portal denial-portal-development; do
  dropin_dir="$USER_SERVICE_DIR/$unit.service.d"
  install -d -m 755 "$dropin_dir"
  cat > "$dropin_dir/20-thor-desktop-dialog.conf" <<'EOF'
[Service]
Environment=DENIAL_SHELL_PROFILE=desktop
EOF
done
if [ ! -e "$DENIAL_CONFIG" ]; then
  install -m 644 "$ROOT/packaging/thor/outputs.conf" "$DENIAL_CONFIG"
  printf 'Installed default Thor output layout: %s\n' "$DENIAL_CONFIG"
else
  printf 'Keeping existing %s; compare it with %s\n' \
    "$DENIAL_CONFIG" "$ROOT/packaging/thor/outputs.conf"
fi

 systemctl --user daemon-reload
 # Drop the old graphical-session target link before enabling the Denial-only
 # target; systemctl enable alone leaves the stale link in place.
 systemctl --user disable thor-input-profile-watch.service >/dev/null 2>&1 || true
 systemctl --user enable thor-input-profile-watch.service
 systemctl --user restart thor-input-profile-watch.service
systemctl --user try-restart \
  denial-polkit-agent.service denial-portal.service denial-portal-development.service \
  >/dev/null 2>&1 || true

if command -v busctl >/dev/null 2>&1; then
  device="$(python3 "$WATCHER_DIR/thor-input-profile-watch.py" \
    --print-device 2>/dev/null || true)"
  if [ -n "$device" ]; then
    busctl --system call org.shadowblip.InputPlumber "$device" \
      org.shadowblip.Input.CompositeDevice LoadProfilePath s \
      "$PROFILE_DIR/denial.yaml" >/dev/null 2>&1 || true
  else
    printf 'warning: no single Thor InputPlumber controller found; leaving profiles unchanged\n' >&2
  fi
fi

printf 'Installed Thor desktop InputPlumber profiles and watcher.\n'
printf 'Game Mode AYN profile/watcher are installed by tools/denial-pc install-thor-session (prompts for sudo).\n'
printf 'Installed desktop-dialog drop-ins for the Polkit agent and portal.\n'
printf 'Next: tools/denial-pc install-thor-session, then log out and choose Denial (development).\n'
