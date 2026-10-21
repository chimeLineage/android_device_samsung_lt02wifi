#!/bin/bash
# Aplica os patches do lt02wifi na arvore do cm-14.1. Idempotente: patch ja
# aplicado e pulado, e um patch que nao entra nem sai limpo para tudo.
# O nome do diretorio diz o projeto: frameworks_native -> frameworks/native; um projeto com "_" no
# nome (external/drm_hwcomposer) tem o caminho num arquivo "projeto" dentro do diretorio.
# uso: patches/aplicar.sh [raiz do cm-14.1]
P=$(cd "$(dirname "$0")" && pwd)
ROOT=${1:-$(cd "$P/../../../.." && pwd)}
rc=0
for d in "$P"/*/; do
    if [ -f "$d/projeto" ]; then proj=$(cat "$d/projeto"); else proj=$(basename "$d" | tr _ /); fi
    alvo=$ROOT/$proj
    [ -d "$alvo" ] || { echo "FALHA $proj: $alvo nao existe"; rc=1; continue; }
    for p in "$d"*.patch; do
        [ -e "$p" ] || continue
        nome="$proj/$(basename "$p")"
        if git -C "$alvo" apply --reverse --check "$p" 2>/dev/null; then
            echo "ja    $nome"
        elif git -C "$alvo" apply --check "$p" 2>/dev/null; then
            git -C "$alvo" apply "$p" && echo "ok    $nome" || { echo "FALHA $nome"; rc=1; }
        else
            echo "FALHA $nome: nao aplica nem esta aplicado"; rc=1
        fi
    done
done
exit $rc
