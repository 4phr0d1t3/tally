// Hide the console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::cell::RefCell;
use std::cmp::Reverse;
use std::error::Error;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::{SystemTime, UNIX_EPOCH};

use chrono::{Datelike, Days, Local, Months, NaiveDate, TimeZone};
use slint::{ComponentHandle, Model, ModelRc, VecModel};
use tally_core::money::{CURRENCIES, Currency, typed_cents};
use tally_core::record::{NO_ACCOUNT, NO_CATEGORY, NO_NOTE};
use tally_core::{
    Catalog, Group, Item, Kind, Ledger, Names, Record, Settings, catalog, cut, names,
};

slint::include_modules!();

/// `Icons.transfer` in the UI.
const TRANSFER_ICON: i32 = 35;

/// Longest "last N days" period: about ten years.
const DAYS_MAX: u32 = 3650;

/// How much of the ledger the movements list shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Period {
    Day,
    Week,
    Month,
    Year,
    LastDays(u32),
    All,
}

impl Period {
    /// From the UI's `period-kind`.
    fn from_kind(kind: i32, days: u32) -> Self {
        match kind {
            0 => Self::Day,
            1 => Self::Week,
            3 => Self::Year,
            4 => Self::LastDays(days),
            5 => Self::All,
            _ => Self::Month,
        }
    }

    fn kind(self) -> i32 {
        match self {
            Self::Day => 0,
            Self::Week => 1,
            Self::Month => 2,
            Self::Year => 3,
            Self::LastDays(_) => 4,
            Self::All => 5,
        }
    }
}

/// The period around `anchor` that the movements list shows. For
/// [`Period::LastDays`] the anchor is the last day.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct View {
    period: Period,
    anchor: NaiveDate,
}

impl View {
    /// First and last day, or `None` for everything.
    fn range(self) -> Option<(NaiveDate, NaiveDate)> {
        let a = self.anchor;
        Some(match self.period {
            Period::Day => (a, a),
            Period::Week => {
                let monday = a - Days::new(a.weekday().num_days_from_monday().into());
                (monday, monday + Days::new(6))
            }
            Period::Month => {
                let first = first_of_month(a);
                (first, (first + Months::new(1)).pred_opt()?)
            }
            Period::Year => (
                NaiveDate::from_ymd_opt(a.year(), 1, 1)?,
                NaiveDate::from_ymd_opt(a.year(), 12, 31)?,
            ),
            Period::LastDays(n) => (
                a.checked_sub_days(Days::new(n.saturating_sub(1).into()))?,
                a,
            ),
            Period::All => return None,
        })
    }

    fn contains(self, date: NaiveDate) -> bool {
        self.range()
            .is_none_or(|(first, last)| first <= date && date <= last)
    }

    /// The period `delta` periods before (negative) or after this one.
    fn shift(self, delta: i32) -> Option<Self> {
        let n = delta.unsigned_abs();
        let days = |per: u32| {
            let d = Days::new(u64::from(per) * u64::from(n));
            if delta < 0 {
                self.anchor.checked_sub_days(d)
            } else {
                self.anchor.checked_add_days(d)
            }
        };
        let months = |per: u32| {
            let m = Months::new(per.checked_mul(n)?);
            if delta < 0 {
                self.anchor.checked_sub_months(m)
            } else {
                self.anchor.checked_add_months(m)
            }
        };
        let anchor = match self.period {
            Period::Day => days(1),
            Period::Week => days(7),
            Period::Month => months(1),
            Period::Year => months(12),
            Period::LastDays(k) => days(k),
            Period::All => None,
        }?;
        Some(Self { anchor, ..self })
    }
}

struct App {
    ledger: Ledger,
    wallets: Catalog,
    categories: Catalog,
    /// How each category group looks, in `Group::ALL` order.
    groups: Catalog,
    names: Names,
    settings: Settings,
    /// Index behind each row of the UI lists, in the same order.
    wallet_rows: Vec<u16>,
    expense_rows: Vec<u16>,
    income_rows: Vec<u16>,
    category_rows: Vec<u16>,
    /// What the movements list shows.
    view: View,
}

/// The models the UI shows, kept alive so their rows can be replaced.
struct Models {
    entries: Rc<VecModel<Entry>>,
    wallets: Rc<VecModel<WalletRow>>,
    expense_categories: Rc<VecModel<Choice>>,
    income_categories: Rc<VecModel<Choice>>,
    expense_sections: Rc<VecModel<ChoiceSection>>,
    income_sections: Rc<VecModel<ChoiceSection>>,
    categories: Rc<VecModel<CategoryRow>>,
}

fn main() -> Result<(), Box<dyn Error>> {
    let dir = data_dir();
    std::fs::create_dir_all(&dir)?;
    let ui = AppWindow::new()?;
    let t = ui.global::<Tally>();

    let ledger = Ledger::open(dir.join("ledger.tly"))?;
    let (wallets, categories) = open_catalogs(&dir, &ui)?;
    let group_defaults: Vec<Item> = ui
        .get_default_group_colors()
        .iter()
        .map(|color| Item::new("").with_look(0, byte(color)))
        .collect();
    let groups = Catalog::groups(dir.join("groups.tly"), &group_defaults)?;
    let names = Names::open(dir.join("names.tly"))?;
    let settings = Settings::open(dir.join("settings.tly"))?;

    let models = Rc::new(Models {
        entries: Rc::new(VecModel::default()),
        wallets: Rc::new(VecModel::default()),
        expense_categories: Rc::new(VecModel::default()),
        income_categories: Rc::new(VecModel::default()),
        expense_sections: Rc::new(VecModel::default()),
        income_sections: Rc::new(VecModel::default()),
        categories: Rc::new(VecModel::default()),
    });
    t.set_entries(ModelRc::from(models.entries.clone()));
    t.set_wallets(ModelRc::from(models.wallets.clone()));
    t.set_expense_categories(ModelRc::from(models.expense_categories.clone()));
    t.set_income_categories(ModelRc::from(models.income_categories.clone()));
    t.set_expense_sections(ModelRc::from(models.expense_sections.clone()));
    t.set_income_sections(ModelRc::from(models.income_sections.clone()));
    t.set_categories(ModelRc::from(models.categories.clone()));

    // Text fields stop at what the files can store.
    t.set_name_max(byte_limit(names::NAME_MAX));
    t.set_item_max(byte_limit(catalog::NAME_MAX));
    t.on_cut(|text, max| cut(&text, usize::try_from(max).unwrap_or(0)).into());
    t.set_today(to_date(today()));
    t.set_date_input(to_date(today()));
    t.on_day_of(|date| day(from_date(&date).unwrap_or_else(today), today()));
    let ui_weak = ui.as_weak();
    t.on_shift_date(move |delta| {
        if let Some(ui) = ui_weak.upgrade() {
            shift_date(&ui, delta);
        }
    });

    let app = Rc::new(RefCell::new(App {
        ledger,
        wallets,
        categories,
        groups,
        names,
        settings,
        wallet_rows: Vec::new(),
        expense_rows: Vec::new(),
        income_rows: Vec::new(),
        category_rows: Vec::new(),
        view: View {
            period: Period::Month,
            anchor: today(),
        },
    }));
    rebuild_entries(&app.borrow(), &models);
    refresh(&mut app.borrow_mut(), &ui, &models);

    t.on_add_movement(handler(&ui, &app, &models, add_movement));
    t.on_delete_movement(handler(&ui, &app, &models, delete_movement));
    t.on_save_wallet(handler(&ui, &app, &models, save_wallet));
    t.on_archive_wallet(handler(&ui, &app, &models, archive_wallet));
    t.on_save_category(handler(&ui, &app, &models, save_category));
    t.on_archive_category(handler(&ui, &app, &models, archive_category));
    t.on_save_group(handler(&ui, &app, &models, save_group));
    t.on_set_period(handler(&ui, &app, &models, set_period));
    t.on_set_currency(handler(&ui, &app, &models, set_currency));
    t.on_negate(|text| negate(&text).into());
    let app_rc = app.clone();
    t.on_retype(move |text| retype(&text, app_rc.borrow().settings.currency()).into());

    let (ui_weak, app_rc) = (ui.as_weak(), app.clone());
    t.on_edit_movement(move |index| {
        let Some(ui) = ui_weak.upgrade() else { return };
        edit_movement(&app_rc.borrow(), &ui, index);
    });

    let (ui_weak, app_rc, m) = (ui.as_weak(), app.clone(), models.clone());
    t.on_shift_period(move |delta| {
        let Some(ui) = ui_weak.upgrade() else { return };
        let mut app = app_rc.borrow_mut();
        if let Some(view) = app.view.shift(delta) {
            app.view = view;
            rebuild_entries(&app, &m);
            refresh(&mut app, &ui, &m);
        }
    });

    ui.run()?;
    Ok(())
}

/// Opens the wallets and categories, creating the defaults on first launch.
fn open_catalogs(dir: &Path, ui: &AppWindow) -> std::io::Result<(Catalog, Catalog)> {
    let mut wallets = Catalog::wallets(dir.join("wallets.tly"))?;
    let default_wallet = Item::new(&ui.get_default_wallet_name()).with_look(
        byte(ui.get_default_wallet_icon()),
        byte(ui.get_default_wallet_color()),
    );
    // Movements made before wallets existed point to wallet 0.
    if wallets.all().is_empty() {
        wallets.add(default_wallet.clone())?;
    }
    // Movements made before categories existed point to category 0, "Other".
    let mut categories = Catalog::categories(dir.join("categories.tly"))?;
    let defaults: Vec<Item> = ui
        .get_default_categories()
        .iter()
        .map(|c| {
            Item::new(&c.name)
                .with_group(group(c.group))
                .with_look(byte(c.icon), 0)
        })
        .collect();
    if categories.all().is_empty() {
        categories.add_all(&defaults)?;
    }
    give_default_icons(&mut wallets, &[default_wallet])?;
    give_default_icons(&mut categories, &defaults)?;
    Ok((wallets, categories))
}

/// Moves the movement form's date by `delta` days.
fn shift_date(ui: &AppWindow, delta: i32) {
    let t = ui.global::<Tally>();
    let date = from_date(&t.get_date_input()).unwrap_or_else(today);
    let days = Days::new(u64::from(delta.unsigned_abs()));
    let moved = if delta < 0 {
        date.checked_sub_days(days)
    } else {
        date.checked_add_days(days)
    };
    if let Some(d) = moved {
        t.set_date_input(to_date(d));
    }
}

type Action = fn(&mut App, &AppWindow, &Models) -> Problem;

/// A UI callback that runs `action` and shows the problem it returns.
fn handler(
    ui: &AppWindow,
    app: &Rc<RefCell<App>>,
    m: &Rc<Models>,
    action: Action,
) -> impl Fn() + 'static {
    let (ui_weak, app, m) = (ui.as_weak(), app.clone(), m.clone());
    move || {
        let Some(ui) = ui_weak.upgrade() else { return };
        let problem = action(&mut app.borrow_mut(), &ui, &m);
        ui.global::<Tally>().set_problem(problem);
    }
}

/// Adds a movement, or saves the one being edited.
fn add_movement(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let editing = usize::try_from(t.get_editing_movement())
        .ok()
        .and_then(|i| Some((i, *app.ledger.records().get(i)?)));
    let old = editing.map(|(_, r)| r);

    let cents = typed_cents(&t.get_amount_input());
    if cents <= 0 {
        return Problem::Amount;
    }
    // A picker with no row selected means the movement's wallet or category
    // is archived: it keeps it.
    let Some(from) = row_index(&app.wallet_rows, t.get_from_index()).or(old.map(|r| r.account))
    else {
        return Problem::Amount;
    };

    let kind = match t.get_kind() {
        MoveKind::Expense => Kind::Expense,
        MoveKind::Income => Kind::Income,
        MoveKind::Transfer => Kind::Transfer,
    };
    // An edited movement keeps its name slot, and its exact time unless its
    // day changes.
    let date = from_date(&t.get_date_input()).unwrap_or_else(today);
    let timestamp = match old {
        Some(r) if local_date(r.timestamp) == date => r.timestamp,
        _ => timestamp_on(date),
    };
    let mut record = match old {
        Some(r) => Record {
            amount_cents: cents,
            kind,
            to_account: NO_ACCOUNT,
            ..r
        },
        None => Record::new(timestamp, cents, kind),
    };
    record.timestamp = timestamp;
    record.account = from;
    record.category = match kind {
        Kind::Transfer => NO_CATEGORY,
        Kind::Expense | Kind::Income => {
            let rows = if kind == Kind::Income {
                &app.income_rows
            } else {
                &app.expense_rows
            };
            row_index(rows, t.get_category_index())
                .or(old.map(|r| r.category))
                .unwrap_or(0)
        }
    };
    if kind == Kind::Transfer {
        let old_to = old
            .filter(|r| r.kind == Kind::Transfer)
            .map(|r| r.to_account);
        match row_index(&app.wallet_rows, t.get_to_index()).or(old_to) {
            Some(to) if to != from => record.to_account = to,
            _ => return Problem::SameWallet,
        }
    }

    let at = editing.map(|(i, _)| i);
    let problem = save(app, ui, m, record, t.get_name_input().trim(), at);
    if problem == Problem::None {
        clear_movement_form(ui);
    }
    problem
}

/// Fills the movement form with the movement at ledger position `index`.
fn edit_movement(app: &App, ui: &AppWindow, index: i32) {
    let t = ui.global::<Tally>();
    let Some(r) = usize::try_from(index)
        .ok()
        .and_then(|i| app.ledger.records().get(i))
    else {
        return;
    };
    // -1 (no row) when the wallet or category is archived.
    let row_of = |rows: &[u16], value: u16| {
        rows.iter()
            .position(|&v| v == value)
            .and_then(|p| i32::try_from(p).ok())
            .unwrap_or(-1)
    };
    let categories = if r.kind == Kind::Income {
        &app.income_rows
    } else {
        &app.expense_rows
    };

    t.set_editing_movement(index);
    t.set_kind(move_kind(r.kind));
    t.set_amount_input(app.settings.currency().number(r.amount_cents).into());
    t.set_date_input(to_date(local_date(r.timestamp)));
    t.set_name_input(app.names.get(r.note).unwrap_or("").into());
    t.set_category_index(row_of(categories, r.category));
    t.set_from_index(row_of(&app.wallet_rows, r.account));
    t.set_to_index(if r.kind == Kind::Transfer {
        row_of(&app.wallet_rows, r.to_account)
    } else {
        0
    });
}

fn delete_movement(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let Ok(index) = usize::try_from(t.get_editing_movement()) else {
        return Problem::None;
    };
    if let Err(e) = app.ledger.remove(index) {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    rebuild_entries(app, m);
    clear_movement_form(ui);
    refresh(app, ui, m);
    Problem::None
}

fn clear_movement_form(ui: &AppWindow) {
    let t = ui.global::<Tally>();
    t.set_editing_movement(-1);
    t.set_amount_input("".into());
    t.set_name_input("".into());
    t.set_date_input(to_date(today()));
}

/// Adds a wallet, or saves the one being edited.
fn save_wallet(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let name = t.get_wallet_name_input();
    let name = name.trim();
    if name.is_empty() {
        return Problem::Name;
    }
    let mut item = Item::new(name).with_look(
        byte(t.get_wallet_icon_input()),
        byte(t.get_wallet_color_input()),
    );

    if let Some(index) = row_index(&app.wallet_rows, t.get_editing_wallet()) {
        item.flags = app.wallets.get(index).map_or(0, |w| w.flags);
        if let Err(e) = app.wallets.update(index, item) {
            eprintln!("could not save: {e}");
            return Problem::Save;
        }
        // A new name changes how existing movements read.
        rebuild_entries(app, m);
        refresh(app, ui, m);
        return Problem::None;
    }

    // Negative for debts, such as a credit card.
    let text = t.get_initial_input();
    let cents = typed_cents(&text);
    let initial = if text.contains('-') { -cents } else { cents };

    let index = match app.wallets.add(item) {
        Ok(i) => i,
        Err(e) => {
            eprintln!("could not save: {e}");
            return Problem::Save;
        }
    };
    t.set_wallet_name_input("".into());
    t.set_initial_input("".into());
    if initial == 0 {
        refresh(app, ui, m);
        return Problem::None;
    }

    // The starting balance is a named movement without a category, so it
    // stays out of insights.
    let kind = if initial > 0 {
        Kind::Income
    } else {
        Kind::Expense
    };
    let mut record = Record::new(now(), initial.abs(), kind);
    record.account = index;
    record.category = NO_CATEGORY;
    save(app, ui, m, record, &ui.get_starting_balance_name(), None)
}

/// Archives the wallet being edited, unless it is the last one.
fn archive_wallet(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let Some(index) = row_index(&app.wallet_rows, t.get_editing_wallet()) else {
        return Problem::None;
    };
    if app.wallet_rows.len() < 2 {
        return Problem::None;
    }
    if let Err(e) = app.wallets.archive(index) {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    refresh(app, ui, m);
    Problem::None
}

/// Adds a category, or saves the one being edited.
fn save_category(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let name = t.get_category_name_input();
    let name = name.trim();
    if name.is_empty() {
        return Problem::Name;
    }
    let item = Item::new(name)
        .with_group(group(t.get_group_input()))
        .with_look(byte(t.get_category_icon_input()), 0);

    let editing = row_index(&app.category_rows, t.get_editing_category());
    let result = match editing {
        Some(index) => app.categories.update(index, item),
        None => app.categories.add(item).map(|_| ()),
    };
    if let Err(e) = result {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    // A new name changes how existing movements read.
    if editing.is_some() {
        rebuild_entries(app, m);
    }
    refresh(app, ui, m);
    Problem::None
}

/// Saves the name (empty: the default one) and color of the group being
/// edited.
fn save_group(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let Ok(index) = u16::try_from(t.get_editing_group()) else {
        return Problem::None;
    };
    let name = t.get_group_name_input();
    let item = Item::new(name.trim()).with_look(0, byte(t.get_group_color_input()));
    if let Err(e) = app.groups.update(index, item) {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    refresh(app, ui, m);
    Problem::None
}

fn archive_category(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    // 0 is "Other", the fallback for every movement.
    let Some(index) = row_index(&app.category_rows, t.get_editing_category()).filter(|&i| i != 0)
    else {
        return Problem::None;
    };
    if let Err(e) = app.categories.archive(index) {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    refresh(app, ui, m);
    Problem::None
}

/// Saves `record` as a new movement, or over the one at ledger position
/// `at`. A movement that already has a name slot overwrites it, even with an
/// empty name; one without gets a slot only if `name` is not empty.
fn save(
    app: &mut App,
    ui: &AppWindow,
    m: &Models,
    mut record: Record,
    name: &str,
    at: Option<usize>,
) -> Problem {
    let named = if record.note != NO_NOTE {
        app.names.set(record.note, name)
    } else if !name.is_empty() {
        app.names.add(name).map(|i| record.note = i)
    } else {
        Ok(())
    };
    let saved = named.and_then(|()| match at {
        Some(i) => app.ledger.update(i, record).map(|()| i),
        None => app.ledger.append(record),
    });
    if let Err(e) = saved {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    // Its date decides where it goes, and its day's total changes. If it falls
    // outside the period in view, the list moves to it, so it can be seen.
    let date = local_date(record.timestamp);
    if !app.view.contains(date) {
        app.view.anchor = date;
    }
    rebuild_entries(app, m);
    refresh(app, ui, m);
    Problem::None
}

/// Rebuilds everything that depends on balances, wallets or categories.
/// There are only a few of each, so rebuilding is cheaper than tracking changes.
fn refresh(app: &mut App, ui: &AppWindow, m: &Models) {
    let t = ui.global::<Tally>();
    let currency = app.settings.currency();

    app.wallet_rows.clear();
    let mut rows = Vec::new();
    for (i, w) in app.wallets.active() {
        let cents = app.ledger.wallet_balance(i);
        app.wallet_rows.push(i);
        rows.push(WalletRow {
            name: w.name().into(),
            balance: currency.format(cents).into(),
            negative: cents < 0,
            icon: w.icon.into(),
            color: w.color.into(),
        });
    }
    m.wallets.set_vec(rows);

    // By group, "Other" last; within a group, in the order they were added.
    let mut active: Vec<(u16, &Item)> = app.categories.active().collect();
    active.sort_by_key(|(_, c)| (c.group == Group::Other, c.group));
    app.category_rows = active.iter().map(|(i, _)| *i).collect();
    app.income_rows.clear();
    app.expense_rows.clear();
    let (mut income, mut expense) = (Vec::<Choice>::new(), Vec::<Choice>::new());
    let mut rows = Vec::new();
    for (n, (i, c)) in active.iter().enumerate() {
        let (list, indexes) = if c.group == Group::Income {
            (&mut income, &mut app.income_rows)
        } else {
            (&mut expense, &mut app.expense_rows)
        };
        indexes.push(*i);
        list.push(Choice {
            name: c.name().into(),
            icon: c.icon.into(),
            group: (c.group as u8).into(),
            row: i32::try_from(list.len()).unwrap_or(i32::MAX),
        });
        rows.push(CategoryRow {
            name: c.name().into(),
            group: (c.group as u8).into(),
            first: n == 0 || active[n - 1].1.group != c.group,
            locked: *i == 0,
            icon: c.icon.into(),
        });
    }
    m.income_sections.set_vec(sections(&income));
    m.expense_sections.set_vec(sections(&expense));
    m.income_categories.set_vec(income);
    m.expense_categories.set_vec(expense);
    m.categories.set_vec(rows);

    // Keep the pickers on a row that still exists.
    let len = |v: &Vec<u16>| i32::try_from(v.len()).unwrap_or(i32::MAX);
    if t.get_from_index() >= len(&app.wallet_rows) {
        t.set_from_index(0);
    }
    if t.get_to_index() >= len(&app.wallet_rows) {
        t.set_to_index(0);
    }
    let category_rows = if t.get_kind() == MoveKind::Income {
        &app.income_rows
    } else {
        &app.expense_rows
    };
    if t.get_category_index() >= len(category_rows) {
        t.set_category_index(0);
    }
    t.set_balance(currency.format(app.ledger.balance()).into());
    show_settings(app, &t);
    // The app may stay open past midnight.
    t.set_today(to_date(today()));
    let today = today();
    let (first, last) = app.view.range().unwrap_or((today, today));
    t.set_period_kind(app.view.period.kind());
    t.set_period_start(day(first, today));
    t.set_period_end(day(last, today));
    t.set_period_current(last == today);
    if let Period::LastDays(n) = app.view.period {
        t.set_period_days(i32::try_from(n).unwrap_or(i32::MAX));
    }
}

/// Applies the period chosen in the picker, around today.
fn set_period(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    let kind = t.get_period_choice();
    let days = match t.get_days_input().trim().parse::<u32>() {
        Ok(n) if (1..=DAYS_MAX).contains(&n) => n,
        _ if kind == Period::LastDays(0).kind() => return Problem::Days,
        _ => 7,
    };
    app.view = View {
        period: Period::from_kind(kind, days),
        anchor: today(),
    };
    rebuild_entries(app, m);
    refresh(app, ui, m);
    Problem::None
}

/// The currency and the category groups, as the user set them.
fn show_settings(app: &App, t: &Tally) {
    let currency = app.settings.currency();
    t.set_currency_prefix(currency.prefix.into());
    t.set_currency_suffix(currency.suffix.into());
    t.set_currency_index(app.settings.currency_index().into());
    t.set_currencies(ModelRc::new(VecModel::from(
        CURRENCIES
            .iter()
            .map(|c| {
                let symbol = format!("{}{}", c.prefix, c.suffix);
                format!("{} · {}", c.code, symbol.trim()).into()
            })
            .collect::<Vec<slint::SharedString>>(),
    )));

    let groups = app.groups.all();
    t.set_group_names(ModelRc::new(VecModel::from(
        groups
            .iter()
            .map(|g| slint::SharedString::from(g.name()))
            .collect::<Vec<_>>(),
    )));
    t.set_group_colors(ModelRc::new(VecModel::from(
        groups
            .iter()
            .map(|g| i32::from(g.color))
            .collect::<Vec<_>>(),
    )));
}

/// The movements list for the period in view: newest first, by local day,
/// with each day's title and total on its first movement.
fn rebuild_entries(app: &App, m: &Models) {
    let today = today();
    let mut live: Vec<(NaiveDate, usize, &Record)> = app
        .ledger
        .live()
        .map(|(i, r)| (local_date(r.timestamp), i, r))
        .filter(|(d, _, _)| app.view.contains(*d))
        .collect();
    // Same second: the one added last goes first.
    live.sort_unstable_by_key(|&(_, i, r)| Reverse((r.timestamp, i)));

    let mut rows = Vec::with_capacity(live.len());
    for same_day in live.chunk_by(|a, b| a.0 == b.0) {
        // Transfers count 0.
        let total: i64 = same_day.iter().map(|(_, _, r)| r.signed_cents()).sum();
        for (n, (date, i, r)) in same_day.iter().enumerate() {
            let mut row = entry(*i, r, app);
            if n == 0 {
                row.first = true;
                row.date = day(*date, today);
                row.day_total = flow_text(app.settings.currency(), total).into();
                row.day_gain = total > 0;
            }
            rows.push(row);
        }
    }
    m.entries.set_vec(rows);
}

fn entry(index: usize, r: &Record, app: &App) -> Entry {
    let wallet = |i| app.wallets.get(i).map_or("?", Item::name);
    let wallets = if r.kind == Kind::Transfer && r.to_account != NO_ACCOUNT {
        format!("{} → {}", wallet(r.account), wallet(r.to_account))
    } else {
        wallet(r.account).to_owned()
    };
    let name = app.names.get(r.note).unwrap_or("");
    let category = match r.kind {
        Kind::Transfer => None,
        _ => app.categories.get(r.category).map(Item::name),
    };
    let (title, detail) = match (name, category) {
        ("", Some(c)) => (c, wallets),
        ("", None) => ("", wallets),
        (n, Some(c)) => (n, format!("{c} · {wallets}")),
        (n, None) => (n, wallets),
    };

    // The category's badge; the wallet's when there is no category (a
    // starting balance); a gray one for transfers. See `Theme.badge-color`.
    let (icon, group, wallet_color) = match (r.kind, app.categories.get(r.category)) {
        (Kind::Transfer, _) => (TRANSFER_ICON, -2, 0),
        (_, Some(c)) => (i32::from(c.icon), i32::from(c.group as u8), 0),
        (_, None) => app
            .wallets
            .get(r.account)
            .map_or((0, -1, 0), |w| (i32::from(w.icon), -1, i32::from(w.color))),
    };

    Entry {
        index: i32::try_from(index).unwrap_or(i32::MAX),
        kind: move_kind(r.kind),
        // Only income carries "+".
        amount: flow_text(
            app.settings.currency(),
            if r.kind == Kind::Income {
                r.amount_cents
            } else {
                -r.amount_cents
            },
        )
        .into(),
        title: title.into(),
        detail: detail.into(),
        icon,
        group,
        wallet_color,
        ..Entry::default()
    }
}

/// `choices` (sorted by group) split by group, for the category picker.
fn sections(choices: &[Choice]) -> Vec<ChoiceSection> {
    choices
        .chunk_by(|a, b| a.group == b.group)
        .map(|same| ChoiceSection {
            group: same[0].group,
            items: ModelRc::new(VecModel::from(same.to_vec())),
        })
        .collect()
}

/// Items created with the defaults before icons existed have icon 0: they
/// get the default's icon and color. Matched by position and name, so items
/// the user renamed or added are left alone.
fn give_default_icons(catalog: &mut Catalog, defaults: &[Item]) -> std::io::Result<()> {
    for (i, d) in (0..=u16::MAX).zip(defaults) {
        let Some(item) = catalog.get(i) else { break };
        if item.icon == 0 && item.color == 0 && item.name() == d.name() && d.icon != 0 {
            let updated = item.clone().with_look(d.icon, d.color);
            catalog.update(i, updated)?;
        }
    }
    Ok(())
}

fn move_kind(kind: Kind) -> MoveKind {
    match kind {
        Kind::Expense => MoveKind::Expense,
        Kind::Income => MoveKind::Income,
        Kind::Transfer => MoveKind::Transfer,
    }
}

/// The index behind `row` of a UI list, if that row exists.
fn row_index(rows: &[u16], row: i32) -> Option<u16> {
    rows.get(usize::try_from(row).ok()?).copied()
}

/// A small number from the UI (an icon or a color), as stored.
fn byte(value: i32) -> u8 {
    u8::try_from(value).unwrap_or(0)
}

fn byte_limit(bytes: usize) -> i32 {
    i32::try_from(bytes).unwrap_or(i32::MAX)
}

/// A group from its position in the UI, which matches its byte value.
fn group(value: i32) -> Group {
    Group::from_u8(u8::try_from(value).unwrap_or(0))
}

fn today() -> NaiveDate {
    Local::now().date_naive()
}

fn first_of_month(d: NaiveDate) -> NaiveDate {
    d.with_day(1).unwrap_or(d)
}

/// The local day of a Unix time.
fn local_date(timestamp: i64) -> NaiveDate {
    Local
        .timestamp_opt(timestamp, 0)
        .earliest()
        .map_or_else(today, |t| t.date_naive())
}

/// A Unix time on `date`: now if it is today; otherwise that day at the
/// current local time, so movements keep the order they were added in.
fn timestamp_on(date: NaiveDate) -> i64 {
    if date == today() {
        return now();
    }
    date.and_time(Local::now().time())
        .and_local_timezone(Local)
        .earliest()
        .map_or_else(now, |t| t.timestamp())
}

fn to_date(d: NaiveDate) -> Date {
    Date {
        year: d.year(),
        month: i32::try_from(d.month()).unwrap_or(1),
        day: i32::try_from(d.day()).unwrap_or(1),
    }
}

fn from_date(d: &Date) -> Option<NaiveDate> {
    NaiveDate::from_ymd_opt(
        d.year,
        u32::try_from(d.month).ok()?,
        u32::try_from(d.day).ok()?,
    )
}

/// What the UI needs to name `date`.
fn day(date: NaiveDate, today: NaiveDate) -> Day {
    let relative = if date == today {
        0
    } else if Some(date) == today.pred_opt() {
        1
    } else {
        2
    };
    let Date { year, month, day } = to_date(date);
    Day {
        relative,
        weekday: i32::try_from(date.weekday().num_days_from_monday()).unwrap_or(0),
        day,
        month,
        year,
        show_year: year != today.year(),
    }
}

/// Money that comes in or goes out, as the list shows it: `1200` becomes
/// `+$12.00` and `-1200` becomes `$12.00`.
fn flow_text(currency: Currency, cents: i64) -> String {
    let abs = currency.format(cents.saturating_abs());
    if cents > 0 { format!("+{abs}") } else { abs }
}

/// What an amount field shows after a key: its digits as an amount, filled
/// from the right; empty for zero, so the field shows its "0". A "-" keeps it
/// negative.
fn retype(text: &str, currency: Currency) -> String {
    let negative = if text.contains('-') { "-" } else { "" };
    match typed_cents(text) {
        0 => negative.to_owned(),
        cents => format!("{negative}{}", currency.number(cents)),
    }
}

fn negate(text: &str) -> String {
    match text.strip_prefix('-') {
        Some(rest) => rest.to_owned(),
        None => format!("-{text}"),
    }
}

/// Applies the currency chosen in the picker; amounts being typed are
/// rewritten with its separators.
fn set_currency(app: &mut App, ui: &AppWindow, m: &Models) -> Problem {
    let t = ui.global::<Tally>();
    if let Err(e) = app.settings.set_currency(byte(t.get_currency_choice())) {
        eprintln!("could not save: {e}");
        return Problem::Save;
    }
    let currency = app.settings.currency();
    t.set_amount_input(retype(&t.get_amount_input(), currency).into());
    t.set_initial_input(retype(&t.get_initial_input(), currency).into());
    rebuild_entries(app, m);
    refresh(app, ui, m);
    Problem::None
}

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(i64::MAX))
}

/// Where the data lives. Everything stays on the device.
fn data_dir() -> PathBuf {
    // For development: another folder, such as one made by examples/seed.rs.
    if let Some(dir) = std::env::var_os("TALLY_DATA_DIR") {
        return PathBuf::from(dir);
    }
    // iOS: the app's private Documents folder (backed up by iCloud/iTunes).
    #[cfg(target_os = "ios")]
    let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Documents"));
    // Windows: %APPDATA%\Tally
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA").map(|a| PathBuf::from(a).join("Tally"));
    #[cfg(not(any(target_os = "ios", target_os = "windows")))]
    let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/share/tally"));

    base.unwrap_or_else(|| PathBuf::from("."))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn date(y: i32, m: u32, d: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, d).unwrap()
    }

    #[test]
    fn days_are_named_relative_to_today() {
        let today = date(2026, 11, 21);
        assert_eq!(day(today, today).relative, 0);
        assert_eq!(day(date(2026, 11, 20), today).relative, 1);
        let other = day(date(2026, 11, 19), today);
        assert_eq!(
            (other.relative, other.weekday, other.show_year),
            (2, 3, false)
        );
        // Yesterday across a year boundary.
        assert_eq!(day(date(2025, 12, 31), date(2026, 1, 1)).relative, 1);
        assert!(day(date(2025, 12, 30), date(2026, 1, 1)).show_year);
    }

    #[test]
    fn dates_roundtrip_through_the_ui() {
        let d = date(2024, 2, 29);
        assert_eq!(from_date(&to_date(d)), Some(d));
        let bad = Date {
            year: 2025,
            month: 2,
            day: 30,
        };
        assert_eq!(from_date(&bad), None);
    }

    #[test]
    fn a_past_day_keeps_its_date_in_local_time() {
        let d = today().pred_opt().unwrap().pred_opt().unwrap();
        assert_eq!(local_date(timestamp_on(d)), d);
        assert_eq!(local_date(timestamp_on(today())), today());
    }

    fn view(period: Period, anchor: NaiveDate) -> View {
        View { period, anchor }
    }

    #[test]
    fn periods_cover_the_right_days() {
        // Thursday.
        let a = date(2026, 11, 19);
        assert_eq!(view(Period::Day, a).range(), Some((a, a)));
        assert_eq!(
            view(Period::Week, a).range(),
            Some((date(2026, 11, 16), date(2026, 11, 22)))
        );
        assert_eq!(
            view(Period::Month, date(2024, 2, 10)).range(),
            Some((date(2024, 2, 1), date(2024, 2, 29)))
        );
        assert_eq!(
            view(Period::Year, a).range(),
            Some((date(2026, 1, 1), date(2026, 12, 31)))
        );
        assert_eq!(
            view(Period::LastDays(7), a).range(),
            Some((date(2026, 11, 13), a))
        );
        assert_eq!(view(Period::All, a).range(), None);
        assert!(view(Period::All, a).contains(date(1990, 1, 1)));
    }

    #[test]
    fn periods_shift_by_their_length() {
        let a = date(2026, 1, 31);
        let shifted = |p, d| view(p, a).shift(d).map(|v| v.anchor);
        assert_eq!(shifted(Period::Day, -1), Some(date(2026, 1, 30)));
        assert_eq!(shifted(Period::Week, 1), Some(date(2026, 2, 7)));
        // Month ends are clamped, and the range is still the whole month.
        assert_eq!(shifted(Period::Month, 1), Some(date(2026, 2, 28)));
        assert_eq!(shifted(Period::Year, -1), Some(date(2025, 1, 31)));
        assert_eq!(shifted(Period::LastDays(30), -1), Some(date(2026, 1, 1)));
        assert_eq!(shifted(Period::All, 1), None);
    }

    #[test]
    fn amount_fields_fill_from_the_right() {
        let mxn = Currency::get(0);
        assert_eq!(retype("", mxn), "");
        assert_eq!(retype("0", mxn), "");
        assert_eq!(retype("0.012", mxn), "0.12");
        assert_eq!(retype("123.000", mxn), "1,230.00");
        // Backspace removes the last digit.
        assert_eq!(retype("1,230.0", mxn), "123.00");
        assert_eq!(retype("-", mxn), "-");
        assert_eq!(retype("-5", mxn), "-0.05");
        assert_eq!(retype("123,000", Currency::get(2)), "1.230,00");
        assert_eq!(negate("1.23"), "-1.23");
        assert_eq!(negate("-1.23"), "1.23");
    }

    #[test]
    fn only_gains_carry_a_sign() {
        let mxn = Currency::get(0);
        assert_eq!(flow_text(mxn, 120_000), "+$1,200.00");
        assert_eq!(flow_text(mxn, -35_050), "$350.50");
        assert_eq!(flow_text(mxn, 0), "$0.00");
        assert_eq!(flow_text(Currency::get(2), 120_000), "+1.200,00 €");
    }
}
