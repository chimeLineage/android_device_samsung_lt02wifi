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
cat > "$T/bin/pidof" <<'X'
#!/bin/bash
n=$(( $(cat "$ESTADO/n") + 1 )); echo $n > "$ESTADO/n"
case $CENARIO in loop) echo $((100 + n)) ;; *) echo 182 ;; esac
X
cat > "$T/bin/getprop" <<'X'
#!/bin/bash
n=$(cat "$ESTADO/n")
[ "$CENARIO" = fecha ] && [ $n -ge 3 ] && echo 1
exit 0
X
# O setprop anota quantos arquivos a foto ja tinha: ela tem que vir antes do reboot.
printf '#!/bin/bash\necho "$* fotos=$(ls "$BOOTWATCH_DIR" 2>/dev/null | wc -l)" >> "$ESTADO/setprop"\n' > "$T/bin/setprop"
printf '#!/bin/bash\necho LOGCAT "$*"\n' > "$T/bin/logcat"
printf '#!/bin/bash\necho DMESG\n' > "$T/bin/dmesg"
printf '#!/bin/bash\necho PS "$*"\n' > "$T/bin/ps"
for f in log sleep sync; do printf '#!/bin/bash\nexit 0\n' > "$T/bin/$f"; done
chmod +x "$T/bin/"*
falhas=0
falha() { echo "FALHA $*"; falhas=$((falhas + 1)); }
roda() {  # cenario, setprop esperado (vazio = nenhum), amostras esperadas, motivo esperado (vazio = sem foto)
    export CENARIO=$1 ESTADO="$T/$1" BOOTWATCH_DIR="$T/$1/foto"; mkdir -p "$ESTADO"; echo 0 > "$ESTADO/n"; : > "$ESTADO/setprop"
    PATH="$T/bin:$PATH" sh "$SCRIPT" >/dev/null 2>&1
    s=$(cat "$ESTADO/setprop"); n=$(cat "$ESTADO/n"); F=$BOOTWATCH_DIR
    [ "$s" = "$2" ] && [ "$n" = "$3" ] || { falha "$1: setprop='$s' amostras=$n (esperado '$2' e $3)"; return; }
    if [ -z "$4" ]; then
        [ ! -e "$F" ] || { falha "$1: tirou foto sem reboot"; return; }
    else
        [ "$(cat "$F/motivo.txt" 2>/dev/null)" = "$4" ] || { falha "$1: motivo '$(cat "$F/motivo.txt" 2>/dev/null)' (esperado '$4')"; return; }
        grep -qx "LOGCAT -d -b all -v threadtime" "$F/logcat.txt" && grep -qx DMESG "$F/dmesg.txt" && grep -qx "PS -A" "$F/ps.txt" \
            && [ -e "$F/tombstones.txt" ] || { falha "$1: foto incompleta: $(ls "$F" | paste -sd' ')"; return; }
    fi
    echo "ok   $1"
}
roda fecha "" 3 ""                                                     # boot fecha: sai sem reboot nem foto
roda loop "sys.powerctl reboot,recovery fotos=5" 6 "trocas=5 amostras=6"      # pid muda a cada amostra: 5 trocas em 6
roda parado "sys.powerctl reboot,recovery fotos=5" 40 "trocas=0 amostras=40"  # pid fixo, nunca fecha: teto de 40
# O rc: bootwatch na classe core (sobe no "on boot", sem esperar o /data) e o desarme no boot fechado.
awk '/^service bootwatch /{s=1; next} /^(service|on) /{s=0} s && $1=="class"{print $2}' "$RC" | grep -qx core \
    && echo "ok   bootwatch na classe core" || falha "bootwatch fora da classe core em $RC"
awk '/^on property:sys.boot_completed=1$/{s=1; next} /^(service|on) /{s=0} s{print}' "$RC" \
    | grep -qx "    write /sys/module/lt02_bootguard/parameters/armed 0" \
    && echo "ok   desarme do bootguard no boot_completed" || falha "sem o desarme do bootguard em $RC"
[ $falhas -eq 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
