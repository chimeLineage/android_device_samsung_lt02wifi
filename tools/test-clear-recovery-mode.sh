#!/bin/bash
# Testes do clear_recovery_mode no host: PARAM e RTC falsos em arquivos esparsos.
# uso: tools/test-clear-recovery-mode.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }

cc -O2 -Wall -Werror -o "$T/crm" "$DEV/clear_recovery_mode/clear_recovery_mode.c" || { echo "FALHA compilar"; exit 1; }

VB=$((0x7f0010))
BR0=$((0xd4010014))
param() { # param <valid_boot>: PARAM de 8 MB com a struct preenchida como no aparelho
    truncate -s 8M "$T/param"
    printf '\x21\x43\x65\x87' | dd of="$T/param" conv=notrunc status=none
    printf '\x01\x02\x02\x02' | dd of="$T/param" bs=1 seek=$((0x7f0035)) conv=notrunc status=none
    printf "\\x$(printf %02x "$1")" | dd of="$T/param" bs=1 seek=$VB conv=notrunc status=none
}
byte() { od -An -tu1 -j "$2" -N1 "$1" | tr -d ' '; }
rtc() { # rtc <hex de 4 bytes little endian>: /dev/mem falso com o RTC_BR0
    rm -f "$T/mem"; truncate -s $((0xd4011000)) "$T/mem"
    printf "$1" | dd of="$T/mem" bs=1 seek=$BR0 conv=notrunc status=none
}
word() { od -An -tx4 -j $BR0 -N4 "$T/mem" | tr -d ' '; }

# 1. valid_boot 0 vira 1 e nada mais muda
param 0; cp "$T/param" "$T/esperado"; printf '\x01' | dd of="$T/esperado" bs=1 seek=$VB conv=notrunc status=none
"$T/crm" --param "$T/param" --mem none >/dev/null; rc=$?
[ $rc -eq 0 ] && cmp -s "$T/param" "$T/esperado" && ok "valid_boot 0 -> 1, resto igual" || falha "valid_boot 0 -> 1 (rc=$rc)"

# 2. Rodar de novo nao muda nada
"$T/crm" --param "$T/param" --mem none >/dev/null; rc=$?
[ $rc -eq 0 ] && cmp -s "$T/param" "$T/esperado" && ok "idempotente" || falha "segunda passada mudou a PARAM (rc=$rc)"

# 3. Valor inesperado: sai 4 e nao grava
param 7; cp "$T/param" "$T/antes"
"$T/crm" --param "$T/param" --mem none >/dev/null; rc=$?
[ $rc -eq 4 ] && cmp -s "$T/param" "$T/antes" && ok "valid_boot=7 recusado sem gravar" || falha "valid_boot=7 (rc=$rc)"

# 4. -n so le
param 0; cp "$T/param" "$T/antes"
"$T/crm" -n --param "$T/param" --mem none >/dev/null; rc=$?
[ $rc -eq 0 ] && cmp -s "$T/param" "$T/antes" && ok "-n nao grava" || falha "-n gravou (rc=$rc)"

# 5. RTC_BR0 sem bootguard (TWRP, kernel antigo): "reco" vira 0; outro valor fica
SEM=(--bootguard "$T/sem-bootguard")
param 1; rtc '\x6f\x63\x65\x72'
"$T/crm" --param "$T/param" --mem "$T/mem" "${SEM[@]}" >/dev/null; rc=$?
[ $rc -eq 0 ] && [ "$(word)" = 00000000 ] && ok "RTC_BR0 reco -> 0" || falha "RTC_BR0 reco ficou $(word) (rc=$rc)"
rtc '\x78\x56\x34\x12'
"$T/crm" --param "$T/param" --mem "$T/mem" "${SEM[@]}" >/dev/null
[ "$(word)" = 12345678 ] && ok "RTC_BR0 com outro valor fica" || falha "RTC_BR0 mudou para $(word)"

# 5b. Bootguard do kernel armado: o "reco" e dele (leva um panic do boot pro TWRP), fica;
#     desarmado, limpa; ilegivel, fica e sai 1 com o erro no log
echo 1 > "$T/armed"; rtc '\x6f\x63\x65\x72'
saida=$("$T/crm" --param "$T/param" --mem "$T/mem" --bootguard "$T/armed"); rc=$?
[ $rc -eq 0 ] && [ "$(word)" = 7265636f ] && echo "$saida" | grep -q "RTC_BR0=reco do bootguard armado, fica" \
    && ok "bootguard armado: reco fica" || falha "bootguard armado: RTC_BR0=$(word) rc=$rc saida=[$saida]"
echo 0 > "$T/armed"
"$T/crm" --param "$T/param" --mem "$T/mem" --bootguard "$T/armed" >/dev/null; rc=$?
[ $rc -eq 0 ] && [ "$(word)" = 00000000 ] && ok "bootguard desarmado: reco -> 0" || falha "bootguard desarmado: RTC_BR0=$(word) rc=$rc"
echo 1 > "$T/armed"; chmod 000 "$T/armed"; rtc '\x6f\x63\x65\x72'
saida=$("$T/crm" --param "$T/param" --mem "$T/mem" --bootguard "$T/armed"); rc=$?
[ $rc -eq 1 ] && [ "$(word)" = 7265636f ] && echo "$saida" | grep -q "abrir $T/armed: Permission denied" \
    && ok "bootguard ilegivel: reco fica, sai 1" || falha "bootguard ilegivel: RTC_BR0=$(word) rc=$rc saida=[$saida]"
rm -f "$T/mem" "$T/armed"

# 6. --arm-twrp: o script so usa comandos que o ORS do TWRP conhece, chama este
#    binario e termina num comando desconhecido (senao o TWRP reinicia sozinho)
mkdir "$T/cache"
"$T/crm" --param "$T/param" --mem none --arm-twrp "$T/cache" >/dev/null; rc=$?
ors=$T/cache/recovery/openrecoveryscript
if [ $rc -eq 0 ] && [ -f "$ors" ] && [ ! -e "$ors.tmp" ]; then
    # Comandos do openrecoveryscript.cpp do TWRP android-9.0 (3.7)
    conhecidos=" backup cmd decrypt fixcontexts fixpermissions fixperms format install mkdir mount print reboot remountrw restore set sideload umount unmount wipe "
    cmds=$(awk '{print $1}' "$ors")
    ultimo=$(echo "$cmds" | tail -1)
    antes=$(echo "$cmds" | head -n -1)
    ruins=$(for c in $antes; do case "$conhecidos" in *" $c "*) ;; *) echo "$c";; esac; done)
    case "$conhecidos" in *" $ultimo "*) desconhecido=nao;; *) desconhecido=sim;; esac
    if [ -z "$ruins" ] && [ $desconhecido = sim ] && ! grep -q '^reboot' "$ors"; then
        ok "openrecoveryscript armado e para no TWRP"
    else
        falha "openrecoveryscript: desconhecidos antes do fim=[$ruins] ultimo=$ultimo"
    fi
    # O cmd acha o binario nos tres layouts do TWRP (ate o 9; system com raiz do 10 montada em
    # /system; system_root) e falha alto sem ele. Roda o comando com o / trocado por $T/raiz.
    linha=$(sed -n 's/^cmd //p' "$ors")
    acha=""
    for lugar in system/bin system/system/bin system_root/system/bin nenhum; do
        rm -rf "$T/raiz"; mkdir -p "$T/raiz"
        if [ $lugar != nenhum ]; then
            mkdir -p "$T/raiz/$lugar"
            printf '#!/bin/sh\necho rodou %s\n' "$lugar" > "$T/raiz/$lugar/clear_recovery_mode"
            chmod +x "$T/raiz/$lugar/clear_recovery_mode"
        fi
        # so o comeco de cada caminho (depois de espaco): /system/system/bin vira $T/raiz/system/system/bin
        saida=$(sh -c "$(echo "$linha" | sed "s# /system# $T/raiz/system#g")" 2>&1); r=$?
        case "$lugar:$r:$saida" in
            nenhum:1:*"nao achado"*) acha="$acha ok-sem" ;;
            nenhum:*) acha="$acha FALHA-sem($r)" ;;
            *:0:"rodou $lugar") acha="$acha ok" ;;
            *) acha="$acha FALHA-$lugar($r:$saida)" ;;
        esac
    done
    case "$acha" in
        *FALHA*) falha "cmd do openrecoveryscript:$acha" ;;
        *) ok "cmd acha o clear_recovery_mode em /system/bin, /system/system/bin e /system_root/system/bin, e falha sem ele" ;;
    esac
else
    falha "--arm-twrp (rc=$rc)"
fi

# 7. --watch rearma quando o script some (o handleAftermath apaga no BOOT_COMPLETED)
volta() { for i in $(seq 30); do [ -f "$ors" ] && return 0; sleep 0.1; done; return 1; }
rm -rf "$T/cache"; mkdir "$T/cache"
"$T/crm" --param "$T/param" --mem none --arm-twrp "$T/cache" --watch >/dev/null 2>&1 &
pid=$!
if volta; then
    rm -f "$ors"; volta && r1=sim || r1=nao
    rm -f "$ors"; volta && r2=sim || r2=nao
    [ $r1 = sim ] && [ $r2 = sim ] && ok "--watch rearma depois de apagado (2 vezes)" \
        || falha "--watch nao rearmou (1a: $r1, 2a: $r2)"
else
    falha "--watch nao armou no inicio"
fi
kill $pid 2>/dev/null; wait $pid 2>/dev/null

"$T/crm" --param "$T/param" --mem none --watch >/dev/null 2>&1; rc=$?
[ $rc -eq 2 ] && ok "--watch sem --arm-twrp recusado" || falha "--watch sem --arm-twrp (rc=$rc)"

# 8. Sem --param: o primeiro da lista que existe (no Android do 6.6 o /dev/block/by-name, no TWRP do 3.4 o nome de
#    plataforma); sem nenhum, sai 1 com a lista no log e ainda arma o TWRP. Ate 25/10 so havia o do 3.4.
cc -O2 -Wall -Werror -DPARAM_PATHS="\"$T/a/PARAM\", \"$T/b/PARAM\"" -o "$T/crm-lista" \
    "$DEV/clear_recovery_mode/clear_recovery_mode.c" || falha "compilar com -DPARAM_PATHS"
mkdir -p "$T/a" "$T/b"
param 0; cp "$T/param" "$T/b/PARAM"
"$T/crm-lista" --mem none >/dev/null; rc=$?
[ $rc -eq 0 ] && [ "$(byte "$T/b/PARAM" $VB)" = 1 ] && ok "sem --param: acha o segundo da lista" || falha "segundo da lista (rc=$rc)"
param 0; cp "$T/param" "$T/a/PARAM"; cp "$T/param" "$T/b/PARAM"
"$T/crm-lista" --mem none >/dev/null; rc=$?
[ $rc -eq 0 ] && [ "$(byte "$T/a/PARAM" $VB)" = 1 ] && [ "$(byte "$T/b/PARAM" $VB)" = 0 ] \
    && ok "sem --param: o primeiro da lista ganha" || falha "primeiro da lista (rc=$rc)"
rm -f "$T/a/PARAM" "$T/b/PARAM"; rm -rf "$T/cache"; mkdir "$T/cache"
saida=$("$T/crm-lista" --mem none --arm-twrp "$T/cache"); rc=$?
[ $rc -eq 1 ] && echo "$saida" | grep -q "PARAM nao achada em $T/a/PARAM, $T/b/PARAM" && [ -f "$T/cache/recovery/openrecoveryscript" ] \
    && ok "sem PARAM nenhuma: sai 1 com a lista e arma o TWRP" || falha "sem PARAM (rc=$rc saida=[$saida])"

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
