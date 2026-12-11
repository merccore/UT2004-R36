#!/usr/bin/env bash
# UT2004-R36H - build cruzado AMD64 -> ARM64 (R36H/R36S, Mali-G31, OpenGL ES)
#
# Compila ESTE fork (contexto local, sem clonar o UT2004 de novo) usando
# Docker + Buildx. O binário gerado é AArch64; o container roda em AMD64.
#
# Uso:
#   ./build.sh [pasta-de-saida]     default: ./dist
#   BUILD_JOBS=4 ./build.sh         paralelismo do compilador cruzado
#   BUILDER_NAME=meu-builder ./build.sh
#
# Saída: <pasta-de-saida>/UT2004  (copiar para /roms2/ports/ no console)
set -euo pipefail

cd "$(dirname "$0")"

BUILD_JOBS="${BUILD_JOBS:-4}"
BUILDER_NAME="${BUILDER_NAME:-ut2004-r36h-builder}"
OUTPUT_DIRECTORY="${1:-$PWD/dist}"

die() { echo "ERRO: $*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 \
  || die "Docker não encontrado. Instale/inicie o Docker Desktop (ou o engine Docker) e tente de novo."

# No Windows (Git Bash/MSYS2), o buildx precisa de caminho estilo C:/...;
# no Linux/WSL, o caminho Unix é usado como está.
docker_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}

# A pasta de saída precisa ser nova/vazia (mesma regra do build_ut2004_r36h.ps1).
if [ -e "$OUTPUT_DIRECTORY" ] && [ -n "$(ls -A "$OUTPUT_DIRECTORY" 2>/dev/null)" ]; then
  die "Pasta de saída não vazia: $OUTPUT_DIRECTORY (apague-a ou passe outra pasta como argumento)"
fi
mkdir -p "$OUTPUT_DIRECTORY"

echo "=== UT2004 R36H - cross-build AMD64 -> ARM64 / GLES v8 (memory-optimized) ==="
docker version --format '{{.Server.Version}}' >/dev/null \
  || die "O daemon do Docker não respondeu. O Docker Desktop está aberto?"
docker buildx version >/dev/null || die "docker buildx não disponível."

if ! docker buildx inspect "$BUILDER_NAME" >/dev/null 2>&1; then
  echo "Criando builder Buildx '$BUILDER_NAME'..."
  docker buildx create --name "$BUILDER_NAME" --driver docker-container --use
fi
docker buildx use "$BUILDER_NAME"
docker buildx inspect --bootstrap >/dev/null

docker buildx build \
  --platform linux/amd64 \
  --builder "$BUILDER_NAME" \
  --build-arg "BUILD_JOBS=$BUILD_JOBS" \
  --progress plain \
  --output "type=local,dest=$(docker_path "$OUTPUT_DIRECTORY")" \
  --file Dockerfile .

PKG="$OUTPUT_DIRECTORY/UT2004"
# No Windows os arquivos exportados perdem o bit +x (NTFS), então aqui só
# conferimos a existência; no Linux o bit vem preservado do container.
[ -f "$PKG/System/ut2004-bin" ] || die "Executável não encontrado após o build: $PKG/System/ut2004-bin"

echo "BUILD CONCLUÍDO: $PKG"
echo "Atenção: o container foi compilado em AMD64, mas os executáveis gerados são ARM64."
echo "Copie a pasta UT2004 para /roms2/ports/. Teste Onslaught (ex.: ONS-Torlan) e compare o uso de RAM nos logs."
