#!/bin/bash
# Gate test do tools/medir_fases.py: tres quadros montados a mao (Flags 0) e um com Flags 1 que nao conta,
# as fases com os valores que dao, e a recusa sem cabecalho e com um quadro so. <1s.
set -u
DEV=$(cd "$(dirname "$0")/.." && pwd)
R=$DEV/tools/medir_fases.py
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
# colunas: Flags,IntendedVsync,Vsync,OldestInputEvent,NewestInputEvent,HandleInputStart,AnimationStart,
# PerformTraversalsStart,DrawStart,SyncQueued,SyncStart,IssueDrawCommandsStart,SwapBuffers,FrameCompleted,
# DequeueBufferDuration,QueueBufferDuration (em ns; os quadros andam de 16,7 ms em 16,7 ms)
q() {  # q <flags> <vsync ms> <ui ms> <espera ms> <gl ms> <dequeue ms>: um quadro
    awk -v f="$1" -v v="$2" -v u="$3" -v e="$4" -v g="$5" -v d="$6" 'BEGIN{
        V=v*1e6; H=V+1e6; S=H+u*1e6; SS=S+e*1e6; I=SS+0.5e6; W=I+g*1e6; F=W+1e6;
        printf "%d,%d,%d,0,0,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,500000,\n", f,V,V,H,H,H,H,S,SS,I,W,F,d*1e6 }'
}
{
    echo 'Flags,IntendedVsync,Vsync,OldestInputEvent,NewestInputEvent,HandleInputStart,AnimationStart,PerformTraversalsStart,DrawStart,SyncQueued,SyncStart,IssueDrawCommandsStart,SwapBuffers,FrameCompleted,DequeueBufferDuration,QueueBufferDuration,'
    q 0 1000 1 10 12 8; q 0 1016.7 1 14 16 10; q 0 1033.4 2 20 30 20; q 1 1050.1 50 50 50 50
} > "$T/f"
saida=$(python3 -I "$R" "$T/f")
confere "ui" "$(echo "$saida" | grep '^ui ')" "ui 1.0 2.0"
confere "espera do RenderThread" "$(echo "$saida" | grep '^espera_rt ')" "espera_rt 14.0 20.0"
confere "gl" "$(echo "$saida" | grep '^gl ')" "gl 16.0 30.0"
confere "dequeue" "$(echo "$saida" | grep '^dequeue ')" "dequeue 10.0 20.0"
confere "intervalo" "$(echo "$saida" | grep '^intervalo ')" "intervalo 16.7 16.7"
grep -v '^Flags' "$T/f" > "$T/s"; python3 -I "$R" "$T/s" > /dev/null 2>&1; confere "sem cabecalho sai com 2" "$?" 2
head -2 "$T/f" > "$T/u"; python3 -I "$R" "$T/u" > /dev/null 2>&1; confere "um quadro so sai com 2" "$?" 2
[ "$falhas" = 0 ] && echo "test-medir-fases: ok" || { echo "test-medir-fases: $falhas falhas"; exit 1; }
