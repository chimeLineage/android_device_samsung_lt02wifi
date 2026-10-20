#!/usr/bin/env python3
"""Gera o proprietary-files.txt do lt02wifi a partir de um dump do /system do stock.

Parte de uma lista de blobs-raiz (HALs, GPU, firmware) e segue o DT_NEEDED de cada ELF.
Uma biblioteca entra como blob só se o próprio cm-14.1 não a compila: o script lista os
módulos declarados nos Android.mk/Android.bp da árvore e pula esses nomes.

uso: gen-proprietary-files.py <dump/system> <árvore cm-14.1> > proprietary-files.txt
"""
import fnmatch, os, re, subprocess, sys

ROOTS = [  # (seção, padrões relativos ao /system)
    ('GPU (Vivante GC1000, driver 4.6.9 build 8290)', [
        'lib/egl/libEGL_MRVL.so', 'lib/egl/libGLESv1_CM_MRVL.so', 'lib/egl/libGLESv2_MRVL.so',
        'lib/libGAL.so', 'lib/libGLESv2SC.so', 'lib/libgcu.so', 'lib/libgputex.so', 'lib/libgpucsc.so']),
    # Sem o hwcomposer.mrvl/libHWComposerGC: o composer usa o HWC2OnFbAdapter (test-tree.sh 6s)
    ('Gralloc', ['lib/hw/gralloc.mrvl.so']),
    ('Wi-Fi e Bluetooth (SD8787)', ['etc/firmware/mrvl/*', 'bin/MarvellWirelessDaemon', 'bin/macloader']),
    ('Audio', ['lib/hw/audio.primary.mrvl.so', 'lib/hw/audio_path.*.mrvl.so',
               'etc/audio_*.xml', 'etc/audio/*', 'etc/audio_VR/*']),
    # O HAL abre o PCM "default" pelo alsa-lib da Marvell, que le esta config e
    # carrega os plugins por dlopen (fora do DT_NEEDED)
    ('Audio: alsa-lib', ['etc/asound.conf', 'usr/share/alsa/*', 'usr/lib/alsa-lib/*']),
    ('Sensores', ['lib/hw/sensors.mrvl.so', 'bin/sensord']),
    # Sem o power.mrvl: no 10 o power@1.0-impl em passthrough roda dentro do system_server e o
    # destrutor dele da delete no power_module_t, que e estatico no blob (17.1 #10, test-tree.sh 6v)
    ('Luzes', ['vendor/lib/hw/lights.mrvl.so']),
    ('Midia (OMX)', ['lib/libstagefrighthw.so', 'lib/libMrvlOmx.so']),
]
# Bibliotecas do sistema que o AOSP sempre fornece mesmo sem módulo com esse nome no .mk
ALWAYS_AOSP = {'libc.so', 'libm.so', 'libdl.so', 'libstdc++.so', 'liblog.so'}

def aosp_modules(tree):
    names = set()
    pat = re.compile(rb'LOCAL_MODULE\s*:?=\s*(\S+)|^\s*name:\s*"([^"]+)"', re.M)
    skip = {'.repo', 'out', 'prebuilts', 'device', 'vendor', 'kernel'}
    for d, dirs, files in os.walk(tree):
        if d == tree:
            dirs[:] = [x for x in dirs if x not in skip]
        dirs[:] = [x for x in dirs if not x.startswith('.')]
        for f in files:
            if f in ('Android.mk', 'Android.bp'):
                try:
                    for m in pat.finditer(open(os.path.join(d, f), 'rb').read()):
                        names.add((m.group(1) or m.group(2)).decode(errors='replace'))
                except OSError:
                    pass
    return names

def needed(path):
    out = subprocess.run(['readelf', '-d', path], capture_output=True, text=True,
                         env={**os.environ, 'LC_ALL': 'C'}).stdout
    return re.findall(r'Shared library: \[(.+?)\]', out)

def main():
    dump, tree = sys.argv[1], sys.argv[2]
    allfiles = sorted(os.path.relpath(os.path.join(d, f), dump)
                      for d, _, fs in os.walk(dump) for f in fs)
    bylib = {}
    for rel in allfiles:  # nome da lib -> caminho no dump (lib/ e vendor/lib/)
        if re.match(r'(vendor/)?lib/(egl/)?[^/]+\.so$', rel):
            bylib.setdefault(os.path.basename(rel), rel)
    aosp = aosp_modules(tree)
    provided = lambda lib: lib in ALWAYS_AOSP or lib[:-3] in aosp
    seen, out = set(), []
    for section, pats in ROOTS:
        sec = []
        queue = [r for p in pats for r in allfiles if fnmatch.fnmatch(r, p)]
        if not queue:
            sys.exit(f'nenhum arquivo para {pats}')
        while queue:
            rel = queue.pop(0)
            if rel in seen:
                continue
            seen.add(rel); sec.append(rel)
            full = os.path.join(dump, rel)
            if open(full, 'rb').read(4) != b'\x7fELF':
                continue
            for lib in needed(full):
                if provided(lib):
                    continue
                if lib not in bylib:
                    sys.exit(f'{rel} precisa de {lib}, que não está no dump nem no cm-14.1')
                queue.append(bylib[lib])
        out.append(f'# {section}')
        out += sorted(sec) + ['']
    sys.stdout.write('\n'.join(out))
    print(f'{len(seen)} blobs', file=sys.stderr)

main()
