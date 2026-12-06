#!/usr/bin/env bash
# KloubiX Smartphone OS
# Copyright (C) 2026  Marcel Joachim Kloubert
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <http://www.gnu.org/licenses/>.

# Tests for "./fp5 vnc" (lib/vnc.sh) and "desk vnc". ssh, open, uname,
# systemd-run and systemctl are PATH stubs.

# _vsetup: config and stubs for ./fp5 vnc. The ssh stub keeps the tunnel
# (-N) alive for $TUNNEL_LIFE s (default 1), then ends it. This ends "./fp5 vnc" without a signal.
_vsetup() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
  export FP5_CONFIG="$T/conf"
  cat > "$T/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$STUB_LOG"
case " $* " in *" -N "*) echo $$ > "$T/tunnel.pid"; exec sleep "${TUNNEL_LIFE:-1}" ;; esac
case " $* " in *" desk vnc on"*) [ -z "${VNC_ON_FAIL:-}" ] || { echo "ERROR: The desktop is not running." >&2; exit 1; } ;; esac
exit 0
STUB
  chmod +x "$T/bin/ssh"
  make_stub open 0
  export FP5_VNC_PROBE_WAIT=0.1
  printf '#!/usr/bin/env bash\necho Darwin\n' > "$T/bin/uname"
  chmod +x "$T/bin/uname"
}

test_vnc_tunnel_args() {
  _vsetup
  assert_status 1 ./fp5 vnc
  assert_contains "$(cat "$STUB_LOG")" "-N -L 127.0.0.1:5901:127.0.0.1:5900 tester@10.66.0.1"
  assert_contains "$(cat "$STUB_LOG")" "ExitOnForwardFailure=yes"
  # Same host key options as ./fp5 ssh and flutter-deploy (own known_hosts file).
  assert_contains "$(grep -- ' -N ' "$STUB_LOG")" "-o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=\"$T/out/known_hosts\""
  assert_contains "$(grep -- 'desk vnc on' "$STUB_LOG")" "-o UserKnownHostsFile=\"$T/out/known_hosts\""
  assert_contains "$(cat "$STUB_LOG")" "tester@10.66.0.1 desk vnc on"
  assert_contains "$(cat "$STUB_LOG")" "open vnc://127.0.0.1:5901"
  # cleanup runs once
  assert_eq 1 "$(grep -c 'desk vnc off' "$STUB_LOG")" "number of vnc off calls"
}

test_vnc_binds_loopback_on_mac() {
  _vsetup
  assert_status 1 ./fp5 vnc
  local l
  l="$(grep -- ' -N ' "$STUB_LOG" | sed 's/.* -L \([^ ]*\).*/\1/')"
  case "$l" in 127.0.0.1:*) ;; *) _fail "-L argument is '$l'" ;; esac
  assert_contains "$(grep -- ' -N ' "$STUB_LOG")" "ServerAliveInterval=5"
  assert_contains "$(grep -- ' -N ' "$STUB_LOG")" "ServerAliveCountMax=3"
}

test_vnc_ctrl_c_cleanup() {
  _vsetup
  export TUNNEL_LIFE=30
  # Background jobs of a non-interactive shell ignore SIGINT, so the test
  # sends SIGTERM. It uses the same cleanup trap as Ctrl-C (INT).
  ./fp5 vnc --no-open > "$T/vnc.log" 2>&1 &
  local pid=$! i
  for i in $(seq 1 50); do
    grep -q 'desk vnc on' "$STUB_LOG" && break
    sleep 0.1
  done
  grep -q 'desk vnc on' "$STUB_LOG" || _fail "desk vnc on was not called"
  kill -TERM "$pid"
  wait "$pid" || true
  sleep 0.2
  ! kill -0 "$(cat "$T/tunnel.pid")" 2> /dev/null || _fail "tunnel is still running"
  assert_eq 1 "$(grep -c 'desk vnc off' "$STUB_LOG")" "number of vnc off calls"
  assert_contains "$(grep 'desk vnc off' "$STUB_LOG")" "ConnectTimeout=5"
}

test_vnc_custom_port() {
  _vsetup
  echo "FP5_VNC_LOCAL_PORT=6000" >> "$T/conf"
  assert_status 1 ./fp5 vnc
  assert_contains "$(cat "$STUB_LOG")" "-L 127.0.0.1:6000:127.0.0.1:5900"
  assert_contains "$(cat "$STUB_LOG")" "open vnc://127.0.0.1:6000"
}

test_vnc_no_open() {
  _vsetup
  assert_status 1 ./fp5 vnc --no-open
  assert_not_contains "$(cat "$STUB_LOG")" "open "
  assert_contains "$OUT" "127.0.0.1:5901"
}

test_vnc_bad_port() {
  _vsetup
  for p in 80 70000 abc; do
    echo "FP5_VNC_LOCAL_PORT=$p" > "$T/port"
    cat "$T/port" >> "$T/conf"
    assert_status 1 ./fp5 vnc
    assert_contains "$OUT" "FP5_VNC_LOCAL_PORT"
  done
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_vnc_remote_failure_cleans_up() {
  _vsetup
  VNC_ON_FAIL=1 assert_status 1 ./fp5 vnc
  assert_contains "$OUT" "The desktop is not running."
  assert_contains "$(cat "$STUB_LOG")" "desk vnc off"
  assert_not_contains "$(cat "$STUB_LOG")" "open "
}

test_vnc_tunnel_exits_early() {
  _vsetup
  printf '#!/usr/bin/env bash\necho "ssh $*" >> "$STUB_LOG"\nexit 255\n' > "$T/bin/ssh"
  assert_status 1 ./fp5 vnc
  assert_contains "$OUT" "The SSH tunnel did not start. Is port 5901 already in use?"
  assert_not_contains "$(cat "$STUB_LOG")" "desk vnc on"
  assert_not_contains "$(cat "$STUB_LOG")" "desk vnc off"
}

test_vnc_in_help_and_example() {
  assert_status 0 ./fp5 help
  assert_contains "$OUT" "vnc"
  assert_contains "$(cat config/fp5.conf.example)" "FP5_VNC_LOCAL_PORT=5901"
}

# _dsetup: stubs for "desk vnc" and a runtime dir with a Wayland socket.
# $1 = exit code of "systemctl --user is-active fp5-wayvnc".
_dsetup() {
  command -v perl > /dev/null 2>&1 || skip "perl is needed to make a socket"
  DESK="$ROOT/device/usr/local/bin/desk"
  cat > "$T/bin/systemctl" <<STUB
#!/usr/bin/env bash
echo "systemctl \$*" >> "\$STUB_LOG"
case "\$*" in
  "is-active phosh.service") exit \${PHOSH_RC:-0} ;;
  *"is-active --quiet fp5-wayvnc"*) [ -f "\$T/started" ] && exit 0; exit $1 ;;
esac
exit 0
STUB
  chmod +x "$T/bin/systemctl"
  # systemd-run makes the unit "active" unless STAYS_DOWN is set.
  printf '#!/usr/bin/env bash\necho "systemd-run $*" >> "$STUB_LOG"\n[ -n "${STAYS_DOWN:-}" ] || touch "$T/started"\n' > "$T/bin/systemd-run"
  chmod +x "$T/bin/systemd-run"
  export FP5_DESK_WAIT=0
  export XDG_RUNTIME_DIR="$T/run"
  mkdir -p "$XDG_RUNTIME_DIR"
  perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local=>$ARGV[0],Listen=>1) or die' "$XDG_RUNTIME_DIR/wayland-0"
  touch "$XDG_RUNTIME_DIR/wayland-0.lock"
}

test_desk_vnc_localhost_only() {
  _dsetup 3
  assert_status 0 "$DESK" vnc on
  local log
  log="$(grep '^systemd-run' "$STUB_LOG")"
  assert_contains "$log" "--user --collect --unit=fp5-wayvnc"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --user reset-failed fp5-wayvnc"
  assert_contains "$log" "--setenv=WAYLAND_DISPLAY=wayland-0"
  assert_contains "$log" "--setenv=XDG_RUNTIME_DIR=$T/run"
  assert_contains "$log" "wayvnc 127.0.0.1 5900"
  assert_not_contains "$log" "0.0.0.0"
  assert_not_contains "$(cat "$DESK")" "0.0.0.0"
}

test_desk_vnc_requires_desktop() {
  _dsetup 3
  PHOSH_RC=3 assert_status 1 "$DESK" vnc on
  assert_contains "$OUT" "ERROR: The desktop is not running. Start it with: desk start"
  assert_not_contains "$(cat "$STUB_LOG")" "systemd-run"
}

test_desk_vnc_no_socket() {
  _dsetup 3
  rm -f "$XDG_RUNTIME_DIR/wayland-0"
  assert_status 1 "$DESK" vnc on
  assert_contains "$OUT" "No Wayland socket found. Is the desktop running?"
}

test_desk_vnc_already_on() {
  _dsetup 0
  assert_status 0 "$DESK" vnc on
  assert_contains "$OUT" "already on"
  assert_not_contains "$(cat "$STUB_LOG")" "systemd-run"
}

test_desk_vnc_stops_at_once() {
  _dsetup 3
  STAYS_DOWN=1 assert_status 1 "$DESK" vnc on
  assert_contains "$OUT" "ERROR: wayvnc stopped. See: journalctl --user -u fp5-wayvnc"
}

test_desk_vnc_off_idempotent() {
  _dsetup 3
  printf '#!/usr/bin/env bash\nexit 5\n' > "$T/bin/systemctl"
  assert_status 0 "$DESK" vnc off
}

test_desk_vnc_refuses_root() {
  _dsetup 3
  printf '#!/usr/bin/env bash\necho 0\n' > "$T/bin/id"
  chmod +x "$T/bin/id"
  assert_status 1 "$DESK" vnc status
  assert_contains "$OUT" "Run desk vnc as your normal user, not with sudo."
}

test_desk_vnc_off_and_status() {
  _dsetup 0
  assert_status 0 "$DESK" vnc off
  assert_contains "$(cat "$STUB_LOG")" "systemctl --user stop fp5-wayvnc"
  assert_status 0 "$DESK" vnc status
  assert_eq "on" "$OUT"
  _dsetup 3
  assert_status 0 "$DESK" vnc status
  assert_eq "off" "$OUT"
  assert_status 2 "$DESK" vnc
  assert_status 2 "$DESK" vnc bogus
}

test_wayvnc_in_phase2_list() {
  assert_contains "$(grep -v '^#' device/usr/share/fp5/packages/phase2.list)" "wayvnc"
}

test_no_bare_wayvnc_in_scripts() {
  # Every "wayvnc" command word in desk must be followed by the address.
  local bad
  bad="$(grep -E '^[[:space:]]+wayvnc( |$)' device/usr/local/bin/desk | grep -v 'wayvnc 127.0.0.1 5900' || true)"
  assert_eq "" "$bad"
  assert_contains "$(cat device/usr/local/bin/desk)" "wayvnc 127.0.0.1 5900"
}
