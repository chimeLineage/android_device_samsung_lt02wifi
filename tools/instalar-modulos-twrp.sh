#!/bin/bash
# Grava arquivos do out/ no system do tablet pelo TWRP, sem build de zip (regra de bring-up do
# DraVee: edicao direta, com copia do que havia e registro no PROGRESSO-aogo.md). Monta o SYSTEM
# (mmcblk0p14) em /mnt/s, guarda em <copia>/ o que cada caminho tinha (ou anota que nao existia),
# copia o novo e poe dono root e o rotulo SELinux que o arquivo ja tinha, ou o de um vizinho do
# mesmo diretorio quando e novo (o chcon do TWRP volta 1 mesmo quando o rotulo ja esta certo:
# confere pelo ls -Z, nao pelo codigo).
# Links simbolicos do out/ viram links no tablet. Confere o sha256 de cada arquivo depois.
# O adbd do TWRP sempre sai com 0: tudo e julgado pela saida.
#
# uso: tools/instalar-modulos-twrp.sh <copia> <caminho no system>[=<origem>]...
#      caminho no system como no out: system/lib/egl/libGLES_mesa.so -> /system/lib/egl/... do
#      tablet (o system.img traz a raiz; /system/... e /mnt/s/system/...); root/<arquivo> e a raiz
#      dessa imagem, o / do tablet (root/ueventd.pxa988.rc -> /mnt/s/ueventd.pxa988.rc, o out o
#      guarda em root/); =<origem> grava outro arquivo do host no lugar do out (um rc do device
#      que so o build do zip copiaria)
#   env: OUT (padrao out/target/product/lt02wifi da arvore), SERIAL (padrao 4100dca096e1a000)
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
OUT=${OUT:-$ROOT/out/target/product/lt02wifi}
SERIAL=${SERIAL:-4100dca096e1a000}
PROG=$HOME/Arquivo/Android/lt02wifi/PROGRESSO-aogo.md
A=(adb -s "$SERIAL")
COPIA=${1:?uso: instalar-modulos-twrp.sh <copia> <caminho no system>...}
shift
[ $# -gt 0 ] || { echo "nenhum caminho"; exit 2; }
[ "$("${A[@]}" get-state 2>/dev/null)" = recovery ] || { echo "tablet fora do TWRP"; exit 2; }
origem() { case $1 in *=*) echo "${1#*=}" ;; *) echo "$OUT/$1" ;; esac; }
for a in "$@"; do
    c=${a%%=*}; o=$(origem "$a")
    case $c in system/*|root/?*) ;; *) echo "caminho fora do system: $c"; exit 2 ;; esac
    [ -e "$o" ] || [ -L "$o" ] || { echo "nao existe: $o"; exit 2; }
done
mkdir -p "$COPIA"
sh_remoto() { "${A[@]}" shell "$1" 2>&1 | tr -d '\r'; }
r=$(sh_remoto 'mkdir -p /mnt/s; grep -q " /mnt/s " /proc/mounts || mount -t ext4 /dev/block/mmcblk0p14 /mnt/s; grep -q " /mnt/s " /proc/mounts && echo MONTADO')
[ "$r" = MONTADO ] || { echo "nao montou o SYSTEM: $r"; exit 1; }
falhas=0; feitos=""
for a in "$@"; do
    c=${a%%=*}; o=$(origem "$a")
    case $c in root/*) alvo=/mnt/s/${c#root/} ;; *) alvo=/mnt/s/$c ;; esac
    dir=$(dirname "$alvo")
    antes=$(sh_remoto "if [ -L '$alvo' ]; then echo LINK; elif [ -f '$alvo' ]; then sha256sum '$alvo' | cut -c1-12; else echo NOVO; fi")
    case $antes in
        NOVO|LINK) echo "$c: $antes" >> "$COPIA/antes.txt" ;;
        *) "${A[@]}" pull "$alvo" "$COPIA/$(echo "$c" | tr / _)" > /dev/null 2>&1 \
               && echo "$c: $antes" >> "$COPIA/antes.txt" \
               || { echo "FALHA $c: copia do antigo"; falhas=$((falhas + 1)); continue; } ;;
    esac
    sh_remoto "mkdir -p '$dir'" > /dev/null
    if [ -L "$o" ]; then
        dest=$(readlink "$o")
        r=$(sh_remoto "rm -f '$alvo'; ln -s '$dest' '$alvo' && [ \"\$(readlink '$alvo')\" = '$dest' ] && echo OK")
        [ "$r" = OK ] && { echo "ok    $c -> $dest"; feitos="$feitos $c(link)"; } \
            || { echo "FALHA $c: link ($r)"; falhas=$((falhas + 1)); }
        continue
    fi
    "${A[@]}" push "$o" /tmp/modulo > /dev/null 2>&1 || { echo "FALHA $c: push"; falhas=$((falhas + 1)); continue; }
    # arquivo que ja existia fica com o rotulo dele (o /system/bin/sdcard e sdcardd_exec, nao o
    # system_file dos vizinhos: 21/10); novo leva o de um vizinho; diretorio sem vizinho (acabou
    # de nascer), o do proprio diretorio
    viz=$(sh_remoto "ls '$dir' | grep -v '^$(basename "$c")\$' | head -1")
    if [ "$antes" != NOVO ]; then
        rot=$(sh_remoto "ls -Z '$alvo'" | grep -o 'u:object_r:[a-z0-9_]*:s0' | head -1)
    elif [ -n "$viz" ]; then
        rot=$(sh_remoto "ls -Zd '$dir/$viz'" | grep -o 'u:object_r:[a-z0-9_]*:s0' | head -1)
    else
        rot=$(sh_remoto "ls -Zd '$dir'" | grep -o 'u:object_r:[a-z0-9_]*:s0' | head -1)
    fi
    [ -n "$rot" ] || { echo "FALHA $c: sem rotulo de referencia em $dir"; falhas=$((falhas + 1)); continue; }
    modo=644; [ -x "$o" ] && case $c in */bin/*|*.sh) modo=755 ;; esac
    sh_remoto "cp /tmp/modulo '$alvo' && chown 0:0 '$alvo' && chmod $modo '$alvo'; chcon $rot '$alvo'" > /dev/null
    novo=$(sh_remoto "sha256sum '$alvo' | cut -d' ' -f1")
    tem=$(sh_remoto "ls -Z '$alvo'" | grep -o 'u:object_r:[a-z0-9_]*:s0' | head -1)
    if [ "$novo" = "$(sha256sum "$o" | cut -d' ' -f1)" ] && [ "$tem" = "$rot" ]; then
        echo "ok    $c ($antes -> ${novo:0:12}, $rot)"
        feitos="$feitos $c(${novo:0:12})"
    else
        echo "FALHA $c: sha ${novo:0:12} rotulo $tem (queria $rot)"; falhas=$((falhas + 1))
    fi
done
sh_remoto 'sync; umount /mnt/s' > /dev/null
[ -n "$feitos" ] && echo "$(date '+%m-%d %H:%M') ESCRITA SYSTEM (direto pelo TWRP, instalar-modulos-twrp.sh):$feitos; antes em $COPIA" >> "$PROG"
[ $falhas = 0 ] || { echo "$falhas falha(s)"; exit 1; }
