#!/bin/bash
# Sai do TWRP pro Android do tablet. O TWRP deixa o valid_boot do PARAM em 0 depois de um pedido de
# recovery, e entao o adb reboot de dentro dele volta pro TWRP: roda o limpa-param (o mesmo do
# ambiente/instalar.sh), confere o PARAM contra o backup do stock antes de reiniciar e espera o Android de
# verdade. O TWRP tambem responde sys.boot_completed=1, entao o boot so conta com ro.boot.lt02_kernel
# (3.4 ou 6.6, que o kernel do TWRP nao tem). A escrita no PARAM vai pro PROGRESSO-aogo.md. Era o fluxo feito a
# mao tres vezes em 24/10. tools/test-twrp-pro-android.sh.
# uso: tools/twrp-pro-android.sh   (SERIAL, padrao 4100dca096e1a000; ESPERA_S, padrao 400)
# Sai 0 com o Android no ar, 1 com o PARAM diferente do backup ou o boot sem fechar, 2 fora do TWRP.
set -u
L=$HOME/Arquivo/Android/lt02wifi
SERIAL=${SERIAL:-4100dca096e1a000}
ESPERA_S=${ESPERA_S:-400}
A=(adb -s "$SERIAL")
PROG=$L/PROGRESSO-aogo.md
LIMPA=$L/boot3/ferramentas/limpa-param
SOMAS=$L/backup-stock/particoes/SHA256SUMS
nota() { echo "$(date '+%m-%d %H:%M') $*" | tee -a "$PROG"; }
sh_() { timeout 20 "${A[@]}" shell "$1" 2>/dev/null | tr -d '\r'; }

[ "$("${A[@]}" get-state 2>/dev/null)" = recovery ] || { echo "fora do TWRP"; exit 2; }
bk=$(grep ' PARAM.img$' "$SOMAS" | cut -d' ' -f1)
[ -n "$bk" ] || { echo "sem o PARAM.img em $SOMAS"; exit 1; }
"${A[@]}" push "$LIMPA" /data/local/tmp/limpa-param > /dev/null || { echo "push do limpa-param falhou"; exit 1; }
sh_ 'chmod 755 /data/local/tmp/limpa-param'
antes=$(sh_ 'sha256sum /dev/block/mmcblk0p7' | cut -d' ' -f1)
saida=$(sh_ /data/local/tmp/limpa-param | tr '\n' ' ')
depois=$(sh_ 'sha256sum /dev/block/mmcblk0p7' | cut -d' ' -f1)
[ "$depois" = "$bk" ] && cmp=igual || cmp=DIFERENTE
nota "ESCRITA PARAM (se 0): limpa-param: $saida; sha antes $antes, depois $depois ($cmp ao backup)"
[ "$cmp" = igual ] || { echo "PARE: o PARAM nao bate com o backup do stock, nao reinicio"; exit 1; }

"${A[@]}" reboot
fim=$((SECONDS + ESPERA_S))
while [ $SECONDS -lt "$fim" ]; do
    k=$(sh_ 'getprop ro.boot.lt02_kernel')
    if [ -n "$k" ] && [ "$(sh_ 'getprop sys.boot_completed')" = 1 ]; then
        echo "Android no ar: kernel $k, $(sh_ 'uname -r')"
        exit 0
    fi
    sleep 5
done
echo "PARE: o Android nao fechou o boot em ${ESPERA_S} s (estado $("${A[@]}" get-state 2>&1))"
exit 1
