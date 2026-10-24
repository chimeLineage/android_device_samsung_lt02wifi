/*
 * layout: em que layout o minigbm do kernel 6.6 aloca cada tipo de buffer do Android, e se ele recusa
 * mapear pela CPU um buffer tiled.
 *
 * O backend etnaviv (patches/external_minigbm/0003) poe no layout tiled da Vivante
 * (DRM_FORMAT_MOD_VIVANTE_TILED) o buffer RGB de 32 bits que so a GPU usa, e deixa linear o que a CPU,
 * a tela, a camera ou o video tocam. Para cada caso: aloca 600x1024 pelo gralloc0, le o modificador pelo
 * perform GRALLOC_DRM_GET_BUFFER_INFO (o que o Mesa usa) e tenta lock de leitura pela CPU, que tem que
 * falhar no tiled e passar no linear. Uma linha por caso; sai 0 se todos batem com o esperado, 1 com o
 * primeiro que nao bate, 2 se o gralloc nao abre.
 * Uso (root, no Android do tablet com o kernel 6.6): /data/local/tmp/lt02wifi_layout
 */
#include <errno.h>
#include <hardware/gralloc.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static const int GRALLOC_DRM_GET_BUFFER_INFO = 4;
static const uint64_t MOD_LINEAR = 0;
static const uint64_t MOD_VIVANTE_TILED = (0x06ull << 56) | 1;

struct cros_gralloc0_buffer_info {
    uint32_t drm_fourcc;
    int num_fds;
    int fds[4];
    uint64_t modifier;
    int offset[4];
    int stride[4];
};

struct caso {
    const char *nome;
    int formato;
    int uso;
    uint64_t esperado;
};

int main() {
    const hw_module_t *m;
    if (hw_get_module(GRALLOC_HARDWARE_MODULE_ID, &m)) {
        fprintf(stderr, "ERRO gralloc\n");
        return 2;
    }
    const gralloc_module_t *g = reinterpret_cast<const gralloc_module_t *>(m);
    alloc_device_t *dev;
    if (gralloc_open(m, &dev) || !g->perform) {
        fprintf(stderr, "ERRO gralloc_open ou sem perform\n");
        return 2;
    }
    const caso casos[] = {
        {"janela", HAL_PIXEL_FORMAT_RGBA_8888,
         GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_HW_COMPOSER, MOD_VIVANTE_TILED},
        {"bitmap_hw", HAL_PIXEL_FORMAT_RGBA_8888,
         GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_SW_WRITE_NEVER | GRALLOC_USAGE_SW_READ_NEVER,
         MOD_VIVANTE_TILED},
        {"rgbx_gpu", HAL_PIXEL_FORMAT_RGBX_8888, GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE,
         MOD_VIVANTE_TILED},
        {"cpu_le", HAL_PIXEL_FORMAT_RGBA_8888, GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_SW_READ_OFTEN,
         MOD_LINEAR},
        {"cpu_escreve", HAL_PIXEL_FORMAT_RGBA_8888,
         GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_SW_WRITE_OFTEN, MOD_LINEAR},
        {"alvo_da_tela", HAL_PIXEL_FORMAT_RGBA_8888,
         GRALLOC_USAGE_HW_FB | GRALLOC_USAGE_HW_COMPOSER | GRALLOC_USAGE_HW_RENDER, MOD_LINEAR},
        {"video", HAL_PIXEL_FORMAT_RGBA_8888,
         GRALLOC_USAGE_HW_VIDEO_ENCODER | GRALLOC_USAGE_HW_TEXTURE, MOD_LINEAR},
        {"rgb565", HAL_PIXEL_FORMAT_RGB_565, GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE,
         MOD_LINEAR},
        {"yv12", HAL_PIXEL_FORMAT_YV12, GRALLOC_USAGE_HW_TEXTURE, MOD_LINEAR},
    };
    int falhas = 0;
    for (const caso &c : casos) {
        buffer_handle_t h;
        int stride;
        if (dev->alloc(dev, 600, 1024, c.formato, c.uso, &h, &stride)) {
            printf("FALHA %s: alloc\n", c.nome);
            falhas++;
            continue;
        }
        cros_gralloc0_buffer_info info;
        memset(&info, 0, sizeof(info));
        int rp = g->perform(g, GRALLOC_DRM_GET_BUFFER_INFO, h, &info);
        void *p = nullptr;
        int rl = g->lock(g, h, GRALLOC_USAGE_SW_READ_OFTEN, 0, 0, 600, 1024, &p);
        if (!rl) g->unlock(g, h);
        bool tiled = info.modifier == MOD_VIVANTE_TILED;
        bool ok = !rp && info.modifier == c.esperado && (tiled ? rl != 0 : rl == 0);
        printf("%s %s modificador 0x%llx lock %d\n", ok ? "ok   " : "FALHA", c.nome,
               (unsigned long long)info.modifier, rl);
        if (!ok) falhas++;
        dev->free(dev, h);
    }
    gralloc_close(dev);
    return falhas ? 1 : 0;
}
