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

# Unit tests for builder/lib/bootimg.sh (no root). chroot and mkbootimg are
# PATH stubs.

CMDLINE='mobile.root=/dev/mapper/root mobile.qcomsoc=qcom/qcm6490 mobile.vendor=fairphone mobile.model=fp5 init=/sbin/init ro quiet'

# _bootimg_stubs <kernel-versions>: chroot prints the last (newest) version for
# "linux-version" calls; mkbootimg logs argv and copies its --kernel input
# to $T/kernel.seen and creates the -o file.
_bootimg_stubs() {
  cat > "$T/bin/chroot" <<STUB
#!/usr/bin/env bash
echo "chroot \$*" >> "\$STUB_LOG"
case "\$*" in *linux-version*) printf '%s\n' $1 | tail -1 ;; esac
exit 0
STUB
  cat > "$T/bin/mkbootimg" <<'STUB'
#!/usr/bin/env bash
echo "mkbootimg $*" >> "$STUB_LOG"
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    --kernel) cp "$2" "$T/kernel.seen"; shift ;;
    -o | --output) out="$2"; shift ;;
  esac
  shift
done
[ -n "$out" ] && echo bootimg > "$out"
exit 0
STUB
  chmod +x "$T/bin/chroot" "$T/bin/mkbootimg"
}

# _fake_kernel <root> <version>
_fake_kernel() {
  mkdir -p "$1/boot" "$1/usr/lib/linux-image-$2/qcom"
  echo "vmlinuz-$2" > "$1/boot/vmlinuz-$2"
  echo "initrd-$2" > "$1/boot/initrd.img-$2"
  echo "dtb-$2" > "$1/usr/lib/linux-image-$2/qcom/qcm6490-fairphone-fp5.dtb"
}

test_bootimg_args() {
  . builder/lib/bootimg.sh
  assert_eq "--header_version 2 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --second_offset 0x0 --tags_offset 0x100 --pagesize 4096 --dtb_offset 0x1f00000 --dtb /x.dtb" \
    "$(bootimg_args /x.dtb)"
}

test_bootimg_cmdline() {
  . builder/lib/bootimg.sh
  assert_eq "$CMDLINE" "$(bootimg_cmdline)"
  assert_not_contains "$(bootimg_cmdline)" "splash"
  assert_not_contains "$(bootimg_cmdline)" "1234"
}

test_make_bootimg_uses_newest_kernel() {
  . builder/lib/bootimg.sh
  _bootimg_stubs "6.12.90-sc7280 6.18.3-sc7280"
  local R="$T/root" v=6.18.3-sc7280
  _fake_kernel "$R" 6.12.90-sc7280
  _fake_kernel "$R" "$v"
  assert_status 0 make_bootimg "$R" "$T/out/boot.img"
  local log dtb="$R/usr/lib/linux-image-$v/qcom/qcm6490-fairphone-fp5.dtb"
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "chroot $R sh -c linux-version list | linux-version sort | tail -1"
  assert_contains "$log" "mkbootimg $(bootimg_args "$dtb") --kernel "
  assert_contains "$log" " --ramdisk $R/boot/initrd.img-$v --cmdline $CMDLINE -o $T/out/boot.img"
  assert_eq "vmlinuz-$v
dtb-$v" "$(cat "$T/kernel.seen")" "kernel = vmlinuz + dtb"
  assert_eq "bootimg" "$(cat "$T/out/boot.img")"
}

test_make_bootimg_fails_without_dtb() {
  . builder/lib/bootimg.sh
  _bootimg_stubs "6.12.90-sc7280"
  local R="$T/root"
  _fake_kernel "$R" 6.12.90-sc7280
  rm "$R/usr/lib/linux-image-6.12.90-sc7280/qcom/qcm6490-fairphone-fp5.dtb"
  assert_status 1 make_bootimg "$R" "$T/boot.img"
  assert_contains "$OUT" "qcm6490-fairphone-fp5.dtb"
  [ ! -e "$T/boot.img" ] || _fail "boot.img created"
}

test_make_bootimg_fails_without_kernel() {
  . builder/lib/bootimg.sh
  _bootimg_stubs ""
  mkdir -p "$T/root/boot"
  assert_status 1 make_bootimg "$T/root" "$T/boot.img"
  assert_contains "$OUT" "no kernel"
}
