#!/bin/bash
# Testa a lógica, compila e instala o iGesture em ~/Applications. Só é preciso rodar de novo quando o código mudar.
cd "$(dirname "$0")" || exit 1
mkdir -p DerivedData
LOG="DerivedData/ultimo-build.log"
# Compila fora de Documents, para o iCloud não ficar enviando arquivos temporários.
OUT="$HOME/Library/Caches/iGesture-build"
mkdir -p "$OUT"
# Uma trava de mais de 10 minutos sobrou de uma execução interrompida.
find "$OUT/lock" -maxdepth 0 -mmin +10 -exec rmdir {} \; 2>/dev/null
mkdir "$OUT/lock" 2>/dev/null || { echo "O instalador já está rodando em outra janela."; exit 1; }
trap 'rmdir "$OUT/lock"' EXIT
: > "$LOG"
fail() { echo; echo "PAROU: $1"; echo "Detalhes em $LOG"; exit 1; }

echo "1/3 Testando a lógica dos gestos..."
xcrun swiftc -swift-version 5 -module-cache-path "$OUT/ModuleCache.noindex" \
  iGesture/HandLandmark.swift iGesture/GestureEngine.swift iGesture/CameraSelector.swift \
  iGesture/DisplayMap.swift iGesture/TargetTest.swift \
  iGesture/SessionRecorder.swift Checks/main.swift -o "$OUT/GestureCheck" >> "$LOG" 2>&1 \
  || { tail -20 "$LOG"; fail "a lógica não compilou"; }
"$OUT/GestureCheck" >> "$LOG" 2>&1 || { tail -30 "$LOG"; fail "um teste falhou"; }

# Com um certificado da Apple, a permissão de Acessibilidade sobrevive às recompilações.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
[ -n "$ID" ] && echo "    Assinatura: Apple Development" || { ID="-"; echo "    Assinatura: local"; }

echo "2/3 Compilando o app..."
build() {
  xcodebuild -project iGesture.xcodeproj -scheme iGesture -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$OUT" \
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
# Troca o app inteiro e avisa o macOS, para o ícone novo aparecer na hora.
rm -rf "$APP"
ditto "$OUT/Build/Products/Release/iGesture.app" "$APP" >> "$LOG" 2>&1 || fail "não consegui instalar o app"
codesign --verify --deep "$APP" >> "$LOG" 2>&1 || fail "a assinatura do app instalado não confere"
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
open "$APP" || fail "o app não abriu"
echo "BUILD_OK" | tee -a "$LOG"
# Prévia do ícone, para conferir como o macOS o desenha.
ICT="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
for R in Default Dark TintedLight; do
  "$ICT" AppIcon.icon --export-image --output-file "DerivedData/icone-$R.png" --platform macOS \
    --rendition "$R" --width 512 --height 512 --scale 1 >> "$LOG" 2>&1
done
if [ "$ID" = "-" ]; then
  echo
  echo "Se a Acessibilidade aparecer ligada e mesmo assim não funcionar, remova o iGesture"
  echo "da lista com o botão de menos e autorize de novo. Isso ocorre após recompilar."
fi
