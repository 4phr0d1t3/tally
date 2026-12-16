//! Names the user gives to movements ("Uber to the airport"), one per
//! 32-byte slot in their own file. A movement's `note` is its name's index.
//!
//! Only movements with a name use a slot, and a renamed movement overwrites
//! its own slot.

use std::io;
use std::path::Path;

use crate::record::{NO_NOTE, RECORD_SIZE};
use crate::store::{self, Store};

const MAGIC: [u8; 4] = *b"TALN";
const VERSION: u16 = 1;

/// Longest name, in bytes (UTF-8, padded with zeros). Longer names are cut at
/// a character boundary.
pub const NAME_MAX: usize = RECORD_SIZE;

pub struct Names {
    store: Store,
    list: Vec<String>,
}

impl Names {
    /// Opens the names file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a names file of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, list) = Store::open(path, MAGIC, VERSION, |b| {
            store::read_text(b).map(str::to_owned)
        })?;
        Ok(Self { store, list })
    }

    /// Adds a name, cut to [`NAME_MAX`] bytes, and returns its index.
    ///
    /// # Errors
    /// `StorageFull` past 4,294,967,294 names, or I/O failures; on error
    /// nothing changes in memory.
    pub fn add(&mut self, name: &str) -> io::Result<u32> {
        let index = u32::try_from(self.list.len())
            .ok()
            .filter(|&i| i != NO_NOTE)
            .ok_or_else(|| io::Error::new(io::ErrorKind::StorageFull, "too many names"))?;
        let name = store::cut(name, NAME_MAX);
        self.store.write_at(self.list.len(), &slot(name))?;
        self.list.push(name.to_owned());
        Ok(index)
    }

    /// Adds many names with a single write and returns the index of the
    /// first; the rest follow it.
    ///
    /// # Errors
    /// As [`Names::add`].
    pub fn add_all(&mut self, names: &[&str]) -> io::Result<u32> {
        let first = u32::try_from(self.list.len())
            .ok()
            // The last one stays below `NO_NOTE`.
            .filter(|&i| u32::try_from(names.len()).is_ok_and(|n| i.checked_add(n).is_some()))
            .ok_or_else(|| io::Error::new(io::ErrorKind::StorageFull, "too many names"))?;
        let names: Vec<&str> = names.iter().map(|n| store::cut(n, NAME_MAX)).collect();
        let mut buf = Vec::with_capacity(names.len() * RECORD_SIZE);
        for name in &names {
            buf.extend_from_slice(&slot(name));
        }
        self.store.write_at(self.list.len(), &buf)?;
        self.list.extend(names.into_iter().map(str::to_owned));
        Ok(first)
    }

    /// Replaces the name at `index`.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn set(&mut self, index: u32, name: &str) -> io::Result<()> {
        let i = usize::try_from(index).map_err(|_| store::not_found())?;
        if i >= self.list.len() {
            return Err(store::not_found());
        }
        let name = store::cut(name, NAME_MAX);
        self.store.write_at(i, &slot(name))?;
        name.clone_into(&mut self.list[i]);
        Ok(())
    }

    /// The name at `index`, or `None` for [`NO_NOTE`] or an unknown index.
    #[must_use]
    pub fn get(&self, index: u32) -> Option<&str> {
        self.list
            .get(usize::try_from(index).ok()?)
            .map(String::as_str)
    }
}

fn slot(name: &str) -> [u8; RECORD_SIZE] {
    let mut b = [0u8; RECORD_SIZE];
    b[..name.len()].copy_from_slice(name.as_bytes());
    b
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn many_names_in_one_write() {
        let dir = std::env::temp_dir().join(format!("tally-names-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("names.tly");
        let mut n = Names::open(&path).unwrap();
        assert_eq!(n.add("Rent").unwrap(), 0);
        let long = "x".repeat(40);
        assert_eq!(n.add_all(&["Gym", &long]).unwrap(), 1);
        let n = Names::open(&path).unwrap();
        assert_eq!(n.get(1), Some("Gym"));
        assert_eq!(n.get(2).map(str::len), Some(NAME_MAX));
        assert_eq!(n.get(3), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
