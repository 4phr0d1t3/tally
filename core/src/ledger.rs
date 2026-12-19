//! The file of movements: appends write only the new record, edits
//! overwrite only their own 32 bytes, and loading is a single read.
//!
//! Layout: 8-byte header (`b"TALY"`, version `u16`, record size `u16`),
//! then the records back to back.

use std::io;
use std::path::Path;

use crate::record::{Kind, NO_ACCOUNT, RECORD_SIZE, Record};
use crate::store::{self, Store};

const MAGIC: [u8; 4] = *b"TALY";
const VERSION: u16 = 1;

pub struct Ledger {
    store: Store,
    records: Vec<Record>,
    balance: i64,
    /// Balance of each wallet, indexed by wallet.
    wallet_balances: Vec<i64>,
}

impl Ledger {
    /// Opens the ledger at `path`, creating it if it does not exist.
    ///
    /// A record cut in half by a crash during an append is dropped.
    ///
    /// # Errors
    /// I/O failures, or a file that is not a ledger of this version.
    pub fn open(path: impl AsRef<Path>) -> io::Result<Self> {
        let (store, records) = Store::open(path, MAGIC, VERSION, Record::from_bytes)?;
        let mut ledger = Self {
            store,
            records: Vec::new(),
            balance: 0,
            wallet_balances: Vec::new(),
        };
        for r in &records {
            ledger.apply(r, 1);
        }
        ledger.records = records;
        Ok(ledger)
    }

    /// Adds a record at the end and returns its index.
    ///
    /// # Errors
    /// I/O failures; on error the ledger in memory is unchanged.
    pub fn append(&mut self, record: Record) -> io::Result<usize> {
        let index = self.records.len();
        self.store.write_at(index, &record.to_bytes())?;
        self.apply(&record, 1);
        self.records.push(record);
        Ok(index)
    }

    /// Adds many records with a single write and a single flush to disk
    /// (for imports).
    ///
    /// # Errors
    /// I/O failures; on error the ledger in memory is unchanged.
    pub fn append_all(&mut self, records: &[Record]) -> io::Result<()> {
        let mut buf = Vec::with_capacity(records.len() * RECORD_SIZE);
        for r in records {
            buf.extend_from_slice(&r.to_bytes());
        }
        self.store.write_at(self.records.len(), &buf)?;
        for r in records {
            self.apply(r, 1);
        }
        self.records.extend_from_slice(records);
        Ok(())
    }

    /// Replaces the record at `index`, rewriting only its 32 bytes.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn update(&mut self, index: usize, record: Record) -> io::Result<()> {
        let old = self.get(index)?;
        self.store.write_at(index, &record.to_bytes())?;
        self.apply(&old, -1);
        self.apply(&record, 1);
        self.records[index] = record;
        Ok(())
    }

    /// Replaces many records with a single flush to disk (when a category
    /// or a wallet goes away).
    ///
    /// # Errors
    /// `NotFound` if an index is out of range, or I/O failures; on error
    /// the ledger in memory is unchanged.
    pub fn update_all(&mut self, changes: &[(usize, Record)]) -> io::Result<()> {
        let mut slots = Vec::with_capacity(changes.len());
        for &(index, record) in changes {
            self.get(index)?;
            slots.push((index, record.to_bytes()));
        }
        self.store.write_each(&slots)?;
        for &(index, record) in changes {
            let old = self.records[index];
            self.apply(&old, -1);
            self.apply(&record, 1);
            self.records[index] = record;
        }
        Ok(())
    }

    /// Marks the record at `index` as deleted.
    ///
    /// # Errors
    /// `NotFound` if `index` is out of range, or I/O failures.
    pub fn remove(&mut self, index: usize) -> io::Result<()> {
        let record = self.get(index)?.deleted();
        self.update(index, record)
    }

    /// Total balance in cents.
    #[must_use]
    pub fn balance(&self) -> i64 {
        self.balance
    }

    /// Balance of one wallet in cents.
    #[must_use]
    pub fn wallet_balance(&self, wallet: u16) -> i64 {
        self.wallet_balances
            .get(usize::from(wallet))
            .copied()
            .unwrap_or(0)
    }

    /// Records that are not deleted, with their index, oldest first.
    #[must_use = "iterators do nothing unless consumed"]
    pub fn live(&self) -> impl DoubleEndedIterator<Item = (usize, &Record)> {
        self.records
            .iter()
            .enumerate()
            .filter(|(_, r)| !r.is_deleted())
    }

    /// All records, including deleted ones.
    #[must_use]
    pub fn records(&self) -> &[Record] {
        &self.records
    }

    fn get(&self, index: usize) -> io::Result<Record> {
        self.records
            .get(index)
            .copied()
            .ok_or_else(store::not_found)
    }

    /// Adds (`sign` 1) or takes back (`sign` -1) the effect of `r` on the
    /// balances.
    fn apply(&mut self, r: &Record, sign: i64) {
        if r.is_deleted() {
            return;
        }
        self.balance += sign * r.signed_cents();
        let amount = sign * r.amount_cents;
        match r.kind {
            Kind::Expense => self.add_to(r.account, -amount),
            Kind::Income => self.add_to(r.account, amount),
            Kind::Transfer => {
                self.add_to(r.account, -amount);
                self.add_to(r.to_account, amount);
            }
        }
    }

    fn add_to(&mut self, wallet: u16, cents: i64) {
        if wallet == NO_ACCOUNT {
            return;
        }
        let i = usize::from(wallet);
        if i >= self.wallet_balances.len() {
            self.wallet_balances.resize(i + 1, 0);
        }
        self.wallet_balances[i] += cents;
    }
}
