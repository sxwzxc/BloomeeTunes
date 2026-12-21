#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// One reader owns the window. pts is the first sample's absolute PCM frame.
void *bv_ios_window_new(uint32_t rate, uint32_t start_ms);
// len counts interleaved floats, borrowed only during this call.
bool bv_ios_window_push(void *window, int64_t pts, const float *samples, size_t len, uint32_t channels);
// Borrowed bytes are valid until the next push or free.
const uint8_t *bv_ios_window_bytes(const void *window, size_t *len);
void bv_ios_window_free(void *window);
