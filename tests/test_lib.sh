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

test_make_stub_logs_args_and_stdin() {
  make_stub foo 3 "hello"
  assert_status 3 foo a b <<< "input"
  assert_eq "hello" "$OUT"
  assert_eq "foo a b" "$(cat "$STUB_LOG")"
  assert_eq "input" "$(cat "$STUB_LOG.foo.stdin")"
}

test_make_stub_stdin_sources() {
  make_stub bar
  # Character device (like a terminal): it is not read, the call returns
  assert_status 0 bar x </dev/null
  assert_eq "bar x" "$(cat "$STUB_LOG")"
  [ ! -s "$STUB_LOG.bar.stdin" ] || _fail "stdin from /dev/null should be empty"
  # Pipe: the content is recorded
  echo piped | bar z
  assert_eq "piped" "$(cat "$STUB_LOG.bar.stdin")"
}
