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

test_no_bash4_constructs() {
  local hits
  hits="$(grep -nE 'declare +-A|mapfile|readarray|\$\{[A-Za-z_0-9]+(,,|\^\^)|\|&|&>>|coproc' fp5 lib/*.sh)" || true
  assert_eq "" "$hits" "Bash 4 constructs found"
}
