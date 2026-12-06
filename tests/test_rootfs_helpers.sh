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

# Unit tests for builder/lib/rootfs.sh helpers (no root, no network).
# chroot, mount, umount and chown are PATH stubs.

_load() {
  . builder/lib/rootfs.sh
  R="$T/root"
  mkdir -p "$R/etc"
}

# _chroot_stub: logs argv and stdin like make_stub, and simulates useradd by
# appending to <root>/etc/passwd.
_chroot_stub() {
  cat > "$T/bin/chroot" <<'STUB'
#!/usr/bin/env bash
echo "chroot $*" >> "$STUB_LOG"
if [ -p /dev/stdin ] || [ -f /dev/stdin ]; then cat >> "$STUB_LOG.chroot.stdin"; fi
root="$1"; shift
if [ "$1" = useradd ]; then
  name="${!#}"
  echo "$name:x:1000:1000::/home/$name:/bin/bash" >> "$root/etc/passwd"
fi
exit 0
STUB
  chmod +x "$T/bin/chroot"
}

# _env_chroot_stub [<exit>]: chroot stub for chroot_run. chroot_run starts
# chroot with an empty environment (env -i), so the log path is written into
# the stub. The environment the stub sees goes to $T/chroot.env.
_env_chroot_stub() {
  cat > "$T/bin/chroot" <<STUB
#!/bin/sh
echo "chroot \$*" >> "$STUB_LOG"
env | LC_ALL=C sort > "$T/chroot.env"
exit ${1:-0}
STUB
  chmod +x "$T/bin/chroot"
}

test_pkg_list_csv() {
  _load
  printf '# header\n\nfoo  # comment\nbar\n  baz # x\n' > "$T/l.list"
  assert_eq "foo,bar,baz" "$(pkg_list_csv "$T/l.list")"
}

test_pkg_list_csv_real_phase1() {
  _load
  local csv
  csv="$(pkg_list_csv device/usr/share/fp5/packages/phase1.list)"
  assert_contains "$csv" "systemd,"
  # Option B (spec 2026-12-06-kernel-6-18): no sc7280-support, it pulls a
  # kernel of its own. The kernel comes only from FP5_KERNEL (install_kernel).
  assert_contains "$csv" ",qcom-support-common"
  assert_not_contains "$csv" "sc7280-support"
  assert_not_contains "$csv" "linux-image"
  assert_not_contains "$csv" " "
  assert_not_contains "$csv" "#"
}

test_kernel_package() {
  _load
  assert_eq "linux-image-6.12-sc7280" "$(kernel_package 6.12)"
  assert_eq "linux-image-7.3-sc7280" "$(kernel_package 7.3)"
  assert_status 1 kernel_package 5.10
  assert_contains "$OUT" "6.12, 6.18, 7.3"
}

# _kernel_stubs <installed kernel packages...>: chroot_run logs its args;
# chroot (dpkg-query) prints one status line per given package.
_kernel_stubs() {
  local p out=""
  chroot_run() { echo "chroot_run $*" >> "$STUB_LOG"; }
  for p in "$@"; do out="${out}install ok installed $p
"; done
  printf '%s' "$out" > "$T/dpkg.out"
  cat > "$T/bin/chroot" <<STUB
#!/bin/sh
echo "chroot \$*" >> "$STUB_LOG"
cat "$T/dpkg.out"
STUB
  chmod +x "$T/bin/chroot"
}

test_install_kernel_staging() {
  _load
  _kernel_stubs linux-image-6.18-sc7280
  assert_status 0 install_kernel "$R" 6.18
  assert_contains "$(cat "$R/etc/apt/sources.list.d/mobian-staging.sources")" "Suites: staging"
  assert_contains "$(cat "$R/etc/apt/preferences.d/mobian-staging")" "Pin-Priority: 100"
  assert_contains "$(cat "$STUB_LOG")" "chroot_run $R apt-get update"
  assert_contains "$(cat "$STUB_LOG")" "chroot_run $R apt-get install -y --no-install-recommends linux-image-6.18-sc7280"
}

test_install_kernel_6_12_without_staging() {
  _load
  _kernel_stubs linux-image-6.12-sc7280
  assert_status 0 install_kernel "$R" 6.12
  [ ! -e "$R/etc/apt/sources.list.d/mobian-staging.sources" ] || _fail "staging source written for 6.12"
  assert_contains "$(cat "$STUB_LOG")" "apt-get install -y --no-install-recommends linux-image-6.12-sc7280"
}

# A second sc7280 kernel would write itself into boot on its next update.
test_install_kernel_only_one_kernel() {
  _load
  _kernel_stubs linux-image-6.12-sc7280 linux-image-6.18-sc7280
  assert_status 1 install_kernel "$R" 6.18
  assert_contains "$OUT" "exactly one"
}

test_install_kernel_missing() {
  _load
  _kernel_stubs
  assert_status 1 install_kernel "$R" 6.18
  assert_contains "$OUT" "linux-image-6.18-sc7280"
}

test_staging_sources_content() {
  _load
  local s
  s="$(staging_sources_content)"
  assert_contains "$s" "URIs: https://repo.mobian.org/"
  assert_contains "$s" "Suites: staging"
  assert_contains "$s" "Components: main non-free-firmware"
  assert_contains "$s" "Signed-By: /usr/share/keyrings/mobian-archive-keyring.gpg"
  s="$(staging_preferences_content)"
  assert_contains "$s" "Package: *"
  assert_contains "$s" "Pin: release n=staging"
  assert_contains "$s" "Pin-Priority: 100"
}

test_nmconnection_content() {
  _load
  local c
  c="$(nmconnection_content "Home Net" 'pa\ss word ' 1234-uuid)"
  assert_contains "$c" "[connection]
id=Home Net
uuid=1234-uuid
type=wifi
autoconnect=true"
  assert_contains "$c" "[wifi]
mode=infrastructure
ssid=Home Net"
  assert_contains "$c" "[wifi-security]
key-mgmt=wpa-psk
psk=pa\\\\ss word\\s"
  assert_contains "$c" "[ipv4]
method=auto"
  assert_contains "$c" "[ipv6]
method=auto"
}

test_setup_wifi_writes_600_file() {
  _load
  setup_wifi "$R" "Home Net" 3<<< "secret-psk-123" || _fail "setup_wifi failed"
  local f="$R/etc/NetworkManager/system-connections/Home Net.nmconnection"
  [ -f "$f" ] || _fail "missing $f"
  assert_eq "600" "$(stat -c %a "$f" 2> /dev/null || stat -f %Lp "$f")"
  assert_contains "$(cat "$f")" "psk=secret-psk-123"
  assert_contains "$(cat "$f")" "ssid=Home Net"
}

test_setup_wifi_empty_ssid_is_noop() {
  _load
  setup_wifi "$R" "" 3<<< "" || _fail "setup_wifi failed"
  [ ! -e "$R/etc/NetworkManager" ] || _fail "created files for empty SSID"
}

test_setup_wifi_rejects_bad_input() {
  _load
  assert_status 1 setup_wifi "$R" "a/b" 3<<< "secret-psk-123"
  assert_status 1 setup_wifi "$R" "$(printf 'a\nb')" 3<<< "secret-psk-123"
  assert_status 1 setup_wifi "$R" "Net" 3<<< "short"
  assert_contains "$OUT" "8"
  [ ! -e "$R/etc/NetworkManager/system-connections/Net.nmconnection" ] || _fail "file written"
}

_wifi_rejects() {
  # _wifi_rejects <ssid> <psk> <expected text in the error>
  assert_status 1 setup_wifi "$R" "$1" 3<<< "$2"
  assert_contains "$OUT" "$3"
  [ -z "$(ls -A "$R/etc" 2> /dev/null)" ] || _fail "files written for bad input"
}

test_setup_wifi_validates_ssid() {
  _load
  _wifi_rejects ".hidden" "secret-psk-123" "start with '.'"
  _wifi_rejects "a/b" "secret-psk-123" "'/'"
  _wifi_rejects "$(printf 'a\nb')" "secret-psk-123" "line breaks"
  _wifi_rejects "$(printf 'x%.0s' $(seq 1 33))" "secret-psk-123" "1 to 32 bytes"
  # 17 two-byte characters are 34 bytes
  _wifi_rejects "$(printf '\303\244%.0s' $(seq 1 17))" "secret-psk-123" "1 to 32 bytes"
  setup_wifi "$R" "$(printf 'x%.0s' $(seq 1 32))" 3<<< "secret-psk-123" || _fail "32 bytes must work"
  setup_wifi "$R" "a.b" 3<<< "secret-psk-123" || _fail "inner dot must work"
}

test_setup_wifi_validates_psk() {
  _load
  _wifi_rejects "Net" "1234567" "8 to 63"
  _wifi_rejects "Net" "$(printf 'x%.0s' $(seq 1 65))" "8 to 63"
  # 64 characters must be hex
  _wifi_rejects "Net" "$(printf 'g%.0s' $(seq 1 64))" "hex"
  setup_wifi "$R" "Net" 3<<< "12345678" || _fail "8 characters must work"
  setup_wifi "$R" "Net" 3<<< "$(printf 'x%.0s' $(seq 1 63))" || _fail "63 characters must work"
  setup_wifi "$R" "Net" 3<<< "$(printf 'aB0%.0s' $(seq 1 21))f" || _fail "64 hex characters must work"
}

test_secret_functions_switch_xtrace_off() {
  _load
  local out
  out="$( (set -x; setup_wifi "$R" "Net" 3<<< "secret-psk-123-xyz") 2>&1)" || _fail "setup_wifi failed"
  assert_not_contains "$out" "secret-psk-123-xyz"
  grep -q 'never run.*set -x\|Never run this file with set -x' builder/lib/rootfs.sh || _fail "header comment is missing"
  local f
  for f in setup_user setup_wifi nmconnection_content keyfile_escape; do
    assert_contains "$(declare -f "$f")" "set +x"
  done
}

test_write_system_config() {
  _load
  mkdir -p "$R/usr/share/zoneinfo/Europe"
  : > "$R/usr/share/zoneinfo/Europe/Berlin"
  printf '# en_US.UTF-8 UTF-8\n# de_DE.UTF-8 UTF-8\n' > "$R/etc/locale.gen"
  FP5_LOCALE=de_DE.UTF-8 FP5_TIMEZONE=Europe/Berlin FP5_KEYMAP=de FP5_HOSTNAME=myphone \
    write_system_config "$R" || _fail "write_system_config failed"
  assert_contains "$(cat "$R/etc/locale.gen")" "
de_DE.UTF-8 UTF-8"
  assert_contains "$(cat "$R/etc/locale.gen")" "# en_US.UTF-8 UTF-8"
  assert_eq "LANG=de_DE.UTF-8" "$(cat "$R/etc/default/locale")"
  assert_eq "Europe/Berlin" "$(cat "$R/etc/timezone")"
  assert_eq "/usr/share/zoneinfo/Europe/Berlin" "$(readlink "$R/etc/localtime")"
  assert_contains "$(cat "$R/etc/default/keyboard")" 'XKBLAYOUT="de"'
  assert_eq "myphone" "$(cat "$R/etc/hostname")"
  assert_contains "$(cat "$R/etc/hosts")" "127.0.1.1	myphone"
}

test_write_system_config_writes_vconsole() {
  _load
  mkdir -p "$R/usr/share/zoneinfo"
  : > "$R/usr/share/zoneinfo/UTC"
  FP5_LOCALE=de_DE.UTF-8 FP5_TIMEZONE=UTC FP5_KEYMAP=de FP5_HOSTNAME=fp5 \
    write_system_config "$R" || _fail "write_system_config failed"
  assert_eq "KEYMAP=de" "$(cat "$R/etc/vconsole.conf")"
}

test_write_system_config_appends_missing_locale() {
  _load
  mkdir -p "$R/usr/share/zoneinfo"
  : > "$R/usr/share/zoneinfo/UTC"
  FP5_LOCALE=en_GB.UTF-8 FP5_TIMEZONE=UTC FP5_KEYMAP=gb FP5_HOSTNAME=fp5 \
    write_system_config "$R" || _fail "write_system_config failed"
  assert_eq "en_GB.UTF-8 UTF-8" "$(cat "$R/etc/locale.gen")"
}

test_write_system_config_rejects_bad_values() {
  _load
  mkdir -p "$R/usr/share/zoneinfo"
  : > "$R/usr/share/zoneinfo/UTC"
  FP5_LOCALE=de_DE.UTF-8 FP5_TIMEZONE=Mars/Base FP5_KEYMAP=de FP5_HOSTNAME=fp5 \
    assert_status 1 write_system_config "$R"
  assert_contains "$OUT" "Mars/Base"
  FP5_LOCALE=de_DE.UTF-8 FP5_TIMEZONE=UTC FP5_KEYMAP=de FP5_HOSTNAME="bad host" \
    assert_status 1 write_system_config "$R"
  FP5_LOCALE=german FP5_TIMEZONE=UTC FP5_KEYMAP=de FP5_HOSTNAME=fp5 \
    assert_status 1 write_system_config "$R"
}

test_setup_user_hashes_password_off_argv() {
  command -v openssl > /dev/null 2>&1 || skip "openssl not installed"
  _load
  _chroot_stub
  make_stub chown 0
  printf 'root:x:0:0:root:/root:/bin/bash\n' > "$R/etc/passwd"
  printf 'sudo:x:27:\nnetdev:x:100:\nvideo:x:44:\ninput:x:101:\nrender:x:102:\n' > "$R/etc/group"
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  setup_user "$R" tester "$T/key.pub" 3<<< "test-password-123" || _fail "setup_user failed"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "chroot $R useradd -u 1000 -U -m -s /bin/bash -G sudo,netdev,video,input,render tester"
  assert_contains "$log" "chroot $R chpasswd -e"
  assert_contains "$log" "chroot $R passwd -l root"
  assert_contains "$log" "chown -R 1000:1000 $R/home/tester/.ssh"
  assert_not_contains "$log" "test-password-123"
  assert_contains "$(cat builder/lib/rootfs.sh)" "openssl passwd -6 -stdin"
  assert_contains "$(cat "$STUB_LOG.chroot.stdin")" 'tester:$6$'
  assert_not_contains "$(cat "$STUB_LOG.chroot.stdin")" "test-password-123"
  assert_eq "ssh-ed25519 AAAA test@mac" "$(cat "$R/home/tester/.ssh/authorized_keys")"
  assert_eq "600" "$(stat -c %a "$R/home/tester/.ssh/authorized_keys" 2> /dev/null || stat -f %Lp "$R/home/tester/.ssh/authorized_keys")"
  assert_eq "700" "$(stat -c %a "$R/home/tester/.ssh" 2> /dev/null || stat -f %Lp "$R/home/tester/.ssh")"
}

test_setup_user_rejects_conflicts() {
  _load
  _chroot_stub
  make_stub chown 0
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'sudo:x:27:\nnetdev:x:100:\nvideo:x:44:\ninput:x:101:\nrender:x:102:\n' > "$R/etc/group"
  printf 'tester:x:1001:1001::/home/tester:/bin/bash\n' > "$R/etc/passwd"
  assert_status 1 setup_user "$R" tester "$T/key.pub" 3<<< "test-password-123"
  assert_contains "$OUT" "1001"
  printf 'other:x:1000:1000::/home/other:/bin/bash\n' > "$R/etc/passwd"
  assert_status 1 setup_user "$R" tester "$T/key.pub" 3<<< "test-password-123"
  assert_contains "$OUT" "other"
  : > "$R/etc/passwd"
  assert_status 1 setup_user "$R" tester "$T/key.pub" 3<<< ""
  assert_contains "$OUT" "password"
  printf 'sudo:x:27:\nvideo:x:44:\n' > "$R/etc/group"
  assert_status 1 setup_user "$R" tester "$T/key.pub" 3<<< "test-password-123"
  assert_contains "$OUT" "netdev"
  assert_not_contains "$(cat "$STUB_LOG")" "useradd"
}

test_apply_phase() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  echo "nameserver 9.9.9.9" > "$T/host-resolv"
  ln -s ../run/systemd/resolve/stub-resolv.conf "$R/etc/resolv.conf"
  FP5_HOST_RESOLV="$T/host-resolv" apply_phase "$R" 1 || _fail "phase 1 failed"
  assert_not_contains "$(cat "$STUB_LOG")" "chroot"
  FP5_HOST_RESOLV="$T/host-resolv" apply_phase "$R" 2 || _fail "phase 2 failed"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "chroot $R /usr/local/sbin/fp5-phase 2"
  assert_contains "$log" "mount -t proc proc $R/proc"
  assert_contains "$log" "umount $R/proc"
  assert_eq "../run/systemd/resolve/stub-resolv.conf" "$(readlink "$R/etc/resolv.conf")"
  [ ! -e "$R/usr/sbin/policy-rc.d" ] || _fail "policy-rc.d left behind"
  assert_status 1 apply_phase "$R" 4
}

test_apply_phase_cleans_up_on_failure() {
  _load
  _env_chroot_stub 1
  make_stub mount 0
  make_stub umount 0
  echo "nameserver 9.9.9.9" > "$T/host-resolv"
  FP5_HOST_RESOLV="$T/host-resolv" assert_status 1 apply_phase "$R" 3
  assert_contains "$(cat "$STUB_LOG")" "umount $R/proc"
  [ ! -e "$R/etc/resolv.conf" ] || _fail "temporary resolv.conf left behind"
  [ ! -e "$R/usr/sbin/policy-rc.d" ] || _fail "policy-rc.d left behind"
}

test_finalize_rootfs() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  mkdir -p "$R/etc/ssh" "$R/var/lib/dbus" "$R/usr/sbin"
  : > "$R/etc/ssh/ssh_host_ed25519_key"
  : > "$R/etc/ssh/ssh_host_rsa_key.pub"
  : > "$R/etc/ssh/sshd_config"
  echo "abc" > "$R/etc/machine-id"
  echo "abc" > "$R/var/lib/dbus/machine-id"
  echo "nameserver 1.1.1.1" > "$R/etc/resolv.conf"
  FP5_HOST_RESOLV="$T/none" finalize_rootfs "$R" || _fail "finalize failed"
  assert_eq "" "$(ls "$R/etc/ssh" | grep ssh_host_)"
  [ -f "$R/etc/ssh/sshd_config" ] || _fail "sshd_config removed"
  assert_eq "uninitialized" "$(cat "$R/etc/machine-id")"
  [ ! -e "$R/var/lib/dbus/machine-id" ] || _fail "dbus machine-id left"
  assert_eq "../run/systemd/resolve/stub-resolv.conf" "$(readlink "$R/etc/resolv.conf")"
  assert_contains "$(cat "$STUB_LOG")" "chroot $R apt-get clean"
}

test_finalize_rootfs_removes_apt_lists_but_keeps_dir() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  mkdir -p "$R/var/lib/apt/lists/partial"
  : > "$R/var/lib/apt/lists/deb.debian.org_dists_trixie_InRelease"
  : > "$R/var/lib/apt/lists/lock"
  FP5_HOST_RESOLV="$T/none" finalize_rootfs "$R" || _fail "finalize failed"
  [ -d "$R/var/lib/apt/lists" ] || _fail "lists directory was removed"
  assert_eq "" "$(ls -A "$R/var/lib/apt/lists")"
}

test_chroot_run_mounts_dev_shm_and_cleans_up() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  FP5_HOST_RESOLV="$T/none" chroot_run "$R" true || _fail "chroot_run failed"
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "mount -t tmpfs tmpfs $R/dev/shm"
  assert_contains "$log" "umount $R/dev/shm"
  # /dev/shm must be unmounted before /dev
  local shm dev
  shm="$(grep -n "^umount $R/dev/shm" "$STUB_LOG" | cut -d: -f1)"
  dev="$(grep -n "^umount $R/dev\$" "$STUB_LOG" | cut -d: -f1)"
  [ "$shm" -lt "$dev" ] || _fail "dev/shm is unmounted after dev"
}

test_build_rootfs_removes_temp_dir_on_failure() {
  _load
  make_stub id 0 "0"
  make_stub mmdebstrap 1
  mkdir -p "$T/tmp"
  _fetch_mobian_keyring() { echo key > "$1"; }
  MOBIAN_KEYRING_PATH="$T/keyring.gpg"
  TMPDIR="$T/tmp" assert_status 1 build_rootfs "$R" 1 6.12
  assert_contains "$OUT" "mmdebstrap failed"
  assert_eq "" "$(ls -A "$T/tmp")"
}

test_firstboot_unit() {
  local u=device/usr/share/fp5/overlay/phase1/etc/systemd/system/fp5-firstboot.service
  [ -f "$u" ] || _fail "missing $u"
  local c
  c="$(cat "$u")"
  assert_contains "$c" "Type=oneshot"
  assert_contains "$c" "ExecStart=/usr/bin/ssh-keygen -A"
  assert_contains "$c" "Before=ssh.service"
  assert_contains "$c" "ConditionPathExists=!/etc/ssh/ssh_host_ed25519_key"
  assert_contains "$c" "WantedBy=multi-user.target"
}

test_phase1_hook_enables_firstboot_from_etc() {
  make_stub systemctl 0
  local r="$T/root"
  mkdir -p "$r/etc/systemd/system"
  cp device/usr/share/fp5/overlay/phase1/etc/systemd/system/fp5-firstboot.service "$r/etc/systemd/system/"
  assert_status 0 bash device/usr/share/fp5/hooks/phase1.sh "$r"
  assert_contains "$(cat "$STUB_LOG")" "systemctl --root=$r enable fp5-firstboot.service"
}

test_unl0kr_only_in_late_list() {
  assert_eq "" "$(grep -E '^unl0kr' device/usr/share/fp5/packages/phase1.list)"
  _load
  assert_eq "unl0kr,dropbear-initramfs" "$(pkg_list_csv device/usr/share/fp5/packages/phase1-late.list)"
}

test_install_late_list() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  printf '# header\nfoo # reason\nbar # reason\n' > "$T/phase1-late.list"
  FP5_HOST_RESOLV="$T/none" install_late_list "$R" "$T/phase1-late.list" || _fail "install_late_list failed"
  assert_eq "chroot $R apt-get update
chroot $R apt-get install -y --no-install-recommends foo bar" "$(grep '^chroot' "$STUB_LOG")"
}

test_install_late_list_missing_or_empty_is_noop() {
  _load
  _env_chroot_stub 0
  install_late_list "$R" "$T/none.list" || _fail "missing list failed"
  printf '# only comments\n' > "$T/empty.list"
  install_late_list "$R" "$T/empty.list" || _fail "empty list failed"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_install_late_list_fails_on_apt_error() {
  _load
  _env_chroot_stub 1
  make_stub mount 0
  make_stub umount 0
  printf 'foo # reason\n' > "$T/l.list"
  FP5_HOST_RESOLV="$T/none" assert_status 1 install_late_list "$R" "$T/l.list"
}

test_chroot_run_uses_a_clean_environment() {
  _load
  _env_chroot_stub 0
  make_stub mount 0
  make_stub umount 0
  TMPDIR=/nonexistent FP5_TEST_SECRET=hidden FP5_HOST_RESOLV="$T/none" chroot_run "$R" true \
    || _fail "chroot_run failed"
  local e
  e="$(cat "$T/chroot.env")"
  assert_contains "$e" "PATH=/usr/sbin:/usr/bin:/sbin:/bin"
  assert_contains "$e" "HOME=/root"
  assert_contains "$e" "LANG=C.UTF-8"
  assert_contains "$e" "DEBIAN_FRONTEND=noninteractive"
  assert_not_contains "$e" "TMPDIR="
  assert_not_contains "$e" "FP5_TEST_SECRET"
  assert_not_contains "$e" "STUB_LOG"
  assert_contains "$(cat "$STUB_LOG")" "chroot $R true"
}
