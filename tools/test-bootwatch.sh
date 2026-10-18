#!/bin/bash
# Gate test do configs/debug/bootwatch.sh com getprop, pidof, setprop, log e sleep falsos.
# uso: tools/test-bootwatch.sh [script]   (padrao: o do device)
set -u
AQUI=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$AQUI/configs/debug/bootwatch.sh}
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
printf '#!/bin/bash\necho "$*" >> "$ESTADO/setprop"\n' > "$T/bin/setprop"
printf '#!/bin/bash\nexit 0\n' > "$T/bin/log"
printf '#!/bin/bash\nexit 0\n' > "$T/bin/sleep"
printf '#!/bin/bash\nexit 0\n' > "$T/bin/sync"
chmod +x "$T/bin/"*
falhas=0
roda() {  # cenario, setprop esperado (vazio = nenhum), amostras esperadas
    export CENARIO=$1 ESTADO="$T/$1"; mkdir -p "$ESTADO"; echo 0 > "$ESTADO/n"; : > "$ESTADO/setprop"
    PATH="$T/bin:$PATH" sh "$SCRIPT" >/dev/null 2>&1
    s=$(cat "$ESTADO/setprop"); n=$(cat "$ESTADO/n")
    if [ "$s" = "$2" ] && [ "$n" = "$3" ]; then echo "ok   $1"; else echo "FALHA $1: setprop='$s' amostras=$n (esperado '$2' e $3)"; falhas=$((falhas + 1)); fi
}
roda fecha "" 3                                  # boot fecha: sai sem reboot
roda loop "sys.powerctl reboot,recovery" 6       # pid muda a cada amostra: 5 trocas em 6 amostras
roda parado "sys.powerctl reboot,recovery" 40    # pid fixo, nunca fecha: teto de 40 amostras
[ $falhas -eq 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
