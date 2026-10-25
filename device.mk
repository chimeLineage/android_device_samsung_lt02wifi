# device.mk do SM-T210 (lt02wifi): Lineage 17.1 no kernel 6.6.

LOCAL_PATH := device/samsung/lt02wifi

$(call inherit-product, $(SRC_TARGET_DIR)/product/languages_full.mk)
# O firmware do Wi-Fi (o unico binario fora do kernel)
$(call inherit-product, vendor/samsung/lt02wifi/lt02wifi-vendor.mk)

DEVICE_PACKAGE_OVERLAYS += $(LOCAL_PATH)/overlay

# Tela 7" 600x1024, mdpi (ro.sf.lcd_density=160)
PRODUCT_CHARACTERISTICS := tablet
PRODUCT_AAPT_CONFIG := normal large mdpi hdpi
PRODUCT_AAPT_PREF_CONFIG := mdpi

# Raiz (dentro do system.img): o primeiro estagio do init le o fstab daqui, e o kernel ja montou o SYSTEM
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/fstab.pxa988:root/fstab.pxa988 \
    $(LOCAL_PATH)/rootdir/init.pxa988.rc:root/init.pxa988.rc \
    $(LOCAL_PATH)/rootdir/ueventd.pxa988.rc:root/ueventd.pxa988.rc

# Recursos de hardware (so o que o kernel 6.6 tem: sem sensores, sem USB host, sem Bluetooth)
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/tablet_core_hardware.xml:system/etc/permissions/tablet_core_hardware.xml \
    frameworks/native/data/etc/android.hardware.wifi.xml:system/etc/permissions/android.hardware.wifi.xml \
    frameworks/native/data/etc/android.hardware.wifi.direct.xml:system/etc/permissions/android.hardware.wifi.direct.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.jazzhand.xml:system/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:system/etc/permissions/android.hardware.usb.accessory.xml \
    $(LOCAL_PATH)/configs/permissions/lt02wifi-sem-bluetooth.xml:system/etc/permissions/lt02wifi-sem-bluetooth.xml

# HALs (manifest.xml). Graficos abertos: Mesa (etnaviv), gralloc minigbm (backend etnaviv,
# patches/external_minigbm) pelo allocator e pelo mapper padrao, e drm_hwcomposer pelo composer@2.1-impl,
# que roda dentro do SurfaceFlinger. test-tree.sh 6ah
PRODUCT_PACKAGES += \
    libGLES_mesa \
    gralloc.minigbm \
    hwcomposer.drm_minigbm \
    android.hardware.graphics.allocator@2.0-impl \
    android.hardware.graphics.mapper@2.0-impl \
    android.hardware.graphics.composer@2.1-impl \
    android.hardware.audio@2.0-impl \
    android.hardware.audio.effect@2.0-impl \
    android.hardware.configstore@1.0-service \
    android.hardware.drm@1.0-impl \
    android.hardware.drm@1.0-service \
    android.hardware.keymaster@3.0-impl \
    android.hardware.light@2.0-impl \
    android.hardware.light@2.0-service \
    lights.pxa988 \
    android.hardware.power@1.1-service.lt02wifi \
    powerboost.conf.lt02wifi \
    android.hardware.renderscript@1.0-impl \
    android.hardware.usb@1.0-service \
    wificond

# Audio: o r_submix do AOSP (gravacao da tela); o primario espera o driver do codec no kernel
PRODUCT_PACKAGES += \
    audio.r_submix.default \
    libaudio-resampler \
    libtinyalsa

# Politica de audio em XML (o 10 nao le o .conf); os volumes vem dos modelos do AOSP
AUDIO_POLICY_AOSP := frameworks/av/services/audiopolicy/config
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    $(AUDIO_POLICY_AOSP)/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    $(AUDIO_POLICY_AOSP)/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml

# Midia: os codecs de software do Google (configs/media_codecs.xml)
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

# O overlay do wlan0 com p2p_disabled=1: o mwifiex anuncia P2P no proprio wlan0, o supplicant iniciava o
# P2P nele e o registrava no HIDL como interface P2P, e o framework nao achava a STA ("Failed to create
# ISupplicantIface 1", 23/10). O p2p0 tem o overlay dele. test-tree.sh 6ao.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/wpa_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant_overlay.conf \
    $(LOCAL_PATH)/configs/p2p_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/p2p_supplicant_overlay.conf

# Carregamento desligado
PRODUCT_PACKAGES += \
    charger_res_images

# USB: adb ligado no userdebug
PRODUCT_DEFAULT_PROPERTY_OVERRIDES += \
    persist.sys.usb.config=mtp,adb

# Diversos
PRODUCT_PACKAGES += \
    com.android.future.usb.accessory

# Rede de seguranca: o boot que nao fecha volta pro TWRP (configs/bootwatch.rc com o bootguard do
# kernel), e o valid_boot volta a 1 depois de um pedido de recovery (o TWRP nao devolve)
PRODUCT_PACKAGES += \
    clear_recovery_mode
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/bootwatch.rc:system/etc/init/bootwatch.rc \
    $(LOCAL_PATH)/configs/bootwatch.sh:system/etc/bootwatch.sh

# Scripts do boot: o MAC e o nome do Wi-Fi, o fbcon fora do console, o card da tela pro HWC e o wakelock
# da animacao de boot
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/configs/wifimac.sh:system/etc/wifimac.sh \
    $(LOCAL_PATH)/configs/fbcon.sh:system/etc/fbcon.sh \
    $(LOCAL_PATH)/configs/hwc-card.sh:system/etc/hwc-card.sh \
    $(LOCAL_PATH)/configs/bootanim-wakelock.rc:system/etc/init/bootanim-wakelock.rc
