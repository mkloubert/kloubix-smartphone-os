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

# Unit tests for builder/lib/image.sh (no root). Every tool that needs root
# (losetup, cryptsetup, mount, mkfs.ext4, chroot, ...) is a PATH stub.

UUID=0b5f2c1e-1111-2222-3333-444455556666
SECRET='p@ss word "x" $y'
KVER=6.12.90-sc7280

# _mode <file>: octal permission bits (GNU and BSD stat).
_mode() {
  stat -c %a "$1" 2> /dev/null || stat -f %Lp "$1"
}

_load() {
  . builder/lib/image.sh
  export TMPDIR="$T/tmp" FP5_DM_DIR="$T/mapper"
  mkdir -p "$TMPDIR" "$FP5_DM_DIR"
}

# _stub <name> <body>: stub that logs argv (and piped stdin + '|') then runs body.
_stub() {
  {
    echo '#!/usr/bin/env bash'
    # chroot_run runs chroot with env -i: keep the paths in the stub itself.
    printf 'STUB_LOG=%q\nT=%q\n' "$STUB_LOG" "$T"
    echo 'echo "'"$1"' $*" >> "$STUB_LOG"'
    echo 'if [ -p /dev/stdin ]; then cat >> "$STUB_LOG.'"$1"'.stdin"; echo "|" >> "$STUB_LOG.'"$1"'.stdin"; fi'
    echo "$2"
    echo 'exit 0'
  } > "$T/bin/$1"
  chmod +x "$T/bin/$1"
}

_image_stubs() {
  _stub losetup 'case "$1" in --find) echo /dev/loop7 ;; esac'
  _stub cryptsetup '[ "$1" = luksUUID ] && echo '"$UUID"'
[ "$1" = status ] && { [ -e "$T/stale_root" ] || exit 4; }
[ "$1" = open ] && [ -n "${FAIL_OPEN:-}" ] && exit 1'
  _stub mkfs.ext4 'echo "MKE2FS_DEVICE_SECTSIZE=${MKE2FS_DEVICE_SECTSIZE:-}" >> "$STUB_LOG"'
  _stub truncate ': > "${!#}"'
  _stub mount ''
  _stub umount ''
  _stub chroot 'case "$*" in
  *linux-version*) echo '"$KVER"' ;;
  *unmkinitramfs*) [ -e "$T/no_cryptroot" ] || echo "root UUID='"$UUID"' none luks,initramfs,keyscript=/x" ;;
esac'
  _stub mkbootimg 'while [ $# -gt 1 ]; do [ "$1" = -o ] && echo boot > "$2"; shift; done'
  _stub img2simg '[ -n "${FAIL_SIMG:-}" ] && exit 1; cp "$1" "$2"'
  _stub dpkg-query 'printf "base-files\t13.8\nsystemd\t257.9-1\n"'
}

# _fake_root <dir>: rootfs with a kernel, DTB and initrd.
_fake_root() {
  mkdir -p "$1/boot" "$1/etc/cryptsetup-initramfs" "$1/usr/lib/linux-image-$KVER/qcom"
  echo vmlinuz > "$1/boot/vmlinuz-$KVER"
  echo initrd > "$1/boot/initrd.img-$KVER"
  echo dtb > "$1/usr/lib/linux-image-$KVER/qcom/qcm6490-fairphone-fp5.dtb"
  printf '# conf-hook\n#CRYPTSETUP=\nKEYFILE_PATTERN=\n' > "$1/etc/cryptsetup-initramfs/conf-hook"
}

test_write_crypttab_fstab() {
  _load
  local M="$T/mnt"
  mkdir -p "$M/etc/cryptsetup-initramfs"
  echo "# UNCONFIGURED FSTAB" > "$M/etc/fstab"
  printf '# conf-hook\n#CRYPTSETUP=\nKEYFILE_PATTERN=\n' > "$M/etc/cryptsetup-initramfs/conf-hook"
  assert_status 0 write_crypttab_fstab "$M" "$UUID"
  assert_eq "root UUID=$UUID none luks,initramfs,keyscript=/usr/share/initramfs-tools/scripts/fp5-keyscript" \
    "$(cat "$M/etc/crypttab")" "crypttab"
  assert_eq "/dev/mapper/root / ext4 defaults,noatime,x-systemd.growfs 0 1" "$(cat "$M/etc/fstab")" "fstab"
  assert_eq "# conf-hook
KEYFILE_PATTERN=
CRYPTSETUP=y" "$(cat "$M/etc/cryptsetup-initramfs/conf-hook")" "conf-hook"
  assert_eq "644 644" "$(_mode "$M/etc/crypttab") $(_mode "$M/etc/fstab")" "modes"
}

test_write_crypttab_fstab_without_conf_hook() {
  _load
  mkdir -p "$T/mnt/etc"
  assert_status 0 write_crypttab_fstab "$T/mnt" "$UUID"
  assert_eq "CRYPTSETUP=y" "$(cat "$T/mnt/etc/cryptsetup-initramfs/conf-hook")"
}

test_write_crypttab_fstab_rejects_bad_uuid() {
  _load
  mkdir -p "$T/mnt/etc"
  assert_status 1 write_crypttab_fstab "$T/mnt" ""
  assert_status 1 write_crypttab_fstab "$T/mnt" "abc def"
  [ ! -e "$T/mnt/etc/crypttab" ] || _fail "crypttab written"
}

test_image_prefix() {
  _load
  local p
  p="$(image_prefix 2)"
  echo "$p" | grep -Eq '^fp5-phase2-[0-9]{8}-[0-9]{4}$' || _fail "bad prefix: $p"
  assert_eq "fp5-phase2-$(date +%Y%m%d)" "${p%-*}"
  assert_status 1 image_prefix 4
}

test_write_manifest() {
  _load
  _image_stubs
  local R="$T/root"
  _fake_root "$R"
  unset FP5_FLUTTER_VERSION
  assert_status 0 write_manifest "$R" "$T/m"
  assert_eq "kernel: $KVER
base-files	13.8
systemd	257.9-1" "$(cat "$T/m")"
  assert_contains "$(cat "$STUB_LOG")" "dpkg-query --admindir=$R/var/lib/dpkg -W"
  FP5_FLUTTER_VERSION=3.38.1 assert_status 0 write_manifest "$R" "$T/m"
  assert_eq "kernel: $KVER
flutter: 3.38.1" "$(head -2 "$T/m")"
}

test_make_encrypted_image_flow() {
  _load
  _image_stubs
  local R="$T/root" raw="$T/work/raw.img" boot="$T/work/boot.img" log
  _fake_root "$R"
  echo "hello" > "$R/etc/hostname"
  mkdir -p "$T/work"
  assert_status 0 make_encrypted_image "$R" "$raw" 64M "$boot" 3<<< "$SECRET"
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "losetup --find --show $raw"
  assert_contains "$log" "cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha512 --pbkdf argon2id --pbkdf-force-iterations 4 --pbkdf-memory 262144 --pbkdf-parallel 4 --key-file=- /dev/loop7"
  assert_contains "$log" "cryptsetup open --key-file=- /dev/loop7 root"
  assert_contains "$log" "mkfs.ext4 -q -b 4096 -L rootfs $FP5_DM_DIR/root"
  assert_contains "$log" "MKE2FS_DEVICE_SECTSIZE=4096"
  assert_contains "$log" "update-initramfs -u -k all"
  assert_contains "$log" "mkbootimg "
  assert_contains "$log" "cryptsetup close root"
  assert_contains "$log" "losetup -d /dev/loop7"
  # Each step must come after the one before it.
  local prev=0 n pat
  for pat in "losetup --find" "cryptsetup luksFormat" "cryptsetup open" "cryptsetup luksUUID" \
    "mkfs.ext4" "mount $FP5_DM_DIR/root" "update-initramfs" "unmkinitramfs" "mkbootimg" "cryptsetup close" "losetup -d"; do
    n="$(grep -nF "$pat" "$STUB_LOG" | head -1 | cut -d: -f1)"
    [ -n "$n" ] && [ "$n" -gt "$prev" ] || _fail "'$pat' is missing or out of order"
    prev="$n"
  done
  n="$(grep -nE "^umount $TMPDIR/fp5-mnt\.[A-Za-z0-9]+\$" "$STUB_LOG" | cut -d: -f1)"
  [ -n "$n" ] && [ "$n" -gt "$(grep -nF mkbootimg "$STUB_LOG" | cut -d: -f1)" ] \
    && [ "$n" -lt "$(grep -nF "cryptsetup close" "$STUB_LOG" | cut -d: -f1)" ] || _fail "umount of the rootfs is missing or out of order"
  assert_eq "boot" "$(cat "$boot")"
  [ -f "$raw" ] || _fail "raw image missing"
  assert_eq "" "$(ls "$TMPDIR")" "temp files left"
}

test_make_encrypted_image_needs_cryptroot_in_initramfs() {
  _load
  _image_stubs
  _fake_root "$T/root"
  mkdir -p "$T/work"
  touch "$T/no_cryptroot"
  assert_status 1 make_encrypted_image "$T/root" "$T/work/raw.img" 64M "$T/work/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "no crypttab entry for root"
  assert_not_contains "$(cat "$STUB_LOG")" "mkbootimg"
  # Failure after mount: umount of the rootfs comes before cryptsetup close.
  local um cl
  um="$(grep -nE "^umount $TMPDIR/fp5-mnt\.[A-Za-z0-9]+\$" "$STUB_LOG" | cut -d: -f1)"
  cl="$(grep -nF "cryptsetup close root" "$STUB_LOG" | cut -d: -f1)"
  [ -n "$um" ] && [ -n "$cl" ] && [ "$um" -lt "$cl" ] || _fail "umount ($um) must come before cryptsetup close ($cl)"
  assert_eq "" "$(ls -A "$T/work")" "work files left"
}

test_passphrase_never_in_argv() {
  _load
  _image_stubs
  local R="$T/root" err
  _fake_root "$R"
  mkdir -p "$T/work"
  err="$( (set -x; make_encrypted_image "$R" "$T/work/raw.img" 64M "$T/work/boot.img" 3<<< "$SECRET") 2>&1)" \
    || _fail "make_encrypted_image failed: $err"
  assert_not_contains "$(cat "$STUB_LOG")" "$SECRET"
  assert_not_contains "$err" "$SECRET"
  # Exactly the passphrase (no newline) on stdin, for luksFormat and open.
  assert_eq "$SECRET|
$SECRET|" "$(cat "$STUB_LOG.cryptsetup.stdin")" "cryptsetup stdin"
}

test_make_encrypted_image_cleans_up_on_failure() {
  _load
  _image_stubs
  local R="$T/root" raw="$T/work/raw.img" log
  _fake_root "$R"
  mkdir -p "$T/work"
  FAIL_OPEN=1 assert_status 1 make_encrypted_image "$R" "$raw" 64M "$T/work/boot.img" 3<<< "$SECRET"
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "losetup -d /dev/loop7"
  assert_not_contains "$log" "mkfs.ext4"
  assert_not_contains "$log" "cryptsetup close"
  [ ! -e "$raw" ] || _fail "raw image left behind"
  [ ! -e "$T/work/boot.img" ] || _fail "boot.img left behind"
  assert_eq "" "$(ls "$TMPDIR")" "temp files left"
}

test_make_encrypted_image_needs_passphrase() {
  _load
  _image_stubs
  _fake_root "$T/root"
  assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3< /dev/null
  assert_contains "$OUT" "no passphrase"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_make_encrypted_image_refuses_open_mapper() {
  _load
  _image_stubs
  _fake_root "$T/root"
  touch "$FP5_DM_DIR/root"
  assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "A device-mapper device 'root' already exists"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_make_image_files() {
  _load
  _image_stubs
  local R="$T/root" O="$T/out"
  _fake_root "$R"
  mkdir -p "$O"
  assert_status 0 make_image_files "$R" "$O" fp5-phase1-20261206-1200 64M 3<<< "$SECRET"
  assert_eq "fp5-phase1-20261206-1200.boot.img
fp5-phase1-20261206-1200.manifest
fp5-phase1-20261206-1200.rootfs.img" "$(ls -A "$O")" "out dir"
  assert_contains "$(cat "$STUB_LOG")" "img2simg $TMPDIR/"
  assert_contains "$(cat "$O/fp5-phase1-20261206-1200.manifest")" "kernel: $KVER"
  assert_eq "" "$(ls "$TMPDIR")" "work files left"
}

test_make_image_files_failure_leaves_nothing() {
  _load
  _image_stubs
  local R="$T/root" O="$T/out"
  _fake_root "$R"
  mkdir -p "$O"
  FAIL_SIMG=1 assert_status 1 make_image_files "$R" "$O" fp5-phase1-20261206-1200 64M 3<<< "$SECRET"
  assert_eq "" "$(ls -A "$O")" "out dir"
  assert_eq "" "$(ls "$TMPDIR")" "work files left"
}

test_make_encrypted_image_refuses_stale_dm_root() {
  _load
  _image_stubs
  _fake_root "$T/root"
  touch "$T/stale_root"
  assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "A device-mapper device 'root' already exists"
  assert_contains "$OUT" "losetup -D"
  assert_contains "$(cat "$STUB_LOG")" "cryptsetup status root"
  assert_not_contains "$(cat "$STUB_LOG")" "losetup --find"
  assert_not_contains "$(cat "$STUB_LOG")" "luksFormat"
}

test_make_encrypted_image_open_failure_message() {
  _load
  _image_stubs
  _fake_root "$T/root"
  FAIL_OPEN=1 assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "cryptsetup open failed"
  assert_contains "$OUT" "Restart Docker Desktop"
}

test_make_encrypted_image_refuses_existing_outputs() {
  _load
  _image_stubs
  _fake_root "$T/root"
  echo old > "$T/raw.img"
  assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "$T/raw.img already exists"
  assert_eq "old" "$(cat "$T/raw.img")" "old raw image kept"
  rm "$T/raw.img"
  echo old > "$T/boot.img"
  assert_status 1 make_encrypted_image "$T/root" "$T/raw.img" 64M "$T/boot.img" 3<<< "$SECRET"
  assert_contains "$OUT" "$T/boot.img already exists"
  assert_eq "old" "$(cat "$T/boot.img")" "old boot.img kept"
  assert_eq "" "$(cat "$STUB_LOG")"
}
