#!/bin/bash
# Gate test do HAL de energia (power/): compila o PowerBoost de verdade no host, com AddressSanitizer
# e UBSan, e roda o tools/test-power-lt02wifi.cpp (sysfs falso, relogio na mao, politica do device).
# Confere tambem que cada no do powerboost.conf e do powerboost-6.6.conf tem chown system no
# init.pxa988.rc: o HAL roda como system e um no sem chown so falharia no tablet.
# uso: tools/test-power-lt02wifi.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0

if g++ -std=gnu++17 -g -O1 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all \
       -I"$DEV/power" "$DEV/power/PowerBoost.cpp" "$DEV/tools/test-power-lt02wifi.cpp" -o "$T/teste"; then
    "$T/teste" "$T" "$DEV/power/powerboost.conf" "$DEV/power/powerboost-6.6.conf" 2>/dev/null || falhas=$((falhas + 1))
else
    echo "FALHA compilar o PowerBoost no host"; falhas=$((falhas + 1))
fi

sem_chown=""
for no in $(awk '$1 == "no" {print $2}' "$DEV/power/powerboost.conf" "$DEV/power/powerboost-6.6.conf"); do
    grep -qE "^[[:space:]]*chown system [a-z]+ $no\$" "$DEV/rootdir/init.pxa988.rc" || sem_chown="$sem_chown $no"
done
[ -z "$sem_chown" ] && echo "ok    todo no das duas politicas tem chown system no init.pxa988.rc" \
    || { echo "FALHA sem chown system no init.pxa988.rc:$sem_chown"; falhas=$((falhas + 1)); }

# Os nos de tela do 6.6 sao do sysfs de verdade com glob: o ueventd.pxa988.rc tem que dar a escrita ao
# system no caminho do dispositivo (o /sys/bus/i2c/devices/1-0020 e link pro do platform)
dev66=/sys/devices/platform/soc/d4000000.apb/d4010800.i2c/i2c-1/1-0020
sem_uevent=""
for no in $(awk '$1 == "tela" {print $2}' "$DEV/power/powerboost-6.6.conf"); do
    attr=${no##*/}; dir=${no%/*}; dir=$dev66${dir#/sys/bus/i2c/devices/1-0020}
    grep -qE "^${dir//\*/\\*}[[:space:]]+$attr[[:space:]]+0664[[:space:]]+system[[:space:]]+system\$" \
        "$DEV/rootdir/ueventd.pxa988.rc" || sem_uevent="$sem_uevent $no"
done
[ -z "$sem_uevent" ] && echo "ok    todo no de tela do powerboost-6.6.conf tem a regra do ueventd" \
    || { echo "FALHA sem regra no ueventd.pxa988.rc:$sem_uevent"; falhas=$((falhas + 1)); }

[ $falhas = 0 ] && echo PASSOU || { echo "FALHOU ($falhas)"; exit 1; }
