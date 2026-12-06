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

# Keyring checks for the builder (bash 5, runs in the fp5-builder container).

# verify_keyring <gpg-file> <fingerprints-file>
# Returns 0 only if every primary key in <gpg-file> is pinned in
# <fingerprints-file> and every pin marked "required" is present in the keyring.
verify_keyring() {
  local keyring="$1" pins="$2" home fprs pinned required fpr
  if [ ! -s "$keyring" ]; then
    echo "ERROR: keyring '$keyring' is missing or empty." >&2
    return 1
  fi
  if [ ! -f "$pins" ]; then
    echo "ERROR: fingerprint file '$pins' is missing." >&2
    return 1
  fi

  home="$(mktemp -d)"
  fprs="$(GNUPGHOME="$home" gpg --batch --show-keys --with-colons "$keyring" 2> /dev/null \
    | awk -F: '$1 == "pub" { want = 1; next }
               $1 == "fpr" && want { print toupper($10) }
               { want = 0 }')" || true
  rm -rf "$home"

  pinned="$(sed 's/#.*//' "$pins" | awk 'NF { print toupper($1) }')"
  required="$(sed 's/#.*//' "$pins" | awk 'NF >= 2 && $2 == "required" { print toupper($1) }')"

  if [ -z "$fprs" ]; then
    echo "ERROR: '$keyring' contains no OpenPGP keys." >&2
    return 1
  fi
  if [ -z "$required" ]; then
    echo "ERROR: '$pins' has no key marked 'required'." >&2
    return 1
  fi
  for fpr in $fprs; do
    if ! grep -qxF "$fpr" <<< "$pinned"; then
      echo "ERROR: key $fpr in '$keyring' is not pinned in '$pins'." >&2
      return 1
    fi
  done
  for fpr in $required; do
    if ! grep -qxF "$fpr" <<< "$fprs"; then
      echo "ERROR: required key $fpr is missing from '$keyring'." >&2
      return 1
    fi
  done
  return 0
}
