//! File of fixed-size slots shared by every Tally file: a write touches only
//! its own 32 bytes, and loading is a single read.
//!
//! Layout: 8-byte header (magic, version `u16`, slot size `u16`), then the
//! slots back to back.

use std::fs::{File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::Path;

use crate::record::RECORD_SIZE;

const HEADER_SIZE: usize = 8;

pub(crate) struct Store {
    file: File,
    magic: [u8; 4],
    version: u16,
}

impl Store {
    /// Opens the file at `path`, creating it if it does not exist, and
    /// parses every slot with `parse`.
    ///
    /// A slot cut in half by a crash during a write is dropped.
    pub(crate) fn open<T>(
        path: impl AsRef<Path>,
        magic: [u8; 4],
        version: u16,
        parse: impl Fn(&[u8; RECORD_SIZE]) -> io::Result<T>,
    ) -> io::Result<(Self, Vec<T>)> {
        let mut file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(path)?;
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        let store = Self {
            file,
            magic,
            version,
        };

        if bytes.is_empty() {
            let mut store = store;
            store.file.write_all(&store.header())?;
            store.file.sync_all()?;
            return Ok((store, Vec::new()));
        }

        let Some((head, body)) = bytes.split_first_chunk::<HEADER_SIZE>() else {
            return Err(invalid("file too short to be a Tally file"));
        };
        if *head != store.header() {
            return Err(invalid("not this Tally file, or an unsupported version"));
        }

        let (chunks, partial) = body.as_chunks::<RECORD_SIZE>();
        let items = chunks.iter().map(parse).collect::<io::Result<Vec<_>>>()?;
        if !partial.is_empty() {
            store.file.set_len(offset(items.len()))?;
            store.file.sync_all()?;
        }
        Ok((store, items))
    }

    /// Writes `bytes` starting at slot `index` and flushes them to disk.
    pub(crate) fn write_at(&mut self, index: usize, bytes: &[u8]) -> io::Result<()> {
        self.file.seek(SeekFrom::Start(offset(index)))?;
        self.file.write_all(bytes)?;
        self.file.sync_data()
    }

    /// Rewrites many slots, wherever they are, with a single flush to disk.
    pub(crate) fn write_each(&mut self, slots: &[(usize, [u8; RECORD_SIZE])]) -> io::Result<()> {
        for (index, bytes) in slots {
            self.file.seek(SeekFrom::Start(offset(*index)))?;
            self.file.write_all(bytes)?;
        }
        self.file.sync_data()
    }

    fn header(&self) -> [u8; HEADER_SIZE] {
        let mut h = [0u8; HEADER_SIZE];
        h[0..4].copy_from_slice(&self.magic);
        h[4..6].copy_from_slice(&self.version.to_le_bytes());
        #[allow(clippy::cast_possible_truncation)] // RECORD_SIZE is 32.
        h[6..8].copy_from_slice(&(RECORD_SIZE as u16).to_le_bytes());
        h
    }
}

fn offset(index: usize) -> u64 {
    (HEADER_SIZE + index * RECORD_SIZE) as u64
}

/// `s` cut to at most `max` bytes, at a character boundary.
#[must_use]
pub fn cut(s: &str, max: usize) -> &str {
    let mut end = s.len().min(max);
    while !s.is_char_boundary(end) {
        end -= 1;
    }
    &s[..end]
}

/// Text stored as UTF-8 padded with zeros.
pub(crate) fn read_text(raw: &[u8]) -> io::Result<&str> {
    let len = raw.iter().position(|&c| c == 0).unwrap_or(raw.len());
    std::str::from_utf8(&raw[..len]).map_err(|_| invalid("text is not UTF-8"))
}

pub(crate) fn invalid(msg: &'static str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, msg)
}

pub(crate) fn not_found() -> io::Error {
    io::Error::new(io::ErrorKind::NotFound, "no slot at that index")
}
