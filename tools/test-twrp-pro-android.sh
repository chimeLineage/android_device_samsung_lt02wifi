#!/bin/bash
# Gate test do tools/twrp-pro-android.sh com um adb falso, que guarda o estado do tablet numa pasta: o
# TWRP com o valid_boot em 0 vai pro Android depois do limpa-param; fora do TWRP o script recusa; com o
# PARAM diferente do backup ele para sem reiniciar; e um reboot que volta pro TWRP (que tambem responde
# sys.boot_completed=1) nao passa por boot fechado. ~10 s (o caso do TWRP espera ESPERA_S=6).
set -u
AQUI=$(cd "$(dirname "$0")" && pwd)
S=$AQUI/twrp-pro-android.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falhas=0
confere() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FALHA $1: '$2', esperado '$3'"; falhas=$((falhas + 1)); fi; }
L=$T/home/Arquivo/Android/lt02wifi
mkdir -p "$T/bin" "$L/boot3/ferramentas" "$L/backup-stock/particoes"
echo limpa > "$L/boot3/ferramentas/limpa-param"
echo "boa  PARAM.img" > "$L/backup-stock/particoes/SHA256SUMS"
# estado: recovery|device; param: o sha do PARAM; volta: para onde o reboot leva; conserta: 1 se o
# limpa-param poe o PARAM igual ao backup
cat > "$T/bin/adb" <<EOF
#!/bin/bash
E=$T
EOF
cat >> "$T/bin/adb" <<'EOF'
shift 2
case $1 in
    get-state) cat "$E/estado" ;;
    push) echo "$3" >> "$E/pushes" ;;
    reboot) echo reboot >> "$E/reboots"; cp "$E/volta" "$E/estado" ;;
    shell)
        st=$(cat "$E/estado")
        case $2 in
            'chmod 755 /data/local/tmp/limpa-param') ;;
            'sha256sum /dev/block/mmcblk0p7') echo "$(cat "$E/param")  /dev/block/mmcblk0p7" ;;
            /data/local/tmp/limpa-param)
                echo "valid_boot antes=0  valid_boot depois=1"
                [ "$(cat "$E/conserta")" = 1 ] && echo boa > "$E/param" ;;
            'getprop sys.boot_completed') echo 1 ;;
            'getprop ro.boot.lt02_kernel') [ "$st" = device ] && echo 6.6 ;;
            'uname -r') echo 6.6.143-lt02wifi+ ;;
            *) echo "adb falso: shell $2" >&2; exit 1 ;;
        esac ;;
    *) echo "adb falso: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/adb"
caso() {  # caso <estado> <param> <volta> <conserta>
    echo "$1" > "$T/estado"; echo "$2" > "$T/param"; echo "$3" > "$T/volta"; echo "$4" > "$T/conserta"
    rm -f "$T/reboots" "$T/pushes"
    PATH=$T/bin:$PATH HOME=$T/home ESPERA_S=6 bash "$S" > "$T/saida" 2>&1
}

caso recovery ruim device 1; rc=$?
confere "TWRP -> Android sai 0" "$rc" 0
confere "o Android no ar e dito" "$(grep -c '^Android no ar: kernel 6.6' "$T/saida")" 1
confere "a escrita no PARAM vai pro PROGRESSO" "$(grep -c 'ESCRITA PARAM.*(igual ao backup)' "$L/PROGRESSO-aogo.md")" 1

caso device boa device 1; rc=$?
confere "fora do TWRP sai 2" "$rc" 2
confere "fora do TWRP nao reinicia nem empurra nada" "$(cat "$T/reboots" "$T/pushes" 2>/dev/null | wc -l)" 0

caso recovery ruim device 0; rc=$?
confere "PARAM diferente do backup sai 1" "$rc" 1
confere "PARAM diferente do backup nao reinicia" "$(cat "$T/reboots" 2>/dev/null | wc -l)" 0

caso recovery ruim recovery 1; rc=$?
confere "reboot que volta pro TWRP sai 1" "$rc" 1
confere "e diz que o boot nao fechou" "$(grep -c 'nao fechou o boot' "$T/saida")" 1

[ "$falhas" = 0 ] && echo "test-twrp-pro-android: ok" || { echo "test-twrp-pro-android: $falhas falhas"; exit 1; }
