#include <stdint.h>
#include <stddef.h>
#include <dispatch/dispatch.h>
static dispatch_semaphore_t exact_app_held(void) {
    static dispatch_semaphore_t held;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ held = dispatch_semaphore_create(0); });
    return held;
}
static inline void exact_app_release(void) { dispatch_semaphore_signal(exact_app_held()); }
static inline void *exact_app_create(const uint8_t *bytes, size_t count) {
    dispatch_semaphore_wait(exact_app_held(), DISPATCH_TIME_FOREVER);
    return count == 1 ? (void *)(uintptr_t)*bytes : NULL;
}
static inline void exact_app_admit(void *app) {}
static inline void exact_app_destroy(void *app) {}
