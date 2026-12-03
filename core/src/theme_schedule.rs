//! Solar ephemeris (NOAA) and dark/light schedule window evaluation.

/// Compute sunrise and sunset local minutes (`0..1439`) using NOAA solar
/// ephemeris equations with `90.833 deg` zenith (solar disc radius + atmospheric
/// refraction).
///
/// Returns `Ok((status, sunrise_min, sunset_min))`:
/// - `status == 0`: normal day with sunrise and sunset in `0..1439`
/// - `status == 1`: polar day (`sunrise_min = 0`, `sunset_min = 1439`)
/// - `status == 2`: polar night (`sunrise_min = 0`, `sunset_min = 0`)
pub fn compute_sun_times(
    year: i32,
    month: i32,
    day: i32,
    lat_deg: f64,
    lon_deg: f64,
    tz_offset_sec: i32,
) -> Result<(i32, i32, i32), String> {
    if !lat_deg.is_finite() || !lon_deg.is_finite() {
        return Err("经纬度无效".to_string());
    }
    if !(-90.0..=90.0).contains(&lat_deg) || !(-180.0..=180.0).contains(&lon_deg) {
        return Err("经纬度超出范围".to_string());
    }
    // Earth standard timezones span UTC-12:00 (-43200s) to UTC+14:00 (+50400s).
    if !(-43_200..=50_400).contains(&tz_offset_sec) {
        return Err("时区偏移超出范围".to_string());
    }
    let days = days_from_civil(year, month, day).ok_or_else(|| "日期无效".to_string())?;

    let tz_min = (tz_offset_sec as f64) / 60.0;
    let jd_0 = (days as f64) + 2_440_587.5;
    let jd_local_noon = jd_0 + 0.5 - (tz_offset_sec as f64) / 86_400.0;

    let pos_noon = solar_position(jd_local_noon);
    let cos_ha_noon = cos_hour_angle(lat_deg, pos_noon.decl_rad);
    if cos_ha_noon <= -1.0 {
        return Ok((1, 0, 1439));
    }
    if cos_ha_noon >= 1.0 {
        return Ok((2, 0, 0));
    }

    let ha_noon = cos_ha_noon.acos().to_degrees();
    let sr_utc_est = 720.0 - 4.0 * (lon_deg + ha_noon) - pos_noon.eq_of_time_min;
    let ss_utc_est = 720.0 - 4.0 * (lon_deg - ha_noon) - pos_noon.eq_of_time_min;

    let jd_sr = jd_0 + ((sr_utc_est + tz_min).rem_euclid(1440.0) - tz_min) / 1440.0;
    let jd_ss = jd_0 + ((ss_utc_est + tz_min).rem_euclid(1440.0) - tz_min) / 1440.0;

    let pos_sr = solar_position(jd_sr);
    let cos_ha_sr = cos_hour_angle(lat_deg, pos_sr.decl_rad);
    if cos_ha_sr <= -1.0 {
        return Ok((1, 0, 1439));
    }
    if cos_ha_sr >= 1.0 {
        return Ok((2, 0, 0));
    }
    let ha_sr = cos_ha_sr.acos().to_degrees();
    let sr_local = 720.0 - 4.0 * (lon_deg + ha_sr) - pos_sr.eq_of_time_min + tz_min;

    let pos_ss = solar_position(jd_ss);
    let cos_ha_ss = cos_hour_angle(lat_deg, pos_ss.decl_rad);
    if cos_ha_ss <= -1.0 {
        return Ok((1, 0, 1439));
    }
    if cos_ha_ss >= 1.0 {
        return Ok((2, 0, 0));
    }
    let ha_ss = cos_ha_ss.acos().to_degrees();
    let ss_local = 720.0 - 4.0 * (lon_deg - ha_ss) - pos_ss.eq_of_time_min + tz_min;

    let sr_min = (sr_local.round() as i32).rem_euclid(1440);
    let ss_min = (ss_local.round() as i32).rem_euclid(1440);
    if sr_min == ss_min {
        if cos_ha_sr < 0.0 {
            return Ok((1, 0, 1439));
        } else {
            return Ok((2, 0, 0));
        }
    }
    Ok((0, sr_min, ss_min))
}

/// Evaluate whether dark theme should be active at `now_min` (`0..1439`) for a
/// `[dark_start_min, light_start_min)` schedule window.
///
/// Supports both midnight-wrap (`dark_start_min > light_start_min`) and
/// same-day (`dark_start_min < light_start_min`) windows; returns `0` when
/// `dark_start_min == light_start_min` and `-1` if any input is outside
/// `0..=1439`.
pub fn should_be_dark_for_window(
    now_min: i32,
    dark_start_min: i32,
    light_start_min: i32,
) -> i32 {
    if !(0..=1439).contains(&now_min)
        || !(0..=1439).contains(&dark_start_min)
        || !(0..=1439).contains(&light_start_min)
    {
        return -1;
    }
    if dark_start_min == light_start_min {
        return 0;
    }
    if dark_start_min > light_start_min {
        if now_min >= dark_start_min || now_min < light_start_min {
            1
        } else {
            0
        }
    } else if now_min >= dark_start_min && now_min < light_start_min {
        1
    } else {
        0
    }
}

struct SolarPosition {
    decl_rad: f64,
    eq_of_time_min: f64,
}

fn solar_position(jd: f64) -> SolarPosition {
    let t = (jd - 2_451_545.0) / 36_525.0;
    let l0 = (280.46646 + t * (36_000.76983 + t * 0.000_3032)).rem_euclid(360.0);
    let m = 357.52911 + t * (35_999.05029 - 0.000_1537 * t);
    let e = 0.016_708_634 - t * (0.000_042_037 + 0.000_000_1267 * t);

    let m_rad = m.to_radians();
    let c = m_rad.sin() * (1.914602 - t * (0.004817 + 0.000014 * t))
        + (2.0 * m_rad).sin() * (0.019993 - 0.000101 * t)
        + (3.0 * m_rad).sin() * 0.000289;
    let true_long = l0 + c;
    let omega = 125.04 - 1934.136 * t;
    let lambda = true_long - 0.00569 - 0.00478 * omega.to_radians().sin();

    let obliq0 =
        23.0 + (26.0 + (21.448 - t * (46.8150 + t * (0.00059 - t * 0.001813))) / 60.0) / 60.0;
    let obliq_corr = obliq0 + 0.00256 * omega.to_radians().cos();
    let decl_rad = (obliq_corr.to_radians().sin() * lambda.to_radians().sin()).asin();

    let y = (obliq_corr.to_radians() / 2.0).tan().powi(2);
    let l0_rad = l0.to_radians();
    let eq_of_time_rad = y * (2.0 * l0_rad).sin()
        - 2.0 * e * m_rad.sin()
        + 4.0 * e * y * m_rad.sin() * (2.0 * l0_rad).cos()
        - 0.5 * y * y * (4.0 * l0_rad).sin()
        - 1.25 * e * e * (2.0 * m_rad).sin();
    let eq_of_time_min = 4.0 * eq_of_time_rad.to_degrees();

    SolarPosition {
        decl_rad,
        eq_of_time_min,
    }
}

fn cos_hour_angle(lat_deg: f64, decl_rad: f64) -> f64 {
    let lat_rad = lat_deg.to_radians();
    let zenith_rad = 90.833_f64.to_radians();
    let denom = lat_rad.cos() * decl_rad.cos();
    if denom.abs() < 1e-12 {
        let alt = if lat_deg >= 0.0 { decl_rad } else { -decl_rad };
        if alt >= (-0.833_f64).to_radians() {
            -2.0
        } else {
            2.0
        }
    } else {
        (zenith_rad.cos() - lat_rad.sin() * decl_rad.sin()) / denom
    }
}

fn days_from_civil(year: i32, month: i32, day: i32) -> Option<i64> {
    if !(1..=9999).contains(&year) || !(1..=12).contains(&month) || day < 1 {
        return None;
    }
    let is_leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
    let max_day = match month {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if is_leap {
                29
            } else {
                28
            }
        }
        _ => return None,
    };
    if day > max_day {
        return None;
    }
    let y = (year as i64) - if month <= 2 { 1 } else { 0 };
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let m = month as i64;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + (day as i64) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    Some(era * 146_097 + doe - 719_468)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn beijing_solstices_and_equinox_are_accurate() {
        // Spring equinox (2026-03-21): sunrise ~06:16, sunset ~18:27 CST
        let (st, sr, ss) = compute_sun_times(2026, 3, 21, 39.9042, 116.4074, 28_800).unwrap();
        assert_eq!(st, 0);
        assert!((370..=385).contains(&sr), "equinox sunrise={}", sr);
        assert!((1100..=1115).contains(&ss), "equinox sunset={}", ss);

        // Summer solstice (2026-06-21): sunrise ~04:46, sunset ~19:46 CST
        let (st, sr, ss) = compute_sun_times(2026, 6, 21, 39.9042, 116.4074, 28_800).unwrap();
        assert_eq!(st, 0);
        assert!((280..=295).contains(&sr), "summer sunrise={}", sr);
        assert!((1180..=1195).contains(&ss), "summer sunset={}", ss);

        // Winter solstice (2026-12-21): sunrise ~07:33, sunset ~16:52 CST
        let (st, sr, ss) = compute_sun_times(2026, 12, 21, 39.9042, 116.4074, 28_800).unwrap();
        assert_eq!(st, 0);
        assert!((445..=460).contains(&sr), "winter sunrise={}", sr);
        assert!((1005..=1020).contains(&ss), "winter sunset={}", ss);
    }

    #[test]
    fn equator_and_western_hemisphere_compute_cleanly() {
        // Equator at prime meridian (2026-03-21, UTC)
        let (st, sr, ss) = compute_sun_times(2026, 3, 21, 0.0, 0.0, 0).unwrap();
        assert_eq!(st, 0);
        assert!((358..=370).contains(&sr), "equator sr={}", sr);
        assert!((1085..=1098).contains(&ss), "equator ss={}", ss);

        // New York in summer (EDT UTC-4)
        let (st, sr, ss) = compute_sun_times(2026, 6, 21, 40.7128, -74.0060, -14_400).unwrap();
        assert_eq!(st, 0);
        assert!((320..=335).contains(&sr), "nyc sr={}", sr);
        assert!((1225..=1240).contains(&ss), "nyc ss={}", ss);
    }

    #[test]
    fn polar_day_and_polar_night_return_status_codes() {
        // Tromso, Norway (69.65N): midnight sun in June, polar night in December
        let (st, sr, ss) = compute_sun_times(2026, 6, 21, 69.6492, 18.9553, 7_200).unwrap();
        assert_eq!((st, sr, ss), (1, 0, 1439));

        let (st, sr, ss) = compute_sun_times(2026, 12, 21, 69.6492, 18.9553, 3_600).unwrap();
        assert_eq!((st, sr, ss), (2, 0, 0));

        // Geographic poles at solstices
        assert_eq!(compute_sun_times(2026, 6, 21, 90.0, 0.0, 0).unwrap(), (1, 0, 1439));
        assert_eq!(compute_sun_times(2026, 12, 21, 90.0, 0.0, 0).unwrap(), (2, 0, 0));
        assert_eq!(compute_sun_times(2026, 12, 21, -90.0, 0.0, 0).unwrap(), (1, 0, 1439));
        assert_eq!(compute_sun_times(2026, 6, 21, -90.0, 0.0, 0).unwrap(), (2, 0, 0));
    }

    #[test]
    fn invalid_sun_inputs_return_errors() {
        assert!(compute_sun_times(2025, 2, 29, 35.0, 120.0, 28_800).is_err());
        assert!(compute_sun_times(2024, 2, 29, 35.0, 120.0, 28_800).is_ok());
        assert!(compute_sun_times(2026, 13, 1, 35.0, 120.0, 28_800).is_err());
        assert!(compute_sun_times(2026, 1, 0, 35.0, 120.0, 28_800).is_err());
        assert!(compute_sun_times(0, 1, 1, 35.0, 120.0, 28_800).is_err());
        assert!(compute_sun_times(2026, 1, 1, 91.0, 120.0, 28_800).is_err());
        assert!(compute_sun_times(2026, 1, 1, f64::NAN, 120.0, 28_800).is_err());
        assert!(compute_sun_times(2026, 1, 1, 35.0, 181.0, 28_800).is_err());
        assert!(compute_sun_times(2026, 1, 1, 35.0, 120.0, 99_999).is_err());
    }

    #[test]
    fn dark_window_handles_midnight_wrap_same_day_equal_and_bounds() {
        // Midnight wrap: 22:00 (1320) -> 07:00 (420)
        assert_eq!(should_be_dark_for_window(1319, 1320, 420), 0);
        assert_eq!(should_be_dark_for_window(1320, 1320, 420), 1);
        assert_eq!(should_be_dark_for_window(1439, 1320, 420), 1);
        assert_eq!(should_be_dark_for_window(0, 1320, 420), 1);
        assert_eq!(should_be_dark_for_window(419, 1320, 420), 1);
        assert_eq!(should_be_dark_for_window(420, 1320, 420), 0);
        assert_eq!(should_be_dark_for_window(720, 1320, 420), 0);

        // Same-day window: 01:00 (60) -> 05:00 (300)
        assert_eq!(should_be_dark_for_window(59, 60, 300), 0);
        assert_eq!(should_be_dark_for_window(60, 60, 300), 1);
        assert_eq!(should_be_dark_for_window(299, 60, 300), 1);
        assert_eq!(should_be_dark_for_window(300, 60, 300), 0);

        // Equal start and end returns 0 (light)
        assert_eq!(should_be_dark_for_window(600, 600, 600), 0);

        // Out-of-range inputs return -1
        assert_eq!(should_be_dark_for_window(-1, 1320, 420), -1);
        assert_eq!(should_be_dark_for_window(1440, 1320, 420), -1);
        assert_eq!(should_be_dark_for_window(100, -1, 420), -1);
        assert_eq!(should_be_dark_for_window(100, 1320, 1440), -1);
    }

    #[test]
    fn ffi_sun_times_and_window_validate_pointers_and_values() {
        let mut sr: i32 = -1;
        let mut ss: i32 = -1;
        assert_eq!(
            crate::ffi::bili_theme_compute_sun_times(
                2026,
                3,
                21,
                39.9042,
                116.4074,
                28_800,
                std::ptr::null_mut(),
                &mut ss
            ),
            -1
        );
        assert_eq!(
            crate::ffi::bili_theme_compute_sun_times(
                2026,
                3,
                21,
                39.9042,
                116.4074,
                28_800,
                &mut sr,
                std::ptr::null_mut()
            ),
            -1
        );
        assert_eq!(
            crate::ffi::bili_theme_compute_sun_times(
                2026, 3, 21, 39.9042, 116.4074, 28_800, &mut sr, &mut ss
            ),
            0
        );
        assert!((370..=385).contains(&sr));
        assert!((1100..=1115).contains(&ss));
        assert_eq!(crate::ffi::bili_theme_should_be_dark_for_window(1400, 1320, 420), 1);
    }
}
