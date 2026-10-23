#!/bin/bash
# Prova no tablet que o system_server aloca buffer de grafico sem cair (patch 0002 do minigbm, 23/10).
# O defeito so aparece quando o processo importa um buffer (o lado do mapper inicia o modulo sem o alloc
# device) antes da primeira alocacao: a alocacao caia num SIGSEGV em 0x40 no Gralloc0Keeper::alloc e o
# Android reiniciava. Receita: abre a Calculadora e volta pra tela inicial (o snapshot dela vai pro
# disco) e reinicia; no boot novo abre o Settings e volta (o snapshot real dele vem do SurfaceFlinger e
# o system_server importa o buffer) e abre os recentes: a miniatura da Calculadora sai do disco virando
# bitmap de hardware (TaskSnapshotLoader.loadTask -> HardwareBitmapUploader), a primeira alocacao do
# system_server, depois da importacao. Confere que o pid dele nao mudou e que ele criou o allocator
# ("allocator 3.x is not supported" do pid dele, a linha que o GraphicBufferAllocator solta ao nascer).
# uso: tools/aparelho-alocacao-system_server.sh   (ANDROID_SERIAL, padrao 4100dca096e1a000)
# Sai com 0 se alocou e seguiu vivo, 1 se o system_server morreu, 2 se o caminho nao rodou ou sem tablet.
set -u
export ANDROID_SERIAL=${ANDROID_SERIAL:-4100dca096e1a000}
sh_() { timeout 60 adb shell "$1" | tr -d '\r'; }
reinicia() {  # ate outro boot_id responder com o boot fechado (o adb cai e volta no meio)
    local id fim
    id=$(sh_ 'cat /proc/sys/kernel/random/boot_id')
    timeout 20 adb reboot
    fim=$(( $(date +%s) + 300 ))
    while [ "$(date +%s)" -lt "$fim" ]; do
        sleep 5
        [ "$(timeout 10 adb shell 'cat /proc/sys/kernel/random/boot_id; getprop sys.boot_completed' 2>/dev/null | tr -d '\r' | paste -sd' ')" != "$id 1" ] || continue
        [ "$(timeout 10 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] || continue
        sleep 20
        return 0
    done
    return 1
}
[ "$(sh_ 'getprop ro.product.device')" = lt02wifi ] || { echo "PARE: o adb nao ve o lt02wifi" >&2; exit 2; }
sh_ 'input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard; sleep 1; am start -W -n com.android.calculator2/.Calculator > /dev/null; sleep 3; input keyevent KEYCODE_HOME; sleep 3' > /dev/null
reinicia || { echo "PARE: o tablet nao voltou do reboot" >&2; exit 2; }
antes=$(sh_ 'pidof system_server')
[ -n "$antes" ] || { echo "PARE: sem system_server" >&2; exit 2; }
sh_ 'input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard; sleep 1; am start -W -n com.android.settings/.Settings > /dev/null; sleep 3; input keyevent KEYCODE_HOME; sleep 3; input keyevent KEYCODE_APP_SWITCH; sleep 6; input keyevent KEYCODE_HOME; sleep 2' > /dev/null
depois=$(sh_ 'pidof system_server')
alocou=$(sh_ "logcat -d -b all | grep -c ' $antes .*allocator 3.x is not supported'")
if [ "$depois" != "$antes" ]; then echo "FALHA: o system_server morreu ($antes -> ${depois:-nenhum})"; exit 1; fi
if [ "$alocou" = 0 ]; then echo "INCONCLUSIVO: o system_server $antes nao alocou (o caminho nao rodou)"; exit 2; fi
echo "ok: o system_server $antes alocou e seguiu vivo"
