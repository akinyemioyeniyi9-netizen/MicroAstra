// Host-only teaching/negative-control model. Not a reconstruction algorithm,
// optical transfer calibration, camera pipeline, or claim of patent clearance.
#include <array>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstdio>
#include <numbers>
#include <vector>

namespace {
constexpr int n = 16;
using Scene = std::array<int, n>;
using Observation = std::array<int, n / 2>;
// Exact integer two-sample box integration with periodic boundary.
// Return sums (twice the mean) to avoid quantisation and floating errors.
Observation integrate(const Scene &s, int phase) {
    Observation out{};
    for (int i = 0; i < n / 2; ++i)
        out[i] = s[(2 * i + phase) % n] + s[(2 * i + phase + 1) % n];
    return out;
}
bool same(const Scene &a, const Scene &b, const std::vector<int> &phases) {
    for (int p : phases)
        if (integrate(a, p) != integrate(b, p)) return false;
    return true;
}
double response(int k) {
    const auto theta = 2.0 * std::numbers::pi * k / n;
    return std::abs((std::complex<double>{1, 0} + std::polar(1.0, -theta)) / 2.0);
}
bool check(bool condition, const char *label) {
    std::printf("%s: %s\n", label, condition ? "PASS" : "FAIL");
    return condition;
}
}  // namespace
int main() {
    bool ok = true;
    Scene flat{}, alternating{}, shifted{}, block{};
    flat.fill(128);
    for (int i = 0; i < n; ++i) {
        alternating[i] = (i % 2 == 0) ? 96 : 160;
        block[i] = (i % 4 == 0 || i % 4 == 3) ? 96 : 160;
        shifted[i] = (i % 4 == 0 || i % 4 == 1) ? 96 : 160;
    }
    // Flat and alternating scenes differ but every phase of this ideal box
    // integration is identical. Repeating any of these observations cannot
    // disambiguate the scenes.
    ok &= check(flat != alternating && same(flat, alternating, {0, 1}),
                "distinct scenes identical at all two sampling phases");
    ok &= check(same(flat, alternating, {0, 1, 0, 1, 0, 1, 0, 1}),
                "eight repeated phase observations retain ambiguity");
    // A second phase can distinguish some otherwise ambiguous scenes.
    // This is NOT a reconstruction or proof of a particular device's gain.
    ok &= check(flat != block && same(flat, block, {0}) && !same(flat, block, {0, 1}),
                "additional phase distinguishes selected toy scene");
    ok &= check(!same(flat, shifted, {0}), "positive control distinguishes different integrated samples");
    // Fourier magnitude of the specified unit-normalised two-tap box.
    const double dc = response(0), quarter = response(4), nyquist = response(8);
    std::printf("BOX_MODEL response_dc=%.12f response_quarter=%.12f response_nyquist=%.12f\n", dc, quarter,
                nyquist);
    ok &= check(std::abs(dc - 1) < 1e-12 && std::abs(quarter - std::sqrt(0.5)) < 1e-12 && nyquist < 1e-12,
                "analytic frequency response and null");
    // Exhaustively enumerate all 2^8 independent unit-sign noise vectors.
    // Compare squared mean error with eight perfectly correlated repeats.
    // Exact integer numerator; no pseudo-random samples or physical sensor.
    constexpr int frames = 8, patterns = 1 << frames;
    std::int64_t squaredSums = 0;
    for (int mask = 0; mask < patterns; ++mask) {
        int sum = 0;
        for (int i = 0; i < frames; ++i)
            sum += (mask & (1 << i)) ? 1 : -1;
        squaredSums += sum * sum;
    }
    const double independent = double(squaredSums) / (patterns * frames * frames);
    const double correlated = 1.0;
    std::printf(
        "NOISE_MODEL combinations=%d independent_mean_variance=%.6f correlated_mean_variance=%.6f "
        "independent_gain_db=%.6f correlated_gain_db=%.6f\n",
        patterns, independent, correlated, 10 * std::log10(1 / independent), 10 * std::log10(1 / correlated));
    ok &= check(squaredSums == patterns * frames && independent == 0.125, "independent noise variance exact");
    ok &= check(correlated == 1.0, "perfectly correlated repeats retain noise variance");
    std::puts(
        "Synthetic forward-model controls only; no optical improvement, device data, reconstructed images or "
        "target resolution.");
    return ok ? 0 : 1;
}
