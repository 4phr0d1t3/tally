//! The user's preferences: one 32-byte slot in their own file.
//!
//! Slot layout:
//!
//! | bytes | field            | type                                  |
//! |-------|------------------|---------------------------------------|
//! | 0     | currency         | u8, index into `money::CURRENCIES`    |
//! | 1     | unused           | was the week start (weeks start on Monday); old files may hold 1 or 2 |
//! | 2..4  | expense category | u16, the one new expenses start with  |
//! | 4..6  | income category  | u16, the one new income starts with   |
//! | 6     | accent           | u8: 0 the system's, n palette n - 1, 255 the user's own |
//! | 7..10 | own accent       | red, green, blue                      |
//! | 10     | insights         | u8: 1 leave out what is out of budgets |
//! | 11..13 | expense wallet   | u16, the one new expenses start with  |
//! | 13..15 | income wallet    | u16, the one new income starts with   |
//! | 15     | lock             | u8: 1 asks for Face ID, Touch ID or the passcode on opening |
//! | 16..18 | adjustments      | u16: 1 + the category of balance adjustments; 0 none yet |
//! | 18     | adjustments out  | u8: 1 adjustments start out of budgets |
//! | 19..21 | transfer from    | u16: 1 + the wallet new transfers leave; 0 none |
//! | 21..23 | transfer to      | u16: 1 + the wallet new transfers reach; 0 none |
//! | 23..32 | reserved         | zero                                  |
//!
//! These were reserved bytes before, so older files read as category 0
//! ("Other") and wallet 0 for both, and the system's accent.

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
const EXPENSE_CATEGORY: usize = 2;
const INCOME_CATEGORY: usize = 4;
const ACCENT: usize = 6;
const ACCENT_RGB: usize = 7;
const INSIGHTS: usize = 10;
const EXPENSE_WALLET: usize = 11;
const INCOME_WALLET: usize = 13;
const LOCK: usize = 15;
const ADJUSTMENTS: usize = 16;
const ADJUSTMENTS_OUT: usize = 18;
const TRANSFER_FROM: usize = 19;
const TRANSFER_TO: usize = 21;
/// `accent` for the user's own color.
pub const OWN_ACCENT: u8 = 255;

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

    /// The wallet new movements start with: of income if `income`, else
    /// of expenses.
    #[must_use]
    pub fn default_wallet(&self, income: bool) -> u16 {
        let at = if income {
            INCOME_WALLET
        } else {
            EXPENSE_WALLET
        };
        u16::from_le_bytes([self.slot[at], self.slot[at + 1]])
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_default_wallet(&mut self, income: bool, wallet: u16) -> io::Result<()> {
        let at = if income {
            INCOME_WALLET
        } else {
            EXPENSE_WALLET
        };
        self.write(at, &wallet.to_le_bytes())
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

    /// The user's own accent color, red, green and blue.
    #[must_use]
    pub fn accent_rgb(&self) -> [u8; 3] {
        [
            self.slot[ACCENT_RGB],
            self.slot[ACCENT_RGB + 1],
            self.slot[ACCENT_RGB + 2],
        ]
    }

    /// Makes `rgb` the accent, in one write.
    ///
    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_accent_rgb(&mut self, rgb: [u8; 3]) -> io::Result<()> {
        self.write(ACCENT, &[OWN_ACCENT, rgb[0], rgb[1], rgb[2]])
    }

    /// Whether Insights leave out movements marked out of budgets.
    #[must_use]
    pub fn insights_skip_out_of_budget(&self) -> bool {
        self.slot[INSIGHTS] == 1
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_insights_skip_out_of_budget(&mut self, skip: bool) -> io::Result<()> {
        self.set(INSIGHTS, u8::from(skip))
    }

    /// Whether the app asks for Face ID, Touch ID or the passcode when it
    /// opens.
    #[must_use]
    pub fn locked(&self) -> bool {
        self.slot[LOCK] == 1
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_locked(&mut self, locked: bool) -> io::Result<()> {
        self.set(LOCK, u8::from(locked))
    }

    /// The category balance adjustments go to, once there is one.
    #[must_use]
    pub fn adjustment_category(&self) -> Option<u16> {
        u16::from_le_bytes([self.slot[ADJUSTMENTS], self.slot[ADJUSTMENTS + 1]]).checked_sub(1)
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_adjustment_category(&mut self, category: u16) -> io::Result<()> {
        self.write(ADJUSTMENTS, &category.saturating_add(1).to_le_bytes())
    }

    /// Whether balance adjustments start out of budgets.
    #[must_use]
    pub fn adjustments_out_of_budget(&self) -> bool {
        self.slot[ADJUSTMENTS_OUT] == 1
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_adjustments_out_of_budget(&mut self, out: bool) -> io::Result<()> {
        self.set(ADJUSTMENTS_OUT, u8::from(out))
    }

    /// The wallet new transfers reach if `to`, else the one they leave;
    /// `None` until the user picks one.
    #[must_use]
    pub fn transfer_wallet(&self, to: bool) -> Option<u16> {
        let at = if to { TRANSFER_TO } else { TRANSFER_FROM };
        u16::from_le_bytes([self.slot[at], self.slot[at + 1]]).checked_sub(1)
    }

    /// # Errors
    /// I/O failures; on error nothing changes in memory.
    pub fn set_transfer_wallet(&mut self, to: bool, wallet: u16) -> io::Result<()> {
        let at = if to { TRANSFER_TO } else { TRANSFER_FROM };
        self.write(at, &wallet.saturating_add(1).to_le_bytes())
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
        assert_eq!(s.currency_index(), 0);
        assert_eq!((s.default_wallet(false), s.default_wallet(true)), (0, 0));
        assert_eq!(
            (s.default_category(false), s.default_category(true)),
            (0, 0)
        );
        s.set_currency(2).unwrap();
        s.set_default_wallet(false, 3).unwrap();
        s.set_default_wallet(true, 1).unwrap();
        s.set_default_category(false, 300).unwrap();
        s.set_default_category(true, 7).unwrap();
        s.set_accent(5).unwrap();
        assert!(!s.locked());
        s.set_locked(true).unwrap();
        assert_eq!(s.adjustment_category(), None);
        assert!(!s.adjustments_out_of_budget());
        s.set_adjustment_category(0).unwrap();
        s.set_adjustments_out_of_budget(true).unwrap();
        assert_eq!(
            (s.transfer_wallet(false), s.transfer_wallet(true)),
            (None, None)
        );
        s.set_transfer_wallet(false, 0).unwrap();
        s.set_transfer_wallet(true, 4).unwrap();
        let s = Settings::open(&path).unwrap();
        assert_eq!(
            (s.transfer_wallet(false), s.transfer_wallet(true)),
            (Some(0), Some(4))
        );
        assert!(s.locked());
        assert_eq!(s.adjustment_category(), Some(0));
        assert!(s.adjustments_out_of_budget());
        assert_eq!(s.accent(), 5);
        let mut s = s;
        s.set_accent_rgb([10, 20, 30]).unwrap();
        let s = Settings::open(&path).unwrap();
        assert_eq!((s.accent(), s.accent_rgb()), (OWN_ACCENT, [10, 20, 30]));
        assert_eq!(s.currency_index(), 2);
        assert_eq!((s.default_wallet(false), s.default_wallet(true)), (3, 1));
        assert_eq!(
            (s.default_category(false), s.default_category(true)),
            (300, 7)
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
