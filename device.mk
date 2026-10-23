# device.mk do SM-T210 (lt02wifi), cm-14.1, independente do lt02-common.

LOCAL_PATH := device/samsung/lt02wifi

$(call inherit-product, $(SRC_TARGET_DIR)/product/languages_full.mk)
$(call inherit-product-if-exists, vendor/samsung/lt02wifi/lt02wifi-vendor.mk)

DEVICE_PACKAGE_OVERLAYS += $(LOCAL_PATH)/overlay

# Tela 7" 600x1024, mdpi (ro.sf.lcd_density=160)
PRODUCT_CHARACTERISTICS := tablet
PRODUCT_AAPT_CONFIG := normal large mdpi hdpi
PRODUCT_AAPT_PREF_CONFIG := mdpi

# Ramdisk do primeiro estagio: so o fstab, pra o init montar o /system (first_stage_mount) e fazer
# pivot pra ele; sem isto o init executa um /system/bin/init que nao existe (17.1 #5, 19/10)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/fstab.pxa988:$(TARGET_COPY_OUT_RAMDISK)/fstab.pxa988

# Raiz (no 10 vai dentro do system.img). O fstab da raiz e o do segundo estagio: particoes pelo
# numero, que valem com o 3.4 e com o 6.6 (rootdir/fstab.pxa988.system, test-tree 6ag)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/fstab.pxa988.system:root/fstab.pxa988 \
    $(LOCAL_PATH)/rootdir/init.pxa988.rc:root/init.pxa988.rc \
    $(LOCAL_PATH)/rootdir/init.pxa988.usb.rc:root/init.pxa988.usb.rc \
    $(LOCAL_PATH)/rootdir/ueventd.pxa988.rc:root/ueventd.pxa988.rc

# Recursos de hardware (só o que tem HAL nesta árvore)
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/tablet_core_hardware.xml:system/etc/permissions/tablet_core_hardware.xml \
    frameworks/native/data/etc/android.hardware.wifi.xml:system/etc/permissions/android.hardware.wifi.xml \
    frameworks/native/data/etc/android.hardware.wifi.direct.xml:system/etc/permissions/android.hardware.wifi.direct.xml \
    frameworks/native/data/etc/android.hardware.sensor.accelerometer.xml:system/etc/permissions/android.hardware.sensor.accelerometer.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.jazzhand.xml:system/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:system/etc/permissions/android.hardware.usb.accessory.xml \
    frameworks/native/data/etc/android.hardware.usb.host.xml:system/etc/permissions/android.hardware.usb.host.xml

# HIDL: os HALs legados (blobs do KitKat) entram por passthrough (manifest.xml)
# graphics: allocator e mapper do device (graphics/), no lugar dos -impl padrao; o composer@2.1-impl
# roda dentro do SurfaceFlinger e, sem modulo hwcomposer no build, o HwcLoader dele usa o
# HWC2OnFbAdapter do AOSP sobre o fb0 do gralloc.mrvl (proprietary-files.txt, test-tree.sh 6s)
PRODUCT_PACKAGES += \
    android.hardware.graphics.composer@2.1-impl \
    android.hardware.audio@2.0-impl \
    android.hardware.audio.effect@2.0-impl \
    android.hardware.configstore@1.0-service \
    android.hardware.drm@1.0-impl \
    android.hardware.drm@1.0-service \
    android.hardware.graphics.allocator@2.0-impl-lt02wifi \
    android.hardware.graphics.mapper@2.0-impl-lt02wifi \
    android.hardware.keymaster@3.0-impl \
    android.hardware.light@2.0-impl \
    android.hardware.light@2.0-service \
    android.hardware.power@1.1-service.lt02wifi \
    powerboost.conf.lt02wifi \
    powerboost-6.6.conf.lt02wifi \
    android.hardware.renderscript@1.0-impl \
    android.hardware.sensors@1.0-impl \
    sensors.lt02wifi \
    android.hardware.usb@1.0-service \
    wificond

# Áudio (HAL primário é blob; a2dp, usb e r_submix do AOSP)
PRODUCT_PACKAGES += \
    libshim_audio \
    audio.a2dp.default \
    audio.r_submix.default \
    audio.usb.default \
    libaudio-resampler \
    libtinyalsa

# Politica de audio em XML (o 10 nao le o .conf); os modulos do AOSP e os volumes vem dos modelos
AUDIO_POLICY_AOSP := frameworks/av/services/audiopolicy/config
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/a2dp_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/a2dp_audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/usb_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/usb_audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    $(AUDIO_POLICY_AOSP)/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml

# Midia: so os codecs de software do Google por enquanto (ver configs/media_codecs.xml)
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/media_codecs.xml:system/etc/media_codecs.xml \
    $(LOCAL_PATH)/configs/media_profiles.xml:system/etc/media_profiles.xml \
    frameworks/av/media/libstagefright/data/media_codecs_google_audio.xml:system/etc/media_codecs_google_audio.xml \
    frameworks/av/media/libstagefright/data/media_codecs_google_telephony.xml:system/etc/media_codecs_google_telephony.xml \
    frameworks/av/media/libstagefright/data/media_codecs_google_video.xml:system/etc/media_codecs_google_video.xml

# Wi-Fi
PRODUCT_PACKAGES += \
    hostapd \
    libwpa_client \
    wpa_supplicant \
    wpa_supplicant.conf

# O overlay do wlan0 com p2p_disabled=1: o mwifiex do kernel 6.6 anuncia P2P no proprio wlan0, o
# supplicant iniciava o P2P nele e o registrava no HIDL como interface P2P, e o framework nao achava a
# STA ("Failed to create ISupplicantIface 1", 23/10). O p2p0 tem o overlay dele. test-tree.sh 6ao.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/wpa_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant_overlay.conf \
    $(LOCAL_PATH)/configs/p2p_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/p2p_supplicant_overlay.conf \
    $(LOCAL_PATH)/configs/permissions/lt02wifi-sem-bluetooth.xml:system/etc/permissions/lt02wifi-sem-bluetooth.xml

# Bluetooth ausente: sem HAL pro SD8787 (configs/permissions/lt02wifi-sem-bluetooth.xml, test-tree.sh 6aj)

# Carregamento desligado
PRODUCT_PACKAGES += \
    charger_res_images

# USB: adb ligado no userdebug para o primeiro boot
PRODUCT_DEFAULT_PROPERTY_OVERRIDES += \
    persist.sys.usb.config=mtp,adb

# Bibliotecas do AOSP que os blobs importam e que nada mais instala:
# libxml2 (libacoustic, libpowerhintservice) e libion (libmvmem, do gralloc)
PRODUCT_PACKAGES += \
    libion \
    libxml2

# Diversos
PRODUCT_PACKAGES += \
    com.android.future.usb.accessory

# Devolve o valid_boot que o bootloader zera no pedido de recovery (o TWRP nao devolve)
PRODUCT_PACKAGES += \
    clear_recovery_mode

# Bring-up: adbd root desde o boot (tirar antes de um build de uso)
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/debug/adb-root.rc:system/etc/init/adb-root.rc
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/debug/bootlog.rc:system/etc/init/bootlog.rc
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/debug/bootwatch.sh:system/etc/bootwatch.sh
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/wifimac.sh:system/etc/wifimac.sh

# Kernel 6.6 (androidboot.lt02_kernel=6.6): adb pelo configfs; inerte com o 3.4 (test-tree 6ag)
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66.rc:system/etc/init/kernel66.rc
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/bootanim-wakelock.rc:system/etc/init/bootanim-wakelock.rc
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66-hwc-card.sh:system/etc/kernel66-hwc-card.sh
PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66-fbcon.sh:system/etc/kernel66-fbcon.sh
# Kernel 6.6: graficos abertos no lugar dos blobs: Mesa (etnaviv), gralloc minigbm (backend etnaviv,
# patches/external_minigbm) e drm_hwcomposer no simpledrm (test-tree 6ah)
PRODUCT_PACKAGES += \
    libGLES_mesa \
    gralloc.minigbm \
    hwcomposer.drm_minigbm
