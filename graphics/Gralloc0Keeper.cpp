#define LOG_TAG "Gralloc0Keeper"

#include "Gralloc0Keeper.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include <log/log.h>

namespace lt02wifi {

Gralloc0Keeper& Gralloc0Keeper::get() {
    // Vaza de proposito, como o gRegisteredHandles do mapper: o GraphicBufferMapper usa o
    // mapper ate o fim do processo, depois dos destrutores estaticos.
    static Gralloc0Keeper* keeper = new Gralloc0Keeper();
    return *keeper;
}

Gralloc0Keeper::Gralloc0Keeper(alloc_device_t* device) : mDevice(device) {}

alloc_device_t* Gralloc0Keeper::device() {
    std::lock_guard<std::mutex> lock(mMutex);
    if (!mDevice) {
        const hw_module_t* module = nullptr;
        int err = hw_get_module(GRALLOC_HARDWARE_MODULE_ID, &module);
        if (err) {
            LOG_ALWAYS_FATAL("failed to get gralloc module: %s", strerror(-err));
        }
        err = gralloc_open(module, &mDevice);
        if (err) {
            LOG_ALWAYS_FATAL("failed to open gralloc0 device: %s", strerror(-err));
        }
    }
    return mDevice;
}

int Gralloc0Keeper::alloc(int width, int height, int format, int usage,
                          buffer_handle_t* outHandle, int* outStride) {
    alloc_device_t* dev = device();
    int err = dev->alloc(dev, width, height, format, usage, outHandle, outStride);
    if (err) {
        return err;
    }
    std::lock_guard<std::mutex> lock(mMutex);
    if (!mRefs.emplace(*outHandle, 1).second) {
        LOG_ALWAYS_FATAL("gralloc0 returned handle %p, which is still alive", *outHandle);
    }
    return 0;
}

void Gralloc0Keeper::imported(buffer_handle_t raw, buffer_handle_t clone) {
    std::lock_guard<std::mutex> lock(mMutex);
    // Clone de clone tambem segura o original de verdade
    auto o = mOriginals.find(raw);
    buffer_handle_t original = o != mOriginals.end() ? o->second : raw;
    auto r = mRefs.find(original);
    if (r == mRefs.end()) {
        return;  // handle de outro processo
    }
    if (!mOriginals.emplace(clone, original).second) {
        ALOGE("clone %p of %p imported twice; not counted again", clone, original);
        return;
    }
    r->second++;
}

void Gralloc0Keeper::release(buffer_handle_t handle) {
    buffer_handle_t original = handle;
    alloc_device_t* dev;
    {
        std::lock_guard<std::mutex> lock(mMutex);
        auto o = mOriginals.find(handle);
        if (o != mOriginals.end()) {
            original = o->second;
            mOriginals.erase(o);
        }
        auto r = mRefs.find(original);
        if (r == mRefs.end()) {
            return;  // clone de handle de outro processo
        }
        if (--r->second > 0) {
            return;
        }
        mRefs.erase(r);
        dev = mDevice;  // ja aberto: o original veio do alloc()
    }
    // Fora do lock: o free do blob pega o mutex dele
    int err = dev->free(dev, original);
    if (err) {
        ALOGE("gralloc0 free(%p) failed: %d", original, err);
    }
}

std::string Gralloc0Keeper::dump() {
    std::lock_guard<std::mutex> lock(mMutex);
    char buf[128];
    snprintf(buf, sizeof(buf), "Gralloc0Keeper: %zu originals alive, %zu clones holding them\n",
             mRefs.size(), mOriginals.size());
    return buf;
}

native_handle_t* Gralloc0Keeper::clone(const native_handle_t* handle) {
    native_handle_t* copy = native_handle_create(handle->numFds, handle->numInts);
    if (!copy) {
        return nullptr;
    }
    for (int i = 0; i < handle->numFds; i++) {
        if (handle->data[i] < 0) {
            copy->data[i] = handle->data[i];
            continue;
        }
        copy->data[i] = dup(handle->data[i]);
        if (copy->data[i] < 0) {
            copy->numFds = i;
            close(copy);
            native_handle_delete(copy);
            return nullptr;
        }
    }
    memcpy(&copy->data[handle->numFds], &handle->data[handle->numFds],
           sizeof(int) * handle->numInts);
    return copy;
}

void Gralloc0Keeper::close(const native_handle_t* handle) {
    for (int i = 0; i < handle->numFds; i++) {
        if (handle->data[i] >= 0) {
            ::close(handle->data[i]);
        }
    }
}

}  // namespace lt02wifi
