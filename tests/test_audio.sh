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

# Tests for speaker sound (spec 2026-12-07-audio-speaker). Only kernel 7.3 has
# the two AW88261 amplifiers. Their firmware comes from the Android vendor
# partition (aw882xx_acf.bin), copied by droid-juicer (device, 2026-12-07).

JLIST=device/usr/share/fp5/droid-juicer/fairphone,fp5.toml
JFIX=tests/fixtures/droid-juicer-fairphone-fp5.toml.fixture
JCONF=/usr/share/droid-juicer/configs/fairphone,fp5.toml

test_juicer_list_has_amp_firmware() {
  assert_contains "$(cat "$JLIST")" '{ name = "aw882xx_acf.bin", rename = "aw88261_acf.bin" }'
}

# Our list replaces Mobian's, so it must keep every file of Mobian's list.
test_juicer_list_keeps_mobian_entries() {
  local line missing=""
  while IFS= read -r line; do
    case "$line" in
      *'name = "'* | 'dynpart = '*) grep -qF -- "$line" "$JLIST" || missing="$missing [$line]" ;;
    esac
  done < "$JFIX"
  assert_eq "" "$missing" "lines of Mobian's list missing in ours"
}

test_juicer_list_licences() {
  local c
  c="$(cat "$JLIST")"
  assert_contains "$c" "GNU Affero General Public License"
  assert_contains "$c" "Arnaud Ferraris"
  assert_contains "$c" "Permission is hereby granted"
}

# _juicer_root: a root with Mobian's list, our template and a dummy fp5-dtb-usb.
_juicer_root() {
  R="$T/root"
  mkdir -p "$R/usr/share/droid-juicer/configs" "$R/usr/share/fp5/droid-juicer" "$R/usr/local/sbin"
  echo mobian > "$R$JCONF"
  cp "$JLIST" "$R/usr/share/fp5/droid-juicer/"
  : > "$R/usr/local/sbin/fp5-dtb-usb"
  make_stub systemctl 0
}

test_phase1_hook_diverts_juicer_list() {
  _juicer_root
  make_stub dpkg-divert 0
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$R"
  assert_contains "$(cat "$STUB_LOG")" "dpkg-divert --root=$R --local --rename --divert $JCONF.mobian --add $JCONF"
  cmp -s "$JLIST" "$R$JCONF" || _fail "our list was not installed"
}

test_phase1_hook_juicer_twice() {
  _juicer_root
  make_stub dpkg-divert 0
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$R"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$R"
  cmp -s "$JLIST" "$R$JCONF" || _fail "our list is not in place after the second run"
}

test_phase1_hook_without_droid_juicer() {
  _juicer_root
  rm -rf "$R/usr/share/droid-juicer"
  make_stub dpkg-divert 0
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$R"
  assert_contains "$OUT" "INFO"
  case "$(cat "$STUB_LOG")" in *dpkg-divert*) _fail "dpkg-divert was called" ;; esac
}

# A failed diversion must stop the build: a half-done one would go unseen.
test_phase1_hook_divert_fails() {
  _juicer_root
  make_stub dpkg-divert 1
  assert_status 1 bash device/usr/share/fp5/hooks/phase1.sh "$R"
  assert_contains "$OUT" "ERROR"
  assert_eq "mobian" "$(cat "$R$JCONF")" "Mobian's list must stay when the diversion fails"
}

ROUTE=device/usr/local/sbin/fp5-audio-route
UDEV=device/usr/share/fp5/overlay/phase2/etc/udev/rules.d/90-fp5-audio.rules
WPRULE=device/usr/share/fp5/overlay/phase2/etc/wireplumber/wireplumber.conf.d/51-fp5-audio.conf

# _cards <text>: write a /proc/asound/cards copy for FP5_ASOUND.
_cards() {
  mkdir -p "$T/asound"
  printf '%s\n' "$@" > "$T/asound/cards"
}

FP5_CARD=' 0 [F5             ]: qcm6490 - Fairphone 5'

test_route_sets_switch() {
  _cards "$FP5_CARD" '                      Fairphone 5'
  make_stub amixer 0
  FP5_ASOUND="$T/asound" assert_status 0 sh "$ROUTE" 0
  assert_contains "$(cat "$STUB_LOG")" "amixer -q -c 0 cset name=QUIN_MI2S_RX Audio Mixer MultiMedia1 on"
  assert_contains "$OUT" "speaker routing on"
}

test_route_all_cards() {
  _cards ' 0 [Device         ]: USB-Audio - USB Audio' '                      Some USB Audio' \
    ' 1 [F5             ]: qcm6490 - Fairphone 5' '                      Fairphone 5'
  make_stub amixer 0
  FP5_ASOUND="$T/asound" assert_status 0 sh "$ROUTE"
  assert_contains "$(cat "$STUB_LOG")" "amixer -q -c 1 cset"
  assert_not_contains "$(cat "$STUB_LOG")" "amixer -q -c 0"
}

test_route_other_card() {
  _cards ' 0 [Device         ]: USB-Audio - USB Audio' '                      Some USB Audio'
  make_stub amixer 0
  FP5_ASOUND="$T/asound" assert_status 0 sh "$ROUTE" 0
  assert_not_contains "$(cat "$STUB_LOG")" "amixer"
}

test_route_no_cards_file() {
  make_stub amixer 0
  FP5_ASOUND="$T/nothing" assert_status 0 sh "$ROUTE"
  assert_not_contains "$(cat "$STUB_LOG")" "amixer"
}

# Kernel 6.18 has the card but no amplifier routing: warn, never fail.
test_route_amixer_fails() {
  _cards "$FP5_CARD" '                      Fairphone 5'
  make_stub amixer 1
  FP5_ASOUND="$T/asound" assert_status 0 sh "$ROUTE" 0
  assert_contains "$OUT" "WARNING"
}

test_udev_rule() {
  local c
  c="$(cat "$UDEV")"
  assert_contains "$c" 'ACTION=="add"'
  assert_contains "$c" 'SUBSYSTEM=="sound"'
  assert_contains "$c" 'KERNEL=="controlC*"'
  assert_contains "$c" 'RUN+="/usr/local/sbin/fp5-audio-route %n"'
}

# Without this rule the card starts with profile "off" ("Dummy Output");
# "stereo-fallback" waits for a headset. "pro-audio" worked (device, 2026-12-07).
test_wireplumber_rule() {
  local c
  c="$(cat "$WPRULE")"
  assert_contains "$c" "monitor.alsa.rules"
  assert_contains "$c" 'api.alsa.card.name = "Fairphone 5"'
  assert_contains "$c" 'device.profile = "pro-audio"'
}

# The build runs fp5-phase in a chroot, so the hook sees "/" there too. It
# must route only on the real phone: /proc/cmdline has mobile.model=fp5.
_phase2_root() {
  make_stub systemctl 0
  mkdir -p "$T/r/etc" "$T/r/usr/local/sbin"
  echo "user:x:1000:1000::/home/user:/bin/bash" > "$T/r/etc/passwd"
  printf '#!/bin/sh\necho "route $*" >> "%s"\n' "$STUB_LOG" > "$T/r/usr/local/sbin/fp5-audio-route"
  chmod +x "$T/r/usr/local/sbin/fp5-audio-route"
}

test_phase2_hook_routes_on_phone() {
  _phase2_root
  echo "mobile.root=/dev/mapper/root mobile.model=fp5 ro quiet" > "$T/cmdline"
  FP5_CMDLINE="$T/cmdline" assert_status 0 bash device/usr/share/fp5/hooks/phase2.sh "$T/r"
  assert_contains "$(cat "$STUB_LOG")" "route"
}

test_phase2_hook_no_route_in_build() {
  _phase2_root
  echo "BOOT_IMAGE=/vmlinuz console=ttyS0" > "$T/cmdline"
  FP5_CMDLINE="$T/cmdline" assert_status 0 bash device/usr/share/fp5/hooks/phase2.sh "$T/r"
  assert_not_contains "$(cat "$STUB_LOG")" "route"
}

# Mobian's list is MIT: the copy in tests/fixtures keeps the notice.
test_juicer_fixture_has_mit_notice() {
  assert_contains "$(cat "$JFIX")" "Permission is hereby granted"
  assert_contains "$(cat "$JFIX")" "Arnaud Ferraris"
}
