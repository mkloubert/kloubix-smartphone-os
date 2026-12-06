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

# fp5-builder: builds the Fairphone 5 Debian image (run with --privileged,
# --platform linux/arm64). Tag: fp5-builder:latest.
FROM debian:trixie

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      mmdebstrap cryptsetup-bin e2fsprogs mkbootimg android-sdk-libsparse-utils \
      gnupg curl ca-certificates openssl jq shellcheck nftables \
      initramfs-tools-core uuid-runtime zstd \
 && rm -rf /var/lib/apt/lists/*
