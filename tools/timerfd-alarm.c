/*
 * Roda no tablet (tools/aparelho-timerfd-alarm.sh): timerfd com os relogios de alarme, que o
 * AlarmManagerService do 8.1 exige no boot ("kernel does not support timerfd_create() with
 * alarm timers", build #12b). Sem o backport de 6cffe00f/11ffa9d6 no kernel 3.4, o
 * timerfd_create da EINVAL. Confere create, settime relativo e absoluto, gettime antes de
 * disparar, ticks acumulados no read (forward + restart) e o intervalo seguindo depois do read.
 * Antes, cria os seis timerfds que o AlarmManagerService cria no boot
 * (com_android_server_AlarmManagerService.cpp, android_alarm_to_clockid e o CLOCK_REALTIME com
 * TFD_TIMER_CANCEL_ON_SET); o CLOCK_BOOTTIME pede o 4a2378a9 (build #14, 19/10).
 * Saida: uma linha ok/FALHA por caso e PASSOU no fim; codigo 1 se falhou.
 */
#include <errno.h>
#include <poll.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

#define MS 1000000L

static int falhas;

static void falha(const char *caso, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    printf("FALHA %s: ", caso);
    vprintf(fmt, ap);
    printf("\n");
    va_end(ap);
    falhas++;
}

static void caso(clockid_t alarme, clockid_t base, int absoluto, const char *nome) {
    int fd = timerfd_create(alarme, TFD_CLOEXEC);
    if (fd < 0) {
        falha(nome, "timerfd_create: %s", strerror(errno));
        return;
    }
    struct itimerspec its = {{0, 20 * MS}, {0, 50 * MS}};  /* 50 ms, depois a cada 20 ms */
    if (absoluto) {
        struct timespec agora;
        clock_gettime(base, &agora);
        its.it_value.tv_sec = agora.tv_sec;
        its.it_value.tv_nsec = agora.tv_nsec + 50 * MS;
        if (its.it_value.tv_nsec >= 1000 * MS) {
            its.it_value.tv_sec++;
            its.it_value.tv_nsec -= 1000 * MS;
        }
    }
    if (timerfd_settime(fd, absoluto ? TFD_TIMER_ABSTIME : 0, &its, NULL) < 0) {
        falha(nome, "timerfd_settime: %s", strerror(errno));
        close(fd);
        return;
    }
    struct itimerspec cur;
    timerfd_gettime(fd, &cur);
    long resta = cur.it_value.tv_sec * 1000 * MS + cur.it_value.tv_nsec;
    if (resta <= 0 || resta > 50 * MS || cur.it_interval.tv_nsec != 20 * MS) {
        falha(nome, "gettime antes de disparar: resta %ld ns, intervalo %ld ns", resta,
              cur.it_interval.tv_nsec);
        close(fd);
        return;
    }
    usleep(130 * 1000);  /* 50 ms + 4 intervalos */
    uint64_t ticks = 0;
    if (read(fd, &ticks, sizeof(ticks)) != sizeof(ticks) || ticks < 3 || ticks > 8) {
        falha(nome, "read depois de 130 ms: %llu ticks (esperado 3 a 8)", (unsigned long long)ticks);
        close(fd);
        return;
    }
    struct pollfd p = {fd, POLLIN, 0};
    uint64_t mais = 0;
    if (poll(&p, 1, 200) != 1 || read(fd, &mais, sizeof(mais)) != sizeof(mais) || mais < 1) {
        falha(nome, "intervalo nao seguiu depois do read (%llu ticks)", (unsigned long long)mais);
        close(fd);
        return;
    }
    close(fd);
    printf("ok    %s (%llu ticks, depois %llu)\n", nome, (unsigned long long)ticks,
           (unsigned long long)mais);
}

/* O que o AlarmManagerService do 8.1 faz no init: um timerfd por relogio e o settime do
 * CLOCK_REALTIME com TFD_TIMER_CANCEL_ON_SET (detecta mudanca de hora) */
static void alarm_manager(void) {
    static const struct { clockid_t id; const char *nome; } relogios[] = {
        {CLOCK_REALTIME_ALARM, "REALTIME_ALARM"}, {CLOCK_REALTIME, "REALTIME"},
        {CLOCK_BOOTTIME_ALARM, "BOOTTIME_ALARM"}, {CLOCK_BOOTTIME, "BOOTTIME"},
        {CLOCK_MONOTONIC, "MONOTONIC"},
    };
    char erros[256] = "";
    for (unsigned i = 0; i < sizeof(relogios) / sizeof(relogios[0]); i++) {
        int fd = timerfd_create(relogios[i].id, 0);
        if (fd < 0) {
            snprintf(erros + strlen(erros), sizeof(erros) - strlen(erros), " %s: %s;",
                     relogios[i].nome, strerror(errno));
            continue;
        }
        close(fd);
    }
    int fd = timerfd_create(CLOCK_REALTIME, 0);
    struct itimerspec longe = {{0, 0}, {0x7fffffff, 0}};
    if (fd < 0 || timerfd_settime(fd, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &longe, NULL) < 0)
        snprintf(erros + strlen(erros), sizeof(erros) - strlen(erros), " CANCEL_ON_SET: %s;",
                 strerror(errno));
    if (fd >= 0) close(fd);
    if (erros[0])
        falha("os timerfds do AlarmManagerService", "%s", erros);
    else
        printf("ok    os timerfds do AlarmManagerService (5 relogios e o CANCEL_ON_SET)\n");
}

int main(void) {
    alarm_manager();
    caso(CLOCK_BOOTTIME_ALARM, CLOCK_BOOTTIME, 0, "BOOTTIME_ALARM relativo");
    caso(CLOCK_BOOTTIME_ALARM, CLOCK_BOOTTIME, 1, "BOOTTIME_ALARM absoluto");
    caso(CLOCK_REALTIME_ALARM, CLOCK_REALTIME, 0, "REALTIME_ALARM relativo");
    caso(CLOCK_REALTIME_ALARM, CLOCK_REALTIME, 1, "REALTIME_ALARM absoluto");
    if (falhas) {
        printf("%d falha(s)\n", falhas);
        return 1;
    }
    printf("PASSOU\n");
    return 0;
}
