// Teste de host do power/PowerBoost: sysfs falso num diretorio temporario e relogio na mao.
// uso (pelo tools/test-power-lt02wifi.sh): test-power-lt02wifi <diretorio temporario> <powerboost.conf do device>
#include "PowerBoost.h"

#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <fstream>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

using lt02wifi::PowerBoost;

namespace {

int gFailures = 0;
std::string gDir;

void check(bool ok, const std::string& what) {
    printf("%s %s\n", ok ? "ok   " : "FALHA", what.c_str());
    if (!ok) gFailures++;
}

std::string slurp(const std::string& path) {
    std::ifstream in(path);
    std::stringstream s;
    s << in.rdbuf();
    return s.str();
}

void put(const std::string& path, const std::string& text) {
    std::ofstream(path) << text;
}

// Sysfs falso: os nos da politica de teste, com valores iniciais diferentes dos dois lados
const char* const kNodes[] = {"lock", "cpu1", "cpumin", "gpumin"};

std::string conf(const std::string& body) {
    static int n = 0;
    std::string path = gDir + "/conf" + std::to_string(n++);
    put(path, body);
    return path;
}

std::string goodConf() {
    return conf(
            "# teste\n"
            "no /lock    0      1   # trava do hotplug\n"
            "no /cpu1    -      1\n"
            "no /cpumin  312000 1205000\n"
            "no /gpumin  156000 624000\n"
            "interacao_ms 1000\n"
            "abertura_ms 5000\n");
}

std::string root() { return gDir + "/sys"; }

void resetSys() {
    mkdir(root().c_str(), 0755);
    for (const char* n : kNodes) put(root() + "/" + n, "x");
}

std::string val(const char* node) { return slurp(root() + "/" + node); }

bool isNormal() {
    return val("lock") == "0" && val("cpumin") == "312000" && val("gpumin") == "156000";
}
bool isBoosted() {
    return val("lock") == "1" && val("cpu1") == "1" && val("cpumin") == "1205000" &&
           val("gpumin") == "624000";
}

std::unique_ptr<PowerBoost> loadGood(std::vector<std::pair<std::string, std::string>>* log) {
    resetSys();
    std::string error;
    auto b = PowerBoost::load(goodConf(), root(), true, &error);
    if (!b) {
        check(false, "carregar a politica boa: " + error);
        return nullptr;
    }
    if (log) b->onWrite = [log](const std::string& p, const std::string& v) { log->push_back({p, v}); };
    return b;
}

void testNormalAtStart() {
    std::vector<std::pair<std::string, std::string>> log;
    auto b = loadGood(&log);
    if (!b) return;
    b->restoreNormal();
    check(isNormal() && val("cpu1") == "x", "inicio escreve os normais e pula o no com \"-\"");
    check(log.size() == 3 && log.front().first == "/gpumin" && log.back().first == "/lock",
          "normais na ordem inversa (destrava o hotplug por ultimo)");
}

void testInteraction() {
    std::vector<std::pair<std::string, std::string>> log;
    auto b = loadGood(&log);
    if (!b) return;
    b->restoreNormal();
    log.clear();
    int64_t next = b->hint(PowerBoost::Hint::kInteraction, 0, 10000);
    check(isBoosted() && b->boosted() && next == 11000, "interacao empurra por interacao_ms");
    check(log.size() == 4 && log.front().first == "/lock" && log.back().first == "/gpumin",
          "empurrao na ordem do arquivo (trava o hotplug antes de ligar a cpu1)");
    log.clear();
    next = b->hint(PowerBoost::Hint::kInteraction, 0, 10500);
    check(next == 11500 && log.empty(), "outra interacao estica o prazo sem reescrever");
    next = b->tick(11400);
    check(isBoosted() && next == 11500, "antes do prazo segue empurrado");
    next = b->tick(11500);
    check(isNormal() && !b->boosted() && next == -1, "no prazo volta ao normal");
    next = b->hint(PowerBoost::Hint::kInteraction, 300, 20000);
    check(next == 20300, "dica com duracao usa a duracao dela");
    b->tick(20300);
}

void testLaunch() {
    auto b = loadGood(nullptr);
    if (!b) return;
    b->restoreNormal();
    int64_t next = b->hint(PowerBoost::Hint::kLaunchStart, 0, 1000);
    check(isBoosted() && next == 6000, "abertura empurra ate o teto");
    next = b->hint(PowerBoost::Hint::kInteraction, 0, 1500);
    check(next == 6000, "interacao durante a abertura nao encurta o prazo");
    next = b->hint(PowerBoost::Hint::kLaunchEnd, 0, 2000);
    check(isBoosted() && next == 2500, "fim da abertura com interacao pendente segue ate a interacao");
    next = b->tick(2500);
    check(isNormal() && next == -1, "depois volta ao normal");
    b->hint(PowerBoost::Hint::kLaunchStart, 0, 10000);
    next = b->tick(15000);
    check(isNormal() && next == -1, "abertura sem fim solta no teto");
}

void testScreenOff() {
    auto b = loadGood(nullptr);
    if (!b) return;
    b->restoreNormal();
    b->hint(PowerBoost::Hint::kLaunchStart, 0, 1000);
    b->hint(PowerBoost::Hint::kInteraction, 0, 1000);
    int64_t next = b->setInteractive(false, 1200);
    check(isNormal() && next == -1, "tela apagada solta o empurrao na hora");
    next = b->hint(PowerBoost::Hint::kInteraction, 0, 1300);
    check(isNormal() && next == -1, "com a tela apagada as dicas nao empurram");
    b->setInteractive(true, 1400);
    next = b->hint(PowerBoost::Hint::kInteraction, 0, 1500);
    check(isBoosted() && next == 2500, "tela ligada de novo volta a empurrar");
}

void testSameValueSkipped() {
    std::vector<std::pair<std::string, std::string>> log;
    auto b = loadGood(&log);
    if (!b) return;
    b->restoreNormal();
    // cpu1 ja ligada pelo hotplug, com a quebra de linha que o sysfs devolve; no 3.4 escrever "1"
    // de novo da EINVAL. Um diretorio no lugar do no faria qualquer escrita falhar.
    put(root() + "/cpu1", "1\n");
    log.clear();
    b->hint(PowerBoost::Hint::kInteraction, 0, 1000);
    bool wroteCpu1 = false;
    for (const auto& w : log) wroteCpu1 |= w.first == "/cpu1";
    check(!wroteCpu1 && val("cpu1") == "1\n" && val("lock") == "1" && val("cpumin") == "1205000" &&
                  b->writeFailures() == 0,
          "no que ja tem o valor nao e reescrito (cpu1 ja ligada)");
    b->tick(2000);
}

void testWriteFailure() {
    auto b = loadGood(nullptr);
    if (!b) return;
    b->restoreNormal();
    unlink((root() + "/cpumin").c_str());
    mkdir((root() + "/cpumin").c_str(), 0755);  // um diretorio no lugar do no: open(O_WRONLY) falha
    b->hint(PowerBoost::Hint::kInteraction, 0, 1000);
    check(b->writeFailures() == 1 && val("gpumin") == "624000",
          "escrita que falha conta, vai pro log e nao para as outras");
    rmdir((root() + "/cpumin").c_str());
}

// O no de tela (o inhibited do touch no 6.6): escrito so quando a tela troca, com o "*" resolvido
void testScreenNodes() {
    resetSys();
    mkdir((root() + "/touch").c_str(), 0755);
    mkdir((root() + "/touch/input5").c_str(), 0755);
    put(root() + "/touch/input5/inhibited", "0");
    std::string error;
    auto b = PowerBoost::load(conf("no /lock 0 1\n"
                                   "tela /touch/input*/inhibited 0 1\n"
                                   "interacao_ms 1000\nabertura_ms 5000\n"),
                              root(), true, &error);
    check(b != nullptr, "tela com glob carrega" + (b ? "" : ": " + error));
    if (!b) return;
    std::vector<std::pair<std::string, std::string>> log;
    b->onWrite = [&log](const std::string& p, const std::string& v) { log.push_back({p, v}); };
    const std::string touch = "/touch/input5/inhibited";
    check(b->screenNodeCount() == 1 && b->dump().find("tela " + touch + " 0 1") != std::string::npos,
          "o glob vira o caminho do no que casou");
    b->hint(PowerBoost::Hint::kInteraction, 0, 1000);
    log.clear();
    b->setInteractive(false, 1100);
    check(slurp(root() + touch) == "1" && val("lock") == "0",
          "tela apagada: touch inibido e empurrao solto");
    check(std::count_if(log.begin(), log.end(),
                        [&](const auto& w) { return w.first == touch; }) == 1,
          "o fim do empurrao com a tela apagada nao religa o touch");
    log.clear();
    b->setInteractive(false, 1200);
    check(log.empty(), "apagada de novo nao escreve nada");
    b->setInteractive(true, 1300);
    check(slurp(root() + touch) == "0", "tela ligada: touch de volta");
    b->restoreNormal();
    check(slurp(root() + touch) == "0", "restoreNormal nao mexe no no de tela");
    auto only = PowerBoost::load(conf("tela /touch/input*/inhibited 0 1\n"
                                      "interacao_ms 1000\nabertura_ms 5000\n"),
                                 root(), true, &error);
    check(only != nullptr, "politica so com no de tela vale" + (only ? "" : ": " + error));
}

void expectRefused(const std::string& name, const std::string& body, const std::string& part,
                   bool checkPaths = false) {
    resetSys();
    std::string error;
    auto b = PowerBoost::load(conf(body), root(), checkPaths, &error);
    check(!b && error.find(part) != std::string::npos,
          "recusa " + name + (b ? " (aceitou)" : ": " + error));
}

void testRefusals() {
    const std::string tail = "interacao_ms 1000\nabertura_ms 5000\n";
    expectRefused("diretiva desconhecida", "no /lock 0 1\nboost_ms 9\n" + tail,
                  ":2: diretiva desconhecida: boost_ms");
    expectRefused("no com campos a menos", "no /lock 0\n" + tail, ":1: no pede");
    expectRefused("caminho relativo", "no lock 0 1\n" + tail, "caminho relativo");
    expectRefused("caminho repetido", "no /lock 0 1\nno /lock 0 1\n" + tail, ":2: caminho repetido");
    expectRefused("empurrao com \"-\"", "no /lock 0 -\n" + tail, "so vale no normal");
    expectRefused("ms que nao e numero", "no /lock 0 1\ninteracao_ms mil\nabertura_ms 5000\n",
                  "interacao_ms pede");
    expectRefused("ms zero", "no /lock 0 1\ninteracao_ms 0\nabertura_ms 5000\n", "interacao_ms pede");
    expectRefused("sem abertura_ms", "no /lock 0 1\ninteracao_ms 1000\n", "falta interacao_ms ou abertura_ms");
    expectRefused("sem nos", tail, "nenhum no");
    expectRefused("no que nao existe", "no /naoexiste 0 1\n" + tail, "sem escrita", true);
    expectRefused("glob que nao casa", "tela /nada*/inhibited 0 1\n" + tail, ":1: nenhum no casa");
    mkdir((root() + "/dois").c_str(), 0755);
    put(root() + "/dois/a1", "0");
    put(root() + "/dois/a2", "0");
    expectRefused("glob que casa com dois", "tela /dois/a* 0 1\n" + tail, "2 nos casam");
    expectRefused("tela sem um valor", "tela /lock 0 -\n" + tail, "tela precisa dos dois valores");
    expectRefused("tela com campos a menos", "tela /lock 0\n" + tail, ":1: tela pede");
    std::string error;
    const bool refused = !PowerBoost::load(gDir + "/nao-tem", root(), false, &error);
    check(refused && error.find("nao-tem") != std::string::npos,
          "recusa arquivo que nao existe: " + error);
}

void testDeviceConf(const std::string& path) {
    std::string error;
    auto b = PowerBoost::load(path, "", false, &error);
    check(b != nullptr, "powerboost.conf do device passa no parser" + (b ? "" : ": " + error));
    if (b) {
        check(b->nodeCount() == 5 && b->interactionMs() == 1000 && b->launchMs() == 5000,
              "powerboost.conf do device: 5 nos, 1000 ms, 5000 ms");
    }
}

// A do 6.6 aponta pra /sys de verdade: o glob roda numa raiz falsa com o mesmo caminho
void testDeviceConf66(const std::string& path) {
    const std::string fake = gDir + "/sys66";
    mkdir(fake.c_str(), 0755);
    std::string dir = fake;
    for (const char* part : {"/sys", "/bus", "/i2c", "/devices", "/1-0020", "/input", "/input2"}) {
        dir += part;
        mkdir(dir.c_str(), 0755);
    }
    put(dir + "/inhibited", "0");
    dir = fake;
    for (const char* part : {"/sys", "/devices", "/system", "/cpu", "/cpu0", "/cpufreq"}) {
        dir += part;
        mkdir(dir.c_str(), 0755);
    }
    put(dir + "/scaling_min_freq", "312000");
    std::string error;
    auto b = PowerBoost::load(path, fake, true, &error);
    check(b != nullptr, "powerboost-6.6.conf do device passa no parser" + (b ? "" : ": " + error));
    if (b) {
        check(b->nodeCount() == 1 && b->screenNodeCount() == 1 &&
                  b->dump().find("no /sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq 312000 1205000") !=
                      std::string::npos,
              "powerboost-6.6.conf: o minimo da CPU e o no de tela do touch");
    }
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 4) {
        fprintf(stderr, "uso: %s <dir temporario> <powerboost.conf> <powerboost-6.6.conf>\n", argv[0]);
        return 2;
    }
    gDir = argv[1];
    testNormalAtStart();
    testInteraction();
    testLaunch();
    testScreenOff();
    testSameValueSkipped();
    testWriteFailure();
    testScreenNodes();
    testRefusals();
    testDeviceConf(argv[2]);
    testDeviceConf66(argv[3]);
    printf(gFailures ? "FALHOU (%d)\n" : "PASSOU\n", gFailures);
    return gFailures ? 1 : 0;
}
