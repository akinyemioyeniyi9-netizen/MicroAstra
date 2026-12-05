#pragma once
#include "registration.hpp"
#include <opencv2/core.hpp>
#include <opencv2/imgproc.hpp>
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>
namespace ma::imaging::controls {
static void check(bool pass, const char *s) {
    if (!pass) throw std::runtime_error(s);
}
static ImageView view(const cv::Mat &m) {
    return {m.data, m.cols, m.rows, m.total()};
}
static cv::Mat to3(cv::Mat x) {
    if (x.rows == 3) return x;
    cv::Mat y = cv::Mat::eye(3, 3, CV_64F);
    x.copyTo(y(cv::Rect(0, 0, 3, 2)));
    return y;
}
static cv::Mat fixture() {
    cv::Mat a(512, 384, CV_8U, cv::Scalar(130));
    cv::RNG rng(73452);
    for (int y = 24; y < a.rows - 20; y += 32)
        for (int x = 24; x < a.cols - 20; x += 32) {
            cv::Point p(x + rng.uniform(-8, 9), y + rng.uniform(-8, 9));
            cv::circle(a, p, rng.uniform(3, 11), cv::Scalar(rng.uniform(15, 245)), rng.uniform(1, 4),
                       cv::LINE_AA);
            cv::line(a, p + cv::Point(-9, -7), p + cv::Point(rng.uniform(2, 15), rng.uniform(2, 15)),
                     cv::Scalar(rng.uniform(5, 250)), 2, cv::LINE_AA);
            cv::putText(a, std::to_string(rng.uniform(10, 99)), p + cv::Point(-12, 12),
                        cv::FONT_HERSHEY_SIMPLEX, .30, cv::Scalar(rng.uniform(10, 240)), 1, cv::LINE_AA);
        }
    return a;
}
static void test(const char *name, const cv::Mat &a, cv::Mat known, bool brightness = false) {
    auto h = to3(known);
    cv::Mat b;
    cv::warpPerspective(a, b, h, a.size(), cv::INTER_LINEAR, cv::BORDER_CONSTANT);
    if (brightness) b.convertTo(b, CV_8U, .78, 22);
    auto r = registerPair(view(a), view(b));
    std::cout << name << ": " << r.reason << " matches=" << r.trainingMatches << "/" << r.validationMatches
              << "\n";
    for (auto &m : r.models)
        std::cout << m.name << " " << m.reason << " median=" << m.medianError << " overlap=" << m.overlap
                  << "\n";
    check(r.selected >= 0, "known transform must pass");
    auto &m = r.models[r.selected];
    cv::Mat fit(3, 3, CV_64F, m.transform.data());
    std::vector<cv::Point2f> p{{0, 0}, {383, 0}, {383, 511}, {0, 511}, {192, 256}}, x, y;
    cv::perspectiveTransform(p, x, h);
    cv::perspectiveTransform(p, y, fit);
    double e = 0;
    for (std::size_t i = 0; i < x.size(); ++i)
        e = std::max(e, cv::norm(x[i] - y[i]));
    std::cout << "selected " << m.name << " max known-point error " << e << " px, " << r.seconds
              << " seconds\n";
    check(e <= 3.0, "known-transform error limit");
    check(r.aligned.size() == a.total() && r.validMask.size() == a.total(), "bounded derived output");
    for (auto &tile : m.tiles)
        check(tile.pass, "four spatial gates");
}
inline void run() {
    cv::setNumThreads(1);
    auto a = fixture();
    test("translation", a, (cv::Mat_<double>(2, 3) << 1, 0, 20, 0, 1, -18));
    test("rotation and scale", a, cv::getRotationMatrix2D({192, 256}, 4, 1.04));
    test("affine", a, (cv::Mat_<double>(2, 3) << 1.02, .045, -8, -.025, .98, 10));
    test("planar perspective", a, (cv::Mat_<double>(3, 3) << 1, .03, -6, -.02, 1, 8, .00019, -.00013, 1));
    test("brightness offset", a, (cv::Mat_<double>(2, 3) << 1, 0, 8, 0, 1, -10), true);
    auto c = registerWithControl(view(a), view(a));
    check(c.selected >= 0 && c.controlAccepted, "local known transform control");
    cv::Mat flat(a.size(), CV_8U, cv::Scalar(100));
    check(registerPair(view(a), view(flat)).selected < 0, "flat target rejection");
    cv::Mat noise(a.size(), CV_8U);
    cv::RNG rng(128);
    rng.fill(noise, cv::RNG::UNIFORM, 0, 255);
    check(registerPair(view(a), view(noise)).selected < 0, "unrelated target rejection");
    auto malformed = view(a);
    malformed.bytes--;
    check(registerPair(malformed, view(a)).selected < 0, "invalid length rejection");
    cv::Mat shifted, largeShift = (cv::Mat_<double>(2, 3) << 1, 0, 190, 0, 1, 0);
    cv::warpAffine(a, shifted, largeShift, a.size());
    check(registerPair(view(a), view(shifted)).selected < 0, "low overlap rejection");
    std::cout << "Integrated imaging known-transform and rejection controls passed; physical accuracy "
                 "NOT_TESTED.\n";
}

}  // namespace ma::imaging::controls
