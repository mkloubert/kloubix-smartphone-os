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

# Entry point in the fp5-builder container, started by "./fp5 build":
#   docker run ... -v <repo>:/fp5:ro -v <out>:/out -e FP5_PHASE ... \
#     fp5-builder:latest /fp5/builder/build-image.sh
# stdin: exactly three lines: LUKS passphrase, user password, Wi-Fi PSK (may be
# empty). They are passed on fd 3 (a pipe, no file) and never to argv or ENV.
# The SSH public key is <out>/.pubkey (copied and removed by the Mac side).
# The rootfs is built in a container-local temp dir; only the three image
# files go to <out>. FP5_BUILD_OUT (default /out) is for the integration test.

# xtrace would print secrets: always off.
{ set +x; } 2> /dev/null
set +o xtrace
set -uo pipefail

build_pass="" build_pw="" build_psk=""
IFS= read -r build_pass || true
IFS= read -r build_pw || true
IFS= read -r build_psk || true
# Nothing later may read the rest of stdin.
exec 0< /dev/null

HERE="$(cd "$(dirname "$0")" && pwd -P)"
# shellcheck source=builder/lib/image.sh
. "$HERE/lib/image.sh"

OUT="${FP5_BUILD_OUT:-/out}"
PUBKEY="$OUT/.pubkey"

[ "$(id -u)" = 0 ] || fp5_die "build-image.sh must run as root in the privileged builder container."
for v in FP5_PHASE FP5_KERNEL FP5_USER FP5_HOSTNAME FP5_LOCALE FP5_TIMEZONE FP5_KEYMAP FP5_IMAGE_SIZE; do
  [ -n "${!v:-}" ] || fp5_die "$v is not set."
done
case "$FP5_PHASE" in 1 | 2 | 3) ;; *) fp5_die "FP5_PHASE '$FP5_PHASE' is invalid (1, 2 or 3)." ;; esac
[ -d "$OUT" ] || fp5_die "output folder '$OUT' does not exist."
[ -f "$PUBKEY" ] || fp5_die "SSH public key '$PUBKEY' is missing."
[ -n "$build_pass" ] || fp5_die "no LUKS passphrase on stdin (line 1)."
[ -n "$build_pw" ] || fp5_die "no user password on stdin (line 2)."
[ -z "${FP5_WIFI_SSID:-}" ] || [ -n "$build_psk" ] || fp5_die "no Wi-Fi PSK on stdin (line 3)."

ROOT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fp5-rootfs.XXXXXX")" || fp5_die "cannot create a temp dir."
cleanup() {
  local m
  build_pass="" build_pw="" build_psk=""
  for m in dev/shm dev/pts dev sys proc; do
    mountpoint -q "$ROOT_DIR/$m" 2> /dev/null && umount -l "$ROOT_DIR/$m"
  done
  rm -rf --one-file-system "${ROOT_DIR:?}"
}
# Stopping: "./fp5 build" runs this script under docker --init (tini) with
# TINI_KILL_PROCESS_GROUP=1 and stops it with "docker kill --signal TERM".
# tini sends the signal to the whole process group: the running tool
# (mmdebstrap, apt, cryptsetup ...) ends, each subshell function (build_rootfs,
# chroot_run, make_image_files, make_encrypted_image) has no INT/TERM trap, so
# bash runs its EXIT trap (umount, cryptsetup close, rm) before it dies, and
# this shell waits for the foreground child, then runs "exit 130" -> cleanup.
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "==> Building the rootfs (phase $FP5_PHASE, kernel $FP5_KERNEL)"
build_rootfs "$ROOT_DIR" "$FP5_PHASE" "$FP5_KERNEL" || fp5_die "build_rootfs failed."

echo "==> Creating user $FP5_USER (UID 1000)"
setup_user "$ROOT_DIR" "$FP5_USER" "$PUBKEY" 3< <(printf '%s\n' "$build_pw") \
  || fp5_die "setup_user failed."
build_pw=""
unset build_pw

if [ -n "${FP5_WIFI_SSID:-}" ]; then
  echo "==> Adding Wi-Fi network $FP5_WIFI_SSID"
fi
setup_wifi "$ROOT_DIR" "${FP5_WIFI_SSID:-}" 3< <(printf '%s\n' "$build_psk") \
  || fp5_die "setup_wifi failed."
build_psk=""
unset build_psk

if [ "$FP5_PHASE" != 1 ]; then
  echo "==> Applying phase $FP5_PHASE"
fi
apply_phase "$ROOT_DIR" "$FP5_PHASE" || fp5_die "apply_phase failed."
finalize_rootfs "$ROOT_DIR" || fp5_die "finalize_rootfs failed."

echo "Installed size: $(du -sh "$ROOT_DIR" | cut -f1)"

PREFIX="$(image_prefix "$FP5_PHASE")" || exit 1
echo "==> Creating the encrypted image $PREFIX (size $FP5_IMAGE_SIZE)"
make_image_files "$ROOT_DIR" "$OUT" "$PREFIX" "$FP5_IMAGE_SIZE" 3< <(printf '%s\n' "$build_pass") \
  || fp5_die "make_image_files failed."
build_pass=""
unset build_pass

echo "==> Done: $PREFIX.boot.img, $PREFIX.rootfs.img and $PREFIX.manifest"
