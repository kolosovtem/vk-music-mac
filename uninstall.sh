#!/bin/bash
# Полное удаление «Музыка VK для Mac» вместе с настройками и входом в аккаунт.
pkill -x VKMusicMac 2>/dev/null || true
rm -rf "/Applications/Музыка VK.app" "$HOME/Applications/Музыка VK.app"
defaults delete kg.produmano.vkmusicmac 2>/dev/null || true
rm -rf "$HOME/Library/WebKit/kg.produmano.vkmusicmac" \
       "$HOME/Library/Caches/kg.produmano.vkmusicmac" \
       "$HOME/Library/HTTPStorages/kg.produmano.vkmusicmac"
echo "Удалено."
