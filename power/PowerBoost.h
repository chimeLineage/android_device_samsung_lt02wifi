/*
 * Empurrao de desempenho do lt02wifi: o que o HAL de energia da Marvell fazia no stock
 * (/system/etc/powerpolicy.pxa988.xml: InputEventDefault/Motion e AppLaunch levam o minimo de CPU,
 * GPU e DDR ao maximo e ligam a cpu1), sem o blob. O power.mrvl saiu no 17.1 porque o
 * android.hardware.power@1.0-impl dava delete no modulo estatico dele (test-tree 6v).
 *
 * O nucleo nao sabe de HIDL nem de AIDL: recebe dicas (interacao, inicio e fim de abertura de app,
 * tela ligada ou nao) com o instante em ms e diz quando quer ser chamado de novo. O que escrever e
 * onde vem de um arquivo de politica (powerboost.conf), entao o mesmo nucleo serve ao HIDL do 10
 * (Power.cpp), a um AIDL do 12 em diante e a outro kernel (no 6.6 so muda o arquivo).
 *
 * Politica (uma diretiva por linha, # comenta):
 *   no <caminho absoluto> <normal|-> <empurrao>   escrito na ordem do arquivo ao empurrar e na
 *                                                 ordem inversa ao voltar; "-" nao escreve na volta
 *   tela <caminho absoluto> <ligada> <apagada>    escrito quando a tela liga ou apaga (so na
 *                                                 troca; o fim de um empurrao nao mexe nele)
 *   interacao_ms <n>   quanto dura o empurrao de uma dica de interacao sem duracao
 *   abertura_ms <n>    teto do empurrao de abertura de app, se o fim nao chegar
 * Um caminho pode ter "*" (o numero de um input muda com a ordem do probe): no load ele tem que
 * casar com exatamente um no.
 * Diretiva desconhecida, numero torto, caminho relativo, repetido ou glob que nao casa com um no
 * so: load() recusa com a linha.
 */
#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace lt02wifi {

class PowerBoost {
  public:
    enum class Hint { kInteraction, kLaunchStart, kLaunchEnd };

    // Le a politica. root vai na frente de cada caminho (testes, com um sysfs falso). Com checkPaths,
    // cada no tem que existir e aceitar escrita por este processo; um que nao aceita vai pro erro.
    static std::unique_ptr<PowerBoost> load(const std::string& confPath, const std::string& root,
                                            bool checkPaths, std::string* error);

    // Escreve os valores normais (inicio do servico: um HAL que morreu empurrado nao deixa a CPU
    // presa no maximo)
    void restoreNormal();

    // Cada chamada devolve o instante (ms) em que tick() precisa rodar, ou -1 sem empurrao ativo
    int64_t hint(Hint hint, int32_t durationMs, int64_t nowMs);
    int64_t tick(int64_t nowMs);
    int64_t setInteractive(bool interactive, int64_t nowMs);

    bool boosted() const { return boosted_; }
    unsigned writeFailures() const { return writeFailures_; }
    int32_t interactionMs() const { return interactionMs_; }
    int32_t launchMs() const { return launchMs_; }
    size_t nodeCount() const { return nodes_.size(); }
    size_t screenNodeCount() const { return screenNodes_.size(); }
    std::string dump() const;

    // Testes: cada escrita feita (as que acham o valor ja no no nao contam), com o caminho sem a raiz
    std::function<void(const std::string& path, const std::string& value)> onWrite;

  private:
    struct Node {
        std::string path;
        std::string normal;  // vazio: nao escreve na volta
        std::string boost;
    };
    struct ScreenNode {
        std::string path;
        std::string on;
        std::string off;
    };

    PowerBoost() = default;
    int64_t update(int64_t nowMs);
    void write(const std::string& path, const std::string& value);

    std::string root_;
    std::vector<Node> nodes_;
    std::vector<ScreenNode> screenNodes_;
    int32_t interactionMs_ = -1;
    int32_t launchMs_ = -1;

    bool interactive_ = true;
    bool boosted_ = false;
    bool launching_ = false;
    int64_t interactionUntil_ = 0;
    int64_t launchUntil_ = 0;
    unsigned writeFailures_ = 0;
    unsigned boosts_ = 0;
};

}  // namespace lt02wifi
