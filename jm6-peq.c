#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hid/IOHIDManager.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/file.h>
#include "jm6-peq-math.h"

#define REPORT_SIZE 62
#define UNITY 4194304
#define CTRL 0xb32d2300u

typedef struct {
    uint32_t words[8];
} Filter;

static uint16_t read16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t read32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void put32(uint8_t *p, uint32_t value) {
    for (int i = 0; i < 4; i++) p[i] = (uint8_t)(value >> (8 * i));
}

static int exchange(IOHIDDeviceRef dev, uint16_t opcode, unsigned count,
                    const uint32_t *words, unsigned word_count, uint32_t *out) {
    uint8_t request[REPORT_SIZE] = {1, 0, count, 0, opcode & 255, opcode >> 8};
    put32(request + 6, CTRL);
    for (unsigned i = 0; i < word_count; i++) put32(request + 10 + 4*i, words[i]);
    IOReturn rc = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 1,
                                       request, sizeof(request));
    if (rc != kIOReturnSuccess) {
        fprintf(stderr, "USB output failed: 0x%08x\n", rc);
        return -1;
    }
    // The device keeps its last reply, so accept only one that cannot be stale: a different
    // opcode than before, or a filter read that echoes the requested slot.
    static int last_opcode = -1;
    int echoes = opcode == 0x01be;
    usleep(opcode == last_opcode && !echoes ? 500000 : 10000);
    last_opcode = opcode;
    uint8_t response[REPORT_SIZE];
    CFIndex length;
    int matched = 0;
    for (int attempt = 0; attempt < 100 && !matched; attempt++) {
        if (attempt) usleep(5000);
        memset(response, 0, sizeof(response));
        response[0] = 1;
        length = sizeof(response);
        rc = IOHIDDeviceGetReport(dev, kIOHIDReportTypeInput, 1, response, &length);
        if (rc != kIOReturnSuccess) break;
        matched = length >= 10 && read16(response + 4) == (opcode | 0x8000) &&
                  read32(response + 6) == CTRL;
        if (matched && echoes && (int16_t)read16(response + 2) >= 2)
            matched = length >= 18 && read32(response + 10) == words[0] &&
                      read32(response + 14) == words[1];
    }
    if (!matched) {
        fprintf(stderr, "Missing or unexpected reply for 0x%04x\n", opcode);
        return -1;
    }
    int result = (int16_t)read16(response + 2);
    if (result < 0 || result > 13 || length < 10 + 4*result) {
        fprintf(stderr, "Command 0x%04x returned %d\n", opcode, result);
        return -1;
    }
    if (out) for (int i = 0; i < result; i++) out[i] = read32(response + 10 + 4*i);
    return result;
}

static int get_filter(IOHIDDeviceRef dev, unsigned channel, unsigned band, Filter *filter) {
    uint32_t address[] = {channel, band};
    uint32_t data[13];
    if (exchange(dev, 0x01be, 13, address, 2, data) != 8 ||
        data[0] != channel || data[1] != band) return 0;
    // The live DAC returns negative coefficients as unsigned 24-bit words.
    // Normalize the signed representation before comparing or displaying.
    if (data[2] == 2 || data[2] == 3) {
        for (int i = 3; i < 8; i++) {
            if ((data[i] & 0xff000000u) == 0 && (data[i] & 0x00800000u))
                data[i] |= 0xff000000u;
        }
    }
    memcpy(filter->words, data, sizeof(filter->words));
    return 1;
}

static int set_filter(IOHIDDeviceRef dev, const Filter *filter) {
    return exchange(dev, 0x00be, 8, filter->words, 8, NULL) == 0;
}

static int verify_filter(IOHIDDeviceRef dev, const Filter *expected) {
    Filter actual;
    if (!get_filter(dev, expected->words[0], expected->words[1], &actual)) return 0;
    if (memcmp(&actual, expected, sizeof(actual)) == 0) return 1;
    for (int i = 0; i < 8; i++) {
        fprintf(stderr, "Word %d: expected %08x, got %08x\n",
                i, expected->words[i], actual.words[i]);
    }
    return 0;
}

static void print_filter(const Filter *filter) {
    printf("Channel %u band %u format %u:", filter->words[0], filter->words[1],
           filter->words[2]);
    for (int i = 3; i < 8; i++) printf(" %d", (int32_t)filter->words[i]);
    puts("");
}

static int number(const char *value, double *out) {
    char *end;
    *out = strtod(value, &end);
    return end != value && *end == '\0' && isfinite(*out);
}

static int apply_filters(IOHIDDeviceRef dev, Filter *desired, unsigned count) {
    Filter previous[18];
    for (unsigned i = 0; i < count; i++) {
        if (!get_filter(dev, desired[i].words[0], desired[i].words[1], &previous[i])) {
            fputs("Could not back up current filters.\n", stderr);
            return 0;
        }
    }
    puts("Current filters:");
    for (unsigned i = 0; i < count; i++) print_filter(&previous[i]);
    for (unsigned i = 0; i < count; i++) {
        if (!set_filter(dev, &desired[i]) || !verify_filter(dev, &desired[i])) {
            fputs("Write or readback failed; restoring attempted slots.\n", stderr);
            for (unsigned j = 0; j <= i; j++) {
                int restored = set_filter(dev, &previous[j]);
                if (!verify_filter(dev, &previous[j]) || !restored)
                    fprintf(stderr, "Restore could not be verified for channel %u band %u\n",
                            previous[j].words[0], previous[j].words[1]);
            }
            return 0;
        }
    }
    puts("Verified new filters:");
    for (unsigned i = 0; i < count; i++) print_filter(&desired[i]);
    return 1;
}

static void usage(const char *program) {
    fprintf(stderr, "Usage:\n"
        "  %s read\n"
        "  %s preview TYPE FREQ_HZ GAIN_DB Q_OR_SLOPE RATE_HZ\n"
        "  %s set BAND TYPE FREQ_HZ GAIN_DB Q_OR_SLOPE RATE_HZ\n"
        "  %s flat BAND\n"
        "  %s reset\n"
        "  %s apply RATE BAND TYPE FREQ GAIN Q [BAND TYPE FREQ GAIN Q ...]\n"
        "Types: peak, lowshelf, highshelf, lowpass, highpass, notch\n"
        "Band: 1-9. Shelf slope: >0 and <=1. Rate must match playback sample rate.\n",
        program, program, program, program, program, program);
}

int main(int argc, char **argv) {
    Filter desired[18] = {0};
    uint32_t coeff[5] = {UNITY, 0, 0, 0, 0};
    unsigned count = 0, first = 1, last = 9;
    if (argc < 2) { usage(argv[0]); return 2; }
    int preview = strcmp(argv[1], "preview") == 0;
    int read_only = strcmp(argv[1], "read") == 0;
    int set = strcmp(argv[1], "set") == 0;
    int flat = strcmp(argv[1], "flat") == 0;
    int reset = strcmp(argv[1], "reset") == 0;
    int batch = strcmp(argv[1], "apply") == 0;
    if ((preview && argc != 7) || (set && argc != 8) ||
        (flat && argc != 3) || ((reset || read_only) && argc != 2) ||
        (!preview && !read_only && !set && !flat && !reset && !batch) ||
        (batch && (argc < 8 || (argc - 3) % 5 != 0 || argc > 48))) {
        usage(argv[0]); return 2;
    }
    if (set || flat) {
        double band;
        if (!number(argv[2], &band) || band < 1 || band > 9 || floor(band) != band) {
            usage(argv[0]); return 2;
        }
        first = last = (unsigned)band;
    }
    if (preview || set) {
        unsigned i = preview ? 2 : 3;
        double freq, gain, q, rate;
        if (!number(argv[i+1], &freq) || !number(argv[i+2], &gain) ||
            !number(argv[i+3], &q) || !number(argv[i+4], &rate) ||
            !jm6_peq_coefficients(argv[i], freq, gain, q, rate, coeff)) {
            fputs("Invalid or unrepresentable filter coefficients.\n", stderr);
            return 2;
        }
        if (preview) {
            Filter filter = {{0, 1, 3, coeff[0], coeff[1], coeff[2], coeff[3], coeff[4]}};
            print_filter(&filter);
            return 0;
        }
    }
    if (batch) {
        double rate;
        unsigned used = 0;
        if (!number(argv[2], &rate) || rate < 8000 || rate > 384000) return 2;
        for (int i = 3; i < argc; i += 5) {
            double band, freq, gain, q;
            if (!number(argv[i], &band) || band < 1 || band > 9 || floor(band) != band ||
                (used & (1u << (unsigned)band)) ||
                !number(argv[i+2], &freq) || !number(argv[i+3], &gain) ||
                !number(argv[i+4], &q)) return 2;
            used |= 1u << (unsigned)band;
            if (strcmp(argv[i+1], "flat") == 0) {
                memset(coeff, 0, sizeof(coeff));
                coeff[0] = UNITY;
            } else if (!jm6_peq_coefficients(argv[i+1], freq, gain, q, rate, coeff)) {
                fprintf(stderr, "Invalid or unrepresentable filter in band %u.\n", (unsigned)band);
                return 2;
            }
            for (unsigned channel = 0; channel < 2; channel++) {
                desired[count].words[0] = channel;
                desired[count].words[1] = (unsigned)band;
                desired[count].words[2] = 3;
                memcpy(desired[count].words + 3, coeff, sizeof(coeff));
                count++;
            }
        }
    } else if (!read_only) {
        for (unsigned channel = 0; channel < 2; channel++) {
            for (unsigned band = first; band <= last; band++) {
                desired[count].words[0] = channel;
                desired[count].words[1] = band;
                desired[count].words[2] = 3;
                memcpy(desired[count].words + 3, coeff, sizeof(coeff));
                count++;
            }
        }
    }

    alarm(30); // GetReport can block forever if the device stops answering
    char lock_path[96];
    snprintf(lock_path, sizeof(lock_path), "/tmp/jm6-peq-%u.lock", (unsigned)getuid());
    int lock_fd = open(lock_path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (lock_fd < 0 || flock(lock_fd, LOCK_EX | LOCK_NB) != 0) {
        fputs("Another JM6 PEQ operation is running. Try again after it finishes.\n", stderr);
        if (lock_fd >= 0) close(lock_fd);
        return 1;
    }

    IOHIDManagerRef manager = IOHIDManagerCreate(NULL, kIOHIDOptionsTypeNone);
    int vid = 0x06cb, pid = 0x1595;
    CFNumberRef vendor = CFNumberCreate(NULL, kCFNumberIntType, &vid);
    CFNumberRef product = CFNumberCreate(NULL, kCFNumberIntType, &pid);
    const void *keys[] = {CFSTR(kIOHIDVendorIDKey), CFSTR(kIOHIDProductIDKey)};
    const void *values[] = {vendor, product};
    CFDictionaryRef match = CFDictionaryCreate(NULL, keys, values, 2,
                        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDManagerSetDeviceMatching(manager, match);
    CFRelease(match); CFRelease(vendor); CFRelease(product);
    if (IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone) != kIOReturnSuccess) {
        fputs("Unable to open HID manager.\n", stderr); CFRelease(manager); close(lock_fd); return 1;
    }
    CFSetRef devices = IOHIDManagerCopyDevices(manager);
    int ok = 0;
    if (devices && CFSetGetCount(devices) == 1) {
        IOHIDDeviceRef dev;
        CFSetGetValues(devices, (const void **)&dev);
        CFTypeRef name = IOHIDDeviceGetProperty(dev, CFSTR(kIOHIDProductKey));
        if (name && CFEqual(name, CFSTR("JM6PRO_2")) &&
            IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone) == kIOReturnSuccess) {
            uint32_t version[13];
            if (exchange(dev, 0x0103, 13, NULL, 0, version) == 4 &&
                version[0] == 9 && version[1] == 5 && version[2] == 2 && version[3] == 5) {
                if (read_only) {
                    ok = 1;
                    for (unsigned ch = 0; ch < 2 && ok; ch++) {
                        for (unsigned band = 1; band <= 9 && ok; band++) {
                            Filter filter;
                            ok = get_filter(dev, ch, band, &filter);
                            if (ok) print_filter(&filter);
                        }
                    }
                } else {
                    ok = apply_filters(dev, desired, count);
                }
            } else {
                fputs("Expected JM6PRO_2 firmware 9.5.2.5.\n", stderr);
            }
            IOHIDDeviceClose(dev, kIOHIDOptionsTypeNone);
        } else {
            fputs("Expected a readable JM6PRO_2 device.\n", stderr);
        }
    } else {
        fputs("Connect exactly one JM6PRO_2 device.\n", stderr);
    }
    if (devices) CFRelease(devices);
    IOHIDManagerClose(manager, kIOHIDOptionsTypeNone);
    CFRelease(manager);
    close(lock_fd);
    return ok ? 0 : 1;
}
