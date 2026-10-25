#!/bin/bash
# Gate test do tools/zip-de-entrega.sh com um out/ e um zip do 17.1 falsos (imagens de poucos KB, os
# tamanhos de particao pelo SYSTEM_BYTES e BOOT_BYTES): o zip leva o update-binary do 17.1, a checagem de
# aparelho, as duas gravacoes nas particoes do fstab e as imagens; um system.img esparso passa pelo simg2img;
# o LEIA tem as somas; recusa system.img com tamanho errado, boot.img maior que a particao e out/ sem
# boot.img. <1 s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
mkdir -p "$T/out" "$T/saida" "$T/bin"
head -c 4096 /dev/urandom > "$T/out/system.img"; head -c 1024 /dev/urandom > "$T/out/boot.img"
python3 -I - "$T/zip171.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('META-INF/com/google/android/update-binary', b'BINARIO')
    z.writestr('META-INF/com/google/android/updater-script',
               'assert(getprop("ro.product.device") == "lt02wifi" || abort("E3004: nao e lt02wifi"););\nformat("x");\n')
PY
# simg2img falso: o "esparso" aqui e a magia seguida dos bytes crus
printf '#!/bin/bash\ntail -c +5 "$1" > "$2"\n' > "$T/bin/simg2img"; chmod +x "$T/bin/simg2img"
export OUT="$T/out" ZIP171="$T/zip171.zip" SIMG2IMG="$T/bin/simg2img" SYSTEM_BYTES=4096 BOOT_BYTES=2048
bash "$DEV/tools/zip-de-entrega.sh" "$T/saida" teste > /dev/null 2>&1; confere "zip feito" "$?" 0
saida=$(python3 -I - "$T/saida/teste.zip" "$T/out" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); s = z.read('META-INF/com/google/android/updater-script').decode()
print('binario', z.read('META-INF/com/google/android/update-binary') == b'BINARIO')
print('assert', s.startswith('assert(getprop("ro.product.device") == "lt02wifi"'))
print('system', 'package_extract_file("system.img", "/dev/block/mmcblk0p14");' in s)
print('boot', 'package_extract_file("boot.img", "/dev/block/mmcblk0p9");' in s)
print('format', 'format(' in s)
print('imagens', z.read('system.img') == open(sys.argv[2] + '/system.img', 'rb').read()
      and z.read('boot.img') == open(sys.argv[2] + '/boot.img', 'rb').read())
PY
)
for k in binario assert system boot imagens; do confere "zip: $k" "$(echo "$saida" | sed -n "s/^$k //p")" True; done
confere "zip: so a checagem de aparelho do 17.1, sem o resto do script dele" "$(echo "$saida" | sed -n 's/^format //p')" False
confere "LEIA com a soma do system.img cru" "$(grep -c "$(sha256sum "$T/out/system.img" | cut -d' ' -f1)" "$T/saida/teste.LEIA.txt")" 1
confere "SHA256SUMS com o zip" "$(grep -c ' teste.zip$' "$T/saida/SHA256SUMS")" 1
# esparso: a magia 0xed26ff3a (little endian) antes dos 4096 bytes
{ printf '\x3a\xff\x26\xed'; cat "$T/out/system.img"; } > "$T/out/esparso"; cp "$T/out/system.img" "$T/cru"; mv "$T/out/esparso" "$T/out/system.img"
bash "$DEV/tools/zip-de-entrega.sh" "$T/saida" esparso > /dev/null 2>&1; confere "esparso: zip feito" "$?" 0
confere "esparso: o zip leva o cru" "$(python3 -I -c "import sys,zipfile; print(zipfile.ZipFile(sys.argv[1]).read('system.img') == open(sys.argv[2],'rb').read())" "$T/saida/esparso.zip" "$T/cru")" True
cp "$T/cru" "$T/out/system.img"
SYSTEM_BYTES=8192 bash "$DEV/tools/zip-de-entrega.sh" "$T/saida" errado > /dev/null 2>&1; confere "system.img com tamanho errado recusado" "$?" 1
BOOT_BYTES=512 bash "$DEV/tools/zip-de-entrega.sh" "$T/saida" grande > /dev/null 2>&1; confere "boot.img maior que a particao recusado" "$?" 1
rm "$T/out/boot.img"
bash "$DEV/tools/zip-de-entrega.sh" "$T/saida" semboot > /dev/null 2>&1; confere "sem boot.img recusado" "$?" 1
confere "as recusas nao deixaram zip" "$(ls "$T/saida" | grep -c -e errado -e grande -e semboot)" 0
[ "$falhas" = 0 ] && echo "test-zip-de-entrega: ok" || { echo "test-zip-de-entrega: $falhas falhas"; exit 1; }
