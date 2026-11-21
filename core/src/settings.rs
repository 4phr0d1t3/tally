//! The user's preferences: one 32-byte slot in their own file.
//!
//! Slot layout:
//!
//! | bytes | field    | type                                  |
//! |-------|----------|---------------------------------------|
//! | 0     | currency | u8, index into `money::CURRENCIES`    |
//! | 1..32 | reserved | zero                                  |

use std::io;
use std::path::Path;

use crate::money::Currency;
use crate::record::RECORD_SIZE;
use crate::store::Store;

const MAGIC: [u8; 4] = *b"TALS";
const VERSION: u16 = 1;

pub struct Settings {
    store: Store,
    currency: u8,
}

impl Settings {
    /// Opens the settings file at `path`, creating it with the defaults if it
    /// does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a settings file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, slots) = Store::open(path, MAGIC, VERSION, |b| Ok(*b))?;
        let currency = slots.first().map_or(0, |b| b[0]);
        Ok(Self { store, currency })
    }

    /// Index into `money::CURRENCIES`.
    #[must_use]
    pub fn currency_index(&self) -> u8 {
        self.currency
    }

    #[must_use]
    pub fn currency(&self) -> Currency {
        Currency::get(self.currency)
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_currency(&mut self, index: u8) -> io::Result<()> {
        let mut b = [0u8; RECORD_SIZE];
        b[0] = index;
        self.store.write_at(0, &b)?;
        self.currency = index;
        Ok(())
    }
}
