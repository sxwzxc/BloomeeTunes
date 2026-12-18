#include "host.hpp"
#include "daisysp.h"

#include <vector>

using namespace daisysp;

namespace {
struct Knob { const char* label; float initial; };
using P = const float*;

float cutoff(float knob, float rate) {
    return 20.0f * std::pow(std::min(20000.0f, rate * 0.42f) / 20.0f, knob);
}
float blend(float in, float wet, float mix) { return in + (wet - in) * mix; }

template <class T> class Daisy final : public Effect {
    using Setup = void (*)(T&, float, P);
    using Step = float (*)(T&, float, float, P);
    T channels_[2]{};
    std::array<Knob, 8> knobs_{};
    std::array<float, 8> values_{};
    const int count_;
    const float rate_;
    const Setup setup_;
    const Step step_;
public:
    Daisy(float rate, std::initializer_list<Knob> knobs, Setup setup, Step step)
        : count_(static_cast<int>(knobs.size())), rate_(rate), setup_(setup), step_(step) {
        std::copy(knobs.begin(), knobs.end(), knobs_.begin());
        for (int i = 0; i < count_; ++i) values_[i] = knobs_[i].initial;
    }
    int count() const override { return count_; }
    void label(int i, char* text) override { std::snprintf(text, label_capacity, "%s", knobs_[i].label); }
    float value(int i) override { return values_[i]; }
    void set(int i, float value) override { values_[i] = value; }
    void commit() override { for (auto& channel : channels_) setup_(channel, rate_, values_.data()); }
    void process(float** in, float** out, int frames) override {
        for (int ch = 0; ch < 2; ++ch)
            for (int i = 0; i < frames; ++i)
                out[ch][i] = step_(channels_[ch], in[ch][i], in[1 - ch][i], values_.data());
    }
};

// Controls adapt DaisySP's modules to normalized rack settings, with one
// instance per input channel. No cross-deck signal or parameter state is shared.
Effect* autowah(float r) {
    return new Daisy<Autowah>(r, {{"Wah", .65f}, {"Level", .6f}, {"Mix", .55f}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetWah(p[0]); x.SetLevel(p[1]); x.SetDryWet(p[2]); },
        [](auto& x, float in, float, P) { return x.Process(in); });
}
Effect* chorus(float r) {
    return new Daisy<ChorusEngine>(r, {{"Rate", .18f}, {"Depth", .6f}, {"Delay", .4f}, {"Feedback", .15f}, {"Mix", .5f}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetLfoFreq(.05f+5*p[0]); x.SetLfoDepth(p[1]); x.SetDelayMs(3+20*p[2]); x.SetFeedback(.85f*p[3]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[4]); });
}
Effect* crossfade(float r) {
    return new Daisy<CrossFade>(r, {{"Crossfeed", .25f}, {"Curve", 0}},
        [](auto& x, float, P p) { x.Init(static_cast<int>(std::round(3*p[1]))); x.SetPos(p[0]); },
        [](auto& x, float in, float other, P) { return x.Process(in, other); });
}
Effect* dcblock(float r) {
    return new Daisy<DcBlock>(r, {}, [](auto& x, float rate, P) { x.Init(rate); },
        [](auto& x, float in, float, P) { return x.Process(in); });
}
Effect* decimator(float r) {
    return new Daisy<Decimator>(r, {{"Downsample", .52f}, {"Crush", .45f}, {"Smooth", 0}, {"Mix", .8f}},
        [](auto& x, float, P p) { x.Init(); x.SetDownsampleFactor(p[0]); x.SetBitcrushFactor(p[1]); x.SetSmoothCrushing(p[2] >= .5f); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[3]); });
}
Effect* delayline(float r) {
    return new Daisy<DelayLine<float, 192000>>(r, {{"Time", .26f}, {"Feedback", .35f}, {"Mix", .26f}},
        [](auto& x, float rate, P p) { x.Init(); x.SetDelay(rate * (.005f+.98f*p[0])); },
        [](auto& x, float in, float, P p) { const float wet = x.Read(); x.Write(in+wet*.94f*p[1]); return blend(in, wet, p[2]); });
}
struct FirState {
    FIR<31, 1> filter;
    std::array<float, 31> coefs{};
    void init(float f, bool high) {
        float sum = 0;
        for (int i = 0; i < 31; ++i) {
            int offset = i - 15;
            float sinc = offset == 0 ? 2*f : std::sin(2*PI_F*f*offset)/(PI_F*offset);
            coefs[i] = sinc * (.54f-.46f*std::cos(2*PI_F*i/30));
            sum += coefs[i];
        }
        for (auto& coef : coefs) coef = high ? -coef/sum : coef/sum;
        if (high) coefs[15] += 1;
        filter.Init(coefs.data(), coefs.size(), false);
    }
};
Effect* fir(float r) {
    return new Daisy<FirState>(r, {{"Cutoff", .61f}, {"High pass", 0}},
        [](auto& x, float rate, P p) { x.init(cutoff(p[0], rate)/rate, p[1] >= .5f); },
        [](auto& x, float in, float, P) { return x.filter.Process(in); });
}
Effect* flanger(float r) {
    return new Daisy<Flanger>(r, {{"Rate", .15f}, {"Depth", .7f}, {"Delay", .4f}, {"Feedback", .55f}, {"Mix", .65f}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetLfoFreq(.03f+3*p[0]); x.SetLfoDepth(p[1]); x.SetDelayMs(.5f+9*p[2]); x.SetFeedback(.9f*p[3]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[4]); });
}
struct GrainCapture { GranularPlayer grains; std::vector<float> source; size_t position = 0; };
Effect* granularplayer(float r) {
    return new Daisy<GrainCapture>(r, {{"Capture length", .46f}, {"Speed", .32f}, {"Pitch", .63f}, {"Grain size", .25f}, {"Mix", .6f}},
        [](auto& x, float rate, P p) {
            x.source.resize(static_cast<size_t>(rate*(.1f+1.9f*p[0])));
            x.grains.Init(x.source.data(), static_cast<int>(x.source.size()), rate);
        }, [](auto& x, float in, float, P p) {
            if (x.position < x.source.size()) { x.source[x.position++] = in; return in; }
            return blend(in, x.grains.Process(.15f+2.65f*p[1], 2400*p[2]-1200, 8+180*p[3]), p[4]);
        });
}
Effect* ladder(float r) {
    return new Daisy<LadderFilter>(r, {{"Cutoff", .68f}, {"Resonance", .38f}, {"Drive", .26f}, {"Passband gain", .5f}, {"Mode", 0}},
        [](auto& x, float rate, P p) {
            x.Init(rate); x.SetFreq(cutoff(p[0], rate)); x.SetRes(p[1]); x.SetInputDrive(.2f+2.8f*p[2]); x.SetPassbandGain(p[3]);
            x.SetFilterMode(static_cast<LadderFilter::FilterMode>(static_cast<int>(std::round(5*p[4]))));
        }, [](auto& x, float in, float, P) { return x.Process(in); });
}
Effect* limiter(float r) {
    return new Daisy<Limiter>(r, {{"Input gain", .5f}}, [](auto& x, float, P) { x.Init(); },
        [](auto& x, float in, float, P p) { x.ProcessBlock(&in, 1, std::exp2(4*p[0]-2)); return in; });
}
struct LoopCapture { Looper loop; std::vector<float> buffer; bool playing = false; };
Effect* looper(float r) {
    return new Daisy<LoopCapture>(r, {{"Loop length", .55f}, {"Half speed", 0}, {"Reverse", 0}, {"Mix", .65f}},
        [](auto& x, float rate, P p) {
            x.buffer.resize(static_cast<size_t>(rate*(.15f+1.85f*p[0])));
            x.loop.Init(x.buffer.data(), x.buffer.size()); x.loop.TrigRecord();
        }, [](auto& x, float in, float, P p) {
            const bool recording = x.loop.Recording();
            if (!recording && !x.playing) {
                x.loop.SetHalfSpeed(p[1] >= .5f); x.loop.SetReverse(p[2] >= .5f); x.playing = true;
            }
            const float wet = x.loop.Process(in);
            return recording ? in : blend(in, wet, p[3]);
        });
}
Effect* onepole(float r) {
    return new Daisy<OnePole>(r, {{"Cutoff", .73f}, {"High pass", 0}},
        [](auto& x, float rate, P p) {
            x.Init(); x.SetFrequency(cutoff(p[0], rate)/rate);
            x.SetFilterMode(p[1] >= .5f ? OnePole::FILTER_MODE_HIGH_PASS : OnePole::FILTER_MODE_LOW_PASS);
        }, [](auto& x, float in, float, P) { return x.Process(in); });
}
Effect* overdrive(float r) {
    return new Daisy<Overdrive>(r, {{"Drive", .42f}, {"Mix", .62f}},
        [](auto& x, float, P p) { x.Init(); x.SetDrive(p[0]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[1]); });
}
Effect* phaser(float r) {
    return new Daisy<Phaser>(r, {{"Rate", .12f}, {"Depth", .65f}, {"Center", .55f}, {"Feedback", .4f}, {"Poles", .43f}, {"Mix", .7f}},
        [](auto& x, float rate, P p) {
            x.Init(rate); x.SetLfoFreq(.04f+4*p[0]); x.SetLfoDepth(p[1]); x.SetFreq(cutoff(p[2],rate));
            x.SetFeedback(.9f*p[3]); x.SetPoles(1+static_cast<int>(std::round(7*p[4])));
        }, [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[5]); });
}
Effect* pitchshifter(float r) {
    return new Daisy<PitchShifter>(r, {{"Pitch", .625f}, {"Window", .45f}, {"Flutter", 0}, {"Mix", .8f}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetDelSize(static_cast<uint32_t>(rate*(.018f+.065f*p[1]))); x.SetTransposition(24*p[0]-12); x.SetFun(p[2]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[3]); });
}
Effect* resonator(float r) {
    return new Daisy<Resonator>(r, {{"Frequency", .25f}, {"Structure", .4f}, {"Brightness", .58f}, {"Damping", .35f}, {"Mix", .45f}},
        [](auto& x, float rate, P p) { x.Init(.02f, 24, rate); x.SetFreq(30*std::pow(50.0f,p[0])); x.SetStructure(p[1]); x.SetBrightness(p[2]); x.SetDamping(p[3]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[4]); });
}
struct Hold { SampleHold unit; unsigned phase = 0, period = 1; };
Effect* samplehold(float r) {
    return new Daisy<Hold>(r, {{"Hold interval", .35f}, {"Track mode", 0}, {"Mix", .7f}},
        [](auto& x, float rate, P p) { x.period = static_cast<unsigned>(rate*(.001f+.099f*p[0])); },
        [](auto& x, float in, float, P p) {
            bool clock = x.phase < (p[1] >= .5f ? x.period/2 : 1);
            if (++x.phase >= x.period) x.phase = 0;
            return blend(in, x.unit.Process(clock, in, p[1] >= .5f ? SampleHold::MODE_TRACK_HOLD : SampleHold::MODE_SAMPLE_HOLD), p[2]);
        });
}
Effect* sampleratereducer(float r) {
    return new Daisy<SampleRateReducer>(r, {{"Rate", .25f}, {"Mix", .8f}},
        [](auto& x, float, P p) { x.Init(); x.SetFreq(.01f+.99f*p[0]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[1]); });
}
Effect* soap(float r) {
    return new Daisy<Soap>(r, {{"Center", .56f}, {"Bandwidth", .4f}, {"Reject band", 0}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetCenterFreq(cutoff(p[0],rate)); x.SetFilterBandwidth(30+p[1]*rate*.2f); },
        [](auto& x, float in, float, P p) { x.Process(in); return p[2] >= .5f ? x.Bandreject() : x.Bandpass(); });
}
Effect* string_filter(float r) {
    return new Daisy<String>(r, {{"Frequency", .28f}, {"Nonlinearity", .5f}, {"Brightness", .5f}, {"Damping", .38f}, {"Mix", .38f}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetFreq(35*std::pow(40.0f,p[0])); x.SetNonLinearity(2*p[1]-1); x.SetBrightness(p[2]); x.SetDamping(p[3]); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[4]); });
}
Effect* svf(float r) {
    return new Daisy<Svf>(r, {{"Cutoff", .63f}, {"Resonance", .44f}, {"Drive", .2f}, {"Mode", 0}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetFreq(std::min(cutoff(p[0], rate),rate*.24f)); x.SetRes(p[1]); x.SetDrive(p[2]); },
        [](auto& x, float in, float, P p) {
            x.Process(in);
            switch (static_cast<int>(std::round(4*p[3]))) {
                case 1: return x.High(); case 2: return x.Band(); case 3: return x.Notch(); case 4: return x.Peak(); default: return x.Low();
            }
        });
}
Effect* tremolo(float r) {
    return new Daisy<Tremolo>(r, {{"Rate", .38f}, {"Depth", .64f}, {"Waveform", 0}},
        [](auto& x, float rate, P p) { x.Init(rate); x.SetFreq(.1f+12*p[0]); x.SetDepth(p[1]); x.SetWaveform(static_cast<int>(std::round(6*p[2]))); },
        [](auto& x, float in, float, P) { return x.Process(in); });
}
Effect* wavefolder(float r) {
    return new Daisy<Wavefolder>(r, {{"Gain", .45f}, {"Offset", .5f}, {"Mix", .53f}},
        [](auto& x, float, P p) { x.Init(); x.SetGain(1+8*p[0]); x.SetOffset(2*p[1]-1); },
        [](auto& x, float in, float, P p) { return blend(in, x.Process(in), p[2]); });
}

#define DAISY(name) {"daisysp." #name, name}
constexpr Factory daisy[] = {
    DAISY(autowah), DAISY(chorus), DAISY(crossfade), DAISY(dcblock), DAISY(decimator),
    DAISY(delayline), DAISY(fir), DAISY(flanger), DAISY(granularplayer), DAISY(ladder),
    DAISY(limiter), DAISY(looper), DAISY(onepole), DAISY(overdrive), DAISY(phaser),
    DAISY(pitchshifter), DAISY(resonator), DAISY(samplehold), DAISY(sampleratereducer),
    DAISY(soap), {"daisysp.string", string_filter}, DAISY(svf), DAISY(tremolo), DAISY(wavefolder),
};
#undef DAISY
}

const Factory* find_daisy(const char* id) {
    for (const auto& item : daisy) if (std::strcmp(item.id, id) == 0) return &item;
    return nullptr;
}

const char* daisy_id(size_t index) { return index < std::size(daisy) ? daisy[index].id : nullptr; }
