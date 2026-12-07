//! The user's preferences: one 32-byte slot in their own file.
//!
//! Slot layout:
//!
//! | bytes | field      | type                                |
//! |-------|------------|-------------------------------------|
//! | 0     | currency   | u8, index into `money::CURRENCIES`  |
//! | 1     | week start | u8: 0 Monday, 1 Sunday, 2 Saturday  |
//! | 2..32 | reserved   | zero                                |
//!
//! Week start was a reserved byte before, so older files read as Monday.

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

    /// Rewrites the whole slot, so the other preferences stay.
    fn set(&mut self, byte: usize, value: u8) -> io::Result<()> {
        let mut slot = self.slot;
        slot[byte] = value;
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
        s.set_currency(2).unwrap();
        s.set_week_start(1).unwrap();
        let s = Settings::open(&path).unwrap();
        assert_eq!((s.currency_index(), s.week_start()), (2, 1));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
