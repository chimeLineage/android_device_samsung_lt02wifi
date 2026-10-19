/*
 * Copyright 2016 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

// lt02wifi: copied from hardware/interfaces/graphics/allocator/2.0/default
// (lineage-15.1, android-8.1.0_r90), with HIDL_FETCH_IAllocator from Gralloc.cpp.
// Changes: alloc and free go through lt02wifi::Gralloc0Keeper.

#define LOG_TAG "Gralloc0Allocator"

#include "Gralloc0Allocator.h"
#include "Gralloc0Keeper.h"
#include "GrallocBufferDescriptor.h"

#include <string>
#include <vector>

#include <string.h>

#include <log/log.h>

namespace android {
namespace hardware {
namespace graphics {
namespace allocator {
namespace V2_0 {
namespace implementation {

using android::hardware::graphics::mapper::V2_0::implementation::
    grallocDecodeBufferDescriptor;
using lt02wifi::Gralloc0Keeper;

Return<void> Gralloc0Allocator::dumpDebugInfo(dumpDebugInfo_cb hidl_cb) {
    alloc_device_t* device = Gralloc0Keeper::get().device();
    char buf[4096] = {};
    if (device->dump) {
        device->dump(device, buf, sizeof(buf));
        buf[sizeof(buf) - 1] = '\0';
    }

    hidl_cb(hidl_string(std::string(buf) + Gralloc0Keeper::get().dump()));

    return Void();
}

Return<void> Gralloc0Allocator::allocate(const BufferDescriptor& descriptor,
                                         uint32_t count, allocate_cb hidl_cb) {
    IMapper::BufferDescriptorInfo descriptorInfo;
    if (!grallocDecodeBufferDescriptor(descriptor, &descriptorInfo)) {
        hidl_cb(Error::BAD_DESCRIPTOR, 0, hidl_vec<hidl_handle>());
        return Void();
    }

    Error error = Error::NONE;
    uint32_t stride = 0;
    std::vector<hidl_handle> buffers;
    buffers.reserve(count);

    // allocate the buffers
    for (uint32_t i = 0; i < count; i++) {
        buffer_handle_t tmpBuffer;
        uint32_t tmpStride;
        error = allocateOne(descriptorInfo, &tmpBuffer, &tmpStride);
        if (error != Error::NONE) {
            break;
        }

        if (stride == 0) {
            stride = tmpStride;
        } else if (stride != tmpStride) {
            // non-uniform strides
            Gralloc0Keeper::get().release(tmpBuffer);
            stride = 0;
            error = Error::UNSUPPORTED;
            break;
        }

        buffers.emplace_back(hidl_handle(tmpBuffer));
    }

    // return the buffers
    hidl_vec<hidl_handle> hidl_buffers;
    if (error == Error::NONE) {
        hidl_buffers.setToExternal(buffers.data(), buffers.size());
    }
    hidl_cb(error, stride, hidl_buffers);

    // Drop the allocator's reference. In the gralloc0 blob the original owns the
    // GPU node, so it stays alive while a clone imported in this process does.
    for (const auto& buffer : buffers) {
        Gralloc0Keeper::get().release(buffer.getNativeHandle());
    }

    return Void();
}

Error Gralloc0Allocator::allocateOne(const IMapper::BufferDescriptorInfo& info,
                                     buffer_handle_t* outBuffer,
                                     uint32_t* outStride) {
    if (info.layerCount > 1 || (info.usage >> 32) != 0) {
        return Error::BAD_VALUE;
    }

    buffer_handle_t buffer = nullptr;
    int stride = 0;
    int result = Gralloc0Keeper::get().alloc(info.width, info.height,
                                             static_cast<int>(info.format),
                                             info.usage, &buffer, &stride);
    if (result) {
        switch (result) {
            case -EINVAL:
                return Error::BAD_VALUE;
            default:
                return Error::NO_RESOURCES;
        }
    }

    *outBuffer = buffer;
    *outStride = stride;

    return Error::NONE;
}

IAllocator* HIDL_FETCH_IAllocator(const char* /* name */) {
    const hw_module_t* module = nullptr;
    int err = hw_get_module(GRALLOC_HARDWARE_MODULE_ID, &module);
    if (err) {
        ALOGE("failed to get gralloc module");
        return nullptr;
    }

    uint8_t major = (module->module_api_version >> 8) & 0xff;
    if (major != 0) {
        ALOGE("lt02wifi allocator only drives gralloc0, module is %d.x", major);
        return nullptr;
    }

    return new Gralloc0Allocator();
}

}  // namespace implementation
}  // namespace V2_0
}  // namespace allocator
}  // namespace graphics
}  // namespace hardware
}  // namespace android
