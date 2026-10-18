#!/system/bin/sh
# Bring-up do 15.1: boot em loop volta sozinho pro TWRP. O reboot suave guarda o
# last_kmsg; o reset por botao, nao. Loop = o zygote trocou de pid 5 vezes.
# Teto de 20 min pro primeiro boot, que compila o framework inteiro.
# Antes de reiniciar, guarda em DIR o que o reboot apaga (logcat, dmesg, ps) e a lista
# dos tombstones; o TWRP le o /cache.
DIR=${BOOTWATCH_DIR:-/cache/bootwatch}
trocas=0
antes=""
for i in $(seq 1 40); do
    [ "$(getprop sys.boot_completed)" = 1 ] && exit 0
    agora=$(pidof zygote)
    [ -n "$antes" ] && [ "$agora" != "$antes" ] && trocas=$((trocas + 1))
    antes=$agora
    [ $trocas -ge 5 ] && break
    sleep 30
done
log -p e -t bootwatch "boot nao fechou (zygote trocou de pid $trocas vezes), indo pro recovery"
mkdir -p "$DIR"
echo "trocas=$trocas amostras=$i" > "$DIR/motivo.txt"
timeout 20 logcat -d -b all -v threadtime > "$DIR/logcat.txt" 2>&1
timeout 10 dmesg > "$DIR/dmesg.txt" 2>&1
timeout 10 ps -A > "$DIR/ps.txt" 2>&1
ls -l /data/tombstones > "$DIR/tombstones.txt" 2>&1
sync
setprop sys.powerctl reboot,recovery
