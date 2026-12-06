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

# Shared helper functions of the Mac CLI (Bash 3.2 compatible).

die() {
  echo "ERROR: $*" >&2
  exit 1
}

info() {
  echo "==> $*"
}

# confirm_word <prompt> <word>: reads one line from stdin. Returns 0 only on an exact match.
confirm_word() {
  local answer=""
  printf '%s ' "$1" >&2
  IFS= read -r answer || true
  [ "$answer" = "$2" ]
}

# require_cmd <cmd> <hint>
require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "'$1' was not found. $2"
}

# _sha256: SHA-256 of stdin (shasum on macOS, sha256sum on Linux).
_sha256() {
  if command -v shasum > /dev/null 2>&1; then
    shasum -a 256 | awk '{ print $1 }'
  else
    sha256sum | awk '{ print $1 }'
  fi
}

# builder_hash <dockerfile>: hash over builder/<dockerfile> and the files under
# builder/ that its COPY and ADD lines use (names and contents).
builder_hash() {
  local dir="$FP5_ROOT/builder" srcs f
  srcs="$(awk 'toupper($1) == "COPY" || toupper($1) == "ADD" {
      for (i = 2; i < NF; i++) if ($i !~ /^--/) print $i
    }' "$dir/$1")"
  {
    echo "$1"
    cat "$dir/$1"
    for f in $srcs; do
      [ -e "$dir/$f" ] || continue
      (cd "$dir" && find "$f" -type f | LC_ALL=C sort) | while IFS= read -r f; do
        echo "$f"
        cat "$dir/$f"
      done
    done
  } | _sha256
}

# ensure_image <tag> <dockerfile> [force] [NAME=VALUE...]: builds the image
# from builder/<dockerfile> if docker does not know it, if the builder files
# changed (label fp5.builder-hash), or always when the third argument is
# "force" (give "" to skip it). Each NAME=VALUE goes to docker build as
# --build-arg and is part of the hash, so a new value also rebuilds the image.
ensure_image() {
  local tag="$1" file="$2" force="${3:-}" hash="" have n
  shift 2
  [ $# -gt 0 ] && shift
  if [ -f "$FP5_ROOT/builder/$file" ]; then
    hash="$(builder_hash "$file")"
    [ $# -eq 0 ] || hash="$({ echo "$hash"; printf '%s\n' "$@"; } | _sha256)"
  fi
  # Turn each NAME=VALUE into "--build-arg NAME=VALUE" (Bash 3.2 safe).
  n=$#
  while [ "$n" -gt 0 ]; do
    set -- "$@" --build-arg "$1"
    shift
    n=$((n - 1))
  done
  if [ "$force" != force ] \
    && have="$(docker image inspect --format '{{ index .Config.Labels "fp5.builder-hash" }}' "$tag" 2> /dev/null)"; then
    # Without the Dockerfile there is nothing to compare: use the image.
    { [ -z "$hash" ] || [ "$have" = "$hash" ]; } && return 0
    info "The builder files changed. Rebuilding Docker image $tag ..."
  else
    [ -n "$hash" ] || die "builder/$file is missing, cannot build $tag."
    info "Building Docker image $tag ..."
  fi
  docker build --platform linux/arm64 --label "fp5.builder-hash=$hash" "$@" -t "$tag" \
    -f "$FP5_ROOT/builder/$file" "$FP5_ROOT/builder" \
    || die "docker build of $tag failed."
}

# _check_pubkey <file>: the file must hold an SSH public key, never a private key.
# Only the first line is read; its content is never printed.
_check_pubkey() {
  local first=""
  IFS= read -r first < "$1" || true
  case "$first" in
    -----BEGIN*)
      die "'$1' (FP5_SSH_PUBKEY_FILE) is a private key. Use the public key file (it ends in .pub), for example ~/.ssh/id_ed25519.pub" ;;
    ssh-* | ecdsa-* | sk-*) ;;
    *) die "'$1' (FP5_SSH_PUBKEY_FILE) is not an SSH public key. Its first line must start with ssh-, ecdsa- or sk-." ;;
  esac
}

# known_hosts_file: path of the tool's own known_hosts file ($FP5_OUT/known_hosts).
known_hosts_file() {
  printf '%s\n' "$FP5_OUT/known_hosts"
}

# ssh_opts: sets FP5_SSH_ARGS (array) and FP5_RSYNC_SSH (string for rsync -e)
# with the ssh options for the phone. All ssh calls to the phone use them.
# The tool keeps its own known_hosts file, because each new flash gives the
# phone new host keys; ./fp5 flash removes the old entry. Host key checking
# stays on (accept-new). Creates $FP5_OUT if needed.
ssh_opts() {
  local kh
  kh="$(known_hosts_file)"
  case "$kh" in
    *\"* | *\'*) die "FP5_OUT '$FP5_OUT' must not contain quote characters." ;;
  esac
  mkdir -p "$FP5_OUT" || die "Cannot create the folder '$FP5_OUT'."
  # The quotes inside the option value keep a path with spaces in one piece.
  FP5_SSH_ARGS=(-o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=\"$kh\"")
  FP5_RSYNC_SSH="ssh -o StrictHostKeyChecking=accept-new -o 'UserKnownHostsFile=\"$kh\"'"
}

# load_config: reads ${FP5_CONFIG:-./fp5.conf}, sets defaults, checks required values.
load_config() {
  local conf="${FP5_CONFIG:-./fp5.conf}" env_host="${FP5_HOST:-}"
  [ -f "$conf" ] || die "Config file '$conf' is missing. Create it with: cp config/fp5.conf.example fp5.conf"
  # shellcheck disable=SC1090
  . "$conf"
  # FP5_HOST from the environment wins (for example the phone's Wi-Fi address).
  [ -z "$env_host" ] || FP5_HOST="$env_host"

  : "${FP5_HOSTNAME:=fp5}"
  : "${FP5_SSH_PUBKEY_FILE:=~/.ssh/id_ed25519.pub}"
  : "${FP5_KERNEL:=6.18}"
  : "${FP5_IMAGE_SIZE:=6G}"
  : "${FP5_LOCALE:=de_DE.UTF-8}"
  : "${FP5_TIMEZONE:=Europe/Berlin}"
  : "${FP5_KEYMAP:=de}"
  : "${FP5_OUT:=./out}"
  : "${FP5_FLUTTER_CHANNEL:=stable}"
  : "${FP5_HOST:=10.66.0.1}"
  : "${FP5_VNC_LOCAL_PORT:=5901}"

  case "$FP5_SSH_PUBKEY_FILE" in
    "~") FP5_SSH_PUBKEY_FILE="$HOME" ;;
    "~/"*) FP5_SSH_PUBKEY_FILE="$HOME/${FP5_SSH_PUBKEY_FILE#"~/"}" ;;
  esac

  [ -n "${FP5_USER:-}" ] || die "FP5_USER is missing in '$conf' (user name on the phone)."
  case "$FP5_USER" in
    root | [!a-z_]* | *[!a-z0-9_-]*) die "FP5_USER '$FP5_USER' is not valid (allowed: lower-case letters, digits, _ and -; not root)." ;;
  esac
  [ -f "$FP5_SSH_PUBKEY_FILE" ] || die "SSH public key '$FP5_SSH_PUBKEY_FILE' (FP5_SSH_PUBKEY_FILE) does not exist."
  _check_pubkey "$FP5_SSH_PUBKEY_FILE"
  case "$FP5_KERNEL" in
    6.12 | 6.18 | 7.3) ;;
    *) die "FP5_KERNEL '$FP5_KERNEL' is not valid. Allowed: 6.12, 6.18, 7.3" ;;
  esac
  export FP5_USER FP5_HOSTNAME FP5_SSH_PUBKEY_FILE FP5_KERNEL FP5_IMAGE_SIZE \
    FP5_LOCALE FP5_TIMEZONE FP5_KEYMAP FP5_OUT FP5_FLUTTER_CHANNEL FP5_HOST FP5_VNC_LOCAL_PORT
}
