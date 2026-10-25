/*
 * Luzes do SM-T210 (lt02wifi): so o backlight do painel, pelo sysfs do kernel 6.6
 * (/sys/class/backlight/panel, max_brightness 255, a escala do Android). O tablet nao tem LED;
 * o lights.mrvl do stock tambem escrevia em /sys/class/leds/led_[rgb], que nao existem.
 * O hw_get_module acha este pelo ro.hardware (pxa988). Um erro de escrita vai pro log e volta
 * como -errno pro android.hardware.light@2.0-impl. tools/test-lights.sh testa no host.
 */
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <hardware/lights.h>
#include <log/log.h>

#ifndef BRILHO
#define BRILHO "/sys/class/backlight/panel/brightness"
#endif

static pthread_mutex_t g_trava = PTHREAD_MUTEX_INITIALIZER;

/* A luminancia da cor, como os HALs do AOSP: o LightsService manda o brilho em cinza */
static int brilho_da_cor(unsigned int cor) {
    unsigned int r = (cor >> 16) & 0xff, g = (cor >> 8) & 0xff, b = cor & 0xff;
    return (int)((77 * r + 150 * g + 29 * b) >> 8);
}

static int escreve(int valor) {
    char texto[16];
    int n = snprintf(texto, sizeof(texto), "%d\n", valor);
    int fd = open(BRILHO, O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        int err = errno;
        ALOGE("%s: %s", BRILHO, strerror(err));
        return -err;
    }
    int ret = 0;
    if (write(fd, texto, (size_t)n) != n) {
        ret = -errno;
        ALOGE("%s <- %d: %s", BRILHO, valor, strerror(-ret));
    }
    close(fd);
    return ret;
}

static int set_backlight(struct light_device_t *dev, struct light_state_t const *estado) {
    (void)dev;
    if (estado->brightnessMode == BRIGHTNESS_MODE_LOW_PERSISTENCE)
        return -ENOSYS;
    pthread_mutex_lock(&g_trava);
    int ret = escreve(brilho_da_cor(estado->color));
    pthread_mutex_unlock(&g_trava);
    return ret;
}

static int fecha(struct hw_device_t *dev) {
    free(dev);
    return 0;
}

static int abre(const struct hw_module_t *modulo, const char *nome, struct hw_device_t **dev) {
    if (strcmp(nome, LIGHT_ID_BACKLIGHT) != 0)
        return -EINVAL;
    struct light_device_t *luz = calloc(1, sizeof(*luz));
    if (!luz)
        return -ENOMEM;
    luz->common.tag = HARDWARE_DEVICE_TAG;
    luz->common.version = LIGHTS_DEVICE_API_VERSION_2_0;
    luz->common.module = (struct hw_module_t *)modulo;
    luz->common.close = fecha;
    luz->set_light = set_backlight;
    *dev = &luz->common;
    return 0;
}

static struct hw_module_methods_t metodos = {
    .open = abre,
};

struct hw_module_t HAL_MODULE_INFO_SYM = {
    .tag = HARDWARE_MODULE_TAG,
    .module_api_version = HARDWARE_MODULE_API_VERSION(1, 0),
    .hal_api_version = HARDWARE_HAL_API_VERSION,
    .id = LIGHTS_HARDWARE_MODULE_ID,
    .name = "SM-T210 (lt02wifi) backlight",
    .author = "lt02wifi",
    .methods = &metodos,
};
