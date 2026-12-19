//! Short named lists the user manages: wallets (where the money is),
//! categories (what it was for) and how the category groups look.
//!
//! Each list has its own file with the same 32-byte slots as the ledger. An
//! item's index in its file is what movements store (`account` or
//! `category`), so an item is never taken out of its file: it is archived,
//! or marked deleted once nothing points to it, and its slot stays.
//!
//! Slot layout:
//!
//! | bytes  | field    | type                                |
//! |--------|----------|-------------------------------------|
//! | 0..24  | name     | UTF-8, padded with zeros            |
//! | 24     | flags    | u8: 1 archived, 2 savings (wallets), 4 deleted |
//! | 25     | group    | u8 (categories only; 0 for wallets) |
//! | 26     | icon     | u8, index into the UI's icon set    |
//! | 27     | color    | u8 (wallets only; categories use their group's) |
//! | 28..30 | order    | u16, where the user put it in the list |
//! | 30..32 | reserved | zero                                |
//!
//! Icon, color and order were reserved bytes before, so older files read as
//! icon 0, color 0 and order 0 (lists then fall back to the index).

use std::io;
use std::path::Path;

use crate::record::{NO_ACCOUNT, RECORD_SIZE};
use crate::store::{self, Store};

const WALLETS: [u8; 4] = *b"TALW";
const CATEGORIES: [u8; 4] = *b"TALC";
const GROUPS: [u8; 4] = *b"TALG";
const VERSION: u16 = 1;

/// Longest name, in bytes. Longer names are cut at a character boundary.
pub const NAME_MAX: usize = 24;

const FLAG_ARCHIVED: u8 = 1;
/// Wallets only: money put aside, not for spending.
const FLAG_SAVINGS: u8 = 2;
/// Gone for good: nothing points to it any more, and it shows nowhere.
const FLAG_DELETED: u8 = 4;

/// Kind of a category, for insights. Fixed so reports stay comparable over
/// time; the byte value is stored, so never reorder.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
#[repr(u8)]
pub enum Group {
    #[default]
    Other = 0,
    Housing = 1,
    Food = 2,
    Transportation = 3,
    Entertainment = 4,
    Health = 5,
    Shopping = 6,
    Services = 7,
    Education = 8,
    Travel = 9,
    Income = 10,
    Savings = 11,
}

impl Group {
    pub const ALL: [Self; 12] = [
        Self::Other,
        Self::Housing,
        Self::Food,
        Self::Transportation,
        Self::Entertainment,
        Self::Health,
        Self::Shopping,
        Self::Services,
        Self::Education,
        Self::Travel,
        Self::Income,
        Self::Savings,
    ];

    /// Unknown values (from a newer version) read as [`Group::Other`].
    #[must_use]
    pub fn from_u8(value: u8) -> Self {
        Self::ALL
            .get(usize::from(value))
            .copied()
            .unwrap_or_default()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    name: String,
    /// The category's type: a position in the groups file. The first
    /// [`Group::ALL`] are the app's own; later ones, the user's.
    pub group: u8,
    pub flags: u8,
    /// Index into the UI's icon set.
    pub icon: u8,
    /// Index into the UI's wallet colors.
    pub color: u8,
    /// Position the user chose; ties keep the index order.
    pub order: u16,
}

impl Item {
    /// An item called `name`, cut to [`NAME_MAX`] bytes.
    #[must_use]
    pub fn new(name: &str) -> Self {
        Self {
            name: store::cut(name, NAME_MAX).to_owned(),
            group: Group::Other as u8,
            flags: 0,
            icon: 0,
            color: 0,
            order: 0,
        }
    }

    #[must_use]
    pub fn with_look(mut self, icon: u8, color: u8) -> Self {
        self.icon = icon;
        self.color = color;
        self
    }

    #[must_use]
    pub fn with_group(mut self, group: Group) -> Self {
        self.group = group as u8;
        self
    }

    /// A type by its position, the user's own included.
    #[must_use]
    pub fn with_group_index(mut self, group: u8) -> Self {
        self.group = group;
        self
    }

    #[must_use]
    pub fn name(&self) -> &str {
        &self.name
    }

    #[must_use]
    pub fn is_archived(&self) -> bool {
        self.flags & FLAG_ARCHIVED != 0
    }

    /// Neither archived nor deleted: shown in its list.
    #[must_use]
    pub fn is_active(&self) -> bool {
        !self.is_archived() && !self.is_deleted()
    }

    #[must_use]
    pub fn is_deleted(&self) -> bool {
        self.flags & FLAG_DELETED != 0
    }

    /// Wallets only: money put aside rather than for spending. A deleted
    /// wallet no longer is.
    #[must_use]
    pub fn is_savings(&self) -> bool {
        self.flags & FLAG_SAVINGS != 0 && !self.is_deleted()
    }

    #[must_use]
    pub fn with_savings(mut self, savings: bool) -> Self {
        if savings {
            self.flags |= FLAG_SAVINGS;
        } else {
            self.flags &= !FLAG_SAVINGS;
        }
        self
    }

    /// Returns a copy marked as archived: hidden, but its movements still count.
    #[must_use]
    pub fn archived(mut self) -> Self {
        self.flags |= FLAG_ARCHIVED;
        self
    }

    /// Returns a copy back from the archive, as it was before.
    #[must_use]
    pub fn unarchived(mut self) -> Self {
        self.flags &= !FLAG_ARCHIVED;
        self
    }

    #[must_use]
    pub fn to_bytes(&self) -> [u8; RECORD_SIZE] {
        let mut b = [0u8; RECORD_SIZE];
        b[..self.name.len()].copy_from_slice(self.name.as_bytes());
        b[NAME_MAX] = self.flags;
        b[NAME_MAX + 1] = self.group;
        b[NAME_MAX + 2] = self.icon;
        b[NAME_MAX + 3] = self.color;
        b[NAME_MAX + 4..NAME_MAX + 6].copy_from_slice(&self.order.to_le_bytes());
        b
    }

    /// # Errors
    /// Returns `InvalidData` if the name is not UTF-8.
    pub fn from_bytes(b: &[u8; RECORD_SIZE]) -> io::Result<Self> {
        Ok(Self {
            name: store::read_text(&b[..NAME_MAX])?.to_owned(),
            flags: b[NAME_MAX],
            group: b[NAME_MAX + 1],
            icon: b[NAME_MAX + 2],
            color: b[NAME_MAX + 3],
            order: u16::from_le_bytes([b[NAME_MAX + 4], b[NAME_MAX + 5]]),
        })
    }
}

pub struct Catalog {
    store: Store,
    list: Vec<Item>,
}

impl Catalog {
    /// Opens the wallets file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a wallets file of this version.
    pub fn wallets(path: impl AsRef<Path>) -> io::Result<Self> {
        Self::open(path, WALLETS)
    }

    /// Opens the categories file at `path`, creating it if it does not exist.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a categories file of this version.
    pub fn categories(path: impl AsRef<Path>) -> io::Result<Self> {
        Self::open(path, CATEGORIES)
    }

    /// Opens the file with how each [`Group`] looks (one item per group, in
    /// [`Group::ALL`] order: an empty name means the default one), creating
    /// it with `defaults` if it does not exist.
    ///
    /// The app's groups stay fixed, so reports stay comparable; only their
    /// names and colors change. The user's own types go after them.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a groups file of this version.
    pub fn groups(path: impl AsRef<Path>, defaults: &[Item]) -> io::Result<Self> {
        let mut groups = Self::open(path, GROUPS)?;
        // Groups added by a newer version get their defaults too.
        let have = groups.list.len();
        if have < defaults.len() {
            groups.add_all(&defaults[have..])?;
        }
        Ok(groups)
    }

    fn open(path: impl AsRef<Path>, magic: [u8; 4]) -> io::Result<Self> {
        let (store, list) = Store::open(path, magic, VERSION, Item::from_bytes)?;
        Ok(Self { store, list })
    }

    /// Adds an item and returns its index.
    ///
    /// # Errors
    /// `StorageFull` past 65,535 items, or I/O failures; on error nothing
    /// changes in memory.
    pub fn add(&mut self, item: Item) -> io::Result<u16> {
        let index = u16::try_from(self.list.len())
            .ok()
            .filter(|&i| i != NO_ACCOUNT)
            .ok_or_else(|| io::Error::new(io::ErrorKind::StorageFull, "too many items"))?;
        self.store.write_at(self.list.len(), &item.to_bytes())?;
        self.list.push(item);
        Ok(index)
    }

    /// Adds many items with a single write (for the defaults).
    ///
    /// # Errors
    /// `StorageFull` past 65,535 items, or I/O failures; on error nothing
    /// changes in memory.
    pub fn add_all(&mut self, items: &[Item]) -> io::Result<()> {
        if self.list.len() + items.len() > usize::from(NO_ACCOUNT) {
            return Err(io::Error::new(io::ErrorKind::StorageFull, "too many items"));
        }
        let mut buf = Vec::with_capacity(items.len() * RECORD_SIZE);
        for item in items {
            buf.extend_from_slice(&item.to_bytes());
        }
        self.store.write_at(self.list.len(), &buf)?;
        self.list.extend_from_slice(items);
        Ok(())
    }

    /// Replaces the item at `index`, rewriting only its 32 bytes.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn update(&mut self, index: u16, item: Item) -> io::Result<()> {
        let i = usize::from(index);
        if i >= self.list.len() {
            return Err(store::not_found());
        }
        self.store.write_at(i, &item.to_bytes())?;
        self.list[i] = item;
        Ok(())
    }

    /// Marks the item at `index` as archived.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn archive(&mut self, index: u16) -> io::Result<()> {
        let item = self.get(index).ok_or_else(store::not_found)?.clone();
        self.update(index, item.archived())
    }

    /// Marks the item at `index` as deleted: its slot stays, so the other
    /// indices do not move. The caller first takes everything off it.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn delete(&mut self, index: u16) -> io::Result<()> {
        let mut item = self.get(index).ok_or_else(store::not_found)?.clone();
        item.flags |= FLAG_DELETED;
        self.update(index, item)
    }

    /// Brings the item at `index` back from the archive.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn unarchive(&mut self, index: u16) -> io::Result<()> {
        let item = self.get(index).ok_or_else(store::not_found)?.clone();
        self.update(index, item.unarchived())
    }

    /// The item at `index`, archived or not.
    #[must_use]
    pub fn get(&self, index: u16) -> Option<&Item> {
        self.list.get(usize::from(index))
    }

    /// Items that are not archived, with their index.
    #[must_use = "iterators do nothing unless consumed"]
    pub fn active(&self) -> impl Iterator<Item = (u16, &Item)> {
        // `add` keeps the count below `NO_ACCOUNT`, so indices fit in a u16.
        (0..=u16::MAX)
            .zip(&self.list)
            .filter(|(_, item)| item.is_active())
    }

    /// The archived items with their indices, in file order.
    pub fn archived(&self) -> impl Iterator<Item = (u16, &Item)> {
        (0..=u16::MAX)
            .zip(&self.list)
            .filter(|(_, item)| item.is_archived() && !item.is_deleted())
    }

    /// All items, including archived ones.
    #[must_use]
    pub fn all(&self) -> &[Item] {
        &self.list
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        let item = Item::new("Santander débito")
            .with_group(Group::Savings)
            .with_look(3, 7)
            .archived();
        assert_eq!(Item::from_bytes(&item.to_bytes()).unwrap(), item);
    }

    #[test]
    fn long_names_are_cut_at_a_char_boundary() {
        // 23 ASCII bytes + 'é' (2 bytes) would end at byte 25.
        let item = Item::new("abcdefghijklmnopqrstuvwé");
        assert_eq!(item.name(), "abcdefghijklmnopqrstuvw");
        assert_eq!(Item::from_bytes(&item.to_bytes()).unwrap(), item);
    }

    #[test]
    fn full_length_name_roundtrips() {
        let item = Item::new("abcdefghijklmnopqrstuvwx").with_group(Group::Food);
        assert_eq!(item.name().len(), NAME_MAX);
        assert_eq!(Item::from_bytes(&item.to_bytes()).unwrap(), item);
    }

    #[test]
    fn bad_utf8_is_rejected() {
        let mut b = Item::new("x").to_bytes();
        b[0] = 0xFF;
        assert!(Item::from_bytes(&b).is_err());
    }

    #[test]
    fn old_slots_read_as_icon_and_color_0() {
        let mut b = Item::new("x").with_look(5, 6).to_bytes();
        b[NAME_MAX + 2..].fill(0);
        let item = Item::from_bytes(&b).unwrap();
        assert_eq!((item.icon, item.color), (0, 0));
    }

    #[test]
    fn order_roundtrips_and_old_slots_read_as_0() {
        let mut item = Item::new("Bank");
        item.order = 513;
        let back = Item::from_bytes(&item.to_bytes()).unwrap();
        assert_eq!(back.order, 513);
        assert_eq!(
            Item::from_bytes(&Item::new("Old").to_bytes())
                .unwrap()
                .order,
            0
        );
    }

    #[test]
    fn savings_and_archived_are_separate_flags() {
        let item = Item::new("Piggy").with_savings(true).archived();
        let back = Item::from_bytes(&item.to_bytes()).unwrap();
        assert!(back.is_savings() && back.is_archived());
        let back = back.with_savings(false);
        assert!(!back.is_savings() && back.is_archived());
        let back = back.with_savings(true).unarchived();
        assert!(back.is_savings() && !back.is_archived());
    }

    #[test]
    fn a_users_own_group_keeps_its_number() {
        let mut b = Item::new("x").to_bytes();
        b[NAME_MAX + 1] = 200;
        assert_eq!(Item::from_bytes(&b).unwrap().group, 200);
    }

    #[test]
    fn group_bytes_match_their_position() {
        for (i, g) in Group::ALL.iter().enumerate() {
            assert_eq!(usize::from(*g as u8), i);
        }
    }
}
