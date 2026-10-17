# android_device_samsung_lt02wifi (cm-14.1)

Árvore do Galaxy Tab 3 7.0 Wi-Fi (SM-T210, lt02wifi, Marvell PXA986) para o LineageOS 14.1,
independente do `lt02-common`, que nunca foi publicado.

| Peça | Origem |
|---|---|
| BoardConfig, init, fstab, overlay | gr8nole/android_device_samsung_lt02wifi `master` (CM11), revisado para o Android 7 |
| `lineage.mk` | misanthropy81/android_device_samsung_lt02wifi `cm-14.1` |
| `ueventd.pxa988.rc`, `media_profiles.xml` | stock T210XXBNI1 |
| `media_codecs.xml` | formato do N, so os codecs do Google: o do stock repete nomes e o parser do N recusa a lista inteira |
| `audio_policy.conf` | formato do N, com as saidas do stock (o original esta em `audio_policy.conf.stock-samsung`) |
| Kernel | misanthropy81/android_kernel_samsung_lt02 `cm-14.1`, `pxa986_lt02_defconfig`, build inline |
| Blobs | `proprietary-files.txt`, gerado do dump do stock por `tools/gen-proprietary-files.py` |

## Blobs

```
tools/gen-proprietary-files.py <dump>/system <raiz do cm-14.1> > proprietary-files.txt
./extract-files.sh <dump>          # o dump é o diretório que contém system/
```

O gerador parte dos HALs listados em `ROOTS` e segue o DT_NEEDED de cada ELF. Ele só inclui uma
biblioteca quando nenhum Android.mk ou Android.bp do cm-14.1 declara um módulo com o mesmo nome.

## Estado

- SELinux permissivo (`androidboot.selinux=permissive` no cmdline).
- Sem câmera, GPS e NFC nesta primeira versão.
- O bootloader ignora o cmdline do boot.img: parametros de kernel vao no `CONFIG_CMDLINE`
  do `pxa986_lt02_defconfig` (ex.: `sd8xxx.*` do Wi-Fi).
- `configs/debug/adb-root.rc` deixa o adbd root desde o boot (bring-up; tirar num build de uso).

## Wi-Fi (SD8787)

O driver `sd8xxx` e embutido. A HAL liga o chip pelo `rfkill0` (`WIFI_DRIVER_STATE_CTRL_PARAM`),
espera o `wlan0` (`WIFI_DRIVER_OPERSTATE_PATH`) e grava o firmware em `firmware_path`, um parametro
que o kernel so registra (os tres modos usam o mesmo firmware). Nomes `wlan0`/`p2p0` e modo
cfg80211 vem do `CONFIG_CMDLINE`. Com P2P a HAL sobe o servico `p2p_supplicant`; o modelo do
`wpa_supplicant.conf` sai de `wifi/Android.mk`.

## Recovery e valid_boot

O bootloader zera o `valid_boot` (PARAM+0x7f0010) quando atende um pedido de recovery por
software (`reboot recovery`) e dai em diante so boota o recovery ate alguem gravar 1. O recovery
stock gravava; o TWRP nao. O `clear_recovery_mode/` faz isso no Lineage:

- no `post-fs`: grava `valid_boot=1`, limpa o `reco` do RTC_BR0 e deixa
  `/cache/recovery/openrecoveryscript`;
- servico `clear_recovery` (`--watch`): rearma o script quando o
  `RecoverySystem.handleAftermath()` apaga o `/cache/recovery` no BOOT_COMPLETED;
- no TWRP o script roda o mesmo binario e termina num comando desconhecido de proposito
  (`fica_no_twrp`), porque um script sem erro faz o TWRP reiniciar sozinho pro sistema.

## Patches fora desta arvore

`patches/<projeto>/*.patch` (o nome do diretorio e o caminho com `_` no lugar de `/`), aplicados
por `patches/aplicar.sh`, que e idempotente. Hoje so o `frameworks/native`: a query 1000 do
`libEGL_MRVL` do KitKat e o `dpy/sur` que o HWC Vivante passa ao `eglGetRenderBufferANDROID`,
os dois sob `TARGET_HAS_MRVL_LEGACY_EGL`.

## Testes

```
tools/test-tree.sh [dump]            # gerador, vendor, overlay e, depois do build, símbolos dos blobs
tools/check-blob-symbols.py out/target/product/lt02wifi/system
tools/test-clear-recovery-mode.sh    # PARAM e RTC falsos, openrecoveryscript e --watch
tools/test-patches.sh                # aplicar.sh numa copia dos arquivos tocados
tools/check-media-codecs.py configs/media_codecs.xml frameworks/av/media/libstagefright/data
```

Shims ficam em `shims/` e entram pelo `LINKER_FORCED_SHIM_LIBS` do BoardConfig.
