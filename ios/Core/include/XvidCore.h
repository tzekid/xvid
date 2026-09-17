#ifndef XVID_CORE_H
#define XVID_CORE_H
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
typedef struct XvidResolver XvidResolver;
typedef struct { const uint8_t *ptr; size_t len; } XvidView;
// Handles are serially confined. Copy a view before receiving another response.
XvidResolver *xvid_create(const uint8_t *url, size_t length);
XvidView xvid_step(XvidResolver *resolver);
void xvid_receive(XvidResolver *, uint16_t status, const uint8_t *body, size_t bodyLength, const uint8_t *location, size_t locationLength, const uint8_t *csrf, size_t csrfLength);
void xvid_destroy(XvidResolver *resolver);
bool xvid_media_allowed(const uint8_t *url, size_t length, uint8_t provider, bool video);
#endif
