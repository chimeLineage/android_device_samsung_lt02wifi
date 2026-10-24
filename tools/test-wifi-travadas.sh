#!/bin/bash
# Gate test do tools/wifi_travadas.py com linhas reais do dmesg de 24/10 01:30 (u1-7d0864ce346e, firmware p47:
# deauth 0x24 aos 123 s e WMM_GET_STATUS 0x71 aos 470 s) mais uma versao p66 inventada aos 480 s: a contagem
# com e sem t0, o firmware do inicio e do fim, um ps_mode solto que nao conta, e as recusas. <1s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
R=$DEV/tools/wifi_travadas.py
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
cat > "$T/d" <<'FIM'
[  100.327478] mwifiex_sdio mmc2:0001:1: info: MWIFIEX VERSION: mwifiex 1.0 (14.66.35.p47) 
[  103.068859] mwifiex_sdio mmc2:0001:1: info: trying to associate to bssid bc:7f:7b:2b:66:ac
[  103.085987] mwifiex_sdio mmc2:0001:1: info: associated to bssid bc:7f:7b:2b:66:ac successfully
[  460.724137] mwifiex_sdio mmc2:0001:1: info: trying to associate to bssid bc:7f:7b:2b:66:ac
[  110.000000] mwifiex_sdio mmc2:0001:1: ps_mode=0 ps_state=0
[  123.366897] mwifiex_sdio mmc2:0001:1: mwifiex_cmd_timeout_func: Timeout cmd id = 0x24, act = 0x7fbc
[  123.372571] mwifiex_sdio mmc2:0001:1: ps_mode=1 ps_state=0
[  123.375882] mwifiex_sdio mmc2:0001:1: info: MWIFIEX VERSION: mwifiex 1.0 (14.66.35.p47) 
logd: uma linha sem tempo
[  470.886895] mwifiex_sdio mmc2:0001:1: mwifiex_cmd_timeout_func: Timeout cmd id = 0x71, act = 0x0
[  470.892619] mwifiex_sdio mmc2:0001:1: ps_mode=1 ps_state=0
[  480.000000] mwifiex_sdio mmc2:0001:1: info: MWIFIEX VERSION: mwifiex 1.0 (14.68.35.p66) 
FIM
confere "sem t0 conta as duas" "$(python3 -I "$R" "$T/d")" \
    "travadas=2 comandos=0x24,0x71 ps_mode=1,1 firmware_inicio=- firmware_fim=14.68.35.p66 associacoes=2"
confere "t0=200 so a de 470 s" "$(python3 -I "$R" "$T/d" 200)" \
    "travadas=1 comandos=0x71 ps_mode=1 firmware_inicio=14.66.35.p47 firmware_fim=14.68.35.p66 associacoes=1"
confere "t0 depois de tudo" "$(python3 -I "$R" "$T/d" 500)" \
    "travadas=0 comandos=- ps_mode=- firmware_inicio=14.68.35.p66 firmware_fim=14.68.35.p66 associacoes=0"
echo "sem tempo nenhum" > "$T/v"; python3 -I "$R" "$T/v" > /dev/null 2>&1; confere "arquivo sem dmesg sai com 2" "$?" 2
python3 -I "$R" > /dev/null 2>&1; confere "uso errado sai com 2" "$?" 2
[ "$falhas" = 0 ] && echo "test-wifi-travadas: ok" || { echo "test-wifi-travadas: $falhas falhas"; exit 1; }
