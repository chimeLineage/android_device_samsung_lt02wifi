#!/bin/bash
# Gate test do tools/medir_memoria.py: uma rodada com 3 apps (um ausente, um morto pelo lmkd entre as
# voltas, um vivo), o launcher morto, o swap e as mortes; o cabecalho; saida sem "fim" recusada. <1s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
R="$DEV/tools/medir_memoria.py"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
cat > "$T/s" <<'X'
kernel 6.6.143-lt02wifi+
props low_ram= heapgrowthlimit=128m heapsize=512m
launcher_antes 8388
antes MemTotal: 980000 kB
antes MemAvailable: 204800 kB
antes SwapTotal: 358400 kB
antes SwapFree: 300000 kB
antes pswpin 100
antes pswpout 1000
app com.android.settings 1 COLD 900
app org.lineageos.recorder 1 ausente 0
app com.android.deskclock 1 COLD 700
app com.android.settings 2 COLD 950
app org.lineageos.recorder 2 ausente 0
app com.android.deskclock 2 HOT 120
launcher_depois 9001
depois MemTotal: 980000 kB
depois MemAvailable: 102400 kB
depois SwapTotal: 358400 kB
depois SwapFree: 153600 kB
depois pswpin 400
depois pswpout 6000
mortes 4
fim 20261023-140000
X
confere "rodada" "$(python3 -I "$R" "$T/s" base)" "base,,128m,200,100,200,5000,4,1,2,1,800,120"
sed 's/^launcher_depois 9001$/launcher_depois 8388/; s/ 2 HOT 120$/ 2 COLD 690/' "$T/s" > "$T/s2"
confere "launcher vivo, ninguem vivo na volta 2" "$(python3 -I "$R" "$T/s2" b)" "b,,128m,200,100,200,5000,4,0,2,0,800,"
confere "cabecalho" "$(python3 -I "$R" --cabecalho | cut -d, -f1-3)" "rotulo,low_ram,heapgrowthlimit"
grep -v '^fim' "$T/s" > "$T/s3"; python3 -I "$R" "$T/s3" x > /dev/null 2>&1; confere "sem fim sai com 2" "$?" 2
[ "$falhas" = 0 ] && echo "test-medir-memoria: ok" || { echo "test-medir-memoria: $falhas falhas"; exit 1; }
