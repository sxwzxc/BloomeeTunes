#pragma once

#define _USE_MATH_DEFINES
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>

// PCM host for the imported algorithms. No plugin registration, GUI, SDK,
// transport, system effect or plugin loading is implemented here.
constexpr int max_parameters = 64;
constexpr int label_capacity = 96;

struct Effect {
    virtual ~Effect() = default;
    virtual int count() const = 0;
    virtual void label(int index, char* text) = 0;
    virtual float value(int index) = 0;
    virtual void set(int index, float normalized) = 0;
    virtual void commit() {}
    virtual void process(float** in, float** out, int frames) = 0;
};

struct Factory {
    const char* id;
    Effect* (*create)(float);
};

using VstInt32 = int32_t;
using audioMasterCallback = void*;
enum VstPlugCategory { kPlugCategEffect };
constexpr int kVstMaxProgNameLen = 24;
constexpr int kVstMaxParamStrLen = 64;
constexpr int kVstMaxProductStrLen = 64;
constexpr int kVstMaxVendorStrLen = 64;

inline void vst_strncpy(char* dst, const char* text, int size) {
    std::snprintf(dst, size + 1, "%s", text);
}
inline void float2string(float value, char* dst, int size) {
    std::snprintf(dst, size + 1, "%.5g", value);
}
inline void int2string(int value, char* dst, int size) {
    std::snprintf(dst, size + 1, "%d", value);
}
inline void dB2string(float value, char* dst, int size) {
    float2string(20.0f * std::log10(std::max(0.000001f, value)), dst, size);
}

struct UnusedCapabilities {
    void insert(const char*) {}
    int find(const char*) const { return 0; }
    int end() const { return 0; }
};

class AudioEffectX : public Effect {
    int params_;
    float rate_ = 44100.0f;
public:
    AudioEffectX(audioMasterCallback, int, int params) : params_(params) {}
    virtual void processReplacing(float**, float**, VstInt32) = 0;
    virtual void getParameterName(VstInt32, char*) {}
    virtual float getParameter(VstInt32) { return 0.0f; }
    virtual void setParameter(VstInt32, float) {}
    virtual void setSampleRate(float rate) { rate_ = rate; }
    float getSampleRate() const { return rate_; }
    void setNumInputs(int) {}
    void setNumOutputs(int) {}
    void setUniqueID(unsigned long) {}
    void canProcessReplacing() {}
    void canDoubleReplacing() {}
    void programsAreChunks(bool) {}
    int count() const override { return params_; }
    void label(int index, char* text) override { getParameterName(index, text); }
    float value(int index) override { return getParameter(index); }
    void set(int index, float x) override { setParameter(index, x); }
    void process(float** in, float** out, int frames) override { processReplacing(in, out, frames); }
};
using AudioEffect = AudioEffectX;

template <class T> Effect* make_vst(float rate) {
    auto effect = std::make_unique<T>(nullptr);
    effect->setSampleRate(rate);
    return effect.release();
}

using AudioUnit = void*;
using ComponentResult = int;
using OSStatus = int;
using UInt32 = uint32_t;
using SInt32 = int32_t;
using Float32 = float;
using Float64 = double;
using Boolean = bool;
using AudioUnitScope = UInt32;
using AudioUnitParameterID = UInt32;
using AudioUnitPropertyID = UInt32;
using AudioUnitElement = UInt32;
using AudioUnitRenderActionFlags = UInt32;
using CFStringRef = const char*;
using CFArrayRef = const void*;

#define CFSTR(value) value
#define COMPONENT_ENTRY(type)

constexpr int noErr = 0;
constexpr UInt32 kAudioUnitScope_Global = 0;
constexpr int kAudioUnitErr_InvalidProperty = -1;
constexpr int kAudioUnitErr_InvalidParameter = -2;
constexpr int kAudioUnitParameterFlag_IsWritable = 1;
constexpr int kAudioUnitParameterFlag_IsReadable = 2;
constexpr int kAudioUnitParameterFlag_DisplayLogarithmic = 4;
constexpr int kAudioUnitParameterUnit_CustomUnit = 1;
constexpr int kAudioUnitParameterUnit_Generic = 0;
constexpr int kAudioUnitParameterUnit_Indexed = 2;
constexpr int kAudioUnitRenderAction_OutputIsSilence = 16;
constexpr const void* kCFAllocatorDefault = nullptr;
constexpr const void* kCFTypeArrayCallBacks = nullptr;

inline CFArrayRef CFArrayCreate(const void*, const void**, int, const void*) { return nullptr; }

struct AudioUnitParameterInfo {
    int flags = 0, unit = 0;
    CFStringRef unitName = nullptr;
    CFStringRef label = nullptr;
    float minValue = 0, maxValue = 1, defaultValue = 0;
};
struct AUChannelInfo { int inChannels, outChannels; };
struct AudioBuffer { UInt32 mNumberChannels, mDataByteSize; void* mData; };
struct AudioBufferList { UInt32 mNumberBuffers; AudioBuffer mBuffers[2]; };

class AUEffectBase;
class AUKernelBase {
    AUEffectBase* owner_;
public:
    explicit AUKernelBase(AUEffectBase* owner) : owner_(owner) {}
    virtual ~AUKernelBase() = default;
    virtual void Reset() = 0;
    virtual void Process(const Float32*, Float32*, UInt32, UInt32, bool&) = 0;
    float GetParameter(AudioUnitParameterID id) const;
    double GetSampleRate() const;
};

class AUBase {
public:
    static void FillInParameterName(AudioUnitParameterInfo& info, CFStringRef label, bool) {
        info.label = label;
    }
};

class AUEffectBase : public AUBase, public Effect {
    int params_ = 0;
    double rate_ = 44100.0;
    std::array<float, max_parameters> values_{};
    std::array<AudioUnitParameterInfo, max_parameters> info_{};
    std::array<std::unique_ptr<AUKernelBase>, 2> kernels_;
public:
    explicit AUEffectBase(AudioUnit) {}
    void CreateElements() {}
    AUEffectBase* Globals() { return this; }
    void UseIndexedParameters(int count) { params_ = std::min(count, max_parameters); }
    void SetParameter(AudioUnitParameterID id, float value) { values_[id] = value; }
    float GetParameter(AudioUnitParameterID id) const { return values_[id]; }
    double GetSampleRate() const { return rate_; }
    virtual AUKernelBase* NewKernel() { return nullptr; }
    virtual ComponentResult GetParameterInfo(AudioUnitScope, AudioUnitParameterID,
                                              AudioUnitParameterInfo&) = 0;
    virtual ComponentResult GetPropertyInfo(AudioUnitPropertyID, AudioUnitScope,
                                             AudioUnitElement, UInt32&, Boolean&) { return -1; }
    virtual ComponentResult GetProperty(AudioUnitPropertyID, AudioUnitScope,
                                         AudioUnitElement, void*) { return -1; }
    virtual ComponentResult Initialize() {
        for (auto& kernel : kernels_) kernel.reset(NewKernel());
        return noErr;
    }
    virtual ComponentResult Reset(AudioUnitScope, AudioUnitElement) {
        for (auto& kernel : kernels_) if (kernel) kernel->Reset();
        return noErr;
    }
    virtual OSStatus ProcessBufferLists(AudioUnitRenderActionFlags&, const AudioBufferList& in,
                                        AudioBufferList& out, UInt32 frames) {
        bool silence = false;
        for (int ch = 0; ch < 2; ++ch) if (kernels_[ch])
            kernels_[ch]->Process(static_cast<float*>(in.mBuffers[ch].mData),
                                  static_cast<float*>(out.mBuffers[ch].mData), frames, 1, silence);
        return noErr;
    }
    void prepare(float rate) {
        rate_ = rate;
        for (int i = 0; i < params_; ++i) GetParameterInfo(kAudioUnitScope_Global, i, info_[i]);
        Initialize();
        Reset(kAudioUnitScope_Global, 0);
    }
    int count() const override { return params_; }
    void label(int i, char* text) override {
        if (info_[i].label) std::snprintf(text, label_capacity, "%s", info_[i].label);
    }
    float value(int i) override {
        const auto& p = info_[i];
        return p.minValue == p.maxValue ? 0.0f : (values_[i] - p.minValue) / (p.maxValue - p.minValue);
    }
    void set(int i, float x) override {
        const auto& p = info_[i];
        const float val = p.minValue + (p.maxValue - p.minValue) * x;
        SetParameter(i, p.unit == kAudioUnitParameterUnit_Indexed ? std::round(val) : val);
    }
    void process(float** in, float** out, int frames) override {
        auto bytes = static_cast<UInt32>(frames * sizeof(float));
        AudioBufferList input{2, {{1, bytes, in[0]}, {1, bytes, in[1]}}};
        AudioBufferList output{2, {{1, bytes, out[0]}, {1, bytes, out[1]}}};
        AudioUnitRenderActionFlags flags = 0;
        ProcessBufferLists(flags, input, output, frames);
    }
};

inline float AUKernelBase::GetParameter(AudioUnitParameterID id) const { return owner_->GetParameter(id); }
inline double AUKernelBase::GetSampleRate() const { return owner_->GetSampleRate(); }

template <class T> Effect* make_au(float rate) {
    auto effect = std::make_unique<T>(nullptr);
    effect->prepare(rate);
    return effect.release();
}
