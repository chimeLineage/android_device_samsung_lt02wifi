#!/usr/bin/env python3
"""Resume uma rodada do tools/aparelho-medir-desempenho.sh numa linha de CSV.

O diretorio da rodada tem as saidas cruas do tablet:
  launch.txt     linhas "TotalTime: N" do am start -W (abertura a frio)
  gfxinfo.txt    dumpsys gfxinfo do app depois das rolagens
  timestats.txt  dumpsys SurfaceFlinger --timestats -dump das rolagens
  cpu1.txt       amostras de /sys/devices/system/cpu/online ("0" ou "0-1")
  meminfo.txt    /proc/meminfo no fim
Sai com erro (e diz o arquivo e o que faltou) se alguma medida nao esta la: um numero inventado
estragaria a comparacao de antes e depois.

uso: medir_quadros.py <dir da rodada> --pacote com.android.settings [--rotulo X] [--csv saida.csv]
"""
import argparse
import os
import re
import statistics
import sys

COLUNAS = [
    "rotulo", "abertura_fria_ms_mediana", "sf_quadros", "sf_fps_medio", "sf_p2p_p50_ms",
    "sf_p2p_p90_ms", "sf_p2p_p99_ms", "app_quadros", "app_jank_pct", "app_p50_ms", "app_p90_ms",
    "app_p99_ms", "cpu1_ligada_pct", "memlivre_mb", "cache_mb", "swap_total_mb", "swap_usado_mb",
]


class Falta(Exception):
    pass


def ler(rodada, nome):
    caminho = os.path.join(rodada, nome)
    try:
        with open(caminho, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError as e:
        raise Falta(f"{caminho}: {e.strerror}")


def numero(texto, padrao, onde):
    m = re.search(padrao, texto, re.M)
    if not m:
        raise Falta(f"{onde}: sem '{padrao}'")
    return float(m.group(1))


def percentil(histograma, p):
    """histograma: lista de (ms, contagem) em ordem; o menor balde que cobre p% dos quadros"""
    total = sum(c for _, c in histograma)
    if total == 0:
        raise Falta("histograma vazio")
    alvo = total * p / 100.0
    soma = 0
    for ms, c in histograma:
        soma += c
        if soma >= alvo:
            return ms
    return histograma[-1][0]


def histograma(linha):
    return [(int(ms), int(c)) for ms, c in re.findall(r"(\d+)ms=(\d+)", linha)]


def camada_do_pacote(timestats, pacote):
    """O bloco de camada do pacote com mais quadros (a janela que rolou)"""
    blocos = re.split(r"\n(?=layerName = )", timestats)
    melhor = None
    for b in blocos:
        if not b.startswith("layerName = "):
            continue
        if not re.search(rf"^packageName = {re.escape(pacote)}$", b, re.M):
            continue
        quadros = numero(b, r"^totalFrames = (\d+)", "timestats.txt")
        if melhor is None or quadros > melhor[0]:
            melhor = (quadros, b)
    if melhor is None:
        raise Falta(f"timestats.txt: nenhuma camada do pacote {pacote}")
    return melhor[1]


def resumir(rodada, pacote, rotulo):
    launch = [float(v) for v in re.findall(r"^TotalTime: (\d+)", ler(rodada, "launch.txt"), re.M)]
    if not launch:
        raise Falta(f"{rodada}/launch.txt: sem TotalTime")

    camada = camada_do_pacote(ler(rodada, "timestats.txt"), pacote)
    m = re.search(r"^present2present histogram is as below:\n(.*)$", camada, re.M)
    if not m:
        raise Falta("timestats.txt: camada sem present2present")
    p2p = histograma(m.group(1))

    gfx = ler(rodada, "gfxinfo.txt")
    jank = re.search(r"^Janky frames: \d+ \(([\d.]+)%\)", gfx, re.M)
    if not jank:
        raise Falta("gfxinfo.txt: sem 'Janky frames'")

    amostras = [l.strip() for l in ler(rodada, "cpu1.txt").splitlines() if l.strip()]
    if not amostras:
        raise Falta(f"{rodada}/cpu1.txt: sem amostras")
    ligada = sum(1 for a in amostras if a in ("0-1", "0,1", "1"))

    mem = ler(rodada, "meminfo.txt")
    kb = lambda campo: numero(mem, rf"^{campo}:\s+(\d+) kB", "meminfo.txt")
    swap_total = kb("SwapTotal")

    return {
        "rotulo": rotulo,
        "abertura_fria_ms_mediana": statistics.median(launch),
        "sf_quadros": numero(camada, r"^totalFrames = (\d+)", "timestats.txt"),
        "sf_fps_medio": numero(camada, r"^averageFPS = ([\d.]+)", "timestats.txt"),
        "sf_p2p_p50_ms": percentil(p2p, 50),
        "sf_p2p_p90_ms": percentil(p2p, 90),
        "sf_p2p_p99_ms": percentil(p2p, 99),
        "app_quadros": numero(gfx, r"^Total frames rendered: (\d+)", "gfxinfo.txt"),
        "app_jank_pct": float(jank.group(1)),
        "app_p50_ms": numero(gfx, r"^50th percentile: (\d+)ms", "gfxinfo.txt"),
        "app_p90_ms": numero(gfx, r"^90th percentile: (\d+)ms", "gfxinfo.txt"),
        "app_p99_ms": numero(gfx, r"^99th percentile: (\d+)ms", "gfxinfo.txt"),
        "cpu1_ligada_pct": round(100.0 * ligada / len(amostras), 1),
        # O 3.4 nao tem MemAvailable (entrou no 3.14): livre e cache separados
        "memlivre_mb": round(kb("MemFree") / 1024),
        "cache_mb": round(kb("Cached") / 1024),
        "swap_total_mb": round(swap_total / 1024),
        "swap_usado_mb": round((swap_total - kb("SwapFree")) / 1024),
    }


def formatar(v):
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("rodada")
    ap.add_argument("--pacote", required=True)
    ap.add_argument("--rotulo", default="")
    ap.add_argument("--csv")
    a = ap.parse_args()
    try:
        r = resumir(a.rodada, a.pacote, a.rotulo or os.path.basename(a.rodada.rstrip("/")))
    except Falta as e:
        print(f"medir_quadros: {e}", file=sys.stderr)
        return 1
    linha = ",".join(formatar(r[c]) for c in COLUNAS)
    if a.csv:
        novo = not os.path.exists(a.csv)
        with open(a.csv, "a", encoding="utf-8") as f:
            if novo:
                f.write(",".join(COLUNAS) + "\n")
            f.write(linha + "\n")
    for c in COLUNAS:
        print(f"{c:26} {formatar(r[c])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
