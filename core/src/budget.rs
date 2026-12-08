//! Budgets: how much the user plans to spend in a period, in total and,
//! within that total, for some category types or categories.
//!
//! One file (`budgets.tly`, `TALB`) with the same 32-byte slots as the
//! others. A slot is either a budget or one of its limits; a limit points
//! to its budget by slot index. Editing a budget rewrites its slot and marks
//! its old limits as removed before adding the new ones, so indices never
//! shift.
//!
//! Budget slot:
//!
//! | bytes  | field       | type                                          |
//! |--------|-------------|-----------------------------------------------|
//! | 0      | kind        | 1                                             |
//! | 1      | flags       | 1 archived, 2 rolls over what is left         |
//! | 2      | period      | u8: 0 day, 1 week, 2 month, 3 year, 4 last N days |
//! | 3..5   | days        | u16, for "last N days"                        |
//! | 5..9   | name        | u32, index into the names file                |
//! | 9..17  | amount      | i64 cents                                     |
//! | 17..32 | reserved    | zero                                          |
//!
//! Limit slot:
//!
//! | bytes  | field       | type                                          |
//! |--------|-------------|-----------------------------------------------|
//! | 0      | kind        | 2, or 3 once removed                          |
//! | 1      | target      | u8: 0 a category, 1 a category type           |
//! | 2..4   | budget      | u16, the budget's slot index                  |
//! | 4..6   | index       | u16, the category's or the type's             |
//! | 6..14  | amount      | i64 cents                                     |
//! | 14..32 | reserved    | zero                                          |

use std::io;
use std::path::Path;

use crate::record::RECORD_SIZE;
use crate::store::{self, Store};

const MAGIC: [u8; 4] = *b"TALB";
const VERSION: u16 = 1;

const KIND_BUDGET: u8 = 1;
const KIND_LIMIT: u8 = 2;
const KIND_REMOVED: u8 = 3;

const FLAG_ARCHIVED: u8 = 1;
const FLAG_ROLLOVER: u8 = 2;

/// A budget: how much for a period, and whether what is left of one period
/// goes to the next.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Budget {
    /// 0 day, 1 week, 2 month, 3 year, 4 the last `days` days.
    pub period: u8,
    pub days: u16,
    /// Index into the names file.
    pub name: u32,
    pub amount_cents: i64,
    pub flags: u8,
}

impl Budget {
    #[must_use]
    pub fn is_archived(&self) -> bool {
        self.flags & FLAG_ARCHIVED != 0
    }

    #[must_use]
    pub fn rolls_over(&self) -> bool {
        self.flags & FLAG_ROLLOVER != 0
    }

    #[must_use]
    pub fn with_rollover(mut self, on: bool) -> Self {
        if on {
            self.flags |= FLAG_ROLLOVER;
        } else {
            self.flags &= !FLAG_ROLLOVER;
        }
        self
    }

    fn to_bytes(self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[0] = KIND_BUDGET;
        b[1] = self.flags;
        b[2] = self.period;
        b[3..5].copy_from_slice(&self.days.to_le_bytes());
        b[5..9].copy_from_slice(&self.name.to_le_bytes());
        b[9..17].copy_from_slice(&self.amount_cents.to_le_bytes());
        b
    }
}

/// What a limit is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    Category(u16),
    /// A category type, by its position in `Group::ALL`.
    Group(u8),
}

/// Part of a budget's amount set aside for a category or a category type.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Limit {
    pub target: Target,
    pub amount_cents: i64,
}

#[derive(Clone, Copy, Debug)]
enum Slot {
    Budget(Budget),
    Limit { budget: u16, limit: Limit },
    Removed,
}

impl Slot {
    fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        let i64_at = |at: usize| {
            let mut x = [0u8; 8];
            x.copy_from_slice(&b[at..at + 8]);
            i64::from_le_bytes(x)
        };
        let u16_at = |at: usize| u16::from_le_bytes([b[at], b[at + 1]]);
        Ok(match b[0] {
            KIND_BUDGET => Self::Budget(Budget {
                flags: b[1],
                period: b[2],
                days: u16_at(3),
                name: u32::from_le_bytes([b[5], b[6], b[7], b[8]]),
                amount_cents: i64_at(9),
            }),
            KIND_LIMIT => {
                let index = u16_at(4);
                let target = match b[1] {
                    0 => Target::Category(index),
                    1 => {
                        Target::Group(u8::try_from(index).map_err(|_| store::invalid("bad type"))?)
                    }
                    _ => return Err(store::invalid("unknown budget limit")),
                };
                Self::Limit {
                    budget: u16_at(2),
                    limit: Limit {
                        target,
                        amount_cents: i64_at(6),
                    },
                }
            }
            KIND_REMOVED => Self::Removed,
            _ => return Err(store::invalid("unknown budget slot")),
        })
    }

    fn to_bytes(self) -> [u8; RECORD_SIZE] {
        match self {
            Self::Budget(budget) => budget.to_bytes(),
            Self::Limit { budget, limit } => {
                let mut b = [0u8; RECORD_SIZE];
                b[0] = KIND_LIMIT;
                let index = match limit.target {
                    Target::Category(c) => c,
                    Target::Group(g) => {
                        b[1] = 1;
                        u16::from(g)
                    }
                };
                b[2..4].copy_from_slice(&budget.to_le_bytes());
                b[4..6].copy_from_slice(&index.to_le_bytes());
                b[6..14].copy_from_slice(&limit.amount_cents.to_le_bytes());
                b
            }
            Self::Removed => {
                let mut b = [0u8; RECORD_SIZE];
                b[0] = KIND_REMOVED;
                b
            }
        }
    }
}

/// The budgets file, open.
pub struct Budgets {
    store: Store,
    slots: Vec<Slot>,
}

impl Budgets {
    /// Opens the budgets file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a budgets file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, slots) = Store::open(path, MAGIC, VERSION, Slot::from_bytes)?;
        Ok(Self { store, slots })
    }

    /// Budgets that are not archived, with their index, in the order they
    /// were added.
    pub fn active(&self) -> impl Iterator<Item = (u16, Budget)> + '_ {
        (0..=u16::MAX)
            .zip(&self.slots)
            .filter_map(|(i, s)| match s {
                Slot::Budget(b) if !b.is_archived() => Some((i, *b)),
                _ => None,
            })
    }

    #[must_use]
    pub fn get(&self, index: u16) -> Option<Budget> {
        match self.slots.get(usize::from(index)) {
            Some(Slot::Budget(b)) => Some(*b),
            _ => None,
        }
    }

    /// The limits of the budget at `index`.
    #[must_use]
    pub fn limits(&self, index: u16) -> Vec<Limit> {
        self.slots
            .iter()
            .filter_map(|s| match s {
                Slot::Limit { budget, limit } if *budget == index => Some(*limit),
                _ => None,
            })
            .collect()
    }

    /// Adds a budget with its limits, in a single write, and returns its
    /// index.
    ///
    /// # Errors
    /// `StorageFull` past 65,535 slots, or I/O failures; on error nothing
    /// changes in memory.
    pub fn add(&mut self, budget: Budget, limits: &[Limit]) -> io::Result<u16> {
        let index = self.next_index(1 + limits.len())?;
        let mut new = vec![Slot::Budget(budget)];
        new.extend(limits.iter().map(|&limit| Slot::Limit {
            budget: index,
            limit,
        }));
        self.append(new)?;
        Ok(index)
    }

    /// Replaces the budget at `index` and its limits.
    ///
    /// # Errors
    /// `NotFound` if there is no budget there, `StorageFull`, or I/O
    /// failures.
    pub fn update(&mut self, index: u16, budget: Budget, limits: &[Limit]) -> io::Result<()> {
        if self.get(index).is_none() {
            return Err(store::not_found());
        }
        self.next_index(limits.len())?;
        self.write(usize::from(index), Slot::Budget(budget))?;
        let old: Vec<usize> = (0..self.slots.len())
            .filter(|&i| matches!(self.slots[i], Slot::Limit { budget, .. } if budget == index))
            .collect();
        for i in old {
            self.write(i, Slot::Removed)?;
        }
        self.append(
            limits
                .iter()
                .map(|&limit| Slot::Limit {
                    budget: index,
                    limit,
                })
                .collect(),
        )
    }

    /// Marks the budget at `index` as archived.
    ///
    /// # Errors
    /// `NotFound` if there is no budget there, or I/O failures.
    pub fn archive(&mut self, index: u16) -> io::Result<()> {
        let mut budget = self.get(index).ok_or_else(store::not_found)?;
        budget.flags |= FLAG_ARCHIVED;
        self.write(usize::from(index), Slot::Budget(budget))
    }

    fn next_index(&self, more: usize) -> io::Result<u16> {
        if self.slots.len() + more > usize::from(u16::MAX) {
            return Err(io::Error::new(
                io::ErrorKind::StorageFull,
                "too many budgets",
            ));
        }
        // Below u16::MAX, checked just above.
        Ok(u16::try_from(self.slots.len()).unwrap_or(u16::MAX))
    }

    fn write(&mut self, index: usize, slot: Slot) -> io::Result<()> {
        self.store.write_at(index, &slot.to_bytes())?;
        self.slots[index] = slot;
        Ok(())
    }

    fn append(&mut self, slots: Vec<Slot>) -> io::Result<()> {
        if slots.is_empty() {
            return Ok(());
        }
        let mut buf = Vec::with_capacity(slots.len() * RECORD_SIZE);
        for s in &slots {
            buf.extend_from_slice(&s.to_bytes());
        }
        self.store.write_at(self.slots.len(), &buf)?;
        self.slots.extend(slots);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn budget(amount: i64) -> Budget {
        Budget {
            period: 2,
            days: 0,
            name: 7,
            amount_cents: amount,
            flags: 0,
        }
    }

    #[test]
    fn budgets_and_limits_survive_reopening_and_edits() {
        let dir = std::env::temp_dir().join(format!("tally-budgets-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("budgets.tly");

        let mut b = Budgets::open(&path).unwrap();
        let food = Limit {
            target: Target::Group(2),
            amount_cents: 600_000,
        };
        let uber = Limit {
            target: Target::Category(6),
            amount_cents: 150_000,
        };
        let month = b.add(budget(2_000_000), &[food, uber]).unwrap();
        let trip = b.add(budget(500_000).with_rollover(true), &[]).unwrap();
        assert_eq!(b.limits(month), [food, uber]);

        // Editing drops the old limits and keeps indices.
        b.update(month, budget(2_500_000), &[uber]).unwrap();
        b.archive(trip).unwrap();

        let b = Budgets::open(&path).unwrap();
        let active: Vec<_> = b.active().collect();
        assert_eq!(active, [(month, budget(2_500_000))]);
        assert_eq!(b.limits(month), [uber]);
        assert!(b.get(trip).unwrap().rolls_over());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
