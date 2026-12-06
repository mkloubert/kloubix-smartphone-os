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

# Phase 3 hook: fp5-phase calls it as "bash phase3.sh <DIR>"
# (FP5_ROOT=<DIR>, FP5_WITH_SDK=1 with --with-sdk).
# Without the SDK there is nothing to do: the Flutter runtime libraries come
# from phase3.list. With the SDK it clones Flutter (stable) to ~/flutter of
# the user with UID 1000 and adds ~/flutter/bin to PATH in ~/.profile.
set -euo pipefail

dir="${1:?Usage: phase3.sh <DIR>}"
dir="${dir%/}"
# Test only: prefix for reading and writing files while <DIR> is "/", so the
# phone branch (runuser without chroot) can be tested without root.
fs="${FP5_TEST_FSROOT:-}$dir"

if [ "${FP5_WITH_SDK:-}" != 1 ]; then
  echo "fp5 phase 3: no Flutter SDK (use --with-sdk to install it)."
  exit 0
fi

entry="$(awk -F: '$3 == 1000 { print $1 ":" $6; exit }' "$fs/etc/passwd" 2> /dev/null)" || true
if [ -z "$entry" ]; then
  echo "ERROR: the Flutter SDK is installed for the user with UID 1000, but ${dir:-}/etc/passwd has no user with this UID." >&2
  echo "Create the user with UID 1000 (see FP5_USER) and run the phase again." >&2
  exit 1
fi
user="${entry%%:*}"
home="${entry#*:}"
home="${home%/}"
case "$home" in
  /?*) ;;
  *) echo "ERROR: the home folder of '$user' is not valid: '$home'." >&2; exit 1 ;;
esac

# as_user <cmd...>: runs a command as the user (with the user's HOME), in the
# target system.
as_user() {
  if [ -z "$dir" ]; then
    runuser -u "$user" -- env HOME="$home" "$@"
  else
    chroot "$dir" runuser -u "$user" -- env HOME="$home" "$@"
  fi
}

if [ -e "$fs$home/flutter" ]; then
  echo "fp5 phase 3: $home/flutter already exists, no new clone."
else
  echo "fp5 phase 3: cloning Flutter (stable) to $home/flutter ..."
  if ! as_user git -C "$home" clone --depth 1 -b stable https://github.com/flutter/flutter.git "$home/flutter"; then
    echo "ERROR: git clone of Flutter failed. Check the network and run the phase again." >&2
    exit 1
  fi
fi

# The literal $HOME and $PATH are meant: the shell expands them at login.
# shellcheck disable=SC2016
line='export PATH="$HOME/flutter/bin:$PATH"'
profile="$fs$home/.profile"
if ! grep -qxF "$line" "$profile" 2> /dev/null; then
  new=0
  [ -e "$profile" ] || new=1
  echo "$line" >> "$profile"
  # A new file must belong to the user, like the home folder.
  # (ls -n instead of chown --reference: the unit tests also run on macOS.)
  [ "$new" = 0 ] || chown "$(ls -nd "$fs$home" | awk '{print $3 ":" $4}')" "$profile"
fi
