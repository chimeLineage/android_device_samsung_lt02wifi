#!/bin/bash
# Gate test do tools/medir_quadros.py com saidas reais do tablet (17.1 #12, 20/10, encurtadas): os
# numeros saem certos, a camada certa e a do pacote com mais quadros, e cada arquivo ou campo que
# falta para com erro dizendo qual, em vez de virar zero no CSV.
# uso: tools/test-medir-quadros.sh
set -u
AQUI=$(cd "$(dirname "$0")" && pwd)
PY="python3 -I $AQUI/medir_quadros.py"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas + 1)); }

R=$T/rodada; mkdir "$R"
printf 'Status: ok\nTotalTime: 921\nWaitTime: 923\nTotalTime: 870\nTotalTime: 1040\n' > "$R/launch.txt"
cat > "$R/gfxinfo.txt" <<'EOF'
** Graphics info for pid 9896 [com.android.settings] **

Stats since: 20271053409639ns
Total frames rendered: 112
Janky frames: 61 (54.46%)
50th percentile: 19ms
90th percentile: 48ms
95th percentile: 61ms
99th percentile: 450ms
Number Missed Vsync: 2
EOF
cat > "$R/timestats.txt" <<'EOF'
SurfaceFlinger TimeStats:
totalFrames = 112
presentToPresent histogram is as below:
0ms=0 16ms=0

layerName = StatusBar#0
packageName = StatusBar
totalFrames = 1
averageFPS = 20.000
present2present histogram is as below:
0ms=0 50ms=1

layerName = com.android.settings/com.android.settings.SubSettings#0
packageName = com.android.settings
totalFrames = 3
averageFPS = 2.000
present2present histogram is as below:
16ms=3

layerName = com.android.settings/com.android.settings.homepage.SettingsHomepageActivity#0
packageName = com.android.settings
totalFrames = 109
droppedFrames = 0
averageFPS = 26.579
present2present histogram is as below:
0ms=0 15ms=0 16ms=48 17ms=0 33ms=57 34ms=0 66ms=1 86ms=1 600ms=1 700ms=1 750ms=0
desired2present histogram is as below:
13ms=1 15ms=108
EOF
printf '0\n0-1\n0\n0\n' > "$R/cpu1.txt"
# /proc/meminfo do 3.4: sem MemAvailable
printf 'MemTotal:         851108 kB\nMemFree:           40960 kB\nBuffers:           23552 kB\nCached:           362740 kB\nSwapCached:            0 kB\nSwapTotal:        358400 kB\nSwapFree:         256000 kB\n' > "$R/meminfo.txt"

out=$($PY "$R" --pacote com.android.settings --rotulo base --csv "$T/m.csv" 2>&1); rc=$?
esperado="rotulo                     base
abertura_fria_ms_mediana   921
sf_quadros                 109
sf_fps_medio               26.579
sf_p2p_p50_ms              33
sf_p2p_p90_ms              33
sf_p2p_p99_ms              600
app_quadros                112
app_jank_pct               54.46
app_p50_ms                 19
app_p90_ms                 48
app_p99_ms                 450
cpu1_ligada_pct            25
memlivre_mb                40
cache_mb                   354
swap_total_mb              350
swap_usado_mb              100"
[ $rc = 0 ] && [ "$out" = "$esperado" ] && ok "resumo da rodada real" \
    || { falha "resumo (rc=$rc)"; diff <(echo "$esperado") <(echo "$out"); }

[ "$(head -1 "$T/m.csv" | cut -d, -f1-3)" = "rotulo,abertura_fria_ms_mediana,sf_quadros" ] \
    && [ "$(sed -n 2p "$T/m.csv")" = "base,921,109,26.579,33,33,600,112,54.46,19,48,450,25,40,354,350,100" ] \
    && ok "CSV com cabecalho e a linha" || falha "CSV: $(cat "$T/m.csv")"
$PY "$R" --pacote com.android.settings --csv "$T/m.csv" > /dev/null
[ "$(grep -c '^rotulo,' "$T/m.csv")" = 1 ] && [ "$(wc -l < "$T/m.csv")" = 3 ] \
    && ok "segunda rodada acrescenta sem repetir o cabecalho" || falha "CSV depois da 2a: $(cat "$T/m.csv")"

# Cada falta para com o nome do que faltou
espera_erro() {  # <cenario> <trecho da mensagem>
    out=$($PY "$R2" --pacote com.android.settings 2>&1); rc=$?
    [ $rc = 1 ] && echo "$out" | grep -q -- "$2" && ok "falta: $1" || falha "falta $1: rc=$rc '$out'"
}
R2=$T/r2
cp -r "$R" "$R2"; rm "$R2/cpu1.txt";                      espera_erro "cpu1.txt" "cpu1.txt"
rm -rf "$R2"; cp -r "$R" "$R2"; sed -i '/TotalTime/d' "$R2/launch.txt";  espera_erro "TotalTime" "sem TotalTime"
rm -rf "$R2"; cp -r "$R" "$R2"; sed -i 's/com.android.settings$/com.android.outro/' "$R2/timestats.txt"
espera_erro "camada do pacote" "nenhuma camada do pacote"
rm -rf "$R2"; cp -r "$R" "$R2"; sed -i '/^Janky/d' "$R2/gfxinfo.txt";    espera_erro "jank" "Janky frames"
rm -rf "$R2"; cp -r "$R" "$R2"; sed -i '/^SwapFree/d' "$R2/meminfo.txt"; espera_erro "SwapFree" "SwapFree"

[ $falhas = 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
