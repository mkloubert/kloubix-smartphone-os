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

# fp5-flutter: builds Flutter Linux apps for arm64 (GTK3). It is based on
# fp5-builder, so the integration tests can also build a rootfs in it.
# Run with --platform linux/arm64. Tag: fp5-flutter:latest.
# Build arguments (set by ./fp5, see ensure_flutter_image in lib/flutter.sh):
#   FLUTTER_CHANNEL   git branch of the Flutter SDK (FP5_FLUTTER_CHANNEL)
#   FP5_BUILDER_HASH  hash of the base builder files; not used in a step,
#                     it is only here so that ./fp5 rebuilds this image
#                     when fp5-builder changes.
FROM fp5-builder:latest

ARG FLUTTER_CHANNEL=stable
ARG FP5_BUILDER_HASH=

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      git clang cmake ninja-build pkg-config libgtk-3-dev xz-utils unzip \
      liblzma-dev file \
 && rm -rf /var/lib/apt/lists/*

# The SDK belongs to root and the project in /app is a bind mount from the
# Mac with another owner: tell git that both are safe.
RUN git clone --depth 1 -b "${FLUTTER_CHANNEL}" https://github.com/flutter/flutter.git /opt/flutter \
 && git config --global --add safe.directory /opt/flutter \
 && git config --global --add safe.directory /app

ENV PATH=/opt/flutter/bin:$PATH

RUN flutter precache --linux \
 && flutter config --no-analytics \
 && flutter --version
