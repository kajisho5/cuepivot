#include "ATEMBridge.h"

#ifndef CUEPIVOT_ATEM
bool cp_has_sdk() { return false; }
CPSession *cp_connect(const char *, uint32_t *) { return nullptr; }
int cp_next(CPSession *, CPSample *) { return -1; }
void cp_close(CPSession *) {}
#else
#include <CoreFoundation/CoreFoundation.h>
#include <BMDSwitcherAPI.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <memory>
#include <mutex>

using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;

namespace cuepivot {
// Callbacks only wake the reader. Never call back into the SDK on its thread.
class Signals final : public IBMDSwitcherMacroControlCallback, public IBMDSwitcherCallback {
    std::atomic<ULONG> refs{1};
public:
    const Clock::time_point start = Clock::now();
    std::mutex mutex;
    std::condition_variable changed;
    bool disconnected = false;
    uint32_t pending = 0;
    uint64_t last = 0;

    uint64_t elapsed() const {
        return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
    }

    HRESULT QueryInterface(REFIID iid, void **out) override {
        auto base = CFUUIDGetUUIDBytes(IUnknownUUID);
        REFIID deviceID = IID_IBMDSwitcherCallback;
        REFIID macroID = IID_IBMDSwitcherMacroControlCallback;
        if (!std::memcmp(&iid, &deviceID, sizeof(iid)))
            *out = static_cast<IBMDSwitcherCallback *>(this);
        else if (!std::memcmp(&iid, &macroID, sizeof(iid)) ||
                 !std::memcmp(&iid, &base, sizeof(iid)))
            *out = static_cast<IBMDSwitcherMacroControlCallback *>(this);
        else {
            *out = nullptr;
            return E_NOINTERFACE;
        }
        AddRef();
        return S_OK;
    }

    ULONG AddRef() override { return ++refs; }
    ULONG Release() override {
        auto remaining = --refs;
        if (!remaining) delete this;
        return remaining;
    }

    HRESULT Notify(BMDSwitcherMacroControlEventType) override {
        std::lock_guard lock(mutex);
        last = elapsed();
        ++pending;
        changed.notify_one();
        return S_OK;
    }
    HRESULT Notify(BMDSwitcherEventType event, BMDSwitcherVideoMode) override {
        if (event == bmdSwitcherEventTypeDisconnected) {
            std::lock_guard lock(mutex);
            disconnected = true;
            changed.notify_one();
        }
        return S_OK;
    }
};

bool readStatus(IBMDSwitcherMacroControl *control, CPReading &out) {
    BMDSwitcherMacroRunStatus run{};
    BMDSwitcherMacroRecordStatus record{};
    uint32_t recordIndex = 0;
    if (control->GetRunStatus(&run, &out.loop, &out.index) != S_OK ||
        control->GetRecordStatus(&record, &recordIndex) != S_OK) return false;
    out.recording = record != bmdSwitcherMacroRecordStatusIdle;
    switch (run) {
        case bmdSwitcherMacroRunStatusIdle: out.state = 0; break;
        case bmdSwitcherMacroRunStatusRunning: out.state = 1; break;
        case bmdSwitcherMacroRunStatusWaitingForUser: out.state = 2; break;
        default: return false;
    }
    return true;
}
}

struct CPSession {
    cuepivot::Signals *signals = new cuepivot::Signals;
    IBMDSwitcher *device = nullptr;
    IBMDSwitcherMacroControl *control = nullptr;
    bool deviceSubscribed = false, macroSubscribed = false;
    Clock::time_point nextPoll{};
    ~CPSession() {
        if (macroSubscribed) control->RemoveCallback(signals);
        if (deviceSubscribed) device->RemoveCallback(signals);
        if (control) control->Release();
        if (device) device->Release();
        signals->Release();
    }
};

bool cp_has_sdk() { return true; }
CPSession *cp_connect(const char *address, uint32_t *capacity) {
    auto session = std::make_unique<CPSession>();
    auto discovery = CreateBMDSwitcherDiscoveryInstance();
    if (!discovery) return nullptr;
    CFStringRef host = CFStringCreateWithCString(nullptr, address, kCFStringEncodingUTF8);
    BMDSwitcherConnectToFailure failure{};
    auto status = discovery->ConnectTo(host, &session->device, &failure);
    CFRelease(host);
    discovery->Release();
    auto device = session->device;
    if (status != S_OK || !device) return nullptr;
    session->deviceSubscribed = device->AddCallback(session->signals) == S_OK;
    if (!session->deviceSubscribed) return nullptr;
    void *object = nullptr;
    if (device->QueryInterface(IID_IBMDSwitcherMacroPool, &object) != S_OK) return nullptr;
    auto pool = static_cast<IBMDSwitcherMacroPool *>(object);
    auto result = pool->GetMaxCount(capacity);
    pool->Release();
    if (result != S_OK || *capacity == 0) return nullptr;
    if (device->QueryInterface(IID_IBMDSwitcherMacroControl, &object) != S_OK) return nullptr;
    session->control = static_cast<IBMDSwitcherMacroControl *>(object);
    session->macroSubscribed = session->control->AddCallback(session->signals) == S_OK;
    if (!session->macroSubscribed) return nullptr;
    return session.release();
}

int cp_next(CPSession *session, CPSample *out) {
    auto &s = *session->signals;
    std::unique_lock lock(s.mutex);
    s.changed.wait_until(lock, session->nextPoll, [&] { return s.disconnected || s.pending; });
    if (s.disconnected) return -1;
    out->signals = s.pending;
    out->notifiedUS = s.last;
    s.pending = 0;
    lock.unlock();

    out->readUS = s.elapsed();
    if (!cuepivot::readStatus(session->control, out->first) || !cuepivot::readStatus(session->control, out->second))
        return -1;
    session->nextPoll = Clock::now() + 500ms;
    lock.lock();
    if (s.disconnected) return -1;
    // A new notification during the two reads makes this pair ambiguous.
    if (s.pending) return -1;
    return 1;
}
void cp_close(CPSession *session) { delete session; }
#endif
