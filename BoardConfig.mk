# BoardConfig do SM-T210 (lt02wifi), Marvell PXA986: Lineage 17.1 no kernel 6.6, so codigo aberto
# (Mesa/etnaviv, minigbm, drm_hwcomposer, mwifiex), sem blobs do stock.

DEVICE_PATH := device/samsung/lt02wifi

# O kernel pronto (vendor/samsung/lt02wifi/kernel: TARGET_PREBUILT_KERNEL e o ramdisk vazio)
-include vendor/samsung/lt02wifi/BoardConfigVendor.mk

# Plataforma
TARGET_ARCH := arm
TARGET_ARCH_VARIANT := armv7-a-neon
TARGET_CPU_ABI := armeabi-v7a
TARGET_CPU_ABI2 := armeabi
TARGET_CPU_VARIANT := cortex-a9
TARGET_CPU_SMP := true
TARGET_BOARD_PLATFORM := mrvl
TARGET_BOOTLOADER_BOARD_NAME := PXA988
TARGET_NO_BOOTLOADER := true
TARGET_NO_RADIOIMAGE := true
TARGET_OTA_ASSERT_DEVICE := lt02wifi,SM-T210,lt02

# Kernel 6.6 (~/Arquivo/Android/lt02wifi/src/kernel-6.6, estagio u1), compilado e empacotado fora daqui
# (vendor/samsung/lt02wifi/kernel/LEIA.txt): o zImage-dtb leva os argumentos no DT, porque o Sbl ignora a
# linha de comando do boot.img, e o kernel monta o SYSTEM como raiz, sem ramdisk. O boot.img sai como o do
# lt02/tools/pack-u1.sh, o que o tablet ja boota: os mesmos enderecos e um ramdisk vazio (com a raiz no
# system.img o build nao poria ramdisk, e um boot.img sem ele nunca passou pelo Sbl). Sem recovery: o TWRP
# do tablet fica. A raiz vai dentro do system.img (BOARD_BUILD_SYSTEM_ROOT_IMAGE). test-tree.sh 6q.
BOARD_KERNEL_BASE := 0x10000000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_MKBOOTIMG_ARGS := --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 --second_offset 0x00f00000 \
    --tags_offset 0x00000100 --ramdisk $(LT02WIFI_RAMDISK_VAZIO)
TARGET_NO_RECOVERY := true
BOARD_BUILD_SYSTEM_ROOT_IMAGE := true

# Particoes (tamanhos do /proc/partitions do stock T210XXBNI1)
BOARD_BOOTIMAGE_PARTITION_SIZE := 12582912
BOARD_SYSTEMIMAGE_PARTITION_SIZE := 1507852288
BOARD_USERDATAIMAGE_PARTITION_SIZE := 5775540224
BOARD_CACHEIMAGE_PARTITION_SIZE := 209715200
BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_FLASH_BLOCK_SIZE := 131072
TARGET_USERIMAGES_USE_EXT4 := true
# O fstab que os scripts do zip leem pra achar as particoes (sem recovery.img, so isso)
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/rootdir/fstab.pxa988

# Binder de 64 bits e manifesto dos HALs (sem Treble: passthrough ou processo proprio)
TARGET_USES_64_BIT_BINDER := true
DEVICE_MANIFEST_FILE := $(DEVICE_PATH)/manifest.xml

# APEX achatado: sem loop nem dm-verity por APEX no boot
TARGET_FLATTEN_APEX := true

# A raiz e o SYSTEM montado so de leitura: o ponto de montagem do /efs tem que vir na imagem. Sem ele o
# mount_all falha, o ro.crypto.state fica vazio e o zygote nunca sobe (17.1 #9). test-tree.sh 6u.
BOARD_ROOT_EXTRA_FOLDERS := efs

# Graficos: o GC1000 pelo etnaviv com o Mesa (libGLES_mesa + gallium_dri.so); system.prop escolhe
# o EGL, o gralloc e o HWC
BOARD_GPU_DRIVERS := etnaviv
NUM_FRAMEBUFFER_SURFACE_BUFFERS := 3

# Audio: politica em XML (configs/audio_policy_configuration.xml)
USE_XML_AUDIO_POLICY_CONF := 1

# Wi-Fi: SD8787 pelo mwifiex do kernel (cfg80211). Os comandos de driver do supplicant e do hostapd vem
# da lib do device (wifi/driver_cmd_lt02wifi.c)
WPA_SUPPLICANT_VERSION := VER_0_8_X
BOARD_WPA_SUPPLICANT_DRIVER := NL80211
BOARD_WPA_SUPPLICANT_PRIVATE_LIB := lib_driver_cmd_lt02wifi
BOARD_HOSTAPD_DRIVER := NL80211
BOARD_HOSTAPD_PRIVATE_LIB := lib_driver_cmd_lt02wifi

# Carregamento com o aparelho desligado
BOARD_CHARGER_ENABLE_SUSPEND := true

# Propriedades
TARGET_SYSTEM_PROP := $(DEVICE_PATH)/system.prop
