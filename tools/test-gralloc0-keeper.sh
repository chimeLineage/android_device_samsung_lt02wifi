#!/bin/bash
# Gate test do graphics/Gralloc0Keeper: compila o keeper de verdade no host, com o
# native_handle.c da libcutils da arvore, contra um gralloc0 falso que imita o gralloc.mrvl
# (tools/test-gralloc0-keeper.cpp). Roda com AddressSanitizer e, no estresse de 4 threads,
# com ThreadSanitizer. O controle (8.1 puro) tem que falhar onde o keeper conserta.
# uso: tools/test-gralloc0-keeper.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

INC="-I$DEV/graphics -I$ROOT/hardware/libhardware/include -I$ROOT/system/core/libcutils/include
     -I$ROOT/system/core/libsystem/include -I$ROOT/system/core/liblog/include"
compila() {  # compila SAIDA FLAGS...
    local out=$1; shift
    gcc -std=gnu11 -g -O1 -w "$@" $INC -c "$ROOT/system/core/libcutils/native_handle.c" -o "$out.nh.o" &&
    g++ -std=gnu++14 -g -O1 -Wall -Wextra -Werror "$@" $INC -c "$DEV/graphics/Gralloc0Keeper.cpp" -o "$out.keeper.o" &&
    g++ -std=gnu++14 -g -O1 -Wall -Wextra -Wno-missing-field-initializers "$@" $INC \
        -c "$DEV/tools/test-gralloc0-keeper.cpp" -o "$out.teste.o" &&
    g++ "$@" -pthread "$out.nh.o" "$out.keeper.o" "$out.teste.o" -o "$out"
}

if ! compila "$T/asan" -fsanitize=address,undefined -fno-omit-frame-pointer 2> "$T/cc.txt"; then
    echo "FALHA compilar: $(head -5 "$T/cc.txt")"; exit 1
fi
ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1 "$T/asan"; rc=$?

if ! compila "$T/tsan" -fsanitize=thread 2> "$T/cc-tsan.txt"; then
    echo "FALHA compilar com TSan: $(head -5 "$T/cc-tsan.txt")"; exit 1
fi
TSAN_OPTIONS=halt_on_error=1 "$T/tsan" estresse; rc2=$?

[ $rc -eq 0 ] && [ $rc2 -eq 0 ] && echo PASSOU || { echo "falhou (asan rc=$rc, tsan rc=$rc2)"; exit 1; }
