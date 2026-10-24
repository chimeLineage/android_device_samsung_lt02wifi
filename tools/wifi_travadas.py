#!/usr/bin/env python3
"""Conta as travadas do firmware do SD8787 num dmesg do kernel 6.6 do tablet.

Quando o firmware para de responder um comando, o mwifiex loga
"mwifiex_cmd_timeout_func: Timeout cmd id = 0x.., act = 0x.." com ps_mode e
ps_state logo depois, e reseta o cartao (mwifiex/cmdevt.c): cada linha dessas
e uma travada. Conta so as linhas com o tempo do kernel acima de t0 (o inicio
de uma rodada do tools/aparelho-wifi-estresse.sh) e diz qual firmware estava
carregado no inicio e no fim ("MWIFIEX VERSION: mwifiex 1.0 (14.66.35.p47)"),
pra uma rodada nunca ser atribuida ao firmware errado. Conta tambem as
associacoes ("info: trying to associate"), pra saber se a rodada reassociou de
verdade. Sem t0 conta tudo, e o firmware do inicio fica "-".

uso: wifi_travadas.py <dmesg.txt> [t0]
Imprime uma linha key=value:
  travadas=N comandos=0xce,0x24 ps_mode=1,1 firmware_inicio=X firmware_fim=Y associacoes=N
Sai 2 com uso errado ou arquivo que nao e dmesg (nenhuma linha com tempo).
"""
import re
import sys

LINHA = re.compile(r'^\[\s*(\d+\.\d+)\]\s(.*)$')
TIMEOUT = re.compile(r'mwifiex_cmd_timeout_func: Timeout cmd id = (0x[0-9a-f]+)')
PS = re.compile(r'mwifiex_sdio .*: ps_mode=(\d+) ps_state=(\d+)')
VERSAO = re.compile(r'MWIFIEX VERSION: mwifiex [\d.]+ \(([^)]+)\)')
ASSOCIA = re.compile(r'mwifiex_sdio .*: info: trying to associate to bssid')


def conta(texto, t0):
    r = {'travadas': 0, 'comandos': [], 'ps_mode': [],
         'firmware_inicio': '-', 'firmware_fim': '-', 'associacoes': 0}
    com_tempo = 0
    for linha in texto.splitlines():
        m = LINHA.match(linha)
        if not m:
            continue
        com_tempo += 1
        t, msg = float(m.group(1)), m.group(2)
        v = VERSAO.search(msg)
        if v:
            if t <= t0:
                r['firmware_inicio'] = v.group(1)
            r['firmware_fim'] = v.group(1)
        if t <= t0:
            continue
        if ASSOCIA.search(msg):
            r['associacoes'] += 1
            continue
        c = TIMEOUT.search(msg)
        if c:
            r['travadas'] += 1
            r['comandos'].append(c.group(1))
            continue
        p = PS.search(msg)
        # o ps_mode logado logo depois de cada timeout (mwifiex_cmd_timeout_func)
        if p and len(r['ps_mode']) < r['travadas']:
            r['ps_mode'].append(p.group(1))
    if not com_tempo:
        return None
    return r


def main():
    if len(sys.argv) not in (2, 3):
        print(__doc__.strip().split('\n\n')[2], file=sys.stderr)
        return 2
    t0 = float(sys.argv[2]) if len(sys.argv) == 3 else -1.0
    with open(sys.argv[1], errors='replace') as f:
        r = conta(f.read(), t0)
    if r is None:
        print(f'{sys.argv[1]}: nenhuma linha de dmesg com tempo', file=sys.stderr)
        return 2
    print(f"travadas={r['travadas']} comandos={','.join(r['comandos']) or '-'} "
          f"ps_mode={','.join(r['ps_mode']) or '-'} "
          f"firmware_inicio={r['firmware_inicio']} firmware_fim={r['firmware_fim']} "
          f"associacoes={r['associacoes']}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
