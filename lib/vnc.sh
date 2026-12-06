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

# ./fp5 vnc: shows the phone screen on the Mac. It opens an SSH tunnel to
# wayvnc (127.0.0.1:5900 on the phone) and starts wayvnc with "desk vnc on".
# Ctrl-C closes the tunnel and runs "desk vnc off" (Bash 3.2 compatible).
# Uses phone_ssh from lib/flutter.sh.

_VNC_PID=""
_VNC_CLEANED=""
_VNC_STARTED=""

# _vnc_cleanup: closes the tunnel and stops wayvnc. Runs only once.
# Errors are ignored.
_vnc_cleanup() {
  [ -z "$_VNC_CLEANED" ] || return 0
  _VNC_CLEANED=1
  if [ -n "$_VNC_PID" ]; then
    kill "$_VNC_PID" > /dev/null 2>&1 || true
    wait "$_VNC_PID" > /dev/null 2>&1 || true
  fi
  if [ -n "$_VNC_STARTED" ]; then
    PHONE_SSH_OPTS="-o ConnectTimeout=5" phone_ssh desk vnc off < /dev/null > /dev/null 2>&1 || true
  fi
}

cmd_vnc() {
  local open_it=1 port i
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-open) open_it="" ;;
      *)
        echo "Usage: ./fp5 vnc [--no-open]" >&2
        exit 2
        ;;
    esac
    shift
  done
  load_config
  port="$FP5_VNC_LOCAL_PORT"
  case "$port" in
    "" | *[!0-9]*) die "FP5_VNC_LOCAL_PORT '$port' is not valid. Use a number from 1024 to 65535." ;;
  esac
  { [ "$port" -ge 1024 ] && [ "$port" -le 65535 ]; } \
    || die "FP5_VNC_LOCAL_PORT '$port' is not valid. Use a number from 1024 to 65535."
  require_cmd ssh "Install an SSH client."

  trap '_vnc_cleanup; exit 130' INT
  trap '_vnc_cleanup; exit 143' TERM
  trap '_vnc_cleanup' EXIT

  # The Mac side is bound to 127.0.0.1 on purpose (GatewayPorts must not matter).
  ssh_opts
  ssh "${FP5_SSH_ARGS[@]}" -o ExitOnForwardFailure=yes \
    -o ServerAliveInterval=5 -o ServerAliveCountMax=3 \
    -N -L "127.0.0.1:${port}:127.0.0.1:5900" "$FP5_USER@$FP5_HOST" < /dev/null &
  _VNC_PID=$!
  for i in 1 2; do
    sleep "${FP5_VNC_PROBE_WAIT:-1}"
    kill -0 "$_VNC_PID" 2> /dev/null \
      || { _VNC_PID=""; die "The SSH tunnel did not start. Is port $port already in use?"; }
  done

  info "Starting wayvnc on the phone ..."
  _VNC_STARTED=1
  phone_ssh desk vnc on < /dev/null || exit 1

  if [ -n "$open_it" ] && [ "$(uname)" = Darwin ]; then
    open "vnc://127.0.0.1:$port"
  else
    echo "Connect your VNC viewer to 127.0.0.1:$port"
  fi
  echo "Press Ctrl-C to stop."
  wait "$_VNC_PID" || true
  die "The SSH tunnel stopped."
}
