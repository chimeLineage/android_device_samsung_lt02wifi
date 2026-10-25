LOCAL_PATH := $(call my-dir)

# Comandos de driver do supplicant e do hostapd pro mwifiex (driver_cmd_lt02wifi.c), o
# BOARD_WPA_SUPPLICANT_PRIVATE_LIB do BoardConfig. Mesmas flags e includes do supplicant: a lib le
# campos das structs do driver_nl80211.h, que mudam com os CONFIG_* do android.config. Antes do include
# do modelo abaixo, que troca o LOCAL_PATH.
WPA_SUPPL_DIR := external/wpa_supplicant_8
include $(WPA_SUPPL_DIR)/wpa_supplicant/android.config

include $(CLEAR_VARS)
LOCAL_MODULE := lib_driver_cmd_lt02wifi
LOCAL_SRC_FILES := driver_cmd_lt02wifi.c
# as do supplicant que mudam declaracoes: o wpa_driver_nl80211_ops, o nl_sock da libnl e os
# prototipos das funcoes de P2P (o compilador confere as assinaturas daqui contra as dele)
LOCAL_CFLAGS := -mabi=aapcs-linux -Wall -Werror -Wno-unused-parameter \
    -DCONFIG_DRIVER_NL80211 -DCONFIG_LIBNL20 -DANDROID_P2P
ifdef CONFIG_ANDROID_LOG
LOCAL_CFLAGS += -DCONFIG_ANDROID_LOG
endif
LOCAL_C_INCLUDES := \
    $(WPA_SUPPL_DIR)/src \
    $(WPA_SUPPL_DIR)/src/common \
    $(WPA_SUPPL_DIR)/src/drivers \
    $(WPA_SUPPL_DIR)/src/l2_packet \
    $(WPA_SUPPL_DIR)/src/utils \
    $(WPA_SUPPL_DIR)/src/wps \
    $(WPA_SUPPL_DIR)/wpa_supplicant \
    external/libnl/include
LOCAL_SHARED_LIBRARIES := libc libcutils
include $(BUILD_STATIC_LIBRARY)

# Modelo do wpa_supplicant.conf que a HAL copia pro /data. No AOSP so os configs de
# wlan da Broadcom e da Qualcomm geram este modulo.
WIFI_DRIVER_SOCKET_IFACE := wlan0
include external/wpa_supplicant_8/wpa_supplicant/wpa_supplicant_conf.mk
