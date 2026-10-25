#!/bin/bash
# Gate test do tools/kernel-pro-vendor.sh com pastas falsas do boot66: copia o zImage-dtb e o ramdisk vazio e
# escreve o LEIA.txt com o commit, as somas e os bootargs; recusa sem mexer no vendor um kernel -dirty, um
# arquivo com soma diferente da ultima do SHA256SUMS e uma pasta incompleta. <1 s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
pasta() {  # pasta <nome> <linha 1 do LEIA> [arquivo com soma errada]
    mkdir -p "$T/$1"
    for f in zImage-dtb ramdisk-empty.cpio.gz boot.img; do printf '%s %s\n' "$f" "$1" > "$T/$1/$f"; done
    printf '%s\nzImage 1 bytes\n' "$2" > "$T/$1/LEIA.txt"
    printf '/ {\n\tchosen {\n\t\tbootargs = "console=tty0 root=/dev/mmcblk0p14 lt02_bootguard.deadline=600";\n\t};\n};\n' > "$T/$1/appended.dts"
    : > "$T/$1/SHA256SUMS"
    for f in zImage-dtb ramdisk-empty.cpio.gz boot.img; do
        s=$(sha256sum "$T/$1/$f" | cut -d' ' -f1); [ "$f" = "${3:-}" ] && s=1111
        { echo "0000  $f"; echo "$s  $f"; } >> "$T/$1/SHA256SUMS"
    done
}
export VENDOR="$T/vendor"
pasta bom 'stage u1, kernel-6.6 674ed94b0e75, 2026-10-25 01:59'
bash "$DEV/tools/kernel-pro-vendor.sh" "$T/bom" > /dev/null 2>&1; confere "kernel limpo: sai 0" "$?" 0
confere "zImage-dtb copiado" "$(cat "$T/vendor/kernel/zImage-dtb")" "zImage-dtb bom"
confere "ramdisk vazio copiado com o nome do vendor" "$(cat "$T/vendor/kernel/ramdisk-vazio.cpio.gz")" "ramdisk-empty.cpio.gz bom"
confere "LEIA com o commit" "$(grep -c 'commit 674ed94b0e75' "$T/vendor/kernel/LEIA.txt")" 1
confere "LEIA com a soma do zImage-dtb" "$(grep -c "^sha256 zImage-dtb $(sha256sum "$T/bom/zImage-dtb" | cut -d' ' -f1)$" "$T/vendor/kernel/LEIA.txt")" 1
confere "LEIA com a soma do boot.img do pack-u1" "$(grep -c '^sha256 boot.img do pack-u1 ' "$T/vendor/kernel/LEIA.txt")" 1
confere "LEIA com os bootargs" "$(grep -c 'bootargs do DT: console=tty0 root=/dev/mmcblk0p14' "$T/vendor/kernel/LEIA.txt")" 1
pasta sujo 'stage u1, kernel-6.6 fcc1e6aa069d-dirty, 2026-10-24 06:28'
bash "$DEV/tools/kernel-pro-vendor.sh" "$T/sujo" > /dev/null 2>&1; confere "kernel -dirty recusado" "$?" 1
pasta soma 'stage u1, kernel-6.6 674ed94b0e75, 2026-10-25 01:59' ramdisk-empty.cpio.gz
bash "$DEV/tools/kernel-pro-vendor.sh" "$T/soma" > /dev/null 2>&1; confere "soma que nao bate recusada" "$?" 1
mkdir -p "$T/vazia"
bash "$DEV/tools/kernel-pro-vendor.sh" "$T/vazia" > /dev/null 2>&1; confere "pasta incompleta recusada" "$?" 1
confere "as recusas nao mexeram no vendor" "$(cat "$T/vendor/kernel/zImage-dtb")" "zImage-dtb bom"
[ "$falhas" = 0 ] && echo "test-kernel-pro-vendor: ok" || { echo "test-kernel-pro-vendor: $falhas falhas"; exit 1; }
