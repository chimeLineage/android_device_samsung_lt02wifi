#!/bin/bash
# Gate test do configs/wifimac.sh com ip, log e sleep falsos: aplica o MAC do /efs em minusculas,
# espera o wlan0 aparecer, renomeia o mlan0 do mwifiex (kernel 6.6) pra wlan0 antes do MAC, e falha com
# o erro no log quando o /efs falta, o MAC e invalido, a interface nao aparece no prazo, a renomeacao
# falha ou o ip falha. Reaplica a cada mlan0 novo (cartao resetado), segue depois de erro e sai com 1
# quando o monitor acaba (o init reinicia o servico); recusa argumento.
# uso: tools/test-wifimac.sh [script]   (padrao: o do device)
set -u
AQUI=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$AQUI/configs/wifimac.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
# ip falso: anota a chamada; o rename move a interface; "monitor link" segue o roteiro em $ESTADO/monitor,
# onde "@reset" e o cartao resetado (o wlan0 some e volta um mlan0)
cat > "$T/bin/ip" <<'X'
#!/bin/bash
echo "$*" >> "$ESTADO/ip"
[ -e "$ESTADO/ip-falha" ] && exit 1
case "$*" in
    *" name "*)
        [ -e "$ESTADO/nome-falha" ] && exit 1
        set -- $*
        [ -e "$WIFIMAC_NET/$4" ] && mv "$WIFIMAC_NET/$4" "$WIFIMAC_NET/$6" ;;
    "monitor link")
        while IFS= read -r l; do
            if [ "$l" = @reset ]; then rm -rf "$WIFIMAC_NET/wlan0"; mkdir -p "$WIFIMAC_NET/mlan0"; else echo "$l"; fi
        done < "$ESTADO/monitor" ;;
esac
exit 0
X
printf '#!/bin/bash\necho "$*" >> "$ESTADO/log"\n' > "$T/bin/log"
# sleep cria o wlan0 na segunda espera quando o cenario pede (o rfkill sobe o chip depois)
printf '#!/bin/bash\nn=$(( $(cat "$ESTADO/sleeps" 2>/dev/null || echo 0) + 1 )); echo $n > "$ESTADO/sleeps"\n[ -e "$ESTADO/aparece" ] && [ $n -ge 2 ] && mkdir -p "$WIFIMAC_NET/wlan0"\nexit 0\n' > "$T/bin/sleep"
chmod +x "$T/bin/"*
falhas=0
falha() { echo "FALHA $*"; falhas=$((falhas + 1)); }
# roda <cenario> <conteudo do efs (- = sem arquivo)> <wlan0: ja|depois|nunca|mlan0> <ip esperado> <log esperado (trecho)>
#      [ipfalha|nomefalha|-] [argumento do script]
# O script sempre termina com o monitor (sem roteiro em $ESTADO/monitor ele acaba logo), entao sai com 1
# e o ip termina com o "monitor link", a nao ser que ele recuse o argumento antes.
roda() {
    export ESTADO="$T/$1" WIFIMAC_EFS="$T/$1/mac.info" WIFIMAC_NET="$T/$1/net" WIFIMAC_ESPERA=3
    mkdir -p "$ESTADO" "$WIFIMAC_NET"
    [ -e "$ESTADO/monitor" ] || : > "$ESTADO/monitor"
    [ "$2" != - ] && printf '%s' "$2" > "$WIFIMAC_EFS"
    case $3 in ja) mkdir "$WIFIMAC_NET/wlan0" ;; depois) : > "$ESTADO/aparece" ;; mlan0) mkdir "$WIFIMAC_NET/mlan0" ;; esac
    [ "${6:-}" = ipfalha ] && : > "$ESTADO/ip-falha"
    [ "${6:-}" = nomefalha ] && : > "$ESTADO/nome-falha"
    PATH="$T/bin:$PATH" sh "$SCRIPT" ${7:+"$7"} > /dev/null 2>&1; rc=$?
    ip=$(cat "$ESTADO/ip" 2>/dev/null)
    [ "$rc" = 1 ] || { falha "$1: rc $rc (esperado 1)"; return; }
    [ "$ip" = "$4" ] || { falha "$1: ip '$ip' (esperado '$4')"; return; }
    grep -q -- "$5" "$ESTADO/log" 2>/dev/null || { falha "$1: log sem '$5': $(cat "$ESTADO/log" 2>/dev/null)"; return; }
    echo "ok   $1"
}
M='link set dev wlan0 address b8:5e:7b:bd:34:f6'
roda certo     'B8:5E:7B:BD:34:F6'   ja     "$M"$'\nmonitor link'                        'wlan0 com b8:5e:7b:bd:34:f6'
roda espera    $'b8:5e:7b:bd:34:f6\n' depois "$M"$'\nmonitor link'                        'wlan0 com'
roda semefs    -                     ja     'monitor link'                                 'sem '
roda invalido  'B8:5E:7B:BD:34'      ja     'monitor link'                                 'MAC invalido'
roda lixo      'zz:5e:7b:bd:34:f6'   ja     'monitor link'                                 'MAC invalido'
roda nunca     'B8:5E:7B:BD:34:F6'   nunca  'monitor link'                                 'nao apareceu em 3s'
roda ipfalha   'B8:5E:7B:BD:34:F6'   ja     "$M"$'\nmonitor link'                        'falhou' ipfalha
roda mlan0     'B8:5E:7B:BD:34:F6'   mlan0  $'link set dev mlan0 name wlan0\n'"$M"$'\nmonitor link' 'wlan0 com b8:5e'
roda mlan0semefs -                   mlan0  $'link set dev mlan0 name wlan0\nmonitor link' 'sem '
roda nomefalha 'B8:5E:7B:BD:34:F6'   mlan0  $'link set dev mlan0 name wlan0\nmonitor link' 'renomear mlan0 pra wlan0 falhou' nomefalha
# a passada do boot, depois o cartao resetado pelo mwifiex (o wlan0 sai, um mlan0 novo entra) e a passada
# de novo; os eventos do proprio rename e o do wlan0 sao ignorados
mkdir -p "$T/vigia" "$T/vigiaerro"
printf '%s\n' '8: wlan0: <BROADCAST,MULTICAST> mtu 1500' 'Deleted 8: wlan0: <BROADCAST,MULTICAST> mtu 1500' @reset \
    '9: mlan0: <BROADCAST,MULTICAST> mtu 1500' > "$T/vigia/monitor"
cp "$T/vigia/monitor" "$T/vigiaerro/monitor"
roda vigia     'B8:5E:7B:BD:34:F6'   mlan0  "link set dev mlan0 name wlan0"$'\n'"$M"$'\nmonitor link\n'"link set dev mlan0 name wlan0"$'\n'"$M" \
    'ip monitor link terminou'
grep -c 'wlan0 com b8:5e' "$T/vigia/log" | grep -qx 2 && echo "ok   vigia: o MAC voltou depois do reset" || falha "vigia: MAC nao aplicado duas vezes"
# um erro numa passada (sem o /efs) nao derruba o vigia: a segunda passada roda e o monitor segue ate o fim
roda vigiaerro -                     mlan0  $'link set dev mlan0 name wlan0\nmonitor link\nlink set dev mlan0 name wlan0' \
    'ip monitor link terminou'
grep -c 'sem ' "$T/vigiaerro/log" | grep -qx 2 && echo "ok   vigiaerro: as duas passadas deram o erro e o vigia seguiu" || falha "vigiaerro: erro nao repetido"
# argumento recusado antes de qualquer passada
export ESTADO="$T/argumento" WIFIMAC_EFS="$T/argumento/mac.info" WIFIMAC_NET="$T/argumento/net"
mkdir -p "$ESTADO" "$WIFIMAC_NET/wlan0"
PATH="$T/bin:$PATH" sh "$SCRIPT" vigia > /dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && [ ! -e "$ESTADO/ip" ] && grep -q 'sem argumentos' "$ESTADO/log" \
    && echo "ok   argumento: recusado sem tocar na interface" || falha "argumento: rc $rc, ip $(cat "$ESTADO/ip" 2>/dev/null)"
[ $falhas = 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
