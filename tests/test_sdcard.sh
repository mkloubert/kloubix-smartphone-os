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

SDC="$ROOT/device/usr/local/sbin/fp5-sdcard"

# Fake root with an SD card (mmcblk0, 8 GB) and an internal disk (sda).
_sd_setup() {
  local p
  R="$T/root"
  mkdir -p "$R/sys/block/mmcblk0/device" "$R/sys/block/sda/device" "$R/etc" "$R/proc"
  echo SD > "$R/sys/block/mmcblk0/device/type"
  echo 15625000 > "$R/sys/block/mmcblk0/size"
  : > "$R/proc/mounts"
  for p in wipefs mkfs.ext4 mount chown systemctl; do make_stub "$p" 0; done
  cat > "$T/bin/cryptsetup" <<'EOS'
#!/usr/bin/env bash
echo "cryptsetup $*" >> "$STUB_LOG"
cat >> "$STUB_LOG.cryptsetup.stdin"
[ "$1" = luksUUID ] && echo "1234-uuid"
exit 0
EOS
  chmod +x "$T/bin/cryptsetup"
}

_enc() { printf 'ERASE\nsecret-pass\nsecret-pass\n' | "$SDC" encrypt --root "$R" "$@"; }

test_wrong_confirmation_writes_nothing() {
  _sd_setup
  local rc=0
  OUT="$(printf 'erase\nsecret-pass\nsecret-pass\n' | "$SDC" encrypt --root "$R" 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
  assert_not_contains "$(cat "$STUB_LOG")" "cryptsetup"
}

test_refuses_non_mmc_device() {
  _sd_setup
  assert_status 1 _enc --device /dev/sda
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
}

test_no_card() {
  _sd_setup
  rm -rf "$R/sys/block/mmcblk0"
  assert_status 1 _enc
  assert_contains "$OUT" "no SD card"
}

test_two_cards_need_device() {
  _sd_setup
  mkdir -p "$R/sys/block/mmcblk1/device"
  echo SD > "$R/sys/block/mmcblk1/device/type"
  assert_status 1 _enc
  assert_contains "$OUT" "--device"
}

test_refuses_when_in_use() {
  _sd_setup
  echo "/dev/mmcblk0p1 /mnt ext4 rw 0 0" > "$R/proc/mounts"
  assert_status 1 _enc
  assert_contains "$OUT" "in use"
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
}

test_encrypt_sequence() {
  _sd_setup
  assert_status 0 _enc
  assert_contains "$OUT" "ALL DATA ON THE SD CARD WILL BE ERASED."
  assert_contains "$OUT" "8 GB"
  local order
  order="$(awk '{ if ($1=="cryptsetup") print $1"-"$2; else print $1 }' "$STUB_LOG" | grep -v -e luksUUID | tr '\n' ' ')"
  assert_eq "wipefs cryptsetup-luksFormat cryptsetup-luksAddKey cryptsetup-open mkfs.ext4 systemctl mount chown " "$order"
  assert_not_contains "$(cat "$STUB_LOG")" "secret-pass"
  assert_contains "$(cat "$STUB_LOG.cryptsetup.stdin")" "secret-pass"
  assert_contains "$(cat "$STUB_LOG")" "--cipher aes-xts-plain64 --key-size 512 --hash sha512 --pbkdf argon2id"
}

test_crypttab_fstab_lines() {
  _sd_setup
  echo "sdcard UUID=old /x luks" > "$R/etc/crypttab"
  echo "other line" >> "$R/etc/fstab"
  assert_status 0 _enc
  assert_status 0 _enc
  assert_eq "sdcard UUID=1234-uuid /etc/cryptsetup-keys.d/sdcard.key luks,nofail" "$(cat "$R/etc/crypttab")"
  assert_eq "other line
/dev/mapper/sdcard /media/sdcard ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2" "$(cat "$R/etc/fstab")"
}

test_keyfile_mode() {
  _sd_setup
  assert_status 0 _enc
  local k="$R/etc/cryptsetup-keys.d/sdcard.key"
  assert_eq 64 "$(wc -c < "$k" | tr -d ' ')"
  assert_eq 400 "$(stat -c %a "$k" 2>/dev/null || stat -f %Lp "$k")"
  assert_eq 700 "$(stat -c %a "$R/etc/cryptsetup-keys.d" 2>/dev/null || stat -f %Lp "$R/etc/cryptsetup-keys.d")"
}

test_short_backup_passphrase() {
  _sd_setup
  local rc=0
  OUT="$(printf 'ERASE\n1234567\n1234567\n' | "$SDC" encrypt --root "$R" 2>&1)" || rc=$?
  assert_eq 1 "$rc"
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
}

test_status() {
  _sd_setup
  echo "sdcard UUID=x /k luks" > "$R/etc/crypttab"
  make_stub lsblk 0 "crypto_LUKS"
  assert_status 0 "$SDC" status --root "$R"
  assert_contains "$OUT" "/dev/mmcblk0"
  assert_contains "$OUT" "Encrypted: yes"
  assert_contains "$OUT" "Auto-unlock: yes"
  assert_contains "$OUT" "Mounted at /media/sdcard: no"
  rm -rf "$R/sys/block/mmcblk0"
  assert_status 0 "$SDC" status --root "$R"
  assert_contains "$OUT" "no SD card"
}

test_device_must_be_sd_type() {
  _sd_setup
  mkdir -p "$R/sys/block/mmcblk1/device"
  echo MMC > "$R/sys/block/mmcblk1/device/type"
  assert_status 1 _enc --device /dev/mmcblk1
  assert_contains "$OUT" "not an SD card"
  assert_status 1 _enc --device /dev/mmcblk0p1
  assert_status 1 _enc --device /dev/mmcblk0boot0
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
}

test_refuses_when_holders_exist() {
  _sd_setup
  mkdir -p "$R/sys/block/mmcblk0/mmcblk0p1/holders/dm-3"
  assert_status 1 _enc
  assert_contains "$OUT" "in use"
  assert_not_contains "$(cat "$STUB_LOG")" "wipefs"
}

test_read_error_keeps_crypttab() {
  _sd_setup
  echo "sdcard UUID=old /x luks" > "$R/etc/crypttab"
  printf '#!/bin/sh\nexit 2\n' > "$T/bin/grep"
  chmod +x "$T/bin/grep"
  assert_status 1 _enc
  assert_eq "sdcard UUID=old /x luks" "$(cat "$R/etc/crypttab")"
  assert_contains "$OUT" "unfinished state"
}

test_luksaddkey_line() {
  _sd_setup
  assert_status 0 _enc
  assert_contains "$(cat "$STUB_LOG")" "cryptsetup luksAddKey --key-file=- /dev/mmcblk0 $R/etc/cryptsetup-keys.d/sdcard.key"
}
