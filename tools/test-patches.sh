#!/bin/bash
# Testa o patches/aplicar.sh numa copia dos arquivos tocados, no HEAD de cada
# projeto: aplica, aplica de novo sem mudar nada, e para num patch que nao entra.
# uso: tools/test-patches.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }

# Arvore falsa: cada projeto vira um git novo com so os arquivos que os patches tocam
projetos=""
for d in "$DEV"/patches/*/; do
    if [ -f "$d/projeto" ]; then proj=$(cat "$d/projeto"); else proj=$(basename "$d" | tr _ /); fi
    projetos="$projetos $proj"
    # so os que ja existem no HEAD: arquivo novo de patch (--- /dev/null) nao tem o que copiar; o que o
    # patch apaga (+++ /dev/null) vem pelo --- a/
    arqs=$(for f in $(sed -n 's|^+++ b/||p; s|^--- a/||p' "$d"*.patch | sort -u); do
        git -C "$ROOT/$proj" cat-file -e "HEAD:$f" 2>/dev/null && echo "$f"; done)
    mkdir -p "$T/root/$proj"
    git -C "$ROOT/$proj" archive HEAD -- $arqs | tar -x -C "$T/root/$proj" || { falha "copiar $proj"; continue; }
    git -C "$T/root/$proj" init -q && git -C "$T/root/$proj" add -A &&
        git -C "$T/root/$proj" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm base || falha "commit base de $proj"
done

estado() { for p in $projetos; do git -C "$T/root/$p" diff; done | sha256sum; }

"$DEV/patches/aplicar.sh" "$T/root" > "$T/1.txt"; rc1=$?
s1=$(estado)
[ $rc1 -eq 0 ] && ! grep -qv '^ok ' "$T/1.txt" && [ "$s1" != "$(echo -n | sha256sum)" ] \
    && ok "aplica todos na arvore limpa" || { falha "primeira aplicacao (rc=$rc1)"; cat "$T/1.txt"; }

"$DEV/patches/aplicar.sh" "$T/root" > "$T/2.txt"; rc2=$?
[ $rc2 -eq 0 ] && ! grep -qv '^ja ' "$T/2.txt" && [ "$(estado)" = "$s1" ] \
    && ok "segunda vez nao muda nada" || { falha "segunda aplicacao (rc=$rc2)"; cat "$T/2.txt"; }

# Patch que nao entra: aplicar.sh tem que falhar e nao mexer na arvore
mkdir -p "$T/ruim/frameworks_native"
cp "$DEV/patches/aplicar.sh" "$T/ruim/"
primeiro=$(ls "$DEV"/patches/frameworks_native/*.patch | head -1)
alvo=$(sed -n 's|^+++ b/||p' "$primeiro" | head -1)
printf -- '--- a/%s\n+++ b/%s\n@@ -1,1 +1,1 @@\n-linha que nao existe\n+outra\n' "$alvo" "$alvo" > "$T/ruim/frameworks_native/0001-ruim.patch"
"$T/ruim/aplicar.sh" "$T/root" > "$T/3.txt"; rc3=$?
[ $rc3 -ne 0 ] && grep -q '^FALHA' "$T/3.txt" && [ "$(estado)" = "$s1" ] \
    && ok "patch que nao entra falha sem mexer" || { falha "patch ruim (rc=$rc3)"; cat "$T/3.txt"; }

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
