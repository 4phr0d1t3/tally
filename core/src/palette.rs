//! The user's colors (`colors.tly`, `TALP`): what wallets, category types
//! and the app's accent are painted with. Each stores a color's position
//! here, so colors are never moved: a deleted one keeps its slot, marked.
//!
//! Slot layout:
//!
//! | bytes | field | type                |
//! |-------|-------|---------------------|
//! | 0..3  | color | red, green, blue    |
//! | 3     | flags | u8: 1 deleted       |
//! | 4..32 | reserved | zero             |

use std::io;
use std::path::Path;

use crate::record::RECORD_SIZE;
use crate::store::{self, Store};

const MAGIC: [u8; 4] = *b"TALP";
const VERSION: u16 = 1;
const DELETED: u8 = 1;

/// Colors are stored as a `u8` position, and the accent counts them from 1
/// (0 is the system's, 255 the user's own): 254 at most.
pub const MAX: usize = 254;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Swatch {
    pub rgb: [u8; 3],
    pub deleted: bool,
}

impl Swatch {
    fn to_bytes(self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[0..3].copy_from_slice(&self.rgb);
        b[3] = if self.deleted { DELETED } else { 0 };
        b
    }

    #[allow(clippy::unnecessary_wraps)] // The shape `Store::open` takes.
    fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        Ok(Self {
            rgb: [b[0], b[1], b[2]],
            deleted: b[3] & DELETED != 0,
        })
    }
}

pub struct Palette {
    store: Store,
    colors: Vec<Swatch>,
}

impl Palette {
    /// Opens the colors at `path`, filled with `defaults` the first time
    /// (in their order: positions stored before the file existed point
    /// to them).
    ///
    /// # Errors
    /// I/O failures, or a file that is not a colors file of this version.
    pub fn open(path: impl AsRef<Path>, defaults: &[[u8; 3]]) -> io::Result<Self> {
        let (store, colors) = Store::open(path, MAGIC, VERSION, Swatch::from_bytes)?;
        let mut palette = Self { store, colors };
        if palette.colors.is_empty() && !defaults.is_empty() {
            let swatches: Vec<Swatch> = defaults
                .iter()
                .take(MAX)
                .map(|&rgb| Swatch {
                    rgb,
                    deleted: false,
                })
                .collect();
            let bytes: Vec<u8> = swatches.iter().flat_map(|s| s.to_bytes()).collect();
            palette.store.write_at(0, &bytes)?;
            palette.colors = swatches;
        }
        Ok(palette)
    }

    /// Every color by position, deleted ones included.
    #[must_use]
    pub fn all(&self) -> &[Swatch] {
        &self.colors
    }

    /// Adds `rgb` at the end; its position.
    ///
    /// # Errors
    /// `InvalidInput` past [`MAX`] colors, or I/O failures.
    pub fn add(&mut self, rgb: [u8; 3]) -> io::Result<u8> {
        let index = self.colors.len();
        let Ok(position) = u8::try_from(index) else {
            return Err(full());
        };
        if index >= MAX {
            return Err(full());
        }
        let swatch = Swatch {
            rgb,
            deleted: false,
        };
        self.store.write_at(index, &swatch.to_bytes())?;
        self.colors.push(swatch);
        Ok(position)
    }

    /// # Errors
    /// `NotFound` for a position past the end, or I/O failures.
    pub fn update(&mut self, index: u8, rgb: [u8; 3]) -> io::Result<()> {
        let i = usize::from(index);
        let old = *self.colors.get(i).ok_or_else(store::not_found)?;
        self.put(i, Swatch { rgb, ..old })
    }

    /// Marks the color deleted; its position is never used again.
    ///
    /// # Errors
    /// `NotFound` for a position past the end, or I/O failures.
    pub fn delete(&mut self, index: u8) -> io::Result<()> {
        let i = usize::from(index);
        let old = *self.colors.get(i).ok_or_else(store::not_found)?;
        self.put(
            i,
            Swatch {
                deleted: true,
                ..old
            },
        )
    }

    fn put(&mut self, i: usize, swatch: Swatch) -> io::Result<()> {
        self.store.write_at(i, &swatch.to_bytes())?;
        self.colors[i] = swatch;
        Ok(())
    }
}

fn full() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, "no room for more colors")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("tally-palette-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn defaults_once_then_changes_stay() {
        let dir = dir("stay");
        let path = dir.join("colors.tly");
        let mut p = Palette::open(&path, &[[1, 2, 3], [4, 5, 6]]).unwrap();
        assert_eq!(p.all().len(), 2);
        assert_eq!(p.add([7, 8, 9]).unwrap(), 2);
        p.update(0, [10, 20, 30]).unwrap();
        p.delete(1).unwrap();
        assert!(p.update(9, [0, 0, 0]).is_err());

        // Reopened with other defaults: they are not added again.
        let p = Palette::open(&path, &[[99, 99, 99]]).unwrap();
        let rgb: Vec<_> = p.all().iter().map(|s| (s.rgb, s.deleted)).collect();
        assert_eq!(
            rgb,
            [([10, 20, 30], false), ([4, 5, 6], true), ([7, 8, 9], false)]
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn full_at_max() {
        let dir = dir("full");
        let mut p = Palette::open(dir.join("colors.tly"), &[[0, 0, 0]; MAX]).unwrap();
        assert_eq!(p.all().len(), MAX);
        assert_eq!(
            p.add([1, 1, 1]).unwrap_err().kind(),
            io::ErrorKind::InvalidInput
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
