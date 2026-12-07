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

_all_pkgs() {
  local f
  for f in device/usr/share/fp5/packages/*.list; do
    sed 's/#.*//' "$f" | tr -s ' \t' '\n\n' | sed '/^$/d'
  done | sort -u
}

_fetch_index() {
  # $1 URL, $2 decompressor, $3 target file (names + provides)
  local raw="$T/idx.$$.raw"
  curl -fsSL --max-time 120 "$1" -o "$raw" 2>/dev/null || return 1
  "$2" -dc < "$raw" | awk '
    /^Package: / {print $2}
    /^Provides: / {sub(/^Provides: /, ""); n = split($0, a, /, */)
      for (i = 1; i <= n; i++) { sub(/ .*/, "", a[i]); print a[i] } }' >> "$3"
}

test_lists_resolvable() {
  [ "${FP5_OFFLINE:-}" = 1 ] && skip "FP5_OFFLINE=1"
  local idx="$T/index.txt" d u
  : > "$idx"
  for d in main non-free-firmware; do
    _fetch_index "https://deb.debian.org/debian/dists/trixie/$d/binary-arm64/Packages.xz" xz "$idx" \
      || skip "download failed (Debian $d)"
    _fetch_index "https://repo.mobian.org/dists/trixie/$d/binary-arm64/Packages.gz" gzip "$idx" \
      || skip "download failed (Mobian $d)"
  done
  sort -u "$idx" -o "$idx"
  local missing
  missing="$(_all_pkgs | grep -vxFf "$idx")" || true
  assert_eq "" "$missing" "packages not in the trixie arm64 index"
}

test_no_mobian_base() {
  local hits
  hits="$(_all_pkgs | grep -xE 'mobian-base|mobian-phosh')" || true
  assert_eq "" "$hits" "forbidden meta packages"
}

test_every_line_has_comment() {
  local f bad
  for f in device/usr/share/fp5/packages/*.list; do
    bad="$(grep -vE '^[[:space:]]*$|^[[:space:]]*#|^[^#]+#[[:space:]]*[^[:space:]]' "$f")" || true
    assert_eq "" "$bad" "line without a reason in $f"
  done
}

# ./fp5 flutter-deploy copies apps with rsync, so the phone needs it.
test_phase3_has_rsync() {
  sed 's/#.*//' device/usr/share/fp5/packages/phase3.list | tr -s ' \t' '\n\n' | grep -qx rsync \
    || _fail "rsync is missing in phase3.list"
}

# NetworkManager "shared" mode on usb0 (phone 10.66.0.1/24) runs dnsmasq.
# dnsmasq-base is only a Recommends of network-manager, so it must be listed.
test_phase1_has_dnsmasq_base() {
  sed 's/#.*//' device/usr/share/fp5/packages/phase1.list | tr -s ' \t' '\n\n' | grep -qx dnsmasq-base \
    || _fail "dnsmasq-base is missing in phase1.list"
}

# Speaker sound for all apps (spec 2026-12-07-audio-speaker). No rtkit.
test_phase2_has_audio() {
  local words p
  words="$(sed 's/#.*//' device/usr/share/fp5/packages/phase2.list | tr -s ' \t' '\n\n')"
  for p in pipewire pipewire-pulse pipewire-alsa wireplumber alsa-utils; do
    printf '%s\n' "$words" | grep -qx "$p" || _fail "$p is missing in phase2.list"
  done
  case "$words" in *rtkit*) _fail "rtkit must not be in phase2.list" ;; esac
}
