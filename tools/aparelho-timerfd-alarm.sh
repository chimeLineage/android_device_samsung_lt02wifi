#!/bin/bash
# Teste de aparelho do timerfd com relogio de alarme (tools/timerfd-alarm.c): compila com o clang
# da arvore contra as libs do out/, manda pro tablet e roda como root. Precisa do tablet no
# sistema com adb root. No kernel sem o backport de 6cffe00f/11ffa9d6 tem que falhar com EINVAL.
# uso: tools/aparelho-timerfd-alarm.sh   (S = serial do adb, padrao o do SM-T210)
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
S=${S:-4100dca096e1a000}
CL=$ROOT/prebuilts/clang/host/linux-x86/clang-4053586
GB=$ROOT/prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9/arm-linux-androideabi/bin
OBJ=$ROOT/out/target/product/lt02wifi/obj/lib
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

"$CL/bin/clang" --target=armv7a-linux-androideabi -mthumb -O2 -fPIE -pie -nostdlib -nostdinc \
    -B"$GB" -isystem "$CL/lib64/clang/5.0/include" -isystem "$ROOT/bionic/libc/include" \
    -isystem "$ROOT/bionic/libc/kernel/uapi" -isystem "$ROOT/bionic/libc/kernel/uapi/asm-arm" \
    -isystem "$ROOT/bionic/libc/kernel/android/uapi" \
    -Wl,--dynamic-linker=/system/bin/linker -Wl,-rpath-link="$OBJ" \
    "$OBJ/crtbegin_dynamic.o" "$DEV/tools/timerfd-alarm.c" -L"$OBJ" -lc "$OBJ/crtend_android.o" \
    -o "$T/timerfd-alarm" 2> "$T/cc.txt" || { echo "FALHA compilar: $(head -3 "$T/cc.txt")"; exit 1; }
adb -s "$S" push "$T/timerfd-alarm" /data/local/tmp/timerfd-alarm > /dev/null || exit 1
adb -s "$S" shell 'chmod 755 /data/local/tmp/timerfd-alarm && /data/local/tmp/timerfd-alarm; echo "rc=$?"' \
    | tee "$T/saida.txt" | grep -v '^rc='
grep -qx 'rc=0' "$T/saida.txt"
