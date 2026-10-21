#!/bin/bash
# Testa o configs/kernel66/kernel66-fbcon.sh num sysfs falso: solta o vtconsole do fbcon (qualquer
# numero), nao mexe no dummy, e sem fbcon falha sem escrever nada.
# uso: tools/test-kernel66-fbcon.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
S=$DEV/configs/kernel66/kernel66-fbcon.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }
mkdir -p "$T/bin"; printf '#!/bin/sh\nexit 0\n' > "$T/bin/log"; chmod +x "$T/bin/log"
vt() { mkdir -p "$1/$2"; echo "$3" > "$1/$2/name"; echo 1 > "$1/$2/bind"; }
roda() { PATH=$T/bin:$PATH SYSFS=$1 sh "$S" > /dev/null 2>&1; }

vt "$T/a" vtcon0 "(S) dummy device"; vt "$T/a" vtcon1 "(M) frame buffer device"
roda "$T/a" && [ "$(cat "$T/a/vtcon1/bind")" = 0 ] && [ "$(cat "$T/a/vtcon0/bind")" = 1 ] \
    && ok "fbcon no vtcon1 solto, dummy intocado" || falha "vtcon1=$(cat "$T/a/vtcon1/bind") vtcon0=$(cat "$T/a/vtcon0/bind")"

vt "$T/b" vtcon0 "(M) frame buffer device"
roda "$T/b" && [ "$(cat "$T/b/vtcon0/bind")" = 0 ] && ok "fbcon no vtcon0 solto" || falha "fbcon no vtcon0"

vt "$T/c" vtcon0 "(S) dummy device"
if roda "$T/c"; then falha "sem fbcon saiu com 0"; elif [ "$(cat "$T/c/vtcon0/bind")" != 1 ]; then falha "sem fbcon mexeu no dummy"; else ok "sem fbcon: falha sem escrever"; fi

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
