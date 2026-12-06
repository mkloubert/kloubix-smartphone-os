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

# apt-get and chroot are stubs. The chroot stub logs nothing itself.
# It removes the directory argument and runs the rest (-> apt-get stub).
_phase_setup() {
  make_stub apt-get 0
  make_stub systemctl 0
  make_stub runuser 0
  cat > "$T/bin/chroot" <<'EOS'
#!/usr/bin/env bash
shift
exec "$@"
EOS
  chmod +x "$T/bin/chroot"
  mkdir -p "$T/root/etc" "$T/root/home/user"
  echo "user:x:1000:1000::/home/user:/bin/bash" > "$T/root/etc/passwd"
  export FP5_SHARE="$ROOT/device/usr/share/fp5"
}

test_phase2_installs_1_then_2() {
  _phase_setup
  assert_status 0 device/usr/local/sbin/fp5-phase 2 --root "$T/root"
  local lines n
  lines="$(grep '^apt-get install' "$STUB_LOG")"
  n="$(printf '%s\n' "$lines" | wc -l | tr -d ' ')"
  assert_eq 3 "$n" "number of apt-get install"
  assert_contains "$(printf '%s\n' "$lines" | sed -n 1p)" "nftables"
  assert_not_contains "$(printf '%s\n' "$lines" | sed -n 1p)" "unl0kr"
  assert_eq "apt-get install -y --no-install-recommends unl0kr dropbear-initramfs" "$(printf '%s\n' "$lines" | sed -n 2p)"
  assert_contains "$(printf '%s\n' "$lines" | sed -n 3p)" "phosh-core"
  assert_contains "$lines" "--no-install-recommends"
  assert_eq 2 "$(cat "$T/root/etc/fp5-phase")"
}

test_late_list_installed_separately_after_main_list() {
  _phase_setup
  local share="$T/share"
  mkdir -p "$share/packages"
  printf 'foo # reason\n' > "$share/packages/phase1.list"
  printf 'bar # reason\n' > "$share/packages/phase1-late.list"
  printf 'baz # reason\n' > "$share/packages/phase2.list"
  FP5_SHARE="$share" assert_status 0 device/usr/local/sbin/fp5-phase 2 --root "$T/root"
  assert_eq "apt-get install -y --no-install-recommends foo
apt-get install -y --no-install-recommends bar
apt-get install -y --no-install-recommends baz" "$(grep '^apt-get install' "$STUB_LOG")"
}

test_missing_late_list_is_fine() {
  _phase_setup
  local share="$T/share"
  mkdir -p "$share/packages"
  printf 'foo # reason\n' > "$share/packages/phase1.list"
  FP5_SHARE="$share" assert_status 0 device/usr/local/sbin/fp5-phase 1 --root "$T/root"
  assert_eq "apt-get install -y --no-install-recommends foo" "$(grep '^apt-get install' "$STUB_LOG")"
}

test_no_apt_skips_late_list() {
  _phase_setup
  assert_status 0 device/usr/local/sbin/fp5-phase 1 --no-apt --root "$T/root"
  assert_not_contains "$(cat "$STUB_LOG")" "unl0kr"
}

test_with_sdk_requires_3() {
  _phase_setup
  assert_status 2 device/usr/local/sbin/fp5-phase 2 --with-sdk --root "$T/root"
}

test_with_sdk_installs_sdk_list() {
  _phase_setup
  assert_status 0 device/usr/local/sbin/fp5-phase 3 --with-sdk --root "$T/root"
  assert_contains "$(cat "$STUB_LOG")" "clang"
  assert_contains "$(cat "$STUB_LOG")" "runuser -u user -- env HOME=/home/user git -C /home/user clone"
  assert_eq 3 "$(cat "$T/root/etc/fp5-phase")"
}

test_no_apt_skips_apt() {
  _phase_setup
  assert_status 0 device/usr/local/sbin/fp5-phase 2 --no-apt --root "$T/root"
  assert_not_contains "$(cat "$STUB_LOG")" "apt-get"
  assert_eq 2 "$(cat "$T/root/etc/fp5-phase")"
}

test_comments_stripped() {
  _phase_setup
  assert_status 0 device/usr/local/sbin/fp5-phase 2 --root "$T/root"
  assert_not_contains "$(cat "$STUB_LOG")" "#"
}

test_overlay_and_hook_env() {
  _phase_setup
  local share="$T/share"
  mkdir -p "$share/packages" "$share/overlay/phase1/etc/x" "$share/hooks"
  printf 'foo # reason\n' > "$share/packages/phase1.list"
  echo hi > "$share/overlay/phase1/etc/x/f"
  printf '#!/bin/bash\necho "hook $1 $FP5_ROOT $FP5_WITH_SDK" > "$1/hook.out"\n' > "$share/hooks/phase1.sh"
  FP5_SHARE="$share" assert_status 0 device/usr/local/sbin/fp5-phase 1 --root "$T/root"
  assert_eq hi "$(cat "$T/root/etc/x/f")"
  assert_eq "hook $T/root $T/root " "$(cat "$T/root/hook.out")"
}

test_hook_gets_sdk_env() {
  _phase_setup
  local share="$T/share"
  mkdir -p "$share/packages" "$share/hooks"
  : > "$share/packages/phase1.list"; : > "$share/packages/phase2.list"
  : > "$share/packages/phase3.list"; : > "$share/packages/phase3-sdk.list"
  printf '#!/bin/bash\necho "$FP5_WITH_SDK" > "$1/sdk.out"\n' > "$share/hooks/phase3.sh"
  FP5_SHARE="$share" assert_status 0 device/usr/local/sbin/fp5-phase 3 --with-sdk --root "$T/root"
  assert_eq 1 "$(cat "$T/root/sdk.out")"
}

test_bad_phase_exits_2() {
  _phase_setup
  assert_status 2 device/usr/local/sbin/fp5-phase 4 --root "$T/root"
}
