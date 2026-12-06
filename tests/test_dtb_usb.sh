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

# Tests for fp5-dtb-usb and its kernel postinst hook. Kernel 6.18 uses the
# flattened dwc3-qcom driver: it sets the VBUS override at probe only for
# dr_mode "peripheral". The FP5 DTB has "otg", so USB stayed "not attached".
# With "peripheral" in the DTB, USB unlock and SSH worked (device, 2026-12-06).
DTBUSB=device/usr/local/sbin/fp5-dtb-usb
DTBHOOK=device/usr/share/fp5/overlay/phase1/etc/kernel/postinst.d/fp5-dtb-usb
DTB_REL=qcom/qcm6490-fairphone-fp5.dtb

# _dtb_setup <value> <kernel...>: fake DTBs and fdtget/fdtput stubs.
# fdtget prints <value> (fails when $T/nonode exists); fdtput logs its args.
_dtb_setup() {
  local value="$1" v
  shift
  for v in "$@"; do
    mkdir -p "$T/root/usr/lib/linux-image-$v/qcom"
    : > "$T/root/usr/lib/linux-image-$v/$DTB_REL"
  done
  echo "$value" > "$T/value"
  cat > "$T/bin/fdtget" <<'STUB'
#!/bin/sh
echo "fdtget $*" >> "$STUB_LOG"
[ -e "$T/nonode" ] && { echo "Error at '/soc@0/usb@a600000': FDT_ERR_NOTFOUND" >&2; exit 1; }
cat "$T/value"
STUB
  cat > "$T/bin/fdtput" <<'STUB'
#!/bin/sh
echo "fdtput $*" >> "$STUB_LOG"
STUB
  chmod +x "$T/bin/fdtget" "$T/bin/fdtput"
  export FP5_DTB_ROOT="$T/root"
}

test_dtb_usb_sets_peripheral() {
  _dtb_setup otg 6.18-sc7280
  assert_status 0 sh "$DTBUSB" 6.18-sc7280
  assert_contains "$(cat "$STUB_LOG")" \
    "fdtput -t s $T/root/usr/lib/linux-image-6.18-sc7280/$DTB_REL /soc@0/usb@a600000 dr_mode peripheral"
  assert_contains "$OUT" "set dr_mode to peripheral"
}

test_dtb_usb_already_peripheral() {
  _dtb_setup peripheral 6.18-sc7280
  assert_status 0 sh "$DTBUSB" 6.18-sc7280
  assert_not_contains "$(cat "$STUB_LOG")" "fdtput"
}

test_dtb_usb_all_kernels() {
  _dtb_setup otg 6.12-sc7280 6.18-sc7280
  assert_status 0 sh "$DTBUSB"
  assert_contains "$(cat "$STUB_LOG")" "linux-image-6.12-sc7280/$DTB_REL /soc@0/usb@a600000 dr_mode peripheral"
  assert_contains "$(cat "$STUB_LOG")" "linux-image-6.18-sc7280/$DTB_REL /soc@0/usb@a600000 dr_mode peripheral"
}

test_dtb_usb_only_given_kernel() {
  _dtb_setup otg 6.12-sc7280 6.18-sc7280
  assert_status 0 sh "$DTBUSB" 6.18-sc7280
  assert_contains "$(cat "$STUB_LOG")" "linux-image-6.18-sc7280"
  assert_not_contains "$(cat "$STUB_LOG")" "linux-image-6.12-sc7280"
}

test_dtb_usb_missing_dtb() {
  _dtb_setup otg 6.18-sc7280
  assert_status 0 sh "$DTBUSB" 9.9-other
  assert_not_contains "$(cat "$STUB_LOG")" "fdtput"
}

# Kernel 6.12 has the old two-node layout (usb@a6f8800/usb@a600000, "otg"),
# and USB works there with "otg". So no flat node: leave it, no warning.
test_dtb_usb_old_layout_kept() {
  _dtb_setup otg 6.12-sc7280
  : > "$T/nonode"
  assert_status 0 sh "$DTBUSB" 6.12-sc7280
  assert_not_contains "$OUT" "WARNING"
  assert_contains "$OUT" "not changed"
  assert_not_contains "$(cat "$STUB_LOG")" "fdtput"
}

test_dtb_usb_without_fdtput() {
  _dtb_setup otg 6.18-sc7280
  export FP5_FDTPUT=fp5-no-such-fdtput
  assert_status 0 sh "$DTBUSB" 6.18-sc7280
  assert_contains "$OUT" "WARNING"
  assert_contains "$OUT" "device-tree-compiler"
  assert_not_contains "$(cat "$STUB_LOG")" "fdtput"
}

test_dtb_usb_postinst_hook() {
  [ -x "$DTBUSB" ] || _fail "$DTBUSB is missing or not executable"
  [ -x "$DTBHOOK" ] || _fail "$DTBHOOK is missing or not executable"
  assert_contains "$(cat "$DTBUSB")" "GNU Affero General Public License"
  assert_contains "$(cat "$DTBHOOK")" "GNU Affero General Public License"
  make_stub dtbusb
  export FP5_DTB_USB="$T/bin/dtbusb"
  assert_status 0 sh "$DTBHOOK" 6.18-sc7280 /boot/vmlinuz-6.18-sc7280
  assert_eq "dtbusb 6.18-sc7280" "$(cat "$STUB_LOG")"
}

# The kernel postinst runs run-parts --exit-on-error: the hook must not fail
# when the script is missing.
test_dtb_usb_hook_without_script() {
  export FP5_DTB_USB="$T/no-such-script"
  assert_status 0 sh "$DTBHOOK" 6.18-sc7280 /boot/vmlinuz-6.18-sc7280
  assert_contains "$OUT" "WARNING"
}

# run-parts runs /etc/kernel/postinst.d in C sort order. The DTB must be
# fixed before initramfs-tools (its update-initramfs runs fp5-bootimg) and
# before zz-qcom-bootimg write the boot partition.
test_dtb_usb_hook_runs_before_bootimg() {
  local first
  first="$(printf '%s\n' zz-qcom-bootimg initramfs-tools fp5-dtb-usb | LC_ALL=C sort | head -n 1)"
  assert_eq "fp5-dtb-usb" "$first"
}

test_phase1_hook_runs_dtb_usb() {
  assert_contains "$(cat device/usr/share/fp5/hooks/phase1.sh)" "fp5-dtb-usb"
  grep -q '^device-tree-compiler ' device/usr/share/fp5/packages/phase1.list \
    || _fail "phase1.list has no device-tree-compiler"
}
