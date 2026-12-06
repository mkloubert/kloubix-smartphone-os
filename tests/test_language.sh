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

# Checks for language (simple English) and licence headers in own files.

# _own_files: lists own text files. Skips fixtures, .keep files and binary files.
_own_files() {
  local f
  { echo fp5; find lib tests device builder config examples -type f; echo .gitignore; } \
    | while IFS= read -r f; do
      case "$f" in *.fixture | */.keep) continue ;; esac
      # Files that flutter makes in the demo app (ignored by its .gitignore).
      case "$f" in
        examples/*/linux/* | examples/*/build/* | examples/*/.dart_tool/* | examples/*/.metadata \
          | examples/*/pubspec.lock | examples/*/.flutter-plugins* | examples/*/.idea/* | examples/*.iml \
          | examples/*.md) continue ;;
      esac
      grep -Iq . "$f" 2> /dev/null && echo "$f"
    done
}

test_no_german_umlauts() {
  local hits
  # UTF-8 bytes of the umlauts and the sharp s (portable: no grep -P needed).
  local pat=$'\xc3[\x84\x96\x9c\xa4\xb6\xbc\x9f]'
  hits="$(_own_files | LC_ALL=C xargs grep -l "$pat" 2> /dev/null)" || true
  assert_eq "" "$hits" "files with German umlauts"
}

test_all_files_have_licence_header() {
  local missing="" f n=0
  while IFS= read -r f; do
    n=$((n + 1))
    grep -q "GNU Affero General Public License" "$f" || missing="$missing $f"
  done < <(_own_files)
  [ "$n" -gt 20 ] || _fail "found only $n files, the file list looks wrong"
  assert_eq "" "$missing" "files without the licence header"
}
