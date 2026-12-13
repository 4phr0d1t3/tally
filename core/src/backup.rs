//! One file with every Tally file in it, to keep elsewhere and bring back.
//!
//! Layout, little-endian: magic `TALK`, version `u16`, file count `u16`;
//! then per file its name's length `u8`, the name (UTF-8), its size `u32`
//! and its bytes.

use std::io;

use crate::store::invalid;

const MAGIC: [u8; 4] = *b"TALK";
const VERSION: u16 = 1;

/// The backup of `files`, as (name, bytes).
///
/// # Panics
/// If a name is longer than 255 bytes or a file is 4 GiB or more: Tally's
/// names are short and its files far smaller.
#[must_use]
pub fn pack(files: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let size: usize = files.iter().map(|(n, b)| 5 + n.len() + b.len()).sum();
    let mut out = Vec::with_capacity(8 + size);
    out.extend_from_slice(&MAGIC);
    out.extend_from_slice(&VERSION.to_le_bytes());
    let count = u16::try_from(files.len()).expect("a few files");
    out.extend_from_slice(&count.to_le_bytes());
    for (name, bytes) in files {
        out.push(u8::try_from(name.len()).expect("a short name"));
        out.extend_from_slice(name.as_bytes());
        let len = u32::try_from(bytes.len()).expect("a file under 4 GiB");
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(bytes);
    }
    out
}

/// The files in a backup, as (name, bytes).
///
/// # Errors
/// `InvalidData` if `bytes` is not a whole backup of this version.
pub fn unpack(bytes: &[u8]) -> io::Result<Vec<(String, Vec<u8>)>> {
    let mut r = Reader(bytes);
    if r.take(4)? != MAGIC || r.u16()? != VERSION {
        return Err(invalid("not a Tally backup, or an unsupported version"));
    }
    let count = r.u16()?;
    let mut files = Vec::with_capacity(usize::from(count));
    for _ in 0..count {
        let len = usize::from(r.take(1)?[0]);
        let name = std::str::from_utf8(r.take(len)?)
            .map_err(|_| invalid("a name in the backup is not UTF-8"))?
            .to_owned();
        let size = usize::try_from(r.u32()?).map_err(|_| invalid("file too big"))?;
        files.push((name, r.take(size)?.to_vec()));
    }
    if !r.0.is_empty() {
        return Err(invalid("bytes after the backup's last file"));
    }
    Ok(files)
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> io::Result<&'a [u8]> {
        if n > self.0.len() {
            return Err(invalid("backup cut short"));
        }
        let (head, rest) = self.0.split_at(n);
        self.0 = rest;
        Ok(head)
    }

    fn u16(&mut self) -> io::Result<u16> {
        let b = self.take(2)?;
        Ok(u16::from_le_bytes([b[0], b[1]]))
    }

    fn u32(&mut self) -> io::Result<u32> {
        let b = self.take(4)?;
        Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip() {
        let files = [("a.tly", vec![1, 2, 3]), ("b.tly", Vec::new())];
        let packed = pack(&files);
        let back = unpack(&packed).unwrap();
        assert_eq!(back.len(), 2);
        assert_eq!(back[0], ("a.tly".to_owned(), vec![1, 2, 3]));
        assert_eq!(back[1], ("b.tly".to_owned(), Vec::new()));
    }

    #[test]
    fn rejects_anything_else() {
        let packed = pack(&[("a.tly", vec![1, 2, 3])]);
        assert!(unpack(b"").is_err());
        assert!(unpack(b"TALY\x01\x00\x20\x00").is_err());
        assert!(unpack(&packed[..packed.len() - 1]).is_err());
        let mut longer = packed.clone();
        longer.push(0);
        assert!(unpack(&longer).is_err());
    }
}
