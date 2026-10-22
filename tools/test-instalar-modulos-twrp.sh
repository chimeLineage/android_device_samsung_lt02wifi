#!/bin/bash
# Gate test do tools/instalar-modulos-twrp.sh com um adb falso: o "TWRP" e uma pasta ($T/fs), o
# rotulo SELinux de cada arquivo fica num <arquivo>.ctx ao lado. Confere: arquivo que ja existia
# fica com o rotulo dele e o antigo vai pra copia; arquivo novo leva o rotulo do vizinho; root/
# grava na raiz da imagem do system (o / do tablet), com o rotulo que o arquivo tinha; caminho
# fora de system/ e root/ e recusado antes de tocar em nada; o PROGRESSO ganha a linha. <1 s.
set -euo pipefail
AQUI=$(cd "$(dirname "$0")" && pwd)
S=$AQUI/instalar-modulos-twrp.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
falha() { echo "FALHOU: $*" >&2; exit 1; }

mkdir -p "$T/bin" "$T/out/system/vendor/etc" "$T/out/system/vendor/bin/hw" "$T/host" \
         "$T/fs/mnt/s/system/vendor/etc" "$T/fs/mnt/s/system/vendor/bin/hw" "$T/home/Arquivo/Android/lt02wifi"
# o system do tablet antes
echo velho > "$T/fs/mnt/s/system/vendor/bin/hw/servico"
echo u:object_r:hal_power_default_exec:s0 > "$T/fs/mnt/s/system/vendor/bin/hw/servico.ctx"
echo outro > "$T/fs/mnt/s/system/vendor/etc/a-vizinho.conf"
echo u:object_r:vendor_configs_file:s0 > "$T/fs/mnt/s/system/vendor/etc/a-vizinho.conf.ctx"
echo 'rc velho' > "$T/fs/mnt/s/ueventd.pxa988.rc"
echo u:object_r:rootfs:s0 > "$T/fs/mnt/s/ueventd.pxa988.rc.ctx"
# o out e o host
printf 'novo\n' > "$T/out/system/vendor/bin/hw/servico"; chmod 755 "$T/out/system/vendor/bin/hw/servico"
printf 'politica\n' > "$T/out/system/vendor/etc/politica.conf"
printf 'rc novo\n' > "$T/host/ueventd.pxa988.rc"

# adb -s SERIAL get-state | push SRC /tmp/modulo | pull SRC DST | shell CMD
cat > "$T/bin/adb" <<EOF
#!/bin/bash
T=$T
EOF
cat >> "$T/bin/adb" <<'EOF'
shift 2
case $1 in
    get-state) echo recovery ;;
    push) cp "$2" "$T/modulo" ;;
    pull) cp "$T/fs$2" "$3" ;;
    shell)
        c=${2//\/mnt\/s/$T/fs/mnt/s}; c=${c//\/tmp\/modulo/$T/modulo}
        c=${c//grep -q \" \/mnt\/s \" \/proc\/mounts/true}
        c=${c//grep -q \" $T\/fs\/mnt\/s \" \/proc\/mounts/true}
        bash -c '
            chown() { :; }; sync() { :; }; umount() { :; }; mount() { :; }
            chcon() { echo "$1" > "$2.ctx"; }
            ls() {
                case $1 in
                    -Z|-Zd) echo "$(cat "$2.ctx" 2>/dev/null || echo u:object_r:unlabeled:s0) $2" ;;
                    *) command ls "$@" | grep -v "\.ctx$" ;;
                esac
            }
            '"$c" ;;
    *) echo "adb falso: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/adb"

roda() { PATH=$T/bin:$PATH HOME=$T/home OUT=$T/out bash "$S" "$@"; }
roda "$T/copia" system/vendor/bin/hw/servico system/vendor/etc/politica.conf \
    root/ueventd.pxa988.rc="$T/host/ueventd.pxa988.rc" > "$T/saida" 2>&1 || falha "rodou com erro: $(cat "$T/saida")"

F=$T/fs/mnt/s
[ "$(cat "$F/system/vendor/bin/hw/servico")" = novo ] || falha "existente nao foi trocado"
[ "$(cat "$F/system/vendor/bin/hw/servico.ctx")" = u:object_r:hal_power_default_exec:s0 ] || falha "existente perdeu o rotulo"
[ "$(cat "$T/copia/system_vendor_bin_hw_servico")" = velho ] || falha "sem copia do antigo"
[ "$(cat "$F/system/vendor/etc/politica.conf")" = politica ] || falha "novo nao foi gravado"
[ "$(cat "$F/system/vendor/etc/politica.conf.ctx")" = u:object_r:vendor_configs_file:s0 ] || falha "novo sem o rotulo do vizinho"
[ "$(cat "$F/ueventd.pxa988.rc")" = 'rc novo' ] || falha "root/ nao gravou na raiz da imagem"
[ ! -e "$F/root" ] || falha "root/ virou pasta no system"
[ "$(cat "$F/ueventd.pxa988.rc.ctx")" = u:object_r:rootfs:s0 ] || falha "root/ perdeu o rotulo"
[ "$(cat "$T/copia/root_ueventd.pxa988.rc")" = 'rc velho' ] || falha "sem copia do rc antigo"
grep -q '^root/ueventd.pxa988.rc: ' "$T/copia/antes.txt" || falha "antes.txt sem o rc"
grep -q 'ESCRITA SYSTEM.*root/ueventd.pxa988.rc(' "$T/home/Arquivo/Android/lt02wifi/PROGRESSO-aogo.md" \
    || falha "PROGRESSO sem a linha"

for ruim in vendor/etc/x root/ /etc/x; do
    if roda "$T/copia2" "$ruim=$T/host/ueventd.pxa988.rc" > "$T/saida2" 2>&1; then falha "aceitou $ruim"; fi
    grep -q 'caminho fora do system' "$T/saida2" || falha "$ruim: $(cat "$T/saida2")"
done
[ ! -e "$T/copia2" ] || falha "caminho recusado tocou na copia"
echo "test-instalar-modulos-twrp: ok"
