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

# Phase 1 hook: fp5-phase calls it as "bash phase1.sh <DIR>"
# (FP5_ROOT=<DIR>, FP5_WITH_SDK=1 with --with-sdk). It enables the phase 1
# services and masks Bluetooth, ModemManager and systemd-firstboot (it must
# never ask questions on the phone console).
set -euo pipefail

dir="${1:?Usage: phase1.sh <DIR>}"

systemctl --root="$dir" enable nftables ssh NetworkManager systemd-resolved \
  systemd-timesyncd unattended-upgrades mobile-usb-gadget mobile-usb-network-setup
# The console is the default. A new run resets "desk enable-autostart"; say so.
case "$(readlink "$dir/etc/systemd/system/default.target" 2> /dev/null || true)" in
  *graphical.target)
    echo "INFO: desk autostart was on. The console is the default again. To turn it on again, run: desk enable-autostart" ;;
esac
systemctl --root="$dir" set-default multi-user.target

unit_exists() {
  [ -e "$dir/usr/lib/systemd/system/$1" ] || [ -e "$dir/lib/systemd/system/$1" ] \
    || [ -e "$dir/etc/systemd/system/$1" ]
}

# fp5-firstboot.service ships in the phase 1 overlay. Enable it if it exists.
if unit_exists fp5-firstboot.service; then
  systemctl --root="$dir" enable fp5-firstboot.service
fi

# fp5-dsp-start.service (phase 1 overlay) starts the audio DSP after boot.
if unit_exists fp5-dsp-start.service; then
  systemctl --root="$dir" enable fp5-dsp-start.service
fi

for unit in bluetooth.service ModemManager.service systemd-firstboot.service; do
  if unit_exists "$unit"; then
    systemctl --root="$dir" mask "$unit"
  fi
done

# Kernel 6.18 needs dr_mode "peripheral" in the FP5 device tree for USB
# (see fp5-dtb-usb). Fix the installed kernels now; later kernel updates run
# it through /etc/kernel/postinst.d/fp5-dtb-usb. It never fails.
FP5_DTB_ROOT="${dir%/}" sh "$dir/usr/local/sbin/fp5-dtb-usb" || true

# Speaker firmware: our droid-juicer list for the FP5 = Mobian's list + the
# amplifier firmware (spec 2026-12-07-audio-speaker). dpkg-divert keeps
# Mobian's file as .mobian, so a droid-juicer update does not overwrite ours.
# A second run changes nothing (dpkg-divert --add is a no-op then).
install_juicer_list() {
  local conf=/usr/share/droid-juicer/configs/fairphone,fp5.toml
  local ours="$dir/usr/share/fp5/droid-juicer/fairphone,fp5.toml"
  if [ ! -d "$dir/usr/share/droid-juicer/configs" ]; then
    echo "INFO: droid-juicer is not installed, no speaker firmware list."
    return 0
  fi
  if ! dpkg-divert --root="$dir" --local --rename --divert "$conf.mobian" --add "$conf"; then
    echo "ERROR: dpkg-divert for $conf failed. The speaker firmware list was not installed." >&2
    exit 1
  fi
  cp "$ours" "$dir$conf"
}
install_juicer_list
