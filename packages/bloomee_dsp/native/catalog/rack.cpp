#include "host.hpp"

#include "vendor/airwindows_decls.inc"

const Factory* find_daisy(const char* id);
const char* daisy_id(size_t index);

namespace {
constexpr Factory airwindows[] = {
#include "vendor/airwindows_entries.inc"
};

const Factory* lookup(const char* id) {
    auto first = std::begin(airwindows);
    auto end = std::end(airwindows);
    auto item = std::lower_bound(first, end, id, [](const Factory& factory, const char* key) {
        return std::strcmp(factory.id, key) < 0;
    });
    return item != end && std::strcmp(item->id, id) == 0 ? item : find_daisy(id);
}
}

extern "C" const char* bfx_id(size_t index) noexcept {
    if (index < std::size(airwindows)) return airwindows[index].id;
    return daisy_id(index - std::size(airwindows));
}

extern "C" Effect* bfx_create(const char* id, uint32_t rate,
                              const float* values, size_t count) noexcept {
    const auto* factory = lookup(id);
    if (!factory) return nullptr;
    try {
        std::unique_ptr<Effect> effect(factory->create(static_cast<float>(rate)));
        if (!effect || effect->count() < 0 || effect->count() > max_parameters ||
            (count && count != static_cast<size_t>(effect->count()))) return nullptr;
        for (size_t i = 0; i < count; ++i) effect->set(static_cast<int>(i), values[i]);
        effect->commit();
        return effect.release();
    } catch (...) {
        return nullptr;
    }
}

extern "C" void bfx_destroy(Effect* effect) noexcept { delete effect; }

extern "C" size_t bfx_parameters(Effect* effect) noexcept { return effect->count(); }

extern "C" float bfx_parameter(Effect* effect, int index, char* name) noexcept {
    std::fill_n(name, label_capacity, '\0');
    effect->label(index, name);
    return effect->value(index);
}

extern "C" void bfx_process(Effect* effect, float* pcm, size_t frames) noexcept {
    constexpr size_t block = 256;
    float in[2][block], out[2][block];
    float* inputs[] = {in[0], in[1]};
    float* outputs[] = {out[0], out[1]};
    for (size_t offset = 0; offset < frames; offset += block) {
        const size_t n = std::min(block, frames - offset);
        float* samples = pcm + offset * 2;
        for (size_t i = 0; i < n; ++i) {
            for (int ch = 0; ch < 2; ++ch) {
                const float x = samples[i * 2 + ch];
                out[ch][i] = in[ch][i] = std::isfinite(x) ? std::clamp(x, -32.0f, 32.0f) : 0.0f;
            }
        }
        effect->process(inputs, outputs, static_cast<int>(n));
        for (size_t i = 0; i < n; ++i) {
            for (int ch = 0; ch < 2; ++ch) {
                const float x = out[ch][i];
                samples[i * 2 + ch] = std::isfinite(x) ? x : in[ch][i];
            }
        }
    }
}
