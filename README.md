# android_device_samsung_lt02wifi (lineage-17.1)

Arvore do Galaxy Tab 3 7.0 Wi-Fi (SM-T210, lt02wifi, Marvell PXA986) para o LineageOS 17.1 (Android 10),
a versao final do tablet: o GC1000 nao tem GLES 3, e o Android 10 e o limite (DraVee, 25/10). Roda so no
kernel 6.6 (`~/Arquivo/Android/lt02wifi/src/kernel-6.6`, branch `lt02wifi`, estagio u1) e so com codigo
aberto: nenhum blob do stock.

| Peca | Como |
|---|---|
| Kernel | pronto, `vendor/samsung/lt02wifi/kernel/zImage-dtb` (argumentos no DT) e o boot.img no formato do `lt02/tools/pack-u1.sh`; `tools/kernel-pro-vendor.sh <pasta do boot66>` traz um novo |
| Raiz | dentro do system.img (`BOARD_BUILD_SYSTEM_ROOT_IMAGE`): o kernel monta o SYSTEM, sem ramdisk |
| Graficos | Mesa (etnaviv) + minigbm (backend etnaviv) + drm_hwcomposer, pelo allocator, mapper e composer padrao |
| Wi-Fi | mwifiex do kernel, firmware 14.68.35.p66 do linux-firmware (o unico binario no vendor), comandos de driver em `wifi/` |
| Luzes | `lights/`: o backlight pelo sysfs |
| Energia | `power/`: empurrao da CPU no toque e na abertura de app, touch desligado com a tela apagada |
| Recovery | o TWRP do tablet (o build nao gera recovery.img) |
| Instalacao | `m systemimage bootimage` e `tools/zip-de-entrega.sh <saida> <nome>`: zip pro TWRP com o system.img e o boot.img (o pacote OTA do 10 exige recovery.img) |

Nao funciona no 6.6 e fica declarado ausente: Bluetooth, sensores, camera, microSD e USB host. Audio
espera o driver do codec no kernel.

## Patches fora desta arvore

`patches/<projeto>/*.patch` (o nome do diretorio e o caminho com `_` no lugar de `/`, ou o arquivo
`projeto`), aplicados por `patches/aplicar.sh`, que e idempotente: drm_hwcomposer (2), Mesa (3), minigbm (2),
frameworks/base (2), frameworks/opt/net/wifi (1) e system/core (1, o FUSE do armazenamento).

## Rede de seguranca

Um boot que nao fecha volta sozinho pro TWRP: o bootguard do kernel arma as marcas de recovery do Sbl e um
prazo no watchdog, e o `configs/bootwatch.sh` desarma quando o boot fecha. O bootloader zera o `valid_boot`
(PARAM+0x7f0010) depois de um pedido de recovery e o TWRP nao devolve: o `clear_recovery_mode/` grava de
volta no boot e deixa o TWRP armado.

## Testes

```
tools/test-tree.sh                   # a arvore inteira (chama os testes de host abaixo)
tools/test-patches.sh                # aplicar.sh numa copia dos arquivos tocados
tools/test-lights.sh tools/test-power-lt02wifi.sh tools/test-wifimac.sh tools/test-bootwatch.sh
tools/test-fbcon.sh tools/test-hwc-card.sh tools/test-kernel-pro-vendor.sh tools/test-zip-de-entrega.sh
tools/test-clear-recovery-mode.sh
```

As medidas no tablet: `tools/aparelho-medir-desempenho.sh`, `tools/aparelho-medir-memoria.sh`,
`tools/aparelho-wifi-estresse.sh`, `tools/hwbench`.
