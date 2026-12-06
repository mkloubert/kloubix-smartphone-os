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

# Tests for phase 1 hardening and fp5-ssh-wlan.
OV="$ROOT/device/usr/share/fp5/overlay/phase1"

test_sshd_hardened() {
  local c
  c="$(cat "$OV/etc/ssh/sshd_config.d/10-fp5.conf")"
  assert_contains "$c" "PasswordAuthentication no"
  assert_contains "$c" "KbdInteractiveAuthentication no"
  assert_contains "$c" "PermitRootLogin no"
  assert_contains "$c" "AuthenticationMethods publickey"
  assert_contains "$c" "PubkeyAuthentication yes"
  assert_contains "$c" "X11Forwarding no"
  assert_contains "$c" "MaxAuthTries 3"
  assert_contains "$c" "LoginGraceTime 30"
}

test_nft_default_drop() {
  local c in_chain
  c="$(cat "$OV/etc/nftables.conf")"
  assert_eq "#!/usr/sbin/nft -f" "$(sed -n 1p "$OV/etc/nftables.conf")"
  assert_not_contains "$c" "flush ruleset"
  # Safe reset of our own table only: declare empty, delete, define again
  local d1 d2 d3
  d1="$(grep -n '^table inet filter$' "$OV/etc/nftables.conf" | cut -d: -f1)"
  d2="$(grep -n '^delete table inet filter$' "$OV/etc/nftables.conf" | cut -d: -f1)"
  d3="$(grep -n '^table inet filter {' "$OV/etc/nftables.conf" | cut -d: -f1)"
  [ -n "$d1" ] && [ -n "$d2" ] && [ -n "$d3" ] || _fail "reset pattern is missing"
  [ "$d1" -lt "$d2" ] && [ "$d2" -lt "$d3" ] || _fail "wrong order"
  in_chain="$(sed -n '/chain input/,/^  }/p' "$OV/etc/nftables.conf")"
  assert_contains "$in_chain" "policy drop"
  assert_contains "$c" 'iifname "lo" accept'
  assert_contains "$c" "ct state established,related accept"
  assert_contains "$c" 'iifname "usb0" tcp dport 22 accept'
  assert_contains "$c" 'iifname "usb0" udp dport { 53, 67 } accept'
  assert_contains "$c" 'iifname "usb0" tcp dport 53 accept'
  assert_contains "$c" 'include "/etc/nftables.d/*.nft"'
  assert_not_contains "$c" "wlan0"
  # The include must come after the table definition
  local inc tbl
  inc="$(grep -n '^include' "$OV/etc/nftables.conf" | cut -d: -f1)"
  tbl="$(grep -n '^table inet filter {' "$OV/etc/nftables.conf" | cut -d: -f1)"
  [ "$inc" -gt "$tbl" ] || _fail "include before table"
  [ -e "$OV/etc/nftables.d/.keep" ] || _fail ".keep is missing"
}

test_ssh_wlan_toggle() {
  make_stub nft 0
  local r="$T/root" s=device/usr/local/sbin/fp5-ssh-wlan
  mkdir -p "$r/etc/nftables.d"
  assert_status 0 "$s" status --root "$r"
  assert_eq off "$OUT"
  assert_status 0 "$s" on --root "$r"
  assert_contains "$(cat "$r/etc/nftables.d/ssh-wlan.nft")" \
    'add rule inet filter input iifname "wlan0" tcp dport 22 accept'
  assert_status 0 "$s" status --root "$r"
  assert_eq on "$OUT"
  assert_contains "$(cat "$STUB_LOG")" "nft -f $r/etc/nftables.conf"
  assert_status 0 "$s" off --root "$r"
  [ ! -e "$r/etc/nftables.d/ssh-wlan.nft" ] || _fail "file is still there"
  assert_status 0 "$s" status --root "$r"
  assert_eq off "$OUT"
  assert_eq 2 "$(grep -c '^nft -f' "$STUB_LOG")"
}

test_ssh_wlan_usage_and_root() {
  make_stub nft 0
  assert_status 2 device/usr/local/sbin/fp5-ssh-wlan bogus
  if [ "$(id -u)" != 0 ]; then
    assert_status 1 device/usr/local/sbin/fp5-ssh-wlan on
    assert_contains "$OUT" "Please run with sudo."
  fi
}

test_unattended_no_reboot() {
  local c
  c="$(cat "$OV/etc/apt/apt.conf.d/52fp5-unattended")"
  assert_contains "$c" 'Unattended-Upgrade::Automatic-Reboot "false";'
  assert_contains "$c" "label=Debian-Security"
  assert_contains "$c" "origin=Mobian"
  assert_contains "$c" 'APT::Periodic::Update-Package-Lists "1";'
  assert_contains "$c" 'APT::Periodic::Unattended-Upgrade "1";'
}

test_sources_signed_by() {
  local m d
  d="$(cat "$OV/etc/apt/sources.list.d/debian.sources")"
  assert_contains "$d" "Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg"
  assert_contains "$d" "Suites: trixie trixie-updates"
  assert_contains "$d" "URIs: https://deb.debian.org/debian-security"
  assert_contains "$d" "Suites: trixie-security"
}

test_phase1_hook() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/usr/lib/systemd/system"
  : > "$r/usr/lib/systemd/system/bluetooth.service"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  local l
  l="$(cat "$STUB_LOG")"
  assert_contains "$l" "systemctl --root=$r enable nftables ssh NetworkManager systemd-resolved systemd-timesyncd unattended-upgrades mobile-usb-gadget mobile-usb-network-setup"
  assert_contains "$l" "systemctl --root=$r set-default multi-user.target"
  assert_contains "$l" "systemctl --root=$r mask bluetooth.service"
  assert_not_contains "$l" "ModemManager"
  assert_not_contains "$l" "fp5-firstboot"
}

test_phase1_hook_enables_firstboot() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/usr/lib/systemd/system"
  : > "$r/usr/lib/systemd/system/fp5-firstboot.service"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --root=$r enable fp5-firstboot.service"
}

test_phase1_hook_masks_systemd_firstboot() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/usr/lib/systemd/system"
  : > "$r/usr/lib/systemd/system/systemd-firstboot.service"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --root=$r mask systemd-firstboot.service"
  : > "$STUB_LOG"
  rm "$r/usr/lib/systemd/system/systemd-firstboot.service"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_not_contains "$(cat "$STUB_LOG")" "systemd-firstboot"
}

# /etc/machine-id is "uninitialized" in the image, so systemd runs preset-all
# (enable-only) on the first boot. "disable *" in a file that sorts before
# Debian's 90-systemd.preset keeps all units as the build left them.
test_preset_disables_everything_else() {
  local f=device/usr/share/fp5/overlay/phase1/etc/systemd/system-preset/00-fp5.preset
  [ -f "$f" ] || _fail "$f is missing"
  assert_contains "$(cat "$f")" "GNU Affero General Public License"
  assert_eq "disable *" "$(grep -v '^[[:space:]]*#' "$f" | sed '/^[[:space:]]*$/d')" "preset lines"
  [ "$(printf '%s\n' 00-fp5.preset 90-systemd.preset | LC_ALL=C sort | head -n 1)" = 00-fp5.preset ] \
    || _fail "preset file must sort before 90-systemd.preset"
}

test_phase1_hook_reports_autostart_reset() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/etc/systemd/system"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_not_contains "$OUT" "autostart"
  ln -s /usr/lib/systemd/system/graphical.target "$r/etc/systemd/system/default.target"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_contains "$OUT" "desk autostart"
  assert_contains "$OUT" "desk enable-autostart"
  assert_eq 1 "$(printf '%s\n' "$OUT" | grep -c autostart)" "number of info lines"
}

# The unlock screen (unl0kr) runs in the initramfs. On the FP5 the display
# only works when msm and the panel driver are in the initramfs. initramfs-tools
# does not add the panel module by itself (MODULES=most has only generic panels).
test_initramfs_modules_for_fp5_display() {
  local f=device/usr/share/fp5/overlay/phase1/usr/share/initramfs-tools/modules.d/fp5-display
  [ -f "$f" ] || _fail "$f is missing"
  assert_contains "$(cat "$f")" "GNU Affero General Public License"
  local mods
  mods="$(grep -v '^[[:space:]]*#' "$f" | sed '/^[[:space:]]*$/d')"
  assert_contains "$mods" "panel-raydium-rm692e5"
  assert_contains "$mods" "msm"
}

# droid-juicer failed on the first boot with "No such file or directory" and
# worked when started by hand (2026-12-06). systemd tries it again.
# msm prints errors (KERN_ERR) on every frame of the command-mode panel. They
# flood the text console and make it unreadable (device, 2026-12-06). Keep them
# in the journal, but show only critical messages on the console.
test_console_loglevel_sysctl() {
  local f=device/usr/share/fp5/overlay/phase1/etc/sysctl.d/90-fp5-console.conf
  [ -f "$f" ] || _fail "$f is missing"
  local c
  c="$(cat "$f")"
  assert_contains "$c" "GNU Affero General Public License"
  assert_contains "$c" "kernel.printk = 3 4 1 3"
}

# The blinking console cursor makes msm draw a new frame again and again, and
# each frame logs "kickoff timeout". With the blink off: 49 -> 0 in 30 s
# (device, 2026-12-06).
test_fbcon_cursor_blink_off() {
  local f=device/usr/share/fp5/overlay/phase1/etc/tmpfiles.d/fp5-fbcon.conf
  [ -f "$f" ] || _fail "$f is missing"
  local c
  c="$(cat "$f")"
  assert_contains "$c" "GNU Affero General Public License"
  assert_contains "$c" "w /sys/class/graphics/fbcon/cursor_blink - - - - 0"
}

test_droid_juicer_retry_dropin() {
  local f=device/usr/share/fp5/overlay/phase1/etc/systemd/system/droid-juicer.service.d/fp5-retry.conf
  [ -f "$f" ] || _fail "$f is missing"
  local c
  c="$(cat "$f")"
  assert_contains "$c" "GNU Affero General Public License"
  assert_contains "$c" "[Service]"
  assert_contains "$c" "Restart=on-failure"
  assert_contains "$c" "RestartSec=5"
  assert_contains "$c" "StartLimitBurst=5"
}

# /etc/apt/sources.list.d/mobian.sources is a conffile of mobian-archive-keyring.
# The overlay must not replace it: dpkg would ask on each package update, and
# unattended-upgrades would skip the package (seen with dpkg --verify on the
# device, 2026-12-06). Mobian's non-free-firmware has only firmware for other
# phones, so the package file (main) is enough.
test_overlay_keeps_mobian_conffile() {
  [ ! -e "$OV/etc/apt/sources.list.d/mobian.sources" ] || _fail "overlay replaces the conffile mobian.sources"
}

test_builder_mobian_source_for_mmdebstrap() {
  . builder/lib/rootfs.sh
  local m
  m="$(mobian_sources_content)"
  assert_contains "$m" "Types: deb"
  assert_contains "$m" "URIs: https://repo.mobian.org/"
  assert_contains "$m" "Suites: trixie"
  assert_contains "$m" "Components: main"
  assert_not_contains "$m" "non-free-firmware"
  assert_contains "$m" "Signed-By: /usr/share/keyrings/mobian-archive-keyring.gpg"
}

test_drop_mmdebstrap_mobian_source() {
  . builder/lib/rootfs.sh
  local d="$T/root/etc/apt/sources.list.d"
  mkdir -p "$d"
  : > "$d/0001mobian.sources"; : > "$d/0000debian.sources"
  drop_mmdebstrap_mobian_source "$T/root"
  [ -e "$d/0001mobian.sources" ] || _fail "removed 0001mobian.sources without the package file"
  : > "$d/mobian.sources"
  drop_mmdebstrap_mobian_source "$T/root"
  [ ! -e "$d/0001mobian.sources" ] || _fail "0001mobian.sources is still there"
  [ -e "$d/0000debian.sources" ] || _fail "removed the Debian source"
}
