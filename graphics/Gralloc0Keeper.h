/*
 * O gralloc.mrvl (blob do KitKat) no modelo de buffer do 8.1.
 *
 * No 8.1 o allocator aloca, o mapper do processo clona o handle (importBuffer) e o allocator
 * libera o original logo em seguida: quem segura o buffer sao os fds. No blob quem segura e o
 * handle original: o free dele destroi o node da GPU (e devolve o slot do framebuffer), e os
 * fds sao /dev/null. O clone do mesmo processo nao tem referencia propria (o register do blob
 * pula handle do proprio pid), entao o free cedo deixa o clone com o node morto e o galcore cai
 * num NULL em gckVIDMEM_Lock (build #12b, 19/10, boot15/b12-2/last_kmsg-shim.txt).
 *
 * O Keeper faz o que o GraphicBuffer do KitKat fazia: o original vive enquanto houver clone dele
 * no processo. Ele conta a referencia do allocator (do alloc ate o fim do allocate()) e uma por
 * clone; a ultima a sair chama o free do blob. Handle que chegou de outro processo nao e original
 * daqui e passa reto. Copia de handle feita fora do mapper (native_handle_clone, hidl_handle) e
 * importada depois nao entra na conta: aponta pro original sem segura-lo, como no KitKat.
 *
 * O blob tambem poe -1 no data[0] do handle de framebuffer (gc_gralloc_alloc+0x166):
 * clone() e close() aceitam fd negativo, que o native_handle_clone da libcutils recusa
 * (dup(-1) = EBADF -> NO_RESOURCES no GraphicBufferAllocator).
 */
#pragma once

#include <hardware/gralloc.h>

#include <mutex>
#include <string>
#include <unordered_map>

namespace lt02wifi {

class Gralloc0Keeper {
  public:
    // O do processo. So o alloc() abre o alloc device do gralloc (e nunca fecha: um original
    // pode viver mais que o IAllocator que o alocou); quem so mapeia nao abre.
    static Gralloc0Keeper& get();

    // Testes: com um device ja aberto
    explicit Gralloc0Keeper(alloc_device_t* device);

    // allocator: dev->alloc(); o original nasce com a referencia do allocator
    int alloc(int width, int height, int format, int usage, buffer_handle_t* outHandle,
              int* outStride);

    // mapper, depois de registrar e guardar o clone: raw e o handle que chegou no importBuffer
    void imported(buffer_handle_t raw, buffer_handle_t clone);

    // Solta uma referencia: o allocator no original (fim do allocate()), o mapper no clone
    // (freeBuffer, antes de apagar o clone). A ultima libera o original no blob.
    void release(buffer_handle_t handle);

    alloc_device_t* device();
    std::string dump();

    // Como native_handle_clone/native_handle_close, mas fd negativo passa como esta
    static native_handle_t* clone(const native_handle_t* handle);
    static void close(const native_handle_t* handle);

  private:
    Gralloc0Keeper() = default;

    std::mutex mMutex;
    alloc_device_t* mDevice = nullptr;
    std::unordered_map<buffer_handle_t, int> mRefs;                   // original -> referencias
    std::unordered_map<buffer_handle_t, buffer_handle_t> mOriginals;  // clone -> original
};

}  // namespace lt02wifi
