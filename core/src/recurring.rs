//! Movements that repeat on their own: rent every month, a subscription
//! every week, savings every 15 days...
//!
//! One file (`recurring.tly`, `TALR`) with the same 32-byte slots as the
//! others, one per schedule, rewritten in place when it changes or moves
//! on. A schedule is never removed, only stopped: the movements it made
//! keep its index (`Record::schedule`). The calendar math is the caller's.
//!
//! | bytes  | field      | type                                                    |
//! |--------|------------|---------------------------------------------------------|
//! | 0..8   | amount     | i64 cents                                               |
//! | 8..12  | note       | u32, its name in `names.tly`; each movement made gets a copy |
//! | 12..14 | category   | u16                                                     |
//! | 14..16 | account    | u16                                                     |
//! | 16..18 | to_account | u16                                                     |
//! | 18     | kind, rule | u8: the movement's kind (low 4 bits); the rule (high 4 bits: 0 days, 1 weeks, 2 months) |
//! | 19     | flags      | u8: 1 stopped, 2 out of budgets, 4 notifies             |
//! | 20     | on         | u8: weekday 1 (Monday) to 7, or day of the month 1 to 31 |
//! | 21     | every      | u8: every how many days, weeks or months                |
//! | 22     | hour       | u8, of the notification and of the movements it makes   |
//! | 23     | minute     | u8                                                      |
//! | 24..28 | next       | i32: the next day it falls on, in days since 1970-01-01 |
//! | 28..32 | until      | i32: the last day it may fall on; 0 never ends          |

use std::io;
use std::path::Path;

use crate::record::{Kind, RECORD_SIZE};
use crate::store::{self, Store};

const MAGIC: [u8; 4] = *b"TALR";
const VERSION: u16 = 1;

const FLAG_STOPPED: u8 = 1;
const FLAG_OUT_OF_BUDGET: u8 = 2;
const FLAG_NOTIFY: u8 = 4;

/// How a schedule counts its steps.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Rule {
    /// Every `every` days.
    Days = 0,
    /// Every `every` weeks, on weekday `on`.
    Weeks = 1,
    /// Every `every` months (12: every year), on day `on`.
    Months = 2,
}

impl Rule {
    fn from_u8(value: u8) -> Option<Self> {
        match value {
            0 => Some(Self::Days),
            1 => Some(Self::Weeks),
            2 => Some(Self::Months),
            _ => None,
        }
    }
}

/// A movement that repeats, and when it falls next.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Schedule {
    pub amount_cents: i64,
    /// Index into the names file, or `NO_NOTE`.
    pub note: u32,
    pub category: u16,
    pub account: u16,
    pub to_account: u16,
    pub kind: Kind,
    pub rule: Rule,
    pub flags: u8,
    /// Weekday 1 (Monday) to 7, or day of the month 1 to 31.
    pub on: u8,
    /// At least 1.
    pub every: u8,
    pub hour: u8,
    pub minute: u8,
    /// The next day it falls on, in days since 1970-01-01.
    pub next: i32,
    /// The last day it may fall on; `None` never ends.
    pub until: Option<i32>,
}

impl Schedule {
    #[must_use]
    pub fn is_stopped(&self) -> bool {
        self.flags & FLAG_STOPPED != 0
    }

    #[must_use]
    pub fn with_stopped(mut self, stopped: bool) -> Self {
        self.set(FLAG_STOPPED, stopped);
        self
    }

    /// The movements it makes are left out of budgets.
    #[must_use]
    pub fn is_out_of_budget(&self) -> bool {
        self.flags & FLAG_OUT_OF_BUDGET != 0
    }

    #[must_use]
    pub fn with_out_of_budget(mut self, out: bool) -> Self {
        self.set(FLAG_OUT_OF_BUDGET, out);
        self
    }

    /// A notification each time it falls, at `hour:minute`.
    #[must_use]
    pub fn notifies(&self) -> bool {
        self.flags & FLAG_NOTIFY != 0
    }

    #[must_use]
    pub fn with_notify(mut self, notify: bool) -> Self {
        self.set(FLAG_NOTIFY, notify);
        self
    }

    fn set(&mut self, flag: u8, on: bool) {
        if on {
            self.flags |= flag;
        } else {
            self.flags &= !flag;
        }
    }

    fn to_bytes(self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[0..8].copy_from_slice(&self.amount_cents.to_le_bytes());
        b[8..12].copy_from_slice(&self.note.to_le_bytes());
        b[12..14].copy_from_slice(&self.category.to_le_bytes());
        b[14..16].copy_from_slice(&self.account.to_le_bytes());
        b[16..18].copy_from_slice(&self.to_account.to_le_bytes());
        b[18] = self.kind as u8 | (self.rule as u8) << 4;
        b[19] = self.flags;
        b[20] = self.on;
        b[21] = self.every;
        b[22] = self.hour;
        b[23] = self.minute;
        b[24..28].copy_from_slice(&self.next.to_le_bytes());
        b[28..32].copy_from_slice(&self.until.unwrap_or(0).to_le_bytes());
        b
    }

    fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        let kind = Kind::from_u8(b[18] & 0x0F).ok_or_else(|| store::invalid("unknown kind"))?;
        let rule = Rule::from_u8(b[18] >> 4).ok_or_else(|| store::invalid("unknown rule"))?;
        let mut amount = [0u8; 8];
        amount.copy_from_slice(&b[0..8]);
        let until = i32::from_le_bytes([b[28], b[29], b[30], b[31]]);
        Ok(Self {
            amount_cents: i64::from_le_bytes(amount),
            note: u32::from_le_bytes([b[8], b[9], b[10], b[11]]),
            category: u16::from_le_bytes([b[12], b[13]]),
            account: u16::from_le_bytes([b[14], b[15]]),
            to_account: u16::from_le_bytes([b[16], b[17]]),
            kind,
            rule,
            flags: b[19],
            on: b[20],
            every: b[21].max(1),
            hour: b[22],
            minute: b[23],
            next: i32::from_le_bytes([b[24], b[25], b[26], b[27]]),
            until: (until != 0).then_some(until),
        })
    }
}

/// The schedules file, open.
pub struct Recurring {
    store: Store,
    list: Vec<Schedule>,
}

impl Recurring {
    /// Opens the schedules file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a schedules file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, list) = Store::open(path, MAGIC, VERSION, Schedule::from_bytes)?;
        Ok(Self { store, list })
    }

    /// Every schedule, stopped ones included, by index.
    #[must_use]
    pub fn all(&self) -> &[Schedule] {
        &self.list
    }

    #[must_use]
    pub fn get(&self, index: u16) -> Option<&Schedule> {
        self.list.get(usize::from(index))
    }

    /// Adds a schedule and returns its index.
    ///
    /// # Errors
    /// `StorageFull` past 65,535 schedules (a movement keeps 1 + the
    /// index in a `u16`), or I/O failures; on error nothing changes.
    pub fn add(&mut self, schedule: Schedule) -> io::Result<u16> {
        let index = u16::try_from(self.list.len())
            .ok()
            .filter(|&i| i != u16::MAX)
            .ok_or_else(|| io::Error::new(io::ErrorKind::StorageFull, "too many schedules"))?;
        self.store.write_at(self.list.len(), &schedule.to_bytes())?;
        self.list.push(schedule);
        Ok(index)
    }

    /// Replaces the schedule at `index`.
    ///
    /// # Errors
    /// `NotFound` for an unknown index, or I/O failures; on error nothing
    /// changes.
    pub fn update(&mut self, index: u16, schedule: Schedule) -> io::Result<()> {
        let i = usize::from(index);
        if i >= self.list.len() {
            return Err(store::not_found());
        }
        self.store.write_at(i, &schedule.to_bytes())?;
        self.list[i] = schedule;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::record::NO_NOTE;

    fn rent() -> Schedule {
        Schedule {
            amount_cents: 1_200_000,
            note: NO_NOTE,
            category: 1,
            account: 2,
            to_account: u16::MAX,
            kind: Kind::Expense,
            rule: Rule::Months,
            flags: 0,
            on: 31,
            every: 1,
            hour: 9,
            minute: 30,
            next: 20_480,
            until: None,
        }
    }

    #[test]
    fn roundtrip() {
        let s = rent().with_notify(true).with_out_of_budget(true);
        assert_eq!(Schedule::from_bytes(&s.to_bytes()).unwrap(), s);
        let t = Schedule {
            kind: Kind::Transfer,
            rule: Rule::Weeks,
            until: Some(20_999),
            ..s
        };
        assert_eq!(Schedule::from_bytes(&t.to_bytes()).unwrap(), t);
        assert!(t.notifies() && t.is_out_of_budget() && !t.is_stopped());
        assert!(t.with_stopped(true).is_stopped());
        let mut b = s.to_bytes();
        b[18] = 0x30;
        assert!(Schedule::from_bytes(&b).is_err());
    }

    #[test]
    fn schedules_survive_reopening() {
        let dir = std::env::temp_dir().join(format!("tally-recurring-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("recurring.tly");

        let mut r = Recurring::open(&path).unwrap();
        assert_eq!(r.add(rent()).unwrap(), 0);
        let gym = Schedule {
            rule: Rule::Days,
            every: 15,
            ..rent()
        };
        assert_eq!(r.add(gym).unwrap(), 1);
        let moved = Schedule {
            next: 20_511,
            ..rent()
        };
        r.update(0, moved).unwrap();
        assert!(r.update(2, moved).is_err());

        let r = Recurring::open(&path).unwrap();
        assert_eq!(r.all(), [moved, gym]);
        assert_eq!(r.get(1), Some(&gym));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
