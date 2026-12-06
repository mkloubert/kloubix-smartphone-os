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

# Tests for "./fp5 build" (lib/build.sh). docker and df are PATH stubs.
# Secrets come on stdin, like a user typing them.

PASS=secret-passphrase-1
PW=secret-password-22
PSK=secret-wifi-psk-333

# _setup [<docker-info-exit> [<df-avail-kib>]]: config, pubkey and stubs.
_setup() {
  local info_rc="${1:-0}" avail="${2:-52428800}"
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
  export FP5_CONFIG="$T/conf"
  # docker image inspect prints the label of an up-to-date builder image.
  INSPECT_OUT="$(FP5_ROOT="$ROOT"; . lib/common.sh; builder_hash Dockerfile)"
  export INSPECT_OUT
  cat > "$T/bin/docker" <<STUB
#!/usr/bin/env bash
echo "docker \$*" >> "\$STUB_LOG"
case "\$1" in
  info) exit $info_rc ;;
  image) echo "\$INSPECT_OUT"; exit \${INSPECT_RC:-0} ;;
  kill) touch "\$T/killed" ;;
  run)
    cat > "\$T/docker.stdin"
    env > "\$T/docker.env"
    [ -f "\$T/out/.pubkey" ] && cp "\$T/out/.pubkey" "\$T/pubkey.seen"
    if [ -n "\${RUN_WAIT:-}" ]; then
      touch "\$T/running"
      # Stop also when the test has removed \$T (it may remove "killed" before
      # this loop sees it) or after 30 s, so no stub is left running.
      n=0
      while [ ! -f "\$T/killed" ] && [ -d "\$T" ] && [ "\$n" -lt 300 ]; do
        sleep 0.1; n=\$((n + 1))
      done
      exit 137
    fi
    touch "\$T/out/fp5-phase1-20261206-1200.boot.img" "\$T/out/fp5-phase1-20261206-1200.rootfs.img" \
      "\$T/out/fp5-phase1-20261206-1200.manifest"
    exit \${RUN_RC:-0}
    ;;
esac
exit 0
STUB
  chmod +x "$T/bin/docker"
  cat > "$T/bin/df" <<STUB
#!/usr/bin/env bash
echo "df \$*" >> "\$STUB_LOG"
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/disk3s5 971350180 500000000 $avail 50% /System/Volumes/Data"
STUB
  chmod +x "$T/bin/df"
}

# _build <input> <args...>: runs ./fp5 build with <input> on stdin.
_build() {
  local input="$1"
  shift
  printf '%s' "$input" > "$T/input"
  ./fp5 build "$@" < "$T/input"
}

_good_input() {
  printf '%s\n%s\n%s\n%s\n' "$PASS" "$PASS" "$PW" "$PW"
}

test_secrets_not_in_argv_or_env() {
  _setup
  assert_status 0 _build "$(_good_input)" --phase 1
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "docker run"
  assert_not_contains "$log" "$PASS"
  assert_not_contains "$log" "$PW"
  assert_not_contains "$(cat "$T/docker.env")" "$PASS"
  assert_not_contains "$(cat "$T/docker.env")" "$PW"
  assert_not_contains "$OUT" "$PASS"
  assert_not_contains "$OUT" "$PW"
  assert_eq "$PASS" "$(sed -n 1p "$T/docker.stdin")" "line 1"
  assert_eq "$PW" "$(sed -n 2p "$T/docker.stdin")" "line 2"
  assert_eq "" "$(sed -n 3p "$T/docker.stdin")" "line 3 (no PSK)"
  assert_eq 3 "$(wc -l < "$T/docker.stdin" | tr -d ' ')" "number of stdin lines"
}

test_passphrase_mismatch_aborts_before_docker() {
  _setup
  assert_status 1 _build "$(printf '%s\n%s\n%s\n%s\n' "$PASS" "${PASS}x" "$PW" "$PW")" --phase 1
  assert_contains "$OUT" "do not match"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_password_mismatch_aborts_before_docker() {
  _setup
  assert_status 1 _build "$(printf '%s\n%s\n%s\n%s\n' "$PASS" "$PASS" "$PW" "${PW}x")" --phase 1
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_short_passphrase_rejected() {
  _setup
  assert_status 1 _build "$(printf '%s\n%s\n%s\n%s\n' 1234567 1234567 "$PW" "$PW")" --phase 1
  assert_contains "$OUT" "at least 8"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_empty_password_rejected() {
  _setup
  assert_status 1 _build "$(printf '%s\n%s\n\n\n' "$PASS" "$PASS")" --phase 1
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_missing_input_rejected() {
  _setup
  assert_status 1 _build "" --phase 1
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_docker_not_running() {
  _setup 1
  assert_status 1 _build "$(_good_input)" --phase 1
  assert_contains "$OUT" "Docker Desktop is not running"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_low_disk() {
  _setup 0 5242880
  assert_status 1 _build "$(_good_input)" --phase 1
  assert_contains "$OUT" "20 GB"
  assert_contains "$OUT" "5 GB"
  assert_not_contains "$OUT" "Cannot read"
  assert_contains "$(cat "$STUB_LOG")" "df -Pk $T/out"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_run_flags() {
  _setup
  assert_status 0 _build "$(_good_input)" --phase 2
  local log
  log="$(cat "$STUB_LOG")"
  assert_contains "$log" "docker run --rm -i --init --sig-proxy=false --name fp5-build-"
  assert_contains "$log" " --privileged --platform linux/arm64 -v $ROOT:/fp5:ro -v $T/out:/out -e TINI_KILL_PROCESS_GROUP=1 -e FP5_PHASE -e FP5_KERNEL -e FP5_USER -e FP5_HOSTNAME -e FP5_LOCALE -e FP5_TIMEZONE -e FP5_KEYMAP -e FP5_IMAGE_SIZE -e FP5_WIFI_SSID fp5-builder:latest /fp5/builder/build-image.sh"
  assert_contains "$(cat "$T/docker.env")" "FP5_PHASE=2"
  assert_contains "$(cat "$T/docker.env")" "FP5_USER=tester"
  assert_not_contains "$log" "docker build"
}

test_pubkey_copied_and_removed() {
  _setup
  assert_status 0 _build "$(_good_input)" --phase 1
  assert_eq "$(cat "$T/key.pub")" "$(cat "$T/pubkey.seen")" "pubkey in the out dir"
  [ ! -e "$T/out/.pubkey" ] || _fail ".pubkey was not removed"
  RUN_RC=5 assert_status 5 _build "$(_good_input)" --phase 1
  [ ! -e "$T/out/.pubkey" ] || _fail ".pubkey was not removed after a failure"
}

test_success_prints_paths_and_flash_hint() {
  _setup
  assert_status 0 _build "$(_good_input)" --phase 1
  assert_contains "$OUT" "$T/out/fp5-phase1-20261206-1200.boot.img"
  assert_contains "$OUT" "$T/out/fp5-phase1-20261206-1200.rootfs.img"
  assert_contains "$OUT" "./fp5 flash fp5-phase1-20261206-1200"
}

test_wifi_psk_on_line_3() {
  _setup
  assert_status 0 _build "$(_good_input)$(printf '\n%s\n' "$PSK")" --phase 1 --wifi-ssid "Home Net"
  assert_eq "$PSK" "$(sed -n 3p "$T/docker.stdin")" "line 3"
  assert_contains "$(cat "$T/docker.env")" "FP5_WIFI_SSID=Home Net"
  assert_not_contains "$(cat "$STUB_LOG")" "$PSK"
}

test_wifi_short_psk_rejected() {
  _setup
  assert_status 1 _build "$(_good_input)$(printf '\nshort\n')" --phase 1 --wifi-ssid Home
  assert_contains "$OUT" "8 to 63"
  assert_not_contains "$(cat "$STUB_LOG")" "docker run"
}

test_interrupt_stops_container() {
  _setup
  local pid rc=0 i=0 name
  _good_input > "$T/input"
  RUN_WAIT=1 ./fp5 build --phase 1 < "$T/input" > "$T/fp5.out" 2>&1 &
  pid=$!
  while [ ! -f "$T/running" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  [ -f "$T/running" ] || _fail "docker run did not start"
  [ -f "$T/out/.pubkey" ] || _fail ".pubkey missing while the build runs"
  kill -TERM "$pid"
  wait "$pid" || rc=$?
  assert_eq 130 "$rc" "exit code after the signal"
  name="$(sed -n 's/.*--name \(fp5-build-[0-9]*\) .*/\1/p' "$STUB_LOG")"
  [ -n "$name" ] || _fail "no container name in the log"
  assert_contains "$(cat "$STUB_LOG")" "docker kill --signal TERM $name"
  assert_contains "$(cat "$STUB_LOG")" "docker wait $name"
  assert_not_contains "$(cat "$T/fp5.out")" "Build done"
  [ ! -e "$T/out/.pubkey" ] || _fail ".pubkey was not removed after the signal"
}

test_ssid_with_line_break_rejected() {
  _setup
  assert_status 1 _build "$(_good_input)" --phase 1 --wifi-ssid "$(printf 'a\rb')"
  assert_contains "$OUT" "line breaks"
  assert_status 1 _build "$(_good_input)" --phase 1 --wifi-ssid "$(printf 'a\nb')"
  assert_status 1 _build "$(_good_input)" --phase 1 --wifi-ssid .hidden
  assert_status 1 _build "$(_good_input)" --phase 1 --wifi-ssid 123456789012345678901234567890123
  assert_not_contains "$(cat "$STUB_LOG")" "docker"
}

test_invalid_phase() {
  _setup
  assert_status 1 _build "$(_good_input)" --phase 4
  assert_contains "$OUT" "1, 2 or 3"
  assert_status 1 _build "$(_good_input)"
  assert_contains "$OUT" "--phase"
  assert_eq "" "$(cat "$STUB_LOG")"
}

test_unknown_option() {
  _setup
  assert_status 2 _build "$(_good_input)" --phase 1 --bogus
  assert_contains "$OUT" "Usage: ./fp5 build"
}

test_rebuild_builder_forces_build() {
  _setup
  assert_status 0 _build "$(_good_input)" --phase 1 --rebuild-builder
  assert_contains "$(cat "$STUB_LOG")" "docker build --platform linux/arm64 --label fp5.builder-hash=$INSPECT_OUT -t fp5-builder:latest -f $ROOT/builder/Dockerfile $ROOT/builder"
}

test_missing_builder_image_is_built() {
  _setup
  INSPECT_RC=1 assert_status 0 _build "$(_good_input)" --phase 1
  assert_contains "$(cat "$STUB_LOG")" "docker build --platform linux/arm64 --label fp5.builder-hash="
}

# _fake_builder: copies builder/build-image.sh next to a fake lib/image.sh
# whose functions log their arguments and what they read on fd 3.
_fake_builder() {
  mkdir -p "$T/b/lib" "$T/o"
  cp builder/build-image.sh "$T/b/"
  cat > "$T/b/lib/image.sh" <<'FAKE'
fp5_die() { echo "ERROR: $*" >&2; exit 1; }
_log() { echo "$*" >> "$T/calls"; }
_fd3() { local s=""; IFS= read -r -u 3 s; echo "$1 fd3=$s" >> "$T/calls"; }
build_rootfs() { _log "build_rootfs $*"; echo data > "$1/file"; }
setup_user() { _log "setup_user $*"; _fd3 setup_user; }
setup_wifi() { _log "setup_wifi $*"; [ -z "$2" ] || _fd3 setup_wifi; }
apply_phase() { _log "apply_phase $*"; }
finalize_rootfs() { _log "finalize_rootfs $*"; }
image_prefix() { echo "fp5-phase$1-test"; }
make_image_files() { _log "make_image_files $*"; _fd3 make_image_files; }
FAKE
  echo key > "$T/o/.pubkey"
  # build-image.sh runs on Linux and uses GNU 'rm --one-file-system'. macOS rm
  # does not know it, so the test drops the option there.
  if ! rm -rf --one-file-system "$T/none" 2> /dev/null; then
    printf '#!/bin/sh\nfor a; do shift; [ "$a" = --one-file-system ] || set -- "$@" "$a"; done\nexec /bin/rm "$@"\n' > "$T/bin/rm"
    chmod +x "$T/bin/rm"
  fi
  printf '#!/bin/sh\necho 0\n' > "$T/bin/id"
  chmod +x "$T/bin/id"
  export FP5_BUILD_OUT="$T/o" FP5_PHASE=2 FP5_KERNEL=6.12 FP5_USER=tester FP5_HOSTNAME=fp5 \
    FP5_LOCALE=C.UTF-8 FP5_TIMEZONE=UTC FP5_KEYMAP=us FP5_IMAGE_SIZE=4G FP5_WIFI_SSID=Home
}

test_build_image_order_and_fd3() {
  _fake_builder
  printf '%s\n%s\n%s\n' "$PASS" "$PW" "$PSK" > "$T/in"
  assert_status 0 bash -x "$T/b/build-image.sh" < "$T/in"
  assert_contains "$OUT" "Installed size: "
  assert_not_contains "$OUT" "$PASS"
  assert_not_contains "$OUT" "$PW"
  assert_not_contains "$OUT" "$PSK"
  local calls root
  calls="$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')"
  assert_eq "build_rootfs setup_user setup_user setup_wifi setup_wifi apply_phase finalize_rootfs make_image_files make_image_files " "$calls" "call order"
  assert_contains "$(cat "$T/calls")" "setup_user fd3=$PW"
  assert_contains "$(cat "$T/calls")" "setup_wifi fd3=$PSK"
  assert_contains "$(cat "$T/calls")" "make_image_files fd3=$PASS"
  root="$(awk '$1 == "build_rootfs" { print $2 }' "$T/calls")"
  assert_contains "$(cat "$T/calls")" "setup_user $root tester $T/o/.pubkey"
  assert_contains "$(cat "$T/calls")" "make_image_files $root $T/o fp5-phase2-test 4G"
  [ ! -e "$root" ] || _fail "rootfs temp dir was not removed"
}

test_build_image_needs_secrets() {
  _fake_builder
  printf '%s\n' "$PASS" > "$T/in"
  assert_status 1 bash "$T/b/build-image.sh" < "$T/in"
  assert_contains "$OUT" "line 2"
  [ ! -e "$T/calls" ] || _fail "functions were called without secrets"
}
