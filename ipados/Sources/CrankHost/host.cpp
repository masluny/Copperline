// RemoteIO host for CrankUp on iPad. One RemoteIO unit pulls the guitar input
// and renders the processed stereo signal in the same I/O callback, so the only
// delay is the audio session's I/O buffer and the converters of the route.
// Device choice, sample rate and buffer size belong to AVAudioSession (Audio.swift);
// this file only runs the stream and the shared C++ engine.
#include "crank_host.h"
#include "../../../engine/dsp.hpp"
#include <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>
#include <algorithm>
#include <atomic>
#include <cstring>
#include <string>
#include <vector>

namespace {
using crankup::Spec;
constexpr int maxChannels = 32;
// iPadOS raises the slice to 4096 frames when the screen locks.
constexpr UInt32 maxSlice = 4096;

// Denormals are flushed while the callback runs, then the thread state is restored.
struct Denormals {
#if defined(__aarch64__)
    uint64_t saved;
    Denormals() { __asm__ volatile("mrs %0, fpcr" : "=r"(saved)); __asm__ volatile("msr fpcr, %0" ::"r"(saved | (uint64_t(1) << 24))); }
    ~Denormals() { __asm__ volatile("msr fpcr, %0" ::"r"(saved)); }
#else
    unsigned saved;
    Denormals() : saved(_mm_getcsr()) { _mm_setcsr(saved | 0x8040); }
    ~Denormals() { _mm_setcsr(saved); }
#endif
};

void peak(std::atomic<float>& dest, float v) {
    float old = dest.load(std::memory_order_relaxed);
    while (v > old && !dest.compare_exchange_weak(old, v, std::memory_order_relaxed)) {}
}

struct Host {
    AudioComponentInstance unit = nullptr;
    bool running = false;
    int inputs = 0, channel = 0, outputs = 2, first = 0;
    crankup::Engine dsp;
    std::string error;
    std::vector<float> input, left, right;
    std::vector<float> capture;            // one maxSlice block per input channel
    std::vector<unsigned char> list;       // AudioBufferList with room for maxChannels buffers
    double rate = 48000, ticks = 1;
    std::vector<Spec> graph; float inputDb = 0, outputDb = -6; bool bypass = false;
    std::atomic<float> inputPeak{0}, outputPeak{0}, load{0};
    std::atomic<int> overruns{0}, blocks{0}, frames{0};
    Host() { mach_timebase_info_data_t base; mach_timebase_info(&base); ticks = 1e9 * base.denom / base.numer; }
    int fail(const std::string& message) { error = message; return 0; }
} host;

OSStatus render(void*, AudioUnitRenderActionFlags* flags, const AudioTimeStamp* time, UInt32, UInt32 n, AudioBufferList* io) {
    const uint64_t begin = mach_absolute_time();
    Denormals guard;
    if (!io || io->mNumberBuffers == 0 || n == 0 || n > maxSlice) {
        for (UInt32 b = 0; io && b < io->mNumberBuffers; ++b)
            if (io->mBuffers[b].mData) std::memset(io->mBuffers[b].mData, 0, io->mBuffers[b].mDataByteSize);
        return noErr;
    }
    float* in = host.input.data();
    bool heard = false;
    if (host.inputs > 0) {
        // Pull every input channel of the route, then keep the guitar channel.
        auto* list = reinterpret_cast<AudioBufferList*>(host.list.data());
        list->mNumberBuffers = UInt32(host.inputs);
        for (int c = 0; c < host.inputs; ++c) {
            list->mBuffers[c].mNumberChannels = 1;
            list->mBuffers[c].mDataByteSize = n * sizeof(float);
            list->mBuffers[c].mData = host.capture.data() + size_t(c) * maxSlice;
        }
        heard = AudioUnitRender(host.unit, flags, time, 1, n, list) == noErr;
        if (heard) std::memcpy(in, host.capture.data() + size_t(host.channel) * maxSlice, n * sizeof(float));
    }
    if (!heard) std::fill(in, in + n, 0.f);
    float mi = 0;
    for (UInt32 i = 0; i < n; ++i) {
        float v = in[i];
        in[i] = std::isfinite(v) ? std::clamp(v, -4.f, 4.f) : 0.f;
        mi = std::max(mi, std::abs(in[i]));
    }
    const float* l = host.left.data();
    const float* r = host.right.data();
    host.dsp.process(in, host.left.data(), host.right.data(), int(n));
    float mo = 0;
    for (UInt32 b = 0; b < io->mNumberBuffers; ++b) {
        auto* out = static_cast<float*>(io->mBuffers[b].mData);
        if (!out) continue;
        const UInt32 count = std::min(n, io->mBuffers[b].mDataByteSize / UInt32(sizeof(float)));
        if (io->mNumberBuffers == 1) {
            // A mono route gets both channels.
            for (UInt32 i = 0; i < count; ++i) { out[i] = .5f * (l[i] + r[i]); mo = std::max(mo, std::abs(out[i])); }
            continue;
        }
        const float* source = int(b) == host.first ? l : int(b) == host.first + 1 ? r : nullptr;
        if (!source) { std::memset(out, 0, io->mBuffers[b].mDataByteSize); continue; }
        std::memcpy(out, source, count * sizeof(float));
        for (UInt32 i = 0; i < count; ++i) mo = std::max(mo, std::abs(source[i]));
    }
    double seconds = double(mach_absolute_time() - begin) / host.ticks;
    float cost = float(seconds * host.rate / n);
    if (cost >= 1) host.overruns.fetch_add(1, std::memory_order_relaxed);
    peak(host.inputPeak, mi); peak(host.outputPeak, mo); peak(host.load, cost);
    host.frames.store(int(n), std::memory_order_relaxed);
    host.blocks.fetch_add(1, std::memory_order_relaxed);
    return noErr;
}

void teardown() {
    if (host.unit) {
        if (host.running) AudioOutputUnitStop(host.unit);
        AudioUnitUninitialize(host.unit);
        AudioComponentInstanceDispose(host.unit);
    }
    host.unit = nullptr; host.running = false; host.inputs = 0; host.frames = 0;
}

int configure(int inputs, int channel, int outputs, int first, double rate) {
    if (!(rate >= 8000 && rate <= 384000)) return host.fail("The audio session did not report a sample rate.");
    if (outputs < 1 || outputs > maxChannels) return host.fail("The audio output is unavailable.");
    if (inputs < 0 || inputs > maxChannels || (inputs > 0 && (channel < 0 || channel >= inputs)))
        return host.fail("Choose an available guitar input.");
    // Buffers first: the callback may run as soon as the unit starts.
    host.input.assign(maxSlice, 0.f); host.left.assign(maxSlice, 0.f); host.right.assign(maxSlice, 0.f);
    host.capture.assign(size_t(std::max(inputs, 1)) * maxSlice, 0.f);
    host.list.assign(sizeof(AudioBufferList) + sizeof(AudioBuffer) * size_t(maxChannels), 0);
    host.channel = channel; host.outputs = outputs;
    host.first = first >= 0 && first + 1 < outputs ? first : 0;

    AudioComponentDescription description{kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0};
    AudioComponent component = AudioComponentFindNext(nullptr, &description);
    if (!component || AudioComponentInstanceNew(component, &host.unit) != noErr) return host.fail("Could not open the audio unit.");
    UInt32 on = 1, off = 0;
    if (AudioUnitSetProperty(host.unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, inputs ? &on : &off, sizeof on) != noErr && inputs)
        return host.fail("iPadOS did not open the audio input.");
    AudioUnitSetProperty(host.unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &on, sizeof on);

    AudioStreamBasicDescription format{};
    format.mSampleRate = rate; format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    format.mBytesPerPacket = format.mBytesPerFrame = sizeof(float); format.mFramesPerPacket = 1; format.mBitsPerChannel = 32;
    format.mChannelsPerFrame = UInt32(outputs);
    if (AudioUnitSetProperty(host.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof format) != noErr)
        return host.fail("The output did not accept 32-bit float.");
    if (inputs) {
        format.mChannelsPerFrame = UInt32(inputs);
        if (AudioUnitSetProperty(host.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, sizeof format) != noErr)
            return host.fail("The input did not accept 32-bit float.");
    }
    UInt32 slice = maxSlice;
    AudioUnitSetProperty(host.unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &slice, sizeof slice);
    AURenderCallbackStruct callback{render, nullptr};
    if (AudioUnitSetProperty(host.unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback) != noErr ||
        AudioUnitInitialize(host.unit) != noErr)
        return host.fail("iPadOS could not prepare the audio stream. Another app may be using the interface.");
    host.inputs = inputs;
    host.rate = rate;
    return 1;
}
} // namespace

extern "C" {
int crank_start(int inputs, int inputChannel, int outputs, int firstOutput, double rate) {
    crank_stop();
    host.error.clear(); host.overruns = 0; host.blocks = 0; host.frames = 0;
    if (!configure(inputs, inputChannel, outputs, firstOutput, rate)) { std::string keep = host.error; teardown(); host.error = keep; return 0; }
    try {
        host.dsp.reset(float(host.rate));
        host.dsp.publish(host.graph.data(), int(host.graph.size()), host.inputDb, host.outputDb, host.bypass);
    } catch (...) { teardown(); return host.fail("Not enough memory for the effect chain."); }
    if (AudioOutputUnitStart(host.unit) != noErr) { teardown(); return host.fail("Could not start the audio stream."); }
    host.running = true;
    return 1;
}
void crank_stop(void) { teardown(); }
int crank_graph(const CrankSpec* specs, int count, float inputDb, float outputDb, int bypass) {
    if (count < 0 || count > crankup::maxPedals || (count && !specs) || !std::isfinite(inputDb) || !std::isfinite(outputDb)) return host.fail("Invalid effect chain.");
    std::vector<Spec> chain(static_cast<size_t>(count));
    for (int i = 0; i < count; ++i) {
        chain[size_t(i)] = Spec{specs[i].id, specs[i].kind, specs[i].enabled, specs[i].a, specs[i].b, specs[i].c, specs[i].d};
        int verdict = crankup::validate(chain[size_t(i)]);
        if (verdict) return host.fail(verdict == 1 ? "Unknown effect." : "Effect parameter out of range.");
    }
    try {
        host.graph = std::move(chain);
        host.inputDb = std::clamp(inputDb, -24.f, 24.f); host.outputDb = std::clamp(outputDb, -60.f, 6.f); host.bypass = bypass != 0;
        host.dsp.publish(host.graph.data(), count, host.inputDb, host.outputDb, host.bypass);
        return 1;
    } catch (...) { return host.fail("Could not prepare the effect chain."); }
}
int crank_impulse(int id, const float* samples, int count, int rate) {
    if (count < 0 || count > 65536 || (count > 0 && (!samples || rate < 8000 || rate > 384000))) return host.fail("Invalid IR file.");
    try {
        std::vector<float> ir;
        if (count) {
            ir.assign(samples, samples + count);
            for (float v : ir) if (!std::isfinite(v) || std::abs(v) > 8) return host.fail("Invalid IR samples.");
        }
        host.dsp.setImpulse(id, std::move(ir), rate);
        return 1;
    } catch (...) { return host.fail("Could not load the impulse."); }
}
void crank_metrics(CrankMetrics* out) {
    if (!out) return;
    out->inputPeak = host.inputPeak.exchange(0); out->outputPeak = host.outputPeak.exchange(0); out->load = host.load.exchange(0);
    out->overruns = host.overruns.load(); out->blocks = host.blocks.load(); out->running = host.running;
    out->frames = host.frames.load(); out->rate = host.rate;
}
const char* crank_error(void) { return host.error.c_str(); }
}
