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

# flash, doctor, ssh and restore-android (Bash 3.2 compatible).

FP5_LOCK_WARNING="NEVER lock the bootloader again (fastboot flashing lock) while Linux is installed. The phone may not start anymore."

# _select_device: picks the one fastboot device and sets FB_SERIAL.
# Returns 1 with the reason in FB_ERR if there is not exactly one usable device.
_select_device() {
  local list n
  FB_SERIAL=""
  FB_ERR=""
  list="$(fastboot devices 2> /dev/null | awk 'NF { print $1 }')"
  n="$(printf '%s' "$list" | grep -c . || true)"
  if [ "$n" -eq 0 ]; then
    FB_ERR="No phone in fastboot mode found. Turn the phone off, then hold power + volume down, and connect it by USB."
    return 1
  elif [ "$n" -eq 1 ]; then
    FB_SERIAL="$list"
  elif [ -n "${ANDROID_SERIAL:-}" ] && printf '%s\n' "$list" | grep -qx -- "$ANDROID_SERIAL"; then
    FB_SERIAL="$ANDROID_SERIAL"
  else
    FB_ERR="More than one device in fastboot mode. Connect only the Fairphone 5, or set ANDROID_SERIAL."
    return 1
  fi
}

# fb <args>: fastboot for the selected device.
fb() {
  fastboot -s "$FB_SERIAL" "$@"
}

# fb_getvar <name>: value of a fastboot variable. fastboot prints
# "name: value" on stderr, sometimes followed by a "Finished." line.
fb_getvar() {
  fb getvar "$1" 2>&1 | grep -m1 "^$1:" | sed 's/^[^:]*:[[:space:]]*//; s/[[:space:]]*$//'
}

# check_device: only a Fairphone 5 with an unlocked bootloader may pass.
check_device() {
  local product unlocked slot
  _select_device || die "$FB_ERR"
  product="$(fb_getvar product)"
  [ -n "$product" ] || die "The phone did not answer fastboot getvar. Reconnect it and try again."
  [ "$product" = FP5 ] || die "This device is '$product', not FP5. Nothing was written."
  unlocked="$(fb_getvar unlocked)"
  [ "$unlocked" = yes ] || die "The bootloader is locked. Unlock it first with: fastboot flashing unlock"
  slot="$(fb_getvar current-slot)"
  [ -z "$slot" ] || info "Active slot: $slot (for information only)"
  return 0
}

flash_usage() {
  echo "Usage: ./fp5 flash <prefix>  |  ./fp5 flash --boot-only <boot.img>" >&2
  exit 2
}

_flash_done_hint() {
  echo
  echo "$FP5_LOCK_WARNING"
  echo "If the phone does not start: the bootloader is still there (hold power + volume down)."
  echo "Then flash again or run: ./fp5 restore-android"
  echo "If it does not start: flash again with ./fp5 flash --boot-only <prefix>.boot.img or the full ./fp5 flash <prefix>. Do not switch slots."
}

# _flash_fail <failed step> <retry command> [done steps...]
_flash_fail() {
  local step="$1" retry="$2" d
  shift 2
  echo "ERROR: '$step' failed." >&2
  if [ $# -gt 0 ]; then
    echo "Steps that already worked:" >&2
    for d in "$@"; do echo "  - $d" >&2; done
  else
    echo "No step worked before this one." >&2
  fi
  echo "The phone is still in fastboot mode and was NOT restarted." >&2
  echo "It is safe to run the same command again: $retry" >&2
  echo "If that does not help, run: ./fp5 restore-android" >&2
  echo "$FP5_LOCK_WARNING" >&2
  exit 1
}

# _forget_host_key: a full flash makes new SSH host keys on the phone. Removes
# the old FP5_HOST entries (port 22 and the initramfs port 2222) from the
# tool's known_hosts file. Errors are ignored.
_forget_host_key() {
  local kh
  kh="$(known_hosts_file)"
  [ -f "$kh" ] || return 0
  ssh-keygen -R "$FP5_HOST" -f "$kh" > /dev/null 2>&1 || true
  ssh-keygen -R "[$FP5_HOST]:2222" -f "$kh" > /dev/null 2>&1 || true
}

cmd_flash() {
  local boot_only="" arg prefix boot rootfs
  case "${1:-}" in
    --boot-only) boot_only=1; shift ;;
  esac
  [ $# -eq 1 ] || flash_usage
  arg="$1"
  load_config
  require_cmd fastboot "Install it with: brew install android-platform-tools"

  if [ -n "$boot_only" ]; then
    boot="$arg"
    case "$boot" in
      *.boot.img) ;;
      *) die "'$arg' is not a boot image. The file name must end in .boot.img" ;;
    esac
    [ -f "$boot" ] || ! [ -f "$FP5_OUT/$boot" ] || boot="$FP5_OUT/$boot"
    [ -f "$boot" ] || die "Boot image '$arg' was not found."
    check_device
    confirm_word "This writes only the boot partition. Type BOOT to continue:" BOOT \
      || die "Cancelled. Nothing was written."
    fb flash boot "$boot" || _flash_fail "flash boot" "./fp5 flash --boot-only $arg"
    fb reboot || _flash_fail "reboot" "./fp5 flash --boot-only $arg" "flash boot"
    _flash_done_hint
    return 0
  fi

  prefix="$arg"
  case "$prefix" in
    *.boot.img) prefix="${prefix%.boot.img}" ;;
    *.rootfs.img) prefix="${prefix%.rootfs.img}" ;;
    *.manifest) prefix="${prefix%.manifest}" ;;
  esac
  if [ ! -f "$prefix.boot.img" ] && [ ! -f "$prefix.rootfs.img" ] && { [ -f "$FP5_OUT/$prefix.boot.img" ] || [ -f "$FP5_OUT/$prefix.rootfs.img" ]; }; then
    prefix="$FP5_OUT/$prefix"
  fi
  boot="$prefix.boot.img"
  rootfs="$prefix.rootfs.img"
  [ -f "$boot" ] || die "'$boot' is missing. Both images of the same build are needed."
  [ -f "$rootfs" ] || die "'$rootfs' is missing. Both images of the same build are needed."
  check_device
  confirm_word "ALL DATA ON THE PHONE WILL BE ERASED. Type FP5 to continue:" FP5 \
    || die "Cancelled. Nothing was written."
  fb flash boot "$boot" || _flash_fail "flash boot" "./fp5 flash $arg"
  fb flash userdata "$rootfs" || _flash_fail "flash userdata" "./fp5 flash $arg" "flash boot"
  fb erase dtbo || _flash_fail "erase dtbo" "./fp5 flash $arg" "flash boot" "flash userdata"
  fb reboot || _flash_fail "reboot" "./fp5 flash $arg" "flash boot" "flash userdata" "erase dtbo"
  _forget_host_key
  info "Flashing finished. The phone restarts."
  _flash_done_hint
}

# _doctor_line <ok|missing> <text>: prints one result line, counts problems.
_doctor_line() {
  if [ "$1" = ok ]; then
    echo "OK       $2"
  else
    echo "MISSING  $2"
    DOCTOR_BAD=$((DOCTOR_BAD + 1))
  fi
}

cmd_doctor() {
  local conf="${FP5_CONFIG:-./fp5.conf}" key out msg dir product unlocked
  DOCTOR_BAD=0

  if command -v fastboot > /dev/null 2>&1; then
    _doctor_line ok "fastboot"
  else
    _doctor_line missing "fastboot. Install it with: brew install android-platform-tools"
  fi

  if ! command -v docker > /dev/null 2>&1; then
    _doctor_line missing "docker. Install Docker Desktop."
  elif docker info > /dev/null 2>&1; then
    _doctor_line ok "docker (running)"
  else
    _doctor_line missing "docker is installed, but Docker Desktop is not running. Please start it."
  fi

  key="~/.ssh/id_ed25519.pub"
  out="./out"
  if [ -f "$conf" ]; then
    _doctor_line ok "config file $conf"
    # shellcheck disable=SC1090
    . "$conf"
    key="${FP5_SSH_PUBKEY_FILE:-$key}"
    out="${FP5_OUT:-$out}"
  else
    _doctor_line missing "config file $conf. Create it with: cp config/fp5.conf.example fp5.conf"
  fi

  case "$key" in
    "~/"*) key="$HOME/${key#"~/"}" ;;
  esac
  if [ -f "$key" ]; then
    _doctor_line ok "SSH public key $key"
  else
    _doctor_line missing "SSH public key $key (set FP5_SSH_PUBKEY_FILE)"
  fi

  # Free space of the nearest existing parent of the output folder.
  dir="$out"
  while [ ! -d "$dir" ] && [ "$dir" != "/" ] && [ "$dir" != "." ]; do
    case "$dir" in
      */*) dir="${dir%/*}"; [ -n "$dir" ] || dir="/" ;;
      *) dir="." ;;
    esac
  done
  if msg="$(check_free_space "$dir" 2>&1)"; then
    _doctor_line ok "free space near $out (at least 20 GB)"
  else
    _doctor_line missing "free space: ${msg#ERROR: }"
  fi

  if command -v fastboot > /dev/null 2>&1; then
    if _select_device; then
      product="$(fb_getvar product)"
      unlocked="$(fb_getvar unlocked)"
      if [ "$product" = FP5 ]; then
        _doctor_line ok "phone in fastboot mode, product: $product"
      else
        _doctor_line missing "phone in fastboot mode has product '$product', expected FP5"
      fi
      if [ "$unlocked" = yes ]; then
        _doctor_line ok "bootloader unlocked: $unlocked"
      else
        _doctor_line missing "bootloader is not unlocked (unlocked: '$unlocked'). Run: fastboot flashing unlock"
      fi
    elif [ -n "$FB_ERR" ] && case "$FB_ERR" in More*) true ;; *) false ;; esac; then
      _doctor_line missing "$FB_ERR"
    else
      echo "INFO     no phone in fastboot mode (only needed for flashing)"
    fi
  fi

  [ "$DOCTOR_BAD" -eq 0 ] || exit 1
}

cmd_ssh() {
  load_config
  require_cmd ssh "Install an SSH client."
  ssh_opts
  exec ssh "${FP5_SSH_ARGS[@]}" "$FP5_USER@$FP5_HOST" "$@"
}

# cmd_unlock [--shell]: unlocks the encrypted root over SSH on the USB network.
# dropbear in the initramfs listens on port 2222 (user root, key only).
# cryptroot-unlock asks for the passphrase on the terminal (-t), so the
# passphrase never goes into argv. --shell opens a shell in the initramfs.
cmd_unlock() {
  local shell=""
  case "${1:-}" in
    "") ;;
    --shell) shell=1 ;;
    *)
      echo "Usage: ./fp5 unlock [--shell]" >&2
      exit 2
      ;;
  esac
  [ $# -le 1 ] || { echo "Usage: ./fp5 unlock [--shell]" >&2; exit 2; }
  load_config
  require_cmd ssh "Install an SSH client."
  ssh_opts
  if [ -n "$shell" ]; then
    exec ssh "${FP5_SSH_ARGS[@]}" -o ConnectTimeout=10 -p 2222 "root@$FP5_HOST"
  fi
  local rc=0
  ssh "${FP5_SSH_ARGS[@]}" -o ConnectTimeout=10 -p 2222 -t "root@$FP5_HOST" cryptroot-unlock || rc=$?
  if [ "$rc" -ne 0 ]; then
    cat >&2 <<'TEXT'

Unlock over SSH did not finish.
- "Timeout reached while waiting for PID": the unlock takes longer than
  cryptroot-unlock waits (10 s). It usually still works. Wait about 30 s,
  then try ./fp5 ssh.
- No connection: keep the USB cable connected, wait about 30 s after power on
  and try again. If the system has already started, use ./fp5 ssh.
TEXT
  fi
  return "$rc"
}

cmd_restore_android() {
  cat <<TEXT
Restore the official Android on the Fairphone 5

This command only shows the steps. It does not write anything to the phone.

1. Open https://support.fairphone.com and search for the Fairphone 5 guide
   "manually install the OS" (factory image).
2. Download the Fairphone 5 factory image from Fairphone and unzip it.
3. Start the phone in fastboot mode (switch off, hold power + volume down).
4. Run the flash script that is included in the package. Follow the guide.
5. Let Android boot once and finish the first start.
6. Only now you may lock the bootloader again (optional), as the guide says.

$FP5_LOCK_WARNING
Lock it only after the official Android is installed and has booted once.
TEXT
}
