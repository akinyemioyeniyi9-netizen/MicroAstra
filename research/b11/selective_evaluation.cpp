// Host-only metric reference. Handwritten synthetic prediction records;
// no trained model, real observations, inferred confidence or production thresholds.
#include <array>
#include <cstdint>
#include <cstdio>
#include <cmath>
#include <limits>
#include <set>
#include <vector>
enum class Label { unknown, a, b };
struct Record {
    unsigned id;
    Label truth, prediction;
    double score;
    bool evidence;
};
struct Metrics {
    unsigned total = 0, known = 0, unknown = 0, accepted = 0, correct = 0, wrongKnown = 0, wrongUnknown = 0,
             abstainedKnown = 0, abstainedUnknown = 0;
    double brierSum = 0;
};
bool known(Label l) {
    return l == Label::a || l == Label::b;
}
bool valid(Label l) {
    return known(l) || l == Label::unknown;
}
bool evaluate(const std::vector<Record> &rows, double threshold, Metrics &result) {
    result = {};
    if (rows.empty() || !std::isfinite(threshold) || threshold < 0 || threshold > 1) return false;
    Metrics m{};
    std::set<unsigned> seen;
    for (const auto &r : rows) {
        if (!seen.insert(r.id).second || !valid(r.truth) || !valid(r.prediction) || !std::isfinite(r.score) ||
            r.score < 0 || r.score > 1)
            return false;
        ++m.total;
        const bool inDomain = known(r.truth);
        if (inDomain)
            ++m.known;
        else
            ++m.unknown;
        // Score is a supplied test value, not a validated probability.
        // Brier reference is for correctness of the proposed label on ALL rows.
        const bool right = inDomain && r.prediction == r.truth;
        const double error = r.score - (right ? 1.0 : 0.0);
        m.brierSum += error * error;
        // Truth is used for scoring only, never for the acceptance decision.
        const bool accept = r.evidence && known(r.prediction) && r.score >= threshold;
        if (accept) {
            ++m.accepted;
            if (right)
                ++m.correct;
            else if (inDomain)
                ++m.wrongKnown;
            else
                ++m.wrongUnknown;
        } else if (inDomain)
            ++m.abstainedKnown;
        else
            ++m.abstainedUnknown;
    }
    result = m;
    return true;
}
bool near(double a, double b) {
    return std::abs(a - b) < 1e-12;
}
bool check(bool b, const char *name) {
    std::printf("%s: %s\n", name, b ? "PASS" : "FAIL");
    return b;
}
void report(double threshold, const Metrics &m) {
    std::printf(
        "SELECTIVE threshold=%.2f total=%u known=%u unknown=%u accepted=%u correct=%u wrong_known=%u "
        "wrong_unknown=%u abstained_known=%u abstained_unknown=%u coverage=%.6f ",
        threshold, m.total, m.known, m.unknown, m.accepted, m.correct, m.wrongKnown, m.wrongUnknown,
        m.abstainedKnown, m.abstainedUnknown, double(m.accepted) / m.total);
    if (m.accepted)
        std::printf("accepted_accuracy=%.6f ", double(m.correct) / m.accepted);
    else
        std::printf("accepted_accuracy=undefined ");
    if (m.unknown)
        std::printf("unknown_false_accept_rate=%.6f ", double(m.wrongUnknown) / m.unknown);
    else
        std::printf("unknown_false_accept_rate=undefined ");
    std::printf("brier_all=%.6f\n", m.brierSum / m.total);
}
int main() {
    // Thresholds and rows are fixed reference fixtures, not model predictions.
    const std::vector<Record> rows = {
        {1, Label::a, Label::a, .98, true},       {2, Label::b, Label::b, .90, true},
        {3, Label::a, Label::b, .85, true},       {4, Label::unknown, Label::a, .95, true},
        {5, Label::unknown, Label::b, .40, true}, {6, Label::a, Label::a, .99, false},
        {7, Label::b, Label::unknown, .99, true}, {8, Label::b, Label::b, .60, true}};
    Metrics m{};
    bool ok = true;
    bool evaluated = evaluate(rows, .80, m);
    ok &= check(evaluated && m.total == 8 && m.known == 6 && m.unknown == 2 && m.accepted == 4 &&
                    m.correct == 2 && m.wrongKnown == 1 && m.wrongUnknown == 1 && m.abstainedKnown == 3 &&
                    m.abstainedUnknown == 1,
                "mixed outcomes and abstention denominators");
    if (evaluated) report(.80, m);
    evaluated = evaluate(rows, .96, m);
    ok &= check(evaluated && m.accepted == 1 && m.correct == 1 && m.wrongKnown == 0 && m.wrongUnknown == 0 &&
                    m.abstainedKnown == 5 && m.abstainedUnknown == 2,
                "stricter threshold reduces coverage");
    if (evaluated) report(.96, m);
    evaluated = evaluate(rows, 1.0, m);
    ok &= check(evaluated && m.accepted == 0 && m.abstainedKnown == 6 && m.abstainedUnknown == 2,
                "all abstain and undefined accepted accuracy");
    if (evaluated) report(1.0, m);
    // Independent analytic squared errors, all rows, including abstentions.
    constexpr double oracle =
        (.02 * .02 + .10 * .10 + .85 * .85 + .95 * .95 + .40 * .40 + .01 * .01 + .99 * .99 + .40 * .40) / 8;
    ok &= check(evaluated && near(m.brierSum / 8, oracle), "all-record Brier arithmetic");
    ok &= check(evaluate({{1, Label::a, Label::a, .9, true}}, .9, m) && m.accepted == 1,
                "inclusive threshold boundary");
    ok &= check(
        evaluate({{1, Label::a, Label::a, 1, false}, {2, Label::unknown, Label::unknown, 1, true}}, 0, m) &&
            m.accepted == 0,
        "missing evidence and unknown proposal abstain even at maximum score");
    auto bad = rows;
    bad.push_back(rows.front());
    ok &= check(!evaluate(bad, .8, m) && m.total == 0, "duplicate id rejected without partial metrics");
    bad = rows;
    bad.back().score = std::numeric_limits<double>::quiet_NaN();
    ok &= check(!evaluate(bad, .8, m) && m.total == 0, "nonfinite score rejected");
    bad = rows;
    bad.back().score = 1.01;
    ok &= check(!evaluate(bad, .8, m) && m.total == 0, "out-of-range score rejected");
    bad = rows;
    bad.back().prediction = static_cast<Label>(99);
    ok &= check(!evaluate(bad, .8, m) && m.total == 0, "invalid label rejected");
    ok &= check(!evaluate({}, .8, m) && !evaluate(rows, -.1, m) &&
                    !evaluate(rows, std::numeric_limits<double>::infinity(), m),
                "empty data and invalid threshold rejected");
    std::puts(
        "Synthetic metric fixtures only; no model, held-out scientific accuracy, calibrated confidence, "
        "offline mobile inference or production threshold.");
    return ok ? 0 : 1;
}
