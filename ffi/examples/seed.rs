//! Fills a new data folder with about a year and a half of made-up movements
//! and a budget, to see how the app looks with real use:
//!
//! ```text
//! cargo run -p tally-ffi --example seed -- <folder>
//! (copy it into the app's folder on a simulator or phone to try it)
//! ```
//!
//! Refuses a folder that already has a ledger, so it never touches real data.
//! The same folder gives the same data: the "randomness" is a fixed sequence.
//! Shops and services have invented names. Only the app's public API is
//! used, so none of this is in the app.

use std::error::Error;
use std::path::PathBuf;

use chrono::{Datelike, Days, Local, Months, NaiveDate};
use tally_ffi::{
    Book, Day, DefaultCategory, Defaults, MoveKind, MovementInput, Period, PlanTarget,
};

/// Months of history, counted back from today.
const MONTHS: u32 = 18;

const CASH: u16 = 0;
const DEBIT: u16 = 1;
const CREDIT: u16 = 2;
const SAVINGS: u16 = 3;
const VOUCHERS: u16 = 4;

/// The app's default categories, in order: their positions are the indices
/// movements use.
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

/// The Services type, planned as a whole.
const SERVICES: u8 = 7;

fn cat(name: &str) -> u16 {
    let i = CATEGORIES.iter().position(|c| c.0 == name).unwrap_or(0);
    u16::try_from(i).unwrap_or(0)
}

/// Pesos as cents.
const fn p(pesos: i64) -> i64 {
    pesos * 100
}

fn day_of(d: NaiveDate) -> Day {
    Day {
        year: d.year(),
        month: d.month(),
        day: d.day(),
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

/// Adds movements on one day.
struct OnDay<'a> {
    book: &'a Book,
    date: Day,
}

impl OnDay<'_> {
    fn add(
        &self,
        kind: MoveKind,
        cents: i64,
        from: u16,
        to: Option<u16>,
        category: Option<u16>,
        name: &str,
    ) {
        let input = MovementInput {
            kind,
            amount_cents: cents,
            name: name.into(),
            category,
            from,
            to,
            date: self.date,
            out_of_budget: false,
        };
        self.book.add_movement(input).expect("a movement");
    }

    fn spend(&self, cents: i64, from: u16, category: &str, name: &str) {
        self.add(
            MoveKind::Expense,
            cents,
            from,
            None,
            Some(cat(category)),
            name,
        );
    }

    fn earn(&self, cents: i64, to: u16, category: &str, name: &str) {
        self.add(MoveKind::Income, cents, to, None, Some(cat(category)), name);
    }

    fn transfer(&self, cents: i64, from: u16, to: u16, name: &str) {
        self.add(MoveKind::Transfer, cents, from, Some(to), None, name);
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let dir = PathBuf::from(std::env::args().nth(1).ok_or("usage: seed <folder>")?);
    if dir.join("ledger.tly").exists() {
        return Err(format!("{} already has data; pick an empty folder", dir.display()).into());
    }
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
        colors: vec![
            0x63_6366, 0xE0_5A5A, 0xF0_A04B, 0xE5_B93C, 0x4F_C785, 0x42_BDB3, 0x5E_9FF0, 0x7B_7FF0,
            0xA9_8CF0, 0xE8_8CC4, 0x8E_8E93, 0xAC_8E68, 0x4C_B8E8, 0x9C_C244,
        ],
        adjustment_name: "Adjustment".into(),
        adjustment_icon: 169,
    };
    let book = Book::open(dir.to_string_lossy().into_owned(), defaults)?;

    // Wallets after cash, with what they started with (debt below zero).
    book.add_wallet("Debit card".into(), 3, 6, false, p(24_000))?;
    book.add_wallet("Credit card".into(), 2, 1, false, -p(3_200))?;
    book.add_wallet("Emergency fund".into(), 8, 4, true, p(40_000))?;
    book.add_wallet("Food vouchers".into(), 2, 9, false, p(1_200))?;

    let today = Local::now().date_naive();
    let start = today
        .checked_sub_months(Months::new(MONTHS))
        .ok_or("date out of range")?;
    let mut dice = Dice(2026);
    let mut day = start;
    while day <= today {
        live_day(&book, &mut dice, day);
        day = day
            .checked_add_days(Days::new(1))
            .ok_or("date out of range")?;
    }

    // A budget in place from the first month.
    let from = day_of(start);
    let month = |target, pesos| book.set_plan(target, Period::Month, p(pesos), false, from, false);
    for (name, pesos) in [
        ("Rent", 12_000),
        ("Groceries", 6_500),
        ("Restaurants", 3_000),
        ("Coffee", 700),
        ("Uber", 1_500),
        ("Streaming", 400),
        ("Gym", 700),
        ("Savings", 6_000),
        ("Salary", 45_400),
    ] {
        month(PlanTarget::Category { index: cat(name) }, pesos)?;
    }
    month(PlanTarget::Group { index: SERVICES }, 1_800)?;

    let days = book.days(Period::All, book.today());
    let movements: usize = days.iter().map(|d| d.movements.len()).sum();
    println!(
        "{movements} movements on {} days in {}",
        days.len(),
        dir.display()
    );
    Ok(())
}

/// What happens on `day`: the monthly bills, the paydays, the weekly
/// shopping, and whatever the dice say.
#[allow(clippy::too_many_lines)] // A plain list of habits, easier to read in one place.
fn live_day(book: &Book, dice: &mut Dice, day: NaiveDate) {
    let d = OnDay {
        book,
        date: day_of(day),
    };
    let dom = day.day();
    let weekday = day.weekday().num_days_from_monday();

    // Monthly.
    if dom == 1 {
        d.spend(p(12_000), DEBIT, "Rent", "");
        d.spend(dice.between(p(450), p(520)), DEBIT, "Internet", "FiberNet");
        d.spend(p(299), DEBIT, "Phone", "Movi");
        d.spend(p(219), CREDIT, "Streaming", "StreamFlix");
        d.spend(p(129), CREDIT, "Streaming", "Tunely");
        d.transfer(p(6_000), DEBIT, SAVINGS, "Monthly saving");
        d.earn(dice.between(p(120), p(210)), SAVINGS, "Interest", "");
        d.earn(p(2_400), VOUCHERS, "Salary", "Food vouchers");
    }
    if dom == 5 {
        d.spend(p(699), DEBIT, "Gym", "FitZone");
        d.spend(dice.between(p(180), p(260)), DEBIT, "Maintenance", "");
    }
    if dom == 10 {
        // Paying the card off.
        d.transfer(
            dice.between(p(11_000), p(14_000)),
            DEBIT,
            CREDIT,
            "Card payment",
        );
    }
    if dom == 20 && day.month().is_multiple_of(2) {
        d.spend(dice.between(p(420), p(780)), DEBIT, "Electricity", "");
        d.spend(dice.between(p(150), p(260)), DEBIT, "Water", "");
    }
    if dom == 25 && dice.chance(70) {
        d.spend(dice.between(p(350), p(480)), CASH, "Gas", "");
    }

    // Twice a month.
    if dom == 15 || dom == last_day(day) {
        d.earn(p(21_500), DEBIT, "Salary", "Payroll");
        d.transfer(p(1_000), DEBIT, CASH, "Cash withdrawal");
    }

    // Weekly: the first shopping of the month with vouchers, the rest by
    // debit, so vouchers never run out.
    if weekday == 5 {
        let shop = dice.pick(&["Super Del Valle", "Mercado Central", "SuperAhorro"]);
        let wallet = if dom <= 7 { VOUCHERS } else { DEBIT };
        let cents = if wallet == VOUCHERS {
            dice.between(p(1_200), p(2_300))
        } else {
            dice.between(p(800), p(2_600))
        };
        d.spend(cents, wallet, "Groceries", shop);
    }
    if weekday < 5 && dice.chance(80) {
        d.spend(p(10), CASH, "Metro", "");
    }

    // Now and then.
    if dice.chance(25) {
        let place = dice.pick(&["Café Central", "La Esquina", "Bruma Café"]);
        d.spend(dice.between(p(55), p(98)), CASH, "Coffee", place);
    }
    if dice.chance(18) {
        d.spend(dice.between(p(95), p(380)), CREDIT, "Uber", "");
    }
    if weekday >= 4 && dice.chance(35) {
        let place = dice.pick(&[
            "Tacos El Paisa",
            "Sushi Roll",
            "La Casa de Toño",
            "Pizza Félix",
            "El Califa",
        ]);
        d.spend(dice.between(p(280), p(1_400)), CREDIT, "Restaurants", place);
    }
    if weekday == 5 && dice.chance(25) {
        d.spend(dice.between(p(180), p(420)), CREDIT, "Cinema", "Cine Plaza");
    }
    if weekday == 4 && dice.chance(10) {
        d.spend(dice.between(p(250), p(600)), CASH, "Billiards", "");
    }
    if weekday == 6 && dice.chance(8) {
        d.spend(dice.between(p(300), p(700)), CREDIT, "Bowling", "");
    }
    if dice.chance(3) {
        d.spend(
            dice.between(p(900), p(3_500)),
            CREDIT,
            "Concerts",
            "TicketHub",
        );
    }
    if dice.chance(4) {
        d.spend(
            dice.between(p(120), p(650)),
            DEBIT,
            "Pharmacy",
            "Farmacia San José",
        );
    }
    if dice.chance(5) {
        let store = dice.pick(&["Moda Centro", "Urbana", "Nova"]);
        d.spend(dice.between(p(450), p(2_200)), CREDIT, "Clothing", store);
    }
    if dice.chance(2) {
        d.spend(
            dice.between(p(800), p(9_000)),
            CREDIT,
            "Electronics",
            "MegaShop",
        );
    }
    if dice.chance(6) {
        d.spend(dice.between(p(40), p(120)), CASH, "Parking", "");
    }
}

/// The last day of `day`'s month: payday.
fn last_day(day: NaiveDate) -> u32 {
    day.with_day(1)
        .and_then(|d| d.checked_add_months(Months::new(1)))
        .and_then(|d| d.pred_opt())
        .map_or(30, |d| d.day())
}
