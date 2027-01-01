//! A whole session through the API Swift uses: first launch, movements,
//! wallets, categories, currency, and reopening.

use tally_ffi::{
    Book, BookError, Day, DefaultCategory, Defaults, MoveKind, MovementInput, Period, PlanTarget,
    RecurringInput, Repeat,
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
        colors: vec![
            0x63_6366, 0xE0_5A5A, 0xF0_A04B, 0xE5_B93C, 0x4F_C785, 0x42_BDB3, 0x5E_9FF0, 0x7B_7FF0,
            0xA9_8CF0, 0xE8_8CC4, 0x8E_8E93, 0xAC_8E68, 0x4C_B8E8, 0x9C_C244,
        ],
        adjustment_name: "Adjustment".into(),
        adjustment_icon: 169,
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
#[allow(clippy::too_many_lines)] // One story, told in order.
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

    assert_eq!(t.delete_category(0, 1), Err(BookError::LockedCategory));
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
    // Archived wallets come back in the place they had.
    let archived = |t: &Book| {
        t.archived_wallets()
            .into_iter()
            .map(|w| w.name)
            .collect::<Vec<_>>()
    };
    assert_eq!(archived(&t), ["Bank", "Piggy"]);
    t.unarchive_wallet(piggy).unwrap();
    assert_eq!(names(&t), ["Visa", "Cash", "Piggy"]);
    assert_eq!(archived(&t), ["Bank"]);
    t.archive_wallet(piggy).unwrap();
    assert_eq!(t.unarchive_wallet(99), Err(BookError::NotFound));

    assert_eq!(t.default_category(MoveKind::Income), Some(0));
    t.set_default_category(MoveKind::Income, 1).unwrap();
    assert_eq!(t.default_category(MoveKind::Income), Some(1));
    assert_eq!(t.default_category(MoveKind::Expense), Some(0));
    assert_eq!(t.default_category(MoveKind::Transfer), None);
    // A deleted category hands its movements and defaults to another.
    t.set_default_category(MoveKind::Expense, 2).unwrap();
    let mut rent = input(MoveKind::Expense, 9_000, today);
    rent.category = Some(2);
    rent.from = card;
    let rent = t.add_movement(rent).unwrap();
    assert_eq!(t.category_movements(2), 1);
    assert_eq!(t.delete_category(2, 2), Err(BookError::NotFound));
    assert_eq!(t.delete_category(2, 99), Err(BookError::NotFound));
    t.delete_category(2, 1).unwrap();
    assert_eq!(t.default_category(MoveKind::Expense), Some(1));
    assert_eq!(t.movement_input(rent).unwrap().category, Some(1));
    assert_eq!(t.category_movements(2), 0);
    assert!(t.categories().iter().all(|c| c.index != 2));
    assert_eq!(t.delete_category(2, 1), Err(BookError::NotFound));
    t.delete_movement(rent).unwrap();

    assert_eq!(t.default_wallet(MoveKind::Expense), 0);
    t.set_default_wallet(MoveKind::Income, card).unwrap();
    assert_eq!(t.default_wallet(MoveKind::Income), card);
    assert!(t.set_default_wallet(MoveKind::Expense, 99).is_err());
    // Transfers leave the expenses' wallet until one is picked for them.
    assert_eq!(t.default_wallet(MoveKind::Transfer), 0);
    assert_eq!(t.default_transfer_to(), None);
    t.set_default_wallet(MoveKind::Transfer, card).unwrap();
    t.set_default_transfer_to(0).unwrap();
    assert_eq!(t.default_wallet(MoveKind::Transfer), card);
    assert_eq!(t.default_wallet(MoveKind::Expense), 0);
    assert_eq!(t.default_transfer_to(), Some(0));

    t.set_currency(2).unwrap();
    assert_eq!(t.format_money(-123_000), "-1.230,00 €");
    drop(t);

    // Everything is still there after reopening.
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    assert_eq!(names(&t), ["Visa", "Cash"]);
    assert_eq!(t.currency_index(), 2);
    assert_eq!(t.default_wallet(MoveKind::Income), card);
    // Bank 50,000, the card's -30,000 debt and 20,000 in savings.
    assert_eq!(t.balance(), 40_000);
    assert_eq!(t.totals().all.cents, 40_000);

    // Deleting an archived wallet takes its movements but not its
    // transfers: Cash keeps the 10,000 Bank sent, and Bank leaves the totals.
    assert_eq!(t.delete_wallet(0), Err(BookError::NotFound));
    assert_eq!(t.wallet_movements(bank), 1);
    t.delete_wallet(bank).unwrap();
    assert_eq!(t.wallet_movements(bank), 0);
    assert!(t.archived_wallets().iter().all(|w| w.index != bank));
    assert_eq!(
        t.wallets()
            .iter()
            .find(|w| w.index == 0)
            .unwrap()
            .balance_cents,
        10_000
    );
    assert_eq!(t.totals().all.cents, 0);
    assert_eq!(t.balance(), 0);
    // The transfer still shows Bank. Editing it keeps Bank where it was,
    // but no movement can take it anywhere else.
    let (index, transfer) = t
        .days(Period::All, today)
        .into_iter()
        .flat_map(|d| d.movements)
        .find(|m| m.kind == MoveKind::Transfer)
        .map(|m| (m.index, m.from))
        .unwrap();
    assert!(transfer.deleted && transfer.name == "Bank");
    let mut edit = t.movement_input(index).unwrap();
    edit.amount_cents = 5_000;
    t.update_movement(index, edit.clone()).unwrap();
    edit.from = 0;
    edit.to = Some(bank);
    assert_eq!(t.update_movement(index, edit), Err(BookError::NotFound));
    let mut spend = input(MoveKind::Expense, 100, today);
    spend.from = bank;
    assert_eq!(t.add_movement(spend), Err(BookError::NotFound));
    assert_eq!(t.delete_wallet(bank), Err(BookError::NotFound));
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

#[test]
fn savings_in_the_budget() {
    let dir = std::env::temp_dir().join(format!("tally-ffi-savings-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();

    // A savings wallet that starts with 10,000 (not counted anywhere).
    let fund = t.add_wallet("Fund".into(), 0, 0, true, 1_000_000).unwrap();
    let saving = t.add_category("Saving".into(), 11, 0).unwrap();
    let interest = t.add_category("Interest".into(), 10, 0).unwrap();

    // 2,000 moved from cash, 10 of interest, and 50 of rent, unplanned.
    let mut moved = input(MoveKind::Transfer, 200_000, today);
    moved.to = Some(fund);
    t.add_movement(moved).unwrap();
    let mut earned = input(MoveKind::Income, 1_000, today);
    earned.category = Some(interest);
    earned.from = fund;
    t.add_movement(earned).unwrap();
    let mut rent = input(MoveKind::Expense, 5_000, today);
    rent.category = Some(2);
    t.add_movement(rent).unwrap();

    t.set_plan(
        PlanTarget::Category { index: saving },
        Period::Month,
        300_000,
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
    let saved = b.lines.iter().find(|l| l.category == saving).unwrap();
    assert_eq!(saved.used.cents, 201_000);
    // Its list: the transfer and the interest, not the rent.
    let listed = t.budget_movements(saved.clone());
    assert_eq!(listed.iter().map(|d| d.movements.len()).sum::<usize>(), 2);
    // Spent: the saving and the unplanned rent; received: the interest,
    // though only salary is planned.
    assert_eq!(b.unplanned.cents, 5_000);
    assert_eq!(b.expenses.used.cents, 206_000);
    assert_eq!(b.expenses.planned.cents, 300_000);
    assert_eq!(b.income.used.cents, 1_000);
    assert_eq!(b.income.planned.cents, 600_000);
    // The interest is listed too, as income nobody expected.
    assert_eq!(b.unplanned_income.len(), 1);
    assert_eq!(b.unplanned_income[0].category, interest);
    assert_eq!(b.unplanned_income[0].spent.cents, 1_000);

    let i = t.insights(Period::Month, today);
    assert_eq!(i.saved.cents, 201_000);
    assert_eq!(i.income.cents, 1_000);
    assert_eq!(i.spent.cents, 5_000);

    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

/// Every Insights card on a known month, June 2025: Netflix 199 on the 15th
/// of every month from January, the supermarket 400 in May and 300 + 500 in
/// June, salary 5,000 in May and June, and a transfer that never counts.
#[test]
fn insights_add_up() {
    let dir = std::env::temp_dir().join(format!("tally-ffi-insights-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let day = |month, day| Day {
        year: 2025,
        month,
        day,
    };
    let spend = |name: &str, cents, date| {
        let mut m = input(MoveKind::Expense, cents, date);
        m.name = name.into();
        m.category = Some(2);
        t.add_movement(m).unwrap();
    };
    for month in 1..=6 {
        // The same name, whatever its case and spaces.
        spend(
            if month == 3 { " netflix " } else { "Netflix" },
            19_900,
            day(month, 15),
        );
    }
    spend("Super", 40_000, day(5, 5));
    spend("Super", 30_000, day(6, 10));
    spend("Super", 50_000, day(6, 20));
    for month in [5, 6] {
        let mut pay = input(MoveKind::Income, 500_000, day(month, 1));
        pay.category = Some(1);
        t.add_movement(pay).unwrap();
    }
    let savings = t.add_wallet("Fund".into(), 0, 0, true, 0).unwrap();
    let mut moved = input(MoveKind::Transfer, 100_000, day(6, 2));
    moved.to = Some(savings);
    t.add_movement(moved).unwrap();

    let i = t.insights(Period::Month, day(6, 15));
    assert_eq!(i.spent.cents, 99_900);
    assert_eq!(i.income.cents, 500_000);
    assert_eq!(i.saved.cents, 100_000);
    assert_eq!(i.by_group.len(), 1);
    assert_eq!(i.by_group[0].spent.cents, 99_900);
    assert_eq!(i.by_category[0].category, Some(2));
    // A month that is over: no pace.
    assert_eq!(i.projected, None);
    assert_eq!((i.days_elapsed, i.days_total), (30, 30));

    // Against May: 199 + 400.
    assert_eq!(i.changes.len(), 1);
    assert_eq!(
        (i.changes[0].now_cents, i.changes[0].before_cents),
        (99_900, 59_900)
    );
    assert_eq!(i.spent_before.map(|m| m.cents), Some(59_900));
    assert_eq!(i.income_before.map(|m| m.cents), Some(500_000));
    assert_eq!(t.insights(Period::All, day(6, 15)).spent_before, None);

    // June 2025 starts on a Sunday: five Sundays and Mondays, four of the
    // rest. Tuesday the 10th, Sunday the 15th, Friday the 20th.
    let week: Vec<(u8, i64, i64)> = i
        .by_weekday
        .iter()
        .map(|w| (w.weekday, w.total.cents, w.average.cents))
        .collect();
    assert_eq!(
        week,
        [
            (1, 0, 0),
            (2, 30_000, 7_500),
            (3, 0, 0),
            (4, 0, 0),
            (5, 50_000, 12_500),
            (6, 0, 0),
            (7, 19_900, 3_980)
        ]
    );

    let names: Vec<(&str, i64, u32)> = i
        .top_names
        .iter()
        .map(|n| (n.name.as_str(), n.spent.cents, n.count))
        .collect();
    assert_eq!(names, [("Super", 80_000, 2), ("Netflix", 19_900, 1)]);

    assert_eq!(i.subscriptions.len(), 1);
    let s = &i.subscriptions[0];
    assert_eq!(s.name.to_lowercase(), "netflix");
    assert_eq!(
        (s.amount.cents, s.months, s.yearly.cents),
        (19_900, 6, 238_800)
    );

    assert_eq!(i.days.len(), 30);
    let on = |d: u32| i.days[d as usize - 1].cents;
    assert_eq!((on(10), on(15), on(20), on(1)), (30_000, 19_900, 50_000, 0));

    assert_eq!(i.months.len(), 12);
    let june = i.months[11];
    let may = i.months[10];
    assert_eq!((june.year, june.month), (2025, 6));
    assert_eq!((june.income_cents, june.expense_cents), (500_000, 99_900));
    assert_eq!((may.income_cents, may.expense_cents), (500_000, 59_900));
    // 10,000 in, six Netflix and 1,200 at the supermarket out.
    assert_eq!(june.net_worth_cents, 1_000_000 - 6 * 19_900 - 120_000);
    assert_eq!(i.months[0].net_worth_cents, 0);

    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn colors_in_use_stay() {
    let dir = std::env::temp_dir().join(format!("tally-colors-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    // The defaults, in order; Cash uses 4, and types use theirs.
    let colors = t.colors();
    assert_eq!(colors.len(), 14);
    assert_eq!(colors[1].rgb, 0xE0_5A5A);
    assert!(colors[4].uses > 0);
    assert_eq!(t.delete_color(4), Err(BookError::ColorInUse));

    // A new one, changed, used as the accent, then free and deleted.
    let mine = t.add_color(0x12_3456).unwrap();
    assert_eq!(mine, 14);
    t.update_color(mine, 0x65_4321).unwrap();
    t.set_accent(mine + 1).unwrap();
    assert_eq!(t.delete_color(mine), Err(BookError::ColorInUse));
    t.set_accent(0).unwrap();
    t.delete_color(mine).unwrap();
    assert!(t.colors().iter().all(|c| c.index != mine));
    assert_eq!(t.update_color(mine, 0), Err(BookError::NotFound));
    // Its position is not used again.
    assert_eq!(t.add_color(0xFF_FFFF).unwrap(), 15);

    // A color only an archived wallet uses is still in use.
    let w = t.add_wallet("Old".into(), 1, 15, false, 0).unwrap();
    t.archive_wallet(w).unwrap();
    assert_eq!(t.delete_color(15), Err(BookError::ColorInUse));
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

/// Rent on the 31st since October 2026: one movement per month up to
/// today, each on its own day (the month's last when it has no 31st), each
/// with its own name; then edited, notified and stopped.
#[test]
#[allow(clippy::too_many_lines)] // One story, told in order.
fn repeating_movements() {
    let dir = std::env::temp_dir().join(format!("tally-recurring-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();
    let october = Day {
        year: 2026,
        month: 10,
        day: 1,
    };

    let mut rent = input(MoveKind::Expense, 500_000, october);
    rent.name = "Rent".into();
    rent.category = Some(2);
    let plan = RecurringInput {
        movement: rent,
        repeats: Repeat::Months { every: 1, day: 31 },
        until: None,
        notify: false,
        hour: 9,
        minute: 0,
    };
    let mut bad = plan.clone();
    bad.movement.amount_cents = 0;
    assert_eq!(t.add_recurring(bad), Err(BookError::InvalidAmount));
    let i = t.add_recurring(plan.clone()).unwrap();

    // Oct 31, Nov 30, and every month's last day up to today.
    let made: Vec<_> = t
        .days(Period::All, today)
        .into_iter()
        .flat_map(|d| d.movements)
        .collect();
    assert!(made.len() >= 2);
    assert!(
        made.iter()
            .all(|m| m.recurring == Some(i) && m.name == "Rent")
    );
    let first = made.last().unwrap();
    assert_eq!((first.date.month, first.date.day), (10, 31));
    assert_eq!(
        (
            made[made.len() - 2].date.month,
            made[made.len() - 2].date.day
        ),
        (11, 30)
    );
    assert_eq!(t.balance(), -500_000 * i64::try_from(made.len()).unwrap());
    // Nothing more is due until its next day.
    assert_eq!(t.catch_up().unwrap(), 0);

    let listed = t.recurring();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].repeats, Repeat::Months { every: 1, day: 31 });
    assert_eq!(listed[0].movement.name, "Rent");
    let next = listed[0].movement.date;
    assert!((next.year, next.month, next.day) > (today.year, today.month, today.day));

    // Renaming one made movement leaves the others and the schedule.
    let mut one = t.movement_input(first.index).unwrap();
    one.name = "October rent".into();
    t.update_movement(first.index, one).unwrap();
    assert_eq!(t.recurring_input(i).unwrap().movement.name, "Rent");
    let again = t.days(Period::All, today);
    let renamed = again
        .iter()
        .flat_map(|d| &d.movements)
        .filter(|m| m.name == "Rent")
        .count();
    assert_eq!(renamed, made.len() - 1);
    assert!(
        again
            .iter()
            .flat_map(|d| &d.movements)
            .all(|m| m.recurring == Some(i))
    );

    // Notified at 8:15; then the amount changes from its next day on.
    t.set_recurring_notify(i, true, 8, 15).unwrap();
    let up = t.upcoming(3);
    assert_eq!(up.len(), 3);
    assert_eq!(
        (up[0].recurring, up[0].date, up[0].hour, up[0].minute),
        (i, next, 8, 15)
    );
    let mut edit = t.recurring_input(i).unwrap();
    assert!(edit.notify);
    edit.movement.amount_cents = 550_000;
    t.update_recurring(i, edit).unwrap();
    assert_eq!(t.recurring()[0].movement.amount_cents, 550_000);
    assert_eq!(t.recurring()[0].movement.date, next);

    // Stopped: gone from the list and from the notifications; its
    // movements stay.
    assert_eq!(t.made_by(first.index), Some(i));
    t.stop_recurring(i).unwrap();
    assert_eq!(t.made_by(first.index), None);
    assert_eq!(t.recurring(), Vec::new());
    assert_eq!(t.upcoming(10), Vec::new());
    assert_eq!(
        t.days(Period::All, today)
            .iter()
            .map(|d| d.movements.len())
            .sum::<usize>(),
        made.len()
    );

    // One that ends before it falls again stops by itself.
    let mut weekly = plan;
    weekly.movement.date = today;
    weekly.repeats = Repeat::Weeks {
        every: 1,
        weekday: 0,
    };
    weekly.until = Some(today);
    let w = t.add_recurring(weekly).unwrap();
    assert_eq!(t.recurring(), Vec::new());
    let on_today = t.days(Period::Day, today)[0]
        .movements
        .iter()
        .filter(|m| m.recurring == Some(w))
        .count();
    assert_eq!(on_today, 1);

    // Everything is in the backup.
    let saved = t.backup().unwrap();
    t.restore(saved).unwrap();
    assert_eq!(t.recurring_input(i).unwrap().movement.amount_cents, 550_000);
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

/// 100 a day from tomorrow, and a stopped one that never counts: the rest of
/// the month adds 100 for each day left, the next one 100 for each of its
/// days, and a month that is over has none to come.
#[test]
fn coming_this_month() {
    let dir = std::env::temp_dir().join(format!("tally-coming-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();
    let tomorrow = t.shift_period(Period::Day, today, 1);
    t.add_movement(input(MoveKind::Income, 50_000, today))
        .unwrap();

    let daily = |kind, date| RecurringInput {
        movement: input(kind, 10_000, date),
        repeats: Repeat::Days { every: 1 },
        until: None,
        notify: false,
        hour: 9,
        minute: 0,
    };
    t.add_recurring(daily(MoveKind::Income, tomorrow)).unwrap();
    let stopped = t.add_recurring(daily(MoveKind::Expense, tomorrow)).unwrap();
    t.stop_recurring(stopped).unwrap();

    let c = t.coming(today).unwrap();
    assert_eq!(c.first, today);
    let last = t.period_range(Period::Month, today).unwrap()[1];
    assert_eq!(c.last, last);
    let left = i64::from(last.day - today.day);
    assert_eq!(c.movements.len(), usize::try_from(left).unwrap());
    assert!(c.movements.iter().all(|m| m.amount_cents == 10_000));
    if let Some(m) = c.movements.first() {
        assert_eq!(m.date, tomorrow);
    }
    assert_eq!(c.balance.cents, 50_000);
    assert_eq!(c.expected.cents, 50_000 + 10_000 * left);

    let next = t.shift_period(Period::Month, today, 1);
    let days = t.period_range(Period::Month, next).unwrap();
    let n = t.coming(next).unwrap();
    assert_eq!((n.first, n.last), (days[0], days[1]));
    assert_eq!(n.balance, c.expected);
    assert_eq!(n.movements.len(), usize::try_from(days[1].day).unwrap());
    assert_eq!(n.movements[0].date, days[0]);
    assert_eq!(
        n.expected.cents,
        n.balance.cents + 10_000 * i64::from(days[1].day)
    );
    assert!(t.coming(t.shift_period(Period::Month, today, -1)).is_none());
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn balance_adjustments() {
    let dir = std::env::temp_dir().join(format!("tally-adjust-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();
    let fund = t.add_wallet("Fund".into(), 7, 4, true, 38_200).unwrap();

    // 382 grew to 428: 46 of income in "Adjustment", of type Other.
    let up = t.adjust_wallet(fund, 42_800).unwrap().unwrap();
    assert_eq!(
        t.wallets()
            .iter()
            .find(|w| w.index == fund)
            .unwrap()
            .balance_cents,
        42_800
    );
    let m = t.movement_input(up).unwrap();
    assert_eq!(
        (m.kind, m.amount_cents, m.out_of_budget),
        (MoveKind::Income, 4_600, false)
    );
    let adjustment = m.category.unwrap();
    let c = t
        .categories()
        .into_iter()
        .find(|c| c.index == adjustment)
        .unwrap();
    assert_eq!((c.name.as_str(), c.group, c.icon), ("Adjustment", 0, 169));
    assert_eq!(t.adjust_wallet(fund, 42_800).unwrap(), None);

    // Down: an expense, in the same category, out of budgets if asked.
    t.set_adjustments_out_of_budget(true).unwrap();
    assert!(t.adjustments_out_of_budget());
    let down = t.adjust_wallet(fund, 40_000).unwrap().unwrap();
    let m = t.movement_input(down).unwrap();
    assert_eq!(
        (m.kind, m.amount_cents, m.out_of_budget),
        (MoveKind::Expense, 2_800, true)
    );
    assert_eq!(m.category, Some(adjustment));
    assert_eq!(t.days(Period::Day, today)[0].total_cents, 4_600 - 2_800);

    // Deleted, its movements go to "Other" and it is made again.
    t.delete_category(adjustment, 0).unwrap();
    assert_eq!(t.movement_input(down).unwrap().category, Some(0));
    let again = t.adjust_wallet(fund, 41_000).unwrap().unwrap();
    assert_ne!(t.movement_input(again).unwrap().category, Some(adjustment));
    assert_ne!(t.movement_input(again).unwrap().category, Some(0));
    assert_eq!(t.adjust_wallet(99, 0), Err(BookError::NotFound));
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn backup_and_restore() {
    let dir = std::env::temp_dir().join(format!("tally-backup-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let today = t.today();
    t.add_movement(input(MoveKind::Expense, 1_500, today))
        .unwrap();
    t.set_currency(2).unwrap();
    t.set_locked(true).unwrap();
    let saved = t.backup().unwrap();

    // Changes after the backup go away with the restore.
    t.add_movement(input(MoveKind::Income, 9_000, today))
        .unwrap();
    t.add_wallet("Visa".into(), 1, 2, false, 0).unwrap();
    t.set_currency(0).unwrap();
    t.set_locked(false).unwrap();

    // Anything else is refused and changes nothing.
    assert_eq!(t.restore(b"nope".to_vec()), Err(BookError::InvalidBackup));
    let mut cut = saved.clone();
    cut.pop();
    assert_eq!(t.restore(cut), Err(BookError::InvalidBackup));
    assert_eq!(t.wallets().len(), 2);

    t.restore(saved).unwrap();
    assert_eq!(t.balance(), -1_500);
    assert_eq!(t.wallets().len(), 1);
    assert_eq!(t.currency_index(), 2);
    assert!(t.locked());
    // And it is what is on disk.
    drop(t);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    assert_eq!(t.balance(), -1_500);
    assert!(!dir.join("restoring").exists());
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn categories_archived_before_are_deleted_on_opening() {
    let dir = std::env::temp_dir().join(format!("tally-ffi-archived-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    let mut rent = input(MoveKind::Expense, 500, t.today());
    rent.category = Some(2);
    let rent = t.add_movement(rent).unwrap();
    drop(t);
    // As an older version left it: archived, with its movement.
    let mut c = tally_core::Catalog::categories(dir.join("categories.tly")).unwrap();
    c.archive(2).unwrap();
    drop(c);
    let t = Book::open(dir.to_string_lossy().into_owned(), defaults()).unwrap();
    assert!(t.categories().iter().all(|c| c.index != 2));
    assert_eq!(t.movement_input(rent).unwrap().category, Some(0));
    drop(t);
    std::fs::remove_dir_all(&dir).unwrap();
}
