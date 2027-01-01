//! Movements that repeat: each schedule's calendar, the movements it makes
//! when they fall due, and the days its notifications go off.
//!
//! A schedule falls on its day at its own time (the notification's, 9:00
//! unless changed). The movements due are made when the app opens or comes
//! back, each on its own day: after that they are movements like any other.

use chrono::{Datelike, Days, Months, NaiveDate};
use tally_core::record::{NO_ACCOUNT, NO_CATEGORY, NO_NOTE};
use tally_core::{Kind, Record, Rule, Schedule};

use crate::book::{Book, State};
use crate::dates::{day_number, from_day, from_day_number, timestamp_at, to_day, today};
use crate::error::{BookError, Result};
use crate::model::{
    Coming, Day, Money, MovementInput, Occurrence, RecurringInfo, RecurringInput, Repeat, move_kind,
};

/// Most movements one catch-up makes, so a schedule set far in the past
/// cannot hold the app up; the rest come the next time.
const CATCH_UP_MAX: usize = 2_000;

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// Adds a repeating movement and makes the movements already due (the
    /// first one, if it falls today or before). Returns its index.
    ///
    /// # Errors
    /// As [`Book::add_movement`], `Full` past 65,535 schedules, or I/O
    /// failures.
    pub fn add_recurring(&self, input: RecurringInput) -> Result<u16> {
        let mut s = self.lock();
        let mut schedule = s.schedule_from(&input, NO_NOTE)?;
        let name = input.movement.name.trim();
        if !name.is_empty() {
            schedule.note = s.names.add(name)?;
        }
        let index = s.recurring.add(schedule).map_err(full)?;
        s.catch_up(today())?;
        Ok(index)
    }

    /// Changes a repeating movement: it falls next on the first day of its
    /// rule from the input's date on. The movements it already made stay as
    /// they are.
    ///
    /// # Errors
    /// As [`Book::add_recurring`], and `NotFound` for an unknown index.
    pub fn update_recurring(&self, index: u16, input: RecurringInput) -> Result<()> {
        let mut s = self.lock();
        let note = s.recurring.get(index).ok_or(BookError::NotFound)?.note;
        let mut schedule = s.schedule_from(&input, note)?;
        let name = input.movement.name.trim();
        if schedule.note != NO_NOTE {
            s.names.set(schedule.note, name)?;
        } else if !name.is_empty() {
            schedule.note = s.names.add(name)?;
        }
        s.recurring.update(index, schedule)?;
        s.catch_up(today())?;
        Ok(())
    }

    /// Stops a repeating movement; the movements it made stay.
    ///
    /// # Errors
    /// `NotFound` for an unknown index, or I/O failures.
    pub fn stop_recurring(&self, index: u16) -> Result<()> {
        let mut s = self.lock();
        let schedule = s
            .recurring
            .get(index)
            .ok_or(BookError::NotFound)?
            .with_stopped(true);
        Ok(s.recurring.update(index, schedule)?)
    }

    /// Turns a repeating movement's notification on or off, and sets its
    /// time (also that of the movements it makes from now on).
    ///
    /// # Errors
    /// `NotFound` for an unknown index, or I/O failures.
    pub fn set_recurring_notify(
        &self,
        index: u16,
        notify: bool,
        hour: u8,
        minute: u8,
    ) -> Result<()> {
        let mut s = self.lock();
        let mut schedule = s
            .recurring
            .get(index)
            .ok_or(BookError::NotFound)?
            .with_notify(notify);
        schedule.hour = hour.min(23);
        schedule.minute = minute.min(59);
        Ok(s.recurring.update(index, schedule)?)
    }

    /// The repeating movements that have not stopped, the soonest first.
    pub fn recurring(&self) -> Vec<RecurringInfo> {
        let s = self.lock();
        let mut live: Vec<(i32, u16)> = (0..=u16::MAX)
            .zip(s.recurring.all())
            .filter(|(_, x)| !x.is_stopped())
            .map(|(i, x)| (x.next, i))
            .collect();
        live.sort_unstable();
        live.into_iter()
            .filter_map(|(_, i)| s.recurring_info(i))
            .collect()
    }

    /// A repeating movement, to fill its form.
    ///
    /// # Errors
    /// `NotFound` for an unknown index.
    pub fn recurring_input(&self, index: u16) -> Result<RecurringInput> {
        let s = self.lock();
        let x = s.recurring.get(index).ok_or(BookError::NotFound)?;
        let next = from_day_number(x.next).ok_or(BookError::NotFound)?;
        Ok(RecurringInput {
            movement: MovementInput {
                kind: move_kind(x.kind),
                amount_cents: x.amount_cents,
                name: s.names.get(x.note).unwrap_or("").to_owned(),
                category: (x.kind != Kind::Transfer && x.category != NO_CATEGORY)
                    .then_some(x.category),
                from: x.account,
                to: (x.kind == Kind::Transfer && x.to_account != NO_ACCOUNT)
                    .then_some(x.to_account),
                date: to_day(next),
                out_of_budget: x.is_out_of_budget(),
            },
            repeats: repeat_of(x),
            until: x.until.and_then(from_day_number).map(to_day),
            notify: x.notifies(),
            hour: x.hour,
            minute: x.minute,
        })
    }

    /// The repeating movement that made the movement at `index`, while it
    /// has not stopped.
    pub fn made_by(&self, index: u64) -> Option<u16> {
        let s = self.lock();
        let schedule = s.record(index).ok()?.schedule_index()?;
        s.recurring
            .get(schedule)
            .filter(|x| !x.is_stopped())
            .map(|_| schedule)
    }

    /// Makes the movements that fell due since the last time, each on its
    /// own day at its schedule's time, in one write. Returns how many.
    ///
    /// # Errors
    /// I/O failures.
    pub fn catch_up(&self) -> Result<u32> {
        self.lock().catch_up(today())
    }

    /// The next days the repeating movements with a notification fall on,
    /// the soonest first: at most `limit` (iOS keeps 64 notifications).
    pub fn upcoming(&self, limit: u32) -> Vec<Occurrence> {
        let s = self.lock();
        let limit = usize::try_from(limit).unwrap_or(usize::MAX);
        let mut all: Vec<(NaiveDate, u16)> = Vec::new();
        for (index, x) in (0..=u16::MAX).zip(s.recurring.all()) {
            if x.is_stopped() || !x.notifies() {
                continue;
            }
            let until = x.until.and_then(from_day_number);
            let mut day = from_day_number(x.next);
            for _ in 0..limit {
                let Some(d) = day.filter(|d| until.is_none_or(|u| *d <= u)) else {
                    break;
                };
                all.push((d, index));
                day = step(x, d);
            }
        }
        all.sort_unstable();
        all.truncate(limit);
        all.into_iter()
            .filter_map(|(d, index)| {
                let x = s.recurring.get(index)?;
                Some(Occurrence {
                    recurring: index,
                    date: to_day(d),
                    hour: x.hour,
                    minute: x.minute,
                })
            })
            .collect()
    }

    /// What the repeating movements still to come in `anchor`'s month will
    /// do to the balance. None for a month that is over.
    pub fn coming(&self, anchor: Day) -> Option<Coming> {
        let s = self.lock();
        let today = today();
        let start = from_day(anchor)?.with_day(1)?;
        let last = start.checked_add_months(Months::new(1))?.pred_opt()?;
        if last < today {
            return None;
        }
        let first = start.max(today);
        let mut balance = s.balance();
        let mut all: Vec<(NaiveDate, u16, Record)> = Vec::new();
        for (index, x) in (0..=u16::MAX).zip(s.recurring.all()) {
            if x.is_stopped() {
                continue;
            }
            let until = x
                .until
                .and_then(from_day_number)
                .map_or(last, |u| u.min(last));
            let mut day = from_day_number(x.next);
            while let Some(d) = day.filter(|d| *d <= until) {
                let mut r = record_of(x, timestamp_at(d, x.hour, x.minute)).with_schedule(index);
                r.note = x.note;
                if d < first {
                    balance += r.signed_cents();
                } else {
                    all.push((d, index, r));
                }
                day = step(x, d);
            }
        }
        all.sort_by_key(|(d, index, r)| (*d, r.timestamp, *index));
        let expected = balance + all.iter().map(|(_, _, r)| r.signed_cents()).sum::<i64>();
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };
        Some(Coming {
            movements: all
                .iter()
                .map(|(d, index, r)| s.movement(usize::from(*index), r, *d))
                .collect(),
            first: to_day(first),
            balance: money(balance),
            expected: money(expected),
            last: to_day(last),
        })
    }
}

impl State {
    /// A schedule from the form, checked as a movement is, with `note` as
    /// its name's slot. It falls first on the first day of its rule from
    /// the input's date on.
    fn schedule_from(&self, input: &RecurringInput, note: u32) -> Result<Schedule> {
        let template = self.record_from(&input.movement, 0, None)?;
        let start = from_day(input.movement.date).unwrap_or_else(today);
        let (rule, every, on) = parts(input.repeats, start);
        let mut schedule = Schedule {
            amount_cents: template.amount_cents,
            note,
            category: template.category,
            account: template.account,
            to_account: template.to_account,
            kind: template.kind,
            rule,
            flags: 0,
            on,
            every,
            hour: input.hour.min(23),
            minute: input.minute.min(59),
            next: 0,
            until: input.until.and_then(from_day).map(day_number),
        };
        schedule.next = day_number(first_on_or_after(&schedule, start));
        Ok(schedule
            .with_out_of_budget(input.movement.out_of_budget)
            .with_notify(input.notify))
    }

    /// Makes every movement due up to `today`; a schedule past its last day
    /// stops.
    pub(crate) fn catch_up(&mut self, today: NaiveDate) -> Result<u32> {
        let mut records: Vec<Record> = Vec::new();
        // Which records have a name, and the name: each gets its own copy,
        // so renaming one does not rename the others.
        let mut titled: Vec<(usize, String)> = Vec::new();
        let mut moved: Vec<(u16, Schedule)> = Vec::new();
        for (index, x) in (0..=u16::MAX).zip(self.recurring.all()) {
            if x.is_stopped() {
                continue;
            }
            let Some(mut next) = from_day_number(x.next) else {
                continue;
            };
            let until = x.until.and_then(from_day_number);
            let name = self.names.get(x.note).unwrap_or("");
            let before = records.len();
            let mut ended = false;
            while next <= today && until.is_none_or(|u| next <= u) && records.len() < CATCH_UP_MAX {
                let r = record_of(x, timestamp_at(next, x.hour, x.minute)).with_schedule(index);
                if !name.is_empty() {
                    titled.push((records.len(), name.to_owned()));
                }
                records.push(r);
                if let Some(d) = step(x, next) {
                    next = d;
                } else {
                    ended = true;
                    break;
                }
            }
            ended |= until.is_some_and(|u| next > u);
            if records.len() > before || ended {
                let mut x = x.with_stopped(ended);
                x.next = day_number(next);
                moved.push((index, x));
            }
        }
        if !titled.is_empty() {
            let copies: Vec<&str> = titled.iter().map(|(_, n)| n.as_str()).collect();
            let first = self.names.add_all(&copies)?;
            for (note, (i, _)) in (first..).zip(&titled) {
                records[*i].note = note;
            }
        }
        if !records.is_empty() {
            self.ledger.append_all(&records)?;
        }
        // After the movements: if this fails they are made again next
        // time, rather than lost.
        for (index, x) in moved {
            self.recurring.update(index, x)?;
        }
        Ok(u32::try_from(records.len()).unwrap_or(u32::MAX))
    }

    fn recurring_info(&self, index: u16) -> Option<RecurringInfo> {
        let x = self.recurring.get(index)?;
        let next = from_day_number(x.next)?;
        let mut r = record_of(x, timestamp_at(next, x.hour, x.minute)).with_schedule(index);
        r.note = x.note;
        Some(RecurringInfo {
            index,
            movement: self.movement(usize::from(index), &r, next),
            repeats: repeat_of(x),
            until: x.until.and_then(from_day_number).map(to_day),
            notify: x.notifies(),
            hour: x.hour,
            minute: x.minute,
        })
    }
}

/// A movement as the schedule makes it, without a name.
fn record_of(x: &Schedule, timestamp: i64) -> Record {
    let mut r = Record::new(timestamp, x.amount_cents, x.kind);
    r.account = x.account;
    r.category = x.category;
    r.to_account = x.to_account;
    r.with_out_of_budget(x.is_out_of_budget())
}

/// The rule, how many of its steps, and the weekday or day of the month;
/// what is missing or out of range comes from `start`.
fn parts(repeat: Repeat, start: NaiveDate) -> (Rule, u8, u8) {
    let weekday = u8::try_from(start.weekday().number_from_monday()).unwrap_or(1);
    let day = u8::try_from(start.day()).unwrap_or(1);
    match repeat {
        Repeat::Days { every } => (Rule::Days, every.max(1), 0),
        Repeat::Weeks { every, weekday: w } => (
            Rule::Weeks,
            every.max(1),
            if (1..=7).contains(&w) { w } else { weekday },
        ),
        Repeat::Months { every, day: d } => (
            Rule::Months,
            every.max(1),
            if (1..=31).contains(&d) { d } else { day },
        ),
    }
}

fn repeat_of(x: &Schedule) -> Repeat {
    match x.rule {
        Rule::Days => Repeat::Days { every: x.every },
        Rule::Weeks => Repeat::Weeks {
            every: x.every,
            weekday: x.on,
        },
        Rule::Months => Repeat::Months {
            every: x.every,
            day: x.on,
        },
    }
}

/// The first day of the schedule's rule on or after `date`.
fn first_on_or_after(x: &Schedule, date: NaiveDate) -> NaiveDate {
    match x.rule {
        Rule::Days => date,
        Rule::Weeks => {
            let now = date.weekday().number_from_monday();
            let ahead = (u32::from(x.on) + 7 - now) % 7;
            date.checked_add_days(Days::new(ahead.into()))
                .unwrap_or(date)
        }
        Rule::Months => {
            let this = on_day(date, x.on).unwrap_or(date);
            if this >= date {
                return this;
            }
            date.with_day(1)
                .and_then(|d| d.checked_add_months(Months::new(1)))
                .and_then(|d| on_day(d, x.on))
                .unwrap_or(date)
        }
    }
}

/// The day after `date` the schedule falls on; `None` past the calendar.
fn step(x: &Schedule, date: NaiveDate) -> Option<NaiveDate> {
    let every = u32::from(x.every.max(1));
    match x.rule {
        Rule::Days => date.checked_add_days(Days::new(every.into())),
        Rule::Weeks => date.checked_add_days(Days::new((7 * every).into())),
        Rule::Months => date
            .with_day(1)?
            .checked_add_months(Months::new(every))
            .and_then(|d| on_day(d, x.on)),
    }
}

/// Day `day` of `date`'s month; past the month's end, its last day.
fn on_day(date: NaiveDate, day: u8) -> Option<NaiveDate> {
    (1..=u32::from(day.max(1)))
        .rev()
        .find_map(|d| NaiveDate::from_ymd_opt(date.year(), date.month(), d))
}

/// A full schedules file, as Swift's error for it.
fn full(e: std::io::Error) -> BookError {
    if e.kind() == std::io::ErrorKind::StorageFull {
        BookError::Full
    } else {
        e.into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn date(y: i32, m: u32, d: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, d).unwrap()
    }

    fn schedule(rule: Rule, every: u8, on: u8) -> Schedule {
        Schedule {
            amount_cents: 100,
            note: NO_NOTE,
            category: 0,
            account: 0,
            to_account: NO_ACCOUNT,
            kind: Kind::Expense,
            rule,
            flags: 0,
            on,
            every,
            hour: 9,
            minute: 0,
            next: 0,
            until: None,
        }
    }

    #[test]
    fn the_31st_falls_on_each_months_last_day() {
        let x = schedule(Rule::Months, 1, 31);
        let first = first_on_or_after(&x, date(2027, 1, 10));
        assert_eq!(first, date(2027, 1, 31));
        let feb = step(&x, first).unwrap();
        assert_eq!(feb, date(2027, 2, 28));
        // Back to the 31st once the month has one.
        assert_eq!(step(&x, feb), Some(date(2027, 3, 31)));
        assert_eq!(step(&x, date(2027, 3, 31)), Some(date(2027, 4, 30)));
    }

    #[test]
    fn a_passed_day_of_the_month_waits_for_the_next() {
        let x = schedule(Rule::Months, 1, 7);
        assert_eq!(first_on_or_after(&x, date(2026, 12, 15)), date(2027, 1, 7));
        assert_eq!(first_on_or_after(&x, date(2026, 12, 7)), date(2026, 12, 7));
        // Every year: twelve months at a time, leap day included.
        let yearly = schedule(Rule::Months, 12, 29);
        assert_eq!(step(&yearly, date(2028, 2, 29)), Some(date(2029, 2, 28)));
    }

    #[test]
    fn weeks_and_days() {
        // 2026-12-15 is a Tuesday.
        let friday = schedule(Rule::Weeks, 1, 5);
        assert_eq!(
            first_on_or_after(&friday, date(2026, 12, 15)),
            date(2026, 12, 18)
        );
        let tuesday = schedule(Rule::Weeks, 2, 2);
        let first = first_on_or_after(&tuesday, date(2026, 12, 15));
        assert_eq!(first, date(2026, 12, 15));
        assert_eq!(step(&tuesday, first), Some(date(2026, 12, 29)));
        let every_ten = schedule(Rule::Days, 10, 0);
        assert_eq!(step(&every_ten, date(2026, 12, 25)), Some(date(2027, 1, 4)));
    }

    #[test]
    fn missing_parts_come_from_the_start() {
        let start = date(2026, 12, 15);
        assert_eq!(
            parts(
                Repeat::Weeks {
                    every: 0,
                    weekday: 9
                },
                start
            ),
            (Rule::Weeks, 1, 2)
        );
        assert_eq!(
            parts(Repeat::Months { every: 3, day: 0 }, start),
            (Rule::Months, 3, 15)
        );
    }
}
