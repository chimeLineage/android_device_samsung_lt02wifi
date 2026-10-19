#!/bin/bash
# Gate test do sensors/sensors_lt02wifi.c: compila o wrapper no host apontando pra um blob falso
# que faz o que o sensors.mrvl.so faz (sonda no tablet em 19/10, boot15/b14/vivo/sonda-sensores.txt):
# device 0.1, sem batch nem flush, lista com 1 sensor antes do open e 4 depois. O driver faz o
# que o android.hardware.sensors@1.0-impl faz (abre, CHECK_GE 1.3, lista, activate, batch,
# flush, poll, close). O controle (o blob cru) tem que falhar no CHECK. Roda com ASan.
# uso: tools/test-sensors-lt02wifi.sh
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
# Headers da arvore como -isystem: os do 10 trazem pragmas do clang que o gcc com -Werror recusa
INC="-isystem $ROOT/hardware/libhardware/include -isystem $ROOT/system/core/libcutils/include
     -isystem $ROOT/system/core/libsystem/include -isystem $ROOT/system/core/liblog/include"
SAN="-fsanitize=address,undefined -fno-omit-frame-pointer"

cat > "$T/falso.c" <<'EOF'
/* O sensors.mrvl.so: device 0.1, a lista cresce no open (o sensord) */
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <hardware/sensors.h>
struct registro { int activate_h, activate_on, delay_h, polls, fechou; long long delay_ns; } falso_reg;
static int aberto;
static const struct sensor_t sensores[] = {
    {.name = "GP2A Light sensor", .vendor = "Sharp", .version = 1, .handle = 2, .type = SENSOR_TYPE_LIGHT},
    {.name = "BOSCH BMC150 Acceleration Sensor", .vendor = "Bosch", .version = 1, .handle = 1598182229,
     .type = SENSOR_TYPE_ACCELEROMETER, .maxRange = 156.88f},
    {.name = "BOSCH BMC150 Magnetic Field Sensor", .vendor = "Bosch", .version = 1, .handle = 1598182230,
     .type = SENSOR_TYPE_MAGNETIC_FIELD},
    {.name = "BOSCH Orientation Sensor", .vendor = "Bosch", .version = 1, .handle = 1598182232,
     .type = SENSOR_TYPE_ORIENTATION},
};
static int lista(struct sensors_module_t *m, struct sensor_t const **l) { (void)m; *l = sensores; return aberto ? 4 : 1; }
static int activate(struct sensors_poll_device_t *d, int h, int on) { (void)d; falso_reg.activate_h = h; falso_reg.activate_on = on; return 0; }
static int set_delay(struct sensors_poll_device_t *d, int h, int64_t ns) { (void)d; falso_reg.delay_h = h; falso_reg.delay_ns = ns; return 0; }
static int poll_(struct sensors_poll_device_t *d, sensors_event_t *e, int n) {
    (void)d; falso_reg.polls++;
    if (n < 1) return 0;
    memset(e, 0, sizeof(*e));
    e->version = sizeof(*e); e->sensor = 1598182229; e->type = SENSOR_TYPE_ACCELEROMETER; e->acceleration.z = 9.8f;
    return 1;
}
static int fecha(struct hw_device_t *d) { falso_reg.fechou++; aberto = 0; free(d); return 0; }
static int abre(const struct hw_module_t *m, const char *id, struct hw_device_t **out) {
    if (strcmp(id, SENSORS_HARDWARE_POLL)) return -EINVAL;
    struct sensors_poll_device_t *d = calloc(1, sizeof(*d));  /* o struct 0.1: sem batch/flush */
    d->common.tag = HARDWARE_DEVICE_TAG; d->common.version = 0;  /* a sonda leu 0x0 no blob */
    d->common.module = (struct hw_module_t *)m; d->common.close = fecha;
    d->activate = activate; d->setDelay = set_delay; d->poll = poll_;
    aberto = 1; *out = &d->common; return 0;
}
static struct hw_module_methods_t metodos = {.open = abre};
struct sensors_module_t HAL_MODULE_INFO_SYM = {
    .common = {.tag = HARDWARE_MODULE_TAG, .module_api_version = 1, .id = SENSORS_HARDWARE_MODULE_ID,
               .name = "Samsung Sensor module", .methods = &metodos},
    .get_sensors_list = lista,
};
EOF

cat > "$T/log.c" <<'EOF'
#include <stdarg.h>
#include <stdio.h>
int __android_log_print(int p, const char *tag, const char *fmt, ...) {
    va_list ap; va_start(ap, fmt); fprintf(stderr, "      log %d %s: ", p, tag); vfprintf(stderr, fmt, ap);
    fputc('\n', stderr); va_end(ap); return 0;
}
EOF

cat > "$T/driver.c" <<'EOF'
/* O que o android.hardware.sensors@1.0-impl (Sensors.cpp) faz com o modulo */
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <hardware/sensors.h>
struct registro { int activate_h, activate_on, delay_h, polls, fechou; long long delay_ns; };
static int falhas;
static void confere(int ok, const char *nome) { printf("%s %s\n", ok ? "ok   " : "FALHA", nome); falhas += !ok; }
static struct sensors_module_t *modulo(const char *so) {
    void *h = dlopen(so, RTLD_NOW);
    if (!h) { printf("FALHA dlopen %s: %s\n", so, dlerror()); return NULL; }
    return dlsym(h, HAL_MODULE_INFO_SYM_AS_STR);
}
int main(int argc, char **argv) {
    (void)argc;
    setvbuf(stdout, NULL, _IOLBF, 0);
    struct sensors_module_t *blob = modulo(argv[1]), *mod = modulo(argv[2]);
    if (!blob || !mod) return 1;
    struct registro *reg = dlsym(dlopen(argv[1], RTLD_NOW), "falso_reg");
    struct hw_device_t *d;

    /* controle: o blob cru no CHECK_GE do 1.0-impl */
    blob->common.methods->open(&blob->common, SENSORS_HARDWARE_POLL, &d);
    confere(d->version < SENSORS_DEVICE_API_VERSION_1_3, "controle: o blob cru falha no CHECK_GE(1.3) do 1.0-impl");
    d->close(d);
    reg->fechou = 0;

    confere(mod->common.methods->open(&mod->common, "outro", &d) == -EINVAL, "id que nao e poll: -EINVAL");
    int r = mod->common.methods->open(&mod->common, SENSORS_HARDWARE_POLL, &d);
    struct sensors_poll_device_1 *dev = (struct sensors_poll_device_1 *)d;
    confere(r == 0 && d->version == SENSORS_DEVICE_API_VERSION_1_3 && d->module == &mod->common,
            "open: device 1.3 passa no CHECK_GE, module do wrapper");
    if (r) return 1;
    struct sensor_t const *l;
    int n = mod->get_sensors_list(mod, &l);
    confere(n == 4 && l[1].type == SENSOR_TYPE_ACCELEROMETER, "lista depois do open: os 4 do blob");
    confere(dev->activate(&dev->v0, 1598182229, 1) == 0 && reg->activate_h == 1598182229 && reg->activate_on == 1,
            "activate passa direto");
    confere(dev->batch(dev, 1598182229, 0, 20000000LL, 1000000000LL) == 0 && reg->delay_h == 1598182229 &&
            reg->delay_ns == 20000000LL, "batch vira setDelay com o periodo");
    int antes = reg->polls;
    confere(dev->flush(dev, 1598182229) == -EINVAL && reg->polls == antes, "flush: -EINVAL (HAL antigo), blob intocado");
    sensors_event_t ev[4];
    confere(dev->poll(&dev->v0, ev, 4) == 1 && ev[0].type == SENSOR_TYPE_ACCELEROMETER && ev[0].acceleration.z > 9,
            "poll passa os eventos do blob");
    confere(d->close(d) == 0 && reg->fechou == 1, "close fecha o device do blob");
    if (falhas) { printf("%d falha(s)\n", falhas); return 1; }
    return 0;
}
EOF

gcc -std=gnu11 -g -O1 -w -fPIC -shared $SAN $INC "$T/falso.c" -o "$T/falso.so" 2> "$T/cc.txt" &&
gcc -std=gnu11 -g -O1 -Wall -Wextra -Werror -fPIC -shared $SAN $INC -DSENSORS_BLOB="\"$T/falso.so\"" \
    "$DEV/sensors/sensors_lt02wifi.c" "$T/log.c" -o "$T/sensors.lt02wifi.so" -ldl -lpthread 2>> "$T/cc.txt" &&
gcc -std=gnu11 -g -O1 -Wall -Wextra $SAN $INC "$T/driver.c" -o "$T/driver" -ldl 2>> "$T/cc.txt" ||
    { echo "FALHA compilar: $(head -5 "$T/cc.txt")"; exit 1; }
ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1 "$T/driver" "$T/falso.so" "$T/sensors.lt02wifi.so" \
    && echo PASSOU || exit 1
