#!/system/bin/sh
# Kernel 6.6: tira o fbcon do console quando o userspace comeca. Cada linha do printk era desenhada
# na tela do simpledrm com interrupcoes desligadas, ~13 ms (3000 linhas no /dev/kmsg: 58 s com o fbcon,
# 20 s sem, U1 de 21/10); depois do init a tela e do surfaceflinger e o log ninguem le ali. O log do
# kernel ate aqui continua no painel, e o ramoops guarda tudo. Testado no host por
# tools/test-kernel66-fbcon.sh (SYSFS trocavel).
SYSFS=${SYSFS:-/sys/class/vtconsole}
for v in "$SYSFS"/vtcon*; do
    case $(cat "$v/name") in
        *"frame buffer"*)
            echo 0 > "$v/bind"
            log -p i -t kernel66 "fbcon solto de ${v##*/}"
            exit 0 ;;
    esac
done
log -p e -t kernel66 "nenhum vtconsole do fbcon em $SYSFS"
exit 1
