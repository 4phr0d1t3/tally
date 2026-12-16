//! Days in local time, and Unix times on them.

use std::time::{SystemTime, UNIX_EPOCH};

use chrono::{Datelike, Local, NaiveDate, TimeZone};

use crate::model::Day;

pub(crate) fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(i64::MAX))
}

pub(crate) fn today() -> NaiveDate {
    Local::now().date_naive()
}

/// The local day of a Unix time.
pub(crate) fn local_date(timestamp: i64) -> NaiveDate {
    Local
        .timestamp_opt(timestamp, 0)
        .earliest()
        .map_or_else(today, |t| t.date_naive())
}

/// A Unix time on `date`: now if it is today; otherwise that day at the
/// current local time, so movements keep the order they were added in.
pub(crate) fn timestamp_on(date: NaiveDate) -> i64 {
    if date == today() {
        return now();
    }
    date.and_time(Local::now().time())
        .and_local_timezone(Local)
        .earliest()
        .map_or_else(now, |t| t.timestamp())
}

/// A Unix time on `date` at `hour:minute`, local time; where that hour does
/// not exist (the clock jumps forward), as `timestamp_on` does.
pub(crate) fn timestamp_at(date: NaiveDate, hour: u8, minute: u8) -> i64 {
    date.and_hms_opt(u32::from(hour), u32::from(minute), 0)
        .and_then(|t| t.and_local_timezone(Local).earliest())
        .map_or_else(|| timestamp_on(date), |t| t.timestamp())
}

/// Days since 1970-01-01, as the files keep days.
pub(crate) fn day_number(day: NaiveDate) -> i32 {
    i32::try_from((day - NaiveDate::default()).num_days()).unwrap_or(i32::MAX)
}

pub(crate) fn from_day_number(n: i32) -> Option<NaiveDate> {
    NaiveDate::default().checked_add_signed(chrono::Duration::try_days(i64::from(n))?)
}

pub(crate) fn to_day(d: NaiveDate) -> Day {
    Day {
        year: d.year(),
        month: d.month(),
        day: d.day(),
    }
}

pub(crate) fn from_day(d: Day) -> Option<NaiveDate> {
    NaiveDate::from_ymd_opt(d.year, d.month, d.day)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_past_day_keeps_its_date_in_local_time() {
        let d = today().pred_opt().unwrap().pred_opt().unwrap();
        assert_eq!(local_date(timestamp_on(d)), d);
        assert_eq!(local_date(timestamp_on(today())), today());
    }

    #[test]
    fn dates_roundtrip() {
        let d = NaiveDate::from_ymd_opt(2024, 2, 29).unwrap();
        assert_eq!(from_day(to_day(d)), Some(d));
        assert_eq!(day_number(NaiveDate::default()), 0);
        assert_eq!(from_day_number(day_number(d)), Some(d));
        assert_eq!(local_date(timestamp_at(d, 9, 30)), d);
        assert_eq!(
            from_day(Day {
                year: 2025,
                month: 2,
                day: 30
            }),
            None
        );
    }
}
