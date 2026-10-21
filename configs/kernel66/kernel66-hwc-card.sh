#!/system/bin/sh
# Kernel 6.6: aponta o drm_hwcomposer pro card da tela. Primeiro o do controlador LCD (driver
# pxa988-lcd: a GPU desenha no buffer que a tela varre, troca por endereco, vsync de verdade);
# sem ele, o do simpledrm (a tela que o bootloader acendeu, copiando cada quadro). O etnaviv
# tambem e um card (so render), e a ordem dos cards depende de quem registra primeiro.
# Sem nenhum dos dois, avisa no log e nao mexe (o HWC fica no card0 padrao e falha alto).
# Testado no host por tools/test-kernel66-hwc-card.sh (SYSFS e SETPROP trocaveis).
SYSFS=${SYSFS:-/sys/class/drm}
SETPROP=${SETPROP:-setprop}
for alvo in pxa988-lcd simple-framebuffer; do
    for c in "$SYSFS"/card[0-9]*; do
        case ${c##*/} in *-*) continue ;; esac
        drv=$(readlink "$c/device/driver")
        case $drv in
            */$alvo)
                $SETPROP hwc.drm.device "/dev/dri/${c##*/}"
                log -p i -t kernel66 "hwc.drm.device /dev/dri/${c##*/} ($alvo)"
                exit 0 ;;
        esac
    done
done
log -p e -t kernel66 "nenhum card do pxa988-lcd nem do simple-framebuffer em $SYSFS"
exit 1
