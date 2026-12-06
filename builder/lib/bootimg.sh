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

# boot.img for the Fairphone 5 (parameters from Mobian's
# mobian-recipes/devices/qcom/configs/sc7280.toml). On the phone, Mobian's
# kernel hook zz-qcom-bootimg later rebuilds boot.img from the current boot
# partition and reuses its cmdline, so the cmdline here must be exact.

FP5_REPO="${FP5_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)}"
. "$FP5_REPO/builder/lib/rootfs.sh"

FP5_DTB="qcom/qcm6490-fairphone-fp5.dtb"
FP5_CMDLINE="mobile.root=/dev/mapper/root mobile.qcomsoc=qcom/qcm6490 mobile.vendor=fairphone mobile.model=fp5 init=/sbin/init ro quiet"

# bootimg_args <dtb>: mkbootimg arguments without --kernel, --ramdisk and --cmdline.
bootimg_args() {
  echo "--header_version 2 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --second_offset 0x0 --tags_offset 0x100 --pagesize 4096 --dtb_offset 0x1f00000 --dtb $1"
}

bootimg_cmdline() {
  echo "$FP5_CMDLINE"
}

# newest_kernel <rootdir>: the newest installed kernel version in the rootfs.
# A staging kernel (6.18, 7.3) is installed next to 6.12 and wins here.
newest_kernel() {
  local v
  v="$(chroot "$1" sh -c 'linux-version list | linux-version sort | tail -1')" \
    || fp5_die "linux-version failed in $1."
  [ -n "$v" ] || fp5_die "no kernel found in $1/boot."
  echo "$v"
}

# make_bootimg <rootdir> <out.img>: kernel = vmlinuz + DTB, ramdisk = initrd.
make_bootimg() (
  root="$1" out="$2"
  v="$(newest_kernel "$root")" || exit 1
  vmlinuz="$root/boot/vmlinuz-$v"
  initrd="$root/boot/initrd.img-$v"
  dtb="$root/usr/lib/linux-image-$v/$FP5_DTB"
  for f in "$vmlinuz" "$initrd" "$dtb"; do
    [ -f "$f" ] || fp5_die "$f is missing (kernel $v)."
  done

  case "$dtb" in *[[:space:]]*) fp5_die "the rootfs path must not contain spaces: $root" ;; esac

  tmp="$(mktemp -d)" || fp5_die "cannot create a temp directory."
  trap 'rm -rf "$tmp"' EXIT
  cat "$vmlinuz" "$dtb" > "$tmp/kernel-dtb" || fp5_die "cannot join kernel and DTB."
  mkdir -p "$(dirname "$out")"
  # bootimg_args is split on purpose: it is a list of plain words.
  # shellcheck disable=SC2046
  mkbootimg $(bootimg_args "$dtb") --kernel "$tmp/kernel-dtb" --ramdisk "$initrd" \
    --cmdline "$(bootimg_cmdline)" -o "$out" || { rm -f "$out"; fp5_die "mkbootimg failed."; }
  [ -s "$out" ] || fp5_die "mkbootimg did not write $out."
)
