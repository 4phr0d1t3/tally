//! Made-up data, to see the app with real use and to take the App Store's
//! screenshots: about a year and a half of movements, five wallets and a
//! budget. Always the same: the "randomness" is a fixed sequence. Shops and
//! services have invented names, so no real brand shows up.

use std::path::Path;
use std::sync::Arc;

use chrono::{Datelike, Days, Local, Months, NaiveDate, TimeZone};
use tally_core::record::{NO_CATEGORY, NO_NOTE};
use tally_core::{Item, Kind, Plan, Record};

use crate::book::{Book, State};
use crate::error::{BookError, Result};
use crate::model::{DefaultCategory, Defaults, SampleNames};

/// Months of history, counted back from today.
const MONTHS: u32 = 18;

// The wallets after the first (cash, from `Defaults`).
const CASH: u16 = 0;
const DEBIT: u16 = 1;
const CREDIT: u16 = 2;
const SAVINGS: u16 = 3;
const VOUCHERS: u16 = 4;

/// The app's default categories, in order, as Swift sends them (English
/// here): their positions are the indices the movements use.
const CATEGORIES: [(&str, u8, u8); 29] = [
    ("Other", 0, 0),
    ("Rent", 1, 5),
    ("Maintenance", 1, 31),
    ("Groceries", 2, 9),
    ("Restaurants", 2, 10),
    ("Coffee", 2, 11),
    ("Uber", 3, 12),
    ("Metro", 3, 13),
    ("Fuel", 3, 27),
    ("Parking", 3, 14),
    ("Cinema", 4, 15),
    ("Bowling", 4, 16),
    ("Billiards", 4, 17),
    ("Concerts", 4, 18),
    ("Streaming", 4, 19),
    ("Pharmacy", 5, 20),
    ("Doctor", 5, 21),
    ("Gym", 5, 22),
    ("Clothing", 6, 23),
    ("Electronics", 6, 24),
    ("Electricity", 7, 25),
    ("Water", 7, 26),
    ("Gas", 7, 27),
    ("Internet", 7, 28),
    ("Phone", 7, 24),
    ("Salary", 10, 29),
    ("Interest", 10, 30),
    ("Savings", 11, 8),
    ("Investments", 11, 7),
];

fn cat(name: &str) -> u16 {
    let i = CATEGORIES.iter().position(|c| c.0 == name).unwrap_or(0);
    u16::try_from(i).unwrap_or(0)
}

/// English defaults and names, for the `seed` example and the tests.
#[must_use]
pub fn english_sample() -> (Defaults, SampleNames) {
    let defaults = Defaults {
        wallet_name: "Cash".into(),
        wallet_icon: 4,
        wallet_color: 4,
        categories: CATEGORIES
            .iter()
            .map(|&(name, group, icon)| DefaultCategory {
                name: name.into(),
                group,
                icon,
            })
            .collect(),
        group_colors: vec![10, 11, 6, 2, 9, 1, 8, 3, 5, 12, 13, 4],
        starting_balance_name: "Starting balance".into(),
    };
    let names = SampleNames {
        debit: "Debit card".into(),
        credit: "Credit card".into(),
        savings: "Savings".into(),
        vouchers: "Food vouchers".into(),
        payroll: "Payroll".into(),
        saving: "Monthly saving".into(),
        card_payment: "Card payment".into(),
        cash: "Cash withdrawal".into(),
    };
    (defaults, names)
}

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// Opens a folder of made-up data, filling it the first time: the
    /// user's own data is never in it.
    ///
    /// # Errors
    /// I/O failures, or files that are not Book files of this version.
    #[uniffi::constructor]
    pub fn open_sample(dir: String, defaults: Defaults, names: SampleNames) -> Result<Arc<Self>> {
        let fresh = !Path::new(&dir).join("ledger.tly").exists();
        let book = Self::open(dir, defaults)?;
        if fresh {
            book.lock().fill_sample(&names)?;
        }
        Ok(book)
    }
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

/// Pesos as cents.
const fn p(pesos: i64) -> i64 {
    pesos * 100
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

/// The records being written, all saved at the end with one write.
struct Writer<'a> {
    state: &'a mut State,
    records: Vec<Record>,
}

impl Writer<'_> {
    fn add(&mut self, day: NaiveDate, hour: u32, entry: Entry) -> Result<()> {
        let time = day
            .and_hms_opt(hour, 0, 0)
            .and_then(|t| Local.from_local_datetime(&t).earliest())
            .ok_or(BookError::NotFound)?;
        let mut r = Record::new(time.timestamp(), entry.cents, entry.kind);
        r.account = entry.from;
        if let Some(to) = entry.to {
            r.to_account = to;
        }
        r.category = entry.category;
        r.note = match entry.name {
            Some(name) => self.state.names.add(name)?,
            None => NO_NOTE,
        };
        self.records.push(r);
        Ok(())
    }
}

impl State {
    fn fill_sample(&mut self, names: &SampleNames) -> Result<()> {
        // Cash is the first wallet already.
        self.wallets.add_all(&[
            Item::new(&names.debit).with_look(3, 6),
            Item::new(&names.credit).with_look(2, 1),
            Item::new(&names.savings).with_look(8, 4).with_savings(true),
            Item::new(&names.vouchers).with_look(2, 9),
        ])?;

        let today = Local::now().date_naive();
        let start = today
            .checked_sub_months(Months::new(MONTHS))
            .ok_or(BookError::NotFound)?;
        let starting = self.starting_balance_name.clone();
        let mut w = Writer {
            state: self,
            records: Vec::new(),
        };
        let mut dice = Dice(2026);

        // Starting balances, the day before everything else.
        let eve = start.pred_opt().ok_or(BookError::NotFound)?;
        for (wallet, cents) in [
            (CASH, p(1_500)),
            (DEBIT, p(24_000)),
            (SAVINGS, p(40_000)),
            (VOUCHERS, p(1_200)),
        ] {
            w.add(eve, 9, earn(cents, wallet, NO_CATEGORY, Some(&starting)))?;
        }
        w.add(
            eve,
            9,
            spend(p(3_200), CREDIT, NO_CATEGORY, Some(&starting)),
        )?;
        for r in &mut w.records {
            *r = r.as_starting_balance();
        }

        let mut day = start;
        while day <= today {
            live_day(&mut w, &mut dice, day, names)?;
            day = day
                .checked_add_days(Days::new(1))
                .ok_or(BookError::NotFound)?;
        }
        let records = std::mem::take(&mut w.records);
        self.ledger.append_all(&records)?;

        // A budget that has been in place all along.
        let month = |category: u16, pesos: i64, for_type: bool| {
            Plan {
                category,
                period: 2,
                days: 0,
                start: 0,
                amount_cents: p(pesos),
                flags: 0,
            }
            .with_flags(false, false, for_type)
        };
        for plan in [
            month(cat("Rent"), 12_000, false),
            month(cat("Groceries"), 6_500, false),
            month(cat("Restaurants"), 3_000, false),
            month(cat("Coffee"), 700, false),
            month(cat("Uber"), 1_500, false),
            month(cat("Streaming"), 400, false),
            month(cat("Gym"), 700, false),
            month(7, 1_800, true), // Services, as a whole.
            month(cat("Savings"), 6_000, false),
            month(cat("Salary"), 45_400, false),
        ] {
            self.budgets.add(plan)?;
        }
        Ok(())
    }
}

/// What happens on `day`: the monthly bills, the paydays, the weekly
/// shopping, and whatever the dice say.
#[allow(clippy::too_many_lines)] // A plain list of habits, easier to read in one place.
fn live_day(w: &mut Writer, dice: &mut Dice, day: NaiveDate, names: &SampleNames) -> Result<()> {
    let dom = day.day();
    let weekday = day.weekday().num_days_from_monday();

    // Monthly.
    if dom == 1 {
        w.add(day, 9, spend(p(12_000), DEBIT, cat("Rent"), None))?;
        let internet = dice.between(p(450), p(520));
        w.add(
            day,
            10,
            spend(internet, DEBIT, cat("Internet"), Some("FiberNet")),
        )?;
        w.add(day, 10, spend(p(299), DEBIT, cat("Phone"), Some("Movi")))?;
        w.add(
            day,
            11,
            spend(p(219), CREDIT, cat("Streaming"), Some("StreamFlix")),
        )?;
        w.add(
            day,
            11,
            spend(p(129), CREDIT, cat("Streaming"), Some("Tunely")),
        )?;
        w.add(
            day,
            12,
            transfer(p(6_000), DEBIT, SAVINGS, Some(&names.saving)),
        )?;
        let interest = dice.between(p(120), p(210));
        w.add(day, 18, earn(interest, SAVINGS, cat("Interest"), None))?;
        w.add(
            day,
            9,
            earn(p(2_400), VOUCHERS, cat("Salary"), Some(&names.vouchers)),
        )?;
    }
    if dom == 5 {
        w.add(day, 7, spend(p(699), DEBIT, cat("Gym"), Some("FitZone")))?;
        let fix = dice.between(p(180), p(260));
        w.add(day, 15, spend(fix, DEBIT, cat("Maintenance"), None))?;
    }
    if dom == 10 {
        // Paying the card off.
        let bill = dice.between(p(11_000), p(14_000));
        w.add(
            day,
            20,
            transfer(bill, DEBIT, CREDIT, Some(&names.card_payment)),
        )?;
    }
    if dom == 20 && day.month().is_multiple_of(2) {
        let power = dice.between(p(420), p(780));
        w.add(day, 12, spend(power, DEBIT, cat("Electricity"), None))?;
        let water = dice.between(p(150), p(260));
        w.add(day, 12, spend(water, DEBIT, cat("Water"), None))?;
    }
    if dom == 25 && dice.chance(70) {
        let gas = dice.between(p(350), p(480));
        w.add(day, 13, spend(gas, CASH, cat("Gas"), None))?;
    }

    // Twice a month.
    if dom == 15 || dom == last_day(day) {
        w.add(
            day,
            8,
            earn(p(21_500), DEBIT, cat("Salary"), Some(&names.payroll)),
        )?;
        w.add(day, 18, transfer(p(1_000), DEBIT, CASH, Some(&names.cash)))?;
    }

    // Weekly.
    if weekday == 5 {
        let shop = dice.pick(&["Super Del Valle", "Mercado Central", "SuperAhorro"]);
        let wallet = if dice.chance(30) { VOUCHERS } else { DEBIT };
        let cents = dice.between(p(800), p(2_600));
        w.add(day, 11, spend(cents, wallet, cat("Groceries"), Some(shop)))?;
    }
    if weekday < 5 && dice.chance(80) {
        w.add(day, 8, spend(p(10), CASH, cat("Metro"), None))?;
    }

    // Now and then.
    if dice.chance(25) {
        let place = dice.pick(&["Café Central", "La Esquina", "Bruma Café"]);
        let cents = dice.between(p(55), p(98));
        w.add(day, 9, spend(cents, CASH, cat("Coffee"), Some(place)))?;
    }
    if dice.chance(18) {
        let hour = u32::try_from(dice.between(7, 23)).unwrap_or(12);
        let cents = dice.between(p(95), p(380));
        w.add(day, hour, spend(cents, CREDIT, cat("Uber"), None))?;
    }
    if weekday >= 4 && dice.chance(35) {
        let place = dice.pick(&[
            "Tacos El Paisa",
            "Sushi Roll",
            "La Casa de Toño",
            "Pizza Félix",
            "El Califa",
        ]);
        let cents = dice.between(p(280), p(1_400));
        w.add(
            day,
            21,
            spend(cents, CREDIT, cat("Restaurants"), Some(place)),
        )?;
    }
    if weekday == 5 && dice.chance(25) {
        let cents = dice.between(p(180), p(420));
        w.add(
            day,
            19,
            spend(cents, CREDIT, cat("Cinema"), Some("Cine Plaza")),
        )?;
    }
    if weekday == 4 && dice.chance(10) {
        let cents = dice.between(p(250), p(600));
        w.add(day, 22, spend(cents, CASH, cat("Billiards"), None))?;
    }
    if weekday == 6 && dice.chance(8) {
        let cents = dice.between(p(300), p(700));
        w.add(day, 18, spend(cents, CREDIT, cat("Bowling"), None))?;
    }
    if dice.chance(3) {
        let cents = dice.between(p(900), p(3_500));
        w.add(
            day,
            20,
            spend(cents, CREDIT, cat("Concerts"), Some("TicketHub")),
        )?;
    }
    if dice.chance(4) {
        let cents = dice.between(p(120), p(650));
        w.add(
            day,
            17,
            spend(cents, DEBIT, cat("Pharmacy"), Some("Farmacia San José")),
        )?;
    }
    if dice.chance(5) {
        let store = dice.pick(&["Moda Centro", "Urbana", "Nova"]);
        let cents = dice.between(p(450), p(2_200));
        w.add(day, 16, spend(cents, CREDIT, cat("Clothing"), Some(store)))?;
    }
    if dice.chance(2) {
        let cents = dice.between(p(800), p(9_000));
        w.add(
            day,
            16,
            spend(cents, CREDIT, cat("Electronics"), Some("MegaShop")),
        )?;
    }
    if dice.chance(6) {
        let cents = dice.between(p(40), p(120));
        w.add(day, 14, spend(cents, CASH, cat("Parking"), None))?;
    }
    Ok(())
}

/// The last day of `day`'s month: payday.
fn last_day(day: NaiveDate) -> u32 {
    day.with_day(1)
        .and_then(|d| d.checked_add_months(Months::new(1)))
        .and_then(|d| d.pred_opt())
        .map_or(30, |d| d.day())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fills_once_with_a_budget() {
        let dir = std::env::temp_dir().join(format!("tally-sample-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let path = dir.to_string_lossy().into_owned();
        let (defaults, names) = english_sample();

        let book = Book::open_sample(path.clone(), defaults.clone(), names.clone()).unwrap();
        assert_eq!(book.wallets().len(), 5);
        let today = book.today();
        let budget = book.budget(today);
        assert!(budget.lines.len() >= 8);
        assert!(budget.sections.iter().any(|s| s.plan.is_some()));
        let count = book.days(crate::Period::All, today).len();
        assert!(count > 400);
        drop(book);

        // A second time it opens what is there, without adding more.
        let again = Book::open_sample(path, defaults, names).unwrap();
        assert_eq!(again.wallets().len(), 5);
        assert_eq!(again.days(crate::Period::All, today).len(), count);
        drop(again);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
