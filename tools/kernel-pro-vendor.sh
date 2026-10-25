#!/bin/bash
# Leva um kernel 6.6 empacotado (lt02/build.sh u1 + lt02/tools/pack-u1.sh, uma pasta do
# ~/Arquivo/Android/lt02wifi/boot66) pro vendor/samsung/lt02wifi/kernel: o zImage-dtb (TARGET_PREBUILT_KERNEL,
# com os argumentos no DT) e o ramdisk vazio que o BOARD_MKBOOTIMG_ARGS poe no boot.img, como o pack-u1 faz.
# O LEIA.txt de la guarda o commit, as somas, a do boot.img do pack-u1 (o build tem que dar o mesmo kernel,
# o mesmo ramdisk e os mesmos enderecos: test-tree.sh 6q) e os argumentos do DT.
# Recusa: pasta sem algum dos arquivos; kernel de arvore suja (-dirty no LEIA.txt); arquivo cuja soma nao e a
# ultima registrada no SHA256SUMS da pasta.
# uso: tools/kernel-pro-vendor.sh <pasta do boot66>   (VENDOR=<dir>, padrao vendor/samsung/lt02wifi da arvore)
# tools/test-kernel-pro-vendor.sh testa no host.
set -eu
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
E=${1:?uso: $0 <pasta do boot66>}
VENDOR=${VENDOR:-$ROOT/vendor/samsung/lt02wifi}
erro() { echo "kernel-pro-vendor: $*" >&2; exit 1; }
for f in zImage-dtb ramdisk-empty.cpio.gz boot.img LEIA.txt SHA256SUMS appended.dts; do
    [ -f "$E/$f" ] || erro "sem $E/$f"
done
linha=$(head -1 "$E/LEIA.txt")
case $linha in
    *kernel-6.6\ *-dirty*) erro "kernel de arvore suja: $linha" ;;
    *kernel-6.6\ *) ;;
    *) erro "LEIA.txt sem o commit do kernel: $linha" ;;
esac
commit=$(echo "$linha" | sed -n 's/.*kernel-6.6 \([0-9a-f]*\).*/\1/p')
soma() {  # soma <arquivo>: a sha256, se for a ultima que o SHA256SUMS da pasta registra pra ele
    s=$(sha256sum "$E/$1" | cut -d' ' -f1)
    r=$(awk -v f="$1" '$2 == f {s = $1} END {print s}' "$E/SHA256SUMS")
    [ "$s" = "$r" ] || erro "$1 com soma $s, o SHA256SUMS registra ${r:-nada}"
    echo "$s"
}
sk=$(soma zImage-dtb); sr=$(soma ramdisk-empty.cpio.gz); sb=$(soma boot.img)
args=$(sed -n 's/^[[:space:]]*bootargs = "\(.*\)";/\1/p' "$E/appended.dts" | head -1)
[ -n "$args" ] || erro "sem bootargs no $E/appended.dts"
mkdir -p "$VENDOR/kernel"
cp "$E/zImage-dtb" "$VENDOR/kernel/zImage-dtb"
cp "$E/ramdisk-empty.cpio.gz" "$VENDOR/kernel/ramdisk-vazio.cpio.gz"
cat > "$VENDOR/kernel/LEIA.txt" <<EOF
Kernel 6.6 do SM-T210 (lt02wifi), estagio u1: o zImage-dtb (TARGET_PREBUILT_KERNEL) e o ramdisk vazio do
boot.img que o build do 17.1 monta (BOARD_MKBOOTIMG_ARGS), no formato do lt02/tools/pack-u1.sh.
Fonte: ~/Arquivo/Android/lt02wifi/src/kernel-6.6, branch lt02wifi, commit $commit.
Feito por lt02/build.sh u1 e lt02/tools/pack-u1.sh em $(basename "$E"); trazido por tools/kernel-pro-vendor.sh do device.
$linha
sha256 zImage-dtb $sk
sha256 ramdisk-vazio.cpio.gz $sr
sha256 boot.img do pack-u1 $sb
bootargs do DT: $args
EOF
echo "vendor/kernel: $commit, zImage-dtb $sk"
