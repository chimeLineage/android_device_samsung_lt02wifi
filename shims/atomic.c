/*
 * O hwcomposer.mrvl.so do KitKat importa android_atomic_acquire_load, que o
 * libcutils deixou de exportar no Android 8 (virou inline no cabecalho).
 */
#include <stdint.h>

int32_t android_atomic_acquire_load(volatile const int32_t *addr)
{
    return __atomic_load_n(addr, __ATOMIC_ACQUIRE);
}
