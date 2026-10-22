#define LOG_TAG "lt02wifi-power"

#include "PowerBoost.h"

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include <algorithm>
#include <fstream>
#include <set>
#include <sstream>

#ifdef __ANDROID__
#include <log/log.h>
#else
#define ALOGE(...) (fprintf(stderr, "E " LOG_TAG ": " __VA_ARGS__), fputc('\n', stderr))
#define ALOGI(...) (fprintf(stderr, "I " LOG_TAG ": " __VA_ARGS__), fputc('\n', stderr))
#endif

namespace lt02wifi {

namespace {

bool parseMs(const std::string& text, int32_t* out) {
    if (text.empty() || text.size() > 7 ||
        !std::all_of(text.begin(), text.end(), [](char c) { return c >= '0' && c <= '9'; })) {
        return false;
    }
    *out = std::stoi(text);
    return *out > 0;
}

// O caminho da politica com o "*" resolvido: exatamente um no casa (sem "*", ele mesmo)
bool resolve(const std::string& root, const std::string& path, std::string* out, std::string* why) {
    if (path.find('*') == std::string::npos) {
        *out = path;
        return true;
    }
    glob_t g;
    const int ret = glob((root + path).c_str(), 0, nullptr, &g);
    const size_t n = ret == 0 ? g.gl_pathc : 0;
    if (n == 1) *out = std::string(g.gl_pathv[0]).substr(root.size());
    if (ret == 0) globfree(&g);
    if (n == 1) return true;
    *why = n == 0 ? "nenhum no casa com " + path
                  : std::to_string(n) + " nos casam com " + path + " (tem que ser um)";
    return false;
}

}  // namespace

std::unique_ptr<PowerBoost> PowerBoost::load(const std::string& confPath, const std::string& root,
                                             bool checkPaths, std::string* error) {
    std::ifstream in(confPath);
    if (!in) {
        *error = confPath + ": " + strerror(errno);
        return nullptr;
    }
    std::unique_ptr<PowerBoost> boost(new PowerBoost());
    boost->root_ = root;
    std::set<std::string> seen;
    std::string line;
    for (int n = 1; std::getline(in, line); n++) {
        line = line.substr(0, line.find('#'));
        std::istringstream words(line);
        std::vector<std::string> w;
        for (std::string s; words >> s;) w.push_back(s);
        if (w.empty()) continue;
        const std::string where = confPath + ":" + std::to_string(n) + ": ";
        if (w[0] == "no" || w[0] == "tela") {
            if (w.size() != 4) {
                *error = where + (w[0] == "no" ? "no pede <caminho> <normal|-> <empurrao>"
                                               : "tela pede <caminho> <ligada> <apagada>");
                return nullptr;
            }
            if (w[1][0] != '/') {
                *error = where + "caminho relativo: " + w[1];
                return nullptr;
            }
            std::string path, why;
            if (!resolve(root, w[1], &path, &why)) {
                *error = where + why;
                return nullptr;
            }
            if (!seen.insert(path).second) {
                *error = where + "caminho repetido: " + path;
                return nullptr;
            }
            if (w[0] == "no" && w[3] == "-") {
                *error = where + "o empurrao precisa de um valor (\"-\" so vale no normal)";
                return nullptr;
            }
            if (w[0] == "tela" && (w[2] == "-" || w[3] == "-")) {
                *error = where + "tela precisa dos dois valores";
                return nullptr;
            }
            if (checkPaths && access((root + path).c_str(), W_OK) != 0) {
                *error = where + root + path + " sem escrita: " + strerror(errno);
                return nullptr;
            }
            if (w[0] == "no")
                boost->nodes_.push_back({path, w[2] == "-" ? "" : w[2], w[3]});
            else
                boost->screenNodes_.push_back({path, w[2], w[3]});
        } else if (w[0] == "interacao_ms" || w[0] == "abertura_ms") {
            int32_t* out = w[0] == "interacao_ms" ? &boost->interactionMs_ : &boost->launchMs_;
            if (w.size() != 2 || !parseMs(w[1], out)) {
                *error = where + w[0] + " pede um inteiro positivo de ms";
                return nullptr;
            }
        } else {
            *error = where + "diretiva desconhecida: " + w[0];
            return nullptr;
        }
    }
    if (boost->nodes_.empty() && boost->screenNodes_.empty()) {
        *error = confPath + ": nenhum no";
        return nullptr;
    }
    if (boost->interactionMs_ < 0 || boost->launchMs_ < 0) {
        *error = confPath + ": falta interacao_ms ou abertura_ms";
        return nullptr;
    }
    return boost;
}

// O valor atual do no, sem espacos nem quebra de linha; vazio se nao der pra ler
static std::string current(const std::string& path) {
    char buf[64];
    int fd = TEMP_FAILURE_RETRY(open(path.c_str(), O_RDONLY | O_CLOEXEC));
    if (fd < 0) return "";
    ssize_t n = TEMP_FAILURE_RETRY(read(fd, buf, sizeof(buf) - 1));
    close(fd);
    std::string s(buf, n > 0 ? n : 0);
    while (!s.empty() && isspace(static_cast<unsigned char>(s.back()))) s.pop_back();
    return s;
}

void PowerBoost::write(const std::string& nodePath, const std::string& value) {
    const std::string path = root_ + nodePath;
    // Valor que ja esta la nao se reescreve: no 3.4 o "1" num cpu1/online ja ligado da EINVAL
    // (_cpu_up), e o stand-hotplug costuma ter ligado a cpu1 pela carga antes da dica chegar
    if (current(path) == value) return;
    // O_TRUNC como o ">" do shell: o sysfs aceita, e um no falso de teste nao guarda sobra
    int fd = TEMP_FAILURE_RETRY(open(path.c_str(), O_WRONLY | O_TRUNC | O_CLOEXEC));
    if (fd < 0 || TEMP_FAILURE_RETRY(::write(fd, value.data(), value.size())) !=
                          static_cast<ssize_t>(value.size())) {
        ALOGE("escrita de '%s' em %s falhou: %s", value.c_str(), path.c_str(), strerror(errno));
        writeFailures_++;
    }
    if (fd >= 0) close(fd);
    if (onWrite) onWrite(nodePath, value);
}

void PowerBoost::restoreNormal() {
    for (auto it = nodes_.rbegin(); it != nodes_.rend(); ++it) {
        if (!it->normal.empty()) write(it->path, it->normal);
    }
    boosted_ = false;
}

int64_t PowerBoost::update(int64_t nowMs) {
    if (launching_ && nowMs >= launchUntil_) {
        ALOGI("abertura de app sem fim em %d ms: empurrao solto pelo teto", launchMs_);
        launching_ = false;
    }
    const bool want = launching_ || nowMs < interactionUntil_;
    if (want && !boosted_) {
        for (const auto& node : nodes_) write(node.path, node.boost);
        boosted_ = true;
        boosts_++;
    } else if (!want && boosted_) {
        restoreNormal();
    }
    if (!boosted_) return -1;
    return launching_ ? launchUntil_ : interactionUntil_;
}

int64_t PowerBoost::hint(Hint hint, int32_t durationMs, int64_t nowMs) {
    switch (hint) {
        case Hint::kInteraction:
            if (interactive_) {
                const int32_t ms = durationMs > 0 ? durationMs : interactionMs_;
                interactionUntil_ = std::max(interactionUntil_, nowMs + ms);
            }
            break;
        case Hint::kLaunchStart:
            if (interactive_) {
                launching_ = true;
                launchUntil_ = nowMs + launchMs_;
            }
            break;
        case Hint::kLaunchEnd:
            launching_ = false;
            break;
    }
    return update(nowMs);
}

int64_t PowerBoost::tick(int64_t nowMs) {
    return update(nowMs);
}

int64_t PowerBoost::setInteractive(bool interactive, int64_t nowMs) {
    if (interactive != interactive_) {
        for (const auto& node : screenNodes_) write(node.path, interactive ? node.on : node.off);
    }
    interactive_ = interactive;
    if (!interactive) {
        // Tela apagada: nada de empurrao, nem o que estava em andamento
        launching_ = false;
        interactionUntil_ = 0;
    }
    return update(nowMs);
}

std::string PowerBoost::dump() const {
    std::ostringstream out;
    out << "empurrado: " << (boosted_ ? "sim" : "nao") << ", tela " << (interactive_ ? "ligada" : "apagada")
        << ", abertura " << (launching_ ? "em andamento" : "nao") << "\n"
        << "empurroes: " << boosts_ << ", escritas que falharam: " << writeFailures_ << "\n"
        << "interacao_ms " << interactionMs_ << ", abertura_ms " << launchMs_ << "\n";
    for (const auto& node : nodes_) {
        out << "no " << node.path << " " << (node.normal.empty() ? "-" : node.normal) << " "
            << node.boost << "\n";
    }
    for (const auto& node : screenNodes_) {
        out << "tela " << node.path << " " << node.on << " " << node.off << "\n";
    }
    return out.str();
}

}  // namespace lt02wifi
