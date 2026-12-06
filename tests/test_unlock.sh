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

# Tests for unlocking over SSH on the USB network in the initramfs:
# fp5-keyscript, the fp5-usbnet initramfs scripts and hook, and ./fp5 unlock.
OV1="$ROOT/device/usr/share/fp5/overlay/phase1"
KS="$OV1/usr/share/initramfs-tools/scripts/fp5-keyscript"
PREMOUNT="$OV1/etc/initramfs-tools/scripts/init-premount/fp5-usbnet"
BOTTOM="$OV1/etc/initramfs-tools/scripts/init-bottom/fp5-usbnet"
HOOK="$OV1/etc/initramfs-tools/hooks/fp5-usbnet"
CONFD="$OV1/etc/initramfs-tools/conf.d/fp5-usbnet"

# _ks_setup: stubs for askpass (makes the FIFO and prints what arrives) and
# environment for the keyscript.
_ks_setup() {
  export FP5_PASSFIFO="$T/passfifo" FP5_UNL0KR="$T/bin/unl0kr" FP5_ASKPASS="$T/bin/askpass"
  export CRYPTTAB_NAME=root CRYPTTAB_SOURCE=/dev/sda1
  # The display driver is ready (see the msm tests below).
  echo "0 msmdrmfb" > "$T/procfb"
  export FP5_PROCFB="$T/procfb" FP5_FB_WAIT=3
  cat > "$T/bin/askpass" <<'STUB'
#!/bin/sh
echo "askpass $*" >> "$STUB_LOG"
mkfifo "$FP5_PASSFIFO"
[ -z "${REMOTE:-}" ] || ( sleep "${REMOTE_DELAY:-0}"; printf '%s' "$REMOTE" > "$FP5_PASSFIFO" ) &
cat "$FP5_PASSFIFO"
rm -f "$FP5_PASSFIFO"
STUB
  chmod +x "$T/bin/askpass"
}

test_keyscript_files() {
  local f
  for f in "$KS" "$PREMOUNT" "$BOTTOM" "$HOOK"; do
    [ -x "$f" ] || _fail "$f is missing or not executable"
    assert_eq "#!/bin/sh" "$(sed -n 1p "$f")" "shebang of $f"
    assert_contains "$(cat "$f")" "GNU Affero General Public License"
    sh -n "$f" || _fail "syntax error in $f"
  done
  [ -f "$CONFD" ] || _fail "$CONFD is missing"
  assert_contains "$(cat "$CONFD")" "GNU Affero General Public License"
  assert_eq "IP=none" "$(grep -v '^[[:space:]]*#' "$CONFD" | sed '/^[[:space:]]*$/d')" "conf.d lines"
}

test_keyscript_refuses_direct_run() {
  _ks_setup
  unset CRYPTTAB_NAME
  assert_status 1 sh "$KS"
  assert_contains "$OUT" "keyscript"
}

test_keyscript_passes_unl0kr_answer() {
  _ks_setup
  printf '#!/bin/sh\nprintf "%%s" "s3cret pass"\n' > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out
  out="$(sh "$KS")" || _fail "keyscript failed"
  assert_eq "s3cret pass" "$out" "passphrase from unl0kr"
  assert_contains "$(cat "$STUB_LOG")" "askpass Please unlock disk root"
  assert_not_contains "$(cat "$STUB_LOG")" "s3cret"
}

test_keyscript_remote_answer_stops_unl0kr() {
  _ks_setup
  printf '#!/bin/sh\necho $$ > "%s"\nexec sleep 30\n' "$T/upid" > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out start pid state
  start="$(date +%s)"
  out="$(REMOTE=remote-pass REMOTE_DELAY=1 sh "$KS")" || _fail "keyscript failed"
  assert_eq "remote-pass" "$out" "passphrase from cryptroot-unlock"
  [ $(( $(date +%s) - start )) -lt 10 ] || _fail "keyscript waited for unl0kr"
  pid="$(cat "$T/upid")"
  if kill -0 "$pid" 2> /dev/null; then
    state="$(awk '{print $3}' "/proc/$pid/stat" 2> /dev/null)"
    [ "$state" = Z ] || { kill "$pid"; _fail "unl0kr still runs"; }
  fi
}

# unl0kr fails (no display) and prints nothing: the keyscript must not send an
# empty passphrase, or cryptsetup counts a failed try.
test_keyscript_ignores_empty_unl0kr_answer() {
  _ks_setup
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out
  out="$(REMOTE=remote-pass REMOTE_DELAY=2 sh "$KS")" || _fail "keyscript failed"
  assert_eq "remote-pass" "$out"
}

test_keyscript_switches_xtrace_off() {
  assert_contains "$(cat "$KS")" "{ set +x; } 2> /dev/null"
}

# _net_setup: fake /sys and /run trees and stubs for mount, ip, udhcpd, sleep.
_net_setup() {
  export FP5_CONFIGFS="$T/cfg" FP5_SYSCLASS="$T/class" FP5_RUNDIR="$T/run" FP5_USBNET_FOREGROUND=1
  mkdir -p "$T/cfg/usb_gadget" "$T/class/udc/a600000.usb" "$T/class/net/usb0" "$T/run"
  make_stub mount 0
  make_stub ip 0
  make_stub udhcpd 0
  make_stub sleep 0
}

test_usbnet_prereqs() {
  assert_status 0 sh "$PREMOUNT" prereqs
  assert_eq "udev" "$OUT"
  assert_status 0 sh "$BOTTOM" prereqs
  assert_eq "dropbear" "$OUT"
  assert_status 0 sh "$HOOK" prereqs
  assert_eq "dropbear" "$OUT"
}

test_usbnet_setup_gadget_and_network() {
  _net_setup
  assert_status 0 sh "$PREMOUNT"
  local g="$T/cfg/usb_gadget/fp5init" log
  assert_eq "0x1d6b" "$(cat "$g/idVendor")"
  assert_eq "0x0104" "$(cat "$g/idProduct")"
  assert_eq "a600000.usb" "$(cat "$g/UDC")"
  [ -d "$g/functions/ecm.usb0" ] || _fail "ECM function is missing"
  [ -L "$g/configs/c.1/ecm.usb0" ] || _fail "ECM is not linked into the config"
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "ip address add 10.66.0.1/24 dev usb0"
  assert_contains "$log" "ip link set dev usb0 up"
  assert_contains "$log" "udhcpd -S $T/run/fp5-udhcpd.conf"
  assert_not_contains "$log" "mount"
  local c
  c="$(cat "$T/run/fp5-udhcpd.conf")"
  assert_contains "$c" "interface usb0"
  assert_contains "$c" "start 10.66.0.10"
  assert_contains "$c" "end 10.66.0.20"
  assert_not_contains "$c" "router"
  assert_not_contains "$c" "dns"
  [ -f "$T/run/fp5-udhcpd.leases" ] || _fail "lease file is missing"
}

test_usbnet_mounts_configfs() {
  _net_setup
  rmdir "$T/cfg/usb_gadget"
  assert_status 1 sh "$PREMOUNT"
  assert_contains "$(cat "$STUB_LOG")" "mount -t configfs configfs $T/cfg"
}

test_usbnet_gives_up_without_udc() {
  _net_setup
  rmdir "$T/class/udc/a600000.usb"
  assert_status 1 sh "$PREMOUNT"
  assert_contains "$OUT" "no USB device controller"
  [ ! -e "$T/cfg/usb_gadget/fp5init/UDC" ] || _fail "gadget was bound"
  assert_eq 30 "$(grep -c '^sleep' "$STUB_LOG")" "wait seconds"
}

test_usbnet_teardown() {
  _net_setup
  sh "$PREMOUNT" > /dev/null 2>&1 || _fail "setup failed"
  local pid
  /bin/sleep 30 &
  pid=$!
  echo "$pid" > "$T/run/fp5-udhcpd.pid"
  : > "$STUB_LOG"
  assert_status 0 sh "$BOTTOM"
  local g="$T/cfg/usb_gadget/fp5init"
  assert_eq "" "$(cat "$g/UDC")" "UDC after teardown"
  [ ! -L "$g/configs/c.1/ecm.usb0" ] || _fail "ECM link is still there"
  assert_contains "$(cat "$STUB_LOG")" "ip address flush dev usb0"
  wait "$pid" 2> /dev/null
  ! kill -0 "$pid" 2> /dev/null || { kill "$pid"; _fail "udhcpd still runs"; }
}

test_usbnet_teardown_without_gadget() {
  _net_setup
  assert_status 0 sh "$BOTTOM"
}

test_hook_adds_dropbear_options() {
  local d="$T/dest"
  mkdir -p "$d/etc/dropbear"
  echo '#DROPBEAR_OPTIONS=' > "$d/etc/dropbear/dropbear.conf"
  DESTDIR="$d" sh "$HOOK" || _fail "hook failed"
  ( . "$d/etc/dropbear/dropbear.conf"; echo "$DROPBEAR_OPTIONS" ) > "$T/opts"
  assert_eq "-p 2222 -s -j -k" "$(cat "$T/opts")"
}

test_hook_without_dropbear() {
  mkdir -p "$T/dest"
  DESTDIR="$T/dest" sh "$HOOK" || _fail "hook failed"
  [ ! -e "$T/dest/etc/dropbear/dropbear.conf" ] || _fail "hook created dropbear.conf"
}

test_dropbear_in_late_list() {
  grep -Eq '^dropbear-initramfs[[:space:]]+#' device/usr/share/fp5/packages/phase1-late.list \
    || _fail "dropbear-initramfs with a reason comment is missing in phase1-late.list"
}

test_initramfs_keys() {
  . builder/lib/rootfs.sh
  local r="$T/root"
  mkdir -p "$r"
  printf 'ssh-ed25519 AAAA one@mac\n\n# comment\nssh-rsa BBBB two@mac\n' > "$T/key.pub"
  write_initramfs_keys "$r" "$T/key.pub" || _fail "write_initramfs_keys failed"
  local f="$r/etc/dropbear/initramfs/authorized_keys"
  assert_eq "600" "$(stat -c %a "$f" 2> /dev/null || stat -f %Lp "$f")" "mode"
  assert_eq "no-port-forwarding,no-agent-forwarding,no-X11-forwarding ssh-ed25519 AAAA one@mac
no-port-forwarding,no-agent-forwarding,no-X11-forwarding ssh-rsa BBBB two@mac" "$(cat "$f")"
}

test_setup_user_writes_initramfs_keys() {
  . builder/lib/rootfs.sh
  assert_contains "$(declare -f setup_user)" 'write_initramfs_keys "$root" "$pubkey"'
}

# _usetup: config for ./fp5 unlock.
_usetup() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
  export FP5_CONFIG="$T/conf"
}

test_unlock_runs_cryptroot_unlock() {
  _usetup
  make_stub ssh 0
  assert_status 0 ./fp5 unlock
  assert_contains "$(cat "$STUB_LOG")" "ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=\"$T/out/known_hosts\" -o ConnectTimeout=10 -p 2222 -t root@10.66.0.1 cryptroot-unlock"
}

test_unlock_shell() {
  _usetup
  make_stub ssh 0
  assert_status 0 ./fp5 unlock --shell
  local l
  l="$(cat "$STUB_LOG")"
  assert_contains "$l" "-o ConnectTimeout=10 -p 2222 root@10.66.0.1"
  assert_not_contains "$l" "cryptroot-unlock"
}

test_unlock_bad_argument() {
  _usetup
  make_stub ssh 0
  assert_status 2 ./fp5 unlock --bogus
  assert_contains "$OUT" "Usage: ./fp5 unlock [--shell]"
  [ ! -s "$STUB_LOG" ] || _fail "ssh was called"
}

test_unlock_in_help() {
  assert_status 0 ./fp5 help
  assert_contains "$OUT" "unlock "
}

# The kernel has the legacy g_ether gadget built in (CONFIG_USB_ETH=y). If it
# already holds the UDC, the script uses its usb0 and makes no own gadget.
test_usbnet_uses_busy_udc() {
  _net_setup
  echo g_ether > "$T/class/udc/a600000.usb/function"
  assert_status 0 sh "$PREMOUNT"
  [ ! -e "$T/cfg/usb_gadget/fp5init" ] || _fail "own gadget was made"
  [ ! -e "$T/run/fp5-usbnet.gadget" ] || _fail "gadget marker was written"
  assert_contains "$(cat "$STUB_LOG")" "ip address add 10.66.0.1/24 dev usb0"
  assert_contains "$(cat "$STUB_LOG")" "udhcpd -S"
  : > "$STUB_LOG"
  assert_status 0 sh "$BOTTOM"
  [ ! -e "$T/cfg/usb_gadget/fp5init" ] || _fail "teardown made a gadget folder"
  assert_contains "$(cat "$STUB_LOG")" "ip address flush dev usb0"
}

test_usbnet_falls_back_when_bind_fails() {
  _net_setup
  mkdir -p "$T/cfg/usb_gadget/fp5init"
  : > "$T/cfg/usb_gadget/fp5init/UDC"
  chmod 444 "$T/cfg/usb_gadget/fp5init/UDC"
  [ ! -w "$T/cfg/usb_gadget/fp5init/UDC" ] || skip "running as root"
  assert_status 0 sh "$PREMOUNT"
  [ ! -e "$T/run/fp5-usbnet.gadget" ] || _fail "gadget marker was written"
  assert_contains "$(cat "$STUB_LOG")" "ip address add 10.66.0.1/24 dev usb0"
}

test_usbnet_marks_own_gadget() {
  _net_setup
  assert_status 0 sh "$PREMOUNT"
  [ -e "$T/run/fp5-usbnet.gadget" ] || _fail "gadget marker is missing"
}

test_usbnet_background_removes_pid_file() {
  _net_setup
  unset FP5_USBNET_FOREGROUND
  assert_status 0 sh "$PREMOUNT"
  local n=0
  # Wait until the background job has finished (its last log line), then
  # until it has removed its pid file.
  while ! grep -q "is up" "$T/run/fp5-usbnet.log" 2> /dev/null && [ "$n" -lt 50 ]; do
    /bin/sleep 0.1
    n=$((n + 1))
  done
  n=0
  while [ -e "$T/run/fp5-usbnet.pid" ] && [ "$n" -lt 20 ]; do /bin/sleep 0.1; n=$((n + 1)); done
  [ ! -e "$T/run/fp5-usbnet.pid" ] || _fail "pid file stays after the setup ended"
  assert_contains "$(cat "$T/run/fp5-usbnet.log")" "usb0 is up"
}

# If dropbear never starts (no network device), dropbear's init-bottom would
# wait 60 s. A short timeout, and our init-bottom stops what is left.
test_hook_sets_short_shutdown_timeout() {
  local d="$T/dest"
  mkdir -p "$d/etc/dropbear"
  : > "$d/etc/dropbear/dropbear.conf"
  DESTDIR="$d" sh "$HOOK" || _fail "hook failed"
  ( . "$d/etc/dropbear/dropbear.conf"; echo "$DROPBEAR_SHUTDOWN_TIMEOUT" ) > "$T/t"
  assert_eq "5" "$(cat "$T/t")"
}

# _alive <pid>: the process runs (a zombie counts as ended).
_alive() {
  local st
  st="$(ps -o stat= -p "$1" 2> /dev/null)" || return 1
  case "$st" in
    "" | Z*) return 1 ;;
  esac
  return 0
}

test_bottom_stops_waiting_dropbear() {
  _net_setup
  # Not a child of this shell, so no zombie is left after the kill.
  ( /bin/sleep 30 > /dev/null 2>&1 & echo $! > "$T/run/dropbear.pid" )
  local pid n=0
  pid="$(cat "$T/run/dropbear.pid")"
  assert_status 0 sh "$BOTTOM"
  while _alive "$pid" && [ "$n" -lt 30 ]; do /bin/sleep 0.1; n=$((n + 1)); done
  ! _alive "$pid" || { kill "$pid"; _fail "dropbear runner still runs"; }
}

test_hook_warns_without_dropbear_conf() {
  mkdir -p "$T/dest"
  DESTDIR="$T/dest" sh "$HOOK" 2> "$T/err" || _fail "hook failed"
  assert_contains "$(cat "$T/err")" "dropbear.conf"
}

# A lost race can leave a regular file at the askpass FIFO path. It would
# hold the passphrase and block the next askpass, so the keyscript removes it.
test_keyscript_removes_regular_file_at_fifo_path() {
  _ks_setup
  cat > "$T/bin/askpass" <<'STUB'
#!/bin/sh
printf 'remote'
printf 'leftover' > "$FP5_PASSFIFO"
STUB
  chmod +x "$T/bin/askpass"
  printf '#!/bin/sh\nexec sleep 30\n' > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out
  out="$(sh "$KS")" || _fail "keyscript failed"
  assert_eq "remote" "$out"
  [ ! -e "$T/passfifo" ] || _fail "regular file at the FIFO path was kept"
}

test_initramfs_keys_refuse_key_options() {
  . builder/lib/rootfs.sh
  mkdir -p "$T/root"
  printf 'from="1.2.3.4" ssh-ed25519 AAAA one@mac\n' > "$T/key.pub"
  local out
  out="$( (write_initramfs_keys "$T/root" "$T/key.pub") 2>&1)" && _fail "key with options was accepted"
  assert_contains "$out" "options"
}

# The kernel's built-in g_ether binds the UDC first and offers RNDIS, which
# macOS cannot use. It is unbound before the own ECM gadget is made.
_fake_g_ether() {
  local d="$T/bus/gadget/drivers/g_ether"
  mkdir -p "$d" "$T/devices/gadget.0"
  : > "$d/unbind"
  : > "$d/bind"
  ln -s "$T/devices/gadget.0" "$d/gadget.0"
  export FP5_SYSBUS="$T/bus"
}

test_usbnet_unbinds_g_ether() {
  _net_setup
  _fake_g_ether
  assert_status 0 sh "$PREMOUNT"
  assert_eq "gadget.0" "$(cat "$T/bus/gadget/drivers/g_ether/unbind")"
  assert_eq "a600000.usb" "$(cat "$T/cfg/usb_gadget/fp5init/UDC")"
  assert_contains "$OUT" "g_ether"
}

test_free_udc_unbinds_g_ether() {
  _fake_g_ether
  assert_status 0 sh device/usr/local/sbin/fp5-usb-free-udc
  assert_eq "gadget.0" "$(cat "$T/bus/gadget/drivers/g_ether/unbind")"
  assert_contains "$OUT" "g_ether"
}

test_free_udc_without_g_ether() {
  export FP5_SYSBUS="$T/bus"
  assert_status 0 sh device/usr/local/sbin/fp5-usb-free-udc
  assert_eq "" "$OUT"
}

test_free_udc_files() {
  local s=device/usr/local/sbin/fp5-usb-free-udc
  local c=device/usr/share/fp5/overlay/phase1/etc/systemd/system/mobile-usb-gadget.service.d/fp5-free-udc.conf
  [ -x "$s" ] || _fail "$s is missing or not executable"
  assert_eq "#!/bin/sh" "$(sed -n 1p "$s")"
  assert_contains "$(cat "$s")" "GNU Affero General Public License"
  [ -f "$c" ] || _fail "$c is missing"
  assert_contains "$(cat "$c")" "GNU Affero General Public License"
  assert_contains "$(cat "$c")" "[Service]"
  assert_contains "$(cat "$c")" "ExecStartPre=-/usr/local/sbin/fp5-usb-free-udc"
}

# cryptroot-unlock waits only 10 s for cryptsetup. A slower unlock still goes
# on, so ./fp5 unlock explains what to do when ssh fails.
test_unlock_failure_hint() {
  _usetup
  make_stub ssh 1
  assert_status 1 ./fp5 unlock
  assert_contains "$OUT" "./fp5 ssh"
  assert_contains "$OUT" "Timeout reached"
}

# On the phone, busybox ash's 'wait' did not return for an exited unl0kr, and
# the keyscript kept the pipe to cryptsetup open (found on 2026-12-06). The
# keyscript closes stdout right after askpass and does not wait for children.
test_keyscript_does_not_wait_for_children() {
  _ks_setup
  printf '#!/bin/sh\necho $$ > "%s"\ntrap "" TERM\nwhile :; do sleep 1; done\n' "$T/upid" > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out start
  start="$(date +%s)"
  out="$(REMOTE=remote-pass REMOTE_DELAY=1 sh "$KS")" || _fail "keyscript failed"
  kill -9 "$(cat "$T/upid")" 2> /dev/null
  assert_eq "remote-pass" "$out"
  [ $(( $(date +%s) - start )) -lt 10 ] || _fail "keyscript waited for unl0kr"
  grep -v '^[[:space:]]*#' "$KS" | grep -qw wait && _fail "keyscript uses wait"
  return 0
}

# With the DSP firmware in the initramfs (added by Mobian's qcom-firmware hook
# after droid-juicer ran), the FP5 showed no USB device at all and ./fp5 unlock
# failed (2026-12-06). Without it, USB worked. fp5-no-dsp-firmware removes it.
NODSP="$OV1/etc/initramfs-tools/hooks/fp5-no-dsp-firmware"

test_nodsp_hook_runs_after_qcom_firmware() {
  [ -x "$NODSP" ] || _fail "$NODSP is missing or not executable"
  assert_contains "$(cat "$NODSP")" "GNU Affero General Public License"
  assert_eq "qcom-firmware" "$(sh "$NODSP" prereqs)"
}

test_nodsp_hook_removes_device_firmware() {
  local d="$T/dest" f
  for f in lib/firmware/updates/qcom/qcm6490/fairphone5/adsp.mbn \
           usr/lib/firmware/updates/qcom/qcm6490/fairphone5/cdsp.mbn.zst \
           usr/lib/firmware/qcom/qcm6490/fairphone5/a660_zap.mbn \
           lib/firmware/updates/qca/msnv11.bin \
           usr/lib/firmware/qcom/a660_gmu.bin \
           usr/lib/firmware/qca/other.bin; do
    mkdir -p "$d/${f%/*}"; : > "$d/$f"
  done
  DESTDIR="$d" sh "$NODSP" > "$T/out" || _fail "hook failed"
  [ ! -e "$d/lib/firmware/updates/qcom/qcm6490/fairphone5" ] || _fail "adsp dir left"
  [ ! -e "$d/usr/lib/firmware/updates/qcom/qcm6490/fairphone5" ] || _fail "cdsp dir left"
  [ ! -e "$d/usr/lib/firmware/qcom/qcm6490/fairphone5" ] || _fail "zap dir left"
  [ ! -e "$d/lib/firmware/updates/qca/msnv11.bin" ] || _fail "msnv11.bin left"
  [ -e "$d/usr/lib/firmware/qcom/a660_gmu.bin" ] || _fail "removed other firmware"
  [ -e "$d/usr/lib/firmware/qca/other.bin" ] || _fail "removed other qca firmware"
  assert_contains "$(cat "$T/out")" "fp5-no-dsp-firmware: removed"
}

test_nodsp_hook_without_firmware() {
  mkdir -p "$T/dest"
  DESTDIR="$T/dest" sh "$NODSP" || _fail "hook failed on an empty initramfs"
}

# In the initramfs unl0kr started on the boot framebuffer (simpledrm). Then
# msm took over the screen, and unl0kr drew into a framebuffer that was not
# shown: black screen. A unl0kr started after msm was visible and took touch
# input (device, 2026-12-06). So the keyscript starts unl0kr after msm is in
# /proc/fb, without delaying askpass (unlock over SSH).
test_keyscript_starts_unl0kr_after_msm() {
  _ks_setup
  echo "0 simpledrmdrmfb" > "$T/procfb"
  export FP5_FB_WAIT=20
  printf '#!/bin/sh\ncat "$FP5_PROCFB" >> "%s"\nprintf "%%s" "ui-pass"\n' "$T/seen" > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  ( sleep 2; echo "0 msmdrmfb" > "$T/procfb" ) &
  local out
  out="$(sh "$KS")" || _fail "keyscript failed"
  assert_eq "ui-pass" "$out"
  assert_eq "0 msmdrmfb" "$(cat "$T/seen")" "unl0kr saw /proc/fb"
}

test_keyscript_ssh_unlock_while_waiting_for_msm() {
  _ks_setup
  echo "0 simpledrmdrmfb" > "$T/procfb"
  export FP5_FB_WAIT=30
  printf '#!/bin/sh\necho started >> "%s"\nexec sleep 30\n' "$T/seen" > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out start
  start="$(date +%s)"
  out="$(REMOTE=remote-pass REMOTE_DELAY=1 sh "$KS")" || _fail "keyscript failed"
  assert_eq "remote-pass" "$out"
  [ $(( $(date +%s) - start )) -lt 10 ] || _fail "askpass waited for msm"
  sleep 2
  [ ! -e "$T/seen" ] || _fail "unl0kr started after the unlock"
}

test_keyscript_starts_unl0kr_without_msm_after_timeout() {
  _ks_setup
  echo "0 simpledrmdrmfb" > "$T/procfb"
  export FP5_FB_WAIT=2
  printf '#!/bin/sh\nprintf "%%s" "ui-pass"\n' > "$T/bin/unl0kr"
  chmod +x "$T/bin/unl0kr"
  local out
  out="$(sh "$KS")" || _fail "keyscript failed"
  assert_eq "ui-pass" "$out"
}

# From kernel 6.18 on, USB, the USB gadget, Type-C and touch are modules
# (6.12 has them built in). Without them in the initramfs there was no touch
# and no USB unlock (device, 2026-12-06).
test_initramfs_usb_touch_modules() {
  local f=device/usr/share/fp5/overlay/phase1/usr/share/initramfs-tools/modules.d/fp5-usb-touch m
  [ -f "$f" ] || _fail "$f is missing"
  assert_contains "$(cat "$f")" "GNU Affero General Public License"
  for m in configfs libcomposite u_ether usb_f_ecm dwc3 dwc3-qcom phy-qcom-qmp-combo \
    phy-qcom-snps-femto-v2 pmic_glink pmic_glink_altmode ucsi_glink ptn36502 fsa4480 gpi \
    spi-geni-qcom goodix_berlin_spi; do
    grep -qx "$m" "$f" || _fail "$f has no line '$m'"
  done
}
