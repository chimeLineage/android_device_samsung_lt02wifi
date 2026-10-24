#!/bin/bash
# Roda o tools/layout (lt02wifi_layout) no tablet: em que layout o minigbm aloca cada tipo de buffer do
# Android (tiled so o que a GPU usa sozinha) e se recusa mapear um tiled pela CPU. Manda o binario do out/
# (m lt02wifi_layout), roda como root e devolve a saida dele: 0 tudo como esperado, 1 um caso errado, 2 erro
# antes. Nao mexe em nada do sistema (aloca e solta buffers de teste).
# O benchmark de GPU (m lt02wifi_hwbench) vai do mesmo jeito: adb push e /data/local/tmp/lt02wifi_hwbench, com o
# governor da CPU em performance pra DDR ficar em 533 MHz (ela segue a CPU).
# uso: tools/aparelho-layout.sh   (ANDROID_SERIAL, padrao 4100dca096e1a000; OUT, padrao o out da arvore)
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
OUT=${OUT:-$ROOT/out/target/product/lt02wifi}
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
B=$OUT/system/bin/lt02wifi_layout
[ -x "$B" ] || { echo "PARE: sem $B (m lt02wifi_layout)" >&2; exit 2; }
sh_() { timeout 60 adb shell "$1" | tr -d '\r'; }
[ "$(sh_ 'getprop ro.product.device')" = lt02wifi ] || { echo "PARE: o adb nao ve o lt02wifi ($ANDROID_SERIAL)" >&2; exit 2; }
[ "$(sh_ whoami)" = root ] || { echo "PARE: adb sem root" >&2; exit 2; }
[ "$(sh_ 'getprop ro.boot.lt02_kernel')" = 6.6 ] || { echo "PARE: o teste e do minigbm, no kernel 6.6" >&2; exit 2; }
adb push "$B" /data/local/tmp/lt02wifi_layout > /dev/null || exit 2
echo "gralloc.minigbm.so $(sh_ 'sha256sum /system/vendor/lib/hw/gralloc.minigbm.so' | cut -c1-12)"
saida=$(sh_ 'chmod 755 /data/local/tmp/lt02wifi_layout; /data/local/tmp/lt02wifi_layout 2>&1; echo "saida=$?"')
echo "$saida" | grep -v '^saida='
rc=$(echo "$saida" | sed -n 's/^saida=//p')
exit "${rc:-2}"
