// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cmath>
namespace MotorLimits {
constexpr unsigned long timeoutMs = 350;
constexpr float ceiling = 0.10f;
inline bool valid(float value) {
    return std::isfinite(value) && std::fabs(value) <= ceiling;
}
inline bool expired(unsigned long now, unsigned long last) {
    return now - last >= timeoutMs; // unsigned millis rollover
}
}
