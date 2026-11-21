//! Fills a new data folder with about a year and a half of made-up movements,
//! to see how the app looks with real use:
//!
//! ```text
//! cargo run -p tally --example seed -- <folder>
//! TALLY_DATA_DIR=<folder> cargo run -p tally
//! ```
//!
//! Refuses a folder that already has a ledger, so it never touches real data.
//! The same folder gives the same data: the "randomness" is a fixed sequence.

use std::error::Error;
use std::path::PathBuf;

use chrono::{Days, Local, NaiveDate, TimeZone};
use tally_core::record::{NO_CATEGORY, NO_NOTE};
use tally_core::{Catalog, Group, Item, Kind, Ledger, Names, Record};

/// Months of history, counted back from today.
const MONTHS: u32 = 18;

// Wallets: name, icon, color (positions in the UI's icons and palette).
const WALLETS: [(&str, u8, u8); 5] = [
    ("Cash", 4, 4),
    ("Santander débito", 3, 1),
    ("Santander Crédito Oro", 2, 1),
    ("Ahorro", 8, 6),
    ("Edenred", 2, 2),
];
const CASH: u16 = 0;
const DEBIT: u16 = 1;
const CREDIT: u16 = 2;
const SAVINGS: u16 = 3;
const VOUCHERS: u16 = 4;

// The app's default categories (app.slint, `default-categories`), in order.
const CATEGORIES: [(&str, Group, u8); 29] = [
    ("Other", Group::Other, 0),
    ("Rent", Group::Housing, 5),
    ("Maintenance", Group::Housing, 31),
    ("Groceries", Group::Food, 9),
    ("Restaurants", Group::Food, 10),
    ("Coffee", Group::Food, 11),
    ("Uber", Group::Transportation, 12),
    ("Metro", Group::Transportation, 13),
    ("Fuel", Group::Transportation, 27),
    ("Parking", Group::Transportation, 14),
    ("Cinema", Group::Entertainment, 15),
    ("Bowling", Group::Entertainment, 16),
    ("Billiards", Group::Entertainment, 17),
    ("Concerts", Group::Entertainment, 18),
    ("Streaming", Group::Entertainment, 19),
    ("Pharmacy", Group::Health, 20),
    ("Doctor", Group::Health, 21),
    ("Gym", Group::Health, 22),
    ("Clothing", Group::Shopping, 23),
    ("Electronics", Group::Shopping, 24),
    ("Electricity", Group::Services, 25),
    ("Water", Group::Services, 26),
    ("Gas", Group::Services, 27),
    ("Internet", Group::Services, 28),
    ("Phone", Group::Services, 24),
    ("Salary", Group::Income, 29),
    ("Interest", Group::Income, 30),
    ("Savings", Group::Savings, 8),
    ("Investments", Group::Savings, 7),
];

/// Pesos as cents.
const fn p(pesos: i64) -> i64 {
    pesos * 100
}

/// A fixed sequence of numbers that looks random.
struct Dice(u64);

impl Dice {
    fn next(&mut self) -> u64 {
        // Linear congruential generator (Knuth's constants).
        self.0 = self
            .0
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        self.0 >> 33
    }

    /// From `low` to `high`, both included.
    fn between(&mut self, low: i64, high: i64) -> i64 {
        let span = u64::try_from(high - low + 1).unwrap_or(1);
        low + i64::try_from(self.next() % span).unwrap_or(0)
    }

    fn pick<'a>(&mut self, items: &[&'a str]) -> &'a str {
        let i = usize::try_from(self.next()).unwrap_or(0) % items.len();
        items[i]
    }

    /// True `percent` times out of a hundred.
    fn chance(&mut self, percent: i64) -> bool {
        self.between(1, 100) <= percent
    }
}

/// What is being written: the records, and the names they point to.
struct Book<'a> {
    records: Vec<Record>,
    names: &'a mut Names,
}

impl Book<'_> {
    /// A movement on `day` at `hour`, of `pesos` (cents included).
    fn add(&mut self, day: NaiveDate, hour: u32, entry: Entry) -> Result<(), Box<dyn Error>> {
        let time = day
            .and_hms_opt(hour, 0, 0)
            .and_then(|t| Local.from_local_datetime(&t).earliest())
            .ok_or("no such local time")?;
        let mut r = Record::new(time.timestamp(), entry.cents, entry.kind);
        r.account = entry.from;
        if let Some(to) = entry.to {
            r.to_account = to;
        }
        r.category = entry.category;
        r.note = match entry.name {
            Some(name) => self.names.add(name)?,
            None => NO_NOTE,
        };
        self.records.push(r);
        Ok(())
    }
}

#[derive(Clone, Copy)]
struct Entry<'a> {
    kind: Kind,
    cents: i64,
    from: u16,
    to: Option<u16>,
    category: u16,
    name: Option<&'a str>,
}

fn spend(cents: i64, from: u16, category: u16, name: Option<&str>) -> Entry<'_> {
    Entry {
        kind: Kind::Expense,
        cents,
        from,
        to: None,
        category,
        name,
    }
}

fn earn(cents: i64, to: u16, category: u16, name: Option<&str>) -> Entry<'_> {
    Entry {
        kind: Kind::Income,
        cents,
        from: to,
        to: None,
        category,
        name,
    }
}

fn transfer(cents: i64, from: u16, to: u16, name: Option<&str>) -> Entry<'_> {
    Entry {
        kind: Kind::Transfer,
        cents,
        from,
        to: Some(to),
        category: NO_CATEGORY,
        name,
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let dir = PathBuf::from(std::env::args().nth(1).ok_or("usage: seed <folder>")?);
    std::fs::create_dir_all(&dir)?;
    if dir.join("ledger.tly").exists() {
        return Err(format!("{} already has data; pick an empty folder", dir.display()).into());
    }

    let mut wallets = Catalog::wallets(dir.join("wallets.tly"))?;
    let items: Vec<Item> = WALLETS
        .iter()
        .map(|(name, icon, color)| Item::new(name).with_look(*icon, *color))
        .collect();
    wallets.add_all(&items)?;

    let mut categories = Catalog::categories(dir.join("categories.tly"))?;
    let items: Vec<Item> = CATEGORIES
        .iter()
        .map(|(name, group, icon)| Item::new(name).with_group(*group).with_look(*icon, 0))
        .collect();
    categories.add_all(&items)?;
    let cat = |name: &str| -> u16 {
        let i = CATEGORIES.iter().position(|c| c.0 == name).unwrap_or(0);
        u16::try_from(i).unwrap_or(0)
    };

    let mut names = Names::open(dir.join("names.tly"))?;
    let mut book = Book {
        records: Vec::new(),
        names: &mut names,
    };
    let mut dice = Dice(2026);

    let today = Local::now().date_naive();
    let start = today
        .checked_sub_months(chrono::Months::new(MONTHS))
        .ok_or("date out of range")?;

    // Starting balances, the day before everything else.
    let eve = start.pred_opt().ok_or("date out of range")?;
    for (wallet, cents) in [
        (CASH, p(1_500)),
        (DEBIT, p(24_000)),
        (SAVINGS, p(40_000)),
        (VOUCHERS, p(1_200)),
    ] {
        book.add(
            eve,
            9,
            earn(cents, wallet, NO_CATEGORY, Some("Starting balance")),
        )?;
    }
    book.add(
        eve,
        9,
        spend(p(3_200), CREDIT, NO_CATEGORY, Some("Starting balance")),
    )?;

    let mut day = start;
    while day <= today {
        live_day(&mut book, &mut dice, day, &cat)?;
        day = day
            .checked_add_days(Days::new(1))
            .ok_or("date out of range")?;
    }

    let mut ledger = Ledger::open(dir.join("ledger.tly"))?;
    ledger.append_all(&book.records)?;
    println!(
        "{} movements in {}, from {start} to {today}",
        book.records.len(),
        dir.display()
    );
    Ok(())
}

/// What happens on `day`: the monthly bills, the paydays, the weekly
/// shopping, and whatever the dice say.
#[allow(clippy::too_many_lines)] // A plain list of habits, easier to read in one place.
fn live_day(
    book: &mut Book,
    dice: &mut Dice,
    day: NaiveDate,
    cat: &dyn Fn(&str) -> u16,
) -> Result<(), Box<dyn Error>> {
    let dom = chrono::Datelike::day(&day);
    let weekday = chrono::Datelike::weekday(&day).num_days_from_monday();

    // Monthly.
    if dom == 1 {
        book.add(day, 9, spend(p(12_000), DEBIT, cat("Rent"), None))?;
        book.add(
            day,
            10,
            spend(
                dice.between(p(450), p(520)),
                DEBIT,
                cat("Internet"),
                Some("Totalplay"),
            ),
        )?;
        book.add(day, 10, spend(p(299), DEBIT, cat("Phone"), Some("Telcel")))?;
        book.add(
            day,
            11,
            spend(p(219), CREDIT, cat("Streaming"), Some("Netflix")),
        )?;
        book.add(
            day,
            11,
            spend(p(129), CREDIT, cat("Streaming"), Some("Spotify")),
        )?;
        book.add(
            day,
            12,
            transfer(p(6_000), DEBIT, SAVINGS, Some("Monthly saving")),
        )?;
        book.add(
            day,
            18,
            earn(dice.between(p(120), p(210)), SAVINGS, cat("Interest"), None),
        )?;
        book.add(
            day,
            9,
            earn(p(2_400), VOUCHERS, cat("Salary"), Some("Food vouchers")),
        )?;
    }
    if dom == 5 {
        book.add(day, 7, spend(p(699), DEBIT, cat("Gym"), Some("Smart Fit")))?;
        book.add(
            day,
            15,
            spend(
                dice.between(p(180), p(260)),
                DEBIT,
                cat("Maintenance"),
                None,
            ),
        )?;
    }
    if dom == 10 {
        // Paying the card off.
        book.add(
            day,
            20,
            transfer(
                dice.between(p(11_000), p(14_000)),
                DEBIT,
                CREDIT,
                Some("Card payment"),
            ),
        )?;
    }
    if dom == 20 && chrono::Datelike::month(&day).is_multiple_of(2) {
        book.add(
            day,
            12,
            spend(
                dice.between(p(420), p(780)),
                DEBIT,
                cat("Electricity"),
                Some("CFE"),
            ),
        )?;
        book.add(
            day,
            12,
            spend(dice.between(p(150), p(260)), DEBIT, cat("Water"), None),
        )?;
    }
    if dom == 25 && dice.chance(70) {
        book.add(
            day,
            13,
            spend(dice.between(p(350), p(480)), CASH, cat("Gas"), None),
        )?;
    }

    // Twice a month.
    if dom == 15 || dom == day_before_month_end(day) {
        book.add(
            day,
            8,
            earn(p(21_500), DEBIT, cat("Salary"), Some("Payroll")),
        )?;
        book.add(day, 18, transfer(p(1_000), DEBIT, CASH, Some("ATM")))?;
    }

    // Weekly.
    if weekday == 5 {
        let shop = dice.pick(&["Walmart", "Soriana", "Chedraui", "La Comer"]);
        let wallet = if dice.chance(30) { VOUCHERS } else { DEBIT };
        book.add(
            day,
            11,
            spend(
                dice.between(p(800), p(2_600)),
                wallet,
                cat("Groceries"),
                Some(shop),
            ),
        )?;
    }
    if weekday < 5 && dice.chance(80) {
        book.add(day, 8, spend(p(5) * 2, CASH, cat("Metro"), None))?;
    }

    // Now and then.
    if dice.chance(25) {
        let place = dice.pick(&["Starbucks", "Café Punta del Cielo", "Cielito Querido"]);
        book.add(
            day,
            9,
            spend(dice.between(p(55), p(98)), CASH, cat("Coffee"), Some(place)),
        )?;
    }
    if dice.chance(18) {
        let name = dice.pick(&["", "Uber to the office", "Uber home", "Uber to the airport"]);
        let name = (!name.is_empty()).then_some(name);
        book.add(
            day,
            dice.between(7, 23).try_into()?,
            spend(dice.between(p(95), p(380)), CREDIT, cat("Uber"), name),
        )?;
    }
    if weekday >= 4 && dice.chance(35) {
        let place = dice.pick(&[
            "Tacos El Paisa",
            "Sushi Roll",
            "La Casa de Toño",
            "Pizza Félix",
            "El Califa",
        ]);
        book.add(
            day,
            21,
            spend(
                dice.between(p(280), p(1_400)),
                CREDIT,
                cat("Restaurants"),
                Some(place),
            ),
        )?;
    }
    if weekday == 5 && dice.chance(25) {
        book.add(
            day,
            19,
            spend(
                dice.between(p(180), p(420)),
                CREDIT,
                cat("Cinema"),
                Some("Cinépolis"),
            ),
        )?;
    }
    if weekday == 4 && dice.chance(10) {
        book.add(
            day,
            22,
            spend(dice.between(p(250), p(600)), CASH, cat("Billiards"), None),
        )?;
    }
    if weekday == 6 && dice.chance(8) {
        book.add(
            day,
            18,
            spend(dice.between(p(300), p(700)), CREDIT, cat("Bowling"), None),
        )?;
    }
    if dice.chance(3) {
        book.add(
            day,
            20,
            spend(
                dice.between(p(900), p(3_500)),
                CREDIT,
                cat("Concerts"),
                Some("Ticketmaster"),
            ),
        )?;
    }
    if dice.chance(4) {
        book.add(
            day,
            17,
            spend(
                dice.between(p(120), p(650)),
                DEBIT,
                cat("Pharmacy"),
                Some("Farmacias del Ahorro"),
            ),
        )?;
    }
    if dice.chance(5) {
        let store = dice.pick(&["Zara", "H&M", "Liverpool"]);
        book.add(
            day,
            16,
            spend(
                dice.between(p(450), p(2_200)),
                CREDIT,
                cat("Clothing"),
                Some(store),
            ),
        )?;
    }
    if dice.chance(2) {
        book.add(
            day,
            16,
            spend(
                dice.between(p(800), p(9_000)),
                CREDIT,
                cat("Electronics"),
                Some("Amazon"),
            ),
        )?;
    }
    if dice.chance(6) {
        book.add(
            day,
            14,
            spend(dice.between(p(40), p(120)), CASH, cat("Parking"), None),
        )?;
    }
    Ok(())
}

/// The last day of `day`'s month: payday.
fn day_before_month_end(day: NaiveDate) -> u32 {
    let next = day
        .with_day(1)
        .and_then(|d| d.checked_add_months(chrono::Months::new(1)))
        .and_then(|d| d.pred_opt());
    next.map_or(30, |d| chrono::Datelike::day(&d))
}

use chrono::Datelike as _;
