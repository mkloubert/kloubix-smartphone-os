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

# Tests for the initramfs post-update hook fp5-bootimg. Only kernel installs
# run Mobian's zz-qcom-bootimg. A new initramfs from other package updates
# (cryptsetup, dropbear, unl0kr) must also go into the boot partition.
BI=device/usr/share/fp5/overlay/phase1/etc/initramfs/post-update.d/fp5-bootimg

test_bootimg_hook_file() {
  [ -x "$BI" ] || _fail "$BI is missing or not executable"
  assert_eq "#!/bin/sh" "$(sed -n 1p "$BI")"
  assert_contains "$(cat "$BI")" "GNU Affero General Public License"
}

test_bootimg_hook_runs_zz_qcom_bootimg() {
  printf '#!/bin/sh\necho "zz $*" >> "%s"\n' "$STUB_LOG" > "$T/zz"
  chmod +x "$T/zz"
  FP5_ZZ_BOOTIMG="$T/zz" assert_status 0 sh "$BI" 6.12-sc7280 /boot/initrd.img-6.12-sc7280
  assert_eq "zz 6.12-sc7280" "$(cat "$STUB_LOG")"
}

test_bootimg_hook_without_zz_qcom_bootimg() {
  FP5_ZZ_BOOTIMG="$T/missing" assert_status 0 sh "$BI" 6.12-sc7280 /boot/initrd.img-6.12-sc7280
  assert_contains "$OUT" "not found"
}

test_bootimg_hook_failure_does_not_stop_apt() {
  printf '#!/bin/sh\nexit 3\n' > "$T/zz"
  chmod +x "$T/zz"
  FP5_ZZ_BOOTIMG="$T/zz" assert_status 0 sh "$BI" 6.12-sc7280 /boot/initrd.img-6.12-sc7280
  assert_contains "$OUT" "WARNING"
}
