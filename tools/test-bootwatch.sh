#!/bin/bash
# Gate test do configs/debug/bootwatch.sh com getprop, pidof, setprop, log, sleep, logcat,
# dmesg e ps falsos, e do bootlog.rc que o liga (classe core, desarme do bootguard do kernel).
# uso: tools/test-bootwatch.sh [script] [rc]   (padrao: os do device)
set -u
AQUI=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$AQUI/configs/debug/bootwatch.sh}
RC=${2:-$AQUI/configs/debug/bootlog.rc}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
# Cada chamada de pidof avanca um contador; o cenario decide o pid e o boot_completed.
# No cenario morre o pidof mata o script no meio do boot, como um panic.
cat > "$T/bin/pidof" <<'X'
#!/bin/bash
n=$(( $(cat "$ESTADO/n") + 1 )); echo $n > "$ESTADO/n"
case $CENARIO in loop) echo $((100 + n)) ;; morre) kill -9 "$(cat "$ESTADO/pid")" ;; *) echo 182 ;; esac
X
cat > "$T/bin/getprop" <<'X'
#!/bin/bash
n=$(cat "$ESTADO/n")
case $CENARIO in fecha|lixo) [ $n -ge 3 ] && echo 1 ;; esac
exit 0
X
# O setprop anota quantos arquivos a foto ja tinha e o contador de boots: os dois tem que
# estar prontos antes do reboot (foto inteira, contador zerado pro TWRP poder voltar).
printf '#!/bin/bash\necho "$* fotos=$(ls "$BOOTWATCH_DIR" 2>/dev/null | wc -l) cont=$(cat "$BOOTWATCH_CONT" 2>/dev/null)" >> "$ESTADO/setprop"\n' > "$T/bin/setprop"
printf '#!/bin/bash\necho "$*" >> "$ESTADO/log"\n' > "$T/bin/log"
printf '#!/bin/bash\necho LOGCAT "$*"\n' > "$T/bin/logcat"
printf '#!/bin/bash\necho DMESG\n' > "$T/bin/dmesg"
printf '#!/bin/bash\necho PS "$*"\n' > "$T/bin/ps"
for f in sleep sync; do printf '#!/bin/bash\nexit 0\n' > "$T/bin/$f"; done
chmod +x "$T/bin/"*
falhas=0
falha() { echo "FALHA $*"; falhas=$((falhas + 1)); }
# roda <cenario> <setprop esperado (vazio = nenhum)> <amostras> <motivo (vazio = sem foto)>
#      <contador antes (vazio = sem arquivo)> <contador depois (vazio = apagado)>
roda() {
    export CENARIO=$1 ESTADO="$T/$1" BOOTWATCH_DIR="$T/$1/foto" BOOTWATCH_CONT="$T/$1/boots"
    mkdir -p "$ESTADO"; echo 0 > "$ESTADO/n"; : > "$ESTADO/setprop"
    [ -n "$5" ] && echo "$5" > "$BOOTWATCH_CONT"
    PATH="$T/bin:$PATH" sh "$SCRIPT" >/dev/null 2>&1 &
    echo $! > "$ESTADO/pid"; wait $! 2>/dev/null
    s=$(cat "$ESTADO/setprop"); n=$(cat "$ESTADO/n"); F=$BOOTWATCH_DIR
    c=$(cat "$BOOTWATCH_CONT" 2>/dev/null)
    [ "$s" = "$2" ] && [ "$n" = "$3" ] || { falha "$1: setprop='$s' amostras=$n (esperado '$2' e $3)"; return; }
    [ "$c" = "$6" ] && { [ -n "$6" ] || [ ! -e "$BOOTWATCH_CONT" ]; } \
        || { falha "$1: contador '$c' (esperado '${6:-apagado}')"; return; }
    if [ -z "$4" ]; then
        [ ! -e "$F" ] || { falha "$1: tirou foto sem reboot"; return; }
    else
        [ "$(cat "$F/motivo.txt" 2>/dev/null)" = "$4" ] || { falha "$1: motivo '$(cat "$F/motivo.txt" 2>/dev/null)' (esperado '$4')"; return; }
        grep -qx "LOGCAT -d -b all -v threadtime" "$F/logcat.txt" && grep -qx DMESG "$F/dmesg.txt" && grep -qx "PS -A" "$F/ps.txt" \
            && [ -e "$F/tombstones.txt" ] || { falha "$1: foto incompleta: $(ls "$F" | paste -sd' ')"; return; }
    fi
    echo "ok   $1"
}
R="sys.powerctl reboot,recovery fotos=5 cont=0"
roda fecha  ""  3  ""                     1 ""   # boot fecha: sem reboot nem foto, contador apagado
roda loop   "$R" 6  "trocas=5 amostras=6"  1 0    # 2o boot sem fechar: amostra; pid muda: 5 trocas em 6
roda parado "$R" 40 "trocas=0 amostras=40" "" 0   # pid fixo, nunca fecha: teto de 40
roda rapido "$R" 0  "boots=3"              2 0    # 3o boot seguido sem fechar: direto, sem amostrar
roda lixo   ""  3  ""                     x ""   # contador ilegivel: comeca do 0, com o erro no log
roda morre  ""  1  ""                     1 2    # o boot morre no meio: o contador ja subiu no disco
grep -q "contador $T/lixo/boots ilegivel ('x')" "$T/lixo/log" && echo "ok   lixo no log" || falha "lixo: sem o erro no log"
# O rc: bootwatch na classe core (sobe no "on boot", sem esperar o /data) e o desarme no boot fechado.
awk '/^service bootwatch /{s=1; next} /^(service|on) /{s=0} s && $1=="class"{print $2}' "$RC" | grep -qx core \
    && echo "ok   bootwatch na classe core" || falha "bootwatch fora da classe core em $RC"
awk '/^on property:sys.boot_completed=1$/{s=1; next} /^(service|on) /{s=0} s{print}' "$RC" \
    | grep -qx "    write /sys/module/lt02_bootguard/parameters/armed 0" \
    && echo "ok   desarme do bootguard no boot_completed" || falha "sem o desarme do bootguard em $RC"
[ $falhas -eq 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
