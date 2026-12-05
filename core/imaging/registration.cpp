#include "registration.hpp"
#include <opencv2/core.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/features2d.hpp>
#include <opencv2/calib3d.hpp>
#include <opencv2/video/tracking.hpp>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <limits>
#include <numeric>
#include <set>
#include <tuple>
#include <utility>

namespace ma::imaging {
namespace {
using Clock = std::chrono::steady_clock;
using P = cv::Point2f;
constexpr int maxSide = 1024, minSide = 64, maxFeatures = 1800;
constexpr double errorLimit = 2.5, inlierFraction = .70, minOverlap = .65;
struct Matches {
    std::vector<P> a, b;
};
bool valid(ImageView a) {
    return a.pixels && a.width >= minSide && a.height >= minSide && a.width <= maxSide &&
           a.height <= maxSide && a.bytes == static_cast<std::size_t>(a.width) * a.height;
}
double median(std::vector<double> v) {
    if (v.empty()) return -1;
    std::sort(v.begin(), v.end());
    auto n = v.size();
    return n % 2 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) * .5;
}
int quadrant(P p, int w, int h) {
    return (p.y >= h * .5f ? 2 : 0) + (p.x >= w * .5f ? 1 : 0);
}
cv::Mat matrix3(const cv::Mat &m) {
    if (m.empty()) return {};
    cv::Mat d;
    m.convertTo(d, CV_64F);
    if (d.rows == 3 && d.cols == 3) return d;
    if (d.rows != 2 || d.cols != 3) return {};
    cv::Mat h = cv::Mat::eye(3, 3, CV_64F);
    d.copyTo(h(cv::Rect(0, 0, 3, 2)));
    return h;
}
bool mapPoint(const cv::Mat &h, P p, P &q) {
    double z = h.at<double>(2, 0) * p.x + h.at<double>(2, 1) * p.y + h.at<double>(2, 2);
    if (!std::isfinite(z) || std::abs(z) < 1e-8) return false;
    double x = (h.at<double>(0, 0) * p.x + h.at<double>(0, 1) * p.y + h.at<double>(0, 2)) / z;
    double y = (h.at<double>(1, 0) * p.x + h.at<double>(1, 1) * p.y + h.at<double>(1, 2)) / z;
    if (!std::isfinite(x) || !std::isfinite(y) || std::abs(x) > 1e6 || std::abs(y) > 1e6) return false;
    q = P(static_cast<float>(x), static_cast<float>(y));
    return true;
}
std::vector<P> corners(int w, int h) {
    return {{0, 0}, {float(w - 1), 0}, {float(w - 1), float(h - 1)}, {0, float(h - 1)}};
}
bool sane(cv::Mat &h, int w, int ht) {
    if (h.empty() || !cv::checkRange(h) || std::abs(h.at<double>(2, 2)) < 1e-8) return false;
    h /= h.at<double>(2, 2);
    std::vector<P> dst;
    auto src = corners(w, ht);
    for (auto p : src) {
        double z = h.at<double>(2, 0) * p.x + h.at<double>(2, 1) * p.y + 1;
        P q;
        if (z < .55 || z > 1.8 || !mapPoint(h, p, q)) return false;
        if (std::abs(q.x - p.x) > .35 * w || std::abs(q.y - p.y) > .35 * ht) return false;
        dst.push_back(q);
    }
    double area = cv::contourArea(dst, true) / cv::contourArea(src, true);
    return cv::isContourConvex(dst) && area >= .60 && area <= 1.55 && std::abs(cv::determinant(h)) > 1e-8;
}
Matches match(const cv::Mat &a, const cv::Mat &b, bool sift) {
    cv::Ptr<cv::Feature2D> detector;
    if (sift)
        detector = cv::SIFT::create(maxFeatures);
    else
        detector = cv::ORB::create(maxFeatures);
    std::vector<cv::KeyPoint> ka, kb;
    cv::Mat da, db;
    detector->detectAndCompute(a, cv::noArray(), ka, da);
    detector->detectAndCompute(b, cv::noArray(), kb, db);
    if (da.rows < 2 || db.rows < 2) return {};
    // SIFT can return slightly more than nfeatures on tied responses; enforce the cap.
    int na = std::min(da.rows, maxFeatures), nb = std::min(db.rows, maxFeatures);
    da = da.rowRange(0, na);
    db = db.rowRange(0, nb);
    cv::BFMatcher matcher(sift ? cv::NORM_L2 : cv::NORM_HAMMING);
    std::vector<std::vector<cv::DMatch>> f, r;
    matcher.knnMatch(da, db, f, 2);
    matcher.knnMatch(db, da, r, 2);
    auto ratio = [](const std::vector<cv::DMatch> &m) {
        return m.size() == 2 && m[0].distance < .78f * m[1].distance;
    };
    Matches out;
    std::set<std::pair<int, int>> usedReference, usedMoving;
    for (const auto &v : f) {
        if (!ratio(v)) continue;
        auto m = v[0];
        if (m.trainIdx < 0 || m.trainIdx >= static_cast<int>(r.size()) || !ratio(r[m.trainIdx]) ||
            r[m.trainIdx][0].trainIdx != m.queryIdx)
            continue;
        auto p = ka[m.queryIdx].pt, q = kb[m.trainIdx].pt;
        std::pair<int, int> pa{cvRound(p.x), cvRound(p.y)}, pb{cvRound(q.x), cvRound(q.y)};
        if (usedReference.count(pa) || usedMoving.count(pb)) continue;
        usedReference.insert(pa);
        usedMoving.insert(pb);
        out.a.push_back(p);
        out.b.push_back(q);
    }
    return out;
}
std::pair<Matches, Matches> split(const Matches &all, int w, int h) {
    Matches fit, held;
    std::array<int, 4> counts{};
    // Separate keypoint correspondences per quadrant, not independent physical truth.
    for (std::size_t i = 0; i < all.a.size(); ++i) {
        auto q = quadrant(all.a[i], w, h);
        auto &dest = (counts[q]++ % 3 == 0) ? held : fit;
        dest.a.push_back(all.a[i]);
        dest.b.push_back(all.b[i]);
    }
    return {std::move(fit), std::move(held)};
}
int inliers(const cv::Mat &h, const Matches &m) {
    int n = 0;
    for (std::size_t i = 0; i < m.a.size(); ++i) {
        P p;
        if (mapPoint(h, m.a[i], p) && cv::norm(p - m.b[i]) <= errorLimit) ++n;
    }
    return n;
}
struct Stats {
    double n = 0, x = 0, y = 0, xx = 0, yy = 0, xy = 0, e = 0;
    void add(double a, double b) {
        ++n;
        x += a;
        y += b;
        xx += a * a;
        yy += b * b;
        xy += a * b;
        e += (a - b) * (a - b);
    }
    double corr() const {
        if (n < 64) return -2;
        double vx = xx - x * x / n, vy = yy - y * y / n;
        if (vx / n < .0001 || vy / n < .0001) return -2;
        return std::clamp((xy - x * y / n) / std::sqrt(vx * vy), -1., 1.);
    }
    double rmse() const { return n ? std::sqrt(e / n) : -1; }
};
Model evaluate(std::string name, cv::Mat h, const cv::Mat &a, const cv::Mat &b, const Matches &fit,
               const Matches &held) {
    Model m;
    m.name = std::move(name);
    if (!sane(h, a.cols, a.rows)) {
        m.reason = "Rejected: no bounded, nondegenerate geometric transform.";
        return m;
    }
    for (int y = 0; y < 3; ++y)
        for (int x = 0; x < 3; ++x)
            m.transform[y * 3 + x] = h.at<double>(y, x);
    m.trainingInliers = inliers(h, fit);
    std::vector<double> all;
    std::array<std::vector<double>, 4> errors;
    cv::Mat inverse = h.inv();
    // Symmetric transfer error; the inverse check guards unstable transforms.
    for (std::size_t i = 0; i < held.a.size(); ++i) {
        P p, q;
        double d = 1e6;
        if (mapPoint(h, held.a[i], p) && mapPoint(inverse, held.b[i], q))
            d = std::max(cv::norm(p - held.b[i]), cv::norm(q - held.a[i]));
        all.push_back(d);
        int t = quadrant(held.a[i], a.cols, a.rows);
        errors[t].push_back(d);
        ++m.tiles[t].matches;
        if (d <= errorLimit) {
            ++m.tiles[t].inliers;
            ++m.validationInliers;
        }
    }
    m.medianError = median(all);
    cv::Mat warped, mask;
    cv::warpPerspective(b, warped, h, a.size(), cv::INTER_LINEAR | cv::WARP_INVERSE_MAP, cv::BORDER_CONSTANT);
    cv::Mat valid(b.size(), CV_8U, cv::Scalar(255));
    cv::warpPerspective(valid, mask, h, a.size(), cv::INTER_NEAREST | cv::WARP_INVERSE_MAP,
                        cv::BORDER_CONSTANT);
    cv::erode(mask, mask, cv::Mat(), cv::Point(-1, -1), 1, cv::BORDER_CONSTANT, cv::Scalar(0));
    m.overlap = double(cv::countNonZero(mask)) / (a.rows * a.cols);
    Stats base, aligned;
    std::array<Stats, 4> tileBase, tileAligned;
    // Same valid reference support before/after; every second pixel to cap work.
    for (int y = 0; y < a.rows; y += 2)
        for (int x = 0; x < a.cols; x += 2) {
            if (!mask.at<std::uint8_t>(y, x)) continue;
            double u = a.at<std::uint8_t>(y, x) / 255., v = b.at<std::uint8_t>(y, x) / 255.,
                   z = warped.at<std::uint8_t>(y, x) / 255.;
            int t = quadrant(P(float(x), float(y)), a.cols, a.rows);
            base.add(u, v);
            aligned.add(u, z);
            tileBase[t].add(u, v);
            tileAligned[t].add(u, z);
        }
    m.baselineRMSE = base.rmse();
    m.alignedRMSE = aligned.rmse();
    m.baselineCorrelation = base.corr();
    m.alignedCorrelation = aligned.corr();
    bool allTiles = true;
    for (int t = 0; t < 4; ++t) {
        auto &tile = m.tiles[t];
        tile.medianError = median(errors[t]);
        tile.correlation = tileAligned[t].corr();
        tile.pass = tile.matches >= 2 && tile.inliers >= 2 && double(tile.inliers) / tile.matches >= .60 &&
                    tile.medianError <= errorLimit && tile.correlation >= .65 &&
                    tile.correlation >= tileBase[t].corr() - .03;
        allTiles = allTiles && tile.pass;
    }
    if (fit.a.size() < 12 || m.trainingInliers < 12 || double(m.trainingInliers) / fit.a.size() < .50)
        m.reason = "Rejected: inadequate robust fitting support.";
    else if (held.a.size() < 8 || double(m.validationInliers) / held.a.size() < inlierFraction ||
             m.medianError > errorLimit)
        m.reason = "Rejected: held-out transfer error or inlier coverage.";
    else if (m.overlap < minOverlap)
        m.reason = "Rejected: inadequate valid overlap.";
    else if (m.alignedCorrelation < .75 || m.alignedCorrelation < m.baselineCorrelation - .01)
        m.reason = "Rejected: normalized image-domain agreement.";
    else if (!allTiles)
        m.reason = "Rejected: one or more spatial regions lack reliable support.";
    else {
        m.pass = true;
        m.reason = "Passed provisional geometric and spatial guards; not calibrated ground truth.";
    }
    return m;
}
cv::Mat translation(const Matches &fit) {
    std::vector<double> x, y;
    for (std::size_t i = 0; i < fit.a.size(); ++i) {
        x.push_back(fit.b[i].x - fit.a[i].x);
        y.push_back(fit.b[i].y - fit.a[i].y);
    }
    return (cv::Mat_<double>(3, 3) << 1, 0, median(x), 0, 1, median(y), 0, 0, 1);
}
cv::Mat asMat(const Model &m) {
    return cv::Mat(3, 3, CV_64F, const_cast<double *>(m.transform.data())).clone();
}
Report analyze(const cv::Mat &a, const cv::Mat &b) {
    Report r;
    r.width = a.cols;
    r.height = a.rows;
    r.version = CV_VERSION;
    cv::Scalar mean, sd;
    cv::meanStdDev(a, mean, sd);
    if (sd[0] < 3) {
        r.reason = "Rejected: insufficient reference texture.";
        return r;
    }
    cv::meanStdDev(b, mean, sd);
    if (sd[0] < 3) {
        r.reason = "Rejected: insufficient moving texture.";
        return r;
    }
    cv::Mat af, bf, window;
    a.convertTo(af, CV_32F);
    b.convertTo(bf, CV_32F);
    cv::createHanningWindow(window, a.size(), CV_32F);
    auto phase = cv::phaseCorrelate(af, bf, window, &r.phaseResponse);
    r.phaseAvailable = std::isfinite(phase.x) && std::isfinite(phase.y) && std::isfinite(r.phaseResponse);
    if (r.phaseAvailable) {
        r.phaseX = phase.x;
        r.phaseY = phase.y;
    }
    auto sift = match(a, b, true), orb = match(a, b, false);
    r.siftMatches = int(sift.a.size());
    r.orbMatches = int(orb.a.size());
    // Select detector by support before fitting, not by eventual residual.
    auto coverage = [&](const Matches &m) {
        std::array<int, 4> n{};
        for (auto p : m.a)
            ++n[quadrant(p, a.cols, a.rows)];
        return *std::min_element(n.begin(), n.end());
    };
    bool preferSift = r.siftMatches >= 24 && (coverage(sift) >= 6 || coverage(sift) >= coverage(orb));
    auto [fit, held] = split(preferSift ? sift : orb, a.cols, a.rows);
    r.detector = preferSift ? "SIFT" : "ORB";
    r.trainingMatches = int(fit.a.size());
    r.validationMatches = int(held.a.size());
    if (fit.a.size() < 12 || held.a.size() < 8) {
        r.reason = "Rejected: insufficient reciprocal feature correspondences.";
        return r;
    }
    auto attempt = [&](std::string name, auto fn) {
        try {
            r.models.push_back(evaluate(name, matrix3(fn()), a, b, fit, held));
        } catch (const cv::Exception &) {
            Model m;
            m.name = name;
            m.reason = "Rejected: estimator or warp failed.";
            r.models.push_back(std::move(m));
        }
    };
    attempt("Translation", [&] { return translation(fit); });
    attempt("Similarity", [&] {
        return cv::estimateAffinePartial2D(fit.a, fit.b, cv::noArray(), cv::RANSAC, 2.5, 1500, .99, 10);
    });
    attempt("Affine", [&] {
        return cv::estimateAffine2D(fit.a, fit.b, cv::noArray(), cv::RANSAC, 2.5, 1500, .99, 10);
    });
    attempt("Planar homography",
            [&] { return cv::findHomography(fit.a, fit.b, cv::USAC_MAGSAC, 2.5, cv::noArray(), 1500, .99); });
    // Prefer simplest acceptable model; complexity must earn substantial internal transfer-error improvement.
    for (int i = 0; i < int(r.models.size()); ++i) {
        auto &m = r.models[i];
        if (!m.pass) continue;
        if (r.selected < 0 || (m.medianError <= .8 * r.models[r.selected].medianError &&
                               r.models[r.selected].medianError - m.medianError >= .30))
            r.selected = i;
    }
    if (r.selected < 0) {
        r.reason = "No geometry passed the prototype verification gates.";
        return r;
    }
    auto &selected = r.models[r.selected];
    cv::Mat h = asMat(selected), warped, mask;
    cv::warpPerspective(b, warped, h, a.size(), cv::INTER_LINEAR | cv::WARP_INVERSE_MAP, cv::BORDER_CONSTANT);
    cv::Mat valid(b.size(), CV_8U, cv::Scalar(255));
    cv::warpPerspective(valid, mask, h, a.size(), cv::INTER_NEAREST | cv::WARP_INVERSE_MAP,
                        cv::BORDER_CONSTANT);
    cv::erode(mask, mask, cv::Mat(), cv::Point(-1, -1), 1, cv::BORDER_CONSTANT, cv::Scalar(0));
    warped.setTo(0, mask == 0);
    r.aligned.assign(warped.datastart, warped.dataend);
    r.validMask.assign(mask.datastart, mask.dataend);
    r.reason = "Geometric candidate passed internal engineering checks; physical accuracy not established.";
    // ECC is exploratory only: its fit uses the image intensities and is not independent of validation
    // pixels. Never replaces selected geometry or overrides a rejection.
    try {
        cv::Mat warp;
        int motion = r.selected == 0 ? cv::MOTION_TRANSLATION
                                     : (r.selected == 3 ? cv::MOTION_HOMOGRAPHY : cv::MOTION_AFFINE);
        if (motion == cv::MOTION_HOMOGRAPHY)
            h.convertTo(warp, CV_32F);
        else
            h(cv::Rect(0, 0, 3, 2)).convertTo(warp, CV_32F);
        double ecc = cv::findTransformECC(
            a, b, warp, motion, cv::TermCriteria(cv::TermCriteria::COUNT | cv::TermCriteria::EPS, 30, 1e-5),
            cv::noArray(), 5);
        auto refined = evaluate("Exploratory ECC", matrix3(warp), a, b, fit, held);
        if (std::isfinite(ecc)) {
            r.ecc = ecc;
            r.eccMedianError = refined.medianError;
            r.eccReason = refined.reason;
        }
    } catch (const cv::Exception &) {
        r.eccReason = "ECC refinement did not converge; selected geometry unchanged.";
    }
    return r;
}
}  // namespace
Report registerPair(ImageView reference, ImageView moving) {
    auto start = Clock::now();
    Report r;
    r.version = CV_VERSION;
    if (!valid(reference) || !valid(moving) || reference.width != moving.width ||
        reference.height != moving.height) {
        r.reason = "Rejected: input bounds or dimensions.";
        return r;
    }
    try {
        cv::Mat a(reference.height, reference.width, CV_8UC1, const_cast<std::uint8_t *>(reference.pixels));
        cv::Mat b(moving.height, moving.width, CV_8UC1, const_cast<std::uint8_t *>(moving.pixels));
        r = analyze(a, b);
    } catch (const cv::Exception &) {
        r = Report{};
        r.version = CV_VERSION;
        r.reason = "Rejected: native imaging operation failed.";
    } catch (const std::exception &) {
        r = Report{};
        r.version = CV_VERSION;
        r.reason = "Rejected: native resource failure.";
    }
    r.seconds = std::chrono::duration<double>(Clock::now() - start).count();
    return r;
}
Report registerWithControl(ImageView reference, ImageView moving) {
    auto r = registerPair(reference, moving);
    if (!valid(reference)) return r;
    try {
        cv::Mat a(reference.height, reference.width, CV_8UC1, const_cast<std::uint8_t *>(reference.pixels)),
            synthetic;
        cv::Mat known = cv::getRotationMatrix2D(P(reference.width * .5f, reference.height * .5f), 2.0, 1.015);
        known.at<double>(0, 2) += 4;
        known.at<double>(1, 2) -= 7;
        cv::warpAffine(a, synthetic, known, a.size(), cv::INTER_LINEAR, cv::BORDER_CONSTANT);
        auto control =
            registerPair(reference, {synthetic.data, reference.width, reference.height, synthetic.total()});
        r.controlReason = control.reason;
        if (control.selected >= 0) {
            auto truth = matrix3(known), estimated = asMat(control.models[control.selected]);
            double e = 0;
            for (auto p : corners(reference.width, reference.height)) {
                P x, y;
                if (!mapPoint(truth, p, x) || !mapPoint(estimated, p, y)) {
                    e = 1e6;
                    break;
                }
                e = std::max(e, cv::norm(x - y));
            }
            r.controlMaxError = e;
            r.controlAccepted = e <= 3.0;
        }
    } catch (const std::exception &) {
        r.controlReason = "Known-transform control could not be evaluated.";
    }
    return r;
}
}  // namespace ma::imaging
