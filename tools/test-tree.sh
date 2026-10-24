#!/bin/bash
# Testes da árvore lt02wifi. Roda no host, a partir de qualquer diretório.
# uso: tools/test-tree.sh [dump do stock, com system/]
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
DUMP=${1:-$HOME/Arquivo/Android/lt02wifi/stock/T210XXBNI1}
VENDOR=$ROOT/vendor/samsung/lt02wifi
OUT=$ROOT/out/target/product/lt02wifi
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }

# 1. O proprietary-files.txt é o que o gerador produz a partir do dump
if [ -d "$DUMP/system" ]; then
    if diff -q <(python3 -I "$DEV/tools/gen-proprietary-files.py" "$DUMP/system" "$ROOT" 2>/dev/null) \
               "$DEV/proprietary-files.txt" >/dev/null; then
        ok "proprietary-files.txt bate com o gerador"
    else
        falha "proprietary-files.txt difere do gerador (rode tools/gen-proprietary-files.py)"
    fi
else
    echo "pula  gerador: dump não encontrado em $DUMP"
fi

# 2. Todo blob da lista está no vendor, com o mesmo conteúdo do dump
faltam=0; difere=0
while read -r f; do
    [ -f "$VENDOR/proprietary/$f" ] || { faltam=$((faltam+1)); echo "      sem $f"; continue; }
    [ -d "$DUMP/system" ] && ! cmp -s "$VENDOR/proprietary/$f" "$DUMP/system/$f" && difere=$((difere+1))
done < <(grep -v '^\s*\(#\|$\)' "$DEV/proprietary-files.txt" | sed 's/^-//; s/|.*//; s/:.*//')
[ $faltam -eq 0 ] && ok "todos os blobs estão no vendor" || falha "$faltam blobs faltando no vendor"
[ $difere -eq 0 ] && ok "blobs do vendor iguais ao dump" || falha "$difere blobs diferentes do dump"

# 3. Todo recurso do overlay existe no framework ou no lineage-sdk (o aapt recusa nome desconhecido)
desconhecidos=""
for par in "frameworks/base/core/res/res/values:$ROOT/frameworks/base/core/res/res/values" \
           "lineage-sdk/lineage/res/res/values:$ROOT/lineage-sdk/lineage/res/res/values"; do
    ov=$DEV/overlay/${par%%:*}; base=${par#*:}
    ls "$ov"/*.xml >/dev/null 2>&1 || continue
    desconhecidos+=$(grep -ho 'name="[^"]*"' "$ov"/*.xml | sort -u |
        while read -r n; do grep -rqF "$n" "$base" || echo "$n"; done)
done
[ -z "$desconhecidos" ] && ok "overlay só usa recursos existentes" || falha "overlay com recursos desconhecidos: $desconhecidos"

# 4. Depois de um build: nenhum blob importa símbolo sem dono
if [ -d "$OUT/system/lib" ]; then
    rel=$(python3 -I "$DEV/tools/check-blob-symbols.py" "$OUT/system" 2>&1 >/dev/null)
    case "$rel" in
        "0 símbolos sem dono") ok "nenhum símbolo sem dono nos blobs" ;;
        *) falha "$rel (rode tools/check-blob-symbols.py $OUT/system)" ;;
    esac
else
    echo "pula  símbolos: sem build em $OUT"
fi

# 5. clear_recovery_mode com PARAM e RTC falsos
if "$DEV/tools/test-clear-recovery-mode.sh" >/dev/null 2>&1; then
    ok "clear_recovery_mode"
else
    falha "clear_recovery_mode (rode tools/test-clear-recovery-mode.sh)"
fi

# 6. patches/aplicar.sh aplica, e idempotente e para em patch que nao entra
if "$DEV/tools/test-patches.sh" >/dev/null 2>&1; then
    ok "patches/aplicar.sh"
else
    falha "patches/aplicar.sh (rode tools/test-patches.sh)"
fi

# 6b. bootwatch.sh: sai se o boot fecha, vai pro recovery em loop ou no teto
if "$DEV/tools/test-bootwatch.sh" >/dev/null 2>&1; then
    ok "bootwatch.sh"
else
    falha "bootwatch.sh (rode tools/test-bootwatch.sh)"
fi

# 6c. FunctionFS do kernel: as strings do adbd sem use-after-free (o panic do build #9) e os
#     hooks enable/disable no enable_store do android.c (o panic do build #15)
if "$DEV/tools/test-ffs-strings.sh" >/dev/null 2>&1; then
    ok "FunctionFS do kernel (strings do adbd, hooks do enable_store)"
else
    falha "FunctionFS do kernel (rode tools/test-ffs-strings.sh)"
fi

# 6d. GPU: a classe que o galcore registra no kernel tem o subsystem no ueventd.pxa988.rc que
#     poe o no em /dev/graphics, onde vale a permissao (o #10 abortava o SurfaceFlinger)
GC="$ROOT/kernel/samsung/lt02/drivers/marvell/graphics/galcore_4x/hal/os/linux/kernel/gc_hal_kernel_driver.c"
classe=$(sed -n 's/.*class_create(THIS_MODULE, "\([^"]*\)").*/\1/p' "$GC" | head -1)
UEV="$DEV/rootdir/ueventd.pxa988.rc"
if [ -n "$classe" ] && awk -v c="subsystem $classe" '$0==c{s=1; next} /^[^ ]/{s=0} s' "$UEV" | grep -qx '    dirname /dev/graphics' \
   && grep -q '^/dev/graphics/galcore 0666 ' "$UEV"; then
    ok "galcore em /dev/graphics (subsystem $classe)"
else
    falha "galcore: sem subsystem '${classe:-?}' com dirname /dev/graphics, ou sem a permissao, em $UEV"
fi

# 6e. Allocator passthrough: no gralloc.mrvl (blob do 4.4) quem segura o buffer e o handle
#     original no processo que alocou (node da GPU), nao os fds. Com o allocator@2.0-service
#     o original morre noutro processo e o clone do SurfaceFlinger fica com o node morto.
if awk '/<name>android.hardware.graphics.allocator<\/name>/{s=1; next} s && /<transport/{print; exit}' "$DEV/manifest.xml" \
       | grep -q '>passthrough<' && ! grep -q 'graphics.allocator@2.0-service' "$DEV/device.mk"; then
    ok "allocator passthrough (o original vive no processo que aloca)"
else
    falha "allocator: manifest sem passthrough ou device.mk com o allocator@2.0-service"
fi

# 6f. allocator e mapper do device (graphics/, Gralloc0Keeper): o teste no host passa, o
#     device.mk usa os -impl-lt02wifi e nenhum -impl padrao fica no out/ (o passthrough abre
#     todo .so com o prefixo android.hardware.graphics.<x>@2.0-impl)
if "$DEV/tools/test-gralloc0-keeper.sh" >/dev/null 2>&1; then
    ok "Gralloc0Keeper contra o gralloc0 falso (ASan, TSan)"
else
    falha "Gralloc0Keeper (rode tools/test-gralloc0-keeper.sh)"
fi
padrao=$(grep -oE 'android\.hardware\.graphics\.(allocator|mapper)@2\.0-impl( |$)' "$DEV/device.mk")
nossos=$(grep -cE 'android\.hardware\.graphics\.(allocator|mapper)@2\.0-impl-lt02wifi' "$DEV/device.mk")
velhos=$(ls "$OUT"/system/vendor/lib/hw/android.hardware.graphics.allocator@2.0-impl.so \
            "$OUT"/system/vendor/lib/hw/android.hardware.graphics.mapper@2.0-impl.so 2>/dev/null)
if [ -z "$padrao" ] && [ "$nossos" = 2 ] && [ -z "$velhos" ]; then
    ok "graphics -impl-lt02wifi no device.mk, sem -impl padrao no out/"
else
    falha "graphics: device.mk com -impl padrao ('$padrao'), $nossos -impl-lt02wifi, velhos no out/: ${velhos:-nenhum}"
fi

# 6g. Todo Android.bp do device esta na lista subdirs do Android.bp da raiz do device: o soong
#     do 8.1 nao desce sozinho, e o PRODUCT_PACKAGES nao reclama de modulo que nao existe
#     (o build #13 saiu sem allocator e sem mapper). Depois de um build mais novo que o
#     graphics/Android.bp, os modulos do HAL tem que estar no out/.
listados=$(sed -n '/^subdirs/,/]/p' "$DEV/Android.bp" 2>/dev/null | grep -o '"[^"]*"' | tr -d '"' | sort)
achados=$(cd "$DEV" && find . -mindepth 2 -name Android.bp -printf '%h\n' | sed 's|^\./||' | sort)
if [ -n "$achados" ] && [ "$listados" = "$achados" ]; then
    ok "Android.bp alcancaveis pelo soong: $(echo $achados)"
else
    falha "Android.bp: subdirs lista '$(echo $listados)', existem '$(echo $achados)'"
fi
if [ "$OUT/system/build.prop" -nt "$DEV/graphics/Android.bp" ]; then
    faltam_hal=""
    for f in vendor/lib/hw/android.hardware.graphics.allocator@2.0-impl-lt02wifi.so \
             vendor/lib/hw/android.hardware.graphics.mapper@2.0-impl-lt02wifi.so \
             vendor/lib/libgralloc0keeper.so vendor/lib/hw/sensors.lt02wifi.so; do
        [ -f "$OUT/system/$f" ] || faltam_hal="$faltam_hal $f"
    done
    [ -z "$faltam_hal" ] && ok "HALs do device (gralloc0, sensores) no out/ do ultimo build" \
        || falha "HALs do device fora do out/ do ultimo build:$faltam_hal"
else
    echo "pula  HALs do device no out/: nenhum build depois do graphics/Android.bp"
fi

# 6h. Sensores: o wrapper 0.1 -> 1.3 passa no teste contra o blob falso, entra no device.mk e e
#     o escolhido pelo ro.hardware.sensors (sem ele o hw_get_module acha o sensors.mrvl cru)
if "$DEV/tools/test-sensors-lt02wifi.sh" >/dev/null 2>&1 && grep -q '^ *sensors\.lt02wifi \\' "$DEV/device.mk" \
       && grep -qx 'ro.hardware.sensors=lt02wifi' "$DEV/system.prop"; then
    ok "sensors.lt02wifi (teste, device.mk, ro.hardware.sensors)"
else
    falha "sensors.lt02wifi: rode tools/test-sensors-lt02wifi.sh e confira device.mk e system.prop"
fi

# 6i. sdcardfs: se o do kernel nao conhece a opcao multiuser que o sdcard passa, o
#     armazenamento tem que ir pelo FUSE (ro.sys.sdcardfs=false), senao o daemon aborta no mount;
#     no 10 o FUSE so existe com o patch do system/core (o sdcard do AOSP 10 so monta sdcardfs)
SDFS=$ROOT/kernel/samsung/lt02/fs/sdcardfs/main.c
if [ -f "$SDFS" ] && ! grep -q '"multiuser"' "$SDFS"; then
    grep -qx 'ro.sys.sdcardfs=false' "$DEV/system.prop" \
        && grep -q 'run_fuse' "$DEV/patches/system_core/0001-sdcard-fuse-quando-nao-ha-sdcardfs.patch" \
        && ok "sdcardfs do kernel sem multiuser: armazenamento pelo FUSE (prop e patch)" \
        || falha "sdcardfs do kernel sem multiuser: falta ro.sys.sdcardfs=false ou o patch do FUSE"
else
    echo "pula  sdcardfs: o do kernel conhece multiuser (ou nao existe)"
fi

# 6j. Composer: o handle de framebuffer do gralloc.mrvl tem fd -1 no data[0] e nao atravessa
#     binder, entao o composer@2.1 (HWC2OnFbAdapter sobre o fb0 do gralloc, 6s) roda passthrough
#     no SurfaceFlinger
if awk '/<name>android.hardware.graphics.composer<\/name>/{s=1; next} s && /<transport/{print; exit}' "$DEV/manifest.xml" \
       | grep -q '>passthrough<' && grep -q 'android.hardware.graphics.composer@2.1-impl' "$DEV/device.mk" \
       && ! grep -q 'graphics.composer@2.1-service' "$DEV/device.mk"; then
    ok "composer@2.1 passthrough no SurfaceFlinger"
else
    falha "composer: manifest sem passthrough, sem o composer@2.1-impl ou com o composer@2.1-service"
fi

# 6k. Kernel: o kernel.mk da Lineage 17.1 roda o modules_install se o .config tiver "=m" e copia
#     os .ko; =m sem nenhum .ko quebra o build ("cp: Need 2 arguments"; o CONFIG_SCSI_WAIT_SCAN
#     invisivel fazia isso, kernel fbe3cef1). Confere no .config do ultimo build.
KC=$OUT/obj/KERNEL_OBJ/.config
if [ -f "$KC" ]; then
    m=$(grep -c '=m$' "$KC"); ko=$(find "$OUT/obj/KERNEL_OBJ" -name '*.ko' | wc -l)
    [ "$m" = 0 ] || [ "$ko" -gt 0 ] && ok "kernel: $m simbolo(s) =m, $ko .ko" \
        || falha "kernel: $m simbolo(s) =m no .config e nenhum .ko ($(grep '=m$' "$KC" | head -3 | tr '\n' ' '))"
else
    echo "pula  kernel =m: sem .config em $KC"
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
print('; '.join(erros)); sys.exit(1 if erros else 0)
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
    for rc in "$DEV"/rootdir/*.rc "$DEV"/configs/debug/*.rc; do
        case $(basename "$rc") in ueventd*) continue ;; esac  # sintaxe do ueventd, nao do init
        "$HIV" "$rc" "$PW" > /dev/null 2>&1 || ruins="$ruins $(basename "$rc")"
    done
    [ -z "$ruins" ] && ok "scripts do init passam no host_init_verifier" \
        || falha "host_init_verifier recusa:$ruins (rode $HIV <rc> $PW)"
else
    echo "pula  host_init_verifier: sem $HIV ou $PW"
fi

# 6n. Primeiro estagio do 10: o init da ramdisk so monta o /system (e faz pivot) se achar o
#     fstab.<androidboot.hardware> na ramdisk com first_stage_mount na entrada do /system; sem isso
#     ele executa um /system/bin/init que nao existe e o boot morre antes do USB (17.1 #5, 19/10).
#     Confere device.mk, fstab, cmdline (boot_devices) e, se o boot.img for mais novo que o fstab,
#     a ramdisk que vai de fato pro aparelho.
if python3 -I - "$DEV" "$OUT/boot.img" <<'PY'
import gzip, io, os, re, struct, sys
dev, boot = sys.argv[1], sys.argv[2]
mk = open(dev + '/device.mk').read().replace('\\\n', ' ')
board = open(dev + '/BoardConfig.mk').read()
erros = []
cmd = re.search(r'^BOARD_KERNEL_CMDLINE := (.*)$', board, re.M).group(1)
hw = re.search(r'androidboot\.hardware=(\S+)', cmd).group(1)
fstab = dev + '/rootdir/fstab.' + hw
if not re.search(r'rootdir/fstab\.%s:\$\(TARGET_COPY_OUT_RAMDISK\)/fstab\.%s' % (hw, hw), mk):
    erros.append('device.mk nao copia o fstab.%s pra ramdisk' % hw)
sysent = [l.split() for l in open(fstab) if not l.startswith('#') and len(l.split()) >= 5 and l.split()[1] == '/system']
if not sysent or 'first_stage_mount' not in sysent[0][4].split(','):
    erros.append('entrada do /system sem first_stage_mount')
else:
    m = re.match(r'/dev/block/platform/([^/]+)/by-name/', sysent[0][0])
    bd = re.search(r'androidboot\.boot_devices=(\S+)', cmd)
    if m and (not bd or m.group(1) not in bd.group(1).split(',')):
        erros.append('cmdline sem androidboot.boot_devices=%s' % m.group(1))
if os.path.exists(boot) and os.path.getmtime(boot) > os.path.getmtime(fstab):
    img = open(boot, 'rb').read()
    ks, ka, rs, ra, ss, sa, tags, ps = struct.unpack('<8I', img[8:40])
    off = ps + (ks + ps - 1) // ps * ps
    cpio = gzip.decompress(img[off:off + rs])
    nomes, i = {}, 0
    while i < len(cpio):
        h = cpio[i:i + 110]
        tam, nl = int(h[54:62], 16), int(h[94:102], 16)
        nome = cpio[i + 110:i + 110 + nl - 1].decode()
        d = (i + 110 + nl + 3) & ~3
        nomes[nome] = cpio[d:d + tam]
        i = (d + tam + 3) & ~3
        if nome == 'TRAILER!!!': break
    dado = nomes.get('fstab.' + hw)
    if dado is None: erros.append('ramdisk do boot.img sem fstab.' + hw)
    elif b'first_stage_mount' not in dado: erros.append('fstab da ramdisk sem first_stage_mount')
    if 'init' not in nomes: erros.append('ramdisk do boot.img sem init')
else:
    print('(boot.img ausente ou mais velho que o fstab: so as regras)', end=' ')
print('; '.join(erros)); sys.exit(1 if erros else 0)
PY
then
    ok "primeiro estagio: fstab com first_stage_mount na ramdisk"
else
    falha "primeiro estagio do 10 (veja a linha acima)"
fi

# 6o. adbd do 10: usa AIO no FunctionFS por padrao (ro.adb.nonblocking_ffs, system/core/adb/daemon/
#     usb.cpp), e o caminho legado tambem, a nao ser com sys.usb.ffs.aio_compat=1 (usb_legacy.cpp).
#     Se os endpoints do f_fs do kernel nao tem aio_read/read_iter, o system.prop tem que pedir as
#     duas coisas, e o build.prop (se for mais novo) tem que ter as duas props.
FFSC=$ROOT/kernel/samsung/lt02/drivers/usb/gadget/f_fs.c
if [ -f "$FFSC" ] && ! sed -n '/ffs_epfile_operations = {/,/^};/p' "$FFSC" | grep -qE 'aio_read|read_iter'; then
    bp=$OUT/system/build.prop
    faltam=""
    for p in ro.adb.nonblocking_ffs=0 sys.usb.ffs.aio_compat=1; do
        if ! grep -qx "$p" "$DEV/system.prop"; then faltam="$faltam $p (system.prop)"
        elif [ -f "$bp" ] && [ "$bp" -nt "$DEV/system.prop" ] && ! grep -qx "$p" "$bp"; then faltam="$faltam $p (build.prop)"
        fi
    done
    [ -z "$faltam" ] && ok "f_fs sem AIO: adbd sem AIO (nonblocking_ffs=0, aio_compat=1)" \
        || falha "f_fs sem AIO e faltam:$faltam"
else
    echo "pula  adbd: o f_fs do kernel tem AIO (ou nao existe)"
fi

# 6p. Ambient capabilities: se algum .rc do build pede "capabilities", o init do 10 so as da com
#     PR_CAP_AMBIENT no kernel; sem isso ele avisa "kernel does not support ambient capabilities"
#     e o servico sobe sem elas (o logd sai com status 1 e nao ha logcat: 17.1 #6, 20/10).
PRCTL=$ROOT/kernel/samsung/lt02/include/linux/prctl.h
CCAP=$ROOT/kernel/samsung/lt02/security/commoncap.c
if grep -rqsE '^[[:space:]]*capabilities[[:space:]]' "$ROOT/system/core/logd/logd.rc" "$DEV/rootdir" "$DEV/configs"; then
    grep -qE '^#define PR_CAP_AMBIENT[[:space:]]+47' "$PRCTL" && grep -q 'PR_CAP_AMBIENT' "$CCAP" \
        && grep -q 'cap_ambient' "$CCAP" \
        && ok "kernel com ambient capabilities (PR_CAP_AMBIENT no prctl.h e no commoncap.c)" \
        || falha "servicos pedem capabilities e o kernel nao tem ambient capabilities"
else
    echo "pula  ambient capabilities: nenhum .rc pede capabilities"
fi

# 6q. log_buf_len no cmdline (o buffer de 256 KB girou antes dos 145 s no 17.1 #6) e, se o boot.img
#     for mais novo que o BoardConfig, no cabecalho dele (cmdline em 64..576).
if grep -qE '^BOARD_KERNEL_CMDLINE :=.* log_buf_len=[0-9]+[KM]' "$DEV/BoardConfig.mk"; then
    if [ -f "$OUT/boot.img" ] && [ "$OUT/boot.img" -nt "$DEV/BoardConfig.mk" ] \
        && ! dd if="$OUT/boot.img" bs=1 skip=64 count=512 2>/dev/null | tr -d '\0' | grep -q 'log_buf_len='; then
        falha "log_buf_len no BoardConfig mas nao no cmdline do boot.img"
    else
        ok "log_buf_len no cmdline"
    fi
else
    falha "BOARD_KERNEL_CMDLINE sem log_buf_len"
fi

# 6s. Sem modulo hwcomposer: o HWC da Vivante (hwcomposer.mrvl + libHWComposerGC) passa o dpy/sur
#     da lista ao eglGetRenderBufferANDROID e o SurfaceFlinger do 10 nao tem superficie EGL de
#     janela pra tela (17.1 #8: SIGSEGV em veglGetDisplayBackBuffer). Sem hwcomposer.* no build, o
#     HwcLoader cai no HWC2OnFbAdapter sobre o fb0 do gralloc.mrvl. Confere o proprietary-files.txt,
#     o makefile do vendor e o out: o build nao apaga do out/system o que saiu do makefile, e o que
#     estiver la entra no system.img.
hwc=$(grep -nE '(^|/)(hwcomposer\.[^/]*\.so|libHWComposerGC\.so)' "$DEV/proprietary-files.txt" \
        "$ROOT/vendor/samsung/lt02wifi/lt02wifi-vendor.mk" 2>/dev/null)
hwcout=$(ls "$OUT"/system/lib/hw/hwcomposer.*.so "$OUT"/vendor/lib/hw/hwcomposer.*.so 2>/dev/null)
if [ -n "$hwc" ]; then
    falha "HWC da Vivante ainda no build: $hwc"
elif [ -n "$hwcout" ]; then
    falha "modulo hwcomposer no out (entra no system.img; apague antes do build): $hwcout"
elif ! grep -q '^lib/hw/gralloc.mrvl.so$' "$DEV/proprietary-files.txt"; then
    falha "sem o gralloc.mrvl, que da o fb0 ao HWC2OnFbAdapter"
else
    ok "sem modulo hwcomposer: composer pelo HWC2OnFbAdapter sobre o fb0"
fi

# 6t. Nenhuma acao do init no sys.usb.ffs.ready mexe no enable do android_usb: o init do 10 dispara a
#     acao a cada setprop, o adbd marca ffs.ready=1 toda vez que reabre o FunctionFS, e religar o
#     gadget ali derruba a leitura dele (EINVAL), que reabre de novo: 182 vezes em 4 min no 17.1 #8.
#     O kernel ja segura o gadget ate o adbd abrir e o liga sozinho (functionfs_ready_callback).
if python3 -I - "$DEV/rootdir" <<'PY'
import glob, sys
ruins = []
for rc in sorted(glob.glob(sys.argv[1] + '/*.rc')):
    bloco = None
    for n, linha in enumerate(open(rc), 1):
        s = linha.strip()
        if s.startswith(('on ', 'service ', 'import ')):
            bloco = (n, s) if s.startswith('on ') and 'sys.usb.ffs.ready' in s else None
        elif bloco and 'android_usb/android0/enable' in s:
            ruins.append('%s:%d (%s)' % (rc.rsplit('/', 1)[1], bloco[0], bloco[1]))
            bloco = None
print('; '.join(ruins)); sys.exit(1 if ruins else 0)
PY
then
    ok "nenhuma acao do sys.usb.ffs.ready religa o android_usb"
else
    falha "acao do sys.usb.ffs.ready religa o android_usb (veja a linha acima)"
fi

# 6u. Todo ponto de montagem do fstab existe na raiz: no 10 a raiz vem do system.img e so tem as
#     pastas do system/core/rootdir/Android.mk mais o BOARD_ROOT_EXTRA_FOLDERS. Sem o /efs o
#     mount_all falhou, o ro.crypto.state ficou vazio e o zygote nunca subiu (17.1 #9). Confere as
#     regras e, se o out/root for mais novo que o BoardConfig, as pastas de fato.
if python3 -I - "$DEV" "$ROOT" "$OUT/root" <<'PY'
import os, re, sys
dev, root, outroot = sys.argv[1:]
board = open(dev + '/BoardConfig.mk').read()
hw = re.search(r'androidboot\.hardware=(\S+)', board).group(1)
extra = set((re.search(r'^BOARD_ROOT_EXTRA_FOLDERS\s*:?=\s*(.*)$', board, re.M) or [None, ''])[1].split())
mk = open(root + '/system/core/rootdir/Android.mk').read()
padrao = set(re.search(r'mkdir -p \$\(addprefix \$\(TARGET_ROOT_OUT\)/, *\\?\s*([^)]*)\$\(BOARD_ROOT_EXTRA_FOLDERS\)', mk).group(1).replace('\\', ' ').split())
padrao |= {'cache'}  # BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE, criado mais abaixo no mesmo Android.mk
erros = []
for l in open(dev + '/rootdir/fstab.' + hw):
    c = l.split()
    if l.startswith('#') or len(c) < 3 or not c[1].startswith('/') or c[2] in ('emmc', 'swap'):
        continue
    top = c[1].strip('/').split('/')[0]
    if top not in padrao | extra:
        erros.append('%s fora da raiz (falta em BOARD_ROOT_EXTRA_FOLDERS)' % c[1])
    elif os.path.isdir(outroot) and os.path.getmtime(outroot) > os.path.getmtime(dev + '/BoardConfig.mk') \
            and not os.path.isdir(os.path.join(outroot, top)):
        erros.append('%s ausente em %s' % (top, outroot))
print('; '.join(erros)); sys.exit(1 if erros else 0)
PY
then
    ok "pontos de montagem do fstab na raiz"
else
    falha "ponto de montagem do fstab fora da raiz (veja a linha acima)"
fi

# 6v. Sem HAL de energia em passthrough: o Power::~Power() do power@1.0-impl da delete no
#     power_module_t, que e estatico no blob, e no 10 o system_server solta o IPower no
#     BatteryStatsService (fillRailDataStats): SIGSEGV em je_free a cada boot (17.1 #10). Confere o
#     manifest, o device.mk, o proprietary-files.txt e o out (o build nao apaga dali o que saiu).
pw=""
awk '/<name>android.hardware.power<\/name>/{s=1; next} s && /<transport/{print; exit}' "$DEV/manifest.xml" \
    | grep -q passthrough && pw="$pw manifest:passthrough"
grep -q 'android.hardware.power@1.0-impl' "$DEV/device.mk" && pw="$pw device.mk:power@1.0-impl"
grep -qE '^lib/hw/power\.[^/]*\.so$' "$DEV/proprietary-files.txt" && pw="$pw proprietary-files:power.*.so"
for f in "$OUT"/system/lib/hw/power.*.so "$OUT"/system/vendor/lib/hw/android.hardware.power@1.0-impl.so; do
    [ -e "$f" ] && pw="$pw out:${f#$OUT/}"
done
[ -z "$pw" ] && ok "sem HAL de energia em passthrough" || falha "HAL de energia em passthrough:$pw"

# 6w. memfd_create na syscall 385 do ARM: o ART do 10 refaz o cache do JIT depois do fork do zygote
#     com memfd_create e, sem ele, o system_server morre com SEGV_ACCERR no primeiro metodo
#     compilado (17.1 #10). A bionic chama a 385; um numero errado no calls.S falharia calado.
#     Conta as entradas CALL() do calls.S, como o entry-common.S faz, e confere o unistd.h.
KARM=$ROOT/kernel/samsung/lt02/arch/arm
if python3 -I - "$KARM/kernel/calls.S" "$KARM/include/asm/unistd.h" <<'PY'
import re, sys
# uma posicao por CALL(), inclusive CALL(ABI(...)) e CALL(OBSOLETE(...)); o nome e o primeiro simbolo
texto = re.sub(r'/\*.*?\*/', '', open(sys.argv[1]).read(), flags=re.S)
calls = [re.match(r'\s*(?:ABI\(|OBSOLETE\()?\s*(\w+)', m).group(1) for m in re.findall(r'\bCALL\((.*)\)', texto)]
erros = []
if 'sys_memfd_create' not in calls:
    erros.append('calls.S sem sys_memfd_create')
elif calls.index('sys_memfd_create') != 385:
    erros.append('sys_memfd_create na posicao %d do calls.S' % calls.index('sys_memfd_create'))
if not re.search(r'#define __NR_memfd_create\s+\(__NR_SYSCALL_BASE\+385\)', open(sys.argv[2]).read()):
    erros.append('unistd.h sem __NR_memfd_create = 385')
print('; '.join(erros)); sys.exit(1 if erros else 0)
PY
then
    ok "memfd_create na syscall 385"
else
    falha "memfd_create fora da 385 (veja a linha acima)"
fi

# 6x. A HAL do Wi-Fi escreve no WIFI_DRIVER_STATE_CTRL_PARAM: no 10 ela roda como o user/groups do
#     android.hardware.wifi@1.0-service.rc, entao o ultimo chown/chmod desse arquivo nos .rc do device
#     tem que dar escrita a um deles ("Failed to open driver state control param: Permission
#     denied", 17.1 #11, com chown system system).
if ! grep -q '<name>android.hardware.wifi</name>' "$DEV/manifest.xml"; then
    echo "pula  HAL do Wi-Fi no rfkill: sem IWifi no manifest (6y)"
elif python3 -I - "$DEV" "$ROOT" <<'PY'
import glob, re, sys
dev, root = sys.argv[1:]
m = re.search(r'^WIFI_DRIVER_STATE_CTRL_PARAM\s*:=\s*"?([^"\s]+)', open(dev + '/BoardConfig.mk').read(), re.M)
if not m:
    print('sem WIFI_DRIVER_STATE_CTRL_PARAM (nada a conferir)'); sys.exit(0)
alvo = m.group(1)
hal = sorted(glob.glob(root + '/hardware/interfaces/wifi/*/default/android.hardware.wifi@1.0-service.rc'))[-1]
txt = open(hal).read()
user = re.search(r'^\s*user\s+(\S+)', txt, re.M).group(1)
grupos = set(re.search(r'^\s*group\s+(.*)$', txt, re.M).group(1).split())
dono = grupo = modo = None
for rc in sorted(glob.glob(dev + '/rootdir/*.rc')):
    for l in open(rc):
        c = l.split()
        if len(c) == 4 and c[0] == 'chown' and c[3] == alvo:
            dono, grupo = c[1], c[2]
        elif len(c) == 3 and c[0] == 'chmod' and c[2] == alvo:
            modo = int(c[1], 8)
erro = None
if dono is None or modo is None:
    erro = 'sem chown/chmod de %s nos .rc do device' % alvo
elif not ((dono == user and modo & 0o200) or (grupo in grupos | {user} and modo & 0o020) or modo & 0o002):
    erro = '%s fica %s:%s %o e a HAL roda como %s (%s)' % (alvo, dono, grupo, modo, user, ' '.join(sorted(grupos)))
print(erro or ''); sys.exit(1 if erro else 0)
PY
then
    ok "a HAL do Wi-Fi escreve no controle de energia do chip"
else
    falha "a HAL do Wi-Fi nao escreve no controle de energia do chip (veja a linha acima)"
fi

# 6y. HAL do Wi-Fi so com uma lib de verdade: com BOARD_WLAN_DEVICE sem LIB_WIFI_HAL no libwifi_hal
#     (o mrvl la esta comentado) entra o libwifi-hal-fallback, que so devolve NOT_SUPPORTED, e a HAL do
#     10 nao sobe ("Failed to initialize legacy HAL", 17.1 #11). Entao: nada de IWifi no manifest nem
#     do android.hardware.wifi@1.0-service no build/out, e o init liga o chip pelo
#     WIFI_DRIVER_STATE_CTRL_PARAM (sem a HAL ninguem cria o wlan0).
wd=$(sed -n 's/^BOARD_WLAN_DEVICE := //p' "$DEV/BoardConfig.mk")
whal=$ROOT/frameworks/opt/net/wifi/libwifi_hal/Android.mk
if awk -v d="$wd" '$0 ~ "BOARD_WLAN_DEVICE\\), *"d"\\)" {s=1; next} s && /LIB_WIFI_HAL :=/ {if ($1 !~ /^#/) ok=1; exit} s && /^else|^endif/ {exit} END {exit !ok}' "$whal"; then
    echo "pula  sem HAL do Wi-Fi: $wd tem LIB_WIFI_HAL de verdade"
else
    wy=""
    grep -q '<name>android.hardware.wifi</name>' "$DEV/manifest.xml" && wy="$wy manifest:IWifi"
    grep -q 'android.hardware.wifi@1.0-service' "$DEV/device.mk" && wy="$wy device.mk"
    for f in "$OUT"/system/vendor/bin/hw/android.hardware.wifi@1.0-service "$OUT"/system/vendor/etc/init/android.hardware.wifi@1.0-service.rc; do
        [ -e "$f" ] && wy="$wy out:${f#$OUT/}"
    done
    ctrl=$(sed -n 's/^WIFI_DRIVER_STATE_CTRL_PARAM := "\{0,1\}\([^" ]*\).*/\1/p' "$DEV/BoardConfig.mk")
    [ -n "$ctrl" ] && ! grep -qE "^[[:space:]]*write $ctrl 1$" "$DEV"/rootdir/*.rc && wy="$wy init:sem write $ctrl 1"
    [ -z "$wy" ] && ok "sem HAL do Wi-Fi (fallback): framework direto no wlan0, chip ligado no boot" \
        || falha "HAL do Wi-Fi com a lib fallback:$wy"
fi

# 6z. Supplicant do 10: sobe so com -g/-O e o framework adiciona as interfaces pelo HIDL, que cria a
#     configuracao em /data/vendor/wifi/wpa a partir do modelo do vendor. A linha do 8.1 (-i/-c com
#     /data/misc/wifi) morria com "Failed to open config file" (17.1 #11). Confere o servico, as pastas
#     do post-fs-data, a versao 1.2 no manifest e os overlays no vendor (onde o supplicant procura).
zz=""
svc=$(awk '/^service wpa_supplicant /{s=1} s{print} s && /^$/{exit}' "$DEV/rootdir/init.pxa988.rc")
echo "$svc" | grep -qE '(^|[[:space:]\\])-(c|i)[^[:space:]]' && zz="$zz servico:-i/-c"
echo "$svc" | grep -q -- '-O/data/vendor/wifi/wpa/sockets' || zz="$zz servico:sem -O/data/vendor/wifi/wpa/sockets"
grep -qE '^[[:space:]]*mkdir /data/vendor/wifi/wpa/sockets ' "$DEV/rootdir/init.pxa988.rc" || zz="$zz sem mkdir /data/vendor/wifi/wpa/sockets"
awk '/<name>android.hardware.wifi.supplicant<\/name>/{s=1; next} s && /<version>/{print; exit}' "$DEV/manifest.xml" | grep -q '1\.2' || zz="$zz manifest:supplicant sem 1.2"
grep -q 'system/etc/wifi/[a-z_]*overlay.conf' "$DEV/device.mk" && zz="$zz device.mk:overlay no system"
for f in "$OUT"/system/etc/wifi/wpa_supplicant_overlay.conf "$OUT"/system/etc/wifi/p2p_supplicant_overlay.conf; do
    [ -e "$f" ] && zz="$zz out:${f#$OUT/}"
done
[ -z "$zz" ] && ok "supplicant do 10 (HIDL, /data/vendor/wifi)" || falha "supplicant no jeito do 8.1:$zz"

# 6aa. O wificond do 10 descarta interface cuja resposta do nl80211 nao traz NL80211_ATTR_MAC
#      ("Failed to get interface mac address", "No usable interface found", 17.1 #11); o
#      nl80211_send_iface do 3.4 nao mandava (98104fdeda63 upstream, Lineage msm8974 298b0d6c3791).
NLC=$ROOT/kernel/samsung/lt02/net/wireless/nl80211.c
if sed -n '/^static int nl80211_send_iface(/,/^}/p' "$NLC" | grep -qE 'NL80211_ATTR_MAC, *ETH_ALEN, *dev->dev_addr'; then
    ok "nl80211 manda o MAC da interface (wificond)"
else
    falha "nl80211_send_iface sem NL80211_ATTR_MAC: o wificond do 10 nao acha o wlan0"
fi

# 6ab. MAC do Wi-Fi do /efs: o wifimac.sh passa no teste de host, vai pro system/etc e o init o
#      chama depois de ligar o rfkill (sem ele o wlan0 fica com o 00:50:43:02:fe:01 da Marvell): no 3.4 de
#      uma vez, no bloco do 3.4 logo depois do on boot; no 6.6 em modo vigia (refaz depois de um reset do
#      cartao), pelo kernel66.rc, e nunca os dois no mesmo kernel.
if bash "$DEV/tools/test-wifimac.sh" > /dev/null 2>&1 \
    && grep -q 'configs/wifimac.sh:system/etc/wifimac.sh' "$DEV/device.mk" \
    && grep -qE '^service wifimac /system/bin/sh /system/etc/wifimac.sh$' "$DEV/rootdir/init.pxa988.rc" \
    && awk '/write \/sys\/class\/rfkill\/rfkill0\/state 1/{w=NR} /^on boot && property:ro.boot.lt02_kernel=3.4$/{b=NR} /^[[:space:]]*start wifimac$/{s=NR} END{exit !(w && b > w && s == b + 1)}' "$DEV/rootdir/init.pxa988.rc" \
    && ! sed -n '/^on boot$/,/^$/p' "$DEV/rootdir/init.pxa988.rc" | grep -q 'start wifimac' \
    && grep -qE '^service wifimac_vigia /system/bin/sh /system/etc/wifimac.sh vigia$' "$DEV/configs/kernel66/kernel66.rc" \
    && sed -n '/^on boot && property:ro.boot.lt02_kernel=6.6$/,/^$/p' "$DEV/configs/kernel66/kernel66.rc" | grep -qx '    start wifimac_vigia'; then
    ok "MAC do Wi-Fi do /efs (wifimac no 3.4, wifimac_vigia no 6.6)"
else
    falha "wifimac: teste de host, copia no device.mk, wifimac no bloco do 3.4 ou wifimac_vigia no kernel66.rc"
fi

# 6ac. Todo patch de patches/ esta aplicado na arvore de verdade (o 6 so prova numa copia). Sem o
#      0002 o SurfaceFlinger guarda o EGLImage do alvo da tela, o GLES da Vivante nunca grava o
#      quadro no fb0 e o painel fica no splash do bootloader (tools/fbprobe, 20/10).
fora=""
for p in "$DEV"/patches/*/*.patch; do
    d=$(dirname "$p")
    if [ -f "$d/projeto" ]; then proj=$(cat "$d/projeto"); else proj=$(basename "$d" | tr _ /); fi
    git -C "$ROOT/$proj" apply --reverse --check "$p" 2>/dev/null || fora="$fora $proj/$(basename "$p")"
done
[ -z "$fora" ] && ok "patches aplicados na arvore" \
    || falha "patches fora da arvore (rode patches/aplicar.sh):$fora"

# 6ad. Tela girada pela propriedade que o SF do 10 le: o painel e 1024x600 deitado e o touch em pe;
#      o ro.sf.hwrotation do stock nao gira mais nada (17.1 #12: imagem deitada, toque em pe). Confere
#      tambem que o valor existe no sysprop do SurfaceFlinger desta arvore.
SFPROP=$ROOT/frameworks/native/services/surfaceflinger/sysprop/SurfaceFlingerProperties.sysprop
if grep -qx 'ro.surface_flinger.primary_display_orientation=ORIENTATION_270' "$DEV/system.prop" \
    && ! grep -q '^ro\.sf\.hwrotation=' "$DEV/system.prop" \
    && grep -q 'prop_name: "ro.surface_flinger.primary_display_orientation"' "$SFPROP" \
    && grep -q 'ORIENTATION_270' "$SFPROP"; then
    ok "tela girada pelo ro.surface_flinger.primary_display_orientation"
else
    falha "rotacao: system.prop sem ORIENTATION_270, com o ro.sf.hwrotation morto, ou o sysprop mudou"
fi

KDEF_GOV=$ROOT/kernel/samsung/lt02/arch/arm/configs/$(sed -n 's/^TARGET_KERNEL_CONFIG := //p' "$DEV/BoardConfig.mk")

# 6ae. zram de verdade: o fs_mgr do 10 escreve /sys/block/zram0/max_comp_streams quando o valor e >= 0
#      (padrao 0) e, sem o arquivo, pula o swap inteiro. O zram deste kernel nao tem esse atributo, entao
#      a linha do zram no fstab precisa do max_comp_streams=-1 (17.1 #12: /proc/swaps vazio).
ZLINHA=$(grep -E '^/dev/block/zram0[[:space:]]' "$DEV/rootdir/fstab.pxa988")
if grep -rqs 'max_comp_streams' "$ROOT/kernel/samsung/lt02/drivers/staging/zram" "$ROOT/kernel/samsung/lt02/drivers/block/zram"; then
    ok "zram: o kernel tem max_comp_streams"
elif echo "$ZLINHA" | grep -q 'zramsize=' && echo "$ZLINHA" | grep -q 'max_comp_streams=-1'; then
    ok "zram no fstab com max_comp_streams=-1 (o zram do kernel nao tem o atributo)"
else
    falha "zram: linha do fstab sem zramsize ou sem max_comp_streams=-1: '$ZLINHA'"
fi

# 6af. CPU sai do userspace depois do boot: o kernel sobe no governor padrao do defconfig e no stock quem
#      trocava pra ondemand era o HAL de energia da Marvell, que saiu (17.1 #12: 1205 MHz fixos, SoC a
#      80 graus). Com padrao userspace ou performance, o init tem que pedir o ondemand no boot_completed.
#      A amostragem vem de vendor.lt02.ondemand_us: 10 ms no 3.4 (o stock) e, pelo kernel66.rc, pelo
#      menos 20 ms no 6.6, cujo ondemand recusa menos de 2 ticks (HZ=100; EINVAL com 10 ms em 22/10).
if grep -qxE 'CONFIG_CPU_FREQ_DEFAULT_GOV_(USERSPACE|PERFORMANCE)=y' "$KDEF_GOV" 2>/dev/null; then
    if awk '/^on property:sys.boot_completed=1$/{b=1; next} /^on |^service /{b=0} b && /write \/sys\/devices\/system\/cpu\/cpu0\/cpufreq\/scaling_governor ondemand/{f=1} END{exit !f}' "$DEV/rootdir/init.pxa988.rc"; then
        ok "CPU em ondemand no boot_completed (o defconfig sobe em $(sed -n 's/^CONFIG_CPU_FREQ_DEFAULT_GOV_\(USERSPACE\|PERFORMANCE\)=y$/\1/p' "$KDEF_GOV"))"
    else
        falha "defconfig sobe em userspace/performance e o init.pxa988.rc nao poe ondemand no boot_completed"
    fi
else
    ok "governor padrao do defconfig ja escala sozinho"
fi
am=$(awk '/^on property:sys.boot_completed=1$/{b=1; next} /^on |^service /{b=0} b && $1 == "write" && $2 ~ /ondemand\/sampling_rate$/ {print $3}' "$DEV/rootdir/init.pxa988.rc")
a34=$(awk '/^on early-init$/{b=1; next} /^on |^service /{b=0} b && $1 == "setprop" && $2 == "vendor.lt02.ondemand_us" {print $3}' "$DEV/rootdir/init.pxa988.rc")
a66=$(awk '/^on early-init && property:ro.boot.lt02_kernel=6.6$/{b=1; next} /^on |^service /{b=0} b && $1 == "setprop" && $2 == "vendor.lt02.ondemand_us" {print $3}' "$DEV/configs/kernel66/kernel66.rc")
if [ "$am" = '${vendor.lt02.ondemand_us}' ] && [ "$a34" = 10000 ] && [ -n "$a66" ] && [ "$a66" -ge 20000 ] 2>/dev/null; then
    ok "amostragem do ondemand por kernel: 3.4 $a34 us, 6.6 $a66 us"
else
    falha "amostragem do ondemand: write '$am', early-init do init.pxa988.rc '$a34' (quer 10000), kernel66.rc '$a66' (quer >= 20000)"
fi

# 6ag. O resumo das medidas de desempenho (tools/medir_quadros.py) passa no teste de host
bash "$DEV/tools/test-medir-quadros.sh" > /dev/null 2>&1 && ok "medir_quadros.py" \
    || falha "medir_quadros.py (rode tools/test-medir-quadros.sh)"

# 6ah. HAL de energia do device (power/): o nucleo passa no teste de host (que tambem valida o
#      powerboost.conf e o chown system de cada no), o manifest declara a 1.1 em hwbinder e o device.mk
#      leva o servico e a politica. Sem ele a CPU, a GPU e a DDR nao sobem no toque como no stock.
pe=""
bash "$DEV/tools/test-power-lt02wifi.sh" > /dev/null 2>&1 || pe="$pe teste-de-host"
awk '/<name>android.hardware.power<\/name>/{s=1; next} s && /<transport/{t=$0} s && /<version>/{v=$0; exit} END{exit !(t ~ /hwbinder/ && v ~ /1\.1/)}' \
    "$DEV/manifest.xml" || pe="$pe manifest"
for p in android.hardware.power@1.1-service.lt02wifi powerboost.conf.lt02wifi; do
    grep -q "^[[:space:]]*$p \\\\\$" "$DEV/device.mk" || pe="$pe device.mk:$p"
done
[ -z "$pe" ] && ok "HAL de energia do device (empurrao no toque e na abertura)" \
    || falha "HAL de energia:$pe (rode tools/test-power-lt02wifi.sh)"

# 6aj. Bluetooth ausente (DraVee, 22/10): sem HAL pro SD8787 a pilha abortava no hci_initialize em laco. O
#      device.mk nao copia o android.hardware.bluetooth.xml nem leva o libbt-vendor, e copia o arquivo que tira
#      as duas features que o tablet_core_hardware.xml do AOSP declara.
SB=$DEV/configs/permissions/lt02wifi-sem-bluetooth.xml
be=""
grep -q 'android.hardware.bluetooth.xml:' "$DEV/device.mk" && be="$be copia-o-bluetooth.xml"
grep -qE '^[[:space:]]*libbt-vendor' "$DEV/device.mk" && be="$be libbt-vendor"
grep -q 'configs/permissions/lt02wifi-sem-bluetooth.xml:system/etc/permissions/lt02wifi-sem-bluetooth.xml' "$DEV/device.mk" || be="$be sem-copia-do-arquivo"
for f in android.hardware.bluetooth android.hardware.bluetooth_le; do
    grep -q "<unavailable-feature name=\"$f\" />" "$SB" 2>/dev/null || be="$be falta:$f"
done
[ -z "$be" ] && ok "Bluetooth declarado ausente" || falha "Bluetooth ausente:$be"

# 6r. Sem console no UART: o bootloader passa console=ttyS1,115200 e ninguem le essa UART; com o
#     console do PXA no kernel, o printk escreve cada linha a 115200 baud com interrupcoes
#     desligadas e uma enxurrada (o logd.auditd repassando o SELinux) vira HARDLOCKUP e panic
#     (17.1 #7, 68 s). Confere o defconfig e, se for mais novo que ele, o .config do build.
KDEF=$ROOT/kernel/samsung/lt02/arch/arm/configs/$(sed -n 's/^TARGET_KERNEL_CONFIG := //p' "$DEV/BoardConfig.mk")
KCFG=$OUT/obj/KERNEL_OBJ/.config
if grep -qx 'CONFIG_SERIAL_PXA_CONSOLE=y' "$KDEF"; then
    falha "$(basename "$KDEF") com CONFIG_SERIAL_PXA_CONSOLE=y"
elif [ -f "$KCFG" ] && [ "$KCFG" -nt "$KDEF" ] && grep -qx 'CONFIG_SERIAL_PXA_CONSOLE=y' "$KCFG"; then
    falha "defconfig sem o console do PXA mas o .config do build tem"
else
    ok "sem console no UART do PXA"
fi

# 6ag. Kernel 6.6. (a) O fstab da raiz (segundo estagio) e o da ramdisk com cada particao pelo numero
#      que o 3.4 e o 6.6 dao a ela (tabela de boot66/emmc-34-twrp.txt, igual no D7): fora o caminho e
#      o first_stage_mount, que so a ramdisk tem (no 6.6 sem ramdisk o primeiro estagio le o da raiz,
#      onde o /system ja e a raiz), linha a linha igual, e nenhum nome do 3.4 sobra fora de comentario;
#      sem journal_async_commit,
#      que o ext4 do 6.6 recusa com data=ordered. (b) O kernel66.rc so age com
#      androidboot.lt02_kernel=6.6, cria o ffs.adb antes de montar o functionfs, aponta o ci_hdrc.0 e
#      liga o configfs; o device.mk instala os dois.
F1=$DEV/rootdir/fstab.pxa988; F2=$DEV/rootdir/fstab.pxa988.system; RC=$DEV/configs/kernel66/kernel66.rc
pe=$(python3 -I - "$F1" "$F2" <<'PY'
import re, sys
mapa = {'SYSTEM': 14, 'CACHE': 15, 'USER': 17, 'EFS': 6, 'KERNEL': 9, 'RECOVERY': 10}
corpo = lambda p: [l.split() for l in open(p) if l.strip() and not l.startswith('#')]
a, b = corpo(sys.argv[1]), corpo(sys.argv[2])
erros = [] if len(a) == len(b) else [f'{len(a)} x {len(b)} entradas']
for x, y in zip(a, b):
    m = re.fullmatch(r'/dev/block/platform/sdhci-pxav3\.2/by-name/(\w+)', x[0])
    esperado = f'/dev/block/mmcblk0p{mapa[m.group(1)]}' if m else x[0]
    flags = x[4:]
    if flags:
        flags = [','.join(f for f in flags[0].split(',') if f != 'first_stage_mount')] + flags[1:]
    if [esperado] + x[1:4] + flags != y:
        erros.append(f'{x[1]}: {" ".join(y)}, esperado {esperado} {" ".join(x[1:4] + flags)}')
if not any('first_stage_mount' in l[4] for l in a if len(l) > 4):
    erros.append('ramdisk-sem-first_stage_mount')
print(' '.join(erros))
PY
)
grep -v '^#' "$F2" | grep -q 'sdhci-pxav3\.2' && pe="$pe nome-do-3.4-no-fstab-da-raiz"
grep -v '^#' "$F1" "$F2" | grep -q journal_async_commit && pe="$pe journal_async_commit"
grep -q '^    \$(LOCAL_PATH)/rootdir/fstab.pxa988.system:root/fstab.pxa988 \\$' "$DEV/device.mk" || pe="$pe device.mk:raiz"
grep -q '^    \$(LOCAL_PATH)/rootdir/fstab.pxa988:\$(TARGET_COPY_OUT_RAMDISK)/fstab.pxa988$' "$DEV/device.mk" || pe="$pe device.mk:ramdisk"
grep -qx 'PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66.rc:system/etc/init/kernel66.rc' "$DEV/device.mk" \
    || pe="$pe device.mk:kernel66.rc"
[ "$(grep -c '^on ' "$RC")" = "$(grep -c '^on .* && property:ro.boot.lt02_kernel=6.6$' "$RC")" ] || pe="$pe rc:acao-sem-guarda"
nf=$(grep -n 'mkdir /config/usb_gadget/g1/functions/ffs.adb' "$RC" | cut -d: -f1)
nm=$(grep -n 'mount functionfs adb /dev/usb-ffs/adb' "$RC" | cut -d: -f1)
[ -n "$nf" ] && [ -n "$nm" ] && [ "$nf" -lt "$nm" ] || pe="$pe rc:ffs.adb-antes-do-mount"
grep -qx '    setprop sys.usb.controller ci_hdrc.0' "$RC" || pe="$pe rc:controller"
grep -qx '    setprop sys.usb.configfs 1' "$RC" || pe="$pe rc:configfs"
[ -z "$pe" ] && ok "kernel 6.6: fstab da raiz pelo numero da particao e sem first_stage_mount, adb pelo configfs so com lt02_kernel=6.6" \
    || falha "kernel 6.6:$pe"

# 6ah. Graficos abertos no kernel 6.6: o Mesa com o etnaviv (BOARD_GPU_DRIVERS), os tres modulos no
#      device.mk, o patch do backend etnaviv do minigbm, as tres props so com lt02_kernel=6.6 e o
#      script que acha o card do simpledrm instalado e chamado (testado em test-kernel66-hwc-card.sh); o log
#      do kernel sem o fbcon e sem as copias dos avc no userspace (test-kernel66-fbcon.sh).
pe=""
grep -qx 'BOARD_GPU_DRIVERS := etnaviv' "$DEV/BoardConfig.mk" || pe="$pe BoardConfig:BOARD_GPU_DRIVERS"
for m in libGLES_mesa gralloc.minigbm hwcomposer.drm_minigbm; do
    grep -q "^    $m\( \\\\\)\?$" "$DEV/device.mk" || pe="$pe device.mk:$m"
done
[ -f "$DEV/patches/external_minigbm/0001-backend-etnaviv.patch" ] || pe="$pe patch-minigbm"
for p in "ro.hardware.egl mesa" "ro.hardware.gralloc minigbm" "ro.hardware.hwcomposer drm_minigbm"; do
    grep -qx "    setprop $p" "$RC" || pe="$pe rc:$p"
done
grep -qx '    exec - root root -- /system/bin/sh /system/etc/kernel66-hwc-card.sh' "$RC" || pe="$pe rc:hwc-card"
grep -qx '    exec - root root -- /system/bin/sh /system/etc/kernel66-fbcon.sh' "$RC" || pe="$pe rc:fbcon"
grep -qx '    setprop ro.logd.auditd.dmesg false' "$RC" || pe="$pe rc:auditd.dmesg"
grep -qx '    setprop debug.stagefright.ccodec 0' "$RC" || pe="$pe rc:ccodec"
grep -qx 'PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66-fbcon.sh:system/etc/kernel66-fbcon.sh' \
    "$DEV/device.mk" || pe="$pe device.mk:fbcon"
grep -qx 'PRODUCT_COPY_FILES += $(LOCAL_PATH)/configs/kernel66/kernel66-hwc-card.sh:system/etc/kernel66-hwc-card.sh' \
    "$DEV/device.mk" || pe="$pe device.mk:hwc-card"
[ "$(grep -c '^on ' "$RC")" = "$(grep -c '^on .* && property:ro.boot.lt02_kernel=6.6$' "$RC")" ] || pe="$pe rc:acao-sem-guarda"
[ -z "$pe" ] && ok "kernel 6.6: Mesa etnaviv, minigbm e drm_hwcomposer so com lt02_kernel=6.6" \
    || falha "graficos do 6.6:$pe"

# 6ai. Tecla power: o painel apaga sem o fade (a propriedade do system.prop e a mesma que o patch do
#      DisplayPowerController le) e a luz roda em processo proprio (hwbinder no manifest, o -service no
#      device.mk): passthrough, cada setLight abria o lights.mrvl de novo; e a luz dos botoes desligada no
#      overlay (o vendor nao tem como controlar)
pe=""
PF=$DEV/patches/frameworks_base/0001-display-apagar-sem-fade-por-propriedade.patch
prop=ro.config.display_color_fade_disabled
grep -qF "+                && !SystemProperties.getBoolean(\"$prop\", false);" "$PF" 2>/dev/null || pe="$pe patch:$prop"
grep -qx "$prop=true" "$DEV/system.prop" || pe="$pe system.prop:$prop"
grep -q '^    android.hardware.light@2.0-service \\$' "$DEV/device.mk" || pe="$pe device.mk:light-service"
luz=$(python3 -I - "$DEV/manifest.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
for h in ET.parse(sys.argv[1]).getroot().iter("hal"):
    if h.findtext("name") == "android.hardware.light":
        print(h.findtext("transport"))
PY
)
[ "$luz" = hwbinder ] || pe="$pe manifest:light=$luz"
# as teclas de toque nao tem luz controlavel: sem pedir a luz dos botoes a cada tela acesa
grep -qx '    <integer name="config_buttonBrightnessSettingDefault">0</integer>' \
    "$DEV/overlay/frameworks/base/core/res/res/values/config.xml" || pe="$pe overlay:luz-dos-botoes"
[ -z "$pe" ] && ok "tecla power: apaga sem fade, luz em processo proprio, botoes sem luz" || falha "tecla power:$pe"

# 6ak. Wakelock enquanto a animacao de boot roda (23/10): sem ele o tablet suspendia no meio de uma
#      reinicializacao do system_server. O rc pega o wakelock com teto em service.bootanim.exit=0, solta em
#      =1, e o device.mk o copia.
BW=$DEV/configs/bootanim-wakelock.rc
bw=""
grep -q 'configs/bootanim-wakelock.rc:system/etc/init/bootanim-wakelock.rc' "$DEV/device.mk" || bw="$bw sem-copia"
grep -A1 -x 'on property:service.bootanim.exit=0' "$BW" 2>/dev/null | grep -qx '    write /sys/power/wake_lock "bootanim [0-9]*"' || bw="$bw sem-lock-com-teto"
grep -A1 -x 'on property:service.bootanim.exit=1' "$BW" 2>/dev/null | grep -qx '    write /sys/power/wake_unlock bootanim' || bw="$bw sem-unlock"
[ -z "$bw" ] && ok "wakelock durante a animacao de boot" || falha "wakelock da animacao de boot:$bw"

# 6al. Memoria no kernel 6.6 (23/10): o lmkd com as props do perfil Go (o 6.6 nao tem o lowmemorykiller do
#      kernel e o PSI do lmkd do 10 matava ate o app em primeiro plano) e a VM do Go pra zram.
K66=$DEV/configs/kernel66/kernel66.rc
me=""
for v in 'critical_upgrade true' 'upgrade_pressure 40' 'downgrade_pressure 60' 'kill_heaviest_task false' 'medium 700'; do
    sed -n '/^on early-init && property:ro.boot.lt02_kernel=6.6/,/^$/p' "$K66" | grep -qx "    setprop ro.lmk.$v" || me="$me lmk:${v%% *}"
done
grep -q 'use_minfree_levels true' "$K66" && me="$me minfree-ligado"
for v in 'swappiness 100' 'page-cluster 0' 'watermark_boost_factor 0'; do
    sed -n '/^on boot && property:ro.boot.lt02_kernel=6.6/,/^$/p' "$K66" | grep -qx "    write /proc/sys/vm/$v" || me="$me vm:${v%% *}"
done
[ -z "$me" ] && ok "memoria no 6.6: lmkd e VM do perfil Go" || falha "memoria no 6.6:$me"

# 6am. Perfil de pouca memoria nos dois kernels (23/10, DraVee: "Pode ligar, ue e um dispositivo fraco"):
#      ro.config.low_ram no system.prop, nada desligando o memcg por app que vem com ele, e o logd com o tamanho
#      e o log do kernel de antes (o padrao "svelte" e 64 KiB e sem kernel).
me=""
grep -qx 'ro.config.low_ram=true' "$DEV/system.prop" || me="$me sem-low_ram"
grep -rq 'per_app_memcg=false\|per_app_memcg false' "$DEV/system.prop" "$DEV/configs" && me="$me memcg-por-app-desligado"
grep -qx 'ro.logd.size=256K' "$DEV/system.prop" || me="$me logd-64K"
grep -qx 'ro.logd.kernel=true' "$DEV/system.prop" || me="$me logd-sem-kernel"
[ -z "$me" ] && ok "low_ram ligado, logd como antes" || falha "low_ram:$me"

# 6an. EGL por kernel (23/10): com o libGLES_mesa no system, o 3.4 precisa do ro.hardware.egl=MRVL, senao o
#      Loader do EGL cai no primeiro libGLES_* das pastas de egl (o Mesa) e o SurfaceFlinger nao sobe no 3.4. A
#      marca do 3.4 vem do CONFIG_CMDLINE dele (o init nao casa propriedade vazia).
me=""
sed -n '/^on early-init && property:ro.boot.lt02_kernel=3.4$/,/^$/p' "$DEV/rootdir/init.pxa988.rc" | grep -qx '    setprop ro.hardware.egl MRVL' || me="$me sem-MRVL-no-3.4"
grep -q '^CONFIG_CMDLINE=".* androidboot.lt02_kernel=3.4[ "]' "$ROOT/kernel/samsung/lt02/arch/arm/configs/pxa986_lt02_defconfig" || me="$me 3.4-sem-marca"
sed -n '/^on early-init && property:ro.boot.lt02_kernel=6.6$/,/^$/p' "$K66" | grep -qx '    setprop ro.hardware.egl mesa' || me="$me sem-mesa-no-6.6"
grep -q 'proprietary/lib/egl/libEGL_MRVL.so:system/lib/egl/libEGL_MRVL.so' "$ROOT/vendor/samsung/lt02wifi/lt02wifi-vendor.mk" || me="$me blob-libEGL_MRVL-fora"
[ -z "$me" ] && ok "EGL por kernel: blobs MRVL no 3.4, Mesa no 6.6" || falha "EGL por kernel:$me"

# 6ao. Overlays do supplicant (23/10): o do wlan0 desliga o P2P (o mwifiex anuncia P2P no wlan0 e o supplicant o
#      registrava como interface P2P, sem a STA pro framework); o do p2p0 nao.
me=""
grep -qx 'p2p_disabled=1' "$DEV/configs/wpa_supplicant_overlay.conf" || me="$me sta-com-p2p"
grep -q 'p2p_disabled' "$DEV/configs/p2p_supplicant_overlay.conf" && me="$me p2p0-sem-p2p"
grep -q 'configs/p2p_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/p2p_supplicant_overlay.conf' "$DEV/device.mk" || me="$me device.mk:p2p-com-o-overlay-da-sta"
[ -z "$me" ] && ok "overlays do supplicant: P2P so no p2p0" || falha "overlays do supplicant:$me"

# 6ap. Pais do Wi-Fi (23/10, DraVee: "BR, pode colocar"): o padrao do WifiCountryCode, sem o qual o radio fica no
#      dominio mundial num tablet sem chip.
grep -qx 'ro.boot.wificountrycode=BR' "$DEV/system.prop" && ok "pais do Wi-Fi: BR" || falha "pais do Wi-Fi: ro.boot.wificountrycode=BR fora do system.prop"

# 6aq. SurfaceFlinger no 6.6 (23/10): latch_unsignaled no bloco de early-init do kernel66.rc, antes do SF subir.
sed -n '/^on early-init && property:ro.boot.lt02_kernel=6.6$/,/^$/p' "$K66" | grep -qx '    setprop debug.sf.latch_unsignaled 1' \
    && ok "SF do 6.6 com latch_unsignaled" || falha "SF do 6.6: debug.sf.latch_unsignaled 1 fora do early-init do kernel66.rc"

# 6ar. Kernel 6.6: o debugfs montado no early-init do kernel66.rc (so com lt02_kernel=6.6), pro
#      KernelWakelockReader achar o /d/wakeup_sources.
K66RC=$DEV/configs/kernel66/kernel66.rc
pe=""
n_ei=$(grep -n '^on early-init && property:ro.boot.lt02_kernel=6.6$' "$K66RC" | cut -d: -f1)
n_dbg=$(grep -n '^    mount debugfs debugfs /sys/kernel/debug mode=0755$' "$K66RC" | cut -d: -f1)
n_prox=$(awk -v a="$n_ei" 'NR > a && /^on / {print NR; exit}' "$K66RC")
[ -n "$n_ei" ] && [ -n "$n_dbg" ] && [ "$n_dbg" -gt "$n_ei" ] && { [ -z "$n_prox" ] || [ "$n_dbg" -lt "$n_prox" ]; } \
    || pe="debugfs-fora-do-early-init-6.6"
[ -z "$pe" ] && ok "kernel 6.6: debugfs montado no early-init" || falha "kernel 6.6: $pe"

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

# 7. media_codecs.xml passa nas regras do parser do N (um erro derruba a lista inteira)
if python3 -I "$DEV/tools/check-media-codecs.py" "$DEV/configs/media_codecs.xml" \
       "$ROOT/frameworks/av/media/libstagefright/data" >/dev/null; then
    ok "media_codecs.xml valido pro N"
else
    falha "media_codecs.xml (rode tools/check-media-codecs.py)"
fi

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
