# Produto LineageOS do Galaxy Tab 3 7.0 Wi-Fi (SM-T210, lt02wifi)

$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)
$(call inherit-product, device/samsung/lt02wifi/device.mk)
$(call inherit-product, vendor/lineage/config/common_full_tablet_wifionly.mk)

# Tela 600x1024 (o system.prop gira o painel pelo ro.surface_flinger.primary_display_orientation)
TARGET_SCREEN_HEIGHT := 1024
TARGET_SCREEN_WIDTH := 600

PRODUCT_NAME := lineage_lt02wifi
PRODUCT_DEVICE := lt02wifi
PRODUCT_BRAND := samsung
PRODUCT_MODEL := SM-T210
PRODUCT_MANUFACTURER := samsung
PRODUCT_RELEASE_NAME := lt02wifi

