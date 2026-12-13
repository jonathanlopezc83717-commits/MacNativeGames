#!/bin/bash
# Compila MTMR 0.28 con los parches de esta carpeta, lo firma con el certificado
# local fijo "MTMR Local Signing" (asi macOS conserva el permiso de Accesibilidad
# entre compilaciones) y lo instala en ~/Library/Application Support/MTMR/.
#
# Uso:  ./instalar_mtmr.sh            compila, instala y relanza
#       ./instalar_mtmr.sh --no-run   compila e instala sin relanzar
set -euo pipefail

AQUI="$(cd "$(dirname "$0")" && pwd)"
REPO="$HOME/Documents/GitHub/MTMR"
COMMIT="570cdb5"                      # Release 0.28
IDENTIDAD="MTMR Local Signing"
DESTINO="$HOME/Library/Application Support/MTMR/MTMR-parcheado.app"
TRABAJO="$(mktemp -d -t mtmr-build)"

security find-identity -p codesigning | grep -q "$IDENTIDAD" \
  || { echo "error: falta el certificado \"$IDENTIDAD\" en el llavero" >&2; exit 1; }

echo "1/4 codigo fuente $COMMIT -> $TRABAJO"
git -C "$REPO" archive "$COMMIT" | tar -x -C "$TRABAJO"

echo "2/4 aplicando parches"
for f in TouchBarController BasicView CustomButtonTouchBarItem ItemsParsing; do
  cp "$AQUI/$f-parcheado.swift" "$TRABAJO/MTMR/$f.swift"
done
for f in CPUBarItem GroupBarItem; do
  cp "$AQUI/$f-parcheado.swift" "$TRABAJO/MTMR/Widgets/$f.swift"
done
for f in ItemCatalog ItemInspectorView TouchBarPreviewView CustomizerView PresetDocument; do
  cp "$AQUI/$f-parcheado.swift" "$TRABAJO/MTMR/Customizer/$f.swift"
done

echo "3/4 compilando (Release)"
xcodebuild -project "$TRABAJO/MTMR.xcodeproj" -scheme MTMR -configuration Release \
  -derivedDataPath "$TRABAJO/dd" CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= \
  build > "$TRABAJO/build.log" 2>&1 \
  || { grep -E "error:" "$TRABAJO/build.log" | head -20; echo "fallo la compilacion: $TRABAJO/build.log" >&2; exit 1; }

echo "4/4 instalando y firmando"
osascript -e 'quit app id "Toxblh.MTMR"' 2>/dev/null || true
for _ in 1 2 3 4 5 6; do pgrep -x MTMR >/dev/null || break; sleep 1; done
RESPALDO="$AQUI/.build/MTMR-anterior.app"   # fuera de Application Support: no se confunde al abrir
if [ -d "$DESTINO" ]; then
  mkdir -p "$AQUI/.build" && rm -rf "$RESPALDO" && mv "$DESTINO" "$RESPALDO"
fi
ditto "$TRABAJO/dd/Build/Products/Release/MTMR.app" "$DESTINO"
codesign --force --deep -s "$IDENTIDAD" "$DESTINO"
codesign --verify --deep "$DESTINO"

if [ "${1:-}" != "--no-run" ]; then
  open "$DESTINO"
fi
rm -rf "$TRABAJO"
echo "listo: $DESTINO (la version previa quedo en .build/MTMR-anterior.app)"
