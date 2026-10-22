/*
 * android.hardware.power@1.1 do lt02wifi: a frente HIDL do PowerBoost (PowerBoost.h). A 1.1 da o
 * powerHintAsync, que o PowerManagerService do 10 usa quando consegue (oneway: a dica de interacao
 * nao segura o system_server). O servico registra sempre, mesmo com a politica errada: com o IPower
 * no manifest, o IPower::getService() do system_server esperaria por ele. Com a politica errada ele
 * nao empurra nada, diz o erro no log ao subir e no `lshal debug`; o test-tree 6ah valida o arquivo
 * que vai no build.
 */
#define LOG_TAG "android.hardware.power@1.1-service.lt02wifi"

#include <android/hardware/power/1.1/IPower.h>
#include <hidl/HidlTransportSupport.h>
#include <errno.h>
#include <log/log.h>
#include <string.h>
#include <sys/system_properties.h>
#include <unistd.h>

#include <chrono>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>

#include "PowerBoost.h"

using android::sp;
using android::hardware::configureRpcThreadpool;
using android::hardware::hidl_handle;
using android::hardware::hidl_string;
using android::hardware::hidl_vec;
using android::hardware::joinRpcThreadpool;
using android::hardware::Return;
using android::hardware::Void;
using android::hardware::power::V1_0::Feature;
using android::hardware::power::V1_0::PowerHint;
using android::hardware::power::V1_0::Status;
using android::hardware::power::V1_1::IPower;
using lt02wifi::PowerBoost;

namespace {

constexpr char kConf[] = "/vendor/etc/powerboost.conf";
// O kernel 6.6 nao tem os nos do 3.4 (stand-hotplug, galcore, devfreq-ddr): a politica dele
constexpr char kConf66[] = "/vendor/etc/powerboost-6.6.conf";

const char* confPath() {
    char kernel[PROP_VALUE_MAX] = "";
    __system_property_get("ro.boot.lt02_kernel", kernel);
    return strcmp(kernel, "6.6") ? kConf : kConf66;
}

int64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
                   std::chrono::steady_clock::now().time_since_epoch())
            .count();
}

class Power : public IPower {
  public:
    Power(std::unique_ptr<PowerBoost> boost, std::string error)
        : boost_(std::move(boost)), error_(std::move(error)) {
        if (boost_) thread_ = std::thread(&Power::worker, this);
    }

    Return<void> setInteractive(bool interactive) override {
        std::lock_guard<std::mutex> lock(mutex_);
        if (boost_) schedule(boost_->setInteractive(interactive, nowMs()));
        return Void();
    }

    Return<void> powerHint(PowerHint hint, int32_t data) override {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!boost_) return Void();
        switch (hint) {
            case PowerHint::INTERACTION:
                schedule(boost_->hint(PowerBoost::Hint::kInteraction, data, nowMs()));
                break;
            case PowerHint::LAUNCH:
                schedule(boost_->hint(data ? PowerBoost::Hint::kLaunchStart
                                           : PowerBoost::Hint::kLaunchEnd,
                                      0, nowMs()));
                break;
            default:
                break;  // o stock tambem nao fazia nada com as outras dicas da 1.0
        }
        return Void();
    }

    Return<void> powerHintAsync(PowerHint hint, int32_t data) override {
        return powerHint(hint, data);
    }

    Return<void> setFeature(Feature /* feature */, bool /* activate */) override { return Void(); }

    Return<void> getPlatformLowPowerStats(getPlatformLowPowerStats_cb cb) override {
        cb({}, Status::SUCCESS);
        return Void();
    }

    Return<void> getSubsystemLowPowerStats(getSubsystemLowPowerStats_cb cb) override {
        cb({}, Status::SUCCESS);
        return Void();
    }

    Return<void> debug(const hidl_handle& fd, const hidl_vec<hidl_string>& /* args */) override {
        if (fd == nullptr || fd->numFds < 1) return Void();
        std::string text;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            text = boost_ ? boost_->dump() : "politica recusada, sem empurrao: " + error_ + "\n";
        }
        if (::write(fd->data[0], text.data(), text.size()) < 0) {
            ALOGE("debug: escrita no fd falhou: %s", strerror(errno));
        }
        return Void();
    }

  private:
    // Com o mutex: acorda o worker pro prazo novo (-1: nada pendente)
    void schedule(int64_t deadline) {
        deadline_ = deadline;
        cv_.notify_one();
    }

    void worker() {
        std::unique_lock<std::mutex> lock(mutex_);
        for (;;) {
            if (deadline_ < 0) {
                cv_.wait(lock);
                continue;
            }
            const int64_t wait = deadline_ - nowMs();
            if (wait > 0) {
                cv_.wait_for(lock, std::chrono::milliseconds(wait));
                continue;  // o prazo pode ter mudado; reavalia
            }
            deadline_ = boost_->tick(nowMs());
        }
    }

    std::mutex mutex_;
    std::condition_variable cv_;
    int64_t deadline_ = -1;
    std::unique_ptr<PowerBoost> boost_;
    std::string error_;
    std::thread thread_;
};

}  // namespace

int main() {
    std::string error;
    const char* conf = confPath();
    std::unique_ptr<PowerBoost> boost = PowerBoost::load(conf, "", true, &error);
    if (boost) {
        boost->restoreNormal();
        ALOGI("%s: %zu nos, %zu de tela, interacao %d ms, abertura ate %d ms", conf,
              boost->nodeCount(), boost->screenNodeCount(), boost->interactionMs(),
              boost->launchMs());
    } else {
        ALOGE("politica recusada, o HAL sobe sem empurrao: %s", error.c_str());
    }

    configureRpcThreadpool(1, true);
    sp<IPower> power = new Power(std::move(boost), error);
    if (power->registerAsService() != android::OK) {
        ALOGE("nao registrou o IPower");
        return 1;
    }
    joinRpcThreadpool();
    return 1;
}
