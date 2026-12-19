//! Integration tests: only the public API, against real files.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;

use tally_core::record::NO_ACCOUNT;
use tally_core::{Catalog, Group, Item, Kind, Ledger, Names, Record, Settings};

/// A unique file in the temp dir, removed when dropped.
struct TempFile(PathBuf);

impl TempFile {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!("tally-{}-{name}.tly", std::process::id()));
        let _ = fs::remove_file(&path);
        Self(path)
    }
}

impl Drop for TempFile {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

#[test]
fn new_ledger_is_empty() {
    let tmp = TempFile::new("empty");
    let ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.balance(), 0);
    assert_eq!(ledger.records(), []);
    assert_eq!(fs::metadata(&tmp.0).unwrap().len(), 8);
}

#[test]
fn appends_persist() {
    let tmp = TempFile::new("append");
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        assert_eq!(
            ledger.append(Record::new(1, 10_000, Kind::Income)).unwrap(),
            0
        );
        assert_eq!(
            ledger.append(Record::new(2, 2_550, Kind::Expense)).unwrap(),
            1
        );
    }
    let ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.records().len(), 2);
    assert_eq!(ledger.balance(), 7_450);
    assert_eq!(fs::metadata(&tmp.0).unwrap().len(), 8 + 2 * 32);
}

#[test]
fn append_all_writes_every_record() {
    let tmp = TempFile::new("append-all");
    let batch: Vec<_> = (1..=100)
        .map(|i| Record::new(i, 100, Kind::Expense))
        .collect();
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        ledger.append_all(&batch).unwrap();
        assert_eq!(ledger.balance(), -10_000);
    }
    let ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.records(), batch.as_slice());
}

#[test]
fn update_and_remove_persist() {
    let tmp = TempFile::new("edit");
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        ledger.append(Record::new(1, 500, Kind::Expense)).unwrap();
        ledger.append(Record::new(2, 300, Kind::Expense)).unwrap();
        ledger
            .update(0, Record::new(1, 700, Kind::Expense))
            .unwrap();
        ledger.remove(1).unwrap();
        assert_eq!(ledger.balance(), -700);
        assert!(ledger.update(9, Record::new(0, 1, Kind::Income)).is_err());
    }
    let ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.balance(), -700);
    let live: Vec<_> = ledger.live().map(|(i, r)| (i, r.amount_cents)).collect();
    assert_eq!(live, [(0, 700)]);
}

#[test]
fn partial_record_from_a_crash_is_dropped() {
    let tmp = TempFile::new("partial");
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        ledger.append(Record::new(1, 100, Kind::Income)).unwrap();
    }
    OpenOptions::new()
        .append(true)
        .open(&tmp.0)
        .unwrap()
        .write_all(&[1, 2, 3])
        .unwrap();

    let mut ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.records().len(), 1);
    assert_eq!(fs::metadata(&tmp.0).unwrap().len(), 8 + 32);
    ledger.append(Record::new(2, 50, Kind::Income)).unwrap();
    drop(ledger);
    assert_eq!(Ledger::open(&tmp.0).unwrap().balance(), 150);
}

#[test]
fn rejects_other_files() {
    let tmp = TempFile::new("foreign");
    fs::write(&tmp.0, b"hello, this is not a ledger").unwrap();
    assert!(Ledger::open(&tmp.0).is_err());
    fs::write(&tmp.0, b"TAL").unwrap();
    assert!(Ledger::open(&tmp.0).is_err());
    assert!(Catalog::wallets(&tmp.0).is_err());
    assert!(Names::open(&tmp.0).is_err());
}

fn in_wallet(timestamp: i64, cents: i64, kind: Kind, account: u16, to_account: u16) -> Record {
    let mut r = Record::new(timestamp, cents, kind);
    r.account = account;
    r.to_account = to_account;
    r
}

#[test]
fn wallet_balances_follow_every_change() {
    let tmp = TempFile::new("wallet-balances");
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        ledger
            .append(in_wallet(1, 10_000, Kind::Income, 0, NO_ACCOUNT))
            .unwrap();
        ledger
            .append(in_wallet(2, 3_000, Kind::Transfer, 0, 2))
            .unwrap();
        ledger
            .append(in_wallet(3, 500, Kind::Expense, 2, NO_ACCOUNT))
            .unwrap();
        assert_eq!(ledger.balance(), 9_500);
        assert_eq!(ledger.wallet_balance(0), 7_000);
        assert_eq!(ledger.wallet_balance(1), 0);
        assert_eq!(ledger.wallet_balance(2), 2_500);

        // Moving the transfer to wallet 1 and deleting the expense.
        ledger
            .update(1, in_wallet(2, 3_000, Kind::Transfer, 0, 1))
            .unwrap();
        ledger.remove(2).unwrap();
    }
    let ledger = Ledger::open(&tmp.0).unwrap();
    assert_eq!(ledger.balance(), 10_000);
    assert_eq!(ledger.wallet_balance(0), 7_000);
    assert_eq!(ledger.wallet_balance(1), 3_000);
    assert_eq!(ledger.wallet_balance(2), 0);
    assert_eq!(ledger.wallet_balance(99), 0);
}

#[test]
fn update_all_rewrites_many_at_once() {
    let tmp = TempFile::new("update-all");
    {
        let mut ledger = Ledger::open(&tmp.0).unwrap();
        for at in 0..4 {
            ledger.append(Record::new(at, 100, Kind::Expense)).unwrap();
        }
        let changes = [
            (1, Record::new(1, 100, Kind::Expense).deleted()),
            (3, Record::new(3, 250, Kind::Expense)),
        ];
        ledger.update_all(&changes).unwrap();
        assert_eq!(ledger.balance(), -450);
        // One index out of range: nothing changes.
        assert!(
            ledger
                .update_all(&[
                    (0, Record::new(0, 1, Kind::Expense)),
                    (9, Record::new(9, 1, Kind::Expense))
                ])
                .is_err()
        );
        assert_eq!(ledger.balance(), -450);
    }
    let ledger = Ledger::open(&tmp.0).unwrap();
    let live: Vec<_> = ledger.live().map(|(i, r)| (i, r.amount_cents)).collect();
    assert_eq!(live, [(0, 100), (2, 100), (3, 250)]);
}

#[test]
fn deleted_items_keep_their_slot() {
    let tmp = TempFile::new("deleted");
    {
        let mut wallets = Catalog::wallets(&tmp.0).unwrap();
        wallets.add(Item::new("Cash")).unwrap();
        wallets.add(Item::new("Old")).unwrap();
        wallets.add(Item::new("Card")).unwrap();
        wallets.archive(1).unwrap();
        wallets.delete(1).unwrap();
        assert!(wallets.delete(7).is_err());
    }
    let wallets = Catalog::wallets(&tmp.0).unwrap();
    assert!(wallets.get(1).unwrap().is_deleted());
    assert!(!wallets.get(1).unwrap().is_active());
    let active: Vec<_> = wallets.active().map(|(i, _)| i).collect();
    assert_eq!(active, [0, 2]);
    assert_eq!(wallets.archived().count(), 0);
}

#[test]
fn wallets_persist_and_archive() {
    let tmp = TempFile::new("wallets");
    {
        let mut wallets = Catalog::wallets(&tmp.0).unwrap();
        assert_eq!(wallets.add(Item::new("Cash")).unwrap(), 0);
        assert_eq!(wallets.add(Item::new("Santander")).unwrap(), 1);
        wallets.archive(0).unwrap();
        assert!(wallets.archive(5).is_err());
    }
    let wallets = Catalog::wallets(&tmp.0).unwrap();
    assert_eq!(wallets.all().len(), 2);
    assert!(wallets.get(0).unwrap().is_archived());
    let active: Vec<_> = wallets.active().map(|(i, w)| (i, w.name())).collect();
    assert_eq!(active, [(1, "Santander")]);
    assert_eq!(fs::metadata(&tmp.0).unwrap().len(), 8 + 2 * 32);
}

#[test]
fn wallets_and_categories_are_different_files() {
    let tmp = TempFile::new("catalog-kinds");
    Catalog::wallets(&tmp.0).unwrap();
    assert!(Catalog::categories(&tmp.0).is_err());
}

#[test]
fn categories_persist_with_their_group() {
    let tmp = TempFile::new("categories");
    {
        let mut categories = Catalog::categories(&tmp.0).unwrap();
        categories
            .add_all(&[
                Item::new("Other"),
                Item::new("Uber").with_group(Group::Transportation),
            ])
            .unwrap();
        categories
            .update(1, Item::new("Didi").with_group(Group::Transportation))
            .unwrap();
        assert!(categories.update(7, Item::new("x")).is_err());
    }
    let categories = Catalog::categories(&tmp.0).unwrap();
    let all: Vec<_> = categories
        .all()
        .iter()
        .map(|c| (c.name(), c.group))
        .collect();
    assert_eq!(
        all,
        [
            ("Other", Group::Other as u8),
            ("Didi", Group::Transportation as u8)
        ]
    );
}

#[test]
fn names_persist_and_are_cut() {
    let tmp = TempFile::new("names");
    {
        let mut names = Names::open(&tmp.0).unwrap();
        assert_eq!(names.add("Uber to the airport").unwrap(), 0);
        // 40 bytes: cut to 32.
        assert_eq!(names.add(&"a".repeat(40)).unwrap(), 1);
        names.set(0, "Uber home").unwrap();
        assert!(names.set(5, "x").is_err());
    }
    let names = Names::open(&tmp.0).unwrap();
    assert_eq!(names.get(0), Some("Uber home"));
    assert_eq!(names.get(1), Some("a".repeat(32).as_str()));
    assert_eq!(names.get(2), None);
    assert_eq!(names.get(u32::MAX), None);
}

#[test]
fn settings_persist() {
    let tmp = TempFile::new("settings");
    {
        let settings = Settings::open(&tmp.0).unwrap();
        assert_eq!(settings.currency().code, "MXN");
    }
    {
        let mut settings = Settings::open(&tmp.0).unwrap();
        settings.set_currency(2).unwrap();
        settings.set_currency(4).unwrap();
    }
    let settings = Settings::open(&tmp.0).unwrap();
    assert_eq!(settings.currency().code, "CHF");
    assert_eq!(fs::metadata(&tmp.0).unwrap().len(), 8 + 32);
}

#[test]
fn groups_start_with_their_defaults_and_keep_changes() {
    let tmp = TempFile::new("groups");
    let defaults: Vec<Item> = (0..12).map(|i| Item::new("").with_look(0, i)).collect();
    {
        let mut groups = Catalog::groups(&tmp.0, &defaults).unwrap();
        assert_eq!(groups.all().len(), 12);
        groups
            .update(2, Item::new("Comida rápida").with_look(0, 5))
            .unwrap();
    }
    let groups = Catalog::groups(&tmp.0, &defaults).unwrap();
    assert_eq!(groups.all().len(), 12);
    assert_eq!(groups.get(2).unwrap().name(), "Comida rápida");
    assert_eq!(groups.get(2).unwrap().color, 5);
    assert_eq!(groups.get(3).unwrap().color, 3);
    assert!(Catalog::wallets(&tmp.0).is_err());
}
