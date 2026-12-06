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

# Encrypted root image for the Fairphone 5 (runs as root in the privileged
# fp5-builder container). Entry point for builder/build-image.sh:
#   make_image_files <rootdir> <outdir> <prefix> <size>   (passphrase on fd 3)
# It writes only <prefix>.boot.img, <prefix>.rootfs.img (sparse, LUKS2) and
# <prefix>.manifest to <outdir>. All work files stay in a temp dir.
# The LUKS passphrase is read from fd 3 and goes to cryptsetup on stdin only.
# Never run this file with set -x: make_encrypted_image switches xtrace off.

FP5_REPO="${FP5_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)}"
. "$FP5_REPO/builder/lib/bootimg.sh"

# Keyscript for the root device: unl0kr on the screen and askpass, so that
# cryptroot-unlock (./fp5 unlock over SSH) also works. See overlay/phase1.
FP5_KEYSCRIPT="/usr/share/initramfs-tools/scripts/fp5-keyscript"
# Device-mapper names are global in the Docker Desktop VM. A 'root' mapping
# left by an interrupted build blocks the next one.
FP5_DM_HINT="Restart Docker Desktop, or run: docker run --rm --privileged fp5-builder:latest sh -c 'umount -l /dev/mapper/root; cryptsetup close root; losetup -D'"

# image_prefix <phase>: fp5-phase<N>-<YYYYmmdd-HHMM>
image_prefix() {
  case "$1" in 1 | 2 | 3) ;; *) fp5_die "phase '$1' is invalid (1, 2 or 3)." ;; esac
  echo "fp5-phase$1-$(date +%Y%m%d-%H%M)"
}

# write_crypttab_fstab <mnt> <luks-uuid>: crypttab and fstab for /dev/mapper/root,
# and CRYPTSETUP=y. The initramfs option makes the cryptroot hook always add
# the root entry, even if it cannot detect the root device in the chroot.
write_crypttab_fstab() {
  local mnt="$1" uuid="$2" hook="$1/etc/cryptsetup-initramfs/conf-hook"
  case "$uuid" in
    "" | *[!0-9a-fA-F-]*) fp5_die "LUKS UUID '$uuid' is invalid." ;;
  esac
  echo "root UUID=$uuid none luks,initramfs,keyscript=$FP5_KEYSCRIPT" | _write_file "$mnt/etc/crypttab" 644
  echo "/dev/mapper/root / ext4 defaults,noatime,x-systemd.growfs 0 1" | _write_file "$mnt/etc/fstab" 644
  {
    [ -f "$hook" ] && grep -vE '^#?[[:space:]]*CRYPTSETUP=' "$hook"
    echo "CRYPTSETUP=y"
  } | _write_file "$hook" 644
}

# regen_initramfs <mnt>: rebuilds all initrds in the chroot (with crypttab).
regen_initramfs() {
  chroot_run "$1" update-initramfs -u -k all || fp5_die "update-initramfs failed."
}

# check_initramfs <mnt> <luks-uuid>: the newest initrd must contain the
# crypttab entry for root, or the phone cannot unlock its root device.
# Kept as a safety net in case the cryptroot hook skips the entry.
check_initramfs() {
  local mnt="$1" uuid="$2" v tab
  v="$(newest_kernel "$mnt")" || exit 1
  tab="$(chroot_run "$mnt" sh -c 'd="$(mktemp -d)" || exit 1
    unmkinitramfs "$1" "$d" && find "$d" -path "*/cryptroot/crypttab" -exec cat {} +
    rc=$?; rm -r -f "$d"; exit $rc' sh "/boot/initrd.img-$v")" \
    || fp5_die "cannot unpack /boot/initrd.img-$v."
  printf '%s\n' "$tab" | grep -Eq "^root[[:space:]]+UUID=$uuid[[:space:]]" \
    || fp5_die "the initramfs of kernel $v has no crypttab entry for root (UUID $uuid). The phone would not boot."
}

# write_manifest <rootdir> <out>: kernel version, Flutter version (if
# FP5_FLUTTER_VERSION is set) and all installed packages with versions.
write_manifest() {
  local root="$1" out="$2" v
  v="$(newest_kernel "$root")" || exit 1
  {
    echo "kernel: $v"
    if [ -n "${FP5_FLUTTER_VERSION:-}" ]; then echo "flutter: $FP5_FLUTTER_VERSION"; fi
    dpkg-query --admindir="$root/var/lib/dpkg" -W || fp5_die "dpkg-query failed."
  } > "$out" || fp5_die "cannot write $out"
}

# make_encrypted_image <rootdir> <out-raw.img> <size> <out-boot.img>
# Passphrase on fd 3. Creates a LUKS2 image with ext4, copies the rootfs into
# it, writes crypttab/fstab, rebuilds the initramfs and writes boot.img.
# On failure everything is undone and both output files are removed.
make_encrypted_image() (
  { set +x; } 2> /dev/null
  root="$1" raw="$2" size="$3" boot="$4" pass=""
  [ "$#" -eq 4 ] || fp5_die "usage: make_encrypted_image <rootdir> <out-raw.img> <size> <out-boot.img>"
  [ -n "$raw" ] && [ -n "$boot" ] || fp5_die "output paths must not be empty."
  dm="${FP5_DM_DIR:-/dev/mapper}"
  IFS= read -r -u 3 pass || true
  [ -n "$pass" ] || fp5_die "no passphrase received on fd 3."
  for f in "$raw" "$boot"; do
    [ ! -e "$f" ] || fp5_die "$f already exists. It is never overwritten."
  done
  # The container's /dev may not show a mapping that exists in the VM, so ask
  # device-mapper too.
  if [ -e "$dm/root" ] || cryptsetup status root > /dev/null 2>&1; then
    fp5_die "A device-mapper device 'root' already exists (probably from an interrupted build). $FP5_DM_HINT"
  fi
  [ -d "$root/etc" ] || fp5_die "rootfs '$root' not found."
  # No udev in the container: libdevmapper creates /dev/mapper nodes itself.
  export DM_DISABLE_UDEV=1

  loop="" opened=0 mounted=0 ok=0
  mnt="$(mktemp -d "${TMPDIR:-/tmp}/fp5-mnt.XXXXXX")" || fp5_die "cannot create a temp directory."
  cleanup() {
    if [ "$mounted" = 1 ]; then
      { umount "$mnt" || umount -l "$mnt"; } && mounted=0
    fi
    [ "$opened" = 1 ] && { cryptsetup close root || echo "WARNING: cannot close $dm/root" >&2; }
    [ -n "$loop" ] && { losetup -d "$loop" || echo "WARNING: cannot detach $loop" >&2; }
    # Never delete through a mount that is still active. After a (lazy)
    # umount the mount point is an empty directory again.
    if [ "$mounted" = 0 ]; then
      rm -rf "${mnt:?}"
    else
      echo "WARNING: $mnt is still mounted" >&2
    fi
    [ "$ok" = 1 ] || rm -f "${raw:?}" "${boot:?}"
    return 0
  }
  trap cleanup EXIT

  truncate -s "$size" "$raw" || fp5_die "cannot create $raw with size $size."
  loop="$(losetup --find --show "$raw")" || fp5_die "losetup failed (no free loop device?)."
  # Fixed argon2id cost (4 iterations, 256 MiB, 4 threads) instead of a
  # benchmark: the benchmark would run on the fast Mac VM, and unlocking on
  # the phone could then take far too long or need too much memory.
  printf '%s' "$pass" | cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 \
    --key-size 512 --hash sha512 --pbkdf argon2id \
    --pbkdf-force-iterations 4 --pbkdf-memory 262144 --pbkdf-parallel 4 --key-file=- "$loop" \
    || fp5_die "cryptsetup luksFormat failed."
  printf '%s' "$pass" | cryptsetup open --key-file=- "$loop" root \
    || fp5_die "cryptsetup open failed. If a device 'root' is left from an interrupted build: $FP5_DM_HINT"
  opened=1
  pass=""
  uuid="$(cryptsetup luksUUID "$loop")" && [ -n "$uuid" ] || fp5_die "cannot read the LUKS UUID."

  MKE2FS_DEVICE_SECTSIZE=4096 mkfs.ext4 -q -b 4096 -L rootfs "$dm/root" || fp5_die "mkfs.ext4 failed."
  mount "$dm/root" "$mnt" || fp5_die "cannot mount $dm/root."
  mounted=1
  # cp -a keeps owners, modes, links, ACLs and xattrs (file capabilities).
  cp -a "$root/." "$mnt/" || fp5_die "cannot copy the rootfs into the image."

  write_crypttab_fstab "$mnt" "$uuid"
  regen_initramfs "$mnt"
  check_initramfs "$mnt" "$uuid"
  make_bootimg "$mnt" "$boot" || exit 1

  umount "$mnt" || fp5_die "cannot unmount $mnt."
  mounted=0
  cryptsetup close root || fp5_die "cryptsetup close failed."
  opened=0
  losetup -d "$loop" || fp5_die "losetup -d $loop failed."
  loop=""
  ok=1
)

# make_image_files <rootdir> <outdir> <prefix> <size>; passphrase on fd 3.
# Writes <prefix>.boot.img, <prefix>.rootfs.img and <prefix>.manifest.
# FP5_WORK_DIR (default TMPDIR or /tmp) holds the raw image during the build;
# it must not be the output volume.
make_image_files() (
  root="$1" outdir="$2" prefix="$3" size="$4"
  [ "$#" -eq 4 ] || fp5_die "usage: make_image_files <rootdir> <outdir> <prefix> <size>"
  case "$prefix" in "" | */* | .*) fp5_die "prefix '$prefix' is invalid." ;; esac
  [ -n "$outdir" ] && [ -d "$outdir" ] || fp5_die "output directory '$outdir' does not exist."
  base="${outdir:?}/${prefix:?}"
  for ext in boot.img rootfs.img manifest; do
    [ ! -e "$base.$ext" ] || fp5_die "$base.$ext already exists."
  done

  work="$(mktemp -d "${FP5_WORK_DIR:-${TMPDIR:-/tmp}}/fp5-work.XXXXXX")" \
    || fp5_die "cannot create a work directory."
  ok=0
  finish() {
    rm -rf "${work:?}"
    [ "$ok" = 1 ] || rm -f "${base:?}.boot.img" "${base:?}.rootfs.img" "${base:?}.manifest"
    return 0
  }
  trap finish EXIT

  make_encrypted_image "$root" "$work/rootfs.raw" "$size" "$work/boot.img" || exit 1
  img2simg "$work/rootfs.raw" "$work/rootfs.img" || fp5_die "img2simg failed."
  rm -f "$work/rootfs.raw"
  write_manifest "$root" "$work/manifest"

  mv "$work/boot.img" "$base.boot.img" \
    && mv "$work/rootfs.img" "$base.rootfs.img" \
    && mv "$work/manifest" "$base.manifest" \
    || fp5_die "cannot move the images to $outdir."
  ok=1
)
