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

test_unknown_command_exits_2() {
  assert_status 2 ./fp5 bogus
  assert_contains "$OUT" "Usage:"
}

test_help_lists_commands() {
  assert_status 0 ./fp5 help
  local c
  for c in help doctor build flash ssh flutter-deploy restore-android test; do
    assert_contains "$OUT" "$c"
  done
}

test_missing_config_message() {
  FP5_CONFIG="$T/none" assert_status 1 ./fp5 build
  assert_contains "$OUT" "cp config/fp5.conf.example fp5.conf"
}

test_kernel_validation() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_KERNEL=5.0\n' "$T/key.pub" > "$T/conf"
  FP5_CONFIG="$T/conf" assert_status 1 ./fp5 build
  assert_contains "$OUT" "6.12, 6.18, 7.3"
}

# Kernel 7.3 is the default: it is the only Mobian kernel with the speaker
# amplifiers (spec 2026-12-07-audio-speaker). 6.12 has a very slow display.
test_default_kernel_is_7_3() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\n' "$T/key.pub" > "$T/conf"
  # shellcheck disable=SC1091
  OUT="$(unset FP5_KERNEL; FP5_CONFIG="$T/conf"; export FP5_CONFIG; . lib/common.sh; load_config; echo "kernel=$FP5_KERNEL")"
  assert_contains "$OUT" "kernel=7.3"
  grep -q '^FP5_KERNEL=7.3$' config/fp5.conf.example || _fail "fp5.conf.example does not set FP5_KERNEL=7.3"
}

test_valid_config_reaches_command() {
  echo "ssh-ed25519 AAAA test@mac" > "$T/key.pub"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\n' "$T/key.pub" > "$T/conf"
  mkdir -p "$T/proj"
  FP5_CONFIG="$T/conf" assert_status 1 ./fp5 flutter-deploy "$T/proj"
  assert_contains "$OUT" "pubspec.yaml"
}

test_missing_user_and_pubkey() {
  printf 'FP5_SSH_PUBKEY_FILE=%s\n' "$T/nokey.pub" > "$T/conf"
  FP5_CONFIG="$T/conf" assert_status 1 ./fp5 build
  assert_contains "$OUT" "FP5_USER"
  echo "FP5_USER=tester" > "$T/conf"
  HOME="$T" FP5_CONFIG="$T/conf" assert_status 1 ./fp5 build
  assert_contains "$OUT" "$T/.ssh/id_ed25519.pub"
}

test_private_key_refused() {
  printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n-----END OPENSSH PRIVATE KEY-----\n' > "$T/id_ed25519"
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\n' "$T/id_ed25519" > "$T/conf"
  make_stub ssh 0
  FP5_CONFIG="$T/conf" assert_status 1 ./fp5 ssh
  assert_contains "$OUT" "private key"
  assert_contains "$OUT" ".pub"
  assert_not_contains "$OUT" "b3BlbnNzaC1rZXktdjEAAAAA"
}

test_non_ssh_key_file_refused() {
  echo "hello" > "$T/key.pub"
  make_stub ssh 0
  printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\n' "$T/key.pub" > "$T/conf"
  FP5_CONFIG="$T/conf" assert_status 1 ./fp5 ssh
  assert_contains "$OUT" "not an SSH public key"
}

test_public_keys_accepted() {
  local k
  make_stub ssh 0
  for k in "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI test@mac" "ecdsa-sha2-nistp256 AAAA x" \
    "sk-ssh-ed25519@openssh.com AAAA x"; do
    echo "$k" > "$T/key.pub"
    printf 'FP5_USER=tester\nFP5_SSH_PUBKEY_FILE=%s\nFP5_OUT=%s\n' "$T/key.pub" "$T/out" > "$T/conf"
    FP5_CONFIG="$T/conf" assert_status 0 ./fp5 ssh true
  done
}

test_confirm_word() {
  . lib/common.sh
  local rc=0
  echo FP5 | confirm_word x FP5 >/dev/null || rc=$?
  assert_eq 0 "$rc"
  rc=0
  echo fp5 | confirm_word x FP5 >/dev/null || rc=$?
  assert_eq 1 "$rc"
}

test_docs_commands_exist() {
  local help word words
  help="$(./fp5 help)"
  words="$(grep -o '\./fp5 [a-z][a-z-]*' docs/guide.md | awk '{print $2}' | sort -u)"
  [ -n "$words" ] || { echo "no ./fp5 commands found in docs/guide.md"; return 1; }
  for word in $words; do
    printf '%s\n' "$help" | grep -Eq "^  $word( |\$)" \
      || { echo "docs/guide.md uses './fp5 $word', which is not in './fp5 help'"; return 1; }
  done
  # Negative check: a word that only appears in the help text must not match.
  if printf '%s\n' "$help" | grep -Eq "^  show( |\$)"; then
    echo "command check is too loose: 'show' matched"
    return 1
  fi
}
