#!/usr/bin/env python3
"""Lista os símbolos que cada blob importa e que nenhuma das suas dependências exporta no build.

Os blobs são do KitKat. Um símbolo que sumiu do libui, libutils etc. no Android 7 só aparece
em tempo de execução (dlopen falha ou o processo cai), então isto adianta a lista de shims.

uso: check-blob-symbols.py <out/target/product/lt02wifi/system>
"""
import glob, os, re, subprocess, sys

system = sys.argv[1]
env = {**os.environ, 'LC_ALL': 'C'}
libdirs = [os.path.join(system, d) for d in ('lib', 'vendor/lib', 'lib/egl', 'lib/hw', 'vendor/lib/hw')]
# No 10 a bionic e outras libs moram nos APEX (achatados em system/apex): system/lib/libc.so e um
# link absoluto pro /apex, que nao existe no host, e a busca segue pra estes
libdirs += sorted(glob.glob(os.path.join(system, 'apex', '*', 'lib'))) + \
    sorted(glob.glob(os.path.join(system, 'apex', '*', 'lib', 'bionic')))
vendor = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..',
                      'vendor', 'samsung', 'lt02wifi', 'proprietary')

def run(*a):
    return subprocess.run(a, capture_output=True, text=True, env=env).stdout

def find(lib):
    for d in libdirs:
        p = os.path.join(d, lib)
        if os.path.isfile(p):
            return p

exports_cache = {}
def exports(path):
    if path not in exports_cache:
        out = run('nm', '-D', '--defined-only', path)
        exports_cache[path] = {l.split()[-1].split('@')[0] for l in out.splitlines() if l.strip()}
    return exports_cache[path]

def shims():
    """blob -> [shim] a partir do TARGET_LD_SHIM_LIBS (ou LINKER_FORCED_SHIM_LIBS, no 14.1) do BoardConfig.mk."""
    board = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'BoardConfig.mk')
    m = re.search(r'^(?:TARGET_LD_SHIM_LIBS|LINKER_FORCED_SHIM_LIBS)\s*:?=\s*((?:.*\\\n)*.*)$', open(board).read(), re.M)
    out = {}
    for pair in (m.group(1).replace('\\\n', ' ').split() if m else []):
        for item in pair.split(':'):
            blob, _, shim = item.partition('|')
            out.setdefault(blob, []).append(shim)
    return out

def needed(path):
    return re.findall(r'Shared library: \[(.+?)\]', run('readelf', '-d', path))

total = 0
shim_map = shims()
for d, _, fs in sorted(os.walk(vendor)):
    for f in sorted(fs):
        blob = os.path.join(d, f)
        if open(blob, 'rb').read(4) != b'\x7fELF':
            continue
        und = {l.split()[-1].split('@')[0] for l in run('nm', '-D', '--undefined-only', blob).splitlines()
               if l.strip() and l.split()[0] == 'U'}
        # Como o linker: a arvore inteira de DT_NEEDED (em largura), mais os shims
        have, missing_libs = set(), []
        fila = list(needed(blob)) + [s + ' (shim)' for s in shim_map.get('/system/' + os.path.relpath(blob, vendor), [])]
        vistos = set()
        while fila:
            lib = fila.pop(0)
            nome = lib.replace(' (shim)', '')
            if nome in vistos:
                continue
            vistos.add(nome)
            p = find(nome)
            if not p:
                missing_libs.append(lib)
                continue
            have |= exports(p)
            fila += needed(p)
        falta = sorted(s for s in und - have if s)
        if falta or missing_libs:
            total += len(falta)
            print(f'== {os.path.relpath(blob, vendor)}')
            for lib in missing_libs: print(f'   lib ausente: {lib}')
            for s in falta: print(f'   {s}')
print(f'{total} símbolos sem dono', file=sys.stderr)
