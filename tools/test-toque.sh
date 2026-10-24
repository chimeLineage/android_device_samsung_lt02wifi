#!/bin/bash
# Gate test do tools/toque/toque.c: compila o fonte no host e grava os eventos num arquivo no lugar do
# evdev. Confere o dedo descendo (slot 0, tracking id, BTN_TOUCH 1) no primeiro ponto, um ponto por passo
# de 8 ms com o ultimo no destino, o dedo subindo (tracking id -1, BTN_TOUCH 0) e um SYN por ponto; e as
# recusas: argumento que nao e numero, numero de argumentos errado, evdev que nao abre. <1 s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
cc -O2 -Wall -Wextra -Werror -o "$T/toque" "$DEV/tools/toque/toque.c" || { echo "FALHA compila"; exit 1; }

: > "$T/ev"
"$T/toque" "$T/ev" 300 15 300 800 40; confere "gesto sai com 0" "$?" 0
saida=$(python3 -I - "$T/ev" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
fmt = 'llHHi'  # struct input_event do host: timeval, type, code, value
n = struct.calcsize(fmt)
evs = [struct.unpack(fmt, d[i:i + n])[2:] for i in range(0, len(d), n)]
EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
BTN_TOUCH, SLOT, TID, MAJ, MTX, MTY = 0x14a, 0x2f, 0x39, 0x30, 0x35, 0x36
pts, x, y = [], None, None
for t, c, v in evs:
    if (t, c) == (EV_ABS, MTX): x = v
    if (t, c) == (EV_ABS, MTY): y = v
    if t == EV_SYN: pts.append((x, y))
print('inicio', evs[0] == (EV_ABS, SLOT, 0) and evs[1][:2] == (EV_ABS, TID) and evs[1][2] >= 0
      and (EV_KEY, BTN_TOUCH, 1) in evs[:4])
print('pontos', len(pts) - 1, pts[0], pts[-2])
print('fim', evs[-3:] == [(EV_ABS, TID, -1), (EV_KEY, BTN_TOUCH, 0), (EV_SYN, 0, 0)])
PY
)
confere "dedo desce no slot 0 com tracking id e BTN_TOUCH" "$(echo "$saida" | sed -n 's/^inicio //p')" True
confere "1 ponto inicial + 5 passos de 8 ms em 40 ms, do (300, 15) ao (300, 800)" \
    "$(echo "$saida" | sed -n 's/^pontos //p')" "6 (300, 15) (300, 800)"
confere "dedo sobe com tracking id -1, BTN_TOUCH 0 e SYN" "$(echo "$saida" | sed -n 's/^fim //p')" True
"$T/toque" "$T/ev" 300 x 300 800 40 2> /dev/null; confere "coordenada que nao e numero sai com 2" "$?" 2
"$T/toque" "$T/ev" 300 15 2> /dev/null; confere "argumentos a menos sai com 2" "$?" 2
"$T/toque" "$T/nao/existe" 1 1 1 1 0 2> /dev/null; confere "evdev que nao abre sai com 1" "$?" 1
[ "$falhas" = 0 ] && echo "test-toque: ok" || { echo "test-toque: $falhas falhas"; exit 1; }
