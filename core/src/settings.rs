//! The user's preferences: one 32-byte slot in their own file.
//!
//! Slot layout:
//!
//! | bytes | field            | type                                  |
//! |-------|------------------|---------------------------------------|
//! | 0     | currency         | u8, index into `money::CURRENCIES`    |
//! | 1     | week start       | u8: 0 Monday, 1 Sunday, 2 Saturday    |
//! | 2..4  | expense category | u16, the one new expenses start with  |
//! | 4..6  | income category  | u16, the one new income starts with   |
//! | 6     | accent           | u8: 0 the system's, n palette n - 1   |
//! | 7..32 | reserved         | zero                                  |
//!
//! These were reserved bytes before, so older files read as Monday,
//! category 0 ("Other") for both, and the system's accent.

use std::io;
use std::path::Path;

use crate::money::Currency;
use crate::record::RECORD_SIZE;
use crate::store::Store;

const MAGIC: [u8; 4] = *b"TALS";
const VERSION: u16 = 1;

pub struct Settings {
    store: Store,
    slot: [u8; RECORD_SIZE],
}

const CURRENCY: usize = 0;
const WEEK_START: usize = 1;
const EXPENSE_CATEGORY: usize = 2;
const INCOME_CATEGORY: usize = 4;
const ACCENT: usize = 6;

impl Settings {
    /// Opens the settings file at `path`, creating it with the defaults if it
    /// does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a settings file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, slots) = Store::open(path, MAGIC, VERSION, |b| Ok(*b))?;
        let slot = slots.first().copied().unwrap_or([0; RECORD_SIZE]);
        Ok(Self { store, slot })
    }

    /// Index into `money::CURRENCIES`.
    #[must_use]
    pub fn currency_index(&self) -> u8 {
        self.slot[CURRENCY]
    }

    #[must_use]
    pub fn currency(&self) -> Currency {
        Currency::get(self.slot[CURRENCY])
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_currency(&mut self, index: u8) -> io::Result<()> {
        self.set(CURRENCY, index)
    }

    /// 0 Monday, 1 Sunday, 2 Saturday.
    #[must_use]
    pub fn week_start(&self) -> u8 {
        self.slot[WEEK_START]
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_week_start(&mut self, value: u8) -> io::Result<()> {
        self.set(WEEK_START, value)
    }

    /// The category new movements start with: of income if `income`,
    /// else of expenses.
    #[must_use]
    pub fn default_category(&self, income: bool) -> u16 {
        let at = if income {
            INCOME_CATEGORY
        } else {
            EXPENSE_CATEGORY
        };
        u16::from_le_bytes([self.slot[at], self.slot[at + 1]])
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_default_category(&mut self, income: bool, category: u16) -> io::Result<()> {
        let at = if income {
            INCOME_CATEGORY
        } else {
            EXPENSE_CATEGORY
        };
        self.write(at, &category.to_le_bytes())
    }

    /// The app's accent color: 0 the system's, `n` the palette's `n - 1`.
    #[must_use]
    pub fn accent(&self) -> u8 {
        self.slot[ACCENT]
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_accent(&mut self, value: u8) -> io::Result<()> {
        self.set(ACCENT, value)
    }

    fn set(&mut self, byte: usize, value: u8) -> io::Result<()> {
        self.write(byte, &[value])
    }

    /// Rewrites the whole slot, so the other preferences stay.
    fn write(&mut self, at: usize, bytes: &[u8]) -> io::Result<()> {
        let mut slot = self.slot;
        slot[at..at + bytes.len()].copy_from_slice(bytes);
        self.store.write_at(0, &slot)?;
        self.slot = slot;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_preference_keeps_the_others() {
        let dir = std::env::temp_dir().join(format!("tally-settings-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.tly");
        let mut s = Settings::open(&path).unwrap();
        assert_eq!((s.currency_index(), s.week_start()), (0, 0));
        assert_eq!(
            (s.default_category(false), s.default_category(true)),
            (0, 0)
        );
        s.set_currency(2).unwrap();
        s.set_week_start(1).unwrap();
        s.set_default_category(false, 300).unwrap();
        s.set_default_category(true, 7).unwrap();
        s.set_accent(5).unwrap();
        let s = Settings::open(&path).unwrap();
        assert_eq!(s.accent(), 5);
        assert_eq!((s.currency_index(), s.week_start()), (2, 1));
        assert_eq!(
            (s.default_category(false), s.default_category(true)),
            (300, 7)
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
