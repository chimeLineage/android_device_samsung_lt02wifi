/*
 * sensors.lt02wifi: o HAL de sensores do KitKat (sensors.mrvl.so, device 0.1) no 8.1.
 *
 * O android.hardware.sensors@1.0-impl aborta com device abaixo de 1.3 (Sensors.cpp:98, CHECK_GE;
 * system_server do build #14, 19/10), e o multihal ignora sub-HAL abaixo de 1.3, ate o activate.
 * Este modulo abre o blob e se apresenta como 1.3:
 * - activate, setDelay e poll passam direto;
 * - batch vira setDelay: o 0.1 nao tem fila no hardware, a latencia maxima nao vale;
 * - flush devolve -EINVAL, que o SensorService trata como HAL antigo (SensorService::enable);
 * - a lista e a do blob, que so traz acelerometro, magnetometro e orientacao depois do open
 *   (o 1.0-impl pede a lista depois de abrir). Tipo-string e modo de reporte dos sensores do
 *   Android o framework preenche sozinho (Sensor.cpp).
 * Escolhido por ro.hardware.sensors=lt02wifi (hw_get_module olha essa antes do ro.board.platform).
 */
#define LOG_TAG "sensors.lt02wifi"

#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#include <hardware/sensors.h>
#include <log/log.h>

#ifndef SENSORS_BLOB
#define SENSORS_BLOB "/system/lib/hw/sensors.mrvl.so"
#endif

struct embrulho {
    struct sensors_poll_device_1 dev;  // primeiro: quem abre recebe &dev.common
    struct sensors_poll_device_t* blob;
};

static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static struct sensors_module_t* blob_modulo;

static struct sensors_module_t* carrega(void) {
    pthread_mutex_lock(&mutex);
    if (!blob_modulo) {
        void* h = dlopen(SENSORS_BLOB, RTLD_NOW);
        if (!h) {
            ALOGE("dlopen %s: %s", SENSORS_BLOB, dlerror());
        } else if (!(blob_modulo = dlsym(h, HAL_MODULE_INFO_SYM_AS_STR))) {
            ALOGE("%s sem %s", SENSORS_BLOB, HAL_MODULE_INFO_SYM_AS_STR);
            dlclose(h);
        }
    }
    struct sensors_module_t* m = blob_modulo;
    pthread_mutex_unlock(&mutex);
    return m;
}

static struct sensors_poll_device_t* blob_de(struct sensors_poll_device_t* dev) {
    return ((struct embrulho*)dev)->blob;
}

static int activate(struct sensors_poll_device_t* dev, int handle, int enabled) {
    struct sensors_poll_device_t* b = blob_de(dev);
    return b->activate(b, handle, enabled);
}

static int set_delay(struct sensors_poll_device_t* dev, int handle, int64_t period_ns) {
    struct sensors_poll_device_t* b = blob_de(dev);
    return b->setDelay(b, handle, period_ns);
}

static int poll_eventos(struct sensors_poll_device_t* dev, sensors_event_t* data, int count) {
    struct sensors_poll_device_t* b = blob_de(dev);
    return b->poll(b, data, count);
}

static int batch(struct sensors_poll_device_1* dev, int handle, int flags, int64_t period_ns,
                 int64_t timeout) {
    (void)flags;
    (void)timeout;
    return set_delay(&dev->v0, handle, period_ns);
}

static int flush(struct sensors_poll_device_1* dev, int handle) {
    (void)dev;
    (void)handle;
    return -EINVAL;
}

static int fecha(struct hw_device_t* dev) {
    struct embrulho* e = (struct embrulho*)dev;
    int r = e->blob->common.close(&e->blob->common);
    free(e);
    return r;
}

static int abre(const struct hw_module_t* module, const char* id, struct hw_device_t** out) {
    if (strcmp(id, SENSORS_HARDWARE_POLL) != 0) {
        return -EINVAL;
    }
    struct sensors_module_t* b = carrega();
    if (!b) {
        return -ENODEV;
    }
    struct hw_device_t* bd;
    int r = b->common.methods->open(&b->common, id, &bd);
    if (r) {
        ALOGE("open do %s: %d", SENSORS_BLOB, r);
        return r;
    }
    if (bd->version >= SENSORS_DEVICE_API_VERSION_1_3) {
        *out = bd;  // um blob novo nao precisa do embrulho
        return 0;
    }
    struct embrulho* e = calloc(1, sizeof(*e));
    if (!e) {
        bd->close(bd);
        return -ENOMEM;
    }
    e->dev.common.tag = HARDWARE_DEVICE_TAG;
    e->dev.common.version = SENSORS_DEVICE_API_VERSION_1_3;
    e->dev.common.module = (struct hw_module_t*)module;
    e->dev.common.close = fecha;
    e->dev.activate = activate;
    e->dev.setDelay = set_delay;
    e->dev.poll = poll_eventos;
    e->dev.batch = batch;
    e->dev.flush = flush;
    e->blob = (struct sensors_poll_device_t*)bd;
    ALOGI("%s: device 0x%x embrulhado como 1.3", SENSORS_BLOB, bd->version);
    *out = &e->dev.common;
    return 0;
}

static int lista(struct sensors_module_t* module, struct sensor_t const** list) {
    (void)module;
    struct sensors_module_t* b = carrega();
    if (!b) {
        *list = NULL;
        return 0;
    }
    return b->get_sensors_list(b, list);
}

static struct hw_module_methods_t metodos = {
    .open = abre,
};

struct sensors_module_t HAL_MODULE_INFO_SYM = {
    .common = {
        .tag = HARDWARE_MODULE_TAG,
        .module_api_version = SENSORS_MODULE_API_VERSION_0_1,
        .hal_api_version = HARDWARE_HAL_API_VERSION,
        .id = SENSORS_HARDWARE_MODULE_ID,
        .name = "lt02wifi: sensors.mrvl (HAL 0.1) como 1.3",
        .author = "lt02wifi",
        .methods = &metodos,
    },
    .get_sensors_list = lista,
};
