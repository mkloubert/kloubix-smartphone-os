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

# Tests for flash, doctor, ssh and restore-android (lib/flash.sh).
# fastboot is a PATH stub. Answers come from the variables FB_PRODUCT, FB_UNLOCKED.

_fsetup() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
  export FP5_CONFIG="$T/conf"
  mkdir -p "$T/out"
  P="$T/out/fp5-phase1-20261206-1200"
  touch "$P.boot.img" "$P.rootfs.img"
  cat > "$T/bin/fastboot" <<'STUB'
#!/usr/bin/env bash
echo "fastboot $*" >> "$STUB_LOG"
[ "$1" = "-s" ] && shift 2
case "$1 $2" in
  "getvar product") printf 'product: %s\nFinished. Total time: 0.001s\r\n' "${FB_PRODUCT:-FP5}" >&2 ;;
  "getvar unlocked") printf 'unlocked: %s\nFinished. Total time: 0.001s\n' "${FB_UNLOCKED:-yes}" >&2 ;;
  "getvar current-slot") printf 'current-slot: a\nFinished. Total time: 0.001s\n' >&2 ;;
  "devices "*) printf '%s\n' "${FB_DEVICES-ABC123	fastboot}" | grep . ;;
esac
exit 0
STUB
  chmod +x "$T/bin/fastboot"
}

# _stub_df <avail-kib>
_stub_df() {
  printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/x 1 1 %s 1%% /"\n' "$1" > "$T/bin/df"
  chmod +x "$T/bin/df"
}

test_doctor_low_space() {
  _fsetup
  _stub_df 1024
  make_stub docker 0
  assert_status 1 ./fp5 doctor
  assert_contains "$OUT" "MISSING  free space"
}

test_flash_wrong_product_aborts() {
  _fsetup
  export FB_PRODUCT=FP4
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot flash"
}

test_flash_locked_aborts() {
  _fsetup
  export FB_UNLOCKED=no
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_contains "$OUT" "fastboot flashing unlock"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot flash "
}

test_flash_requires_pair() {
  _fsetup
  rm "$P.rootfs.img"
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot"
  _fsetup
  rm "$P.boot.img"
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot"
}

test_flash_wrong_confirmation() {
  _fsetup
  assert_status 1 ./fp5 flash "$P" <<< "fp5"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot flash"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot -s ABC123 reboot"
}

test_flash_sequence() {
  _fsetup
  assert_status 0 ./fp5 flash "$P" <<< "FP5"
  local got
  got="$(grep 'flash\|erase\|reboot' "$STUB_LOG" | grep -v getvar)"
  assert_eq "fastboot -s ABC123 flash boot $P.boot.img
fastboot -s ABC123 flash userdata $P.rootfs.img
fastboot -s ABC123 erase dtbo
fastboot -s ABC123 reboot" "$got"
  assert_not_contains "$(grep -v ' -s ABC123 ' "$STUB_LOG" | grep -v 'fastboot devices')" "fastboot"
  assert_contains "$OUT" "NEVER lock the bootloader"
}

test_flash_bare_prefix_uses_out_dir() {
  _fsetup
  assert_status 0 ./fp5 flash fp5-phase1-20261206-1200 <<< "FP5"
  assert_contains "$(cat "$STUB_LOG")" "fastboot -s ABC123 flash boot $T/out/fp5-phase1-20261206-1200.boot.img"
}

test_boot_only_never_touches_userdata() {
  _fsetup
  assert_status 0 ./fp5 flash --boot-only "$P.boot.img" <<< "BOOT"
  assert_contains "$(cat "$STUB_LOG")" "fastboot -s ABC123 flash boot $P.boot.img"
  assert_contains "$(cat "$STUB_LOG")" "fastboot -s ABC123 reboot"
  assert_not_contains "$(cat "$STUB_LOG")" "userdata"
  assert_not_contains "$(cat "$STUB_LOG")" "erase"
}

test_boot_only_wrong_confirmation() {
  _fsetup
  assert_status 1 ./fp5 flash --boot-only "$P.boot.img" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot flash"
}

test_doctor_reports_missing_fastboot() {
  _fsetup
  rm "$T/bin/fastboot"
  # PATH has only symlinks to the needed tools, so no system fastboot can leak in.
  make_stub docker 0
  mkdir "$T/tools"
  local t
  for t in bash env awk sed grep df tail cat dirname mkdir uname; do
    ln -s "$(command -v $t)" "$T/tools/$t" 2> /dev/null || true
  done
  assert_status 1 env PATH="$T/bin:$T/tools" "$(command -v bash)" ./fp5 doctor
  assert_contains "$OUT" "MISSING"
  assert_contains "$OUT" "brew install android-platform-tools"
}

test_doctor_all_ok_with_device() {
  _fsetup
  _stub_df 52428800
  make_stub docker 0
  assert_status 0 ./fp5 doctor
  assert_contains "$OUT" "OK"
  assert_not_contains "$OUT" "MISSING"
  assert_contains "$OUT" "product: FP5"
  assert_contains "$OUT" "unlocked: yes"
}

test_doctor_missing_config() {
  _fsetup
  make_stub docker 0
  export FP5_CONFIG="$T/nope"
  assert_status 1 ./fp5 doctor
  assert_contains "$OUT" "MISSING"
  assert_contains "$OUT" "fp5.conf"
}

test_doctor_docker_not_running() {
  _fsetup
  make_stub docker 1
  assert_status 1 ./fp5 doctor
  assert_contains "$OUT" "MISSING"
  assert_contains "$OUT" "Docker Desktop"
}

test_ssh_uses_host_and_user() {
  _fsetup
  make_stub ssh 0
  assert_status 0 ./fp5 ssh uptime
  assert_contains "$(cat "$STUB_LOG")" "ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=\"$T/out/known_hosts\" tester@10.66.0.1 uptime"
}

test_ssh_creates_out_dir_for_known_hosts() {
  _fsetup
  rm -rf "$T/out"
  make_stub ssh 0
  assert_status 0 ./fp5 ssh uptime
  [ -d "$T/out" ] || _fail "out folder was not created"
}

test_full_flash_forgets_old_host_key() {
  _fsetup
  touch "$T/out/known_hosts"
  make_stub ssh-keygen 0 "noise from ssh-keygen"
  assert_status 0 ./fp5 flash "$P" <<< "FP5"
  assert_contains "$(cat "$STUB_LOG")" "ssh-keygen -R 10.66.0.1 -f $T/out/known_hosts"
  assert_contains "$(cat "$STUB_LOG")" "ssh-keygen -R [10.66.0.1]:2222 -f $T/out/known_hosts"
  assert_not_contains "$OUT" "noise from ssh-keygen"
}

test_full_flash_without_known_hosts_file() {
  _fsetup
  make_stub ssh-keygen 0
  assert_status 0 ./fp5 flash "$P" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh-keygen"
}

test_failed_flash_keeps_host_key() {
  _fsetup
  touch "$T/out/known_hosts"
  make_stub ssh-keygen 0
  assert_status 1 ./fp5 flash "$P" <<< "NO"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh-keygen"
}

test_boot_only_keeps_host_key() {
  _fsetup
  touch "$T/out/known_hosts"
  make_stub ssh-keygen 0
  assert_status 0 ./fp5 flash --boot-only "$P.boot.img" <<< "BOOT"
  assert_not_contains "$(cat "$STUB_LOG")" "ssh-keygen"
}

test_restore_android_prints_text_only() {
  _fsetup
  assert_status 0 ./fp5 restore-android
  assert_contains "$OUT" "support.fairphone.com"
  assert_contains "$OUT" "NEVER lock the bootloader"
  assert_not_contains "$(cat "$STUB_LOG")" "fastboot"
}

test_flash_no_device() {
  _fsetup
  export FB_DEVICES=""
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_contains "$OUT" "No phone in fastboot mode found"
  assert_not_contains "$(cat "$STUB_LOG")" "getvar"
}

test_flash_two_devices_aborts() {
  _fsetup
  export FB_DEVICES="AAA	fastboot
BBB	fastboot"
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_contains "$OUT" "More than one device"
  assert_not_contains "$(cat "$STUB_LOG")" "flash"
}

test_flash_two_devices_android_serial() {
  _fsetup
  export FB_DEVICES="AAA	fastboot
BBB	fastboot" ANDROID_SERIAL=BBB
  assert_status 0 ./fp5 flash "$P" <<< "FP5"
  assert_contains "$(cat "$STUB_LOG")" "fastboot -s BBB flash userdata"
  assert_not_contains "$(cat "$STUB_LOG")" "-s AAA"
}

test_flash_mid_failure_hint() {
  _fsetup
  cat > "$T/bin/fastboot" <<'STUB'
#!/usr/bin/env bash
echo "fastboot $*" >> "$STUB_LOG"
[ "$1" = "-s" ] && shift 2
case "$1 $2" in
  "getvar product") echo "product: FP5" >&2 ;;
  "getvar unlocked") echo "unlocked: yes" >&2 ;;
  "devices "*) printf 'ABC123\tfastboot\n' ;;
  "flash userdata") exit 1 ;;
esac
exit 0
STUB
  assert_status 1 ./fp5 flash "$P" <<< "FP5"
  assert_not_contains "$(cat "$STUB_LOG")" "erase"
  assert_not_contains "$(cat "$STUB_LOG")" "reboot"
  assert_contains "$OUT" "flash boot"
  assert_contains "$OUT" "NOT restarted"
  assert_contains "$OUT" "restore-android"
  assert_contains "$OUT" "NEVER lock the bootloader"
}

test_boot_only_requires_boot_img_name() {
  _fsetup
  assert_status 1 ./fp5 flash --boot-only "$P.rootfs.img" <<< "BOOT"
  assert_contains "$OUT" ".boot.img"
  assert_not_contains "$(cat "$STUB_LOG")" "flash"
}

test_flash_strips_suffix() {
  _fsetup
  touch "$P.manifest"
  assert_status 0 ./fp5 flash "$P.manifest" <<< "FP5"
  assert_contains "$(cat "$STUB_LOG")" "flash userdata $P.rootfs.img"
}

test_doctor_wrong_product_and_locked() {
  _fsetup
  make_stub docker 0
  _stub_df 52428800
  export FB_PRODUCT=FP4 FB_UNLOCKED=no
  assert_status 1 ./fp5 doctor
  assert_contains "$OUT" "MISSING  phone in fastboot mode has product 'FP4'"
  assert_contains "$OUT" "fastboot flashing unlock"
}

test_doctor_no_device_no_hang() {
  _fsetup
  make_stub docker 0
  _stub_df 52428800
  export FB_DEVICES=""
  assert_status 0 ./fp5 doctor
  assert_not_contains "$(cat "$STUB_LOG")" "getvar"
}

test_doctor_does_not_create_out_dir() {
  _fsetup
  make_stub docker 0
  _stub_df 52428800
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/new/out" > "$T/conf"
  assert_status 0 ./fp5 doctor
  [ ! -e "$T/new" ] || _fail "doctor created the output folder"
}
