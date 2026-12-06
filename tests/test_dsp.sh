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

# Tests for fp5-dsp-start: starts the audio DSP (ADSP) in the running system.
# The DSP firmware stays out of the initramfs (hook fp5-no-dsp-firmware), so
# the kernel does not start the ADSP by itself. Starting it by hand worked on
# the device (2026-12-06): battery, USB-C (ucsi) and sound came up, USB stayed.
DSP=device/usr/local/sbin/fp5-dsp-start
DSPUNIT=device/usr/share/fp5/overlay/phase1/etc/systemd/system/fp5-dsp-start.service

# _fake_rproc <n> <name> <state>
_fake_rproc() {
  mkdir -p "$T/class/remoteproc/remoteproc$1"
  echo "$2" > "$T/class/remoteproc/remoteproc$1/name"
  echo "$3" > "$T/class/remoteproc/remoteproc$1/state"
}

test_dsp_starts_offline_adsp() {
  export FP5_SYSCLASS="$T/class" FP5_UCSI_WAIT=0
  _fake_rproc 0 4080000.remoteproc running
  _fake_rproc 1 3700000.remoteproc offline
  _fake_rproc 3 a300000.remoteproc offline
  assert_status 0 sh "$DSP"
  assert_eq "start" "$(cat "$T/class/remoteproc/remoteproc1/state")"
  assert_eq "running" "$(cat "$T/class/remoteproc/remoteproc0/state")"
  assert_eq "offline" "$(cat "$T/class/remoteproc/remoteproc3/state")"
  assert_contains "$OUT" "fp5-dsp-start: started 3700000.remoteproc"
}

test_dsp_leaves_running_adsp() {
  export FP5_SYSCLASS="$T/class"
  _fake_rproc 1 3700000.remoteproc running
  assert_status 0 sh "$DSP"
  assert_eq "running" "$(cat "$T/class/remoteproc/remoteproc1/state")"
  assert_contains "$OUT" "already running"
}

test_dsp_without_adsp() {
  export FP5_SYSCLASS="$T/class"
  mkdir -p "$T/class/remoteproc"
  assert_status 0 sh "$DSP"
  assert_contains "$OUT" "not found"
}

test_dsp_files() {
  [ -x "$DSP" ] || _fail "$DSP is missing or not executable"
  assert_eq "#!/bin/sh" "$(sed -n 1p "$DSP")"
  assert_contains "$(cat "$DSP")" "GNU Affero General Public License"
  [ -f "$DSPUNIT" ] || _fail "$DSPUNIT is missing"
  local c
  c="$(cat "$DSPUNIT")"
  assert_contains "$c" "GNU Affero General Public License"
  assert_contains "$c" "After=pd-mapper.service"
  assert_contains "$c" "ConditionPathExists=/lib/firmware/updates/qcom/qcm6490/fairphone5/adsp.mbn"
  assert_contains "$c" "Type=oneshot"
  assert_contains "$c" "ExecStart=/usr/local/sbin/fp5-dsp-start"
  assert_contains "$c" "WantedBy=multi-user.target"
}

test_phase1_hook_enables_dsp_start() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/etc/systemd/system"
  : > "$r/etc/systemd/system/fp5-dsp-start.service"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --root=$r enable fp5-dsp-start.service"
}

# The ADSP takes over USB-C (pmic_glink). On the first boot it started 15 ms
# after mobile-usb-gadget enabled the gadget, and the Mac saw no USB device
# until the cable was plugged in again (device, 2026-12-06). So the ADSP
# starts first, and fp5-dsp-start waits until ucsi is ready.
test_dsp_unit_runs_before_usb_gadget() {
  assert_contains "$(cat "$DSPUNIT")" "Before=mobile-usb-gadget.service"
}

test_dsp_waits_for_ucsi() {
  export FP5_SYSCLASS="$T/class" FP5_UCSI_WAIT=10
  _fake_rproc 1 3700000.remoteproc offline
  mkdir -p "$T/class/power_supply"
  ( sleep 2; mkdir -p "$T/class/power_supply/ucsi-source-psy-pmic_glink.ucsi.01" ) &
  local start
  start="$(date +%s)"
  assert_status 0 sh "$DSP"
  [ -d "$T/class/power_supply/ucsi-source-psy-pmic_glink.ucsi.01" ] || _fail "returned before ucsi was ready"
  [ $(( $(date +%s) - start )) -lt 8 ] || _fail "waited too long"
  assert_contains "$OUT" "USB-C (ucsi) is ready"
}

test_dsp_ucsi_wait_has_a_limit() {
  export FP5_SYSCLASS="$T/class" FP5_UCSI_WAIT=2
  _fake_rproc 1 3700000.remoteproc offline
  mkdir -p "$T/class/power_supply"
  assert_status 0 sh "$DSP"
  assert_contains "$OUT" "ucsi is not ready"
}

# Kernel 6.18 names the ADSP remoteproc "adsp" (6.12: "3700000.remoteproc").
test_dsp_starts_adsp_by_new_name() {
  export FP5_SYSCLASS="$T/class" FP5_UCSI_WAIT=0
  _fake_rproc 0 modem running
  _fake_rproc 1 adsp offline
  assert_status 0 sh "$DSP"
  assert_eq "start" "$(cat "$T/class/remoteproc/remoteproc1/state")"
  assert_eq "running" "$(cat "$T/class/remoteproc/remoteproc0/state")"
  assert_contains "$OUT" "fp5-dsp-start: started adsp"
}

test_dsp_leaves_running_adsp_new_name() {
  export FP5_SYSCLASS="$T/class"
  _fake_rproc 1 adsp running
  assert_status 0 sh "$DSP"
  assert_eq "running" "$(cat "$T/class/remoteproc/remoteproc1/state")"
  assert_contains "$OUT" "adsp is already running"
}
