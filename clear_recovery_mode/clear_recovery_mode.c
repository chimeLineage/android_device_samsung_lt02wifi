/*
 * clear_recovery_mode: faz o que o "exec clear_recovery_mode" do init stock faz.
 *
 * O bootloader do SM-T210 zera o valid_boot (PARAM+0x7f0010) quando atende um
 * pedido de recovery por software, e dai em diante so boota o recovery ate
 * alguem gravar 1 de novo. O recovery stock gravava; o TWRP nao grava. Este
 * programa grava o 1 e limpa o "reco" que o kernel deixa no RTC_BR0, menos quando
 * o bootguard do kernel (CONFIG_LT02_BOOTGUARD) esta armado: ai o "reco" e dele, e e o
 * que leva um panic do boot pro TWRP; o kernel devolve o valor antigo no desarme.
 *
 * Com --arm-twrp DIR ele tambem deixa DIR/recovery/openrecoveryscript, que o
 * TWRP roda ao subir: o script chama este programa e termina num comando
 * desconhecido, porque um script sem erro faz o TWRP reiniciar pro sistema.
 * Com --watch ele fica rearmando, porque o RecoverySystem.handleAftermath()
 * apaga o /cache/recovery a cada BOOT_COMPLETED.
 *
 * Roda no Android (kernel 6.6, com --mem none: la o RTC_BR0 e do bootguard, que o devolve no desarme) e no
 * TWRP (kernel 3.4, pelo openrecoveryscript: sem bootguard, limpa o "reco" pelo /dev/mem).
 *
 * uso: clear_recovery_mode [-n] [--param ARQ] [--mem ARQ|none] [--bootguard ARQ]
 *                          [--arm-twrp DIR [--watch]]
 * --param: a PARAM (padrao o primeiro de PARAM_PATHS que existe).
 * --bootguard: o parametro armed do bootguard (padrao BOOTGUARD_DEFAULT); ausente = desarmado.
 * saida: 0 ok, 1 erro de E/S, 2 uso, 4 valid_boot com valor inesperado
 */
#define _FILE_OFFSET_BITS 64
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

/* Onde a PARAM aparece: o ueventd do 10 cria /dev/block/by-name pelo androidboot.boot_devices (Android no
 * kernel 6.6); o TWRP (kernel 3.4) tem o nome de plataforma do sdhci-pxav3. Testa nessa ordem; ate 25/10 so
 * havia o do 3.4 e o Android do 6.6 nunca devolvia o valid_boot. tools/test-clear-recovery-mode.sh troca a
 * lista com -DPARAM_PATHS. */
#ifndef PARAM_PATHS
#define PARAM_PATHS "/dev/block/by-name/PARAM", "/dev/block/platform/sdhci-pxav3.2/by-name/PARAM"
#endif
static const char *const param_paths[] = {PARAM_PATHS};
#define N_PARAM_PATHS (sizeof param_paths / sizeof *param_paths)
#define PARAM_STRUCT_OFF 0x7f0000
#define PARAM_STRUCT_LEN 124
#define VALID_BOOT 0x10

#define RTC_BASE 0xd4010000ULL
#define RTC_BR0 0x14
#define RECO 0x7265636fu /* "reco" */
#define BOOTGUARD_DEFAULT "/sys/module/lt02_bootguard/parameters/armed"

/* O cmd do ORS roda pelo shell (popen). No 10 a particao system traz a raiz: o binario fica em
 * /system/system/bin com o TWRP montando a particao em /system, ou em /system_root/system/bin se
 * ele reconhece o system-as-root; ate o 9, em /system/bin. Sem achar, falha com aviso no log. */
static const char ors_script[] =
    "print lt02wifi: devolvendo o valid_boot\n"
    "mount system\n"
    "cmd for b in /system/bin /system/system/bin /system_root/system/bin; do "
    "[ -x $b/clear_recovery_mode ] && exec $b/clear_recovery_mode; done; "
    "echo lt02wifi: clear_recovery_mode nao achado; exit 1\n"
    "unmount system\n"
    "print lt02wifi: o erro a seguir e de proposito, deixa o TWRP aberto\n"
    "fica_no_twrp\n";

static int dry_run;

/* Vai pro stdout e pro kmsg, que sobrevive no last_kmsg do proximo boot. */
static void say(const char *fmt, ...) {
    char line[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    printf("clear_recovery_mode: %s\n", line);
    int k = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (k >= 0) {
        dprintf(k, "<6>clear_recovery_mode: %s\n", line);
        close(k);
    }
}

/* O primeiro caminho da lista que existe, ou NULL com a lista inteira no log */
static const char *find_param(void) {
    for (size_t i = 0; i < N_PARAM_PATHS; i++)
        if (access(param_paths[i], F_OK) == 0) return param_paths[i];
    char lista[512] = "";
    for (size_t i = 0; i < N_PARAM_PATHS; i++)
        snprintf(lista + strlen(lista), sizeof lista - strlen(lista), "%s%s", i ? ", " : "", param_paths[i]);
    say("PARAM nao achada em %s", lista);
    return NULL;
}

static int fix_param(const char *path) {
    unsigned char buf[PARAM_STRUCT_LEN];
    int fd = open(path, (dry_run ? O_RDONLY : O_RDWR) | O_CLOEXEC);
    if (fd < 0) {
        say("abrir %s: %s", path, strerror(errno));
        return 1;
    }
    int rc = 1;
    if (pread(fd, buf, sizeof buf, PARAM_STRUCT_OFF) != (ssize_t)sizeof buf) {
        say("ler PARAM: %s", strerror(errno));
        goto out;
    }
    if (buf[VALID_BOOT] == 1) {
        say("valid_boot ja e 1");
        rc = 0;
        goto out;
    }
    if (buf[VALID_BOOT] != 0) {
        say("valid_boot=%u inesperado, nao mexo", buf[VALID_BOOT]);
        rc = 4;
        goto out;
    }
    if (dry_run) {
        say("valid_boot=0 (-n: nao gravei)");
        rc = 0;
        goto out;
    }
    buf[VALID_BOOT] = 1;
    if (pwrite(fd, buf, sizeof buf, PARAM_STRUCT_OFF) != (ssize_t)sizeof buf || fsync(fd) < 0) {
        say("gravar PARAM: %s", strerror(errno));
        goto out;
    }
    if (pread(fd, buf, sizeof buf, PARAM_STRUCT_OFF) != (ssize_t)sizeof buf || buf[VALID_BOOT] != 1) {
        say("valid_boot nao ficou em 1");
        goto out;
    }
    say("valid_boot 0 -> 1");
    rc = 0;
out:
    close(fd);
    return rc;
}

/* 1 armado, 0 desarmado ou sem bootguard (arquivo ausente: TWRP, kernel antigo), -1 erro. */
static int bootguard_armed(const char *path) {
    char v[4] = "";
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        if (errno == ENOENT) return 0;
        say("abrir %s: %s", path, strerror(errno));
        return -1;
    }
    ssize_t n = read(fd, v, sizeof v - 1);
    close(fd);
    if (n < 1 || (v[0] != '0' && v[0] != '1')) {
        say("ler %s: %s", path, n < 0 ? strerror(errno) : "valor inesperado");
        return -1;
    }
    return v[0] == '1';
}

static int fix_rtc(const char *path, const char *bootguard) {
    int fd = open(path, (dry_run ? O_RDONLY : O_RDWR) | O_SYNC | O_CLOEXEC);
    if (fd < 0) {
        say("abrir %s: %s", path, strerror(errno));
        return 1;
    }
    int prot = dry_run ? PROT_READ : PROT_READ | PROT_WRITE;
    volatile uint32_t *rtc = mmap(NULL, 0x1000, prot, MAP_SHARED, fd, (off_t)RTC_BASE);
    close(fd);
    if (rtc == MAP_FAILED) {
        say("mmap do RTC: %s", strerror(errno));
        return 1;
    }
    volatile uint32_t *br0 = rtc + RTC_BR0 / 4;
    int rc = 0;
    int armado = *br0 == RECO ? bootguard_armed(bootguard) : 0;
    if (*br0 != RECO) {
        say("RTC_BR0=0x%08x, nada a fazer", *br0);
    } else if (armado) {
        if (armado < 0) rc = 1;
        say("RTC_BR0=reco %s, fica", armado > 0 ? "do bootguard armado" : "e o bootguard nao deu pra ler");
    } else if (dry_run) {
        say("RTC_BR0=reco (-n: nao gravei)");
    } else {
        *br0 = 0;
        rc = *br0 == 0 ? 0 : 1;
        say("RTC_BR0 reco -> 0x%08x", *br0);
    }
    munmap((void *)rtc, 0x1000);
    return rc;
}

static int arm_twrp(const char *dir) {
    char rdir[256], tmp[300], dst[300];
    snprintf(rdir, sizeof rdir, "%s/recovery", dir);
    snprintf(tmp, sizeof tmp, "%s/openrecoveryscript.tmp", rdir);
    snprintf(dst, sizeof dst, "%s/openrecoveryscript", rdir);
    if (dry_run) {
        say("-n: nao armei %s", dst);
        return 0;
    }
    if (mkdir(rdir, 0770) < 0 && errno != EEXIST) {
        say("criar %s: %s", rdir, strerror(errno));
        return 1;
    }
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0640);
    if (fd < 0) {
        say("criar %s: %s", tmp, strerror(errno));
        return 1;
    }
    ssize_t n = write(fd, ors_script, sizeof ors_script - 1);
    int ok = n == (ssize_t)(sizeof ors_script - 1) && fsync(fd) == 0;
    close(fd);
    if (!ok || rename(tmp, dst) < 0) {
        say("gravar %s: %s", dst, strerror(errno));
        unlink(tmp);
        return 1;
    }
    say("TWRP armado em %s", dst);
    return 0;
}

/* Rearma sempre que o script some; o watch entra antes de conferir, pra nao
 * perder um unlink entre a conferencia e o read. */
static int watch_twrp(const char *dir) {
    char rdir[256], dst[300];
    snprintf(rdir, sizeof rdir, "%s/recovery", dir);
    snprintf(dst, sizeof dst, "%s/openrecoveryscript", rdir);
    for (;;) {
        int fd = inotify_init1(IN_CLOEXEC);
        if (fd < 0) {
            say("inotify: %s", strerror(errno));
            return 1;
        }
        if (inotify_add_watch(fd, rdir, IN_DELETE | IN_MOVED_FROM | IN_DELETE_SELF | IN_MOVE_SELF) < 0) {
            close(fd);
            arm_twrp(dir); /* recria o diretorio */
            sleep(5);
            continue;
        }
        if (access(dst, F_OK) != 0) arm_twrp(dir);
        char ev[sizeof(struct inotify_event) + 256] __attribute__((aligned(8)));
        int sumiu = 0;
        while (!sumiu) {
            ssize_t n = read(fd, ev, sizeof ev);
            if (n <= 0) {
                if (n < 0 && errno == EINTR) continue;
                break;
            }
            for (char *p = ev; p < ev + n;) {
                struct inotify_event *e = (struct inotify_event *)p;
                if (e->mask & (IN_DELETE_SELF | IN_MOVE_SELF | IN_IGNORED)) sumiu = 1;
                if (e->len && !strcmp(e->name, "openrecoveryscript")) sumiu = 1;
                p += sizeof *e + e->len;
            }
        }
        close(fd);
        if (sumiu) {
            say("openrecoveryscript apagado, rearmando");
        } else {
            say("read do inotify: %s", strerror(errno));
            sleep(1);
        }
    }
}

int main(int argc, char **argv) {
    const char *param = NULL, *mem = "/dev/mem", *twrp_dir = NULL, *bootguard = BOOTGUARD_DEFAULT;
    int watch = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-n")) {
            dry_run = 1;
        } else if (!strcmp(argv[i], "--watch")) {
            watch = 1;
        } else if (!strcmp(argv[i], "--param") && i + 1 < argc) {
            param = argv[++i];
        } else if (!strcmp(argv[i], "--mem") && i + 1 < argc) {
            mem = argv[++i];
        } else if (!strcmp(argv[i], "--bootguard") && i + 1 < argc) {
            bootguard = argv[++i];
        } else if (!strcmp(argv[i], "--arm-twrp") && i + 1 < argc) {
            twrp_dir = argv[++i];
        } else {
            fprintf(stderr, "uso: %s [-n] [--param ARQ] [--mem ARQ|none] [--bootguard ARQ] [--arm-twrp DIR [--watch]]\n",
                    argv[0]);
            return 2;
        }
    }
    if (watch && (!twrp_dir || dry_run)) {
        fprintf(stderr, "--watch precisa de --arm-twrp e nao combina com -n\n");
        return 2;
    }
    if (!param) param = find_param();
    int rc = param ? fix_param(param) : 1;
    if (strcmp(mem, "none") != 0) {
        int r = fix_rtc(mem, bootguard);
        if (!rc) rc = r;
    }
    if (twrp_dir) {
        int r = arm_twrp(twrp_dir);
        if (!rc) rc = r;
    }
    if (watch) return watch_twrp(twrp_dir);
    return rc;
}
