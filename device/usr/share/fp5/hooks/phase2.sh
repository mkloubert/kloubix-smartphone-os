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

# Phase 2 hook: fp5-phase calls it as "bash phase2.sh <DIR>"
# (FP5_ROOT=<DIR>, FP5_WITH_SDK=1 with --with-sdk). It checks for UID 1000 and
# keeps phosh.service disabled (autostart with "desk enable-autostart").
set -euo pipefail

dir="${1:?Usage: phase2.sh <DIR>}"

# phosh.service runs with User=1000.
if ! awk -F: '$3 == 1000 { found = 1 } END { exit !found }' "$dir/etc/passwd" 2>/dev/null; then
  echo "ERROR: phosh.service expects UID 1000, but $dir/etc/passwd has no user with this UID." >&2
  echo "Create the user with UID 1000 (see FP5_USER) and run the phase again." >&2
  exit 1
fi

# The phone must still boot to the terminal.
# A new run resets "desk enable-autostart"; say so.
for wants in "$dir"/etc/systemd/system/*.wants/phosh.service; do
  if [ -L "$wants" ]; then
    echo "INFO: desk autostart was on. phosh.service is disabled again. To turn it on again, run: desk enable-autostart"
    break
  fi
done
systemctl --root="$dir" disable phosh.service

# Speaker routing now, on the phone only (udev does it at each boot). The
# build runs this hook in a chroot, where "/" is also the target, so check the
# kernel command line of the running system: only the FP5 has mobile.model=fp5.
if grep -qw 'mobile.model=fp5' "${FP5_CMDLINE:-/proc/cmdline}" 2> /dev/null; then
  "$dir/usr/local/sbin/fp5-audio-route" || true
fi
