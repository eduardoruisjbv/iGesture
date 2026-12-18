#!/bin/bash
# Envia todos os ramos do iGesture para o GitHub, com o login já salvo neste Mac.
cd "$(dirname "$0")" || exit 1
mkdir -p DerivedData
export GIT_TERMINAL_PROMPT=0
{
  date
  if git push -u origin --all; then echo "SYNC_OK"; else
    echo "SYNC_FALHOU"
    command -v gh || ls /opt/homebrew/bin/gh /usr/local/bin/gh 2>/dev/null
    ls -d "/Applications/GitHub Desktop.app" 2>/dev/null
    git config --get-all credential.helper
  fi
} 2>&1 | tee DerivedData/ultimo-sync.log
