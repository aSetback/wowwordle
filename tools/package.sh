#!/usr/bin/env bash
# Builds GuildWordle-<version>.zip, ready to unzip into the AddOns folder.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(sed -n 's/^## Version: *//p' GuildWordle/GuildWordle.toc | tr -d '\r')
mkdir -p dist
rm -f "dist/GuildWordle-$version.zip"
zip -qr "dist/GuildWordle-$version.zip" GuildWordle
echo "dist/GuildWordle-$version.zip"
