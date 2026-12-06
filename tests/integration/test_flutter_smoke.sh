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

# Integration test: builds a new Flutter app for linux/arm64 and checks that
# it runs on a phase 3 rootfs. Runs in the privileged fp5-flutter image (it
# is based on fp5-builder). Needs root and network; it is slow. Run on the Mac:
#   ./fp5 test --integration flutter_smoke
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd -P)"
. "$REPO/tests/lib.sh"
. "$REPO/builder/lib/rootfs.sh"

export FP5_LOCALE="${FP5_LOCALE:-de_DE.UTF-8}"
export FP5_TIMEZONE="${FP5_TIMEZONE:-Europe/Berlin}"
export FP5_KEYMAP="${FP5_KEYMAP:-de}"
export FP5_HOSTNAME="${FP5_HOSTNAME:-fp5}"
FP5_KERNEL="${FP5_KERNEL:-6.18}"

[ "$(id -u)" = 0 ] || { echo "ERROR: must run as root in the fp5-flutter container." >&2; exit 1; }
command -v flutter > /dev/null 2>&1 || { echo "ERROR: flutter is missing. Run this in the fp5-flutter image." >&2; exit 1; }

setup_tmp
R="$T/rootfs"
cleanup() {
  local m
  for m in dev/pts dev sys proc; do
    mountpoint -q "$R/$m" 2> /dev/null && umount -l "$R/$m"
  done
  cleanup_tmp
}
trap cleanup EXIT

echo "==> flutter create hello_fp5"
(cd "$T" && flutter create --platforms linux hello_fp5) || _fail "flutter create failed"
echo "==> flutter build linux --release"
(cd "$T/hello_fp5" && flutter build linux --release) || _fail "flutter build linux failed"
flutter --version

B="$T/hello_fp5/build/linux/arm64/release/bundle"
[ -x "$B/hello_fp5" ] || _fail "no arm64 bundle: $(ls -d "$T"/hello_fp5/build/linux/*/release/bundle 2> /dev/null)"
assert_contains "$(file -L "$B/hello_fp5")" "ARM aarch64"

echo "==> rootfs with phase 3 (no SDK)"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnly test@fp5" > "$T/id_ed25519.pub"
( build_rootfs "$R" 3 "$FP5_KERNEL" ) || _fail "build_rootfs failed"
# The phase 2 hook needs the user with UID 1000.
( setup_user "$R" tester "$T/id_ed25519.pub" 3<<< "test-password-123" ) || _fail "setup_user failed"
( apply_phase "$R" 3 ) || _fail "apply_phase 3 failed"
assert_eq "3" "$(cat "$R/etc/fp5-phase")" "/etc/fp5-phase"

echo "==> ldd in the rootfs"
mkdir -p "$R/opt/hello_fp5"
cp -R "$B/." "$R/opt/hello_fp5/"
out="$(chroot "$R" sh -c 'cd /opt/hello_fp5 && for f in hello_fp5 lib/*.so; do echo "== $f"; ldd "$f" || echo "ldd failed: $f"; done' 2>&1)"
echo "$out"
assert_contains "$out" "== hello_fp5"
assert_contains "$out" "libgtk-3.so.0 => /"
assert_contains "$out" "libflutter_linux_gtk.so => /"
assert_not_contains "$out" "not found"
assert_not_contains "$out" "ldd failed"

echo "PASS integration flutter_smoke"
