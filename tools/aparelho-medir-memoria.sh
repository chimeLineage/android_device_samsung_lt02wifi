#!/bin/bash
# Mede quanto o tablet aguenta de apps abertos, sempre com a mesma carga, pra comparar ajustes de memoria
# (heap do ART, ro.config.low_ram, zram): abre a mesma lista de apps duas vezes seguidas com am start -W.
# Na primeira volta todo app abre a frio; na segunda, o app que ainda estava vivo abre quente (HOT/WARM)
# e o que o lmkd matou abre a frio de novo. Conta tambem as mortes do lmkd no logcat da rodada, se o
# launcher morreu (pid trocado) e o /proc/meminfo e o vmstat (swap) antes e depois.
# O resumo (tools/medir_memoria.py) poe uma linha em <medidas>/memoria.csv; as saidas cruas ficam em
# <medidas>/<data>-memoria-<rotulo>/. Precisa do tablet no Android com adb root; nao mexe em nada dele
# alem de acordar a tela, tirar o keyguard sem senha e abrir os apps (volta pra tela inicial no fim).
# uso: tools/aparelho-medir-memoria.sh <rotulo>   (MEDIDAS=<dir>, padrao logs/medidas do lt02wifi;
#      ANDROID_SERIAL, padrao 4100dca096e1a000)
set -eu
AQUI=$(cd "$(dirname "$0")" && pwd)
ROTULO=${1:?uso: $0 <rotulo>}
case "$ROTULO" in *[!A-Za-z0-9._-]*) echo "rotulo so com letras, numeros, . _ -" >&2; exit 2 ;; esac
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
MEDIDAS=${MEDIDAS:-$HOME/Arquivo/Android/Android_Lineage/logs/medidas}
# os apps da Lineage 17.1 do tablet que abrem sem conta nem permissao pedida na primeira tela
APPS="com.android.settings com.android.deskclock com.android.calculator2 org.lineageos.jelly
com.android.contacts com.android.messaging com.android.documentsui org.lineageos.eleven
com.android.gallery3d org.lineageos.recorder"
APPS=$(echo $APPS)
RID=$(date +%Y%m%d-%H%M%S)
sh_() { timeout 60 adb shell "$1" | tr -d '\r'; }

[ "$(sh_ 'getprop ro.product.device')" = lt02wifi ] || { echo "PARE: o adb nao ve o lt02wifi ($ANDROID_SERIAL)" >&2; exit 2; }
[ "$(sh_ whoami)" = root ] || { echo "PARE: adb sem root" >&2; exit 2; }
D="$MEDIDAS/$(date +%Y%m%d-%H%M)-memoria-$ROTULO"
mkdir -p "$D"

DEV=$(mktemp); trap 'rm -f "$DEV"' EXIT
cat > "$DEV" <<EOF
#!/system/bin/sh
input keyevent KEYCODE_WAKEUP
wm dismiss-keyguard
input keyevent KEYCODE_HOME
sleep 2
log -t AO55MEM "inicio $RID"
echo "kernel \$(uname -r)"
echo "props low_ram=\$(getprop ro.config.low_ram) heapgrowthlimit=\$(getprop dalvik.vm.heapgrowthlimit) heapsize=\$(getprop dalvik.vm.heapsize)"
echo "launcher_antes \$(pidof com.android.launcher3)"
grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo | sed 's/^/antes /'
grep -E '^(pswpin|pswpout) ' /proc/vmstat | sed 's/^/antes /'
for volta in 1 2; do
  for p in $(echo $APPS); do
    c=\$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \$p | tail -1)
    case "\$c" in */*) ;; *) echo "app \$p \$volta ausente 0"; continue ;; esac
    r=\$(am start -W -n "\$c" 2>&1)
    estado=\$(echo "\$r" | sed -n 's/^LaunchState: //p')
    tempo=\$(echo "\$r" | sed -n 's/^TotalTime: //p')
    echo "app \$p \$volta \${estado:-?} \${tempo:-0}"
    sleep 3
  done
done
input keyevent KEYCODE_HOME
sleep 3
echo "launcher_depois \$(pidof com.android.launcher3)"
grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo | sed 's/^/depois /'
grep -E '^(pswpin|pswpout) ' /proc/vmstat | sed 's/^/depois /'
# o logcat do marcador em diante, so o marcador e o lmkd: o medir_memoria.py conta as mortes
logcat -d -b main | grep -E 'AO55MEM|lowmemorykiller' | sed 's/^/log /'
echo "fim $RID"
EOF
adb push "$DEV" /data/local/tmp/medir-memoria.sh > /dev/null
timeout 900 adb shell 'sh /data/local/tmp/medir-memoria.sh' | tr -d '\r' > "$D/saida.txt"
grep -q "^fim $RID" "$D/saida.txt" || { echo "PARE: a carga nao terminou (veja $D/saida.txt)" >&2; exit 1; }
[ -s "$MEDIDAS/memoria.csv" ] || python3 -I "$AQUI/medir_memoria.py" --cabecalho > "$MEDIDAS/memoria.csv"
python3 -I "$AQUI/medir_memoria.py" "$D/saida.txt" "$ROTULO" | tee -a "$MEDIDAS/memoria.csv"
echo "$D" >&2
