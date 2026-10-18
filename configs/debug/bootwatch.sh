#!/system/bin/sh
# Bring-up do 15.1: boot em loop volta sozinho pro TWRP. O reboot suave guarda o
# last_kmsg; o reset por botao, nao. Loop = o zygote trocou de pid 5 vezes.
# Teto de 20 min pro primeiro boot, que compila o framework inteiro.
# Reboot em loop rapido (um panic que volta pro sistema, um reboot comum) nao chega
# nos 2,5 min do loop do zygote: CONT conta os boots que nao fecharam, e o terceiro
# seguido vai direto pro recovery. Zera no boot fechado e antes do reboot pro recovery,
# pra o TWRP poder devolver o tablet pro sistema.
# Antes de reiniciar, guarda em DIR o que o reboot apaga (logcat, dmesg, ps) e a lista
# dos tombstones; o TWRP le o /cache.
DIR=${BOOTWATCH_DIR:-/cache/bootwatch}
CONT=${BOOTWATCH_CONT:-/cache/bootwatch.boots}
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
    trocas=0
    antes=""
    for i in $(seq 1 40); do
        if [ "$(getprop sys.boot_completed)" = 1 ]; then
            rm -f "$CONT"
            exit 0
        fi
        agora=$(pidof zygote)
        [ -n "$antes" ] && [ "$agora" != "$antes" ] && trocas=$((trocas + 1))
        antes=$agora
        [ $trocas -ge 5 ] && break
        sleep 30
    done
    motivo="trocas=$trocas amostras=$i"
fi
log -p e -t bootwatch "boot nao fechou ($motivo), indo pro recovery"
mkdir -p "$DIR"
echo "$motivo" > "$DIR/motivo.txt"
timeout 20 logcat -d -b all -v threadtime > "$DIR/logcat.txt" 2>&1
timeout 10 dmesg > "$DIR/dmesg.txt" 2>&1
timeout 10 ps -A > "$DIR/ps.txt" 2>&1
ls -l /data/tombstones > "$DIR/tombstones.txt" 2>&1
echo 0 > "$CONT"
sync
setprop sys.powerctl reboot,recovery
