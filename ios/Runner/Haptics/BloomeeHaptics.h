#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint32_t melody, linear, strength, sensitivity, length;
    int32_t offset;
} BHProfile;

typedef struct {
    uint32_t start, duration;
    float intensity, end_intensity, sharpness, end_sharpness;
    uint32_t texture, onset;
} BHEvent;

// A task may be canceled from another thread, but cannot be freed in flight.
void *bh_task_new(void);
void bh_task_cancel(const void *task);
bool bh_task_is_cancelled(const void *task);
void bh_task_free(void *task);
void *bh_decode(const char *path, uint32_t mode, uint32_t low, uint32_t high, bool enhanced, const void *task);
void *bh_pcm_new(uint32_t rate, uint32_t mode, uint32_t low, uint32_t high, bool enhanced);
bool bh_pcm_push(void *pcm, const float *samples, size_t len, uint32_t channels, const void *task);
void *bh_pcm_finish(void *pcm); // consumes pcm
void bh_pcm_free(void *pcm);
void *bh_load(const char *dir, const char *key, const char *version, uint32_t mode, uint32_t low, uint32_t high);
void bh_store(const void *score, const char *dir, const char *key, const char *version);
void bh_score_free(void *score);
void bh_score_set_reaccent(void *score, BHProfile profile, bool enabled);
uint32_t bh_summary(const void *score, BHProfile profile, uint32_t *levels);
size_t bh_render(const void *score, BHProfile profile, uint32_t from, uint32_t to, BHEvent *output, size_t capacity);
size_t bh_preview(BHProfile profile, bool crisp, BHEvent *output, size_t capacity);
uint32_t bh_telemetry(const void *score, BHProfile profile, uint32_t position,
                      int64_t start, uint8_t *wave, size_t len, uint8_t *spectrum,
                      size_t columns, uint32_t *high_hz);
