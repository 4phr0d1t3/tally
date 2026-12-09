//! A whole session through the API Swift uses: first launch, movements,
//! wallets, categories, currency, and reopening.

use tally_ffi::{
    Book, BookError, Day, DefaultCategory, Defaults, MoveKind, MovementInput, Period, PlanTarget,
    WeekStart,
};

fn defaults() -> Defaults {
    Defaults {
        wallet_name: "Cash".into(),
        wallet_icon: 4,
        wallet_color: 4,
        categories: vec![
            DefaultCategory {
                name: "Other".into(),
                group: 0,
                icon: 0,
            },
            DefaultCategory {
                name: "Salary".into(),
                group: 10, // Income
                icon: 29,
            },
            DefaultCategory {
                name: "Rent".into(),
                group: 1, // Housing
                icon: 5,
            },
        ],
        group_colors: vec![10, 11, 6, 2, 9, 1, 8, 3, 5, 12, 13, 4],
        starting_balance_name: "Starting balance".into(),
    }
}

fn input(kind: MoveKind, cents: i64, date: Day) -> MovementInput {
    MovementInput {
        kind,
        amount_cents: cents,
        name: String::new(),
        category: None,
        from: 0,
        to: None,
        date,
        out_of_budget: false,
    }
}

#[test]
fn a_whole_session() {
    let dir = std::env::temp_dir().join(format!("tally-ffi-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();

    // First launch: one wallet, categories with "Other" last, all groups.
    assert_eq!(t.wallets().len(), 1);
    let cats: Vec<String> = t.categories().into_iter().map(|c| c.name).collect();
    assert_eq!(cats, ["Rent", "Salary", "Other"]);
    assert_eq!(t.groups().len(), 12);

    let bank = t.add_wallet(" Bank ".into(), 3, 1, false, 50_000).unwrap();
    assert_eq!(t.balance(), 50_000);

    let mut pay = input(MoveKind::Income, 120_000, today);
    pay.name = "Payroll".into();
    pay.category = Some(1);
    pay.from = bank;
    let i = t.add_movement(pay).unwrap();

    let mut out = input(MoveKind::Transfer, 10_000, today);
    out.from = bank;
    assert_eq!(t.add_movement(out.clone()), Err(BookError::SameWallet));
    out.to = Some(0);
    t.add_movement(out).unwrap();
    assert_eq!(
        t.add_movement(input(MoveKind::Expense, 0, today)),
        Err(BookError::InvalidAmount)
    );

    assert_eq!(t.balance(), 170_000);
    let days = t.days(Period::Day, today);
    assert_eq!(days.len(), 1);
    // Only the payroll: the starting balance and the transfer add nothing.
    assert_eq!(days[0].total_cents, 120_000);
    assert_eq!(days[0].total_text, "+$1,200.00");
    let starting = days[0]
        .movements
        .iter()
        .find(|m| m.starting_balance)
        .unwrap();
    assert_eq!(starting.category, None);
    let first = &days[0].movements[0];
    assert_eq!(first.kind, MoveKind::Transfer);
    assert_eq!(first.amount_text, "($100.00)");
    assert_eq!(first.to.as_ref().map(|w| w.name.as_str()), Some("Cash"));

    // Editing keeps the name slot; moving it to yesterday leaves today.
    let mut edit = t.movement_input(i).unwrap();
    assert_eq!(edit.name, "Payroll");
    edit.name = "Salary".into();
    edit.date = t.shift_period(Period::Day, today, -1);
    t.update_movement(i, edit).unwrap();
    assert_eq!(t.days(Period::Day, today)[0].movements.len(), 2);
    let week = t.days(Period::LastDays { days: 2 }, today);
    assert_eq!(week.len(), 2);
    assert_eq!(week[1].movements[0].name, "Salary");

    t.delete_movement(i).unwrap();
    assert_eq!(t.delete_movement(i), Err(BookError::NotFound));
    assert_eq!(t.balance(), 50_000);

    assert_eq!(t.archive_category(0), Err(BookError::LockedCategory));
    t.archive_wallet(bank).unwrap();
    assert_eq!(t.archive_wallet(0), Err(BookError::LastWallet));

    // A new wallet goes last; reordering sticks.
    let card = t.add_wallet("Card".into(), 2, 1, false, -30_000).unwrap();
    let piggy = t.add_wallet("Piggy".into(), 8, 6, true, 20_000).unwrap();
    let totals = t.totals();
    // Bank is archived, and its 50,000 still count.
    assert_eq!(totals.positive.cents, 50_000);
    assert_eq!(totals.debt.cents, -30_000);
    assert_eq!(totals.savings.cents, 20_000);
    assert_eq!(totals.all.cents, 40_000);
    assert!(t.wallets().iter().any(|w| w.index == piggy && w.savings));
    t.archive_wallet(piggy).unwrap();
    let names = |t: &Book| t.wallets().into_iter().map(|w| w.name).collect::<Vec<_>>();
    assert_eq!(names(&t), ["Cash", "Card"]);
    t.reorder_wallets(vec![card, 0]).unwrap();
    assert_eq!(names(&t), ["Card", "Cash"]);
    t.update_wallet(card, "Visa".into(), 2, 1, false).unwrap();
    assert_eq!(names(&t), ["Visa", "Cash"]);

    assert_eq!(t.default_category(MoveKind::Income), Some(0));
    t.set_default_category(MoveKind::Income, 1).unwrap();
    assert_eq!(t.default_category(MoveKind::Income), Some(1));
    assert_eq!(t.default_category(MoveKind::Expense), Some(0));
    assert_eq!(t.default_category(MoveKind::Transfer), None);
    // An archived default falls back to "Other".
    t.set_default_category(MoveKind::Expense, 2).unwrap();
    t.archive_category(2).unwrap();
    assert_eq!(t.default_category(MoveKind::Expense), Some(0));

    assert_eq!(t.week_start(), WeekStart::Monday);
    t.set_week_start(WeekStart::Sunday).unwrap();

    t.set_currency(2).unwrap();
    assert_eq!(t.format_money(-123_000), "-1.230,00 €");
    drop(t);

    // Everything is still there after reopening.
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    assert_eq!(names(&t), ["Visa", "Cash"]);
    assert_eq!(t.currency_index(), 2);
    assert_eq!(t.week_start(), WeekStart::Sunday);
    // Bank 50,000, the card's -30,000 debt and 20,000 in savings.
    assert_eq!(t.balance(), 40_000);
    assert_eq!(t.totals().all.cents, 40_000);
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
#[allow(clippy::too_many_lines)] // One story, told in order.
fn budgets_and_insights() {
    let dir = std::env::temp_dir().join(format!("tally-ffi-budgets-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();

    // Rent 1,000 (Housing), Salary 5,000 income, and a one-off 300 of rent
    // left out of budgets.
    let mut rent = input(MoveKind::Expense, 100_000, today);
    rent.category = Some(2);
    t.add_movement(rent.clone()).unwrap();
    let mut one_off = rent.clone();
    one_off.amount_cents = 30_000;
    one_off.out_of_budget = true;
    let i = t.add_movement(one_off).unwrap();
    assert!(t.movement_input(i).unwrap().out_of_budget);
    let mut pay = input(MoveKind::Income, 500_000, today);
    pay.category = Some(1);
    t.add_movement(pay).unwrap();

    // Rent: 800 a month from now on; Salary: 5,000 expected.
    t.set_plan(
        PlanTarget::Category { index: 2 },
        Period::Month,
        80_000,
        false,
        today,
        false,
    )
    .unwrap();
    t.set_plan(
        PlanTarget::Category { index: 1 },
        Period::Month,
        600_000,
        false,
        today,
        false,
    )
    .unwrap();
    let b = t.budget(today);
    let rent = b.lines.iter().find(|l| l.category == 2).unwrap();
    assert_eq!(rent.used.cents, 100_000);
    assert_eq!(rent.left.cents, -20_000);
    let salary = b.lines.iter().find(|l| l.category == 1).unwrap();
    assert!(salary.income);
    assert_eq!(salary.left.cents, 100_000);
    assert_eq!(b.expenses.planned.cents, 80_000);
    assert_eq!(b.sections.len(), 1);

    // This month only, then back to 800 the next one.
    t.set_plan(
        PlanTarget::Category { index: 2 },
        Period::Month,
        120_000,
        true,
        today,
        true,
    )
    .unwrap();
    assert_eq!(
        t.plan(PlanTarget::Category { index: 2 }, today)
            .unwrap()
            .amount_cents,
        120_000
    );
    let next = t.shift_period(Period::Month, today, 1);
    assert_eq!(
        t.plan(PlanTarget::Category { index: 2 }, next)
            .unwrap()
            .amount_cents,
        80_000
    );
    // What was left this month (200) rolls over? Only the one-off rolls.
    assert_eq!(
        t.budget(next)
            .lines
            .iter()
            .find(|l| l.category == 2)
            .unwrap()
            .carried
            .cents,
        0
    );
    // Zero takes it out from then on.
    t.set_plan(
        PlanTarget::Category { index: 2 },
        Period::Month,
        0,
        false,
        next,
        false,
    )
    .unwrap();
    assert!(t.plan(PlanTarget::Category { index: 2 }, next).is_none());

    // Nothing planned for rent next month: what is spent shows as
    // unplanned. A plan for the whole Housing type covers it instead.
    let mut later = input(MoveKind::Expense, 100_000, next);
    later.category = Some(2);
    t.add_movement(later).unwrap();
    let b = t.budget(next);
    assert_eq!(b.unplanned.cents, 100_000);
    t.set_plan(
        PlanTarget::Group { index: 1 },
        Period::Month,
        150_000,
        false,
        next,
        false,
    )
    .unwrap();
    let b = t.budget(next);
    assert_eq!(b.unplanned.cents, 0);
    let housing = b.sections.iter().find(|s| s.group == 1).unwrap();
    assert!(housing.plan.is_some());
    assert_eq!(housing.sum.used.cents, 100_000);
    // 6,000 of salary expected, 1,500 planned: 4,500 to plan.
    assert_eq!(b.unassigned.cents, 450_000);

    // A type of the user's own, after the app's twelve.
    let pets = t.add_group("Pets".into(), 3).unwrap();
    assert_eq!(pets, 12);
    let vet = t.add_category("Vet".into(), pets, 20).unwrap();
    assert_eq!(
        t.categories()
            .iter()
            .find(|c| c.index == vet)
            .unwrap()
            .group,
        pets
    );
    assert_eq!(t.groups().len(), 13);

    let insights = t.insights(Period::Month, today);
    assert_eq!(insights.spent.cents, 130_000);
    assert_eq!(insights.income.cents, 500_000);
    assert_eq!(insights.by_group[0].group, 1);
    assert_eq!(insights.months.len(), 12);
    // Salary 5,000 less rent 1,000 and the one-off 300.
    assert_eq!(insights.months[11].net_worth_cents, 370_000);
    assert!(insights.days.len() >= 28);
    assert_eq!(insights.top_names, Vec::new());
    t.set_insights_count_out_of_budget(false).unwrap();
    assert_eq!(t.insights(Period::Month, today).spent.cents, 100_000);

    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}
