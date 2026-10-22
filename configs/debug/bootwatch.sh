#!/system/bin/sh
# Bring-up do 15.1: boot em loop volta sozinho pro TWRP. O reboot suave guarda o
# last_kmsg; o reset por botao, nao. Loop = o zygote trocou de pid 5 vezes.
# Teto de 20 min pro primeiro boot, que compila o framework inteiro. O boot fechado e olhado a
# cada 2 s, o zygote a cada 30.
# Reboot em loop rapido (um panic que volta pro sistema, um reboot comum) nao chega
# nos 2,5 min do loop do zygote: CONT conta os boots que nao fecharam, e o terceiro
# seguido vai direto pro recovery. Zera no boot fechado e antes do reboot pro recovery,
# pra o TWRP poder devolver o tablet pro sistema.
# Antes de reiniciar, guarda em DIR o que o reboot apaga (logcat, dmesg, ps), a lista dos
# tombstones e o last_kmsg, que aqui e o kernel do boot anterior: no boots=3, o que derrubou
# o 2o boot. O TWRP le o /cache.
# Guarda tambem o estado do gadget USB (funcoes, enable, state, os arquivos do FunctionFS do
# adb e as props de usb/adb): no 17.1 #6 o PC enumerou o tablet sem o adb e nada disso ficou.
DIR=${BOOTWATCH_DIR:-/cache/bootwatch}
CONT=${BOOTWATCH_CONT:-/cache/bootwatch.boots}
KMSG=${BOOTWATCH_KMSG:-/proc/last_kmsg}
USB=${BOOTWATCH_USB:-/sys/class/android_usb/android0}
FFS=${BOOTWATCH_FFS:-/dev/usb-ffs/adb}
boots=$(cat "$CONT" 2>/dev/null)
case $boots in
    '') boots=0 ;;
    *[!0-9]*) log -p e -t bootwatch "contador $CONT ilegivel ('$boots'), comecando do 0"; boots=0 ;;
esac
boots=$((boots + 1))
echo $boots > "$CONT"
sync
if [ $boots -ge 3 ]; then
    motivo="boots=$boots"
else
    # O boot fechado e olhado a cada 2 s: olhado a cada 30, um reboot logo depois dele contava
    # como boot que nao fechou, e o terceiro seguido ia pro recovery (ciclos de boot do 6.6,
    # 22/10). O zygote segue amostrado a cada 30 s, 40 amostras no teto.
    trocas=0
    antes=""
    amostras=0
    t=0
    while :; do
        if [ "$(getprop sys.boot_completed)" = 1 ]; then
            rm -f "$CONT"
            exit 0
        fi
        if [ $((t % 15)) = 0 ]; then
            [ $amostras -ge 40 ] && break
            agora=$(pidof zygote)
            amostras=$((amostras + 1))
            [ -n "$antes" ] && [ "$agora" != "$antes" ] && trocas=$((trocas + 1))
            antes=$agora
            [ $trocas -ge 5 ] && break
        fi
        t=$((t + 1))
        sleep 2
    done
    motivo="trocas=$trocas amostras=$amostras"
fi
log -p e -t bootwatch "boot nao fechou ($motivo), indo pro recovery"
mkdir -p "$DIR"
echo "$motivo" > "$DIR/motivo.txt"
timeout 20 logcat -d -b all -v threadtime > "$DIR/logcat.txt" 2>&1
timeout 10 dmesg > "$DIR/dmesg.txt" 2>&1
timeout 10 ps -A > "$DIR/ps.txt" 2>&1
timeout 10 cat "$KMSG" > "$DIR/last_kmsg.txt" 2>&1
ls -l /data/tombstones > "$DIR/tombstones.txt" 2>&1
{
    for f in functions enable state idVendor idProduct; do
        echo "$f: $(cat "$USB/$f" 2>&1)"
    done
    ls -l "$FFS" 2>&1
    getprop | grep -E 'usb|adb'
} > "$DIR/usb.txt" 2>&1
echo 0 > "$CONT"
sync
setprop sys.powerctl reboot,recovery
