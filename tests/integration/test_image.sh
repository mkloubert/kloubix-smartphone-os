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

# Integration test: builds a phase 1 rootfs, then the encrypted image set
# (boot.img, sparse rootfs.img, manifest) and checks it. Needs root, network
# and the fp5-builder image. Run on the Mac:
#   ./fp5 test --integration image
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd -P)"
. "$REPO/tests/lib.sh"
. "$REPO/builder/lib/image.sh"

export FP5_LOCALE="${FP5_LOCALE:-de_DE.UTF-8}"
export FP5_TIMEZONE="${FP5_TIMEZONE:-Europe/Berlin}"
export FP5_KEYMAP="${FP5_KEYMAP:-de}"
export FP5_HOSTNAME="${FP5_HOSTNAME:-fp5}"
FP5_KERNEL="${FP5_KERNEL:-6.18}"
SIZE="${FP5_IMAGE_SIZE:-4G}"

PASSPHRASE=test-passphrase-123
CMDLINE='mobile.root=/dev/mapper/root mobile.qcomsoc=qcom/qcm6490 mobile.vendor=fairphone mobile.model=fp5 init=/sbin/init ro quiet'
CHECK=fp5check

[ "$(id -u)" = 0 ] || { echo "ERROR: must run as root in the builder container." >&2; exit 1; }
[ ! -e /dev/mapper/root ] || { echo "ERROR: /dev/mapper/root is already open." >&2; exit 1; }

setup_tmp
R="$T/rootfs"
O="$T/out"
M="$T/mnt"
mkdir -p "$O" "$M"
cleanup() {
  local m
  mountpoint -q "$M" 2> /dev/null && umount "$M"
  [ -e "/dev/mapper/$CHECK" ] && cryptsetup close "$CHECK"
  for m in dev/shm dev/pts dev sys proc; do
    mountpoint -q "$R/$m" 2> /dev/null && umount -l "$R/$m"
  done
  cleanup_tmp
}
trap cleanup EXIT

echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnly test@fp5" > "$T/id_ed25519.pub"

echo "==> build_rootfs (phase 1, kernel $FP5_KERNEL)"
( build_rootfs "$R" 1 "$FP5_KERNEL" ) || _fail "build_rootfs failed"
( setup_user "$R" tester "$T/id_ed25519.pub" 3<<< "test-password-123" ) || _fail "setup_user failed"
( finalize_rootfs "$R" ) || _fail "finalize_rootfs failed"

PREFIX="$(image_prefix 1)"
echo "==> make_image_files ($PREFIX, $SIZE)"
( make_image_files "$R" "$O" "$PREFIX" "$SIZE" 3<<< "$PASSPHRASE" ) || _fail "make_image_files failed"
[ ! -e /dev/mapper/root ] || _fail "/dev/mapper/root is still open"

echo "==> checks"
assert_eq "$PREFIX.boot.img
$PREFIX.manifest
$PREFIX.rootfs.img" "$(ls -A "$O")" "files in the output directory"
KVER="$(chroot "$R" sh -c 'linux-version list | linux-version sort | tail -1')"
assert_contains "$(cat "$O/$PREFIX.manifest")" "kernel: $KVER"
assert_contains "$(cat "$O/$PREFIX.manifest")" "cryptsetup-initramfs"
assert_not_contains "$(cat "$O/$PREFIX.manifest")" "flutter:"

# boot.img header and cmdline.
unpack_bootimg --boot_img "$O/$PREFIX.boot.img" --out "$T/unpacked" > "$T/bootimg.txt" \
  || _fail "unpack_bootimg failed"
grep -qx 'boot image header version: 2' "$T/bootimg.txt" || _fail "header version is not 2: $(cat "$T/bootimg.txt")"
grep -qx 'page size: 4096' "$T/bootimg.txt" || _fail "page size is not 4096"
grep -qxF "command line args: $CMDLINE" "$T/bootimg.txt" || _fail "cmdline is wrong: $(grep 'command line' "$T/bootimg.txt")"

# The sparse image converts back to a LUKS2 image.
simg2img "$O/$PREFIX.rootfs.img" "$T/check.raw" || _fail "simg2img failed"
cryptsetup isLuks "$T/check.raw" || _fail "rootfs.img is not LUKS"
dump="$(cryptsetup luksDump "$T/check.raw")"
printf '%s\n' "$dump" | grep -Eq '^Version:[[:space:]]+2$' || _fail "luksDump does not show LUKS version 2"
assert_contains "$dump" "argon2id"
assert_contains "$dump" "aes-xts-plain64"
# Fixed PBKDF cost, not benchmarked on the build machine.
for want in 'Time cost:[[:space:]]+4' 'Memory:[[:space:]]+262144' 'Threads:[[:space:]]+4'; do
  printf '%s\n' "$dump" | grep -Eq "^[[:space:]]*$want\$" || _fail "luksDump does not show '$want': $dump"
done

printf '%s' "wrong-passphrase" | cryptsetup open --test-passphrase --key-file=- "$T/check.raw" \
  && _fail "a wrong passphrase was accepted"
# Typed passphrase (line from stdin, like a prompt) must work too.
echo "$PASSPHRASE" | cryptsetup open --test-passphrase "$T/check.raw" \
  || _fail "the typed passphrase does not open the image"
printf '%s' "$PASSPHRASE" | cryptsetup open --readonly --key-file=- "$T/check.raw" "$CHECK" \
  || _fail "cryptsetup open with the passphrase failed"
mount -o ro "/dev/mapper/$CHECK" "$M" || _fail "cannot mount the opened image"

fs="$(dumpe2fs -h "/dev/mapper/$CHECK" 2> /dev/null)" || _fail "dumpe2fs failed"
printf '%s\n' "$fs" | grep -Eq '^Block size:[[:space:]]+4096$' || _fail "ext4 block size is not 4096"
printf '%s\n' "$fs" | grep -Eq '^Filesystem volume name:[[:space:]]+rootfs$' || _fail "ext4 volume name is not rootfs"

uuid="$(cryptsetup luksUUID "$T/check.raw")"
assert_eq "root UUID=$uuid none luks,initramfs,keyscript=/usr/share/initramfs-tools/scripts/fp5-keyscript" \
  "$(cat "$M/etc/crypttab")" "crypttab"
assert_eq "/dev/mapper/root / ext4 defaults,noatime,x-systemd.growfs 0 1" "$(cat "$M/etc/fstab")" "fstab"
assert_eq "4755 0" "$(stat -c '%a %u' "$M/usr/bin/sudo")" "sudo setuid bit kept"
assert_eq "1000" "$(stat -c '%u' "$M/home/tester")" "home owner kept"

# The initramfs can unlock the root device with unl0kr.
initrd="$M/boot/initrd.img-$KVER"
list="$(lsinitramfs "$initrd")" || _fail "lsinitramfs failed"
assert_contains "$list" "unl0kr"
assert_contains "$list" "sbin/cryptsetup"
# dm-crypt is a module in the initrd, or built into the kernel.
# No "printf | grep -q" here: with pipefail, grep -q stops reading early and
# printf gets SIGPIPE on a long list (6.18 has 700+ modules in the initrd).
case "$list" in
  *dm-crypt.ko*) ;;
  *)
    grep -qx 'CONFIG_DM_CRYPT=y' "$M/boot/config-$KVER" 2> /dev/null \
      || _fail "dm-crypt is neither in the initrd nor built into kernel $KVER"
    ;;
esac
# cryptsetup >= 2 writes cryptroot/crypttab (no conf/conf.d/cryptroot any more).
assert_contains "$list" "cryptroot/crypttab"
assert_contains "$list" "fp5-keyscript"
assert_contains "$list" "lib/cryptsetup/askpass"
# Unlock over SSH on the USB network (./fp5 unlock).
assert_contains "$list" "sbin/dropbear"
assert_contains "$list" "cryptroot-unlock"
assert_contains "$list" "scripts/init-premount/fp5-usbnet"
assert_contains "$list" "scripts/init-bottom/fp5-usbnet"
assert_contains "$list" "conf/conf.d/fp5-usbnet"
assert_contains "$list" "udhcpd"
# unl0kr needs the real display driver: msm and the FP5 panel driver.
assert_contains "$list" "panel-raydium-rm692e5.ko"
assert_contains "$list" "drm/msm/msm.ko"
# Kernel >= 6.18: USB, gadget and touch are modules (fp5-usb-touch).
assert_contains "$list" "goodix_berlin_spi.ko"
assert_contains "$list" "dwc3-qcom.ko"
assert_contains "$list" "libcomposite.ko"
assert_contains "$list" "usb_f_ecm.ko"
unmkinitramfs "$initrd" "$T/initrd" || _fail "unmkinitramfs failed"
tab="$(find "$T/initrd" -path '*/cryptroot/crypttab' -exec cat {} +)"
# dropbear: the test key with the no-forwarding options, port 2222.
keys="$(find "$T/initrd" -path '*/.ssh/authorized_keys' -exec cat {} +)"
assert_contains "$keys" "no-port-forwarding,no-agent-forwarding,no-X11-forwarding ssh-ed25519 "
dbconf="$(find "$T/initrd" -path '*/etc/dropbear/dropbear.conf' -exec cat {} +)"
assert_contains "$dbconf" 'DROPBEAR_OPTIONS="-p 2222 -s -j -k"'
# The keyscript starts unl0kr after msm (black screen otherwise, device 2026-12-06).
ks="$(find "$T/initrd" -path '*/scripts/fp5-keyscript' -exec cat {} + | head -400)"
assert_contains "$ks" 'grep -q msm'
# FP5 device firmware stays out of the initramfs (with it, USB did not start).
assert_not_contains "$list" "qcm6490/fairphone5"
# Hooks and units for the running system.
[ -x "$M/etc/initramfs-tools/hooks/fp5-no-dsp-firmware" ] || _fail "hook fp5-no-dsp-firmware missing"
[ -x "$M/etc/initramfs/post-update.d/fp5-bootimg" ] || _fail "post-update hook fp5-bootimg missing"
[ -x "$M/usr/local/sbin/fp5-dsp-start" ] || _fail "fp5-dsp-start missing"
# The link target is absolute (/etc/...), so check the link, not the target.
[ -L "$M/etc/systemd/system/multi-user.target.wants/fp5-dsp-start.service" ] \
  || _fail "fp5-dsp-start.service is not enabled"
[ -f "$M/etc/systemd/system/fp5-dsp-start.service" ] || _fail "fp5-dsp-start.service missing"
[ -f "$M/etc/systemd/system/droid-juicer.service.d/fp5-retry.conf" ] || _fail "droid-juicer retry drop-in missing"
grep -q '^kernel.printk = 3 4 1 3' "$M/etc/sysctl.d/90-fp5-console.conf" 2> /dev/null \
  || _fail "console log level sysctl missing"
grep -q '^w /sys/class/graphics/fbcon/cursor_blink ' "$M/etc/tmpfiles.d/fp5-fbcon.conf" 2> /dev/null \
  || _fail "fbcon cursor blink tmpfiles entry missing"
printf '%s\n' "$tab" | grep -Eq "^root[[:space:]]+UUID=$uuid[[:space:]]" \
  || _fail "initramfs crypttab has no entry for root with UUID $uuid: $tab"

# Exactly one FP5 kernel, the one from FP5_KERNEL (a second one would write
# itself into boot on its next update).
kernels="$(chroot "$M" dpkg-query -W -f='${Status} ${Package}\n' 'linux-image-*-sc7280' 2> /dev/null \
  | grep '^install ok installed ' | awk '{print $4}')"
assert_eq "linux-image-$FP5_KERNEL-sc7280" "$kernels" "installed sc7280 kernels"
# USB device mode on kernel 6.18 needs dr_mode "peripheral" (fp5-dtb-usb).
[ -x "$M/etc/kernel/postinst.d/fp5-dtb-usb" ] || _fail "kernel hook fp5-dtb-usb missing"
[ -f "$M/usr/share/initramfs-tools/modules.d/fp5-usb-touch" ] || _fail "module list fp5-usb-touch missing"
# 6.12 has the old DTB layout and works with "otg" (fp5-dtb-usb leaves it).
if [ "$FP5_KERNEL" != 6.12 ]; then
  assert_eq "peripheral" \
    "$(chroot "$M" fdtget -t s "/usr/lib/linux-image-$KVER/qcom/qcm6490-fairphone-fp5.dtb" /soc@0/usb@a600000 dr_mode)" \
    "dr_mode in the FP5 DTB"
fi

# The boot.img ramdisk is the initrd from the image.
cmp -s "$T/unpacked/ramdisk" "$initrd" || _fail "boot.img ramdisk differs from $initrd"
# The boot.img kernel is vmlinuz + DTB, and its DTB is the FP5 DTB.
dtb="$M/usr/lib/linux-image-$KVER/qcom/qcm6490-fairphone-fp5.dtb"
cat "$M/boot/vmlinuz-$KVER" "$dtb" > "$T/kernel-dtb"
cmp -s "$T/unpacked/kernel" "$T/kernel-dtb" || _fail "boot.img kernel is not vmlinuz-$KVER + DTB"
cmp -s "$T/unpacked/dtb" "$dtb" || _fail "boot.img DTB differs from $dtb"

umount "$M"
cryptsetup close "$CHECK"

leaks="$(grep -lF "$PASSPHRASE" "$O"/* 2> /dev/null)" || true
assert_eq "" "$leaks" "output files with the plain text passphrase"

echo "PASS integration image"
