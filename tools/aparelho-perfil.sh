#!/bin/bash
# Onde vai o tempo de CPU num cenario de interface do tablet no kernel 6.6 (PERF_EVENTS desde o kernel
# 3fb2e788f, so eventos de software: o DT nao tem PMU). Grava o sistema inteiro com o simpleperf do out/
# (com o patch system_extras/0001, mandado pro /data/local/tmp a cada rodada; cpu-clock a 1000 Hz, sem
# pilha) enquanto o cenario roda, traz o perf.data e faz no host dois
# relatorios com o simpleperf do tree: por processo e biblioteca, e por funcao, com os simbolos sem strip
# do out/ (o /vendor do tablet e o system/vendor de la) e o vmlinux do ultimo build do kernel.
#   cortina   abre e fecha a cortina de notificacoes 6 vezes (o p90 de 50 ms de 23/10)
#   rolagem   rola o Settings 10 vezes pra baixo e pra cima
#   recentes  abre e fecha os recentes 6 vezes
# Saidas em <saidas>/<data>-perfil-<cenario>-<rotulo>/: perf.data, por-dso.txt, por-simbolo.txt.
# uso: tools/aparelho-perfil.sh <cenario> <rotulo>   (SAIDAS=<dir>, padrao saidas/perfil do lt02wifi;
#      VMLINUX, padrao kernel-6.6-out/u1/vmlinux; ANDROID_SERIAL, padrao 4100dca096e1a000)
set -eu
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
CENARIO=${1:?uso: $0 <cortina|rolagem|recentes> <rotulo>}
ROTULO=${2:?uso: $0 <cortina|rolagem|recentes> <rotulo>}
case "$ROTULO" in *[!A-Za-z0-9._-]*) echo "rotulo so com letras, numeros, . _ -" >&2; exit 2 ;; esac
case "$CENARIO" in
    cortina) DURACAO=16; ACAO='for i in 1 2 3 4 5 6; do input swipe 300 15 300 800 400; sleep 1; input swipe 300 800 300 15 300; sleep 1; done' ;;
    rolagem) DURACAO=30; ACAO='am start -W -a android.settings.SETTINGS >/dev/null; sleep 2; for i in 1 2 3 4 5 6 7 8 9 10; do input swipe 300 800 300 300 300; sleep 0.6; input swipe 300 300 300 800 300; sleep 0.6; done' ;;
    recentes) DURACAO=20; ACAO='for i in 1 2 3 4 5 6; do input keyevent KEYCODE_APP_SWITCH; sleep 1.2; input keyevent KEYCODE_HOME; sleep 1.2; done' ;;
    *) echo "cenario desconhecido: $CENARIO (cortina, rolagem ou recentes)" >&2; exit 2 ;;
esac
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
SAIDAS=${SAIDAS:-$HOME/Arquivo/Android/lt02wifi/saidas/perfil}
VMLINUX=${VMLINUX:-$ROOT/../kernel-6.6-out/u1/vmlinux}
SP=$ROOT/system/extras/simpleperf/scripts/bin/linux/x86_64/simpleperf
SYM=$ROOT/out/target/product/lt02wifi/symbols
SPA=$ROOT/out/target/product/lt02wifi/system/bin/simpleperf
sh_() { timeout 120 adb shell "$1" | tr -d '\r'; }

[ -x "$SP" ] || { echo "sem o simpleperf de host: $SP" >&2; exit 2; }
[ -f "$SPA" ] || { echo "sem o simpleperf do aparelho no out (m simpleperf): $SPA" >&2; exit 2; }
[ -d "$SYM/system" ] || { echo "sem os simbolos do out: $SYM" >&2; exit 2; }
[ -f "$VMLINUX" ] || { echo "sem o vmlinux: $VMLINUX" >&2; exit 2; }
[ "$(sh_ 'getprop ro.boot.lt02_kernel')" = 6.6 ] || { echo "PARE: o tablet nao esta no kernel 6.6" >&2; exit 2; }
[ "$(sh_ whoami)" = root ] || { echo "PARE: adb sem root" >&2; exit 2; }
sh_ 'ls /proc/sys/kernel/perf_event_paranoid' | grep -q paranoid \
    || { echo "PARE: o kernel nao tem PERF_EVENTS" >&2; exit 2; }
D="$SAIDAS/$(date +%Y%m%d-%H%M)-perfil-$CENARIO-$ROTULO"
mkdir -p "$D"

sh_ 'input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard; input keyevent KEYCODE_HOME; sleep 2'
# Duracao fixa, que cobre o cenario (os tres levam de 12 a 25 s); espera o simpleperf sair e terminar o
# arquivo. O simpleperf do system do 17.1 nao serve: no fim da gravacao ele procura APK em todo mapeamento
# com deslocamento, le 4 bytes do /dev/dri/renderD128 que os processos com GPU mapeiam e dorme pra sempre
# (o render node so devolve eventos; ele repete o read a cada sinal, so morre com SIGKILL). Os simbolos ficam
# fora do perf.data: o relatorio sai no host, com os do out/
adb push "$SPA" /data/local/tmp/simpleperf > /dev/null
sh_ "chmod 755 /data/local/tmp/simpleperf; rm -f /data/local/tmp/perf.data; (/data/local/tmp/simpleperf record \
    -a -e cpu-clock -f 1000 --duration $DURACAO --no-dump-symbols \
    -o /data/local/tmp/perf.data > /data/local/tmp/perf.log 2>&1 &); sleep 1; $ACAO; \
    for i in \$(seq 1 60); do pidof simpleperf > /dev/null || break; sleep 1; done; cat /data/local/tmp/perf.log"
sh_ 'pidof simpleperf' | grep -q . && { echo "PARE: o simpleperf nao terminou" >&2; exit 1; }
adb pull /data/local/tmp/perf.data "$D/perf.data" > /dev/null
sh_ 'input keyevent KEYCODE_HOME'

# o /vendor do tablet e um link pro /system/vendor, e os simbolos do out ficam em system/vendor
F=$(mktemp -d); trap 'rm -rf "$F"' EXIT
ln -s "$SYM/system" "$F/system"
ln -s "$SYM/system/vendor" "$F/vendor"
"$SP" report -i "$D/perf.data" --symfs "$F" --vmlinux "$VMLINUX" --sort comm,dso -n > "$D/por-dso.txt"
"$SP" report -i "$D/perf.data" --symfs "$F" --vmlinux "$VMLINUX" --sort dso,symbol -n > "$D/por-simbolo.txt"
echo "saida: $D"
sed -n '1,30p' "$D/por-dso.txt"
