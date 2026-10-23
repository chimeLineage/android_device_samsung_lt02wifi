#!/usr/bin/env python3
"""Onde vai o tempo de cada quadro de um app, pelo `dumpsys gfxinfo <pacote> framestats` (Android 10).

Le os quadros com Flags 0 e imprime a mediana e o p90, em ms, de cada fase:
  total          IntendedVsync -> FrameCompleted
  atraso_ui      IntendedVsync -> HandleInputStart (o UI thread ainda preso no quadro anterior)
  ui             HandleInputStart -> SyncQueued (input, animacao, layout, gravar o desenho)
  espera_rt      SyncQueued -> SyncStart (o RenderThread ocupado)
  sync           SyncStart -> IssueDrawCommandsStart (texturas, imagens)
  gl             IssueDrawCommandsStart -> SwapBuffers (comandos GL, com o dequeue do buffer)
  swap           SwapBuffers -> FrameCompleted
  dequeue        DequeueBufferDuration (esperando buffer livre do SurfaceFlinger)
  intervalo      entre IntendedVsync seguidos (16,7 = 60 fps)
Uma linha por fase: "<fase> <p50> <p90>". Sai com 2 sem quadros validos.

uso: medir_fases.py <framestats.txt>
"""
import statistics
import sys

FASES = (('total', 'IntendedVsync', 'FrameCompleted'),
         ('atraso_ui', 'IntendedVsync', 'HandleInputStart'),
         ('ui', 'HandleInputStart', 'SyncQueued'),
         ('espera_rt', 'SyncQueued', 'SyncStart'),
         ('sync', 'SyncStart', 'IssueDrawCommandsStart'),
         ('gl', 'IssueDrawCommandsStart', 'SwapBuffers'),
         ('swap', 'SwapBuffers', 'FrameCompleted'))


def p50_p90(xs):
    xs = sorted(xs)
    return statistics.median(xs), xs[int(len(xs) * 0.9)]


def main():
    if len(sys.argv) != 2:
        print(__doc__.split('\n\n')[-1], file=sys.stderr)
        return 2
    linhas = open(sys.argv[1], errors='replace').read().splitlines()
    cab = next((ln.rstrip(',').split(',') for ln in linhas if ln.startswith('Flags,')), None)
    if not cab:
        print('PARE: sem o cabecalho "Flags," do framestats', file=sys.stderr)
        return 2
    quadros = []
    for ln in linhas:
        v = ln.rstrip(',').split(',')
        if ln[:1].isdigit() and len(v) == len(cab):
            q = dict(zip(cab, map(int, v)))
            if q['Flags'] == 0:
                quadros.append(q)
    if len(quadros) < 2:
        print('PARE: menos de 2 quadros validos', file=sys.stderr)
        return 2
    for nome, a, b in FASES:
        p50, p90 = p50_p90([(q[b] - q[a]) / 1e6 for q in quadros])
        print(f'{nome} {p50:.1f} {p90:.1f}')
    p50, p90 = p50_p90([q['DequeueBufferDuration'] / 1e6 for q in quadros])
    print(f'dequeue {p50:.1f} {p90:.1f}')
    p50, p90 = p50_p90([(quadros[i + 1]['IntendedVsync'] - quadros[i]['IntendedVsync']) / 1e6
                        for i in range(len(quadros) - 1)])
    print(f'intervalo {p50:.1f} {p90:.1f}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
