#!/system/bin/sh
# Bring-up do 15.1: boot em loop volta sozinho pro TWRP. O reboot suave guarda o
# last_kmsg; o reset por botao, nao. Loop = o zygote trocou de pid 5 vezes.
# Teto de 20 min pro primeiro boot, que compila o framework inteiro.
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
sync
setprop sys.powerctl reboot,recovery
