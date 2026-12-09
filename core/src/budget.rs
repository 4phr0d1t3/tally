//! The budget: how much the user plans to spend (or expects to earn) in each
//! category, each amount with its own period (a month, a year...).
//!
//! One file (`budgets.tly`, `TALB`) with the same 32-byte slots as the
//! others. Every change appends a plan; nothing is rewritten. A plan holds
//! either for one period only, or from its period on: for a day, the plan
//! that applies is the last one written that covers it.
//!
//! | bytes  | field    | type                                                  |
//! |--------|----------|-------------------------------------------------------|
//! | 0      | flags    | u8: 1 this period only, 2 what is left rolls over, 4 for a whole category type |
//! | 1      | period   | u8: 0 day, 1 week, 2 month, 3 year, 4 last N days     |
//! | 2..4   | days     | u16, for "last N days"                                |
//! | 4..6   | category | u16, or the type's position with flag 4               |
//! | 6..10  | start    | i32, first day of its period, in days since 1970-01-01 |
//! | 10..18 | amount   | i64 cents; 0 takes the category out of the budget     |
//! | 18..32 | reserved | zero                                                  |

use std::io;
use std::path::Path;

use crate::record::RECORD_SIZE;
use crate::store::Store;

const MAGIC: [u8; 4] = *b"TALB";
const VERSION: u16 = 1;

const FLAG_ONLY: u8 = 1;
const FLAG_ROLLOVER: u8 = 2;
const FLAG_TYPE: u8 = 4;

/// An amount planned for a category.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Plan {
    pub category: u16,
    /// 0 day, 1 week, 2 month, 3 year, 4 the last `days` days.
    pub period: u8,
    pub days: u16,
    /// First day of the period it starts in, in days since 1970-01-01.
    pub start: i32,
    pub amount_cents: i64,
    pub flags: u8,
}

impl Plan {
    /// Only for the period it starts in; otherwise from then on.
    #[must_use]
    pub fn only_once(&self) -> bool {
        self.flags & FLAG_ONLY != 0
    }

    #[must_use]
    pub fn rolls_over(&self) -> bool {
        self.flags & FLAG_ROLLOVER != 0
    }

    /// For a whole category type: `category` is the type's position.
    #[must_use]
    pub fn for_type(&self) -> bool {
        self.flags & FLAG_TYPE != 0
    }

    #[must_use]
    pub fn with_flags(mut self, only_once: bool, rollover: bool, for_type: bool) -> Self {
        self.flags = (u8::from(only_once) * FLAG_ONLY)
            | (u8::from(rollover) * FLAG_ROLLOVER)
            | (u8::from(for_type) * FLAG_TYPE);
        self
    }

    fn to_bytes(self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[0] = self.flags;
        b[1] = self.period;
        b[2..4].copy_from_slice(&self.days.to_le_bytes());
        b[4..6].copy_from_slice(&self.category.to_le_bytes());
        b[6..10].copy_from_slice(&self.start.to_le_bytes());
        b[10..18].copy_from_slice(&self.amount_cents.to_le_bytes());
        b
    }

    #[allow(clippy::unnecessary_wraps)] // The store's parsers may fail.
    fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        let mut amount = [0u8; 8];
        amount.copy_from_slice(&b[10..18]);
        Ok(Self {
            flags: b[0],
            period: b[1],
            days: u16::from_le_bytes([b[2], b[3]]),
            category: u16::from_le_bytes([b[4], b[5]]),
            start: i32::from_le_bytes([b[6], b[7], b[8], b[9]]),
            amount_cents: i64::from_le_bytes(amount),
        })
    }
}

/// The budget file, open: every plan ever written, oldest first.
pub struct Budgets {
    store: Store,
    plans: Vec<Plan>,
}

impl Budgets {
    /// Opens the budget file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a budget file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, plans) = Store::open(path, MAGIC, VERSION, Plan::from_bytes)?;
        Ok(Self { store, plans })
    }

    /// Every plan, oldest first: the caller works out which one applies,
    /// since that takes the calendar.
    #[must_use]
    pub fn plans(&self) -> &[Plan] {
        &self.plans
    }

    /// Writes a plan after every other.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn add(&mut self, plan: Plan) -> io::Result<()> {
        self.store.write_at(self.plans.len(), &plan.to_bytes())?;
        self.plans.push(plan);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plans_survive_reopening() {
        let dir = std::env::temp_dir().join(format!("tally-budgets-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("budgets.tly");

        let rent = Plan {
            category: 1,
            period: 2,
            days: 0,
            start: 20_400,
            amount_cents: 1_200_000,
            flags: 0,
        };
        let once = Plan {
            start: 20_431,
            amount_cents: 900_000,
            ..rent
        }
        .with_flags(true, true, false);
        let mut b = Budgets::open(&path).unwrap();
        b.add(rent).unwrap();
        b.add(once).unwrap();

        let b = Budgets::open(&path).unwrap();
        assert_eq!(b.plans(), [rent, once]);
        assert!(b.plans()[1].only_once() && b.plans()[1].rolls_over());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
