//! Which days the movements list shows: a day, week, month, year, the last
//! N days, or everything, around an anchor day.

use chrono::{Datelike, Days, Months, NaiveDate, Weekday};

/// How much of the ledger the movements list shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Period {
    Day,
    Week,
    Month,
    Year,
    /// The `days` days ending on the anchor.
    LastDays {
        days: u32,
    },
    All,
}

/// Longest "last N days" period: about ten years.
pub const DAYS_MAX: u32 = 3650;

/// First and last day of `period` around `anchor`, or `None` for
/// everything. Weeks start on `week_start`.
#[must_use]
pub fn range(
    period: Period,
    anchor: NaiveDate,
    week_start: Weekday,
) -> Option<(NaiveDate, NaiveDate)> {
    let a = anchor;
    Some(match period {
        Period::Day => (a, a),
        Period::Week => {
            let first = a - Days::new(a.weekday().days_since(week_start).into());
            (first, first + Days::new(6))
        }
        Period::Month => {
            let first = a.with_day(1)?;
            (first, (first + Months::new(1)).pred_opt()?)
        }
        Period::Year => (
            NaiveDate::from_ymd_opt(a.year(), 1, 1)?,
            NaiveDate::from_ymd_opt(a.year(), 12, 31)?,
        ),
        Period::LastDays { days } => (
            a.checked_sub_days(Days::new(days.clamp(1, DAYS_MAX).saturating_sub(1).into()))?,
            a,
        ),
        Period::All => return None,
    })
}

#[must_use]
pub fn contains(period: Period, anchor: NaiveDate, week_start: Weekday, date: NaiveDate) -> bool {
    range(period, anchor, week_start).is_none_or(|(first, last)| first <= date && date <= last)
}

/// The anchor of the period `delta` periods before (negative) or after the
/// one around `anchor`. `None` for everything, or out of range.
#[must_use]
pub fn shift(period: Period, anchor: NaiveDate, delta: i32) -> Option<NaiveDate> {
    let n = delta.unsigned_abs();
    let days = |per: u32| {
        let d = Days::new(u64::from(per) * u64::from(n));
        if delta < 0 {
            anchor.checked_sub_days(d)
        } else {
            anchor.checked_add_days(d)
        }
    };
    let months = |per: u32| {
        let m = Months::new(per.checked_mul(n)?);
        if delta < 0 {
            anchor.checked_sub_months(m)
        } else {
            anchor.checked_add_months(m)
        }
    };
    match period {
        Period::Day => days(1),
        Period::Week => days(7),
        Period::Month => months(1),
        Period::Year => months(12),
        Period::LastDays { days: k } => days(k.clamp(1, DAYS_MAX)),
        Period::All => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn date(y: i32, m: u32, d: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, d).unwrap()
    }

    #[test]
    fn periods_cover_the_right_days() {
        // Thursday.
        let a = date(2026, 11, 19);
        let mon = Weekday::Mon;
        assert_eq!(range(Period::Day, a, mon), Some((a, a)));
        assert_eq!(
            range(Period::Week, a, mon),
            Some((date(2026, 11, 16), date(2026, 11, 22)))
        );
        assert_eq!(
            range(Period::Week, a, Weekday::Sun),
            Some((date(2026, 11, 15), date(2026, 11, 21)))
        );
        assert_eq!(
            range(Period::Week, a, Weekday::Sat),
            Some((date(2026, 11, 14), date(2026, 11, 20)))
        );
        // A Saturday starts its own week.
        assert_eq!(
            range(Period::Week, date(2026, 11, 21), Weekday::Sat),
            Some((date(2026, 11, 21), date(2026, 11, 27)))
        );
        assert_eq!(
            range(Period::Month, date(2024, 2, 10), mon),
            Some((date(2024, 2, 1), date(2024, 2, 29)))
        );
        assert_eq!(
            range(Period::Year, a, mon),
            Some((date(2026, 1, 1), date(2026, 12, 31)))
        );
        assert_eq!(
            range(Period::LastDays { days: 7 }, a, mon),
            Some((date(2026, 11, 13), a))
        );
        assert_eq!(range(Period::All, a, mon), None);
        assert!(contains(Period::All, a, mon, date(1990, 1, 1)));
    }

    #[test]
    fn periods_shift_by_their_length() {
        let a = date(2026, 1, 31);
        assert_eq!(shift(Period::Day, a, -1), Some(date(2026, 1, 30)));
        assert_eq!(shift(Period::Week, a, 1), Some(date(2026, 2, 7)));
        // Month ends are clamped, and the range is still the whole month.
        assert_eq!(shift(Period::Month, a, 1), Some(date(2026, 2, 28)));
        assert_eq!(shift(Period::Year, a, -1), Some(date(2025, 1, 31)));
        assert_eq!(
            shift(Period::LastDays { days: 30 }, a, -1),
            Some(date(2026, 1, 1))
        );
        assert_eq!(shift(Period::All, a, 1), None);
    }
}
