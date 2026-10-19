/*
 * allocator@2.0 do 10 pro gralloc.mrvl: a cola HIDL e o Gralloc0Hal sao os do upstream
 * (allocator-passthrough); so o alloc e o free passam pelo Gralloc0Keeper. O Allocator.h chama o
 * freeBuffers logo depois do callback, quando o mapper do processo ja clonou o handle: ai so cai a
 * referencia do allocator, e o original (dono do node da GPU no blob) vive ate o ultimo clone.
 */
#define LOG_TAG "lt02wifi-allocator"

#include <allocator-hal/2.0/Allocator.h>
#include <allocator-passthrough/2.0/Gralloc0Hal.h>
#include <allocator-passthrough/2.0/GrallocLoader.h>

#include "Gralloc0Keeper.h"

using android::hardware::graphics::allocator::V2_0::IAllocator;
using android::hardware::graphics::allocator::V2_0::hal::AllocatorHal;
using android::hardware::graphics::allocator::V2_0::passthrough::GrallocLoader;
using android::hardware::graphics::allocator::V2_0::passthrough::detail::Gralloc0HalImpl;
using android::hardware::graphics::mapper::V2_0::BufferDescriptor;
using android::hardware::graphics::mapper::V2_0::Error;
using android::hardware::graphics::mapper::V2_0::IMapper;
using android::hardware::graphics::mapper::V2_0::passthrough::grallocDecodeBufferDescriptor;
using lt02wifi::Gralloc0Keeper;

namespace {

class KeeperAllocatorHal : public Gralloc0HalImpl<AllocatorHal> {
  public:
    std::string dumpDebugInfo() override {
        return Gralloc0HalImpl::dumpDebugInfo() + Gralloc0Keeper::get().dump();
    }

    Error allocateBuffers(const BufferDescriptor& descriptor, uint32_t count, uint32_t* outStride,
                          std::vector<const native_handle_t*>* outBuffers) override {
        IMapper::BufferDescriptorInfo info;
        if (!grallocDecodeBufferDescriptor(descriptor, &info)) {
            return Error::BAD_DESCRIPTOR;
        }
        if (info.layerCount > 1 || (info.usage >> 32) != 0) {
            return Error::BAD_VALUE;
        }

        std::vector<const native_handle_t*> buffers;
        buffers.reserve(count);
        uint32_t stride = 0;
        Error error = Error::NONE;
        for (uint32_t i = 0; i < count; i++) {
            buffer_handle_t buffer;
            int tmpStride;
            int result = Gralloc0Keeper::get().alloc(info.width, info.height,
                                                     static_cast<int>(info.format), info.usage,
                                                     &buffer, &tmpStride);
            if (result) {
                error = result == -EINVAL ? Error::BAD_VALUE : Error::NO_RESOURCES;
                break;
            }
            buffers.push_back(buffer);
            if (stride == 0) {
                stride = tmpStride;
            } else if (stride != static_cast<uint32_t>(tmpStride)) {
                error = Error::UNSUPPORTED;  // non-uniform strides
                break;
            }
        }

        if (error != Error::NONE) {
            freeBuffers(buffers);
            return error;
        }
        *outStride = stride;
        *outBuffers = std::move(buffers);
        return Error::NONE;
    }

    void freeBuffers(const std::vector<const native_handle_t*>& buffers) override {
        for (auto buffer : buffers) {
            Gralloc0Keeper::get().release(buffer);
        }
    }
};

}  // namespace

extern "C" IAllocator* HIDL_FETCH_IAllocator(const char* /* name */) {
    const hw_module_t* module = GrallocLoader::loadModule();
    if (!module) {
        return nullptr;
    }
    if (GrallocLoader::getModuleMajorApiVersion(module) != 0) {
        ALOGE("lt02wifi allocator only drives gralloc0, module is %d.x",
              GrallocLoader::getModuleMajorApiVersion(module));
        return nullptr;
    }
    auto hal = std::make_unique<KeeperAllocatorHal>();
    if (!hal->initWithModule(module)) {
        return nullptr;
    }
    return GrallocLoader::createAllocator(std::move(hal));
}
