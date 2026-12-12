#include <stdbool.h>
#include <stdint.h>
#include <string.h>

struct version { uint8_t major, minor, micro; };
struct value { uint8_t max_hi, max_lo, current_hi, current_lo; };
struct display_info {
    char marker[4];
    int number, io_mode, bus, usb_bus, usb_device;
    char manufacturer[4], model[14], serial[14];
    uint16_t product_code;
    uint8_t edid[128];
};

static struct display_info info = { .marker = { 'D', 'D', 'I', 'N' }, .bus = 6,
    .edid = { 0, 255, 255, 255, 255, 255, 255, 0, 1, [127] = 5 } };
static int selector;
static int handle;
static bool opened;
static bool failed_read;
static bool detected;
static uint16_t current = 69;

struct version ddca_ddcutil_version(void) { return (struct version){ 2, 2, 7 }; }
int ddca_init(const char *options, int syslog_level, unsigned flags) {
    return *options == '\0' && syslog_level == 3 && flags == 1 ? 0 : -22;
}
int ddca_redetect_displays(void) {
    if (opened) return -16;
    detected = true;
    return 0;
}
int ddca_create_busno_display_identifier(int bus, void **out) {
    if (bus != 6) return -3020;
    *out = &selector;
    return 0;
}
int ddca_free_display_identifier(void *id) { return id == &selector ? 0 : -22; }
int ddca_get_display_ref(void *id, void **out) {
    if (id != &selector) return -22;
    if (!detected) return -3020;
    *out = &info;
    return 0;
}
int ddca_get_display_info(void *ref, struct display_info **out) {
    if (ref != &info) return -22;
    *out = &info;
    return 0;
}
void ddca_free_display_info(struct display_info *record) { (void)record; }
int ddca_open_display2(void *ref, bool wait, void **out) {
    if (ref != &info || wait || opened) return -22;
    opened = true;
    *out = &handle;
    return 0;
}
int ddca_close_display(void *ptr) {
    if (!opened || ptr != &handle) return -22;
    opened = false;
    return 0;
}
int ddca_get_non_table_vcp_value(void *ptr, uint8_t code, struct value *out) {
    if (!opened || ptr != &handle || code != 0x10) return -22;
    if (failed_read) {
        failed_read = false;
        return -3007;
    }
    *out = (struct value){ 1, 144, (uint8_t)(current >> 8), (uint8_t)current };
    return 0;
}
int ddca_set_non_table_vcp_value2(void *ptr, uint8_t code, uint8_t high, uint8_t low) {
    if (!opened || ptr != &handle || code != 0x10) return -22;
    uint16_t value = (uint16_t)(((unsigned)high << 8) | low);
    if (value == 201) value = 200;
    if (value == 202) failed_read = true;
    current = value;
    return 0;
}
