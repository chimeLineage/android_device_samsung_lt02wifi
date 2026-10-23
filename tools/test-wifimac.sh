#!/bin/bash
# Gate test do configs/wifimac.sh com ip, log e sleep falsos: aplica o MAC do /efs em minusculas,
# espera o wlan0 aparecer, renomeia o mlan0 do mwifiex (kernel 6.6) pra wlan0 antes do MAC, e falha com
# o erro no log quando o /efs falta, o MAC e invalido, a interface nao aparece no prazo, a renomeacao
# falha ou o ip falha.
# uso: tools/test-wifimac.sh [script]   (padrao: o do device)
set -u
AQUI=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$AQUI/configs/wifimac.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
printf '#!/bin/bash\necho "$*" >> "$ESTADO/ip"\n[ -e "$ESTADO/ip-falha" ] && exit 1\ncase "$*" in *" name "*) [ -e "$ESTADO/nome-falha" ] && exit 1 ;; esac\nexit 0\n' > "$T/bin/ip"
printf '#!/bin/bash\necho "$*" >> "$ESTADO/log"\n' > "$T/bin/log"
# sleep cria o wlan0 na segunda espera quando o cenario pede (o rfkill sobe o chip depois)
printf '#!/bin/bash\nn=$(( $(cat "$ESTADO/sleeps" 2>/dev/null || echo 0) + 1 )); echo $n > "$ESTADO/sleeps"\n[ -e "$ESTADO/aparece" ] && [ $n -ge 2 ] && mkdir -p "$WIFIMAC_NET/wlan0"\nexit 0\n' > "$T/bin/sleep"
chmod +x "$T/bin/"*
falhas=0
falha() { echo "FALHA $*"; falhas=$((falhas + 1)); }
# roda <cenario> <conteudo do efs (- = sem arquivo)> <wlan0: ja|depois|nunca|mlan0> <rc esperado> <ip esperado> <log esperado (trecho)>
#      [ipfalha|nomefalha]
roda() {
    export ESTADO="$T/$1" WIFIMAC_EFS="$T/$1/mac.info" WIFIMAC_NET="$T/$1/net" WIFIMAC_ESPERA=3
    mkdir -p "$ESTADO" "$WIFIMAC_NET"
    [ "$2" != - ] && printf '%s' "$2" > "$WIFIMAC_EFS"
    case $3 in ja) mkdir "$WIFIMAC_NET/wlan0" ;; depois) : > "$ESTADO/aparece" ;; mlan0) mkdir "$WIFIMAC_NET/mlan0" ;; esac
    [ "${7:-}" = ipfalha ] && : > "$ESTADO/ip-falha"
    [ "${7:-}" = nomefalha ] && : > "$ESTADO/nome-falha"
    PATH="$T/bin:$PATH" sh "$SCRIPT" > /dev/null 2>&1; rc=$?
    ip=$(cat "$ESTADO/ip" 2>/dev/null)
    [ "$rc" = "$4" ] || { falha "$1: rc $rc (esperado $4)"; return; }
    [ "$ip" = "$5" ] || { falha "$1: ip '$ip' (esperado '$5')"; return; }
    grep -q -- "$6" "$ESTADO/log" 2>/dev/null || { falha "$1: log sem '$6': $(cat "$ESTADO/log" 2>/dev/null)"; return; }
    echo "ok   $1"
}
roda certo     'B8:5E:7B:BD:34:F6'   ja     0 'link set dev wlan0 address b8:5e:7b:bd:34:f6' 'wlan0 com b8:5e:7b:bd:34:f6'
roda espera    $'b8:5e:7b:bd:34:f6\n' depois 0 'link set dev wlan0 address b8:5e:7b:bd:34:f6' 'wlan0 com'
roda semefs    -                     ja     1 ''                                            'sem '
roda invalido  'B8:5E:7B:BD:34'      ja     1 ''                                            'MAC invalido'
roda lixo      'zz:5e:7b:bd:34:f6'   ja     1 ''                                            'MAC invalido'
roda nunca     'B8:5E:7B:BD:34:F6'   nunca  1 ''                                            'nao apareceu em 3s'
roda ipfalha   'B8:5E:7B:BD:34:F6'   ja     1 'link set dev wlan0 address b8:5e:7b:bd:34:f6' 'falhou' ipfalha
roda mlan0     'B8:5E:7B:BD:34:F6'   mlan0  0 $'link set dev mlan0 name wlan0\nlink set dev wlan0 address b8:5e:7b:bd:34:f6' 'wlan0 com b8:5e'
roda mlan0semefs -                   mlan0  1 'link set dev mlan0 name wlan0'              'sem '
roda nomefalha 'B8:5E:7B:BD:34:F6'   mlan0  1 'link set dev mlan0 name wlan0'              'renomear mlan0 pra wlan0 falhou' nomefalha
[ $falhas = 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
