//! What can go wrong, as Swift sees it: a Swift `Error`.

use std::io;

#[derive(Debug, PartialEq, Eq, uniffi::Error)]
pub enum BookError {
    /// Reading or writing the files failed.
    Io {
        message: String,
    },
    /// Zero or less.
    InvalidAmount,
    /// A transfer to the wallet it comes from.
    SameWallet,
    EmptyName,
    /// No movement, wallet, category or group with that index.
    NotFound,
    /// The last wallet stays, so movements always have one.
    LastWallet,
    /// "Other" cannot be archived.
    LockedCategory,
    /// A wallet, a category type or the app's accent still uses the color.
    ColorInUse,
    /// No room for more colors.
    Full,
    /// Not a Tally backup, or one from a newer version.
    InvalidBackup,
}

impl std::fmt::Display for BookError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io { message } => write!(f, "could not save: {message}"),
            Self::InvalidAmount => f.write_str("the amount must be more than zero"),
            Self::SameWallet => f.write_str("a transfer needs two different wallets"),
            Self::EmptyName => f.write_str("the name is empty"),
            Self::NotFound => f.write_str("not found"),
            Self::LastWallet => f.write_str("the last wallet cannot be archived"),
            Self::LockedCategory => f.write_str("this category cannot be archived"),
            Self::ColorInUse => f.write_str("the color is in use"),
            Self::Full => f.write_str("no room for more"),
            Self::InvalidBackup => f.write_str("not a Tally backup"),
        }
    }
}

impl std::error::Error for BookError {}

impl From<io::Error> for BookError {
    fn from(e: io::Error) -> Self {
        if e.kind() == io::ErrorKind::NotFound {
            Self::NotFound
        } else {
            Self::Io {
                message: e.to_string(),
            }
        }
    }
}

pub(crate) type Result<T> = std::result::Result<T, BookError>;
