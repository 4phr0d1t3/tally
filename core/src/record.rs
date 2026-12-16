//! One money movement, stored as a fixed 32-byte little-endian record.
//!
//! Byte layout:
//!
//! | bytes  | field        | type |
//! |--------|--------------|------|
//! | 0..8   | timestamp    | i64  |
//! | 8..16  | amount_cents | i64  |
//! | 16..20 | note         | u32  |
//! | 20..22 | category     | u16  |
//! | 22..24 | account      | u16  |
//! | 24..26 | to_account   | u16  |
//! | 26     | kind         | u8   |
//! | 27     | flags        | u8: 1 deleted, 2 out of budgets, 4 a wallet's starting balance |
//! | 28..30 | schedule     | u16: 1 + the repeating movement that made it (`recurring.tly`); 0 none |
//! | 30..32 | reserved     | zero |

use std::io;

/// Size of one record on disk, in bytes.
pub const RECORD_SIZE: usize = 32;

/// Marks "no note" in [`Record::note`].
pub const NO_NOTE: u32 = u32::MAX;

/// Marks "no account" in [`Record::to_account`].
pub const NO_ACCOUNT: u16 = u16::MAX;

/// Marks "no category" in [`Record::category`], as in transfers.
pub const NO_CATEGORY: u16 = u16::MAX;

const FLAG_DELETED: u8 = 1;
/// Left out of budgets: a one-off the user does not want counted.
const FLAG_OUT_OF_BUDGET: u8 = 2;
/// What a wallet held when it was added: it counts in its balance, and
/// nowhere else (not income, not spending).
const FLAG_STARTING: u8 = 4;

/// Direction of a movement.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Kind {
    Expense = 0,
    Income = 1,
    /// Between two of the user's own accounts; does not change the total balance.
    Transfer = 2,
}

impl Kind {
    pub(crate) fn from_u8(value: u8) -> Option<Self> {
        match value {
            0 => Some(Self::Expense),
            1 => Some(Self::Income),
            2 => Some(Self::Transfer),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Record {
    /// Unix time in seconds (UTC).
    pub timestamp: i64,
    /// Always positive; [`Record::kind`] gives the direction.
    pub amount_cents: i64,
    /// Index into the names file, or [`NO_NOTE`].
    pub note: u32,
    /// Index into the categories file, or [`NO_CATEGORY`].
    pub category: u16,
    /// Index into the wallets file.
    pub account: u16,
    /// Destination account for transfers, or [`NO_ACCOUNT`].
    pub to_account: u16,
    pub kind: Kind,
    pub flags: u8,
    /// 1 + the index of the repeating movement that made it; 0 for none
    /// (older files have zeros here). See [`Record::schedule_index`].
    pub schedule: u16,
}

impl Record {
    #[must_use]
    pub fn new(timestamp: i64, amount_cents: i64, kind: Kind) -> Self {
        Self {
            timestamp,
            amount_cents,
            note: NO_NOTE,
            category: 0,
            account: 0,
            to_account: NO_ACCOUNT,
            kind,
            flags: 0,
            schedule: 0,
        }
    }

    /// The repeating movement that made it, if one did.
    #[must_use]
    pub fn schedule_index(&self) -> Option<u16> {
        self.schedule.checked_sub(1)
    }

    /// Made by the repeating movement at `index`.
    #[must_use]
    pub fn with_schedule(mut self, index: u16) -> Self {
        self.schedule = index.saturating_add(1);
        self
    }

    #[must_use]
    pub fn is_deleted(&self) -> bool {
        self.flags & FLAG_DELETED != 0
    }

    #[must_use]
    pub fn is_starting_balance(&self) -> bool {
        self.flags & FLAG_STARTING != 0
    }

    #[must_use]
    pub fn as_starting_balance(mut self) -> Self {
        self.flags |= FLAG_STARTING;
        self
    }

    #[must_use]
    pub fn is_out_of_budget(&self) -> bool {
        self.flags & FLAG_OUT_OF_BUDGET != 0
    }

    #[must_use]
    pub fn with_out_of_budget(mut self, out: bool) -> Self {
        if out {
            self.flags |= FLAG_OUT_OF_BUDGET;
        } else {
            self.flags &= !FLAG_OUT_OF_BUDGET;
        }
        self
    }

    /// Returns a copy marked as deleted. Deleted records stay in the file so
    /// indices never shift, but they no longer count.
    #[must_use]
    pub fn deleted(mut self) -> Self {
        self.flags |= FLAG_DELETED;
        self
    }

    /// Effect on the total balance, in cents.
    #[must_use]
    pub fn signed_cents(&self) -> i64 {
        if self.is_deleted() {
            return 0;
        }
        match self.kind {
            Kind::Expense => -self.amount_cents,
            Kind::Income => self.amount_cents,
            Kind::Transfer => 0,
        }
    }

    #[must_use]
    pub fn to_bytes(&self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[0..8].copy_from_slice(&self.timestamp.to_le_bytes());
        b[8..16].copy_from_slice(&self.amount_cents.to_le_bytes());
        b[16..20].copy_from_slice(&self.note.to_le_bytes());
        b[20..22].copy_from_slice(&self.category.to_le_bytes());
        b[22..24].copy_from_slice(&self.account.to_le_bytes());
        b[24..26].copy_from_slice(&self.to_account.to_le_bytes());
        b[26] = self.kind as u8;
        b[27] = self.flags;
        b[28..30].copy_from_slice(&self.schedule.to_le_bytes());
        b
    }

    /// # Errors
    /// Returns `InvalidData` if the kind byte is unknown.
    pub fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        let kind = Kind::from_u8(b[26])
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "unknown record kind"))?;
        Ok(Self {
            timestamp: i64::from_le_bytes(array(b, 0)),
            amount_cents: i64::from_le_bytes(array(b, 8)),
            note: u32::from_le_bytes(array(b, 16)),
            category: u16::from_le_bytes(array(b, 20)),
            account: u16::from_le_bytes(array(b, 22)),
            to_account: u16::from_le_bytes(array(b, 24)),
            kind,
            flags: b[27],
            schedule: u16::from_le_bytes(array(b, 28)),
        })
    }
}

fn array<const N: usize>(b: &[u8; RECORD_SIZE], at: usize) -> [u8; N] {
    let mut out = [0u8; N];
    out.copy_from_slice(&b[at..at + N]);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        let mut r = Record::new(1_763_600_000, 12_550, Kind::Transfer);
        r.note = 7;
        r.category = 3;
        r.account = 1;
        r.to_account = 2;
        assert_eq!(Record::from_bytes(&r.to_bytes()).unwrap(), r);
        let made = r.with_schedule(0);
        assert_eq!(made.schedule_index(), Some(0));
        assert_eq!(Record::from_bytes(&made.to_bytes()).unwrap(), made);
        assert_eq!(r.schedule_index(), None);
    }

    #[test]
    fn reserved_bytes_are_zero() {
        let b = Record::new(-1, i64::MAX, Kind::Income).to_bytes();
        assert_eq!(&b[28..], &[0; 4]);
        let b = Record::new(-1, i64::MAX, Kind::Income)
            .with_schedule(u16::MAX - 1)
            .to_bytes();
        assert_eq!(&b[30..], &[0; 2]);
    }

    #[test]
    fn unknown_kind_is_rejected() {
        let mut b = Record::new(0, 1, Kind::Expense).to_bytes();
        b[26] = 9;
        assert!(Record::from_bytes(&b).is_err());
    }

    #[test]
    fn signed_cents() {
        assert_eq!(Record::new(0, 500, Kind::Expense).signed_cents(), -500);
        assert_eq!(Record::new(0, 500, Kind::Income).signed_cents(), 500);
        assert_eq!(Record::new(0, 500, Kind::Transfer).signed_cents(), 0);
        assert_eq!(
            Record::new(0, 500, Kind::Income).deleted().signed_cents(),
            0
        );
    }
}
