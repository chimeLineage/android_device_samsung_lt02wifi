#!/bin/bash
# Estressa o Wi-Fi do tablet no kernel 6.6 e conta as travadas do firmware do SD8787 (timeout de comando e
# reset do cartao), sempre com a mesma carga, pra comparar firmware, driver e power save. Cada ciclo: espera
# associar, rajada de 100 pings ao gateway (o mwifiex abre o BA: ADDBA, cmd 0xce), 40 s parado (o PS dorme
# e o AP derruba o BA), outra rajada, e o Wi-Fi desligado e religado (svc wifi), que reassocia (deauth 0x24,
# WMM_GET_STATUS 0x71). Foram esses os comandos que o firmware deixou sem resposta em 23 e 24/10. Nao e o
# iw dev wlan0 disconnect: o wpa_supplicant e o dono da conexao (SOCKET_OWNER) e o cfg80211 recusa com EPERM;
# ate 24/10 01:50 o script engolia essa falha e as rodadas quase nao reassociavam (a coluna associacoes
# conta as de verdade). PS=on ou off forca o power save depois do DHCP de cada associacao (o framework do
# lt02wifi o tira com a tela acesa). O WifiSelfRecovery desiste depois de 2 reinicios por hora: quando o
# Wi-Fi fica desligado, ou nao associa em 90 s, o ciclo religa (svc wifi) e anota.
# Depois de um reset do cartao toda associacao trava de novo (13 de 13 ciclos com o p47, 23/10): pra comparar
# firmware ou driver, cada braco comeca de um boot limpo com ATE_TRAVAR=1, que para no ciclo da primeira
# travada e poe no resumo quantos minutos levou.
# Saidas em <saidas>/<data>-<rotulo>/: dmesg.txt (o dmesg -w da rodada inteira), ciclos.csv, resumo.txt
# (tools/wifi_travadas.py desde o inicio da rodada) e progresso.log (tail -f). Precisa do tablet no Android
# do kernel 6.6 com adb root e uma rede salva no alcance; nao mexe em mais nada.
# uso: tools/aparelho-wifi-estresse.sh <minutos> <rotulo>   (SAIDAS=<dir>, padrao saidas/wifi66/estresse
#      do lt02wifi; ATE_TRAVAR=1 para na primeira travada; PS=on|off|deixa, padrao deixa; ANDROID_SERIAL,
#      padrao 4100dca096e1a000). Uma falha do ciclo (o power save ou o Wi-Fi que nao obedece) vai pro
#      progresso.log e pra saida de erro com ERRO.
set -eu
AQUI=$(cd "$(dirname "$0")" && pwd)
MINUTOS=${1:?uso: $0 <minutos> <rotulo>}
ROTULO=${2:?uso: $0 <minutos> <rotulo>}
case "$MINUTOS" in '' | *[!0-9]*) echo "minutos e um inteiro" >&2; exit 2 ;; esac
case "$ROTULO" in *[!A-Za-z0-9._-]*) echo "rotulo so com letras, numeros, . _ -" >&2; exit 2 ;; esac
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
SAIDAS=${SAIDAS:-$HOME/Arquivo/Android/lt02wifi/saidas/wifi66/estresse}
ATE_TRAVAR=${ATE_TRAVAR:-0}
case "$ATE_TRAVAR" in 0 | 1) ;; *) echo "ATE_TRAVAR e 0 ou 1" >&2; exit 2 ;; esac
PS=${PS:-deixa}
case "$PS" in on | off | deixa) ;; *) echo "PS e on, off ou deixa" >&2; exit 2 ;; esac
sh_() { timeout 120 adb shell "$1" | tr -d '\r'; }

[ "$(sh_ 'getprop ro.product.device')" = lt02wifi ] || { echo "PARE: o adb nao ve o lt02wifi ($ANDROID_SERIAL)" >&2; exit 2; }
[ "$(sh_ whoami)" = root ] || { echo "PARE: adb sem root" >&2; exit 2; }
[ "$(sh_ 'getprop ro.boot.lt02_kernel')" = 6.6 ] || { echo "PARE: o tablet nao esta no kernel 6.6" >&2; exit 2; }
D="$SAIDAS/$(date +%Y%m%d-%H%M)-$ROTULO"
mkdir -p "$D"
P=$D/progresso.log
echo "acompanhe: tail -f $P"

T0=$(sh_ 'cut -d" " -f1 /proc/uptime')
adb shell dmesg -w > "$D/dmesg.txt" 2>&1 &
DPID=$!
trap 'kill $DPID 2>/dev/null || true' EXIT
echo "ciclo,hora,religou,associou_s,perda1_pct,perda2_pct,travadas,associacoes" > "$D/ciclos.csv"

# o settings wifi_on fica 1 depois que o WifiSelfRecovery desiste; o dumpsys diz o estado de verdade
ligado() { sh_ 'dumpsys wifi 2>/dev/null | grep -m1 "^Wi-Fi is"' | grep -q enabled; }
conta() { python3 -I "$AQUI/wifi_travadas.py" "$D/dmesg.txt" "$T0"; }
erro_ciclo() { echo "$(date +%H:%M:%S) ERRO ciclo $ciclo: $*" | tee -a "$P" >&2; }
perda() {  # perda <gateway>: % de perda de 100 pings a 50 ms
    sh_ "ping -q -c 100 -i 0.05 -W 1 $1" | sed -n 's/.* \([0-9.]*\)% packet loss.*/\1/p'
}

INICIO=$(date +%s)
FIM=$((INICIO + MINUTOS * 60))
ciclo=0
primeira=-
while [ "$(date +%s)" -lt "$FIM" ]; do
    ciclo=$((ciclo + 1))
    religou=0
    if ! ligado; then sh_ 'svc wifi enable'; religou=1; fi
    t=0
    until sh_ 'iw dev wlan0 link' | grep -q '^Connected'; do
        t=$((t + 1))
        [ $t -ge 90 ] && break
        sleep 1
    done
    p1=- p2=-
    if [ $t -ge 90 ]; then
        t=nao
        sh_ 'svc wifi disable; sleep 2; svc wifi enable'
        religou=1
    else
        gw=
        for _ in $(seq 20); do
            # no Android 10 a tabela da interface e numerada (netd): procura em todas
            gw=$(sh_ 'ip route show table all' | awk '/^default via/ && / dev wlan0/ {print $3; exit}')
            [ -n "$gw" ] && break
            sleep 1
        done
        if [ -n "$gw" ] && [ "$PS" != deixa ]; then
            sh_ "iw dev wlan0 set power_save $PS"
            sh_ 'iw dev wlan0 get power_save' | grep -q "Power save: $PS" \
                || erro_ciclo "o power save nao ficou $PS"
        fi
        if [ -n "$gw" ]; then
            p1=$(perda "$gw")
            sleep 40
            p2=$(perda "$gw")
        fi
        sh_ 'svc wifi disable'
        for _ in $(seq 20); do ligado || break; sleep 1; done
        ligado && erro_ciclo "o Wi-Fi nao desligou em 20 s"
        sh_ 'svc wifi enable'
    fi
    r=$(conta)
    n=$(echo "$r" | sed -n 's/^travadas=\([0-9]*\) .*/\1/p')
    a=$(echo "$r" | sed -n 's/.* associacoes=\([0-9]*\)$/\1/p')
    echo "$ciclo,$(date +%H:%M:%S),$religou,$t,${p1:--},${p2:--},$n,$a" >> "$D/ciclos.csv"
    agora=$(date +%s)
    awk -v c="$ciclo" -v n="$n" -v i="$INICIO" -v a="$agora" -v f="$FIM" 'BEGIN {
        d = a - i; pct = 100 * d / (f - i); if (pct > 100) pct = 100
        printf "%s ciclo %d, %.0f%%, travadas %d (%.1f/h), fim %s\n", strftime("%H:%M:%S", a), c, pct, n,
            (d > 0 ? n * 3600 / d : 0), strftime("%H:%M", f) }' >> "$P"
    if [ "$n" -gt 0 ] && [ "$primeira" = - ]; then
        primeira=$(awk -v d=$((agora - INICIO)) 'BEGIN { printf "%.1f", d / 60 }')
        [ "$ATE_TRAVAR" = 1 ] && break
    fi
done

python3 -I "$AQUI/wifi_travadas.py" "$D/dmesg.txt" "$T0" > "$D/resumo.txt"
echo "ciclos=$ciclo minutos=$MINUTOS rotulo=$ROTULO primeira_travada_min=$primeira ate_travar=$ATE_TRAVAR ps=$PS" \
    >> "$D/resumo.txt"
cat "$D/resumo.txt"
echo "saida: $D"
