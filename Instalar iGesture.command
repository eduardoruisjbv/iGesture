#!/bin/bash
# Testa a lógica, compila e instala o iGesture em ~/Applications. Só é preciso rodar de novo quando o código mudar.
cd "$(dirname "$0")" || exit 1
mkdir -p DerivedData
LOG="DerivedData/ultimo-build.log"
: > "$LOG"
fail() { echo; echo "PAROU: $1"; echo "Detalhes em $LOG"; exit 1; }

echo "1/3 Testando a lógica dos gestos..."
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/DerivedData/ModuleCache.noindex" \
  iGesture/HandLandmark.swift iGesture/GestureEngine.swift iGesture/CameraSelector.swift \
  iGesture/DisplayMap.swift iGesture/TargetTest.swift \
  iGesture/SessionRecorder.swift Checks/main.swift -o DerivedData/GestureCheck >> "$LOG" 2>&1 \
  || { tail -20 "$LOG"; fail "a lógica não compilou"; }
DerivedData/GestureCheck >> "$LOG" 2>&1 || { tail -30 "$LOG"; fail "um teste falhou"; }

# Com um certificado da Apple, a permissão de Acessibilidade sobrevive às recompilações.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
[ -n "$ID" ] && echo "    Assinatura: Apple Development" || { ID="-"; echo "    Assinatura: local"; }

echo "2/3 Compilando o app..."
build() {
  xcodebuild -project iGesture.xcodeproj -scheme iGesture -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/DerivedData" \
    CODE_SIGN_IDENTITY="$1" build >> "$LOG" 2>&1
}
if ! build "$ID"; then
  if [ "$ID" != "-" ]; then echo "    Tentando de novo com assinatura local..."; ID="-"; fi
  build "-" || { grep -E "error:" "$LOG" | sort -u | head -20; fail "o app não compilou"; }
fi

echo "3/3 Instalando em ~/Applications..."
osascript -e 'tell application id "local.iGesture" to quit' >/dev/null 2>&1
sleep 1
APP="$HOME/Applications/iGesture.app"
mkdir -p "$HOME/Applications"
ditto "DerivedData/Build/Products/Release/iGesture.app" "$APP" >> "$LOG" 2>&1 || fail "não consegui instalar o app"
codesign --verify --deep "$APP" >> "$LOG" 2>&1 || fail "a assinatura do app instalado não confere"
open "$APP" || fail "o app não abriu"
echo "BUILD_OK" | tee -a "$LOG"
if [ "$ID" = "-" ]; then
  echo
  echo "Se a Acessibilidade aparecer ligada e mesmo assim não funcionar, remova o iGesture"
  echo "da lista com o botão de menos e autorize de novo. Isso ocorre após recompilar."
fi
