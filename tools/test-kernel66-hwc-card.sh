#!/bin/bash
# Testa o configs/kernel66/kernel66-hwc-card.sh num sysfs falso: escolhe o card do simple-framebuffer
# com o etnaviv antes ou depois dele, ignora os conectores (card1-Unknown-1), prefere o pxa988-lcd
# ao simpledrm em qualquer ordem, e sem nenhum dos dois falha sem setar nada.
# uso: tools/test-kernel66-hwc-card.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
S=$DEV/configs/kernel66/kernel66-hwc-card.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$@" >> "%s/props"\n' "$T" > "$T/bin/setprop"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/log"
chmod +x "$T/bin/setprop" "$T/bin/log"
card() {  # card <sysfs> <nome> <driver>
    mkdir -p "$1/$2/device" "$1/drivers/$3"
    ln -s "$1/drivers/$3" "$1/$2/device/driver"
}
roda() { rm -f "$T/props"; PATH=$T/bin:$PATH SYSFS=$1 SETPROP=setprop sh "$S" > /dev/null 2>&1; }

card "$T/a" card0 etnaviv; card "$T/a" card1 simple-framebuffer; card "$T/a" card1-Unknown-1 x
roda "$T/a" && [ "$(cat "$T/props")" = "hwc.drm.device /dev/dri/card1" ] \
    && ok "etnaviv no card0: card1" || falha "etnaviv no card0: $(cat "$T/props" 2>&1)"

card "$T/b" card0 simple-framebuffer; card "$T/b" card1 etnaviv
roda "$T/b" && [ "$(cat "$T/props")" = "hwc.drm.device /dev/dri/card0" ] \
    && ok "simpledrm no card0: card0" || falha "simpledrm no card0: $(cat "$T/props" 2>&1)"

card "$T/c" card0 etnaviv
if roda "$T/c"; then falha "sem simpledrm saiu com 0"; elif [ -e "$T/props" ]; then falha "sem simpledrm setou prop"; else ok "sem simpledrm: falha sem setar"; fi

card "$T/d" card0 simple-framebuffer; card "$T/d" card1 etnaviv; card "$T/d" card2 pxa988-lcd
roda "$T/d" && [ "$(cat "$T/props")" = "hwc.drm.device /dev/dri/card2" ] \
    && ok "pxa988-lcd depois do simpledrm: card2" || falha "pxa988-lcd depois: $(cat "$T/props" 2>&1)"

card "$T/e" card0 pxa988-lcd; card "$T/e" card1 etnaviv; card "$T/e" card2 simple-framebuffer
roda "$T/e" && [ "$(cat "$T/props")" = "hwc.drm.device /dev/dri/card0" ] \
    && ok "pxa988-lcd antes do simpledrm: card0" || falha "pxa988-lcd antes: $(cat "$T/props" 2>&1)"

card "$T/f" card0 etnaviv; card "$T/f" card1 pxa988-lcd
roda "$T/f" && [ "$(cat "$T/props")" = "hwc.drm.device /dev/dri/card1" ] \
    && ok "so pxa988-lcd: card1" || falha "so pxa988-lcd: $(cat "$T/props" 2>&1)"

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
