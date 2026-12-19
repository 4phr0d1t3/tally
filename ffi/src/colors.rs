//! The user's colors: added, changed and deleted from Settings. Wallets,
//! category types and the accent store a color's position, so a color in
//! use cannot be deleted, and positions are never reused.

use std::io;

use crate::book::{Book, State};
use crate::error::{BookError, Result};
use crate::model::ColorInfo;

#[uniffi::export]
impl Book {
    /// The colors that are not deleted, in order, with how much uses each.
    pub fn colors(&self) -> Vec<ColorInfo> {
        let s = self.lock();
        (0..=u8::MAX)
            .zip(s.palette.all())
            .filter(|(_, c)| !c.deleted)
            .map(|(index, c)| ColorInfo {
                index,
                rgb: to_u32(c.rgb),
                uses: s.color_uses(index),
            })
            .collect()
    }

    /// Adds a color at the end; its position.
    ///
    /// # Errors
    /// `Full` past 254 colors, or I/O failures.
    pub fn add_color(&self, rgb: u32) -> Result<u8> {
        self.lock().palette.add(to_rgb(rgb)).map_err(full)
    }

    /// Changes a color: everything painted with it changes too.
    ///
    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn update_color(&self, index: u8, rgb: u32) -> Result<()> {
        let mut s = self.lock();
        if s.palette
            .all()
            .get(usize::from(index))
            .is_none_or(|c| c.deleted)
        {
            return Err(BookError::NotFound);
        }
        Ok(s.palette.update(index, to_rgb(rgb))?)
    }

    /// # Errors
    /// `ColorInUse` while a wallet, a category type or the accent uses it,
    /// `NotFound`, or I/O failures.
    pub fn delete_color(&self, index: u8) -> Result<()> {
        let mut s = self.lock();
        if s.palette
            .all()
            .get(usize::from(index))
            .is_none_or(|c| c.deleted)
        {
            return Err(BookError::NotFound);
        }
        if s.color_uses(index) > 0 {
            return Err(BookError::ColorInUse);
        }
        Ok(s.palette.delete(index)?)
    }
}

impl State {
    /// Wallets (archived too), category types and the accent using `index`.
    fn color_uses(&self, index: u8) -> u32 {
        let items = self
            .wallets
            .all()
            .iter()
            .filter(|w| !w.is_deleted())
            .chain(self.groups.all())
            .filter(|item| item.color == index)
            .count();
        let accent = usize::from(u16::from(self.settings.accent()) == u16::from(index) + 1);
        u32::try_from(items + accent).unwrap_or(u32::MAX)
    }
}

/// 0xRRGGBB colors as bytes, for the palette's defaults.
pub(crate) fn rgb_list(colors: &[u32]) -> Vec<[u8; 3]> {
    colors.iter().map(|&c| to_rgb(c)).collect()
}

fn to_rgb(c: u32) -> [u8; 3] {
    let [_, r, g, b] = c.to_be_bytes();
    [r, g, b]
}

fn to_u32(rgb: [u8; 3]) -> u32 {
    u32::from_be_bytes([0, rgb[0], rgb[1], rgb[2]])
}

fn full(e: io::Error) -> BookError {
    if e.kind() == io::ErrorKind::InvalidInput {
        BookError::Full
    } else {
        e.into()
    }
}
