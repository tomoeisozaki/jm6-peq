#ifndef JM6_PEQ_MATH_H
#define JM6_PEQ_MATH_H
#include <math.h>
#include <stdint.h>
#include <string.h>

static inline int jm6_peq_coefficients(const char *type, double frequency, double gain,
                        double q, double rate, uint32_t *out) {
    if (!isfinite(frequency) || !isfinite(gain) || !isfinite(q) || !isfinite(rate)) return 0;
    if (rate < 8000 || rate > 384000 || frequency <= 0 || frequency >= rate / 2 ||
        q <= 0 || q > 30 || gain < -24 || gain > 12) return 0;
    double w = 2 * M_PI * frequency / rate;
    double c = cos(w), s = sin(w), alpha = s / (2 * q);
    double a = pow(10, gain / 40);
    double b0, b1, b2, a0, a1, a2;

    if (strcmp(type, "peak") == 0) {
        b0 = 1 + alpha*a; b1 = -2*c; b2 = 1 - alpha*a;
        a0 = 1 + alpha/a; a1 = -2*c; a2 = 1 - alpha/a;
    } else if (strcmp(type, "lowpass") == 0) {
        b0 = (1-c)/2; b1 = 1-c; b2 = b0;
        a0 = 1+alpha; a1 = -2*c; a2 = 1-alpha;
    } else if (strcmp(type, "highpass") == 0) {
        b0 = (1+c)/2; b1 = -(1+c); b2 = b0;
        a0 = 1+alpha; a1 = -2*c; a2 = 1-alpha;
    } else if (strcmp(type, "notch") == 0) {
        b0 = 1; b1 = -2*c; b2 = 1;
        a0 = 1+alpha; a1 = -2*c; a2 = 1-alpha;
    } else if (strcmp(type, "lowshelf") == 0 || strcmp(type, "highshelf") == 0) {
        if (q > 1) return 0; // For shelves this argument is slope S.
        alpha = s/2 * sqrt((a+1/a)*(1/q-1)+2);
        double t = 2*sqrt(a)*alpha;
        if (strcmp(type, "lowshelf") == 0) {
            b0 = a*((a+1)-(a-1)*c+t);
            b1 = 2*a*((a-1)-(a+1)*c);
            b2 = a*((a+1)-(a-1)*c-t);
            a0 = (a+1)+(a-1)*c+t;
            a1 = -2*((a-1)+(a+1)*c);
            a2 = (a+1)+(a-1)*c-t;
        } else {
            b0 = a*((a+1)+(a-1)*c+t);
            b1 = -2*a*((a-1)+(a+1)*c);
            b2 = a*((a+1)+(a-1)*c-t);
            a0 = (a+1)-(a-1)*c+t;
            a1 = 2*((a-1)-(a+1)*c);
            a2 = (a+1)-(a-1)*c-t;
        }
    } else {
        return 0;
    }

    // EPOS profile format 3 uses Q22 and stores feedback with reversed sign.
    double values[] = {b0/a0, b1/a0, b2/a0, -a1/a0, -a2/a0};
    for (int i = 0; i < 5; i++) {
        long long scaled = llround(values[i] * 4194304);
        if (scaled < -8388608 || scaled > 8388607) return 0;
        out[i] = (uint32_t)(int32_t)scaled;
    }
    // A peak must be exactly 0 dB at DC (b0+b1+b2 == 1+a1+a2). Rounding each value
    // separately breaks that by several dB for low bands at high sample rates.
    if (strcmp(type, "peak") == 0)
        out[2] = (uint32_t)(4194304 - (int32_t)out[4] - (int32_t)out[0]);
    // Check the quantized second-order denominator with the Jury conditions.
    double f1 = (int32_t)out[3] / (double)4194304;
    double f2 = (int32_t)out[4] / (double)4194304;
    return 1-f1-f2 > 0 && 1+f1-f2 > 0 && 1+f2 > 0;
}

#endif
