#!/bin/bash
# Gate test do __ffs_data_got_strings do kernel (drivers/usb/gadget/f_fs.c): extrai a funcao
# do fonte de verdade, compila no host com AddressSanitizer e da as strings que o adbd do 8.1
# escreve no ep0 ("ADB Interface", en-US). A versao do lt02 liberava a tabela logo depois de
# montar (kfree(d)) e o bind do USB caia no stringtabs[0] (build #9, 19/10: panic com 18,85 s).
# Confere tambem o if (lang) do functionfs_bind (stringtabs NULL quando nao ha strings) e, no
# android.c, que o enable_store chama os hooks enable/disable das funcoes como o AOSP android-3.4:
# sem eles o ffs nao segura o gadget ate o adbd abrir, e "adb" antes do adbd faz o bind com
# ffs_data NULL (panic em ffs_function_bind_config, build #15, 19/10).
# uso: tools/test-ffs-strings.sh [f_fs.c [android.c]]   (padrao: os do kernel da arvore)
DEV=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$DEV/../../.." && pwd)
FFS=${1:-$ROOT/kernel/samsung/lt02/drivers/usb/gadget/f_fs.c}
AND=${2:-$(dirname "$FFS")/android.c}
mkdir -p "$ROOT/out" && T=$(mktemp -d "$ROOT/out/lt02wifi-tests.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
falhas=0
ok()    { echo "ok    $1"; }
falha() { echo "FALHA $1"; falhas=$((falhas+1)); }

awk '/^static int __ffs_data_got_strings\(/{s=1} s{print} s && /^}$/{exit}' "$FFS" > "$T/funcao.c"
[ -s "$T/funcao.c" ] || { echo "FALHA __ffs_data_got_strings nao achado em $FFS"; exit 1; }
cat > "$T/teste.c" <<'EOF'
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32;
#define unlikely(x) (x)
#define likely(x) (x)
#define ENTER() do { } while (0)
#define GFP_KERNEL 0
#define ENOMEM 12
#define EINVAL 22
#define FUNCTIONFS_STRINGS_MAGIC 2
static void *kmalloc(size_t n, int f) { (void)f; return malloc(n); }
static void kfree(const void *p) { free((void *)p); }
static u32 get_unaligned_le32(const void *p) { const u8 *b = p; return b[0] | b[1] << 8 | b[2] << 16 | (u32)b[3] << 24; }
static u16 get_unaligned_le16(const void *p) { const u8 *b = p; return b[0] | b[1] << 8; }
struct usb_string { u8 id; const char *s; };
struct usb_gadget_strings { u16 language; struct usb_string *strings; };
struct ffs_data { unsigned short strings_count; struct usb_gadget_strings **stringtabs; const void *raw_strings; };
#include "funcao.c"
int main(void) {
    /* O que o adbd escreve: magic, tamanho, 1 string, 1 lingua, 0x0409, "ADB Interface" */
    static const char nome[] = "ADB Interface";
    size_t len = 16 + 2 + sizeof nome;
    unsigned char *d = malloc(len);
    u32 cab[4] = { FUNCTIONFS_STRINGS_MAGIC, (u32)len, 1, 1 };
    for (int i = 0; i < 4; i++)
        for (int b = 0; b < 4; b++) d[4 * i + b] = cab[i] >> (8 * b);
    d[16] = 0x09; d[17] = 0x04;
    memcpy(d + 18, nome, sizeof nome);
    struct ffs_data ffs = { .strings_count = 1 };
    int r = __ffs_data_got_strings(&ffs, (char *)d, len);
    if (r) { printf("retorno %d\n", r); return 1; }
    /* O que o functionfs_bind e o __ffs_func_bind_do_nums leem depois */
    struct usb_gadget_strings *t = ffs.stringtabs ? ffs.stringtabs[0] : NULL;
    if (!t || t->language != 0x0409 || !t->strings || strcmp(t->strings[0].s, nome) || t->strings[1].s
        || ffs.stringtabs[1]) { printf("tabela errada\n"); return 1; }
    free(ffs.stringtabs);
    free(d);
    printf("tabela ok\n");
    return 0;
}
EOF
if ! gcc -std=gnu11 -g -O0 -w -fsanitize=address -fno-omit-frame-pointer -o "$T/teste" "$T/teste.c" 2> "$T/cc.txt"; then
    echo "FALHA compilar: $(head -3 "$T/cc.txt")"; exit 1
fi
if ASAN_OPTIONS=detect_leaks=0 "$T/teste" > "$T/saida.txt" 2>&1 && grep -qx 'tabela ok' "$T/saida.txt"; then
    ok "strings do adbd: tabela inteira, sem use-after-free"
else
    falha "strings do adbd: $(grep -m1 -E 'ERROR: AddressSanitizer: [a-z-]+|retorno|tabela errada' "$T/saida.txt" | sed 's/^==[0-9]*==//')"
fi

# functionfs_bind: sem strings o ffs->stringtabs e NULL; o laco tem que estar dentro do if (lang)
awk '/^static int functionfs_bind\(/{s=1} s{print} s && /^}$/{exit}' "$FFS" | tr -d '\t' | paste -sd' ' \
    | grep -q 'lang = ffs->stringtabs; if (lang) { for (; \*lang; ++lang)' \
    && ok "functionfs_bind confere stringtabs NULL" || falha "functionfs_bind sem o if (lang) em volta do laco"

# android.c: enable_store chama f->enable antes do android_enable e f->disable depois do android_disable
corpo=$(awk '/^static ssize_t enable_store\(/{s=1} s{print} s && /^}$/{exit}' "$AND" | tr -d '\t' | paste -sd' ')
echo "$corpo" | grep -q 'f->enable(f); } android_enable(dev);' \
    && echo "$corpo" | grep -q 'android_disable(dev); list_for_each_entry(f, &dev->enabled_functions, enabled_list) { if (f->disable) f->disable(f);' \
    && ok "enable_store chama os hooks enable/disable (ffs segura o gadget ate o adbd)" \
    || falha "enable_store sem os hooks f->enable/f->disable em volta do android_enable/disable"

[ $falhas -eq 0 ] && echo PASSOU || { echo "$falhas falha(s)"; exit 1; }
