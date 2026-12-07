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
