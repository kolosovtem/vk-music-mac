#!/bin/bash
# Установка одной командой:
# curl -fsSL https://raw.githubusercontent.com/kolosovtem/vk-music-mac/main/install.sh | bash
set -e
REPO="kolosovtem/vk-music-mac"
TMP="$(mktemp -d)"
echo "Скачиваю ${REPO}..."
curl -fsSL "https://codeload.github.com/${REPO}/zip/refs/heads/main" -o "$TMP/src.zip"
unzip -q "$TMP/src.zip" -d "$TMP"
bash "$TMP"/vk-music-mac-main/build.sh
# Счётчик скачиваний: анонимно прибавляет 1, никаких данных не передаёт
curl -fsS -m 5 "https://abacus.jasoncameron.dev/hit/kolosovtem/vk-music-mac" >/dev/null 2>&1 || true
rm -rf "$TMP"
