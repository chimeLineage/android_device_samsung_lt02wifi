// Gate test do graphics/Gralloc0Keeper (tools/test-gralloc0-keeper.sh compila e roda no host).
// Um gralloc0 falso faz o que o gralloc.mrvl faz (desmontagem em 19/10, boot15/b12-2):
//  - framebuffer (GRALLOC_USAGE_HW_FB): 3 slots (yres_virtual/yres), data[0] = -1, data[1] = dup
//    do fd do fb; o free devolve o slot e nao fecha fd (gc_gralloc_free, ramo do fb);
//  - buffer comum: dois /dev/null nos fds e um node da GPU; o free mata o node e fecha os fds;
//  - registerBuffer de handle do proprio pid nao faz nada (marca registrado=0); de outro pid mapeia;
//  - unregisterBuffer so desfaz o mapeamento de handle registrado=1;
//  - lock de buffer comum com node morto falha (no aparelho: gcmkVERIFY_OBJECT e panic).
// As funcoes importa/libera/aloca abaixo repetem o KeeperMapperHal::importBuffer/freeBuffer
// (graphics/Mapper.cpp) e o KeeperAllocatorHal::allocateBuffers com o freeBuffers que o
// Allocator.h do 10 chama depois do callback do libui que importa (graphics/Allocator.cpp).
// O controle roda o fluxo do 8.1 puro (native_handle_clone e free logo depois do import) e
// tem que falhar nos dois pontos que o keeper conserta.
#include "Gralloc0Keeper.h"

#include <cutils/native_handle.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

using lt02wifi::Gralloc0Keeper;

// liblog e libhardware de mentira
extern "C" int __android_log_print(int, const char* tag, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "      log %s: ", tag);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    return 0;
}
extern "C" void __android_log_assert(const char*, const char* tag, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "FATAL %s: ", tag);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    abort();
}
extern "C" int hw_get_module(const char*, const struct hw_module_t**) { return -ENOENT; }

namespace {

enum { NFDS = 2, NINTS = 37, I_MAGIC = 0, I_FB, I_PID, I_NODE, I_SLOT, I_REG, I_FALHA_REG };
const int MAGIC = 0x3141592;
const int SLOTS = 3;

int* ints(buffer_handle_t h) { return const_cast<int*>(&h->data[h->numFds]); }

struct Blob {
    alloc_device_t dev = {};
    gralloc_module_t module = {};
    std::mutex mutex;
    int fbfd = -1;
    unsigned mask = 0;
    std::vector<bool> nodes{false};  // node 0 nao existe
    int allocs = 0, frees = 0, mortos = 0, mapeados = 0;
    bool falharRegister = false;
};
Blob* gBlob;

int blobAlloc(alloc_device_t*, int, int, int, int usage, buffer_handle_t* out, int* stride) {
    Blob& b = *gBlob;
    if (!out || !stride) return -EINVAL;
    std::lock_guard<std::mutex> lock(b.mutex);
    native_handle_t* h = native_handle_create(NFDS, NINTS);
    for (int i = 0; i < NINTS; i++) ints(h)[i] = 0;  // o blob zera o private_handle_t
    if (usage & GRALLOC_USAGE_HW_FB) {
        int slot = 0;
        while (slot < SLOTS && (b.mask & (1u << slot))) slot++;
        if (slot == SLOTS) {
            native_handle_delete(h);
            return -ENOMEM;
        }
        b.mask |= 1u << slot;
        h->data[0] = -1;
        h->data[1] = dup(b.fbfd);
        ints(h)[I_FB] = 1;
        ints(h)[I_SLOT] = slot;
    } else {
        h->data[0] = open("/dev/null", O_RDONLY);
        h->data[1] = open("/dev/null", O_RDONLY);
        ints(h)[I_NODE] = b.nodes.size();
        b.nodes.push_back(true);
    }
    ints(h)[I_MAGIC] = MAGIC;
    ints(h)[I_PID] = getpid();
    ints(h)[I_FALHA_REG] = b.falharRegister;
    b.allocs++;
    *out = h;
    *stride = 1024;
    return 0;
}

int blobFree(alloc_device_t*, buffer_handle_t h) {
    Blob& b = *gBlob;
    std::lock_guard<std::mutex> lock(b.mutex);
    if (ints(h)[I_MAGIC] != MAGIC) return -EINVAL;
    if (ints(h)[I_FB]) {
        b.mask &= ~(1u << ints(h)[I_SLOT]);
    } else {
        b.nodes[ints(h)[I_NODE]] = false;
        close(h->data[0]);
        close(h->data[1]);
    }
    ints(h)[I_MAGIC] = 0;
    native_handle_delete(const_cast<native_handle_t*>(h));
    b.frees++;
    return 0;
}

int blobRegister(const gralloc_module_t*, buffer_handle_t h) {
    Blob& b = *gBlob;
    if (ints(h)[I_MAGIC] != MAGIC) return -EINVAL;
    if (ints(h)[I_FALHA_REG]) return -EINVAL;
    ints(h)[I_REG] = 0;
    if (ints(h)[I_PID] == getpid()) return 0;
    std::lock_guard<std::mutex> lock(b.mutex);
    ints(h)[I_REG] = 1;
    ints(h)[I_PID] = getpid();
    b.mapeados++;
    return 0;
}

int blobUnregister(const gralloc_module_t*, buffer_handle_t h) {
    Blob& b = *gBlob;
    if (ints(h)[I_MAGIC] != MAGIC) return -EINVAL;
    if (ints(h)[I_REG] == 1) {
        std::lock_guard<std::mutex> lock(b.mutex);
        b.mapeados--;
    }
    return 0;
}

int blobLock(const gralloc_module_t*, buffer_handle_t h, int, int, int, int, int, void** vaddr) {
    Blob& b = *gBlob;
    std::lock_guard<std::mutex> lock(b.mutex);
    if (ints(h)[I_MAGIC] != MAGIC) return -EINVAL;
    if (!ints(h)[I_FB] && !b.nodes[ints(h)[I_NODE]]) {
        b.mortos++;
        return -EINVAL;
    }
    *vaddr = const_cast<native_handle_t*>(h);
    return 0;
}

// KeeperMapperHal::importBuffer (graphics/Mapper.cpp)
native_handle_t* importa(Gralloc0Keeper& k, buffer_handle_t raw) {
    native_handle_t* c = Gralloc0Keeper::clone(raw);
    if (!c) return nullptr;
    if (gBlob->module.registerBuffer(&gBlob->module, c)) {
        Gralloc0Keeper::close(c);
        native_handle_delete(c);
        return nullptr;
    }
    k.imported(raw, c);
    return c;
}

// KeeperMapperHal::freeBuffer (graphics/Mapper.cpp)
void libera(Gralloc0Keeper& k, native_handle_t* c) {
    gBlob->module.unregisterBuffer(&gBlob->module, c);
    k.release(c);
    Gralloc0Keeper::close(c);
    native_handle_delete(c);
}

// KeeperAllocatorHal::allocateBuffers, o callback do libui importando e o freeBuffers (graphics/Allocator.cpp)
native_handle_t* aloca(Gralloc0Keeper& k, int usage) {
    buffer_handle_t h;
    int stride;
    if (k.alloc(1024, 600, HAL_PIXEL_FORMAT_RGBA_8888, usage, &h, &stride)) return nullptr;
    native_handle_t* c = importa(k, h);
    k.release(h);
    return c;
}

// O fluxo do 8.1 puro, pro controle
native_handle_t* alocaPuro(int usage) {
    alloc_device_t* dev = &gBlob->dev;
    buffer_handle_t h;
    int stride;
    if (dev->alloc(dev, 1024, 600, HAL_PIXEL_FORMAT_RGBA_8888, usage, &h, &stride)) return nullptr;
    native_handle_t* c = native_handle_clone(h);
    if (c && gBlob->module.registerBuffer(&gBlob->module, c)) {
        native_handle_close(c);
        native_handle_delete(c);
        c = nullptr;
    }
    dev->free(dev, h);
    return c;
}

int trancar(buffer_handle_t h) {
    void* p;
    return gBlob->module.lock(&gBlob->module, h, GRALLOC_USAGE_SW_READ_OFTEN, 0, 0, 1, 1, &p);
}

int fdsAbertos() {
    int n = 0;
    for (int fd = 0; fd < 4096; fd++) n += fcntl(fd, F_GETFD) != -1;
    return n;
}

int falhas = 0;
void confere(bool cond, const std::string& nome) {
    printf("%s %s\n", cond ? "ok   " : "FALHA", nome.c_str());
    falhas += !cond;
}

void novoBlob() {
    delete gBlob;
    gBlob = new Blob();
    gBlob->dev.alloc = blobAlloc;
    gBlob->dev.free = blobFree;
    gBlob->module.registerBuffer = blobRegister;
    gBlob->module.unregisterBuffer = blobUnregister;
    gBlob->module.lock = blobLock;
    gBlob->fbfd = open("/dev/null", O_RDONLY);
}

void estresse() {
    novoBlob();
    Gralloc0Keeper k(&gBlob->dev);
    std::vector<std::thread> ts;
    for (int t = 0; t < 4; t++) {
        ts.emplace_back([&k] {
            for (int i = 0; i < 300; i++) {
                native_handle_t* c1 = aloca(k, GRALLOC_USAGE_HW_RENDER);
                native_handle_t* c2 = importa(k, c1);
                libera(k, c1);
                trancar(c2);  // node morto conta em gBlob->mortos
                libera(k, c2);
            }
        });
    }
    for (auto& t : ts) t.join();
    bool vivos = false;
    for (bool n : gBlob->nodes) vivos |= n;
    confere(gBlob->allocs == 1200 && gBlob->frees == 1200 && !vivos && gBlob->mortos == 0 &&
                k.dump().find("0 originals alive, 0 clones") != std::string::npos,
            "4 threads x 300: alocou " + std::to_string(gBlob->allocs) + ", liberou " +
                std::to_string(gBlob->frees) + ", node morto usado " +
                std::to_string(gBlob->mortos));
}

}  // namespace

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IOLBF, 0);  // o abort do ASan nao leva as linhas ja feitas
    if (argc > 1 && std::string(argv[1]) == "estresse") {
        estresse();
        return falhas ? 1 : 0;
    }

    // Controle: o 8.1 puro com este blob
    novoBlob();
    confere(alocaPuro(GRALLOC_USAGE_HW_FB | GRALLOC_USAGE_HW_COMPOSER) == nullptr,
            "controle: 8.1 puro nao importa o framebuffer (dup(-1))");
    native_handle_t* puro = alocaPuro(GRALLOC_USAGE_HW_RENDER);
    confere(puro && trancar(puro) != 0 && gBlob->mortos == 1,
            "controle: 8.1 puro deixa o clone com o node morto");
    if (puro) {
        native_handle_close(puro);
        native_handle_delete(puro);
    }

    // 1. Framebuffer: 3 slots, cada clone no seu, o 4o falha como no KitKat
    novoBlob();
    {
        Gralloc0Keeper k(&gBlob->dev);
        const int fb = GRALLOC_USAGE_HW_FB | GRALLOC_USAGE_HW_COMPOSER | GRALLOC_USAGE_HW_RENDER;
        native_handle_t* c[3];
        std::set<int> slots;
        bool todos = true;
        for (auto& x : c) {
            x = aloca(k, fb);
            todos &= x != nullptr;
            if (x) slots.insert(ints(x)[I_SLOT]);
        }
        confere(todos && c[0]->data[0] == -1, "framebuffer: importa com o -1 no data[0]");
        confere(slots.size() == 3 && gBlob->mask == 7, "framebuffer: 3 slots distintos (page flip)");
        confere(aloca(k, fb) == nullptr, "framebuffer: o 4o falha com os 3 vivos");
        if (todos) {
            libera(k, c[1]);
            native_handle_t* d = aloca(k, fb);
            confere(d && ints(d)[I_SLOT] == 1, "framebuffer: slot liberado volta");
            libera(k, c[0]);
            libera(k, c[2]);
            if (d) libera(k, d);
        }
        confere(gBlob->mask == 0 && gBlob->allocs == gBlob->frees,
                "framebuffer: tudo liberado no fim");
    }

    // 2. Buffer comum: o node vive ate o ultimo clone, e nenhum fd sobra
    novoBlob();
    {
        Gralloc0Keeper k(&gBlob->dev);
        int antes = fdsAbertos();
        native_handle_t* c = aloca(k, GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE);
        int node = c ? ints(c)[I_NODE] : 0;
        confere(c && trancar(c) == 0 && gBlob->frees == 0,
                "comum: node vivo depois que o allocator solta");
        if (c) libera(k, c);
        confere(node && !gBlob->nodes[node] && gBlob->frees == 1,
                "comum: o free do clone libera o original");
        confere(fdsAbertos() == antes, "comum: nenhum fd sobrando");
    }

    // 3. Clone de clone segura o mesmo original
    novoBlob();
    {
        Gralloc0Keeper k(&gBlob->dev);
        native_handle_t* c1 = aloca(k, GRALLOC_USAGE_HW_RENDER);
        native_handle_t* c2 = c1 ? importa(k, c1) : nullptr;
        if (c1) libera(k, c1);
        confere(c2 && trancar(c2) == 0 && gBlob->frees == 0,
                "clone de clone: node vivo sem o primeiro clone");
        if (c2) libera(k, c2);
        confere(gBlob->frees == 1 && gBlob->mortos == 0, "clone de clone: libera no ultimo");
    }

    // 4. Handle de outro processo: o keeper nao mexe
    novoBlob();
    {
        Gralloc0Keeper k(&gBlob->dev);
        buffer_handle_t h;
        int stride;
        gBlob->dev.alloc(&gBlob->dev, 1024, 600, 1, GRALLOC_USAGE_HW_RENDER, &h, &stride);
        ints(h)[I_PID] = getpid() + 1;  // como chega por binder
        native_handle_t* c = importa(k, h);
        confere(c && gBlob->mapeados == 1, "outro processo: register mapeia");
        if (c) libera(k, c);
        confere(gBlob->frees == 0 && gBlob->mapeados == 0 && gBlob->nodes[ints(h)[I_NODE]],
                "outro processo: free do clone nao libera o buffer do dono");
        ints(h)[I_PID] = getpid();
        gBlob->dev.free(&gBlob->dev, h);
    }

    // 5. Import que falha: o allocator ainda libera o original
    novoBlob();
    {
        Gralloc0Keeper k(&gBlob->dev);
        gBlob->falharRegister = true;
        native_handle_t* c = aloca(k, GRALLOC_USAGE_HW_RENDER);
        confere(c == nullptr && gBlob->frees == 1 && !gBlob->nodes[1],
                "import falho: original liberado pelo allocator");
        confere(k.dump().find("0 originals alive, 0 clones") != std::string::npos,
                "import falho: keeper vazio");
    }

    delete gBlob;
    if (falhas) printf("%d falha(s)\n", falhas);
    return falhas ? 1 : 0;
}
