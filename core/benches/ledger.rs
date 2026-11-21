//! `cargo bench -p tally-core`

use std::hint::black_box;

use criterion::{Criterion, criterion_group, criterion_main};
use tally_core::{Kind, Ledger, Record, money};

fn ledger(c: &mut Criterion) {
    let path = std::env::temp_dir().join(format!("tally-bench-{}.tly", std::process::id()));
    let _ = std::fs::remove_file(&path);

    // About 10 years of a person's movements.
    let batch: Vec<_> = (0..10_000)
        .map(|i| Record::new(i, 100 + i, Kind::Expense))
        .collect();
    Ledger::open(&path).unwrap().append_all(&batch).unwrap();

    c.bench_function("open 10k records", |b| {
        b.iter(|| black_box(Ledger::open(&path).unwrap()));
    });

    let mut ledger = Ledger::open(&path).unwrap();
    c.bench_function("append 1 record (with disk flush)", |b| {
        b.iter(|| {
            ledger
                .append(black_box(Record::new(1, 100, Kind::Expense)))
                .unwrap()
        });
    });

    drop(ledger);
    let _ = std::fs::remove_file(&path);
}

fn amounts(c: &mut Criterion) {
    c.bench_function("parse_cents", |b| {
        b.iter(|| money::parse_cents(black_box("$1,250.50")));
    });
    c.bench_function("format_cents", |b| {
        b.iter(|| money::format_cents(black_box(123_456_789)));
    });
}

criterion_group!(benches, ledger, amounts);
criterion_main!(benches);
