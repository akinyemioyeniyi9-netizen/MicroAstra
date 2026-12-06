// B25 contract test: sky positions and pointing identification. Checks against published reference values and
// physical invariants; the full comparison with an independent ephemeris is validation/b25.
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

#include "microastra.h"

namespace {

int failures = 0;
void check(bool ok, const char *what) {
    if (!ok) {
        std::printf("FAIL: %s\n", what);
        ++failures;
    }
}

ma_observer_v1 at(double lat, double lon) {
    return {sizeof(ma_observer_v1), MA_ABI_VERSION, lat, lon};
}

ma_sky_object_v1 object() {
    ma_sky_object_v1 o{};
    o.struct_size = sizeof o;
    o.abi_version = MA_ABI_VERSION;
    return o;
}

ma_sky_object_v1 body(int b, double t_unix, double lat, double lon) {
    const ma_observer_v1 obs = at(lat, lon);
    ma_sky_object_v1 o = object();
    check(ma_sky_body(b, t_unix, &obs, &o) == MA_OK, "body status");
    return o;
}

double angle(double ra0, double dec0, double ra1, double dec1) {
    const double r = 3.14159265358979323846 / 180;
    const double c = std::sin(dec0 * r) * std::sin(dec1 * r) +
                     std::cos(dec0 * r) * std::cos(dec1 * r) * std::cos((ra0 - ra1) * r);
    return std::acos(std::fmax(-1.0, std::fmin(1.0, c))) / r;
}

}  // namespace

int main() {
    uint64_t flags = 0;
    check(ma_query_capabilities(1, &flags) == MA_OK && (flags & MA_CAP_SKY), "sky capability");

    // Sun at 2000-01-01 12:00 UT: apparent RA 18h45m09s (281.29 deg), Dec -23 deg 01 min (Astronomical
    // Almanac).
    const ma_sky_object_v1 sun = body(MA_SKY_SUN, 946728000.0, 0, 0);
    check(std::fabs(sun.ra_deg - 281.29) < 0.05 && std::fabs(sun.dec_deg + 23.03) < 0.05, "Sun at J2000");
    check(std::fabs(sun.distance_au - 0.9833) < 0.001, "Sun distance near perihelion");
    // March equinox 2024-03-20 03:06 UTC: declination crosses zero.
    check(std::fabs(body(MA_SKY_SUN, 1710903960.0, 0, 0).dec_deg) < 0.02, "Sun at the 2024 March equinox");
    // Declination stays within the obliquity all year.
    for (int day = 0; day < 366; ++day) {
        const double dec = body(MA_SKY_SUN, 1735689600.0 + day * 86400.0, 0, 0).dec_deg;
        check(std::fabs(dec) < 23.45, "Sun declination bound");
    }
    // Full Moon 2024-04-23 23:49 UTC: opposite the Sun to within the Moon's latitude, magnitude near -12.7.
    const ma_sky_object_v1 moon = body(MA_SKY_MOON, 1713916140.0, 0, 0);
    const ma_sky_object_v1 sun2 = body(MA_SKY_SUN, 1713916140.0, 0, 0);
    check(std::fabs(angle(moon.ra_deg, moon.dec_deg, sun2.ra_deg, sun2.dec_deg) - 180) < 6.5,
          "full Moon opposition");
    check(std::fabs(moon.magnitude + 12.7) < 0.4, "full Moon magnitude");
    // Venus is never more than about 47.8 degrees from the Sun; Mercury about 28.
    for (int day = 0; day < 600; day += 7) {
        const double t_unix = 1735689600.0 + day * 86400.0;
        const ma_sky_object_v1 s = body(MA_SKY_SUN, t_unix, 0, 0), v = body(MA_SKY_VENUS, t_unix, 0, 0),
                               m = body(MA_SKY_MERCURY, t_unix, 0, 0);
        check(angle(s.ra_deg, s.dec_deg, v.ra_deg, v.dec_deg) < 48, "Venus elongation bound");
        check(angle(s.ra_deg, s.dec_deg, m.ra_deg, m.dec_deg) < 28.5, "Mercury elongation bound");
    }

    // Catalogue: names, order and Polaris (alpha UMi) at an altitude close to the latitude.
    check(ma_sky_catalogue_size() > 900, "catalogue size");
    char name[64];
    check(ma_sky_star_name(0, name, sizeof name) == MA_OK && std::strcmp(name, "Sirius") == 0,
          "first star is Sirius");
    check(ma_sky_star_name(0, name, 3) == MA_BUFFER_TOO_SMALL, "name buffer too small");
    check(ma_sky_star_name(-1, name, sizeof name) == MA_INVALID_ARGUMENT, "name index");
    const ma_observer_v1 london = at(51.5, -0.13);
    std::vector<ma_sky_object_v1> all(2000, object());
    uint32_t total = 0;
    check(ma_sky_objects(1765000000.0, &london, -90, 4.5, all.data(), 2000, &total) == MA_OK, "all objects");
    bool polaris = false;
    for (uint32_t i = 0; i < total; ++i) {
        if (all[i].kind == MA_SKY_STAR && all[i].id == 11767) {
            polaris = true;
            check(std::fabs(all[i].altitude_deg - 51.5) < 1.0, "Polaris altitude near latitude");
        }
        check(all[i].altitude_deg >= -90 && all[i].altitude_deg <= 90 && all[i].azimuth_deg >= 0 &&
                  all[i].azimuth_deg < 360,
              "angle ranges");
        if (i) check(all[i - 1].magnitude <= all[i].magnitude, "brightest first");
    }
    check(polaris, "Polaris listed");

    // Identification: point at Sirius when it is high from Sydney at local midnight in January.
    const ma_observer_v1 sydney = at(-33.87, 151.21);
    std::vector<ma_sky_object_v1> c(16, object());
    ma_sky_identification_v1 info{sizeof info, MA_ABI_VERSION, 0, 0, 0, 0, 0};
    double sirius_az = 0, sirius_alt = 0;
    const double night = 1736946000.0;  // 2025-01-15 13:00 UTC
    check(ma_sky_objects(night, &sydney, 0, -1.0, all.data(), 2000, &total) == MA_OK, "bright objects");
    for (uint32_t i = 0; i < total; ++i)
        if (all[i].kind == MA_SKY_STAR && all[i].id == 32349)
            sirius_az = all[i].azimuth_deg, sirius_alt = all[i].altitude_deg;
    check(sirius_alt > 30, "Sirius high");
    check(ma_sky_identify(night, &sydney, sirius_az, sirius_alt, 3, c.data(), 16, &info) == MA_OK,
          "identify");
    check(info.identified == 0 && c[0].id == 32349 && c[0].separation_deg < 1e-6 && info.sun_warning == 0,
          "Sirius named");
    check(ma_sky_identify(night, &sydney, sirius_az, sirius_alt, 30, c.data(), 16, &info) == MA_OK &&
              info.identified == -1,
          "too wide a circle abstains");
    check(ma_sky_identify(night, &sydney, sirius_az, sirius_alt, 0.5, c.data(), 16, &info) ==
                  MA_INVALID_ARGUMENT &&
              info.identified == -1,
          "radius below 1 rejected");
    // Daytime: pointing 10 degrees from the Sun is blocked.
    const ma_sky_object_v1 noon = body(MA_SKY_SUN, 1750000000.0, 51.5, -0.13);
    check(noon.altitude_deg > 20, "Sun up");
    check(ma_sky_identify(1750000000.0, &london, noon.azimuth_deg, noon.altitude_deg - 10, 5, c.data(), 16,
                          &info) == MA_OK &&
              info.sun_warning == 1 && info.identified == -1 &&
              std::fabs(info.sun_separation_deg - 10) < 0.01,
          "Sun guard");

    // Arguments.
    ma_sky_object_v1 o = object();
    check(ma_sky_body(9, 0, &london, &o) == MA_INVALID_ARGUMENT, "body range");
    check(ma_sky_body(0, 3.0e9, &london, &o) == MA_INVALID_ARGUMENT, "after 2050");
    check(ma_sky_body(0, NAN, &london, &o) == MA_INVALID_ARGUMENT, "NaN time");
    const ma_observer_v1 bad = at(95, 0);
    check(ma_sky_body(0, 0, &bad, &o) == MA_INVALID_ARGUMENT, "latitude range");
    check(ma_sky_body(0, 0, &london, nullptr) == MA_INVALID_ARGUMENT, "null output");
    check(ma_sky_objects(0, &london, 0, 1, nullptr, 4, &total) == MA_INVALID_ARGUMENT, "null objects");
    check(ma_sky_objects(0, &london, 0, 1, nullptr, 0, &total) == MA_OK && total > 0, "count only");

    if (failures) return 1;
    std::printf("sky_contract: ok\n");
    return 0;
}
