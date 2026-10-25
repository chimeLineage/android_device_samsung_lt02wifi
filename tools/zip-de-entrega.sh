#!/bin/bash
# Zip de instalacao do 17.1 pelo TWRP: o system.img (com a raiz, BOARD_BUILD_SYSTEM_ROOT_IMAGE) e o boot.img
# do build, gravados direto nas particoes que o rootdir/fstab.pxa988 da ao /system e ao /boot. O pacote OTA
# do 10 so sai com recovery.img (o fstab do releasetools vem do ramdisk dele), e um recovery construido aqui
# poderia tomar o lugar do TWRP, a rede de seguranca do tablet: este zip nao leva recovery.
# O update-binary e a checagem de aparelho vem do zip do 17.1 (ZIP171), como os zips do lt02/bootimg.sh.
# Grava <saida>/<nome>.zip e <saida>/<nome>.LEIA.txt (as somas do system.img cru e do boot.img, pra conferir
# a gravacao lendo as particoes de volta) e acrescenta as somas ao <saida>/SHA256SUMS.
# uso: tools/zip-de-entrega.sh <saida> <nome>   (OUT=<out do produto>, padrao out/target/product/lt02wifi;
#      ZIP171=<zip do 17.1>, padrao ~/Arquivo/Android/lt02wifi/boot17/b13/lineage-17.1-b13.zip;
#      SIMG2IMG=<binario>, padrao o do out/host; SYSTEM_BYTES e BOOT_BYTES, padrao os tamanhos do BoardConfig)
# Recusa: system.img ou boot.img ausentes, system.img cru com tamanho diferente do BOARD_SYSTEMIMAGE_PARTITION_SIZE,
# boot.img maior que o BOARD_BOOTIMAGE_PARTITION_SIZE, fstab sem as duas particoes. tools/test-zip-de-entrega.sh.
set -eu
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
SAIDA=${1:?uso: $0 <saida> <nome>}
NOME=${2:?uso: $0 <saida> <nome>}
OUT=${OUT:-$ROOT/out/target/product/lt02wifi}
ZIP171=${ZIP171:-$HOME/Arquivo/Android/lt02wifi/boot17/b13/lineage-17.1-b13.zip}
SIMG2IMG=${SIMG2IMG:-$ROOT/out/host/linux-x86/bin/simg2img}
erro() { echo "zip-de-entrega: $*" >&2; exit 1; }
case "$NOME" in '' | *[!A-Za-z0-9._-]*) erro "nome so com letras, numeros, . _ -" ;; esac
for f in "$OUT/system.img" "$OUT/boot.img" "$ZIP171"; do [ -f "$f" ] || erro "sem $f"; done
tam() { sed -n "s/^$1 := //p" "$DEV/BoardConfig.mk"; }
psys=${SYSTEM_BYTES:-$(tam BOARD_SYSTEMIMAGE_PARTITION_SIZE)}; pboot=${BOOT_BYTES:-$(tam BOARD_BOOTIMAGE_PARTITION_SIZE)}
blk() { awk -v m="$1" '!/^#/ && $2 == m {print $1}' "$DEV/rootdir/fstab.pxa988"; }
dsys=$(blk /system); dboot=$(blk /boot)
[ -n "$dsys" ] && [ -n "$dboot" ] || erro "fstab sem /system ou sem /boot"
T=$(mktemp -d "$SAIDA/.zip-de-entrega.XXXXXX"); trap 'rm -rf "$T"' EXIT
# o system.img do build e esparso (magia 0xed26ff3a); o updater grava bytes crus
if [ "$(od -An -tx4 -N4 "$OUT/system.img" | tr -d ' ')" = ed26ff3a ]; then
    [ -x "$SIMG2IMG" ] || erro "system.img esparso e sem $SIMG2IMG"
    "$SIMG2IMG" "$OUT/system.img" "$T/system.img"
else
    cp "$OUT/system.img" "$T/system.img"
fi
[ "$(stat -c%s "$T/system.img")" = "$psys" ] || erro "system.img cru com $(stat -c%s "$T/system.img") bytes, a particao tem $psys"
[ "$(stat -c%s "$OUT/boot.img")" -le "$pboot" ] || erro "boot.img com $(stat -c%s "$OUT/boot.img") bytes, a particao tem $pboot"
ssys=$(sha256sum "$T/system.img" | cut -d' ' -f1); sboot=$(sha256sum "$OUT/boot.img" | cut -d' ' -f1)
python3 -I - "$ZIP171" "$T/system.img" "$OUT/boot.img" "$dsys" "$dboot" "$NOME" "$T/$NOME.zip" <<'PY'
import re, sys, zipfile
zip171, system, boot, dsys, dboot, nome, saida = sys.argv[1:]
z = zipfile.ZipFile(zip171)
binary = z.read('META-INF/com/google/android/update-binary')
m = re.search(r'^assert\(getprop\("ro\.product\.device"\).*?\);$',
              z.read('META-INF/com/google/android/updater-script').decode(), re.M | re.S)
if not m:
    sys.exit(f'{zip171}: sem a checagem de aparelho no updater-script')
script = '\n'.join([m.group(0), f'ui_print("SM-T210: {nome}");',
                    f'package_extract_file("system.img", "{dsys}");', 'ui_print("system gravado");',
                    f'package_extract_file("boot.img", "{dboot}");', 'ui_print("boot gravado");', ''])
with zipfile.ZipFile(saida, 'w', zipfile.ZIP_DEFLATED) as w:
    for nome_zip, dado in (('META-INF/com/google/android/update-binary', binary),
                           ('META-INF/com/google/android/updater-script', script.encode())):
        info = zipfile.ZipInfo(nome_zip, (2009, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        w.writestr(info, dado)
    w.write(system, 'system.img')
    w.write(boot, 'boot.img')
PY
mv "$T/$NOME.zip" "$SAIDA/$NOME.zip"
cat > "$SAIDA/$NOME.LEIA.txt" <<EOF
$NOME.zip: Lineage 17.1 do SM-T210 pelo TWRP, feito por tools/zip-de-entrega.sh do device.
Grava o system.img (raiz dentro) em $dsys e o boot.img em $dboot; nao mexe no recovery (o TWRP fica) nem no /data.
sha256 do system.img cru (= sha256sum $dsys depois de gravar) $ssys
sha256 do boot.img (= os primeiros $(stat -c%s "$OUT/boot.img") bytes de $dboot) $sboot
EOF
(cd "$SAIDA" && sha256sum "$NOME.zip" "$NOME.LEIA.txt" >> SHA256SUMS)
echo "$SAIDA/$NOME.zip: system $ssys, boot $sboot"
