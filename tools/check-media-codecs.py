#!/usr/bin/env python3
"""Confere um media_codecs.xml contra as regras do MediaCodecList do Android 7.

O parser do N para no primeiro erro e, com initCheck != OK, o getLocalInstance()
devolve NULL: nenhum decoder casa com mime nenhum. Os erros que derrubam a lista:
nome de codec repetido sem update="true", update="true" em codec que nao existe,
atributo desconhecido no <MediaCodec> e <Include> de arquivo que nao existe.

uso: check-media-codecs.py <media_codecs.xml> [diretorio dos includes]
"""
import os, sys
import xml.etree.ElementTree as ET

ATTRS = {'name', 'type', 'update'}

def walk(path, incdir, seen, errors):
    root = ET.parse(path).getroot()
    for el in root.iter():
        if el.tag == 'Include':
            inc = os.path.join(incdir, el.get('href', ''))
            if not os.path.isfile(inc):
                errors.append(f'{os.path.basename(path)}: Include de {el.get("href")} que nao existe')
            else:
                walk(inc, incdir, seen, errors)
        elif el.tag == 'MediaCodec':
            extra = set(el.attrib) - ATTRS
            if extra:
                errors.append(f'{el.get("name")}: atributo desconhecido {sorted(extra)}')
            name, update = el.get('name'), el.get('update') in ('true', '1')
            if name is None:
                errors.append('MediaCodec sem name')
            elif update and name not in seen:
                errors.append(f'{name}: update="true" sem codec anterior')
            elif not update and name in seen:
                errors.append(f'{name}: nome repetido sem update="true"')
            seen.add(name)

def main():
    path = sys.argv[1]
    incdir = sys.argv[2] if len(sys.argv) > 2 else os.path.dirname(path)
    errors, seen = [], set()
    walk(path, incdir, seen, errors)
    for e in errors:
        print(e)
    print(f'{len(seen)} codecs, {len(errors)} erro(s)')
    return 1 if errors else 0

if __name__ == '__main__':
    sys.exit(main())
