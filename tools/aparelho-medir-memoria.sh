#!/bin/bash
# Mede quanto o tablet aguenta de apps abertos, sempre com a mesma carga, pra comparar ajustes de memoria
# (heap do ART, ro.config.low_ram, zram), nos dois kernels: abre a mesma lista de apps duas vezes seguidas
# com am start -W.
# Na primeira volta todo app abre a frio; na segunda, o app que ainda estava vivo abre quente (HOT/WARM)
# e o que foi morto abre a frio de novo. Conta tambem as mortes da rodada (lmkd no 6.6, lowmemorykiller
# do kernel no 3.4, OOM killer, pelo logcat gravado durante a carga e pelos contadores do kernel), se o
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
# o logcat gravado durante a rodada inteira: com ro.config.low_ram o logd fica com 64 KiB por buffer e o
# marcador do inicio ja tinha saido dele no fim da carga (k34-lowram, 23/10)
logcat -b main -v threadtime -T 1 > /data/local/tmp/medir-memoria.log 2>&1 &
LOGCAT=\$!
sleep 1
log -t AO55MEM "inicio $RID"
echo "kernel \$(uname -r)"
echo "props low_ram=\$(getprop ro.config.low_ram) heapgrowthlimit=\$(getprop dalvik.vm.heapgrowthlimit) heapsize=\$(getprop dalvik.vm.heapsize)"
echo "launcher_antes \$(pidof com.android.launcher3)"
grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo | sed 's/^/antes /'
grep -E '^(pswpin|pswpout|oom_kill) ' /proc/vmstat | sed 's/^/antes /'
[ -r /sys/module/lowmemorykiller/parameters/lmkcount ] && echo "antes lmkcount \$(cat /sys/module/lowmemorykiller/parameters/lmkcount)"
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
grep -E '^(pswpin|pswpout|oom_kill) ' /proc/vmstat | sed 's/^/depois /'
[ -r /sys/module/lowmemorykiller/parameters/lmkcount ] && echo "depois lmkcount \$(cat /sys/module/lowmemorykiller/parameters/lmkcount)"
# quem mata: o lmkd no logcat da rodada (6.6), o lowmemorykiller do kernel pelo contador dele (3.4: o lmkd
# la so passa o minfree) e o OOM killer pelo oom_kill do vmstat (6.6); o medir_memoria.py soma
sleep 1
kill \$LOGCAT
grep -E 'AO55MEM|lowmemorykiller' /data/local/tmp/medir-memoria.log | sed 's/^/log /'
rm -f /data/local/tmp/medir-memoria.log
echo "fim $RID"
EOF
adb push "$DEV" /data/local/tmp/medir-memoria.sh > /dev/null
timeout 900 adb shell 'sh /data/local/tmp/medir-memoria.sh' | tr -d '\r' > "$D/saida.txt"
grep -q "^fim $RID" "$D/saida.txt" || { echo "PARE: a carga nao terminou (veja $D/saida.txt)" >&2; exit 1; }
[ -s "$MEDIDAS/memoria.csv" ] || python3 -I "$AQUI/medir_memoria.py" --cabecalho > "$MEDIDAS/memoria.csv"
# a linha so vai pro CSV se o resumo passou (um tee aqui escondia a falha dele, k34-lowram de 23/10)
linha=$(python3 -I "$AQUI/medir_memoria.py" "$D/saida.txt" "$ROTULO") || { echo "PARE: o resumo falhou ($D/saida.txt)" >&2; exit 1; }
echo "$linha" | tee -a "$MEDIDAS/memoria.csv"
echo "$D" >&2
