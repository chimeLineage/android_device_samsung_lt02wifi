/*
 * toque: um gesto de um dedo no touch do tablet, escrito direto no evdev (multitouch protocolo B, como o
 * Zinitix manda), sem o app_process do `input swipe`, que sobe a runtime Java a cada gesto e disputa a
 * CPU com o que se quer medir (8,5% de linker no perfil da cortina de 24/10).
 *
 * Desce o dedo em (x1, y1), anda em linha reta ate (x2, y2) em <ms> milissegundos, um ponto a cada 8 ms,
 * e levanta. Coordenadas do touch: 0-599 x 0-1023 no Zinitix do SM-T210.
 *
 * uso: toque <evdev> <x1> <y1> <x2> <y2> <ms>   (o touch do tablet e /dev/input/event1)
 * Sai 0; 1 se o evdev nao abre ou uma escrita falha; 2 com argumento errado.
 * tools/test-toque.sh compila o mesmo fonte no host e confere os eventos num arquivo.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define PASSO_MS 8

static int fd;

static void ev(int type, int code, int value) {
    struct input_event e;
    memset(&e, 0, sizeof(e));
    e.type = type;
    e.code = code;
    e.value = value;
    if (write(fd, &e, sizeof(e)) != (ssize_t)sizeof(e)) {
        fprintf(stderr, "toque: escrita no evdev falhou: %s\n", strerror(errno));
        exit(1);
    }
}

static void ponto(int x, int y) {
    ev(EV_ABS, ABS_MT_POSITION_X, x);
    ev(EV_ABS, ABS_MT_POSITION_Y, y);
    ev(EV_ABS, ABS_X, x);
    ev(EV_ABS, ABS_Y, y);
    ev(EV_SYN, SYN_REPORT, 0);
}

static int numero(const char* s, int max) {
    char* fim;
    errno = 0;
    long v = strtol(s, &fim, 10);
    if (errno || *s == '\0' || *fim != '\0' || v < 0 || v > max) {
        fprintf(stderr, "toque: '%s' nao e um inteiro de 0 a %d\n", s, max);
        exit(2);
    }
    return (int)v;
}

int main(int argc, char** argv) {
    if (argc != 7) {
        fprintf(stderr, "uso: toque <evdev> <x1> <y1> <x2> <y2> <ms>\n");
        return 2;
    }
    int x1 = numero(argv[2], 65535), y1 = numero(argv[3], 65535);
    int x2 = numero(argv[4], 65535), y2 = numero(argv[5], 65535);
    int ms = numero(argv[6], 60000);
    fd = open(argv[1], O_WRONLY | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "toque: %s: %s\n", argv[1], strerror(errno));
        return 1;
    }

    ev(EV_ABS, ABS_MT_SLOT, 0);
    ev(EV_ABS, ABS_MT_TRACKING_ID, getpid() & 0xffff);
    ev(EV_ABS, ABS_MT_TOUCH_MAJOR, 10);
    ev(EV_KEY, BTN_TOUCH, 1);
    ponto(x1, y1);
    int n = ms / PASSO_MS;
    struct timespec passo = {0, PASSO_MS * 1000000L};
    for (int i = 1; i <= n; i++) {
        nanosleep(&passo, NULL);
        ponto(x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n);
    }
    ev(EV_ABS, ABS_MT_TRACKING_ID, -1);
    ev(EV_KEY, BTN_TOUCH, 0);
    ev(EV_SYN, SYN_REPORT, 0);
    return 0;
}
