//! Backing the data up into one file, bringing it back, and the lock.

use std::fs;

use tally_core::backup;

use crate::book::{Book, FILES, State};
use crate::error::{BookError, Result};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// Every file of the app's folder in one, to save elsewhere.
    ///
    /// # Errors
    /// I/O failures.
    pub fn backup(&self) -> Result<Vec<u8>> {
        // Held while reading, so no change lands halfway.
        let _s = self.lock();
        let mut files = Vec::with_capacity(FILES.len());
        for name in FILES {
            let path = self.dir.join(name);
            if path.exists() {
                files.push((name, fs::read(path)?));
            }
        }
        Ok(backup::pack(&files))
    }

    /// Replaces all the data with a backup's. The backup is checked whole
    /// first: if anything in it is wrong, nothing changes.
    ///
    /// # Errors
    /// `InvalidBackup` for a file that is not a Tally backup (or one from a
    /// newer version), or I/O failures.
    pub fn restore(&self, data: Vec<u8>) -> Result<()> {
        let files = backup::unpack(&data).map_err(|_| BookError::InvalidBackup)?;
        let known = files.iter().all(|(n, _)| FILES.contains(&n.as_str()));
        let unique = files
            .iter()
            .enumerate()
            .all(|(i, (n, _))| files[..i].iter().all(|(m, _)| m != n));
        if !known || !unique || !files.iter().any(|(n, _)| n == "ledger.tly") {
            return Err(BookError::InvalidBackup);
        }

        let mut s = self.lock();
        let tmp = self.dir.join("restoring");
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp)?;
        for (name, bytes) in &files {
            fs::write(tmp.join(name), bytes)?;
        }
        // Opening reads every file as the app will; what the backup lacks
        // starts from the defaults, as on a first launch.
        if State::open(&tmp, &self.defaults).is_err() {
            let _ = fs::remove_dir_all(&tmp);
            return Err(BookError::InvalidBackup);
        }
        for name in FILES {
            fs::rename(tmp.join(name), self.dir.join(name))?;
        }
        let _ = fs::remove_dir_all(&tmp);
        *s = State::open(&self.dir, &self.defaults)?;
        Ok(())
    }

    /// Whether the app asks for Face ID, Touch ID or the passcode when it
    /// opens.
    pub fn locked(&self) -> bool {
        self.lock().settings.locked()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_locked(&self, locked: bool) -> Result<()> {
        Ok(self.lock().settings.set_locked(locked)?)
    }
}
