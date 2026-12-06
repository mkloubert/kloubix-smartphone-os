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

# Tests for builder/lib/keyring.sh (verify_keyring). Needs gpg.

FIXTURE=builder/keys/mobian.gpg.fixture
PINS=builder/keys/fingerprints.txt
ARCHIVE_FPR=D569936C7E32F193CBAAEC48393F924A855FB27D

_need_gpg() {
  command -v gpg > /dev/null 2>&1 || skip "gpg not installed"
  export GNUPGHOME="$T/gnupg"
  mkdir -p -m 700 "$GNUPGHOME"
}

# _make_test_key <file>: generates a throwaway key and exports it to <file>.
_make_test_key() {
  gpg --batch --quiet --passphrase '' --quick-gen-key "fp5 test <test@example.invalid>" \
    default default never > /dev/null 2>&1 || _fail "gpg key generation failed"
  gpg --batch --export "test@example.invalid" > "$1"
}

test_pins_contain_archive_key_as_required() {
  local line
  line="$(grep -E "^$ARCHIVE_FPR" "$PINS")"
  assert_contains "$line" "required"
}

test_fixture_is_accepted() {
  _need_gpg
  . builder/lib/keyring.sh
  assert_status 0 verify_keyring "$FIXTURE" "$PINS"
}

test_self_made_key_is_rejected() {
  _need_gpg
  . builder/lib/keyring.sh
  _make_test_key "$T/test.gpg"
  assert_status 1 verify_keyring "$T/test.gpg" "$PINS"
  assert_contains "$OUT" "not pinned"
}

test_fixture_plus_unknown_key_is_rejected() {
  _need_gpg
  . builder/lib/keyring.sh
  _make_test_key "$T/test.gpg"
  cat "$FIXTURE" "$T/test.gpg" > "$T/mixed.gpg"
  assert_status 1 verify_keyring "$T/mixed.gpg" "$PINS"
  assert_contains "$OUT" "not pinned"
}

test_missing_archive_key_is_rejected() {
  _need_gpg
  . builder/lib/keyring.sh
  gpg --batch --quiet --import "$FIXTURE" 2> /dev/null
  gpg --batch --export 320660101B990C009FC0DC5AACB9BCCBED53C8BC > "$T/staging-only.gpg"
  assert_status 1 verify_keyring "$T/staging-only.gpg" "$PINS"
  assert_contains "$OUT" "$ARCHIVE_FPR"
}

test_garbage_file_is_rejected() {
  _need_gpg
  . builder/lib/keyring.sh
  echo "<html>not a key</html>" > "$T/bad.gpg"
  assert_status 1 verify_keyring "$T/bad.gpg" "$PINS"
  assert_status 1 verify_keyring "$T/missing.gpg" "$PINS"
}

test_pin_file_without_required_entry_is_rejected() {
  _need_gpg
  . builder/lib/keyring.sh
  grep -v required "$PINS" > "$T/pins.txt"
  cat "$PINS" | awk '/required/ {print $1}' >> "$T/pins.txt"
  assert_status 1 verify_keyring "$FIXTURE" "$T/pins.txt"
  assert_contains "$OUT" "required"
}
