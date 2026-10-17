LOCAL_PATH := $(call my-dir)

# O libcutils do KitKat exportava list_init, list_add_tail e list_remove. No
# Android 7 elas viraram inline no cabeçalho, e o audio.primary.mrvl.so ficou
# sem dono para esses símbolos. O linker carrega este shim junto com o HAL
# (TARGET_LD_SHIM_LIBS no BoardConfig).
include $(CLEAR_VARS)
LOCAL_SRC_FILES := cutils_list.c
LOCAL_MODULE := libshim_audio
LOCAL_MODULE_TAGS := optional
include $(BUILD_SHARED_LIBRARY)

include $(CLEAR_VARS)
LOCAL_SRC_FILES := atomic.c
LOCAL_MODULE := libshim_atomic
LOCAL_MODULE_TAGS := optional
include $(BUILD_SHARED_LIBRARY)
