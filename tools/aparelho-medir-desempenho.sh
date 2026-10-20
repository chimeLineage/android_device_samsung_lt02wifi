#!/bin/bash
# Mede o tablet sempre com a mesma carga, pra comparar antes e depois de cada ajuste: 3 aberturas a
# frio do Settings (am start -W) e 20 rolagens fixas na tela inicial dele, com o gfxinfo do app, as
# timestats do SurfaceFlinger, amostras da cpu1 a cada 0,25 s e o /proc/meminfo no fim. As saidas
# cruas ficam em <medidas>/<data>-<rotulo>/ e o tools/medir_quadros.py poe uma linha em
# <medidas>/medidas.csv. Precisa do tablet no Android com adb; nao mexe em nada dele alem de acordar
# a tela e tirar o keyguard sem senha.
# uso: tools/aparelho-medir-desempenho.sh <rotulo>   (MEDIDAS=<dir>, padrao logs/medidas do lt02wifi)
set -u
[ $# = 1 ] || { echo "uso: $0 <rotulo>" >&2; exit 2; }
AQUI=$(cd "$(dirname "$0")" && pwd)
MEDIDAS=${MEDIDAS:-$HOME/Arquivo/Android/lt02wifi/logs/medidas}
R=$MEDIDAS/$(date +%Y%m%d-%H%M%S)-$1
mkdir -p "$R" || exit 1
PACOTE=com.android.settings

adb get-state 2>/dev/null | grep -qx device || { echo "sem tablet no adb" >&2; exit 1; }
adb shell 'input keyevent 224; wm dismiss-keyguard; svc power stayon true' > /dev/null 2>&1

for _ in 1 2 3; do
    adb shell "am force-stop $PACOTE; am start -W -a android.settings.SETTINGS" >> "$R/launch.txt"
done

# A carga vai como script pro tablet: as amostras da cpu1 rodam ao lado das rolagens e param por um
# arquivo-sinal (um kill do subshell em segundo plano derruba a sessao inteira no mksh do Android)
cat > "$R/carga.sh" <<EOF_CARGA
T=/data/local/tmp
rm -f \$T/cpu1.txt \$T/timestats.txt \$T/gfxinfo.txt \$T/parar
dumpsys gfxinfo $PACOTE reset > /dev/null
dumpsys SurfaceFlinger --timestats -enable -clear > /dev/null
(while [ ! -e \$T/parar ]; do cat /sys/devices/system/cpu/online; sleep 0.25; done > \$T/cpu1.txt) &
for k in 1 2 3 4 5 6 7 8 9 10; do
    input swipe 300 850 300 250 400
    input swipe 300 250 300 850 400
done
touch \$T/parar
dumpsys SurfaceFlinger --timestats -dump > \$T/timestats.txt
dumpsys SurfaceFlinger --timestats -disable > /dev/null
dumpsys gfxinfo $PACOTE > \$T/gfxinfo.txt
wait
echo carga-ok
EOF_CARGA
adb push "$R/carga.sh" /data/local/tmp/carga.sh > /dev/null 2>&1 || { echo "push da carga falhou" >&2; exit 1; }
adb shell sh /data/local/tmp/carga.sh | grep -qx carga-ok || { echo "a carga nao terminou" >&2; exit 1; }
for f in cpu1 timestats gfxinfo; do
    adb shell cat "/data/local/tmp/$f.txt" > "$R/$f.txt"
done
adb shell cat /proc/meminfo > "$R/meminfo.txt"

echo "rodada: $R"
python3 -I "$AQUI/medir_quadros.py" "$R" --pacote "$PACOTE" --rotulo "$1" --csv "$MEDIDAS/medidas.csv"
