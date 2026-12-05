#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace ma::imaging {
// Ref -> moving coordinate convention. Bounded decoded grayscale inputs, not sensor data.
// The result is research evidence only and does not enable scientific functionality.
struct ImageView {
    const std::uint8_t *pixels = nullptr;
    int width = 0, height = 0;
    std::size_t bytes = 0;
};
struct Tile {
    int matches = 0, inliers = 0;
    double medianError = -1, correlation = -2;
    bool pass = false;
};
struct Model {
    std::string name, reason;
    bool pass = false;
    std::array<double, 9> transform{1, 0, 0, 0, 1, 0, 0, 0, 1};
    int trainingInliers = 0, validationInliers = 0;
    double overlap = 0, medianError = -1, baselineRMSE = -1, alignedRMSE = -1;
    double baselineCorrelation = -2, alignedCorrelation = -2;
    std::array<Tile, 4> tiles{};
};
struct Report {
    std::string reason, detector, version;
    int width = 0, height = 0, siftMatches = 0, orbMatches = 0;
    int trainingMatches = 0, validationMatches = 0, selected = -1;
    double phaseX = 0, phaseY = 0, phaseResponse = 0, seconds = 0;
    bool phaseAvailable = false;
    double ecc = -1, eccMedianError = -1;
    std::string eccReason;
    std::vector<Model> models;
    std::vector<std::uint8_t> aligned, validMask;
    // Input-domain synthetic transform control; not physical ground truth.
    bool controlAccepted = false;
    double controlMaxError = -1;
    std::string controlReason;
};
Report registerPair(ImageView reference, ImageView moving);
Report registerWithControl(ImageView reference, ImageView moving);
}  // namespace ma::imaging
