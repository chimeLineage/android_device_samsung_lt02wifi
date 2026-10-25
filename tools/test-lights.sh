#!/bin/bash
# Gate test do lights/lights_pxa988.c: compila o mesmo fonte no host com o brilho num arquivo
# (-DBRILHO) e o log no stderr, abre o modulo pelo HAL_MODULE_INFO_SYM e confere: branco 255, preto 0,
# cinza 0x80 128, a luminancia de uma cor, o modo de baixa persistencia recusado com -ENOSYS sem
# escrever, luz que nao e o backlight recusada com -EINVAL, e o erro de um brilho que nao abre
# voltando como -ENOENT. <1 s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/inc/log"
printf '#include <stdio.h>\n#define ALOGE(...) (fprintf(stderr, __VA_ARGS__), fputc(10, stderr))\n' > "$T/inc/log/log.h"
cat > "$T/teste.c" <<'C'
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <hardware/lights.h>
extern struct hw_module_t HAL_MODULE_INFO_SYM;
static int falhas;
static void confere(const char *o, long obtido, long esperado) {
    if (obtido == esperado) printf("ok    %s\n", o);
    else { printf("FALHA %s: %ld, esperado %ld\n", o, obtido, esperado); falhas++; }
}
static long le(const char *path) {
    FILE *f = fopen(path, "r"); long v = -1;
    if (f) { if (fscanf(f, "%ld", &v) != 1) v = -2; fclose(f); }
    return v;
}
int main(int argc, char **argv) {
    (void)argc;
    struct hw_device_t *d = NULL;
    confere("luz que nao e o backlight recusada", HAL_MODULE_INFO_SYM.methods->open(&HAL_MODULE_INFO_SYM, LIGHT_ID_BATTERY, &d), -EINVAL);
    confere("backlight abre", HAL_MODULE_INFO_SYM.methods->open(&HAL_MODULE_INFO_SYM, LIGHT_ID_BACKLIGHT, &d), 0);
    struct light_device_t *luz = (struct light_device_t *)d;
    struct light_state_t e; memset(&e, 0, sizeof(e));
    e.color = 0xffffffff; confere("branco escreve 0", luz->set_light(luz, &e), 0); confere("branco vira 255", le(argv[1]), 255);
    e.color = 0xff000000; luz->set_light(luz, &e); confere("preto vira 0", le(argv[1]), 0);
    e.color = 0xff808080; luz->set_light(luz, &e); confere("cinza 0x80 vira 128", le(argv[1]), 128);
    e.color = 0xffff0000; luz->set_light(luz, &e); confere("vermelho puro vira a luminancia 76", le(argv[1]), 76);
    e.color = 0xffffffff; e.brightnessMode = BRIGHTNESS_MODE_LOW_PERSISTENCE;
    confere("baixa persistencia recusada", luz->set_light(luz, &e), -ENOSYS); confere("e o brilho nao muda", le(argv[1]), 76);
    d->close(d);
    return falhas ? 1 : 0;
}
C
INC="-I$T/inc -I$ROOT/hardware/libhardware/include -I$ROOT/system/core/libcutils/include -I$ROOT/system/core/libsystem/include"
falhas=0
for alvo in bom ruim; do
    brilho="$T/brilho"; [ $alvo = ruim ] && brilho="$T/nao/existe"
    cc -std=gnu11 -Wall -Wextra -Werror $INC -DBRILHO="\"$brilho\"" -o "$T/teste-$alvo" \
        "$DEV/lights/lights_pxa988.c" "$T/teste.c" -lpthread || { echo "FALHA compila"; exit 1; }
done
: > "$T/brilho"
"$T/teste-bom" "$T/brilho" 2> /dev/null || falhas=$((falhas + 1))
# o brilho que nao abre: -ENOENT de volta e o caminho no log
saida=$("$T/teste-ruim" "$T/nao/existe" 2>&1)
echo "$saida" | grep -q "branco escreve 0: -2, esperado 0" && echo "$saida" | grep -q "$T/nao/existe: No such file" \
    && echo "ok    brilho que nao abre: -ENOENT e o caminho no log" \
    || { echo "FALHA brilho que nao abre: $saida"; falhas=$((falhas + 1)); }
[ "$falhas" = 0 ] && echo "test-lights: ok" || { echo "test-lights: $falhas falhas"; exit 1; }
