#!/bin/bash
# Gate test do tools/medir_memoria.py: uma rodada com 3 apps (um ausente, um morto pelo lmkd entre as
# voltas, um vivo), o launcher morto, o swap e as mortes do lmkd contadas so depois do marcador da rodada,
# com a tag no formato do logcat ("AO55MEM : inicio", 23/10); as mortes do kernel 3.4 (lmkcount) e do OOM killer
# (oom_kill); o marcador fora do log recusado; o cabecalho; saida sem "fim" recusada. <1s.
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
log 10-22 12:40:20.000   161   161 E lowmemorykiller: Kill 'com.android.email' (900), uid 10111, oom_adj 900 to free 9000kB
log 10-22 12:40:26.003  1628  1628 I AO55MEM : inicio 20261023-140000
log 10-22 12:40:27.000   161   161 I lowmemorykiller: Reclaimed 0kB at oom_adj 800
log 10-22 12:40:28.000   161   161 E lowmemorykiller: Kill 'com.android.deskclock' (2001), uid 10050, oom_adj 900 to free 40000kB
log 10-22 12:40:29.000   161   161 E lowmemorykiller: Kill 'com.android.settings' (2002), uid 1000, oom_adj 800 to free 60000kB
log 10-22 12:40:30.000   161   161 I lowmemorykiller: Suppressed 9 failed kill reports
log 10-22 12:40:31.000   161   161 E lowmemorykiller: Kill 'org.lineageos.jelly' (2003), uid 10060, oom_adj 900 to free 50000kB
log 10-22 12:40:32.000   161   161 E lowmemorykiller: Kill 'com.android.launcher3' (8388), uid 10092, oom_adj 0 to free 90000kB
fim 20261023-140000
X
confere "rodada" "$(python3 -I "$R" "$T/s" base)" "base,,128m,200,100,200,5000,4,1,2,1,800,120"
sed 's/^launcher_depois 9001$/launcher_depois 8388/; s/ 2 HOT 120$/ 2 COLD 690/' "$T/s" > "$T/s2"
confere "launcher vivo, ninguem vivo na volta 2" "$(python3 -I "$R" "$T/s2" b)" "b,,128m,200,100,200,5000,4,0,2,0,800,"
# kernel 3.4: quem mata e o lowmemorykiller do kernel, contado pelo lmkcount (5 -> 7); 6.6: o OOM killer pelo
# oom_kill do vmstat (0 -> 1); os dois somam com o lmkd
sed -e '/^antes pswpout/a\
antes lmkcount 5' -e '/^depois pswpout/a\
depois lmkcount 7' "$T/s" > "$T/s34"
confere "3.4: lmkcount soma" "$(python3 -I "$R" "$T/s34" k34 | cut -d, -f8)" 6
sed -e '/^antes pswpout/a\
antes oom_kill 0' -e '/^depois pswpout/a\
depois oom_kill 1' "$T/s" > "$T/s6"
confere "6.6: oom_kill soma" "$(python3 -I "$R" "$T/s6" oom | cut -d, -f8)" 5
grep -v 'AO55MEM' "$T/s" > "$T/s4"; python3 -I "$R" "$T/s4" x > /dev/null 2>&1; confere "marcador fora do log sai com 2" "$?" 2
confere "cabecalho" "$(python3 -I "$R" --cabecalho | cut -d, -f1-3)" "rotulo,low_ram,heapgrowthlimit"
grep -v '^fim' "$T/s" > "$T/s3"; python3 -I "$R" "$T/s3" x > /dev/null 2>&1; confere "sem fim sai com 2" "$?" 2
[ "$falhas" = 0 ] && echo "test-medir-memoria: ok" || { echo "test-medir-memoria: $falhas falhas"; exit 1; }
