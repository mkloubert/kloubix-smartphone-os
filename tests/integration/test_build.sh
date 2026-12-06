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

# Integration test: runs builder/build-image.sh end to end for phase 1, with
# test secrets on stdin, like "./fp5 build" does. Checks that the output
# folder holds only the three image files (and the .pubkey that the Mac side
# removes), that no secret is printed and that no temp rootfs is left over.
# Needs root, network and the fp5-builder image. Run on the Mac:
#   ./fp5 test --integration build
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd -P)"
. "$REPO/tests/lib.sh"

PASS=test-passphrase-123
PW=test-password-456

[ "$(id -u)" = 0 ] || { echo "ERROR: must run as root in the builder container." >&2; exit 1; }

setup_tmp
trap cleanup_tmp EXIT
O="$T/out"
mkdir -p "$O" "$T/tmp"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnly test@fp5" > "$O/.pubkey"

export FP5_BUILD_OUT="$O" TMPDIR="$T/tmp" FP5_PHASE=1 FP5_USER=tester FP5_WIFI_SSID=
export FP5_KERNEL="${FP5_KERNEL:-6.12}" FP5_HOSTNAME="${FP5_HOSTNAME:-fp5}"
export FP5_LOCALE="${FP5_LOCALE:-de_DE.UTF-8}" FP5_TIMEZONE="${FP5_TIMEZONE:-Europe/Berlin}"
export FP5_KEYMAP="${FP5_KEYMAP:-de}" FP5_IMAGE_SIZE="${FP5_IMAGE_SIZE:-4G}"

echo "==> build-image.sh (phase 1, kernel $FP5_KERNEL)"
rc=0
printf '%s\n%s\n\n' "$PASS" "$PW" | "$REPO/builder/build-image.sh" > "$T/build.log" 2>&1 || rc=$?
cat "$T/build.log"
assert_eq 0 "$rc" "exit code of build-image.sh"

echo "==> checks"
log="$(cat "$T/build.log")"
assert_contains "$log" "Installed size: "
assert_not_contains "$log" "$PASS"
assert_not_contains "$log" "$PW"
[ ! -e /dev/mapper/root ] || _fail "/dev/mapper/root is still open"

files="$(LC_ALL=C ls -A "$O")"
prefix="$(LC_ALL=C ls "$O" | sed -n 's/\.manifest$//p')"
[ -n "$prefix" ] || _fail "no manifest in the output folder: $files"
assert_eq ".pubkey
$prefix.boot.img
$prefix.manifest
$prefix.rootfs.img" "$files" "files in the output folder"
assert_eq "" "$(LC_ALL=C ls -A "$T/tmp")" "files left in TMPDIR"
case "$prefix" in fp5-phase1-*) ;; *) _fail "unexpected prefix '$prefix'" ;; esac

echo "PASS integration build"
