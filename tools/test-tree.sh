#!/bin/bash
# Testes da arvore lt02wifi (Lineage 17.1 no kernel 6.6). Roda no host, a partir de qualquer diretorio.
# Os numeros sao os que os comentarios do device citam (test-tree.sh 6xx); os que testavam o kernel 3.4 e
# os blobs do stock sairam com eles (25/10).
# uso: tools/test-tree.sh   (KERNEL66=<arvore do 6.6>, padrao ~/Arquivo/Android/lt02wifi/src/kernel-6.6)
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
VENDOR=$ROOT/vendor/samsung/lt02wifi
OUT=$ROOT/out/target/product/lt02wifi
KERNEL66=${KERNEL66:-$HOME/Arquivo/Android/lt02wifi/src/kernel-6.6}
RC=$DEV/rootdir/init.pxa988.rc
SP=$DEV/system.prop
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }
roda() {  # roda <descricao> <script de teste>
    if bash "$DEV/tools/$2" > /dev/null 2>&1; then ok "$1"; else falha "$1 (rode tools/$2)"; fi
}
# o bloco "on <gatilho>" inteiro do init.pxa988.rc, ate a linha vazia
bloco() { sed -n "/^on $1\$/,/^\$/p" "$RC"; }

# 3. Todo recurso do overlay existe no framework ou no lineage-sdk (o aapt recusa nome desconhecido)
desconhecidos=""
for par in "frameworks/base/core/res/res/values:$ROOT/frameworks/base/core/res/res/values" \
           "lineage-sdk/lineage/res/res/values:$ROOT/lineage-sdk/lineage/res/res/values"; do
    ov=$DEV/overlay/${par%%:*}; base=${par#*:}
    ls "$ov"/*.xml >/dev/null 2>&1 || continue
    desconhecidos+=$(grep -ho 'name="[^"]*"' "$ov"/*.xml | sort -u |
        while read -r n; do grep -rqF "$n" "$base" || echo "$n"; done)
done
[ -z "$desconhecidos" ] && ok "overlay so usa recursos existentes" || falha "overlay com recursos desconhecidos: $desconhecidos"

# 5, 6, 6b. Os testes de host do clear_recovery_mode, do patches/aplicar.sh e do bootwatch
roda "clear_recovery_mode" test-clear-recovery-mode.sh
roda "patches/aplicar.sh" test-patches.sh
roda "bootwatch.sh e bootwatch.rc" test-bootwatch.sh

# 6g. Todo Android.bp do device esta na lista subdirs do Android.bp da raiz do device: o soong nao desce
#     sozinho, e o PRODUCT_PACKAGES nao reclama de modulo que nao existe (o build #13 saiu sem allocator).
#     Depois de um build mais novo que o lights/Android.bp, os modulos do device tem que estar no out/.
listados=$(sed -n '/^subdirs/,/]/p' "$DEV/Android.bp" 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' | sort)
achados=$(cd "$DEV" && find . -mindepth 2 -name Android.bp -printf '%h\n' | sed 's|^\./||' | sort)
if [ -n "$achados" ] && [ "$listados" = "$achados" ]; then
    ok "Android.bp alcancaveis pelo soong: $(echo $achados)"
else
    falha "Android.bp: subdirs lista '$(echo $listados)', existem '$(echo $achados)'"
fi
if [ "$OUT/system/build.prop" -nt "$DEV/lights/Android.bp" ]; then
    faltam=""
    for f in vendor/lib/hw/lights.pxa988.so vendor/bin/hw/android.hardware.power@1.1-service.lt02wifi; do
        [ -f "$OUT/system/$f" ] || faltam="$faltam $f"
    done
    [ -z "$faltam" ] && ok "modulos do device no out/ do ultimo build" || falha "modulos do device fora do out/:$faltam"
else
    echo "pula  modulos do device no out/: nenhum build depois do lights/Android.bp"
fi

# 6i. O 6.6 nao tem sdcardfs: o armazenamento vai pelo FUSE (ro.sys.sdcardfs=false), que no 10 so existe
#     com o patch do system/core (o sdcard do AOSP 10 so monta sdcardfs)
if [ -d "$KERNEL66/fs" ] && [ ! -d "$KERNEL66/fs/sdcardfs" ]; then
    grep -qx 'ro.sys.sdcardfs=false' "$SP" \
        && grep -q 'run_fuse' "$DEV/patches/system_core/0001-sdcard-fuse-quando-nao-ha-sdcardfs.patch" \
        && ok "6.6 sem sdcardfs: armazenamento pelo FUSE (prop e patch)" \
        || falha "6.6 sem sdcardfs: falta ro.sys.sdcardfs=false ou o patch do FUSE"
else
    echo "pula  sdcardfs: sem a arvore do 6.6 em $KERNEL66 (ou ela tem sdcardfs)"
fi

# 6j. Composer passthrough: o drm_hwcomposer roda dentro do SurfaceFlinger, sem um salto de binder por quadro
if awk '/<name>android.hardware.graphics.composer<\/name>/{s=1; next} s && /<transport/{print; exit}' "$DEV/manifest.xml" \
       | grep -q '>passthrough<' && grep -q 'android.hardware.graphics.composer@2.1-impl' "$DEV/device.mk" \
       && ! grep -q 'graphics.composer@2.1-service' "$DEV/device.mk"; then
    ok "composer@2.1 passthrough no SurfaceFlinger"
else
    falha "composer: manifest sem passthrough, sem o composer@2.1-impl ou com o composer@2.1-service"
fi

# 6l. Politica de audio em XML (o 10 recusa o .conf): parse do XML, cada xi:include copiado pro
#     mesmo diretorio pelo device.mk, rotas e attachedDevices apontando pra portas que existem,
#     USE_XML_AUDIO_POLICY_CONF no BoardConfig e nenhum audio_policy.conf instalado
if python3 -I - "$DEV" <<'PY'
import re, sys, xml.etree.ElementTree as ET
dev = sys.argv[1]
mk = open(dev + '/device.mk').read().replace('\\\n', ' ')
board = open(dev + '/BoardConfig.mk').read()
xml = dev + '/configs/audio_policy_configuration.xml'
erros = []
root = ET.parse(xml).getroot()
XI = '{http://www.w3.org/2001/XInclude}include'
copias = re.findall(r':\$\(TARGET_COPY_OUT_VENDOR\)/etc/([\w.]+)', mk)
if 'audio_policy_configuration.xml' not in copias: erros.append('XML nao copiado pro vendor/etc')
for inc in root.iter(XI):
    if inc.get('href') not in copias: erros.append('xi:include sem copia: ' + inc.get('href'))
for mod in root.iter('module'):
    portas = {p.get('tagName') for p in mod.iter('devicePort')} | {p.get('name') for p in mod.iter('mixPort')}
    for r in mod.iter('route'):
        for n in [r.get('sink')] + r.get('sources').split(','):
            if n not in portas: erros.append('rota com porta inexistente: ' + n)
    for it in mod.iter('item'):
        if it.text not in portas: erros.append('attachedDevice inexistente: ' + it.text)
if not re.search(r'^USE_XML_AUDIO_POLICY_CONF := 1$', board, re.M): erros.append('BoardConfig sem USE_XML_AUDIO_POLICY_CONF := 1')
if 'audio_policy.conf' in mk: erros.append('device.mk ainda copia audio_policy.conf')
if erros: print('; '.join(erros))
sys.exit(1 if erros else 0)
PY
then
    ok "politica de audio em XML (includes copiados, rotas validas)"
else
    falha "politica de audio em XML (veja a linha acima)"
fi

# 6m. Scripts do init no verificador do proprio build (host_init_verifier do 10): grupo ou usuario
#     que o 10 tirou (o net_bt_stack parou o build 3 do 17.1 depois de 28 min), comando ou opcao
#     desconhecidos. Roda quando o out/ ja tem o verificador e o passwd.
HIV=$ROOT/out/host/linux-x86/bin/host_init_verifier
PW=$OUT/obj/ETC/passwd_intermediates/passwd
if [ -x "$HIV" ] && [ -f "$PW" ]; then
    ruins=""
    for rc in "$DEV"/rootdir/*.rc "$DEV"/configs/*.rc "$DEV"/power/*.rc; do
        case $(basename "$rc") in ueventd*) continue ;; esac  # sintaxe do ueventd, nao do init
        "$HIV" "$rc" "$PW" > /dev/null 2>&1 || ruins="$ruins $(basename "$rc")"
    done
    [ -z "$ruins" ] && ok "scripts do init passam no host_init_verifier" \
        || falha "host_init_verifier recusa:$ruins (rode $HIV <rc> $PW)"
else
    echo "pula  host_init_verifier: sem $HIV ou $PW"
fi

# 6o. adbd sem AIO no FunctionFS (o f_fs do 3.4 nao tinha): o 6.6 tem, mas as tres props seguem ate um
#     teste com o DraVee perto, porque um adb que nao sobe deixa o tablet sem acesso
faltam=""
for p in ro.adb.nonblocking_ffs=0 persist.adb.nonblocking_ffs=0 sys.usb.ffs.aio_compat=1; do
    grep -qx "$p" "$SP" || faltam="$faltam $p"
done
[ -z "$faltam" ] && ok "adbd sem AIO (as props do caminho ja provado)" || falha "system.prop sem:$faltam"

# 6q. O kernel pronto: o BoardConfig poe a raiz no system.img, nao gera recovery e monta o boot.img no
#     formato do pack-u1 (os enderecos dele e o ramdisk vazio pelo BOARD_MKBOOTIMG_ARGS); o vendor aponta o
#     TARGET_PREBUILT_KERNEL pro zImage-dtb, com as somas do kernel/LEIA.txt, de um commit limpo; os argumentos
#     do DT batem com o device (androidboot.hardware com o fstab, a raiz com a linha do /system, o log_buf_len:
#     o buffer padrao girou antes dos 145 s no 17.1 #6). Depois de um build, o out/boot.img tem os enderecos do
#     pack-u1 e exatamente o zImage-dtb e o ramdisk do vendor. E o teste do script que traz o kernel.
pe=""
B=$DEV/BoardConfig.mk
for l in 'BOARD_BUILD_SYSTEM_ROOT_IMAGE := true' 'TARGET_NO_RECOVERY := true' 'BOARD_KERNEL_BASE := 0x10000000' \
         'BOARD_KERNEL_PAGESIZE := 2048'; do
    grep -qx "$l" "$B" || pe="$pe BoardConfig:${l%% *}"
done
mk=$(sed -n '/^BOARD_MKBOOTIMG_ARGS :=/,/[^\\]$/p' "$B" | tr -d '\\\n')
for a in '--kernel_offset 0x00008000' '--ramdisk_offset 0x01000000' '--second_offset 0x00f00000' \
         '--tags_offset 0x00000100' '--ramdisk $(LT02WIFI_RAMDISK_VAZIO)'; do
    echo "$mk" | grep -qF -- "$a" || pe="$pe MKBOOTIMG_ARGS:${a%% *}"
done
grep -q '^TARGET_NO_KERNEL\|^TARGET_KERNEL_SOURCE\|^BOARD_PREBUILT_BOOTIMAGE' "$B" && pe="$pe kernel-de-outro-jeito"
VB=$VENDOR/BoardConfigVendor.mk
grep -qx 'TARGET_PREBUILT_KERNEL := vendor/samsung/lt02wifi/kernel/zImage-dtb' "$VB" || pe="$pe vendor:TARGET_PREBUILT_KERNEL"
grep -qx 'LT02WIFI_RAMDISK_VAZIO := vendor/samsung/lt02wifi/kernel/ramdisk-vazio.cpio.gz' "$VB" || pe="$pe vendor:ramdisk"
L=$VENDOR/kernel/LEIA.txt
if [ -f "$L" ]; then
    for f in zImage-dtb ramdisk-vazio.cpio.gz; do
        [ "$(sha256sum "$VENDOR/kernel/$f" 2>/dev/null | cut -d' ' -f1)" = "$(sed -n "s/^sha256 $f //p" "$L")" ] || pe="$pe $f-com-outra-soma"
    done
    grep -q 'kernel-6.6 [0-9a-f]*-dirty' "$L" && pe="$pe kernel-de-arvore-suja"
    args=$(sed -n 's/^bootargs do DT: //p' "$L")
    hw=$(echo "$args" | tr ' ' '\n' | sed -n 's/^androidboot.hardware=//p')
    raiz=$(echo "$args" | tr ' ' '\n' | sed -n 's/^root=//p')
    [ -f "$DEV/rootdir/fstab.$hw" ] || pe="$pe sem-rootdir/fstab.$hw"
    # o fstab chama o bloco de /dev/block/mmcblk0pN e o kernel, de /dev/mmcblk0pN
    [ "$(awk '$2 == "/system" {print $1}' "$DEV/rootdir/fstab.pxa988" | sed 's|^/dev/block/|/dev/|')" = "$raiz" ] \
        || pe="$pe raiz-$raiz-fora-do-fstab"
    echo "$args" | grep -q 'log_buf_len=[0-9]*[KM]' || pe="$pe sem-log_buf_len"
else
    pe="$pe sem-vendor/kernel/LEIA.txt"
fi
if [ -f "$OUT/boot.img" ] && [ "$OUT/boot.img" -nt "$L" ]; then
    pe="$pe$(python3 -I - "$OUT/boot.img" "$VENDOR/kernel" <<'PY'
import hashlib, struct, sys
img = open(sys.argv[1], 'rb').read()
k = open(sys.argv[2] + '/zImage-dtb', 'rb').read()
r = open(sys.argv[2] + '/ramdisk-vazio.cpio.gz', 'rb').read()
ks, ka, rs, ra, ss, sa, ta, ps = struct.unpack('<8I', img[8:40])
erros = []
if img[:8] != b'ANDROID!': erros.append('sem-ANDROID!')
if (ka, ra, sa, ta, ps) != (0x10008000, 0x11000000, 0x10f00000, 0x10000100, 2048):
    erros.append('enderecos-%x-%x-%x-%x-%d' % (ka, ra, sa, ta, ps))
kofs = ps
rofs = kofs + (ks + ps - 1) // ps * ps
if img[kofs:kofs + ks] != k: erros.append('out/boot.img-com-outro-kernel')
if img[rofs:rofs + rs] != r: erros.append('out/boot.img-com-outro-ramdisk')
print(''.join(' ' + e for e in erros))
PY
)"
fi
bash "$DEV/tools/test-kernel-pro-vendor.sh" > /dev/null 2>&1 || pe="$pe teste-do-kernel-pro-vendor"
[ -z "$pe" ] && ok "kernel 6.6 pronto no vendor ($(sed -n 's/^Fonte: .*commit \([0-9a-f]*\)\./\1/p' "$L"))" || falha "kernel pronto:$pe"

# 6u. Todo ponto de montagem do fstab existe na raiz: a raiz vem do system.img e so tem as pastas do
#     system/core/rootdir/Android.mk mais o BOARD_ROOT_EXTRA_FOLDERS. Sem o /efs o mount_all falhou, o
#     ro.crypto.state ficou vazio e o zygote nunca subiu (17.1 #9). Confere as regras e, se o out/root for
#     mais novo que o BoardConfig, as pastas de fato.
if python3 -I - "$DEV" "$ROOT" "$OUT/root" <<'PY'
import os, re, sys
dev, root, outroot = sys.argv[1:]
board = open(dev + '/BoardConfig.mk').read()
extra = set((re.search(r'^BOARD_ROOT_EXTRA_FOLDERS\s*:?=\s*(.*)$', board, re.M) or [None, ''])[1].split())
mk = open(root + '/system/core/rootdir/Android.mk').read()
padrao = set(re.search(r'mkdir -p \$\(addprefix \$\(TARGET_ROOT_OUT\)/, *\\?\s*([^)]*)\$\(BOARD_ROOT_EXTRA_FOLDERS\)', mk).group(1).replace('\\', ' ').split())
padrao |= {'cache', 'system'}  # o cache vem do BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE; o /system e a propria raiz
erros = []
for l in open(dev + '/rootdir/fstab.pxa988'):
    c = l.split()
    if l.startswith('#') or len(c) < 3 or not c[1].startswith('/') or c[2] in ('emmc', 'swap'):
        continue
    top = c[1].strip('/').split('/')[0]
    if top not in padrao | extra:
        erros.append('%s fora da raiz (falta em BOARD_ROOT_EXTRA_FOLDERS)' % c[1])
    elif os.path.isdir(outroot) and os.path.getmtime(outroot) > os.path.getmtime(dev + '/BoardConfig.mk') \
            and top != 'system' and not os.path.isdir(os.path.join(outroot, top)):
        erros.append('%s ausente em %s' % (top, outroot))
if erros: print('; '.join(erros))
sys.exit(1 if erros else 0)
PY
then
    ok "pontos de montagem do fstab na raiz"
else
    falha "ponto de montagem do fstab fora da raiz (veja a linha acima)"
fi

# 6v. Sem HAL de energia em passthrough (o power@1.0-impl dava delete num modulo estatico e o system_server
#     morria a cada boot, 17.1 #10): o manifest, o device.mk e o out (o build nao apaga dali o que saiu)
pw=""
awk '/<name>android.hardware.power<\/name>/{s=1; next} s && /<transport/{print; exit}' "$DEV/manifest.xml" \
    | grep -q passthrough && pw="$pw manifest:passthrough"
grep -q 'android.hardware.power@1.0-impl' "$DEV/device.mk" && pw="$pw device.mk:power@1.0-impl"
for f in "$OUT"/system/lib/hw/power.*.so "$OUT"/system/vendor/lib/hw/android.hardware.power@1.0-impl.so; do
    [ -e "$f" ] && pw="$pw out:${f#$OUT/}"
done
[ -z "$pw" ] && ok "sem HAL de energia em passthrough" || falha "HAL de energia em passthrough:$pw"

# 6y. Wi-Fi pelo mwifiex sem nada da Marvell: os comandos de driver do supplicant e do hostapd vem da lib do
#     device (wifi/driver_cmd_lt02wifi.c, modulo do wifi/Android.mk); sem a HAL do Wi-Fi (o framework usa o
#     wlan0 pelo wificond) e sem as variaveis do driver da Marvell no BoardConfig.
pe=""
for v in BOARD_WPA_SUPPLICANT_PRIVATE_LIB BOARD_HOSTAPD_PRIVATE_LIB; do
    grep -qx "$v := lib_driver_cmd_lt02wifi" "$DEV/BoardConfig.mk" || pe="$pe BoardConfig:$v"
done
grep -qx 'LOCAL_MODULE := lib_driver_cmd_lt02wifi' "$DEV/wifi/Android.mk" || pe="$pe wifi/Android.mk"
grep -qE '^(BOARD_WLAN_DEVICE|BOARD_HAVE_MARVELL_WIFI|WIFI_DRIVER_)' "$DEV/BoardConfig.mk" && pe="$pe BoardConfig:driver-da-marvell"
grep -q '<name>android.hardware.wifi</name>' "$DEV/manifest.xml" && pe="$pe manifest:IWifi"
grep -q 'os_strncasecmp(cmd, "COUNTRY ", 8)' "$DEV/wifi/driver_cmd_lt02wifi.c" || pe="$pe lib-sem-COUNTRY"
[ -z "$pe" ] && ok "Wi-Fi: lib de comandos do device, sem driver da Marvell" || falha "Wi-Fi:$pe"

# 6z. Supplicant do 10: sobe so com -g/-O e o framework adiciona as interfaces pelo HIDL, que cria a
#     configuracao em /data/vendor/wifi/wpa a partir do modelo do vendor. A linha do 8.1 (-i/-c com
#     /data/misc/wifi) morria com "Failed to open config file" (17.1 #11). Confere o servico, as pastas
#     do post-fs-data, a versao 1.2 no manifest e os overlays no vendor (onde o supplicant procura).
zz=""
svc=$(awk '/^service wpa_supplicant /{s=1} s{print} s && /^$/{exit}' "$RC")
echo "$svc" | grep -qE '(^|[[:space:]\\])-(c|i)[^[:space:]]' && zz="$zz servico:-i/-c"
echo "$svc" | grep -q -- '-O/data/vendor/wifi/wpa/sockets' || zz="$zz servico:sem -O/data/vendor/wifi/wpa/sockets"
grep -qE '^[[:space:]]*mkdir /data/vendor/wifi/wpa/sockets ' "$RC" || zz="$zz sem mkdir /data/vendor/wifi/wpa/sockets"
awk '/<name>android.hardware.wifi.supplicant<\/name>/{s=1; next} s && /<version>/{print; exit}' "$DEV/manifest.xml" | grep -q '1\.2' || zz="$zz manifest:supplicant sem 1.2"
grep -q 'system/etc/wifi/[a-z_]*overlay.conf' "$DEV/device.mk" && zz="$zz device.mk:overlay no system"
[ -z "$zz" ] && ok "supplicant do 10 (HIDL, /data/vendor/wifi)" || falha "supplicant no jeito do 8.1:$zz"

# 6ab. MAC e nome do Wi-Fi: o wifimac.sh passa no teste de host, vai pro system/etc, e o servico wifimac (o
#      script sem argumento, em vigia) sobe no on boot
if bash "$DEV/tools/test-wifimac.sh" > /dev/null 2>&1 \
    && grep -q 'configs/wifimac.sh:system/etc/wifimac.sh' "$DEV/device.mk" \
    && grep -qE '^service wifimac /system/bin/sh /system/etc/wifimac.sh$' "$RC" \
    && bloco boot | grep -qx '    start wifimac'; then
    ok "MAC e nome do Wi-Fi (wifimac no on boot, refaz a cada mlan0 novo)"
else
    falha "wifimac: teste de host, copia no device.mk, servico ou start no on boot"
fi

# 6ac. Todo patch de patches/ esta aplicado na arvore de verdade (o 6 so prova numa copia)
fora=""
for p in "$DEV"/patches/*/*.patch; do
    d=$(dirname "$p")
    if [ -f "$d/projeto" ]; then proj=$(cat "$d/projeto"); else proj=$(basename "$d" | tr _ /); fi
    git -C "$ROOT/$proj" apply --reverse --check "$p" 2>/dev/null || fora="$fora $proj/$(basename "$p")"
done
[ -z "$fora" ] && ok "patches aplicados na arvore ($(ls "$DEV"/patches/*/*.patch | wc -l))" \
    || falha "patches fora da arvore (rode patches/aplicar.sh):$fora"

# 6ad. Tela girada pela propriedade que o SF do 10 le: o painel e 1024x600 deitado e o touch em pe;
#      o ro.sf.hwrotation do stock nao gira mais nada (17.1 #12: imagem deitada, toque em pe). Confere
#      tambem que o valor existe no sysprop do SurfaceFlinger desta arvore.
SFPROP=$ROOT/frameworks/native/services/surfaceflinger/sysprop/SurfaceFlingerProperties.sysprop
if grep -qx 'ro.surface_flinger.primary_display_orientation=ORIENTATION_270' "$SP" \
    && ! grep -q '^ro\.sf\.hwrotation=' "$SP" \
    && grep -q 'prop_name: "ro.surface_flinger.primary_display_orientation"' "$SFPROP" \
    && grep -q 'ORIENTATION_270' "$SFPROP"; then
    ok "tela girada pelo ro.surface_flinger.primary_display_orientation"
else
    falha "rotacao: system.prop sem ORIENTATION_270, com o ro.sf.hwrotation morto, ou o sysprop mudou"
fi

# 6af. CPU sai do performance depois do boot: o 6.6 sobe em performance (CONFIG_CPU_FREQ_DEFAULT_GOV no
#      u1.config) e o init pede o ondemand no boot_completed, com amostragem de pelo menos 2 ticks (HZ=100:
#      20 ms; menos da EINVAL, 22/10)
pe=""
if [ -f "$KERNEL66/lt02/u1.config" ] && ! grep -qx 'CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y' "$KERNEL66/lt02/u1.config"; then
    pe="$pe u1.config-mudou-o-governor"
fi
bc=$(sed -n '/^on property:sys.boot_completed=1$/,/^$/p' "$RC")
echo "$bc" | grep -qx '    write /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor ondemand' || pe="$pe sem-ondemand"
am=$(echo "$bc" | awk '$2 ~ /ondemand\/sampling_rate$/ {print $3}')
[ -n "$am" ] && [ "$am" -ge 20000 ] 2>/dev/null || pe="$pe amostragem-$am"
[ -z "$pe" ] && ok "CPU em ondemand no boot_completed, amostragem $am us" || falha "governor:$pe"

# 6ag. fstab e USB: cada particao pelo numero (o host do eMMC no 6.6 e o no do DT), o /system sem
#      first_stage_mount (ja e a raiz), sem journal_async_commit (o ext4 do 6.6 recusa com data=ordered); o
#      adb pelo configfs no ChipIdea: o ffs.adb antes do mount do functionfs, o ci_hdrc.0 e o configfs ligado.
pe=""
F=$DEV/rootdir/fstab.pxa988
awk '!/^#/ && NF >= 5 && $3 != "swap" && $1 !~ "^/dev/block/mmcblk0p[0-9]+$" {print $1}' "$F" | grep -q . && pe="$pe particao-sem-numero"
awk '!/^#/ && $2 == "/system" {print $5}' "$F" | grep -q first_stage_mount && pe="$pe system-com-first_stage_mount"
grep -v '^#' "$F" | grep -q journal_async_commit && pe="$pe journal_async_commit"
grep -q '^    \$(LOCAL_PATH)/rootdir/fstab.pxa988:root/fstab.pxa988 \\$' "$DEV/device.mk" || pe="$pe device.mk:fstab"
fsb=$(bloco fs)
nf=$(echo "$fsb" | grep -n 'mkdir /config/usb_gadget/g1/functions/ffs.adb' | cut -d: -f1)
nm=$(echo "$fsb" | grep -n 'mount functionfs adb /dev/usb-ffs/adb' | cut -d: -f1)
[ -n "$nf" ] && [ -n "$nm" ] && [ "$nf" -lt "$nm" ] || pe="$pe rc:ffs.adb-antes-do-mount"
echo "$fsb" | grep -qx '    setprop sys.usb.controller ci_hdrc.0' || pe="$pe rc:controller"
bloco boot | grep -qx '    setprop sys.usb.configfs 1' || pe="$pe rc:configfs"
[ -z "$pe" ] && ok "fstab pelo numero da particao, adb pelo configfs" || falha "fstab e USB:$pe"

# 6ah. HAL de energia do device (power/): o nucleo passa no teste de host (que tambem valida o
#      powerboost.conf e o chown system de cada no), o manifest declara a 1.1 em hwbinder e o device.mk
#      leva o servico e a politica.
pe=""
bash "$DEV/tools/test-power-lt02wifi.sh" > /dev/null 2>&1 || pe="$pe teste-de-host"
awk '/<name>android.hardware.power<\/name>/{s=1; next} s && /<transport/{t=$0} s && /<version>/{v=$0; exit} END{exit !(t ~ /hwbinder/ && v ~ /1\.1/)}' \
    "$DEV/manifest.xml" || pe="$pe manifest"
for p in android.hardware.power@1.1-service.lt02wifi powerboost.conf.lt02wifi; do
    grep -q "^[[:space:]]*$p \\\\\$" "$DEV/device.mk" || pe="$pe device.mk:$p"
done
[ -z "$pe" ] && ok "HAL de energia do device (empurrao no toque e na abertura)" \
    || falha "HAL de energia:$pe (rode tools/test-power-lt02wifi.sh)"

# 6ah. Graficos abertos: o Mesa com o etnaviv (BOARD_GPU_DRIVERS), os modulos no device.mk, o allocator e o
#      mapper padrao, o patch do backend etnaviv do minigbm, as props do system.prop e os scripts do card da
#      tela e do fbcon (testes de host) instalados e chamados pelo init.
pe=""
grep -qx 'BOARD_GPU_DRIVERS := etnaviv' "$DEV/BoardConfig.mk" || pe="$pe BoardConfig:BOARD_GPU_DRIVERS"
for m in libGLES_mesa gralloc.minigbm hwcomposer.drm_minigbm android.hardware.graphics.allocator@2.0-impl \
         android.hardware.graphics.mapper@2.0-impl; do
    grep -q "^    $m\( \\\\\)\?$" "$DEV/device.mk" || pe="$pe device.mk:$m"
done
[ -f "$DEV/patches/external_minigbm/0001-backend-etnaviv.patch" ] || pe="$pe patch-minigbm"
for p in ro.hardware.egl=mesa ro.hardware.gralloc=minigbm ro.hardware.hwcomposer=drm_minigbm \
         debug.stagefright.ccodec=0 ro.logd.auditd.dmesg=false; do
    grep -qx "$p" "$SP" || pe="$pe system.prop:$p"
done
bloco early-boot | grep -qx '    exec - root root -- /system/bin/sh /system/etc/hwc-card.sh' || pe="$pe rc:hwc-card"
bloco early-init | grep -qx '    exec - root root -- /system/bin/sh /system/etc/fbcon.sh' || pe="$pe rc:fbcon"
for s in fbcon hwc-card; do
    grep -q "configs/$s.sh:system/etc/$s.sh" "$DEV/device.mk" || pe="$pe device.mk:$s"
    bash "$DEV/tools/test-$s.sh" > /dev/null 2>&1 || pe="$pe teste:$s"
done
[ -z "$pe" ] && ok "graficos abertos: Mesa etnaviv, minigbm e drm_hwcomposer" || falha "graficos:$pe"

# 6ai. Tecla power: o painel apaga sem o fade (a propriedade do system.prop e a mesma que o patch do
#      DisplayPowerController le) e a luz roda em processo proprio (hwbinder no manifest, o -service no
#      device.mk): passthrough, cada setLight abria o modulo de novo; e sem luz dos botoes no overlay
pe=""
PF=$DEV/patches/frameworks_base/0001-display-apagar-sem-fade-por-propriedade.patch
prop=ro.config.display_color_fade_disabled
grep -qF "+                && !SystemProperties.getBoolean(\"$prop\", false);" "$PF" 2>/dev/null || pe="$pe patch:$prop"
grep -qx "$prop=true" "$SP" || pe="$pe system.prop:$prop"
grep -q '^    android.hardware.light@2.0-service \\$' "$DEV/device.mk" || pe="$pe device.mk:light-service"
luz=$(python3 -I - "$DEV/manifest.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
for h in ET.parse(sys.argv[1]).getroot().iter("hal"):
    if h.findtext("name") == "android.hardware.light":
        print(h.findtext("transport"))
PY
)
[ "$luz" = hwbinder ] || pe="$pe manifest:light=$luz"
grep -qx '    <integer name="config_buttonBrightnessSettingDefault">0</integer>' \
    "$DEV/overlay/frameworks/base/core/res/res/values/config.xml" || pe="$pe overlay:luz-dos-botoes"
[ -z "$pe" ] && ok "tecla power: apaga sem fade, luz em processo proprio, botoes sem luz" || falha "tecla power:$pe"

# 6aj. Bluetooth ausente (DraVee, 22/10): sem HAL pro SD8787 a pilha abortava no hci_initialize em laco. Sem
#      as flags de Bluetooth no BoardConfig, sem o android.hardware.bluetooth.xml, e com o arquivo que tira as
#      duas features que o tablet_core_hardware.xml do AOSP declara.
SB=$DEV/configs/permissions/lt02wifi-sem-bluetooth.xml
be=""
grep -q 'android.hardware.bluetooth.xml:' "$DEV/device.mk" && be="$be copia-o-bluetooth.xml"
grep -q '^BOARD_HAVE_BLUETOOTH' "$DEV/BoardConfig.mk" && be="$be flags-no-BoardConfig"
grep -q 'configs/permissions/lt02wifi-sem-bluetooth.xml:system/etc/permissions/lt02wifi-sem-bluetooth.xml' "$DEV/device.mk" || be="$be sem-copia-do-arquivo"
for f in android.hardware.bluetooth android.hardware.bluetooth_le; do
    grep -q "<unavailable-feature name=\"$f\" />" "$SB" 2>/dev/null || be="$be falta:$f"
done
[ -z "$be" ] && ok "Bluetooth declarado ausente" || falha "Bluetooth ausente:$be"

# 6ak. Wakelock enquanto a animacao de boot roda (23/10): sem ele o tablet suspendia no meio de uma
#      reinicializacao do system_server. O rc pega o wakelock com teto em service.bootanim.exit=0, solta em
#      =1, e o device.mk o copia.
BW=$DEV/configs/bootanim-wakelock.rc
bw=""
grep -q 'configs/bootanim-wakelock.rc:system/etc/init/bootanim-wakelock.rc' "$DEV/device.mk" || bw="$bw sem-copia"
grep -A1 -x 'on property:service.bootanim.exit=0' "$BW" 2>/dev/null | grep -qx '    write /sys/power/wake_lock "bootanim [0-9]*"' || bw="$bw sem-lock-com-teto"
grep -A1 -x 'on property:service.bootanim.exit=1' "$BW" 2>/dev/null | grep -qx '    write /sys/power/wake_unlock bootanim' || bw="$bw sem-unlock"
[ -z "$bw" ] && ok "wakelock durante a animacao de boot" || falha "wakelock da animacao de boot:$bw"

# 6al. Memoria (23/10): o lmkd com as props do perfil Go (o 6.6 nao tem o lowmemorykiller do kernel e o PSI do
#      lmkd do 10 matava ate o app em primeiro plano) e a VM do Go pra zram no on boot.
me=""
for v in critical_upgrade=true upgrade_pressure=40 downgrade_pressure=60 kill_heaviest_task=false medium=700; do
    grep -qx "ro.lmk.$v" "$SP" || me="$me lmk:${v%%=*}"
done
grep -q 'use_minfree_levels' "$SP" && me="$me minfree-ligado"
for v in 'swappiness 100' 'page-cluster 0' 'watermark_boost_factor 0'; do
    bloco boot | grep -qx "    write /proc/sys/vm/$v" || me="$me vm:${v%% *}"
done
[ -z "$me" ] && ok "memoria: lmkd e VM do perfil Go" || falha "memoria:$me"

# 6am. Perfil de pouca memoria (23/10, DraVee: "Pode ligar, ue e um dispositivo fraco"): ro.config.low_ram,
#      nada desligando o memcg por app que vem com ele, e o logd com o tamanho e o log do kernel de antes.
me=""
grep -qx 'ro.config.low_ram=true' "$SP" || me="$me sem-low_ram"
grep -rq 'per_app_memcg=false\|per_app_memcg false' "$SP" "$DEV/configs" && me="$me memcg-por-app-desligado"
grep -qx 'ro.logd.size=256K' "$SP" || me="$me logd-64K"
grep -qx 'ro.logd.kernel=true' "$SP" || me="$me logd-sem-kernel"
[ -z "$me" ] && ok "low_ram ligado, logd como antes" || falha "low_ram:$me"

# 6ao. Overlays do supplicant (23/10): o do wlan0 desliga o P2P (o mwifiex anuncia P2P no wlan0 e o supplicant o
#      registrava como interface P2P, sem a STA pro framework); o do p2p0 nao.
me=""
grep -qx 'p2p_disabled=1' "$DEV/configs/wpa_supplicant_overlay.conf" || me="$me sta-com-p2p"
grep -q 'p2p_disabled' "$DEV/configs/p2p_supplicant_overlay.conf" && me="$me p2p0-sem-p2p"
grep -q 'configs/p2p_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/p2p_supplicant_overlay.conf' "$DEV/device.mk" || me="$me device.mk:p2p-com-o-overlay-da-sta"
[ -z "$me" ] && ok "overlays do supplicant: P2P so no p2p0" || falha "overlays do supplicant:$me"

# 6ap. Pais do Wi-Fi (23/10, DraVee: "BR, pode colocar"): o padrao do WifiCountryCode, sem o qual o radio fica no
#      dominio mundial num tablet sem chip.
grep -qx 'ro.boot.wificountrycode=BR' "$SP" && ok "pais do Wi-Fi: BR" || falha "pais do Wi-Fi: ro.boot.wificountrycode=BR fora do system.prop"

# 6aq. SurfaceFlinger (23/10): latch_unsignaled no system.prop, lido quando o SF inicia
grep -qx 'debug.sf.latch_unsignaled=1' "$SP" && ok "SF com latch_unsignaled" || falha "SF: debug.sf.latch_unsignaled=1 fora do system.prop"

# 6ar. debugfs montado no early-init, pro KernelWakelockReader achar o /d/wakeup_sources
bloco early-init | grep -qx '    mount debugfs debugfs /sys/kernel/debug mode=0755' \
    && ok "debugfs montado no early-init" || falha "debugfs fora do early-init do init.pxa988.rc"

# 6as. PNO pelo wificond (varredura agendada do nl80211, que o mwifiex tem): sem o
#      config_wifi_background_scan_support o framework recusa o PNO e nao reconecta com a tela apagada.
grep -q '^    <bool name="config_wifi_background_scan_support">true</bool>$' \
    "$DEV/overlay/frameworks/base/core/res/res/values/config.xml" \
    && ok "PNO do Wi-Fi pelo wificond no overlay" || falha "overlay sem config_wifi_background_scan_support true"

# 6at. Todo dono e grupo do ueventd.pxa988.rc existe no Android (AID_* do android_filesystem_config.h):
#      um nome que nao existe derruba a linha inteira e o no fica root 0600 ("invalid gid 'video'" do
#      /dev/ire, herdado do stock, ate 24/10).
AIDS="$ROOT/system/core/libcutils/include/private/android_filesystem_config.h"
nomes=$(awk '/^\/dev\// && NF == 4 {print $3; print $4} /^\/sys\// && NF == 5 {print $4; print $5}' "$DEV/rootdir/ueventd.pxa988.rc" | sort -u)
ruins=""
for n in $nomes; do
    grep -q "^#define AID_$(echo "$n" | tr a-z A-Z) " "$AIDS" || ruins="$ruins $n"
done
[ -n "$nomes" ] && [ -z "$ruins" ] && ok "ueventd: donos e grupos existem ($(echo $nomes | wc -w))" \
    || falha "ueventd: nomes que o Android nao conhece:${ruins:- nenhum nome lido}"

# 6au. Nada do kernel 3.4 nem dos blobs do stock sobrou (DraVee, 25/10: "So o 6.6", "o mais slim possivel"):
#      sem acao do init presa ao kernel, sem os nos e daemons do 3.4, sem blob no vendor e sem os patches
#      que so serviam aos blobs.
me=""
for f in "$RC" "$DEV"/configs/*.rc "$DEV"/rootdir/ueventd.pxa988.rc "$SP" "$DEV/device.mk" "$DEV/BoardConfig.mk"; do
    grep -v '^[[:space:]]*#' "$f" | grep -qE 'lt02_kernel|galcore|android_usb|rfkill|MRVL|\.mrvl|MarvellWireless|sensord|macloader|sensors\.' \
        && me="$me $(basename "$f")"
done
[ -e "$VENDOR/proprietary" ] && me="$me vendor/proprietary"
for p in frameworks_native hardware_marvell_wlan system_extras; do [ -d "$DEV/patches/$p" ] && me="$me patches/$p"; done
[ -z "$me" ] && ok "nada do 3.4 nem dos blobs do stock" || falha "sobras do 3.4 ou dos blobs:$me"

# 6av. Luzes pelo modulo aberto (lights/): o teste de host passa, o device.mk o leva e o init da o brilho ao
#      system (o light@2.0-service roda como system)
pe=""
bash "$DEV/tools/test-lights.sh" > /dev/null 2>&1 || pe="$pe teste-de-host"
grep -q '^    lights.pxa988 \\$' "$DEV/device.mk" || pe="$pe device.mk"
bloco init | grep -qx '    chown system system /sys/class/backlight/panel/brightness' || pe="$pe rc:chown"
[ -z "$pe" ] && ok "luzes: lights.pxa988 no backlight" || falha "luzes:$pe (rode tools/test-lights.sh)"

# 6ax. O zip de instalacao (tools/zip-de-entrega.sh): o system.img com a raiz e o boot.img nas particoes do
#      fstab, sem recovery (o pacote OTA do 10 so sai com recovery.img, que tomaria o lugar do TWRP)
roda "zip de instalacao pelo TWRP" test-zip-de-entrega.sh

# 6aw. O resumo das medidas de desempenho (tools/medir_quadros.py) passa no teste de host
roda "medir_quadros.py" test-medir-quadros.sh

# 7. media_codecs.xml passa nas regras do MediaCodecList (um erro derruba a lista inteira)
if python3 -I "$DEV/tools/check-media-codecs.py" "$DEV/configs/media_codecs.xml" \
       "$ROOT/frameworks/av/media/libstagefright/data" >/dev/null; then
    ok "media_codecs.xml valido"
else
    falha "media_codecs.xml (rode tools/check-media-codecs.py)"
fi

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
