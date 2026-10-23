#!/bin/bash
# Roda o tools/hwbitmap (lt02wifi_hwbitmap) no tablet: o bitmap de hardware subido num contexto EGL tem
# que aparecer em outro, o caminho dos icones do launcher no Mesa do kernel 6.6. Manda o binario do out/
# (m lt02wifi_hwbitmap), roda como root e devolve a saida dele: 0 ok, 1 pixels errados, 2 erro antes da
# comparacao. Nao mexe em nada do sistema.
# uso: tools/aparelho-hwbitmap.sh   (ANDROID_SERIAL, padrao 4100dca096e1a000; OUT, padrao o out da arvore)
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
OUT=${OUT:-$ROOT/out/target/product/lt02wifi}
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
B=$OUT/system/bin/lt02wifi_hwbitmap
[ -x "$B" ] || { echo "PARE: sem $B (m lt02wifi_hwbitmap)" >&2; exit 2; }
sh_() { timeout 60 adb shell "$1" | tr -d '\r'; }
[ "$(sh_ 'getprop ro.product.device')" = lt02wifi ] || { echo "PARE: o adb nao ve o lt02wifi ($ANDROID_SERIAL)" >&2; exit 2; }
[ "$(sh_ whoami)" = root ] || { echo "PARE: adb sem root" >&2; exit 2; }
[ "$(sh_ 'getprop ro.boot.lt02_kernel')" = 6.6 ] || { echo "PARE: o teste e do Mesa, no kernel 6.6" >&2; exit 2; }
adb push "$B" /data/local/tmp/lt02wifi_hwbitmap > /dev/null || exit 2
echo "gallium_dri.so $(sh_ 'sha256sum /system/vendor/lib/dri/gallium_dri.so' | cut -c1-12)"
saida=$(sh_ 'chmod 755 /data/local/tmp/lt02wifi_hwbitmap; /data/local/tmp/lt02wifi_hwbitmap 2>&1; echo "saida=$?"')
echo "$saida" | grep -v '^saida='
rc=$(echo "$saida" | sed -n 's/^saida=//p')
exit "${rc:-2}"
