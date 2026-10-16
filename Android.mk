LOCAL_PATH := $(call my-dir)

ifeq ($(TARGET_DEVICE),lt02wifi)
include $(call all-makefiles-under,$(LOCAL_PATH))
endif
