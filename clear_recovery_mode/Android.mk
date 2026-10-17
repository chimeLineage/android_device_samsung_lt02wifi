LOCAL_PATH := $(call my-dir)

# Estatico: o openrecoveryscript roda o mesmo binario dentro do TWRP, que nao
# tem o linker nem as bibliotecas do /system.
include $(CLEAR_VARS)
LOCAL_SRC_FILES := clear_recovery_mode.c
LOCAL_MODULE := clear_recovery_mode
LOCAL_MODULE_TAGS := optional
LOCAL_FORCE_STATIC_EXECUTABLE := true
LOCAL_STATIC_LIBRARIES := libc
LOCAL_CFLAGS := -Wall -Werror
include $(BUILD_EXECUTABLE)
