LOCAL_PATH := $(call my-dir)

# Modelo do wpa_supplicant.conf que a HAL copia pro /data. No AOSP so os configs de
# wlan da Broadcom e da Qualcomm geram este modulo; o hardware/marvell nao tem um.
WIFI_DRIVER_SOCKET_IFACE := wlan0
include external/wpa_supplicant_8/wpa_supplicant/wpa_supplicant_conf.mk
