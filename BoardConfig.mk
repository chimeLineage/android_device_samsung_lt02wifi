# BoardConfig do SM-T210 (lt02wifi), Marvell PXA986, sem lt02-common.
# Base: gr8nole CM11 (android_device_samsung_lt02wifi master), adaptado ao cm-14.1.

DEVICE_PATH := device/samsung/lt02wifi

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

# Kernel (misanthropy81/android_kernel_samsung_lt02, cm-14.1), build inline.
# Cabeçalho do boot.img: o mesmo do gr8nole e do goyawifi (PXA986). O CONFIG_CMDLINE
# do defconfig já traz initrd=0x01100000 e androidboot.selinux=permissive, e o
# bootloader acrescenta o resto (CMDLINE_FROM_BOOTLOADER + CMDLINE_EXTEND).
TARGET_KERNEL_SOURCE := kernel/samsung/lt02
TARGET_KERNEL_CONFIG := pxa986_lt02_defconfig
BOARD_KERNEL_IMAGE_NAME := zImage
BOARD_KERNEL_BASE := 0x10000000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_MKBOOTIMG_ARGS := --ramdisk_offset 0x01000000
# boot_devices: o init do primeiro estagio cria os links by-name do /system sem o ueventd.
# log_buf_len: o buffer padrao do 3.4 girou antes dos 145 s no 17.1 #6 e o dmesg da foto do
# bootwatch perdeu o boot inteiro (USB, adbd, logd).
BOARD_KERNEL_CMDLINE := androidboot.hardware=pxa988 androidboot.selinux=permissive androidboot.boot_devices=sdhci-pxav3.2 log_buf_len=1M

# Partições (tamanhos do /proc/partitions do stock T210XXBNI1)
BOARD_BOOTIMAGE_PARTITION_SIZE := 12582912
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 12582912
BOARD_SYSTEMIMAGE_PARTITION_SIZE := 1507852288
BOARD_USERDATAIMAGE_PARTITION_SIZE := 5775540224
BOARD_CACHEIMAGE_PARTITION_SIZE := 209715200
BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_FLASH_BLOCK_SIZE := 131072
TARGET_USERIMAGES_USE_EXT4 := true

# Binder de 64 bits (o kernel tem o binder com hwbinder/vndbinder portado) e
# manifesto dos HALs, que entram por passthrough (sem Treble)
TARGET_USES_64_BIT_BINDER := true

# APEX achatado: o APEX atualizavel monta com loop + dm-verity, e o kernel 3.4 nao tem dm-verity
TARGET_FLATTEN_APEX := true

# Pontos de montagem do fstab que a raiz do 10 nao cria (a raiz vem do system.img). Sem o /efs o
# mount_all falha, o ro.crypto.state fica vazio e o "on zygote-start" do init.rc nunca da start no
# zygote: no 17.1 #9, com o SurfaceFlinger estavel, o zygote nao subiu (no #7 e no #8 ele so subia
# pelo onrestart do SurfaceFlinger que caia). test-tree.sh 6u.
BOARD_ROOT_EXTRA_FOLDERS := efs
DEVICE_MANIFEST_FILE := $(DEVICE_PATH)/manifest.xml

# Blobs KitKat com relocação de texto (libgpucsc, libippsp, liblvvefs)
TARGET_NEEDS_PLATFORM_TEXT_RELOCATIONS := true

# Shims para blobs KitKat (tools/check-blob-symbols.py lista o que falta)
# libacm.so (ctl_codec do alsa-lib) usa o MD5 que no KitKat vinha do processo; o
# libcrypto do N exporta MD5_Init/Update/Final
TARGET_LD_SHIM_LIBS := /system/lib/hw/audio.primary.mrvl.so|libshim_audio.so:/system/lib/libacm.so|libcrypto.so

# Gráficos (Vivante GC1000, blobs libEGL/libGLES*_MRVL)
USE_OPENGL_RENDERER := true
NUM_FRAMEBUFFER_SURFACE_BUFFERS := 3
# Kernel 6.6: o mesmo GC1000 pelo etnaviv, com o Mesa (libGLES_mesa + etnaviv_dri.so); o 3.4 segue
# nos blobs. Quem escolhe e o configs/kernel66/kernel66.rc (ro.hardware.egl/gralloc/hwcomposer)
BOARD_GPU_DRIVERS := etnaviv

# Audio: politica em XML (configs/audio_policy_configuration.xml); o 10 recusa o .conf
USE_XML_AUDIO_POLICY_CONF := 1

# Wi-Fi Marvell SD8787 (driver mlan/sd8xxx embutido no kernel, cfg80211)
BOARD_WLAN_DEVICE := mrvl
BOARD_HAVE_MARVELL_WIFI := true
WPA_SUPPLICANT_VERSION := VER_0_8_X
BOARD_WPA_SUPPLICANT_DRIVER := NL80211
BOARD_WPA_SUPPLICANT_PRIVATE_LIB := lib_driver_cmd_mrvl
BOARD_HOSTAPD_DRIVER := NL80211
BOARD_HOSTAPD_PRIVATE_LIB := lib_driver_cmd_mrvl
WIFI_DRIVER_FW_PATH_PARAM := "/sys/module/sd8xxx/parameters/firmware_path"
WIFI_DRIVER_FW_PATH_STA := "/system/etc/firmware/mrvl/sd8787_uapsta.bin"
WIFI_DRIVER_FW_PATH_AP := "/system/etc/firmware/mrvl/sd8787_uapsta.bin"
WIFI_DRIVER_FW_PATH_P2P := "/system/etc/firmware/mrvl/sd8787_uapsta.bin"
# O chip so aparece no SDIO depois do rfkill; a HAL espera o wlan0 subir com o
# firmware. Nomes e modo cfg80211 vem do CONFIG_CMDLINE do kernel (sd8xxx.*).
WIFI_DRIVER_STATE_CTRL_PARAM := "/sys/class/rfkill/rfkill0/state"
WIFI_DRIVER_STATE_ON := "1"
WIFI_DRIVER_STATE_OFF := "0"
WIFI_DRIVER_OPERSTATE_PATH := "/sys/class/net/wlan0/operstate"

# Bluetooth: declarado ausente no Android (configs/permissions/lt02wifi-sem-bluetooth.xml). As flags seguem ate um
# build do 17.1 provar a arvore sem elas (o libbt-vendor ja saiu do PRODUCT_PACKAGES)
BOARD_HAVE_BLUETOOTH := true
BOARD_HAVE_BLUETOOTH_MRVL := true
BOARD_BLUETOOTH_BDROID_BUILDCFG_INCLUDE_DIR := $(DEVICE_PATH)/bluetooth

# Carregamento com o aparelho desligado
BOARD_CHARGER_ENABLE_SUSPEND := true
BOARD_CHARGING_MODE_BOOTING_LPM := /sys/class/power_supply/battery/batt_lp_charging

# Recovery
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/rootdir/fstab.pxa988
TARGET_RECOVERY_PIXEL_FORMAT := "RGB_565"
BOARD_HAS_NO_SELECT_BUTTON := true
BOARD_HAS_LARGE_FILESYSTEM := true

# Propriedades
TARGET_SYSTEM_PROP := $(DEVICE_PATH)/system.prop

# Recovery: ramdisk em lzma pra caber no limite do bootloader (o stock tinha 8,5 MB; o gzip deu 9,3)
LZMA_RAMDISK_TARGETS := recovery

