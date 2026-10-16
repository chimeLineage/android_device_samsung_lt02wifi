# android_device_samsung_lt02wifi (cm-14.1)

Árvore do Galaxy Tab 3 7.0 Wi-Fi (SM-T210, lt02wifi, Marvell PXA986) para o LineageOS 14.1,
independente do `lt02-common`, que nunca foi publicado.

| Peça | Origem |
|---|---|
| BoardConfig, init, fstab, overlay | gr8nole/android_device_samsung_lt02wifi `master` (CM11), revisado para o Android 7 |
| `lineage.mk` | misanthropy81/android_device_samsung_lt02wifi `cm-14.1` |
| `ueventd.pxa988.rc`, `audio_policy.conf`, `media_codecs.xml`, `media_profiles.xml` | stock T210XXBNI1 |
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

## Testes

```
tools/test-tree.sh [dump]            # gerador, vendor, overlay e, depois do build, símbolos dos blobs
tools/check-blob-symbols.py out/target/product/lt02wifi/system
```

Shims ficam em `shims/` e entram pelo `LINKER_FORCED_SHIM_LIBS` do BoardConfig.
