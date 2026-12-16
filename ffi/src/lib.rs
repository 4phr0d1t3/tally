//! The Rust side of the iPhone app. Swift opens a [`Book`] on the app's
//! folder and asks it for what each screen shows (movements grouped by day,
//! wallets with their balance, categories...) and to change things. Swift
//! does what Apple does best: the screens, the user's language, dates as
//! words, and icons (SF Symbols, by number).
//!
//! The Swift side is generated from this crate: see `ios/build-rust.sh`.

mod backup;
mod book;
mod budgets;
mod colors;
mod dates;
mod error;
mod frequent;
mod insights;
mod model;
mod period;
mod recurring;

pub use book::Book;
pub use error::BookError;
pub use model::*;
pub use period::{DAYS_MAX, Period};

uniffi::setup_scaffolding!();

/// Cents from an amount field that fills from the right, as in a cash
/// register: every digit counts and anything else is ignored.
#[uniffi::export]
#[must_use]
pub fn typed_cents(text: &str) -> i64 {
    tally_core::money::typed_cents(text)
}

/// Cents from an amount as text from elsewhere (Shortcuts, Wallet):
/// `350`, `350.5`, `$1,250.50`, `1.250,50 €`, `MX$ 99`... Symbols, letters
/// and spaces are ignored; `None` if no amount is left.
#[uniffi::export]
#[must_use]
pub fn parse_cents(text: &str) -> Option<i64> {
    let kept: String = text
        .chars()
        .filter(|c| c.is_ascii_digit() || *c == '.' || *c == ',')
        .collect();
    let kept = kept.trim_matches(|c| c == '.' || c == ',');
    tally_core::money::parse_cents(kept)
}

/// Longest name of a movement, and of a wallet, category or group, in bytes.
#[uniffi::export]
#[must_use]
pub fn name_limits() -> Vec<u32> {
    [tally_core::names::NAME_MAX, tally_core::catalog::NAME_MAX]
        .map(|n| u32::try_from(n).unwrap_or(u32::MAX))
        .to_vec()
}

/// `text` cut to at most `max` bytes, at a character boundary.
#[uniffi::export]
#[must_use]
pub fn cut_text(text: &str, max: u32) -> String {
    tally_core::cut(text, usize::try_from(max).unwrap_or(usize::MAX)).to_owned()
}

#[cfg(test)]
mod tests {
    use super::parse_cents;

    #[test]
    fn amounts_from_elsewhere() {
        assert_eq!(parse_cents("350"), Some(35_000));
        assert_eq!(parse_cents("$1,250.50"), Some(125_050));
        assert_eq!(parse_cents("1.250,50 €"), Some(125_050));
        assert_eq!(parse_cents("MX$ 99.9"), Some(9_990));
        assert_eq!(parse_cents("abc"), None);
    }
}
