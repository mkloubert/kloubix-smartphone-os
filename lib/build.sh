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

# ./fp5 build: checks, secrets and the builder container (Bash 3.2 compatible).
# Secrets are kept in shell variables that are never exported. They go to
# docker only on stdin (printf is a shell builtin, so they never appear in argv).

FP5_MIN_FREE_KIB=$((20 * 1024 * 1024))

build_usage() {
  echo "Usage: ./fp5 build --phase <1|2|3> [--wifi-ssid <ssid>] [--rebuild-builder]" >&2
  exit 2
}

# check_free_space <dir>: at least 20 GB must be free (POSIX df, 4th column).
check_free_space() {
  local avail
  avail="$(df -Pk "$1" | tail -n 1 | awk '{ print $4 }')"
  case "$avail" in
    "" | *[!0-9]*) die "Cannot read the free space of '$1' (df -k)." ;;
  esac
  [ "$avail" -ge "$FP5_MIN_FREE_KIB" ] \
    || die "Only $((avail / 1024 / 1024)) GB free in '$1'. The build needs at least 20 GB."
}

# _read_hidden <prompt> <var>: reads one line without echo. A newline goes to
# stderr afterwards, because the typed newline is not shown.
_read_hidden() {
  local _v=""
  printf '%s: ' "$1" >&2
  IFS= read -rs _v || [ -n "$_v" ] || { echo >&2; die "No input received."; }
  echo >&2
  eval "$2=\$_v"
}

# _read_twice <name> <var>: reads a secret two times; it must have 8 or more
# characters and both entries must match.
_read_twice() {
  local _a="" _b=""
  _read_hidden "Enter the $1" _a
  [ "${#_a}" -ge 8 ] || die "The $1 must have at least 8 characters."
  _read_hidden "Repeat the $1" _b
  [ "$_a" = "$_b" ] || die "The two entries of the $1 do not match."
  eval "$2=\$_a"
}

# check_ssid <ssid>: 1 to 32 bytes, no '/', no line breaks and no leading '.'
# (the same rules as setup_wifi in the builder).
check_ssid() {
  local bytes
  case "$1" in
    */* | *$'\n'* | *$'\r'*) die "The Wi-Fi SSID must not contain '/' or line breaks." ;;
    .*) die "The Wi-Fi SSID must not start with '.'." ;;
  esac
  bytes="$(printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' ')"
  [ "$bytes" -le 32 ] || die "The Wi-Fi SSID must have 1 to 32 bytes."
}

# read_secrets <ssid>: sets build_pass, build_pw and build_psk (not exported).
# The PSK is only asked for when <ssid> is not empty.
read_secrets() {
  { set +x; } 2> /dev/null
  build_pass="" build_pw="" build_psk=""
  _read_twice "LUKS passphrase" build_pass
  _read_twice "user password" build_pw
  [ -n "$1" ] || return 0
  _read_hidden "Enter the Wi-Fi password (PSK) for '$1'" build_psk
  if [ "${#build_psk}" -eq 64 ]; then
    case "$build_psk" in
      *[!0-9a-fA-F]*) die "A Wi-Fi PSK with 64 characters must be hex only." ;;
    esac
  elif [ "${#build_psk}" -lt 8 ] || [ "${#build_psk}" -gt 63 ]; then
    die "The Wi-Fi PSK must have 8 to 63 characters (or 64 hex characters)."
  fi
}

# _build_stop: INT/TERM handler while the container runs. The first signal
# asks the container to stop (docker kill --signal TERM: tini sends it to the
# whole process group, so the cleanup traps in the builder close LUKS and
# unmount) and waits for it. A second signal kills the container at once.
_build_stop() {
  trap '_build_kill' INT TERM
  echo >&2
  echo "Stopping the build. Press Ctrl-C again to kill it at once." >&2
  docker kill --signal TERM "$build_container" > /dev/null 2>&1 || true
  docker wait "$build_container" > /dev/null 2>&1 || true
  exit 130
}

_build_kill() {
  trap '' INT TERM
  docker kill "$build_container" > /dev/null 2>&1 || true
  exit 130
}

cmd_build() {
  { set +x; } 2> /dev/null
  local phase="" ssid="" rebuild="" out before f name prefix=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --phase) [ $# -ge 2 ] || build_usage; phase="$2"; shift 2 ;;
      --wifi-ssid) [ $# -ge 2 ] || build_usage; ssid="$2"; shift 2 ;;
      --rebuild-builder) rebuild=force; shift ;;
      *) build_usage ;;
    esac
  done
  load_config
  [ -n "$phase" ] || die "--phase is missing. Usage: ./fp5 build --phase <1|2|3>"
  case "$phase" in
    1 | 2 | 3) ;;
    *) die "Phase '$phase' is not valid. Allowed: 1, 2 or 3" ;;
  esac
  [ -z "$ssid" ] || check_ssid "$ssid"

  require_cmd docker "Install and start Docker Desktop."
  docker info > /dev/null 2>&1 || die "Docker Desktop is not running. Please start it."
  mkdir -p "$FP5_OUT" || die "Cannot create the output folder '$FP5_OUT'."
  out="$(cd "$FP5_OUT" && pwd -P)" || die "Cannot open the output folder '$FP5_OUT'."
  check_free_space "$out"

  read_secrets "$ssid"
  ensure_image fp5-builder:latest Dockerfile "$rebuild"

  FP5_PHASE="$phase"
  FP5_WIFI_SSID="$ssid"
  export FP5_PHASE FP5_WIFI_SSID

  before="$(ls -A "$out")"
  build_pubkey="$out/.pubkey"
  build_container="fp5-build-$$"
  trap 'rm -f "$build_pubkey"' EXIT
  trap 'exit 130' INT TERM
  cp "$FP5_SSH_PUBKEY_FILE" "$build_pubkey" || die "Cannot copy the SSH public key to '$out'."

  info "Starting the build of phase $phase in Docker. This takes a while."
  # In the background, so that "wait" returns at once on Ctrl-C and the
  # trap can stop the container (bash runs traps only between commands).
  local rc=0 pid
  trap '_build_stop' INT TERM
  printf '%s\n%s\n%s\n' "$build_pass" "$build_pw" "$build_psk" \
    | docker run --rm -i --init --sig-proxy=false --name "$build_container" \
      --privileged --platform linux/arm64 \
      -v "$FP5_ROOT":/fp5:ro -v "$out":/out -e TINI_KILL_PROCESS_GROUP=1 \
      -e FP5_PHASE -e FP5_KERNEL -e FP5_USER -e FP5_HOSTNAME -e FP5_LOCALE \
      -e FP5_TIMEZONE -e FP5_KEYMAP -e FP5_IMAGE_SIZE -e FP5_WIFI_SSID \
      fp5-builder:latest /fp5/builder/build-image.sh &
  pid=$!
  build_pass="" build_pw="" build_psk=""
  unset build_pass build_pw build_psk
  wait "$pid" || rc=$?
  trap 'exit 130' INT TERM
  rm -f "$build_pubkey"
  [ "$rc" = 0 ] || { echo "ERROR: The build failed (exit code $rc)." >&2; exit "$rc"; }

  for f in "$out"/*.manifest; do
    [ -f "$f" ] || continue
    name="$(basename "$f")"
    case "
$before
" in *"
$name
"*) continue ;; esac
    prefix="${name%.manifest}"
  done
  [ -n "$prefix" ] || die "The build ended, but no new image was found in '$out'."
  info "Build done. Files:"
  echo "  $out/$prefix.boot.img"
  echo "  $out/$prefix.rootfs.img"
  echo "  $out/$prefix.manifest"
  info "Next step: ./fp5 flash $prefix"
}
