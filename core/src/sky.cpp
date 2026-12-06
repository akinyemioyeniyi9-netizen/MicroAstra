// B25 offline sky positions and pointing identification. Low-precision analytic ephemerides:
//  - Sun: Astronomical Almanac low-precision formulae (about 0.01 degree).
//  - Moon: main periodic terms of the Astronomical Almanac low-precision series (about 0.3 degree),
//  topocentric.
//  - Planets: Keplerian mean elements and rates valid 1800-2050 (E. M. Standish, JPL, "Approximate Positions
//  of
//    the Planets", table 1), Earth from the Earth-Moon barycentre; light time ignored.
//  - Visual magnitudes: formulae as used by Astronomy Engine 2.1.19 (MIT, Don Cross), which cites Mallama &
//    Hilton 2018 and, for Saturn's rings, Paul Schlyter.
//  - Stars: J2000 catalogue (bright_stars.inc) precessed to date with the IAU 1976 angles.
// Geometric altitude, no refraction, nutation or aberration. Checked against Astronomy Engine in
// validation/b25.
#include "engine_internal.h"
#include "microastra.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kD2R = kPi / 180.0;
constexpr double kR2D = 180.0 / kPi;
constexpr double kTtMinusUtc = 69.2;            // seconds; Delta T for the 2020s
constexpr double kEarthRadiiPerAu = 23454.78;   // 149597870.7 km / 6378.14 km
constexpr double kObliquityJ2000 = 23.4392911;  // degrees
constexpr double kIdentifyMagnitude = 4.5;
constexpr double kIdentifyGap = 1.0;
constexpr double kSunMargin = 15.0;
constexpr double kMaxIdentifyRadius = 20.0;  // wider circles only list candidates

struct CatalogueStar {
    int32_t hip;
    double ra, dec, mag;
    const char *name;
};

const CatalogueStar kCatalogue[] = {
#include "bright_stars.inc"
};
constexpr uint32_t kCatalogueSize = sizeof(kCatalogue) / sizeof(kCatalogue[0]);

struct Vec {
    double x, y, z;
};

double norm360(double a) {
    a = std::fmod(a, 360.0);
    return a < 0 ? a + 360.0 : a;
}

double sind(double a) {
    return std::sin(a * kD2R);
}
double cosd(double a) {
    return std::cos(a * kD2R);
}

// Days from J2000.0 (TT) and Julian centuries.
struct Time {
    double d_ut, d_tt, t;
};

Time when(double unix_seconds) {
    const double d_ut = unix_seconds / 86400.0 + 2440587.5 - 2451545.0;
    const double d_tt = d_ut + kTtMinusUtc / 86400.0;
    return {d_ut, d_tt, d_tt / 36525.0};
}

// Greenwich mean sidereal time, degrees (IAU 1982).
double gmst(const Time &tm) {
    const double t = tm.d_ut / 36525.0;
    return norm360(280.46061837 + 360.98564736629 * tm.d_ut + 0.000387933 * t * t - t * t * t / 38710000.0);
}

// Mean equator and equinox of J2000 to those of date (IAU 1976 precession).
Vec precess(const Vec &v, double t) {
    const double zeta = (2306.2181 * t + 0.30188 * t * t + 0.017998 * t * t * t) / 3600.0 * kD2R;
    const double z = (2306.2181 * t + 1.09468 * t * t + 0.018203 * t * t * t) / 3600.0 * kD2R;
    const double th = (2004.3109 * t - 0.42665 * t * t - 0.041833 * t * t * t) / 3600.0 * kD2R;
    const double cz = std::cos(zeta), sz = std::sin(zeta), cZ = std::cos(z), sZ = std::sin(z),
                 ct = std::cos(th), st = std::sin(th);
    return {(cz * cZ * ct - sz * sZ) * v.x + (-sz * cZ * ct - cz * sZ) * v.y + (-st * cZ) * v.z,
            (cz * sZ * ct + sz * cZ) * v.x + (-sz * sZ * ct + cz * cZ) * v.y + (-st * sZ) * v.z,
            (cz * st) * v.x + (-sz * st) * v.y + ct * v.z};
}

Vec from_spherical(double lon_deg, double lat_deg, double r) {
    return {r * cosd(lat_deg) * cosd(lon_deg), r * cosd(lat_deg) * sind(lon_deg), r * sind(lat_deg)};
}

// Ecliptic to equatorial rotation for obliquity eps (degrees).
Vec ecliptic_to_equatorial(const Vec &v, double eps) {
    const double c = cosd(eps), s = sind(eps);
    return {v.x, c * v.y - s * v.z, s * v.y + c * v.z};
}

double length(const Vec &v) {
    return std::sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
}

void equatorial_angles(const Vec &v, double &ra, double &dec) {
    ra = norm360(std::atan2(v.y, v.x) * kR2D);
    dec = std::atan2(v.z, std::hypot(v.x, v.y)) * kR2D;
}

// Equatorial of date to horizontal: azimuth from north through east, geometric altitude.
void horizontal(double ra, double dec, double lst, double lat, double &az, double &alt) {
    const double h = (lst - ra) * kD2R, d = dec * kD2R, p = lat * kD2R;
    const double sin_alt = std::sin(p) * std::sin(d) + std::cos(p) * std::cos(d) * std::cos(h);
    alt = std::asin(std::clamp(sin_alt, -1.0, 1.0)) * kR2D;
    az = norm360(std::atan2(-std::cos(d) * std::sin(h),
                            std::sin(d) * std::cos(p) - std::cos(d) * std::cos(h) * std::sin(p)) *
                 kR2D);
}

double separation(double az0, double alt0, double az1, double alt1) {
    const Vec a = from_spherical(az0, alt0, 1), b = from_spherical(az1, alt1, 1);
    const Vec c{a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
    return std::atan2(length(c), a.x * b.x + a.y * b.y + a.z * b.z) * kR2D;
}

// Sun: geocentric apparent ecliptic longitude (degrees) and distance (AU).
void sun_ecliptic(double d, double &lambda, double &r) {
    const double l = norm360(280.460 + 0.9856474 * d), g = norm360(357.528 + 0.9856003 * d);
    lambda = norm360(l + 1.915 * sind(g) + 0.020 * sind(2 * g));
    r = 1.00014 - 0.01671 * cosd(g) - 0.00014 * cosd(2 * g);
}

double obliquity(double d) {
    return 23.439 - 0.0000004 * d;
}

struct Elements {
    double a, da, e, de, i, di, l, dl, w, dw, node, dnode;
};

// Standish table 1 (1800-2050): a (AU), e, I, L, longitude of perihelion, longitude of node (deg) and rates
// per Julian century. Index 0 is the Earth-Moon barycentre.
const Elements kElements[] = {
    {1.00000261, 0.00000562, 0.01671123, -0.00004392, -0.00001531, -0.01294668, 100.46457166, 35999.37244981,
     102.93768193, 0.32327364, 0.0, 0.0},
    {0.38709927, 0.00000037, 0.20563593, 0.00001906, 7.00497902, -0.00594749, 252.25032350, 149472.67411175,
     77.45779628, 0.16047689, 48.33076593, -0.12534081},
    {0.72333566, 0.00000390, 0.00677672, -0.00004107, 3.39467605, -0.00078890, 181.97909950, 58517.81538729,
     131.60246718, 0.00268329, 76.67984255, -0.27769418},
    {1.52371034, 0.00001847, 0.09339410, 0.00007882, 1.84969142, -0.00813131, -4.55343205, 19140.30268499,
     -23.94362959, 0.44441088, 49.55953891, -0.29257343},
    {5.20288700, -0.00011607, 0.04838624, -0.00013253, 1.30439695, -0.00183714, 34.39644051, 3034.74612775,
     14.72847983, 0.21252668, 100.47390909, 0.20469106},
    {9.53667594, -0.00125060, 0.05386179, -0.00050991, 2.48599187, 0.00193609, 49.95424423, 1222.49362201,
     92.59887831, -0.41897216, 113.66242448, -0.28867794},
    {19.18916464, -0.00196176, 0.04725744, -0.00004397, 0.77263783, -0.00242939, 313.23810451, 428.48202785,
     170.95427630, 0.40805281, 74.01692503, 0.04240589},
    {30.06992276, 0.00026291, 0.00859048, 0.00005105, 1.77004347, 0.00035372, -55.12002969, 218.45945325,
     44.96476227, -0.32241464, 131.78422574, -0.00508664},
};

// Heliocentric ecliptic J2000 position (AU) from mean elements at t Julian centuries.
Vec heliocentric(const Elements &k, double t) {
    const double a = k.a + k.da * t, e = k.e + k.de * t, inc = (k.i + k.di * t) * kD2R;
    const double l = k.l + k.dl * t, w = k.w + k.dw * t, node = k.node + k.dnode * t;
    const double arg = (w - node) * kD2R, n = node * kD2R;
    double m = norm360(l - w);
    if (m > 180) m -= 360;
    m *= kD2R;
    double big_e = m + e * std::sin(m);
    for (int it = 0; it < 30; ++it) {
        const double step = (big_e - e * std::sin(big_e) - m) / (1 - e * std::cos(big_e));
        big_e -= step;
        if (std::fabs(step) < 1e-12) break;
    }
    const double xp = a * (std::cos(big_e) - e), yp = a * std::sqrt(1 - e * e) * std::sin(big_e);
    const double cw = std::cos(arg), sw = std::sin(arg), cn = std::cos(n), sn = std::sin(n),
                 ci = std::cos(inc), si = std::sin(inc);
    return {(cw * cn - sw * sn * ci) * xp + (-sw * cn - cw * sn * ci) * yp,
            (cw * sn + sw * cn * ci) * xp + (-sw * sn + cw * cn * ci) * yp, (sw * si) * xp + (cw * si) * yp};
}

double phase_angle(double r_sun, double r_body_sun, double r_body_earth) {
    const double c = (r_body_sun * r_body_sun + r_body_earth * r_body_earth - r_sun * r_sun) /
                     (2 * r_body_sun * r_body_earth);
    return std::acos(std::clamp(c, -1.0, 1.0)) * kR2D;
}

double planet_magnitude(int body, double phase, double r, double delta, const Vec &geo_ecliptic,
                        double d_tt) {
    double c0 = 0, c1 = 0, c2 = 0, c3 = 0;
    switch (body) {
        case MA_SKY_MERCURY:
            c0 = -0.60, c1 = 4.98, c2 = -4.88, c3 = 3.02;
            break;
        case MA_SKY_VENUS:
            if (phase < 163.6)
                c0 = -4.47, c1 = 1.03, c2 = 0.57, c3 = 0.13;
            else
                c0 = 0.98, c1 = -1.02;
            break;
        case MA_SKY_MARS:
            c0 = -1.52, c1 = 1.60;
            break;
        case MA_SKY_JUPITER:
            c0 = -9.40, c1 = 0.50;
            break;
        case MA_SKY_URANUS:
            c0 = -7.19, c1 = 0.25;
            break;
        case MA_SKY_NEPTUNE:
            c0 = -6.87;
            break;
        case MA_SKY_SATURN: {
            const double lat = std::atan2(geo_ecliptic.z, std::hypot(geo_ecliptic.x, geo_ecliptic.y));
            const double lon = std::atan2(geo_ecliptic.y, geo_ecliptic.x);
            const double ir = 28.06 * kD2R, nr = (169.51 + 3.82e-5 * d_tt) * kD2R;
            const double tilt =
                std::asin(std::sin(lat) * std::cos(ir) - std::cos(lat) * std::sin(ir) * std::sin(lon - nr));
            const double s = std::sin(std::fabs(tilt));
            return -9.0 + 0.044 * phase + s * (-2.6 + 1.2 * s) + 5 * std::log10(r * delta);
        }
        default:
            return 0;
    }
    const double x = phase / 100.0;
    return c0 + x * (c1 + x * (c2 + x * c3)) + 5 * std::log10(r * delta);
}

bool valid_observer(const ma_observer_v1 *o) {
    return o && o->struct_size >= sizeof(ma_observer_v1) && o->abi_version == MA_ABI_VERSION &&
           std::isfinite(o->latitude_deg) && std::isfinite(o->longitude_deg) && o->latitude_deg >= -90 &&
           o->latitude_deg <= 90 && o->longitude_deg >= -180 && o->longitude_deg <= 360;
}

bool valid_object(const ma_sky_object_v1 *o) {
    return o && o->struct_size >= sizeof(ma_sky_object_v1) && o->abi_version == MA_ABI_VERSION;
}

ma_sky_object_v1 blank() {
    ma_sky_object_v1 o{};
    o.struct_size = sizeof(ma_sky_object_v1);
    o.abi_version = MA_ABI_VERSION;
    o.catalogue = -1;
    return o;
}

// Body position; unix_seconds and the observer are already validated.
ma_sky_object_v1 body_position(int32_t body, double unix_seconds, const ma_observer_v1 &obs) {
    const Time tm = when(unix_seconds);
    const double lst = norm360(gmst(tm) + obs.longitude_deg);
    ma_sky_object_v1 o = blank();
    o.kind = body;
    o.id = body;
    double lambda_sun, r_sun;
    sun_ecliptic(tm.d_tt, lambda_sun, r_sun);
    const double eps = obliquity(tm.d_tt);
    Vec eq{};
    if (body == MA_SKY_SUN) {
        eq = ecliptic_to_equatorial(from_spherical(lambda_sun, 0, r_sun), eps);
        o.magnitude = -26.74;
        o.distance_au = r_sun;
    } else if (body == MA_SKY_MOON) {
        const double t = tm.t;
        const double lon = 218.32 + 481267.881 * t + 6.29 * sind(135.0 + 477198.87 * t) -
                           1.27 * sind(259.3 - 413335.36 * t) + 0.66 * sind(235.7 + 890534.22 * t) +
                           0.21 * sind(269.9 + 954397.74 * t) - 0.19 * sind(357.5 + 35999.05 * t) -
                           0.11 * sind(186.5 + 966404.03 * t);
        const double lat = 5.13 * sind(93.3 + 483202.02 * t) + 0.28 * sind(228.2 + 960400.89 * t) -
                           0.28 * sind(318.3 + 6003.15 * t) - 0.17 * sind(217.6 - 407332.21 * t);
        const double par = 0.9508 + 0.0518 * cosd(135.0 + 477198.87 * t) +
                           0.0095 * cosd(259.3 - 413335.36 * t) + 0.0078 * cosd(235.7 + 890534.22 * t) +
                           0.0028 * cosd(269.9 + 954397.74 * t);
        const double r_earth = 1.0 / sind(par);  // Earth radii
        const Vec geo = ecliptic_to_equatorial(from_spherical(norm360(lon), lat, r_earth), eps);
        // Topocentric: subtract the observer (spherical Earth, radius 1).
        const Vec site = from_spherical(lst, obs.latitude_deg, 1.0);
        eq = {geo.x - site.x, geo.y - site.y, geo.z - site.z};
        const double delta = length(eq) / kEarthRadiiPerAu;
        // Phase angle from the elongation of the Moon from the Sun.
        const Vec sun = ecliptic_to_equatorial(from_spherical(lambda_sun, 0, 1), eps);
        const Vec moon_dir{geo.x / r_earth, geo.y / r_earth, geo.z / r_earth};
        const double elong =
            std::acos(std::clamp(sun.x * moon_dir.x + sun.y * moon_dir.y + sun.z * moon_dir.z, -1.0, 1.0));
        const double phase = std::atan2(r_sun * std::sin(elong), delta - r_sun * std::cos(elong)) * kR2D;
        const double rad = phase * kD2R;
        o.magnitude = -12.717 + 1.49 * std::fabs(rad) + 0.0431 * rad * rad * rad * rad +
                      5 * std::log10(r_sun * delta / (385000.6 / 149597870.7));
        o.distance_au = delta;
    } else {
        const Vec earth = heliocentric(kElements[0], tm.t);
        const Vec planet = heliocentric(kElements[body - 1], tm.t);
        const Vec geo{planet.x - earth.x, planet.y - earth.y, planet.z - earth.z};
        const double delta = length(geo), r = length(planet), r_earth = length(earth);
        o.magnitude = planet_magnitude(body, phase_angle(r_earth, r, delta), r, delta, geo, tm.d_tt);
        o.distance_au = delta;
        eq = precess(ecliptic_to_equatorial(geo, kObliquityJ2000), tm.t);
    }
    equatorial_angles(eq, o.ra_deg, o.dec_deg);
    horizontal(o.ra_deg, o.dec_deg, lst, obs.latitude_deg, o.azimuth_deg, o.altitude_deg);
    return o;
}

ma_sky_object_v1 star_position(uint32_t index, double t, double lst, double lat) {
    const CatalogueStar &s = kCatalogue[index];
    ma_sky_object_v1 o = blank();
    o.kind = MA_SKY_STAR;
    o.id = s.hip;
    o.catalogue = static_cast<int32_t>(index);
    o.magnitude = s.mag;
    equatorial_angles(precess(from_spherical(s.ra, s.dec, 1), t), o.ra_deg, o.dec_deg);
    horizontal(o.ra_deg, o.dec_deg, lst, lat, o.azimuth_deg, o.altitude_deg);
    return o;
}

// Every object passing keep(), brightest first.
template <typename Keep>
std::vector<ma_sky_object_v1> collect(double unix_seconds, const ma_observer_v1 &obs, Keep keep) {
    std::vector<ma_sky_object_v1> all;
    for (int32_t b = MA_SKY_SUN; b <= MA_SKY_NEPTUNE; ++b) {
        const ma_sky_object_v1 o = body_position(b, unix_seconds, obs);
        if (keep(o)) all.push_back(o);
    }
    const Time tm = when(unix_seconds);
    const double lst = norm360(gmst(tm) + obs.longitude_deg);
    for (uint32_t i = 0; i < kCatalogueSize; ++i) {
        const ma_sky_object_v1 o = star_position(i, tm.t, lst, obs.latitude_deg);
        if (keep(o)) all.push_back(o);
    }
    std::stable_sort(all.begin(), all.end(), [](const ma_sky_object_v1 &a, const ma_sky_object_v1 &b) {
        return a.magnitude < b.magnitude;
    });
    return all;
}

bool valid_time(double unix_seconds) {
    // Mean elements are valid 1800-2050.
    return std::isfinite(unix_seconds) && unix_seconds >= -5364662400.0 && unix_seconds < 2556144000.0;
}

void write(const std::vector<ma_sky_object_v1> &all, ma_sky_object_v1 *out, uint32_t capacity,
           uint32_t &written) {
    written = static_cast<uint32_t>(std::min<size_t>(all.size(), capacity));
    for (uint32_t i = 0; i < written; ++i) {
        const uint32_t size = out[i].struct_size;
        out[i] = all[i];
        out[i].struct_size = size;
    }
}

}  // namespace

extern "C" ma_status ma_sky_body(int32_t body, double unix_seconds, const ma_observer_v1 *observer,
                                 ma_sky_object_v1 *out) {
    if (!valid_object(out)) return MA_INVALID_ARGUMENT;
    if (body < MA_SKY_SUN || body > MA_SKY_NEPTUNE || !valid_observer(observer) || !valid_time(unix_seconds))
        return MA_INVALID_ARGUMENT;
    const uint32_t size = out->struct_size;
    *out = body_position(body, unix_seconds, *observer);
    out->struct_size = size;
    return MA_OK;
}

extern "C" uint32_t ma_sky_catalogue_size(void) {
    return kCatalogueSize;
}

extern "C" ma_status ma_sky_star_name(int32_t catalogue, char *out, uint32_t capacity) {
    if (!out || capacity == 0) return MA_INVALID_ARGUMENT;
    out[0] = '\0';
    if (catalogue < 0 || static_cast<uint32_t>(catalogue) >= kCatalogueSize) return MA_INVALID_ARGUMENT;
    const char *name = kCatalogue[catalogue].name;
    const size_t n = std::strlen(name);
    if (n + 1 > capacity) return MA_BUFFER_TOO_SMALL;
    std::memcpy(out, name, n + 1);
    return MA_OK;
}

extern "C" ma_status ma_sky_objects(double unix_seconds, const ma_observer_v1 *observer,
                                    double min_altitude_deg, double max_magnitude, ma_sky_object_v1 *out,
                                    uint32_t capacity, uint32_t *total) {
    if (!total) return MA_INVALID_ARGUMENT;
    *total = 0;
    if (!valid_observer(observer) || !valid_time(unix_seconds) || !std::isfinite(min_altitude_deg) ||
        !std::isfinite(max_magnitude) || (capacity > 0 && !out))
        return MA_INVALID_ARGUMENT;
    for (uint32_t i = 0; i < capacity; ++i)
        if (!valid_object(&out[i])) return MA_INVALID_ARGUMENT;
    const auto all = collect(unix_seconds, *observer, [&](const ma_sky_object_v1 &o) {
        return o.altitude_deg >= min_altitude_deg && o.magnitude <= max_magnitude;
    });
    uint32_t written = 0;
    write(all, out, capacity, written);
    *total = static_cast<uint32_t>(all.size());
    return MA_OK;
}

extern "C" ma_status ma_sky_identify(double unix_seconds, const ma_observer_v1 *observer, double azimuth_deg,
                                     double altitude_deg, double radius_deg, ma_sky_object_v1 *candidates,
                                     uint32_t capacity, ma_sky_identification_v1 *info) {
    if (!info || info->struct_size < sizeof(ma_sky_identification_v1) || info->abi_version != MA_ABI_VERSION)
        return MA_INVALID_ARGUMENT;
    ma_sky_identification_v1 result{};
    result.struct_size = info->struct_size;
    result.abi_version = info->abi_version;
    result.identified = -1;
    result.sun_separation_deg = 180;
    *info = result;
    if (!valid_observer(observer) || !valid_time(unix_seconds) || !std::isfinite(azimuth_deg) ||
        !std::isfinite(altitude_deg) || altitude_deg < -90 || altitude_deg > 90 ||
        !std::isfinite(radius_deg) || radius_deg < 1 || radius_deg > 45 || (capacity > 0 && !candidates))
        return MA_INVALID_ARGUMENT;
    for (uint32_t i = 0; i < capacity; ++i)
        if (!valid_object(&candidates[i])) return MA_INVALID_ARGUMENT;
    const ma_sky_object_v1 sun = body_position(MA_SKY_SUN, unix_seconds, *observer);
    if (sun.altitude_deg >= -1) {
        result.sun_separation_deg = separation(azimuth_deg, altitude_deg, sun.azimuth_deg, sun.altitude_deg);
        result.sun_warning = result.sun_separation_deg <= radius_deg + kSunMargin ? 1 : 0;
    }
    auto all = collect(unix_seconds, *observer, [&](const ma_sky_object_v1 &o) {
        return o.altitude_deg >= -1 && o.magnitude <= kIdentifyMagnitude &&
               separation(azimuth_deg, altitude_deg, o.azimuth_deg, o.altitude_deg) <= radius_deg;
    });
    for (auto &o : all)
        o.separation_deg = separation(azimuth_deg, altitude_deg, o.azimuth_deg, o.altitude_deg);
    const bool sun_candidate =
        !all.empty() &&
        std::any_of(all.begin(), all.end(), [](const ma_sky_object_v1 &o) { return o.kind == MA_SKY_SUN; });
    if (!all.empty() && !sun_candidate && !result.sun_warning && radius_deg <= kMaxIdentifyRadius &&
        (all.size() == 1 || all[1].magnitude - all[0].magnitude >= kIdentifyGap))
        result.identified = 0;
    write(all, candidates, capacity, result.candidates_written);
    result.candidates_total = static_cast<uint32_t>(all.size());
    if (result.identified == 0 && result.candidates_written == 0) result.identified = -1;
    *info = result;
    return MA_OK;
}
