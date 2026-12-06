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

_desk_setup() {
  make_stub systemctl 0
  make_stub chvt 0
  printf '#!/usr/bin/env bash\necho "sudo $*" >> "$STUB_LOG"\nexec "$@"\n' > "$T/bin/sudo"
  chmod +x "$T/bin/sudo"
  DESK="$ROOT/device/usr/local/bin/desk"
  OVL="$ROOT/device/usr/share/fp5/overlay/phase2"
}

test_stop_uses_oneshot_unit() {
  _desk_setup
  assert_status 0 "$DESK" stop
  assert_eq "systemctl start --no-block fp5-desk-stop.service" "$(cat "$STUB_LOG")"
}

test_stop_unit_file_order() {
  _desk_setup
  local u="$OVL/etc/systemd/system/fp5-desk-stop.service"
  [ -f "$u" ] || _fail "unit is missing"
  assert_eq "ExecStart=/usr/bin/systemctl stop phosh.service
ExecStart=/usr/bin/systemctl start getty@tty1.service
ExecStart=/usr/bin/chvt 1" "$(grep '^ExecStart=' "$u")"
  assert_contains "$(cat "$u")" "Type=oneshot"
  assert_not_contains "$(cat "$u")" "[Install]"
}

test_start_and_restart() {
  _desk_setup
  assert_status 0 "$DESK" start
  assert_eq "systemctl start phosh.service" "$(cat "$STUB_LOG")"
  : > "$STUB_LOG"
  printf '#!/usr/bin/env bash\necho "systemctl $*" >> "$STUB_LOG"\n[ "$1" = is-active ] && exit 3\nexit 0\n' > "$T/bin/systemctl"
  assert_status 0 "$DESK" restart
  assert_eq "systemctl start --no-block fp5-desk-stop.service
systemctl is-active phosh.service
systemctl is-active fp5-desk-stop.service
systemctl start phosh.service" "$(cat "$STUB_LOG")"
}

test_restart_usage_hint() {
  _desk_setup
  assert_status 2 "$DESK"
  assert_contains "$OUT" "SSH"
}

test_no_sudo_for_unit_control() {
  _desk_setup
  assert_status 0 "$DESK" start
  assert_status 0 "$DESK" stop
  assert_not_contains "$(cat "$STUB_LOG")" "sudo"
}

test_status_output() {
  _desk_setup
  assert_status 0 "$DESK" status
  assert_eq "running" "$OUT"
  make_stub systemctl 3
  assert_status 0 "$DESK" status
  assert_eq "stopped" "$OUT"
}

test_autostart_toggle() {
  _desk_setup
  assert_status 0 "$DESK" enable-autostart
  assert_eq "sudo systemctl set-default graphical.target
systemctl set-default graphical.target
sudo systemctl enable phosh.service
systemctl enable phosh.service" "$(cat "$STUB_LOG")"
  : > "$STUB_LOG"
  assert_status 0 "$DESK" disable-autostart
  assert_eq "sudo systemctl set-default multi-user.target
systemctl set-default multi-user.target
sudo systemctl disable phosh.service
systemctl disable phosh.service" "$(cat "$STUB_LOG")"
}

test_unknown_subcommand() {
  _desk_setup
  assert_status 2 "$DESK" bogus
  assert_contains "$OUT" "Usage"
  assert_status 2 "$DESK"
}

test_phase2_hook_requires_uid1000() {
  _desk_setup
  mkdir -p "$T/r/etc"
  echo "user:x:1001:1001::/home/user:/bin/bash" > "$T/r/etc/passwd"
  assert_status 1 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
  assert_contains "$OUT" "ERROR: phosh.service expects UID 1000"
  assert_not_contains "$(cat "$STUB_LOG")" "disable"
  echo "user:x:1000:1000::/home/user:/bin/bash" > "$T/r/etc/passwd"
  assert_status 0 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --root=$T/r disable phosh.service"
  # idempotent
  assert_status 0 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
}

test_phase2_hook_reports_autostart_reset() {
  _desk_setup
  mkdir -p "$T/r/etc/systemd/system/graphical.target.wants"
  echo "user:x:1000:1000::/home/user:/bin/bash" > "$T/r/etc/passwd"
  assert_status 0 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
  assert_not_contains "$OUT" "autostart"
  ln -s /usr/lib/systemd/system/phosh.service "$T/r/etc/systemd/system/graphical.target.wants/phosh.service"
  assert_status 0 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
  assert_contains "$OUT" "desk enable-autostart"
  assert_eq 1 "$(printf '%s\n' "$OUT" | grep -c autostart)" "number of info lines"
}

test_phase2_hook_missing_passwd() {
  _desk_setup
  mkdir -p "$T/r"
  assert_status 1 bash "$ROOT/device/usr/share/fp5/hooks/phase2.sh" "$T/r"
  assert_contains "$OUT" "ERROR: phosh.service expects UID 1000"
}

test_polkit_rule_scoped() {
  _desk_setup
  local rule="$OVL/etc/polkit-1/rules.d/50-fp5-desk.rules" n
  [ -f "$rule" ] || _fail "rule file is missing"
  assert_contains "$(cat "$rule")" 'org.freedesktop.systemd1.manage-units'
  assert_contains "$(cat "$rule")" '"phosh.service"'
  assert_contains "$(cat "$rule")" '"getty@tty1.service"'
  assert_contains "$(cat "$rule")" '"fp5-desk-stop.service"'
  assert_contains "$(cat "$rule")" 'isInGroup("sudo")'
  for v in start stop restart; do assert_contains "$(cat "$rule")" "\"$v\""; done
  n="$(grep -c 'polkit.Result.YES' "$rule")"
  assert_eq 1 "$n" "number of Result.YES"
  # exactly one YES, and it comes after the last condition (unit/verb/group)
  local yes_line last_cond
  yes_line="$(grep -n 'polkit.Result.YES' "$rule" | cut -d: -f1)"
  last_cond="$(grep -n 'isInGroup\|lookup("unit")\|lookup("verb")\|manage-units' "$rule" | tail -1 | cut -d: -f1)"
  [ "$yes_line" -gt "$last_cond" ] || _fail "YES comes before the conditions"
}

test_phoc_ini() {
  _desk_setup
  local ini="$OVL/etc/phosh/phoc.ini"
  [ -f "$ini" ] || _fail "phoc.ini is missing"
  assert_contains "$(cat "$ini")" "[output:DSI-1]"
  assert_contains "$(sed -n '/\[output:DSI-1\]/,/^\[/p' "$ini")" "scale = 2.5"
  assert_contains "$(cat "$ini")" "[output:Virtual-1]"
  assert_contains "$(cat "$ini")" "[output:HEADLESS-1]"
}
