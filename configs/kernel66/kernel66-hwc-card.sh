#!/system/bin/sh
# Kernel 6.6: aponta o drm_hwcomposer pro card do simpledrm (a tela que o bootloader acendeu). O
# etnaviv tambem e um card (so render), e a ordem dos dois depende de quem registra primeiro.
# Sem card de simple-framebuffer, avisa no log e nao mexe (o HWC fica no card0 padrao e falha alto).
# Testado no host por tools/test-kernel66-hwc-card.sh (SYSFS e SETPROP trocaveis).
SYSFS=${SYSFS:-/sys/class/drm}
SETPROP=${SETPROP:-setprop}
for c in "$SYSFS"/card[0-9]*; do
    case ${c##*/} in *-*) continue ;; esac
    drv=$(readlink "$c/device/driver")
    case $drv in
        */simple-framebuffer)
            $SETPROP hwc.drm.device "/dev/dri/${c##*/}"
            log -p i -t kernel66 "hwc.drm.device /dev/dri/${c##*/}"
            exit 0 ;;
    esac
done
log -p e -t kernel66 "nenhum card do simple-framebuffer em $SYSFS"
exit 1
