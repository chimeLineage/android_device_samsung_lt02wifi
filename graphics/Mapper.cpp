/*
 * mapper@2.0 do 10 pro gralloc.mrvl: a cola HIDL e o Gralloc0Hal sao os do upstream
 * (mapper-passthrough); o import e o free passam pelo Gralloc0Keeper:
 * - o clone aceita o -1 que o blob deixa no data[0] do handle de framebuffer (o
 *   native_handle_clone recusa no dup(-1));
 * - o clone de um handle alocado neste processo segura o original, dono do node da GPU no blob;
 * - o freeBuffer solta essa referencia antes de apagar o clone (o endereco do clone e a chave).
 */
#define LOG_TAG "lt02wifi-mapper"

#include <mapper-hal/2.0/Mapper.h>
#include <mapper-passthrough/2.0/Gralloc0Hal.h>
#include <mapper-passthrough/2.0/GrallocLoader.h>

#include "Gralloc0Keeper.h"

using android::hardware::graphics::mapper::V2_0::Error;
using android::hardware::graphics::mapper::V2_0::IMapper;
using android::hardware::graphics::mapper::V2_0::hal::MapperHal;
using android::hardware::graphics::mapper::V2_0::passthrough::GrallocLoader;
using android::hardware::graphics::mapper::V2_0::passthrough::detail::Gralloc0HalImpl;
using lt02wifi::Gralloc0Keeper;

namespace {

class KeeperMapperHal : public Gralloc0HalImpl<MapperHal> {
  public:
    Error importBuffer(const native_handle_t* rawHandle,
                       native_handle_t** outBufferHandle) override {
        native_handle_t* bufferHandle = Gralloc0Keeper::clone(rawHandle);
        if (!bufferHandle) {
            return Error::NO_RESOURCES;
        }
        if (mModule->registerBuffer(mModule, bufferHandle)) {
            Gralloc0Keeper::close(bufferHandle);
            native_handle_delete(bufferHandle);
            return Error::BAD_BUFFER;
        }
        Gralloc0Keeper::get().imported(rawHandle, bufferHandle);
        *outBufferHandle = bufferHandle;
        return Error::NONE;
    }

    Error freeBuffer(native_handle_t* bufferHandle) override {
        if (mModule->unregisterBuffer(mModule, bufferHandle)) {
            return Error::BAD_BUFFER;
        }
        Gralloc0Keeper::get().release(bufferHandle);
        Gralloc0Keeper::close(bufferHandle);
        native_handle_delete(bufferHandle);
        return Error::NONE;
    }
};

}  // namespace

extern "C" IMapper* HIDL_FETCH_IMapper(const char* /* name */) {
    const hw_module_t* module = GrallocLoader::loadModule();
    if (!module) {
        return nullptr;
    }
    if (GrallocLoader::getModuleMajorApiVersion(module) != 0) {
        ALOGE("lt02wifi mapper only drives gralloc0, module is %d.x",
              GrallocLoader::getModuleMajorApiVersion(module));
        return nullptr;
    }
    auto hal = std::make_unique<KeeperMapperHal>();
    if (!hal->initWithModule(module)) {
        return nullptr;
    }
    return GrallocLoader::createMapper(std::move(hal));
}
