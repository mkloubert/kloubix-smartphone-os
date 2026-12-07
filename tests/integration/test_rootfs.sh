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

# Integration test: builds a phase 1 rootfs in the privileged builder and
# checks it. Needs root, network and the fp5-builder image. Run on the Mac:
#   ./fp5 test --integration rootfs
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd -P)"
. "$REPO/tests/lib.sh"
. "$REPO/builder/lib/rootfs.sh"

export FP5_LOCALE="${FP5_LOCALE:-de_DE.UTF-8}"
export FP5_TIMEZONE="${FP5_TIMEZONE:-Europe/Berlin}"
export FP5_KEYMAP="${FP5_KEYMAP:-de}"
export FP5_HOSTNAME="${FP5_HOSTNAME:-fp5}"
FP5_KERNEL="${FP5_KERNEL:-7.3}"

TEST_USER=tester
TEST_PASSWORD=test-password-123
TEST_PSK=test-wifi-psk-456

[ "$(id -u)" = 0 ] || { echo "ERROR: must run as root in the builder container." >&2; exit 1; }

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

echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyForTestsOnly test@fp5" > "$T/id_ed25519.pub"

echo "==> build_rootfs (phase 1, kernel $FP5_KERNEL)"
( build_rootfs "$R" 1 "$FP5_KERNEL" ) || _fail "build_rootfs failed"
echo "==> setup_user"
( setup_user "$R" "$TEST_USER" "$T/id_ed25519.pub" 3<<< "$TEST_PASSWORD" ) || _fail "setup_user failed"
echo "==> setup_wifi"
( setup_wifi "$R" "fp5 test net" 3<<< "$TEST_PSK" ) || _fail "setup_wifi failed"
echo "==> apply_phase 1"
( apply_phase "$R" 1 ) || _fail "apply_phase failed"
echo "==> finalize_rootfs"
( finalize_rootfs "$R" ) || _fail "finalize_rootfs failed"

echo "==> checks"
assert_eq "1" "$(cat "$R/etc/fp5-phase")" "/etc/fp5-phase"

# Speaker firmware: our droid-juicer list replaces Mobian's (dpkg-divert) and
# keeps every file of Mobian's list (spec 2026-12-07-audio-speaker).
J="$R/usr/share/droid-juicer/configs/fairphone,fp5.toml"
assert_contains "$(dpkg-divert --root="$R" --list)" "fairphone,fp5.toml.mobian"
[ -f "$J.mobian" ] || _fail "Mobian's droid-juicer list was not kept as $J.mobian"
assert_contains "$(cat "$J")" 'rename = "aw88261_acf.bin"'
while IFS= read -r line; do
  case "$line" in
    *'name = "'*) grep -qF -- "$line" "$J" || _fail "our droid-juicer list misses: $line" ;;
  esac
done < "$J.mobian"

assert_eq "1000" "$(chroot "$R" getent passwd "$TEST_USER" | cut -d: -f3)" "UID of $TEST_USER"
groups="$(chroot "$R" id -nG "$TEST_USER")"
for g in sudo netdev video input render; do
  assert_contains " $groups " " $g "
done
assert_contains "$(chroot "$R" getent shadow "$TEST_USER" | cut -d: -f2)" '$6$'
case "$(chroot "$R" getent shadow root | cut -d: -f2)" in
  '!'*) ;;
  *) _fail "root shadow entry does not start with '!'" ;;
esac

home="$R/home/$TEST_USER"
assert_eq "600 1000" "$(stat -c '%a %u' "$home/.ssh/authorized_keys")" "authorized_keys"
assert_eq "700 1000" "$(stat -c '%a %u' "$home/.ssh")" ".ssh"

hostkeys="$(ls "$R"/etc/ssh/ssh_host_* 2> /dev/null)" || true
assert_eq "" "$hostkeys" "SSH host keys"
# Kernels other than 6.12 come from Mobian staging (pinned to 100).
if [ "$FP5_KERNEL" = 6.12 ]; then
  want_sources="debian.sources
mobian.sources"
else
  want_sources="debian.sources
mobian-staging.sources
mobian.sources"
  assert_contains "$(cat "$R/etc/apt/preferences.d/mobian-staging")" "Pin-Priority: 100"
fi
assert_eq "$want_sources" "$(ls "$R/etc/apt/sources.list.d")" "sources.list.d"
# mobian.sources is the unchanged conffile of mobian-archive-keyring.
assert_eq "" "$(chroot "$R" dpkg --verify mobian-archive-keyring 2>&1)" "dpkg --verify mobian-archive-keyring"
[ -L "$R/etc/systemd/system/multi-user.target.wants/fp5-firstboot.service" ] \
  || _fail "fp5-firstboot.service is not enabled"
[ -f "$R/etc/systemd/system-preset/00-fp5.preset" ] || _fail "00-fp5.preset is missing"

if chroot "$R" dpkg-query -W -f='${Status}' mobian-base 2> /dev/null | grep -q 'install ok installed'; then
  _fail "mobian-base is installed"
fi
kpkg="$(kernel_package "$FP5_KERNEL")"
assert_contains "$(chroot "$R" dpkg-query -W -f='${Status}' "$kpkg" 2> /dev/null)" "install ok installed"
assert_contains "$(chroot "$R" dpkg-query -W -f='${Status}' unl0kr 2> /dev/null)" "install ok installed"
# Option B: no sc7280-support and no second kernel (6.12 would take over boot
# on its next update).
for p in sc7280-support linux-image-6.12-sc7280; do
  [ "$kpkg" = "$p" ] && continue
  if chroot "$R" dpkg-query -W -f='${Status}' "$p" 2> /dev/null | grep -q 'install ok installed'; then
    _fail "$p must not be installed"
  fi
done
# NetworkManager "shared" mode on usb0 needs dnsmasq (DHCP/DNS for the Mac).
chroot "$R" dpkg-query -W dnsmasq-base > /dev/null 2>&1 || _fail "dnsmasq-base is not installed"
assert_contains "$(chroot "$R" dpkg-query -W -f='${Status}' dnsmasq-base 2> /dev/null)" "install ok installed"
[ -f "$R/etc/unl0kr.conf" ] || _fail "/etc/unl0kr.conf is missing"
initrds="$(ls "$R"/boot/initrd.img-* 2> /dev/null)" || true
[ -n "$initrds" ] || _fail "no /boot/initrd.img-*"
dtbs="$(ls "$R"/usr/lib/linux-image-*/qcom/qcm6490-fairphone-fp5.dtb 2> /dev/null)" || true
[ -n "$dtbs" ] || _fail "no qcm6490-fairphone-fp5.dtb"

chroot_run "$R" nft -c -f /etc/nftables.conf || _fail "nft -c -f /etc/nftables.conf failed"

assert_eq "uninitialized" "$(cat "$R/etc/machine-id")" "machine-id"
assert_eq "$RESOLVED_STUB" "$(readlink "$R/etc/resolv.conf")" "resolv.conf"
[ ! -e "$R/usr/sbin/policy-rc.d" ] || _fail "policy-rc.d left behind"
assert_eq "fp5" "$(cat "$R/etc/hostname")" "hostname"
assert_eq "LANG=$FP5_LOCALE" "$(cat "$R/etc/default/locale")" "locale"
chroot "$R" locale -a | grep -qi "^${FP5_LOCALE%%.*}\.utf8\$" || _fail "locale $FP5_LOCALE not generated"

nm="$R/etc/NetworkManager/system-connections/fp5 test net.nmconnection"
assert_eq "600 0" "$(stat -c '%a %u' "$nm")" "nmconnection"
assert_contains "$(cat "$nm")" "key-mgmt=wpa-psk"
assert_contains "$(cat "$nm")" "psk=$TEST_PSK"

leaks="$(grep -rlF --exclude-dir=proc --exclude-dir=sys --exclude-dir=dev "$TEST_PASSWORD" "$R" 2> /dev/null)" || true
assert_eq "" "$leaks" "files with the plain text test password"

echo "PASS integration rootfs"
