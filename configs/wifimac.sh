#!/system/bin/sh
# Poe no wlan0 o MAC do aparelho (/efs/wifi/.mac.info). Com o driver da Marvell embutido no kernel e
# o rfkill ligado no on boot (init.pxa988.rc), o chip sobe com o MAC padrao 00:50:43:02:fe:01; no
# stock quem passava o MAC era o MarvellWirelessDaemon, pelo init_cfg do driver. Espera o wlan0
# aparecer (o rfkill e assincrono) e aplica com a interface ainda abaixo, antes do system_server.
# No kernel 6.6 o mwifiex cria a interface de estacao como mlan0 (mwifiex/main.c, "mlan%d"), e o 17.1
# inteiro espera wlan0 (wifi.interface, o supplicant, o framework): renomeia antes do MAC.
# "wifimac.sh vigia" (o servico wifimac_vigia do kernel66.rc) faz isso no boot e de novo a cada mlan0
# que aparecer: quando o firmware trava o mwifiex reseta o cartao e a interface volta como mlan0, com o
# MAC do firmware, e o Android ficava sem Wi-Fi ate o proximo boot (23/10). Le o `ip monitor link`, sem
# sondar; um erro numa passada vai pro log e o vigia segue.
# Erro vai pro log (tag wifimac) e sai com status 1. tools/test-wifimac.sh, test-tree.sh 6ab.
EFS=${WIFIMAC_EFS:-/efs/wifi/.mac.info}
NET=${WIFIMAC_NET:-/sys/class/net}
IF=${WIFIMAC_IF:-wlan0}
ORIGEM=${WIFIMAC_ORIGEM:-mlan0}
ESPERA=${WIFIMAC_ESPERA:-20}

erro() {
    log -p e -t wifimac "$*"
    echo "wifimac: $*" >&2
    exit 1
}

aplica() {
    i=0
    while [ ! -e "$NET/$IF" ] && [ ! -e "$NET/$ORIGEM" ]; do
        i=$((i + 1))
        [ $i -gt "$ESPERA" ] && erro "$IF nao apareceu em ${ESPERA}s"
        sleep 1
    done
    if [ ! -e "$NET/$IF" ]; then
        ip link set dev "$ORIGEM" name "$IF" || erro "renomear $ORIGEM pra $IF falhou"
        log -p i -t wifimac "$ORIGEM renomeada pra $IF"
    fi

    [ -r "$EFS" ] || erro "sem $EFS"
    mac=$(tr -d ' \r\n' < "$EFS" | tr 'A-F' 'a-f')
    case $mac in
        [0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]) ;;
        *) erro "MAC invalido em $EFS: '$mac'" ;;
    esac

    ip link set dev "$IF" address "$mac" || erro "ip link set dev $IF address $mac falhou"
    log -p i -t wifimac "$IF com $mac"
}

case ${1:-} in
    vigia)
        # cada passada num subshell: o exit do erro() termina so ela
        (aplica)
        ip monitor link | while read -r linha; do
            case $linha in
                Deleted*) ;;
                *": $ORIGEM:"* | *": $ORIGEM@"*) (aplica) ;;
            esac
        done
        erro "ip monitor link terminou"
        ;;
    '') aplica ;;
    *) erro "modo desconhecido: $1 (so 'vigia' ou nada)" ;;
esac
