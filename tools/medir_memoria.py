#!/usr/bin/env python3
"""Resumo de uma rodada do tools/aparelho-medir-memoria.sh, numa linha de CSV:

  rotulo,low_ram,heapgrowthlimit,memavail_antes_mb,memavail_depois_mb,swap_usado_mb,pswpout,mortes,
  launcher_morreu,apps,vivos_volta2,frio_p50_ms,quente_p50_ms

  memavail_*      MemAvailable antes da carga e depois dela (de volta na tela inicial); vazio no kernel
                  3.4, que nao tem o campo (entrou no 3.14)
  swap_usado_mb   SwapTotal - SwapFree no fim
  pswpout         paginas mandadas pro swap durante a carga (vmstat)
  mortes          processos mortos por falta de memoria durante a carga: as linhas "lowmemorykiller: Kill"
                  do lmkd (kernel 6.6) no logcat gravado na rodada (linhas "log ..."), depois do marcador
                  "AO55MEM : inicio <id>" (o id sai da linha "fim <id>"); mais o que andou o lmkcount do
                  lowmemorykiller do kernel 3.4 (o lmkd la so passa o minfree pro kernel) e o oom_kill do
                  vmstat (OOM killer, 6.6). Sai com 2 se o marcador nao esta no log
  launcher_morreu,apps,vivos_volta2,frio_p50_ms,quente_p50_ms

  memavail_*      MemAvailable antes da carga e depois dela (de volta na tela inicial); vazio no kernel
                  3.4, que nao tem o campo (entrou no 3.14)
  swap_usado_mb   SwapTotal - SwapFree no fim
  pswpout         paginas mandadas pro swap durante a carga (vmstat)
  mortes          processos mortos por falta de memoria depois do marcador "AO55MEM : inicio <id>" da
                  rodada (o id sai da linha "fim <id>"), nas linhas "log ..." (logcat main + kernel, na
                  ordem do tempo): "lowmemorykiller: Kill" do lmkd (kernel 6.6), "send sigkill to" do
                  lowmemorykiller do kernel 3.4 (o lmkd la so passa o minfree pro kernel) e "Out of
                  memory: Kill(ed) process" do OOM killer. Sai com 2 se o buffer kernel do logd comeca
                  depois do marcador (linha "kernel_inicio"): as mortes do kernel estariam incompletas
  launcher_morreu 1 se o pid do launcher mudou (ou sumiu) durante a carga
  apps            apps que abriram na primeira volta (os ausentes nao contam)
  vivos_volta2    dos que abriram, quantos ainda estavam vivos na segunda volta (HOT ou WARM)
  frio_p50_ms     mediana do TotalTime da primeira volta
  quente_p50_ms   mediana do TotalTime dos vivos na segunda volta (vazio se nenhum)

uso: medir_memoria.py <saida.txt> <rotulo> | medir_memoria.py --cabecalho
Sai com 2 em uso errado ou saida sem a linha "fim".
"""
import re
import statistics
import sys

CAMPOS = ('rotulo,low_ram,heapgrowthlimit,memavail_antes_mb,memavail_depois_mb,swap_usado_mb,pswpout,'
          'mortes,launcher_morreu,apps,vivos_volta2,frio_p50_ms,quente_p50_ms')


def main():
    if sys.argv[1:] == ['--cabecalho']:
        print(CAMPOS)
        return
    if len(sys.argv) != 3:
        print(__doc__.split('\n\n')[-1], file=sys.stderr)
        sys.exit(2)
    linhas = open(sys.argv[1], errors='replace').read().splitlines()
    if not any(ln.startswith('fim ') for ln in linhas):
        print('PARE: a saida nao tem a linha "fim"', file=sys.stderr)
        sys.exit(2)
    mem = {}
    props = {}
    apps = []
    launcher = {}
    rid = next(ln.split()[1] for ln in linhas if ln.startswith('fim ') and len(ln.split()) > 1)
    marcador = re.compile(r'AO55MEM\s*:\s*inicio ' + re.escape(rid) + r'$')
    depois_do_marcador = False
    mortes = 0
    for ln in linhas:
        if ln.startswith('log '):
            if marcador.search(ln):
                depois_do_marcador = True
            elif depois_do_marcador and re.search(r'lowmemorykiller\s*:\s*Kill ', ln):
                mortes += 1
            continue
        c = ln.split()
        if not c:
            continue
        if c[0] in ('antes', 'depois') and len(c) >= 3:
            mem[(c[0], c[1].rstrip(':'))] = int(c[2])
        elif c[0] == 'props':
            props = dict(kv.split('=', 1) for kv in c[1:] if '=' in kv)
        elif c[0] == 'app' and len(c) == 5:
            apps.append((c[1], c[2], c[3], int(c[4])))
        elif c[0] in ('launcher_antes', 'launcher_depois'):
            launcher[c[0]] = c[1] if len(c) > 1 else ''
    if not depois_do_marcador:
        print(f'PARE: o marcador "AO55MEM : inicio {rid}" nao esta no log: mortes do lmkd nao contadas',
              file=sys.stderr)
        sys.exit(2)
    for contador in ('lmkcount', 'oom_kill'):
        if ('antes', contador) in mem and ('depois', contador) in mem:
            mortes += mem[('depois', contador)] - mem[('antes', contador)]
    abriu = {a[0] for a in apps if a[1] == '1' and a[2] != 'ausente'}
    frio = [a[3] for a in apps if a[1] == '1' and a[0] in abriu]
    vivos = [a[3] for a in apps if a[1] == '2' and a[0] in abriu and a[2] in ('HOT', 'WARM')]
    morreu = int(not launcher.get('launcher_antes') or launcher.get('launcher_antes') != launcher.get('launcher_depois'))
    mb = lambda k: str(mem[k] // 1024) if k in mem else ''
    swap = ''
    if ('depois', 'SwapTotal') in mem and ('depois', 'SwapFree') in mem:
        swap = str((mem[('depois', 'SwapTotal')] - mem[('depois', 'SwapFree')]) // 1024)
    pswpout = ''
    if ('antes', 'pswpout') in mem and ('depois', 'pswpout') in mem:
        pswpout = str(mem[('depois', 'pswpout')] - mem[('antes', 'pswpout')])
    print(','.join([sys.argv[2], props.get('low_ram', ''), props.get('heapgrowthlimit', ''),
                    mb(('antes', 'MemAvailable')), mb(('depois', 'MemAvailable')), swap, pswpout, str(mortes),
                    str(morreu), str(len(abriu)), str(len(vivos)),
                    str(int(statistics.median(frio))) if frio else '',
                    str(int(statistics.median(vivos))) if vivos else '']))


if __name__ == '__main__':
    main()
