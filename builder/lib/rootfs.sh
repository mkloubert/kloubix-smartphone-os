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

# Root filesystem functions for the builder (runs as root in the privileged
# fp5-builder container). Order used by builder/build-image.sh:
#   build_rootfs -> setup_user -> setup_wifi -> apply_phase -> finalize_rootfs
# Secrets (user password, Wi-Fi PSK) are read from fd 3, never from argv/ENV.
# Never run this file with set -x: xtrace would print secrets. The functions
# that handle secrets switch xtrace off at their start.
# The pure helpers are unit tested in tests/test_rootfs_helpers.sh, so this
# file stays parseable by bash 3.2 (macOS) and avoids GNU-only sed -i.

FP5_REPO="${FP5_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)}"
. "$FP5_REPO/builder/lib/keyring.sh"

MOBIAN_KEYRING_URL="https://repo.mobian.org/mobian.gpg"
MOBIAN_KEYRING_PATH="/usr/share/keyrings/mobian-archive-keyring.gpg"
FP5_USER_GROUPS="sudo,netdev,video,input,render"
RESOLVED_STUB="../run/systemd/resolve/stub-resolv.conf"

fp5_die() {
  echo "ERROR: $*" >&2
  exit 1
}

# pkg_list_csv <list>: package names without comments, joined with commas.
pkg_list_csv() {
  sed 's/#.*//' "$1" | tr -s ' \t' '\n\n' | sed '/^$/d' | paste -sd, -
}

# kernel_package <6.12|6.18|7.3>
kernel_package() {
  case "$1" in
    6.12 | 6.18 | 7.3) echo "linux-image-$1-sc7280" ;;
    *) fp5_die "kernel '$1' is not supported. Allowed: 6.12, 6.18, 7.3" ;;
  esac
}

# mobian_sources_content: Mobian source for mmdebstrap only. In the image,
# /etc/apt/sources.list.d/mobian.sources comes from the package
# mobian-archive-keyring (a conffile; the overlay must not replace it).
mobian_sources_content() {
  cat <<'SRC'
Types: deb
URIs: https://repo.mobian.org/
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/mobian-archive-keyring.gpg
SRC
}

# drop_mmdebstrap_mobian_source <root>: once mobian-archive-keyring has
# installed its mobian.sources, mmdebstrap's copy 0001mobian.sources is a
# duplicate (apt warns "configured multiple times"). Remove it.
drop_mmdebstrap_mobian_source() {
  local d="$1/etc/apt/sources.list.d"
  [ -e "$d/mobian.sources" ] || return 0
  rm -f "$d/0001mobian.sources"
}

staging_sources_content() {
  cat <<'SRC'
# Mobian staging, only used for the kernel (pinned to priority 100).
Types: deb
URIs: https://repo.mobian.org/
Suites: staging
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/mobian-archive-keyring.gpg
SRC
}

staging_preferences_content() {
  cat <<'PREF'
# Never upgrade to Mobian staging automatically; install explicitly only.
Package: *
Pin: release n=staging
Pin-Priority: 100
PREF
}

# keyfile_escape <value>: escapes a value for a GKeyFile (NetworkManager keyfile).
keyfile_escape() {
  { set +x; } 2> /dev/null
  local s
  s="$(printf '%s' "$1" | sed 's/\\/\\\\/g')"
  case "$s" in " "*) s="\\s${s# }" ;; esac
  case "$s" in *" ") s="${s% }\\s" ;; esac
  printf '%s' "$s"
}

# nmconnection_content <ssid> <psk> <uuid>
nmconnection_content() {
  { set +x; } 2> /dev/null
  local ssid psk
  ssid="$(keyfile_escape "$1")"
  psk="$(keyfile_escape "$2")"
  cat <<NM
[connection]
id=$ssid
uuid=$3
type=wifi
autoconnect=true

[wifi]
mode=infrastructure
ssid=$ssid

[wifi-security]
key-mgmt=wpa-psk
psk=$psk

[ipv4]
method=auto

[ipv6]
method=auto
NM
}

_new_uuid() {
  if [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid
  elif command -v uuidgen > /dev/null 2>&1; then
    uuidgen | tr 'A-F' 'a-f'
  else
    fp5_die "cannot create a UUID (no /proc and no uuidgen)."
  fi
}

# _write_file <path> <mode>: writes stdin to <path> atomically with <mode>.
_write_file() {
  local tmp="$1.fp5-tmp"
  mkdir -p "$(dirname "$1")"
  (umask 077 && cat > "$tmp") || fp5_die "cannot write $1"
  chmod "$2" "$tmp"
  mv -f "$tmp" "$1"
}

# write_system_config <rootdir>: locale, time zone, keymap and hostname from
# FP5_LOCALE, FP5_TIMEZONE, FP5_KEYMAP, FP5_HOSTNAME. Files only (no chroot).
write_system_config() {
  local root="$1"
  local locale="${FP5_LOCALE:-de_DE.UTF-8}" tz="${FP5_TIMEZONE:-Europe/Berlin}"
  local keymap="${FP5_KEYMAP:-de}" host="${FP5_HOSTNAME:-fp5}" charset entry

  case "$locale" in
    *.*) charset="${locale#*.}" ;;
    *) fp5_die "FP5_LOCALE '$locale' needs a charset, for example de_DE.UTF-8." ;;
  esac
  case "$tz" in
    "" | /* | *..*) fp5_die "FP5_TIMEZONE '$tz' is invalid." ;;
  esac
  [ -f "$root/usr/share/zoneinfo/$tz" ] || fp5_die "FP5_TIMEZONE '$tz' does not exist (no /usr/share/zoneinfo/$tz)."
  case "$keymap" in
    "" | *[!a-z0-9_,-]*) fp5_die "FP5_KEYMAP '$keymap' is invalid." ;;
  esac
  case "$host" in
    "" | -* | *[!a-zA-Z0-9-]*) fp5_die "FP5_HOSTNAME '$host' is invalid (letters, digits and - only)." ;;
  esac

  entry="$locale $charset"
  if [ -f "$root/etc/locale.gen" ] && grep -qE "^#? *$entry\$" "$root/etc/locale.gen"; then
    awk -v e="$entry" '{ l = $0; sub(/^# */, "", l); if (l == e) print e; else print }' \
      "$root/etc/locale.gen" | _write_file "$root/etc/locale.gen" 644
  else
    echo "$entry" >> "$root/etc/locale.gen"
  fi
  echo "LANG=$locale" | _write_file "$root/etc/default/locale" 644

  echo "$tz" | _write_file "$root/etc/timezone" 644
  ln -sfn "/usr/share/zoneinfo/$tz" "$root/etc/localtime"

  # systemd-firstboot must never ask for a keymap on the phone console.
  echo "KEYMAP=$keymap" | _write_file "$root/etc/vconsole.conf" 644

  _write_file "$root/etc/default/keyboard" 644 <<KBD
XKBMODEL="pc105"
XKBLAYOUT="$keymap"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
KBD

  echo "$host" | _write_file "$root/etc/hostname" 644
  printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n::1\tlocalhost ip6-localhost ip6-loopback\nff02::1\tip6-allnodes\nff02::2\tip6-allrouters\n' \
    "$host" | _write_file "$root/etc/hosts" 644
}

# chroot_run <rootdir> <cmd...>: runs cmd in the chroot with /proc, /sys,
# /dev, /dev/pts and /dev/shm (tmpfs) mounted, the builder's resolv.conf and
# a policy-rc.d that keeps services from starting. Everything is undone on
# exit, also on failure.
# The command gets a clean environment (env -i). Only these variables are
# set: PATH=/usr/sbin:/usr/bin:/sbin:/bin, HOME=/root, LANG=C.UTF-8 and
# DEBIAN_FRONTEND=noninteractive. Nothing else from the builder passes
# through (for example TMPDIR, which may not exist in the chroot). No caller
# needs more: fp5-phase and its hooks get their settings from arguments.
chroot_run() (
  root="$1"
  shift
  host_resolv="${FP5_HOST_RESOLV:-/etc/resolv.conf}"
  mounted=""
  policy_added=0
  resolv_state=none

  cleanup() {
    local m
    for m in $mounted; do
      umount "$root/$m" || umount -l "$root/$m" || echo "WARNING: cannot unmount $root/$m" >&2
    done
    [ "$policy_added" = 1 ] && rm -f "$root/usr/sbin/policy-rc.d"
    case "$resolv_state" in
      saved) rm -f "$root/etc/resolv.conf" && mv "$root/etc/resolv.conf.fp5-saved" "$root/etc/resolv.conf" ;;
      added) rm -f "$root/etc/resolv.conf" ;;
    esac
    return 0
  }
  trap cleanup EXIT

  # $mounted is kept in reverse mount order for umount.
  mkdir -p "$root/proc" "$root/sys" "$root/dev"
  mount -t proc proc "$root/proc" || exit 1
  mounted="proc $mounted"
  mount -t sysfs sysfs "$root/sys" || exit 1
  mounted="sys $mounted"
  mount --bind /dev "$root/dev" || exit 1
  mounted="dev $mounted"
  mkdir -p "$root/dev/pts"
  mount --bind /dev/pts "$root/dev/pts" || exit 1
  mounted="dev/pts $mounted"
  mkdir -p "$root/dev/shm"
  mount -t tmpfs tmpfs "$root/dev/shm" || exit 1
  mounted="dev/shm $mounted"

  if [ ! -e "$root/usr/sbin/policy-rc.d" ]; then
    mkdir -p "$root/usr/sbin"
    printf '#!/bin/sh\nexit 101\n' > "$root/usr/sbin/policy-rc.d"
    chmod 755 "$root/usr/sbin/policy-rc.d"
    policy_added=1
  fi

  if [ -f "$host_resolv" ]; then
    mkdir -p "$root/etc"
    if [ -e "$root/etc/resolv.conf" ] || [ -L "$root/etc/resolv.conf" ]; then
      mv "$root/etc/resolv.conf" "$root/etc/resolv.conf.fp5-saved"
      resolv_state=saved
    else
      resolv_state=added
    fi
    cat "$host_resolv" > "$root/etc/resolv.conf"
  fi

  # Resolve chroot with the builder PATH, then start it with env -i.
  chroot_bin="$(command -v chroot)" || fp5_die "chroot not found."
  env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LANG=C.UTF-8 \
    DEBIAN_FRONTEND=noninteractive "$chroot_bin" "$root" "$@"
)

# _fetch_mobian_keyring <dest>: downloads and verifies the Mobian keyring.
_fetch_mobian_keyring() {
  curl -fsSL --proto '=https' --retry 3 "$MOBIAN_KEYRING_URL" -o "$1" \
    || fp5_die "cannot download $MOBIAN_KEYRING_URL"
  verify_keyring "$1" "$FP5_REPO/builder/keys/fingerprints.txt" \
    || fp5_die "the Mobian keyring does not match the pinned fingerprints."
}

# install_late_list <rootdir> <list>: installs the packages of <list> (if it
# exists and is not empty) in a separate apt run in the chroot. Used for
# phase1-late.list, which must be configured after phase1.list.
install_late_list() {
  local root="$1" list="$2" pkgs
  [ -f "$list" ] || return 0
  pkgs="$(pkg_list_csv "$list" | tr ',' ' ')"
  [ -n "$pkgs" ] || return 0
  chroot_run "$root" apt-get update || fp5_die "apt-get update failed."
  # shellcheck disable=SC2086
  chroot_run "$root" apt-get install -y --no-install-recommends $pkgs \
    || fp5_die "cannot install $pkgs."
}

# install_kernel <rootdir> <kernel>: installs the one FP5 kernel package for
# <kernel> (6.12 from trixie; 6.18 and 7.3 from Mobian staging, pinned to 100,
# so staging gives only the kernel). It fails when not exactly one
# linux-image-*-sc7280 is installed: a second kernel would write itself into
# the boot partition on its next update (zz-qcom-bootimg).
install_kernel() {
  local root="$1" kernel="$2" kpkg n
  kpkg="$(kernel_package "$kernel")" || return 1
  if [ "$kernel" != 6.12 ]; then
    staging_sources_content | _write_file "$root/etc/apt/sources.list.d/mobian-staging.sources" 644
    staging_preferences_content | _write_file "$root/etc/apt/preferences.d/mobian-staging" 644
  fi
  chroot_run "$root" apt-get update || fp5_die "apt-get update failed."
  chroot_run "$root" apt-get install -y --no-install-recommends "$kpkg" \
    || fp5_die "cannot install $kpkg."
  chroot "$root" dpkg-query -W -f='${Status} ${Package}\n' 'linux-image-*-sc7280' 2> /dev/null \
    | grep -q "^install ok installed $kpkg\$" || fp5_die "$kpkg is not installed."
  n="$(chroot "$root" dpkg-query -W -f='${Status} ${Package}\n' 'linux-image-*-sc7280' 2> /dev/null \
    | grep -c '^install ok installed ')"
  [ "$n" = 1 ] || fp5_die "expected exactly one linux-image-*-sc7280 ($kpkg), found $n."
}

# build_rootfs <rootdir> <phase> <kernel>
# Debian trixie arm64 with phase1.list via mmdebstrap, device/ tree, phase 1
# overlay + hook (no apt), the kernel (install_kernel), locale/time zone/keymap/
# hostname. Phases >= 2 are applied later by apply_phase (needs the user).
# The <phase> argument is only validated here. Phase 1 is always built, and
# phases >= 2 run later through apply_phase.
# This is a subshell function, so its temp dir is removed on every exit path.
build_rootfs() (
  root="$1" phase="$2" kernel="$3"
  [ "$#" -eq 3 ] || fp5_die "usage: build_rootfs <rootdir> <phase> <kernel>"
  case "$phase" in 1 | 2 | 3) ;; *) fp5_die "phase '$phase' is invalid (1, 2 or 3)." ;; esac
  kpkg="$(kernel_package "$kernel")" || exit 1
  [ "$(id -u)" = 0 ] || fp5_die "build_rootfs must run as root (privileged builder)."
  share="$FP5_REPO/device/usr/share/fp5"

  tmp="$(mktemp -d)" || fp5_die "cannot create a temp directory."
  trap 'rm -rf "$tmp"' EXIT
  _fetch_mobian_keyring "$tmp/mobian.gpg"
  # apt runs outside the chroot during mmdebstrap, so Signed-By paths of the
  # overlay .sources files must exist on the builder too.
  install -D -m 644 "$tmp/mobian.gpg" "$MOBIAN_KEYRING_PATH"

  # The .sources files are passed unchanged as mirror arguments; mmdebstrap
  # (1.5.7, trixie) names the copies 0000debian.sources and 0001mobian.sources
  # (index + file name). The Debian one is used for the late list and removed
  # before the overlay copies the same file. The Mobian one is removed as soon
  # as mobian-archive-keyring has installed its own mobian.sources.
  mobian_sources_content > "$tmp/mobian.sources"
  mmdebstrap --mode=root --variant=minbase --architectures=arm64 \
    --aptopt='APT::Install-Recommends "false"' \
    --include="$(pkg_list_csv "$share/packages/phase1.list")" \
    trixie "$root" \
    "$share/overlay/phase1/etc/apt/sources.list.d/debian.sources" \
    "$tmp/mobian.sources" \
    || fp5_die "mmdebstrap failed."
  [ -e "$root$MOBIAN_KEYRING_PATH" ] || install -D -m 644 "$tmp/mobian.gpg" "$root$MOBIAN_KEYRING_PATH"

  # Builder files may belong to the Mac user: copy without ownership.
  cp -R --preserve=mode,timestamps "$FP5_REPO/device/." "$root/" \
    || fp5_die "cannot copy device/ into $root"

  drop_mmdebstrap_mobian_source "$root"
  # Separate apt run, still with mmdebstrap's sources (see phase1-late.list).
  install_late_list "$root" "$share/packages/phase1-late.list"

  # The phase 1 overlay installs debian.sources under its own name.
  rm -f "$root/etc/apt/sources.list.d/0000debian.sources" \
    "$root/etc/apt/sources.list.d/0001mobian.sources"

  chroot_run "$root" /usr/local/sbin/fp5-phase 1 --no-apt || fp5_die "fp5-phase 1 failed."

  # After the phase 1 overlay: its kernel hook fp5-dtb-usb and the
  # initramfs files are in place when the kernel postinst runs.
  install_kernel "$root" "$kernel"

  write_system_config "$root"
  chroot_run "$root" locale-gen || fp5_die "locale-gen failed."
)

# setup_user <rootdir> <user> <pubkey-file>; password in plain text on fd 3.
setup_user() {
  { set +x; } 2> /dev/null
  local root="$1" user="$2" pubkey="$3" pw="" hash uid owner g gid home
  case "$user" in
    root | "" | [!a-z_]* | *[!a-z0-9_-]*) fp5_die "user name '$user' is invalid." ;;
  esac
  [ -f "$pubkey" ] || fp5_die "SSH public key '$pubkey' does not exist."
  IFS= read -r -u 3 pw || true
  [ -n "$pw" ] || fp5_die "no password received on fd 3."

  for g in ${FP5_USER_GROUPS//,/ }; do
    grep -q "^$g:" "$root/etc/group" 2> /dev/null || fp5_die "group '$g' is missing in the rootfs."
  done
  uid="$(awk -F: -v u="$user" '$1 == u { print $3 }' "$root/etc/passwd")"
  [ -z "$uid" ] || [ "$uid" = 1000 ] || fp5_die "user '$user' already exists with UID $uid (must be 1000)."
  owner="$(awk -F: '$3 == 1000 { print $1 }' "$root/etc/passwd")"
  [ -z "$owner" ] || [ "$owner" = "$user" ] || fp5_die "UID 1000 already belongs to '$owner'."

  hash="$(printf '%s' "$pw" | openssl passwd -6 -stdin)" || fp5_die "openssl passwd failed."
  pw=""
  case "$hash" in '$6$'*) ;; *) fp5_die "unexpected password hash format." ;; esac

  if [ -z "$uid" ]; then
    chroot "$root" useradd -u 1000 -U -m -s /bin/bash -G "$FP5_USER_GROUPS" "$user" \
      || fp5_die "useradd failed."
  fi
  gid="$(awk -F: -v u="$user" '$1 == u { print $4 }' "$root/etc/passwd")"
  home="$(awk -F: -v u="$user" '$1 == u { print $6 }' "$root/etc/passwd")"
  [ -n "$gid" ] && [ -n "$home" ] || fp5_die "user '$user' not found after useradd."
  printf '%s:%s\n' "$user" "$hash" | chroot "$root" chpasswd -e || fp5_die "chpasswd failed."

  mkdir -p "$root$home/.ssh"
  chmod 700 "$root$home/.ssh"
  cp "$pubkey" "$root$home/.ssh/authorized_keys"
  chmod 600 "$root$home/.ssh/authorized_keys"
  chown -R "1000:$gid" "$root$home/.ssh" || fp5_die "chown failed."

  write_initramfs_keys "$root" "$pubkey"

  chroot "$root" passwd -l root || fp5_die "passwd -l root failed."
}

# write_initramfs_keys <rootdir> <pubkey-file>: SSH keys for dropbear in the
# initramfs (./fp5 unlock). Each key gets options that forbid forwarding.
write_initramfs_keys() {
  local root="$1" pubkey="$2" dir="$1/etc/dropbear/initramfs"
  if grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$pubkey" \
    | grep -v -E '^(ssh-|ecdsa-|sk-)' | grep -q .; then
    fp5_die "the SSH public key file '$pubkey' has key options or lines that are not keys. Use a plain public key file."
  fi
  mkdir -p "$dir" || fp5_die "cannot create $dir."
  ( umask 077
    grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$pubkey" \
      | sed 's/^/no-port-forwarding,no-agent-forwarding,no-X11-forwarding /' > "$dir/authorized_keys"
  ) || fp5_die "cannot write $dir/authorized_keys."
  chmod 600 "$dir/authorized_keys" || fp5_die "chmod of $dir/authorized_keys failed."
}

# setup_wifi <rootdir> <ssid>; PSK on fd 3. Empty SSID: nothing to do.
# SSID: 1 to 32 bytes, no leading '.', no '/' and no line breaks.
# PSK: 8 to 63 characters, or exactly 64 hex characters.
setup_wifi() {
  { set +x; } 2> /dev/null
  local root="$1" ssid="$2" psk="" ssid_bytes
  [ -n "$ssid" ] || return 0
  IFS= read -r -u 3 psk || true
  case "$ssid" in
    */* | *$'\n'* | *$'\r'*) fp5_die "SSID must not contain '/' or line breaks." ;;
    .*) fp5_die "SSID must not start with '.'." ;;
  esac
  ssid_bytes="$(printf '%s' "$ssid" | wc -c | tr -d ' ')"
  [ "$ssid_bytes" -le 32 ] || fp5_die "SSID must have 1 to 32 bytes."
  if [ "${#psk}" -eq 64 ]; then
    case "$psk" in
      *[!0-9a-fA-F]*) fp5_die "a Wi-Fi PSK with 64 characters must be hex only." ;;
    esac
  elif [ "${#psk}" -lt 8 ] || [ "${#psk}" -gt 63 ]; then
    fp5_die "Wi-Fi PSK must have 8 to 63 characters (or 64 hex characters)."
  fi
  nmconnection_content "$ssid" "$psk" "$(_new_uuid)" \
    | _write_file "$root/etc/NetworkManager/system-connections/$ssid.nmconnection" 600
}

# apply_phase <rootdir> <phase>: phase 1 is done by build_rootfs; 2 and 3 run
# fp5-phase with apt in the chroot.
apply_phase() {
  local root="$1" phase="$2"
  case "$phase" in
    1) return 0 ;;
    2 | 3) ;;
    *) fp5_die "phase '$phase' is invalid (1, 2 or 3)." ;;
  esac
  chroot_run "$root" apt-get update || fp5_die "apt-get update failed."
  chroot_run "$root" /usr/local/sbin/fp5-phase "$phase" || fp5_die "fp5-phase $phase failed."
}

# finalize_rootfs <rootdir>: remove host keys, apt cache and lists, reset machine-id.
finalize_rootfs() {
  local root="$1"
  chroot_run "$root" apt-get clean || fp5_die "apt-get clean failed."
  rm -f "$root"/etc/ssh/ssh_host_*
  # Remove the package lists but keep the directory.
  mkdir -p "$root/var/lib/apt/lists"
  rm -rf "$root"/var/lib/apt/lists/*
  rm -f "$root/var/lib/dbus/machine-id" "$root/usr/sbin/policy-rc.d" "$root/etc/resolv.conf.fp5-saved"
  echo "uninitialized" > "$root/etc/machine-id"
  # mmdebstrap copied the builder's resolv.conf; use systemd-resolved instead.
  rm -f "$root/etc/resolv.conf"
  ln -s "$RESOLVED_STUB" "$root/etc/resolv.conf"
}
