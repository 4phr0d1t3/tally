//! The user's data, open: what each screen asks for and every change.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use chrono::NaiveDate;
use tally_core::money::{CURRENCIES, Currency};
use tally_core::record::{NO_ACCOUNT, NO_CATEGORY, NO_NOTE};
use tally_core::{
    Budgets, Catalog, Group, Item, Kind, Ledger, Names, Palette, Record, Recurring, Schedule,
    Settings,
};

use crate::dates::{from_day, local_date, now, timestamp_on, to_day, today};
use crate::error::{BookError, Result};
use crate::model::{
    CategoryInfo, CurrencyInfo, Day, DayGroup, Defaults, GroupInfo, Money, MoveKind, Movement,
    MovementInput, Totals, WalletInfo, move_kind,
};
use crate::period::{self, Period};

/// The user's data: every file of the app's folder, open.
#[derive(uniffi::Object)]
pub struct Book {
    state: Mutex<State>,
    /// The app's folder, and what a new one starts with: to open it again
    /// after a restore.
    pub(crate) dir: PathBuf,
    pub(crate) defaults: Defaults,
}

/// Every file of the app's folder.
pub(crate) const FILES: [&str; 9] = [
    "ledger.tly",
    "wallets.tly",
    "categories.tly",
    "groups.tly",
    "names.tly",
    "settings.tly",
    "budgets.tly",
    "colors.tly",
    "recurring.tly",
];

pub(crate) struct State {
    pub(crate) ledger: Ledger,
    pub(crate) wallets: Catalog,
    pub(crate) categories: Catalog,
    pub(crate) groups: Catalog,
    pub(crate) names: Names,
    pub(crate) settings: Settings,
    pub(crate) budgets: Budgets,
    pub(crate) palette: Palette,
    pub(crate) recurring: Recurring,
    starting_balance_name: String,
}

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// Opens the data in `dir`, creating it with `defaults` on first launch.
    ///
    /// # Errors
    /// I/O failures, or files that are not Book files of this version.
    #[uniffi::constructor]
    pub fn open(dir: String, defaults: Defaults) -> Result<Arc<Self>> {
        let dir = PathBuf::from(dir);
        let state = State::open(&dir, &defaults)?;
        Ok(Arc::new(Self {
            state: Mutex::new(state),
            dir,
            defaults,
        }))
    }

    /// Today, in local time.
    pub fn today(&self) -> Day {
        to_day(today())
    }

    /// The movements of `period` around `anchor`, by day, newest first.
    pub fn days(&self, period: Period, anchor: Day) -> Vec<DayGroup> {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        let week = s.week_start();
        let mut live: Vec<(NaiveDate, usize, &Record)> = s
            .ledger
            .live()
            .map(|(i, r)| (local_date(r.timestamp), i, r))
            .filter(|(d, _, _)| period::contains(period, anchor, week, *d))
            .collect();
        // Same second: the one added last goes first.
        live.sort_unstable_by_key(|&(_, i, r)| std::cmp::Reverse((r.timestamp, i)));

        let currency = s.settings.currency();
        live.chunk_by(|a, b| a.0 == b.0)
            .map(|same_day| {
                // Starting balances are not money in or out.
                let total: i64 = same_day
                    .iter()
                    .filter(|(_, _, r)| !r.is_starting_balance())
                    .map(|(_, _, r)| r.signed_cents())
                    .sum();
                DayGroup {
                    date: to_day(same_day[0].0),
                    total_cents: total,
                    total_text: flow_text(currency, total),
                    movements: same_day
                        .iter()
                        .map(|&(d, i, r)| s.movement(i, r, d))
                        .collect(),
                }
            })
            .collect()
    }

    /// First and last day of `period` around `anchor`; `None` for everything.
    pub fn period_range(&self, period: Period, anchor: Day) -> Option<Vec<Day>> {
        let week = self.lock().week_start();
        let (first, last) = period::range(period, from_day(anchor)?, week)?;
        Some(vec![to_day(first), to_day(last)])
    }

    /// The anchor `delta` periods away; the same anchor for everything.
    pub fn shift_period(&self, period: Period, anchor: Day, delta: i32) -> Day {
        from_day(anchor)
            .and_then(|a| period::shift(period, a, delta))
            .map_or(anchor, to_day)
    }

    /// Total of every wallet that is not deleted, in cents.
    pub fn balance(&self) -> i64 {
        self.lock().balance()
    }

    pub fn balance_text(&self) -> String {
        let s = self.lock();
        s.settings.currency().format(s.balance())
    }

    /// Every wallet added up, and split into money, debt and savings.
    pub fn totals(&self) -> Totals {
        let s = self.lock();
        let (mut positive, mut debt, mut savings) = (0i64, 0i64, 0i64);
        for (index, w) in (0..=u16::MAX).zip(s.wallets.all()) {
            if w.is_deleted() {
                continue;
            }
            let balance = s.ledger.wallet_balance(index);
            if w.is_savings() {
                savings += balance;
            } else if balance > 0 {
                positive += balance;
            } else {
                debt += balance;
            }
        }
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };
        Totals {
            all: money(positive + debt + savings),
            positive: money(positive),
            debt: money(debt),
            savings: money(savings),
        }
    }

    /// Wallets that are not archived, in the order the user gave them.
    pub fn wallets(&self) -> Vec<WalletInfo> {
        let s = self.lock();
        let mut active: Vec<(u16, u16)> = s.wallets.active().map(|(i, w)| (w.order, i)).collect();
        active.sort_unstable();
        active.into_iter().map(|(_, i)| s.wallet(i)).collect()
    }

    /// Any wallet, deleted ones included, as movements show it.
    pub fn wallet_info(&self, index: u16) -> Option<WalletInfo> {
        let s = self.lock();
        s.wallets.get(index).map(|_| s.wallet(index))
    }

    /// Archived wallets, in the order they had.
    pub fn archived_wallets(&self) -> Vec<WalletInfo> {
        let s = self.lock();
        let mut list: Vec<(u16, u16)> = s.wallets.archived().map(|(i, w)| (w.order, i)).collect();
        list.sort_unstable();
        list.into_iter().map(|(_, i)| s.wallet(i)).collect()
    }

    /// Puts the wallets in this order: `order` lists their indices, first
    /// to last. Only the wallets that change place are rewritten.
    ///
    /// # Errors
    /// `NotFound` for an unknown wallet, or I/O failures.
    pub fn reorder_wallets(&self, order: Vec<u16>) -> Result<()> {
        let mut s = self.lock();
        for (position, &index) in (0..=u16::MAX).zip(&order) {
            let item = s.wallets.get(index).ok_or(BookError::NotFound)?;
            if item.order != position {
                let mut item = item.clone();
                item.order = position;
                s.wallets.update(index, item)?;
            }
        }
        Ok(())
    }

    /// The category new movements of `kind` start with: one that is not
    /// archived, or "Other". Transfers have none.
    pub fn default_category(&self, kind: MoveKind) -> Option<u16> {
        let s = self.lock();
        let income = match kind {
            MoveKind::Transfer => return None,
            MoveKind::Income => true,
            MoveKind::Expense => false,
        };
        let c = s.settings.default_category(income);
        Some(
            s.categories
                .get(c)
                .filter(|item| item.is_active())
                .map_or(0, |_| c),
        )
    }

    /// The wallet new movements of `kind` start with: one that is not
    /// archived, or the first that is. Transfers leave the one picked for
    /// them, or else the expenses'.
    pub fn default_wallet(&self, kind: MoveKind) -> u16 {
        let s = self.lock();
        let active = |w: u16| s.wallets.get(w).is_some_and(Item::is_active);
        if kind == MoveKind::Transfer
            && let Some(w) = s.settings.transfer_wallet(false).filter(|&w| active(w))
        {
            return w;
        }
        let w = s.settings.default_wallet(kind == MoveKind::Income);
        if active(w) {
            return w;
        }
        s.wallets.active().next().map_or(0, |(i, _)| i)
    }

    /// The wallet new transfers reach, if the user picked one that is not
    /// archived.
    pub fn default_transfer_to(&self) -> Option<u16> {
        let s = self.lock();
        s.settings
            .transfer_wallet(true)
            .filter(|&w| s.wallets.get(w).is_some_and(Item::is_active))
    }

    /// # Errors
    /// `NotFound` for an unknown wallet, or I/O failures.
    pub fn set_default_wallet(&self, kind: MoveKind, wallet: u16) -> Result<()> {
        let mut s = self.lock();
        s.wallets.get(wallet).ok_or(BookError::NotFound)?;
        Ok(match kind {
            MoveKind::Transfer => s.settings.set_transfer_wallet(false, wallet),
            _ => s
                .settings
                .set_default_wallet(kind == MoveKind::Income, wallet),
        }?)
    }

    /// # Errors
    /// `NotFound` for an unknown wallet, or I/O failures.
    pub fn set_default_transfer_to(&self, wallet: u16) -> Result<()> {
        let mut s = self.lock();
        s.wallets.get(wallet).ok_or(BookError::NotFound)?;
        Ok(s.settings.set_transfer_wallet(true, wallet)?)
    }

    /// # Errors
    /// `NotFound` for an unknown category or a transfer, or I/O failures.
    pub fn set_default_category(&self, kind: MoveKind, category: u16) -> Result<()> {
        let mut s = self.lock();
        let income = match kind {
            MoveKind::Transfer => return Err(BookError::NotFound),
            MoveKind::Income => true,
            MoveKind::Expense => false,
        };
        s.categories.get(category).ok_or(BookError::NotFound)?;
        Ok(s.settings.set_default_category(income, category)?)
    }

    /// The app's accent color: 0 the system's, `n` the palette's `n - 1`,
    /// 255 the user's own (see `accent_rgb`).
    pub fn accent(&self) -> u8 {
        self.lock().settings.accent()
    }

    /// The user's own accent color, red, green and blue.
    pub fn accent_rgb(&self) -> Vec<u8> {
        self.lock().settings.accent_rgb().to_vec()
    }

    /// Makes the user's own color the accent.
    ///
    /// # Errors
    /// I/O failures.
    pub fn set_accent_rgb(&self, red: u8, green: u8, blue: u8) -> Result<()> {
        Ok(self.lock().settings.set_accent_rgb([red, green, blue])?)
    }

    /// # Errors
    /// I/O failures.
    pub fn set_accent(&self, accent: u8) -> Result<()> {
        Ok(self.lock().settings.set_accent(accent)?)
    }

    /// Categories that are not archived, by group ("Other" last), then in
    /// the order they were added.
    pub fn categories(&self) -> Vec<CategoryInfo> {
        let s = self.lock();
        let mut list: Vec<CategoryInfo> = s
            .categories
            .active()
            .filter_map(|(i, _)| s.category(i))
            .collect();
        list.sort_by_key(|c| (c.group == Group::Other as u8, c.group));
        list
    }

    /// How each group looks, in [`Group::ALL`] order.
    pub fn groups(&self) -> Vec<GroupInfo> {
        let s = self.lock();
        (0..=u8::MAX)
            .zip(s.groups.all())
            .map(|(index, g)| GroupInfo {
                index,
                name: g.name().to_owned(),
                color: g.color,
            })
            .collect()
    }

    pub fn currencies(&self) -> Vec<CurrencyInfo> {
        CURRENCIES
            .iter()
            .map(|c| CurrencyInfo {
                code: c.code.to_owned(),
                prefix: c.prefix.to_owned(),
                suffix: c.suffix.to_owned(),
            })
            .collect()
    }

    pub fn currency_index(&self) -> u8 {
        self.lock().settings.currency_index()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_currency(&self, index: u8) -> Result<()> {
        Ok(self.lock().settings.set_currency(index)?)
    }

    /// `cents` with the currency's symbol: "-$1,230.00", "1.230,00 €".
    pub fn format_money(&self, cents: i64) -> String {
        self.lock().settings.currency().format(cents)
    }

    /// The number alone, for an amount field: "1,230.00".
    pub fn format_number(&self, cents: i64) -> String {
        self.lock().settings.currency().number(cents)
    }

    /// The movement at `index`, to fill the form for editing it.
    ///
    /// # Errors
    /// `NotFound` if there is no live movement there.
    pub fn movement_input(&self, index: u64) -> Result<MovementInput> {
        let s = self.lock();
        let r = s.record(index)?;
        Ok(MovementInput {
            kind: move_kind(r.kind),
            amount_cents: r.amount_cents,
            name: s.names.get(r.note).unwrap_or("").to_owned(),
            category: (r.kind != Kind::Transfer
                && r.category != NO_CATEGORY
                && !r.is_starting_balance())
            .then_some(r.category),
            from: r.account,
            to: (r.kind == Kind::Transfer && r.to_account != NO_ACCOUNT).then_some(r.to_account),
            date: to_day(local_date(r.timestamp)),
            out_of_budget: r.is_out_of_budget(),
        })
    }

    /// Adds a movement and returns its index.
    ///
    /// # Errors
    /// `InvalidAmount`, `SameWallet`, `NotFound` for an unknown wallet, or
    /// I/O failures.
    pub fn add_movement(&self, input: MovementInput) -> Result<u64> {
        let mut s = self.lock();
        let date = from_day(input.date).unwrap_or_else(today);
        let mut record = s.record_from(&input, timestamp_on(date), None)?;
        s.save_name(&mut record, &input.name)?;
        let index = s.ledger.append(record)?;
        Ok(index as u64)
    }

    /// Saves the movement at `index`. It keeps its exact time unless its day
    /// changes.
    ///
    /// # Errors
    /// As [`Book::add_movement`], and `NotFound` for an unknown index.
    pub fn update_movement(&self, index: u64, input: MovementInput) -> Result<()> {
        let mut s = self.lock();
        let old = s.record(index)?;
        let date = from_day(input.date).unwrap_or_else(today);
        let timestamp = if local_date(old.timestamp) == date {
            old.timestamp
        } else {
            timestamp_on(date)
        };
        let mut record = s.record_from(&input, timestamp, Some(&old))?;
        record.note = old.note;
        record.schedule = old.schedule;
        // Every other flag stays; out of budgets is the form's.
        record.flags = old.flags;
        record = record.with_out_of_budget(input.out_of_budget);
        if record.is_starting_balance() {
            record.category = NO_CATEGORY;
        }
        s.save_name(&mut record, &input.name)?;
        Ok(s.ledger.update(usize_index(index)?, record)?)
    }

    /// # Errors
    /// `NotFound` for an unknown index, or I/O failures.
    pub fn delete_movement(&self, index: u64) -> Result<()> {
        let mut s = self.lock();
        s.record(index)?;
        Ok(s.ledger.remove(usize_index(index)?)?)
    }

    /// Adds a wallet; a starting balance other than zero (negative for
    /// debts) becomes a named movement without category.
    ///
    /// # Errors
    /// `EmptyName`, or I/O failures.
    pub fn add_wallet(
        &self,
        name: String,
        icon: u8,
        color: u8,
        savings: bool,
        starting_cents: i64,
    ) -> Result<u16> {
        let mut s = self.lock();
        let name = name.trim();
        if name.is_empty() {
            return Err(BookError::EmptyName);
        }
        // Last in the list.
        let mut item = Item::new(name).with_look(icon, color).with_savings(savings);
        item.order = s
            .wallets
            .active()
            .map(|(_, w)| w.order.saturating_add(1))
            .max()
            .unwrap_or(0);
        let index = s.wallets.add(item)?;
        if starting_cents != 0 {
            let kind = if starting_cents > 0 {
                Kind::Income
            } else {
                Kind::Expense
            };
            let mut record = Record::new(now(), starting_cents.saturating_abs(), kind);
            record.account = index;
            record.category = NO_CATEGORY;
            let mut record = record.as_starting_balance();
            let starting = s.starting_balance_name.clone();
            s.save_name(&mut record, &starting)?;
            s.ledger.append(record)?;
        }
        Ok(index)
    }

    /// # Errors
    /// `EmptyName`, `NotFound`, or I/O failures.
    pub fn update_wallet(
        &self,
        index: u16,
        name: String,
        icon: u8,
        color: u8,
        savings: bool,
    ) -> Result<()> {
        let mut s = self.lock();
        let name = name.trim();
        if name.is_empty() {
            return Err(BookError::EmptyName);
        }
        let old = s.wallets.get(index).ok_or(BookError::NotFound)?;
        let (flags, order) = (old.flags, old.order);
        let mut item = Item::new(name).with_look(icon, color);
        item.flags = flags;
        item.order = order;
        let item = item.with_savings(savings);
        Ok(s.wallets.update(index, item)?)
    }

    /// Makes a wallet's balance `target_cents` with a movement for the
    /// difference: income if it goes up, an expense if it goes down, in
    /// the adjustments' category (made the first time, of type Other).
    /// Returns the movement's index; `None` if the balance was already that.
    ///
    /// # Errors
    /// `NotFound` for an unknown wallet, or I/O failures.
    pub fn adjust_wallet(&self, index: u16, target_cents: i64) -> Result<Option<u64>> {
        let mut s = self.lock();
        s.wallets.get(index).ok_or(BookError::NotFound)?;
        let difference = target_cents.saturating_sub(s.ledger.wallet_balance(index));
        if difference == 0 {
            return Ok(None);
        }
        let kind = if difference > 0 {
            Kind::Income
        } else {
            Kind::Expense
        };
        let mut record = Record::new(now(), difference.saturating_abs(), kind);
        record.account = index;
        record.category = s.adjustment_category(&self.defaults)?;
        let record = record.with_out_of_budget(s.settings.adjustments_out_of_budget());
        Ok(Some(s.ledger.append(record)? as u64))
    }

    /// Whether balance adjustments start out of budgets.
    pub fn adjustments_out_of_budget(&self) -> bool {
        self.lock().settings.adjustments_out_of_budget()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_adjustments_out_of_budget(&self, out: bool) -> Result<()> {
        Ok(self.lock().settings.set_adjustments_out_of_budget(out)?)
    }

    /// # Errors
    /// `LastWallet`, `NotFound`, or I/O failures.
    pub fn archive_wallet(&self, index: u16) -> Result<()> {
        let mut s = self.lock();
        if s.wallets.active().count() < 2 {
            return Err(BookError::LastWallet);
        }
        Ok(s.wallets.archive(index)?)
    }

    /// How many movements deleting an archived wallet takes with it: all
    /// but its transfers.
    pub fn wallet_movements(&self, index: u16) -> u32 {
        let s = self.lock();
        let count = s.ledger.live().filter(|(_, r)| own(r, index)).count();
        u32::try_from(count).unwrap_or(u32::MAX)
    }

    /// Deletes an archived wallet for good, with its movements and its
    /// repeating movements, which stop. Its transfers stay, so the other
    /// wallets keep their balance, and show its name; it no longer counts
    /// in totals, insights or budgets.
    ///
    /// # Errors
    /// `NotFound` for a wallet that is unknown, deleted or not archived, or
    /// I/O failures.
    pub fn delete_wallet(&self, index: u16) -> Result<()> {
        let mut s = self.lock();
        let w = s.wallets.get(index).ok_or(BookError::NotFound)?;
        if !w.is_archived() || w.is_deleted() {
            return Err(BookError::NotFound);
        }
        let gone: Vec<(usize, Record)> = s
            .ledger
            .live()
            .filter(|(_, r)| own(r, index))
            .map(|(i, r)| (i, r.deleted()))
            .collect();
        if !gone.is_empty() {
            s.ledger.update_all(&gone)?;
        }
        let stopped: Vec<(u16, Schedule)> = (0..=u16::MAX)
            .zip(s.recurring.all())
            .filter(|(_, x)| !x.is_stopped() && (x.account == index || x.to_account == index))
            .map(|(i, x)| (i, x.with_stopped(true)))
            .collect();
        for (i, x) in stopped {
            s.recurring.update(i, x)?;
        }
        Ok(s.wallets.delete(index)?)
    }

    /// Brings a wallet back to the list, in the place it had.
    ///
    /// # Errors
    /// `NotFound` for an unknown wallet, or I/O failures.
    pub fn unarchive_wallet(&self, index: u16) -> Result<()> {
        Ok(self.lock().wallets.unarchive(index)?)
    }

    /// # Errors
    /// `EmptyName`, or I/O failures.
    pub fn add_category(&self, name: String, group: u8, icon: u8) -> Result<u16> {
        let mut s = self.lock();
        let item = category_item(&name, group, icon)?;
        Ok(s.categories.add(item)?)
    }

    /// # Errors
    /// `EmptyName`, `NotFound`, or I/O failures.
    pub fn update_category(&self, index: u16, name: String, group: u8, icon: u8) -> Result<()> {
        let mut s = self.lock();
        let flags = s.categories.get(index).ok_or(BookError::NotFound)?.flags;
        let mut item = category_item(&name, group, icon)?;
        item.flags = flags;
        Ok(s.categories.update(index, item)?)
    }

    /// How many movements a category has: what deleting it moves.
    pub fn category_movements(&self, index: u16) -> u32 {
        let s = self.lock();
        let n = s.ledger.live().filter(|(_, r)| r.category == index).count();
        u32::try_from(n).unwrap_or(u32::MAX)
    }

    /// Deletes a category for good: its movements, repeating movements and
    /// defaults go to `into` first.
    ///
    /// # Errors
    /// `LockedCategory` for "Other", `NotFound` for an unknown or deleted
    /// category or `into` (or both the same), or I/O failures.
    pub fn delete_category(&self, index: u16, into: u16) -> Result<()> {
        if index == 0 {
            return Err(BookError::LockedCategory);
        }
        self.lock().delete_category(index, into)
    }

    /// Renames a group ("" goes back to the default name) and sets its
    /// color.
    ///
    /// Adds a category type of the user's own, after the app's, and returns
    /// its position.
    ///
    /// # Errors
    /// `EmptyName`, `NotFound` past 255 types, or I/O failures.
    pub fn add_group(&self, name: String, color: u8) -> Result<u8> {
        let mut s = self.lock();
        let name = name.trim();
        if name.is_empty() {
            return Err(BookError::EmptyName);
        }
        if s.groups.all().len() >= usize::from(u8::MAX) {
            return Err(BookError::NotFound);
        }
        let index = s.groups.add(Item::new(name).with_look(0, color))?;
        u8::try_from(index).map_err(|_| BookError::NotFound)
    }

    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn update_group(&self, index: u8, name: String, color: u8) -> Result<()> {
        let mut s = self.lock();
        let item = Item::new(name.trim()).with_look(0, color);
        Ok(s.groups.update(index.into(), item)?)
    }
}

impl Book {
    pub(crate) fn lock(&self) -> MutexGuard<'_, State> {
        // A panic while holding it leaves the files consistent: every write
        // is one slot.
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl State {
    /// Every wallet but the deleted ones, whose transfers still count in
    /// the ledger's total.
    pub(crate) fn balance(&self) -> i64 {
        let deleted: i64 = (0..=u16::MAX)
            .zip(self.wallets.all())
            .filter(|(_, w)| w.is_deleted())
            .map(|(i, _)| self.ledger.wallet_balance(i))
            .sum();
        self.ledger.balance() - deleted
    }

    /// Opens every file in `dir`, creating what is missing with `defaults`.
    pub(crate) fn open(dir: &Path, defaults: &Defaults) -> Result<Self> {
        std::fs::create_dir_all(dir)?;

        let mut wallets = Catalog::wallets(dir.join("wallets.tly"))?;
        let default_wallet =
            Item::new(&defaults.wallet_name).with_look(defaults.wallet_icon, defaults.wallet_color);
        // Movements made before wallets existed point to wallet 0.
        if wallets.all().is_empty() {
            wallets.add(default_wallet)?;
        }

        let mut categories = Catalog::categories(dir.join("categories.tly"))?;
        if categories.all().is_empty() {
            let items: Vec<Item> = defaults
                .categories
                .iter()
                .map(|c| {
                    Item::new(&c.name)
                        .with_group_index(c.group)
                        .with_look(c.icon, 0)
                })
                .collect();
            categories.add_all(&items)?;
        }

        let group_defaults: Vec<Item> = defaults
            .group_colors
            .iter()
            .map(|&color| Item::new("").with_look(0, color))
            .collect();
        let groups = Catalog::groups(dir.join("groups.tly"), &group_defaults)?;

        let mut state = State {
            ledger: Ledger::open(dir.join("ledger.tly"))?,
            wallets,
            categories,
            groups,
            names: Names::open(dir.join("names.tly"))?,
            settings: Settings::open(dir.join("settings.tly"))?,
            budgets: Budgets::open(dir.join("budgets.tly"))?,
            palette: Palette::open(
                dir.join("colors.tly"),
                &crate::colors::rgb_list(&defaults.colors),
            )?,
            recurring: Recurring::open(dir.join("recurring.tly"))?,
            starting_balance_name: defaults.starting_balance_name.clone(),
        };
        state.mark_starting_balances()?;
        // Categories are deleted now, not archived: the ones archived
        // before go, once, with their movements moved to "Other".
        let archived: Vec<u16> = state.categories.archived().map(|(i, _)| i).collect();
        for c in archived {
            state.delete_category(c, 0)?;
        }
        Ok(state)
    }

    fn delete_category(&mut self, index: u16, into: u16) -> Result<()> {
        let live = |c: &Catalog, i: u16| c.get(i).is_some_and(|item| !item.is_deleted());
        if index == into
            || !live(&self.categories, index)
            || !self.categories.get(into).is_some_and(Item::is_active)
        {
            return Err(BookError::NotFound);
        }
        let moved: Vec<(usize, Record)> = self
            .ledger
            .records()
            .iter()
            .enumerate()
            .filter(|(_, r)| r.category == index)
            .map(|(i, r)| {
                (
                    i,
                    Record {
                        category: into,
                        ..*r
                    },
                )
            })
            .collect();
        if !moved.is_empty() {
            self.ledger.update_all(&moved)?;
        }
        let rules: Vec<(u16, Schedule)> = (0..=u16::MAX)
            .zip(self.recurring.all())
            .filter(|(_, x)| x.category == index)
            .map(|(i, x)| {
                (
                    i,
                    Schedule {
                        category: into,
                        ..*x
                    },
                )
            })
            .collect();
        for (i, x) in rules {
            self.recurring.update(i, x)?;
        }
        for income in [false, true] {
            if self.settings.default_category(income) == index {
                self.settings.set_default_category(income, into)?;
            }
        }
        Ok(self.categories.delete(index)?)
    }

    /// The category of balance adjustments: made the first time, and again
    /// if the user archived it.
    fn adjustment_category(&mut self, defaults: &Defaults) -> Result<u16> {
        if let Some(c) = self.settings.adjustment_category()
            && self.categories.get(c).is_some_and(Item::is_active)
        {
            return Ok(c);
        }
        let item = Item::new(&defaults.adjustment_name)
            .with_group(Group::Other)
            .with_look(defaults.adjustment_icon, 0);
        let c = self.categories.add(item)?;
        self.settings.set_adjustment_category(c)?;
        Ok(c)
    }

    /// Starting balances written before they were marked: named as the
    /// app names them, not transfers. Marks them, once, and takes their
    /// category away (editing one used to give it "Other").
    fn mark_starting_balances(&mut self) -> Result<()> {
        let name = self.starting_balance_name.as_str();
        let found: Vec<(usize, Record)> = self
            .ledger
            .live()
            .filter(|(_, r)| {
                r.kind != Kind::Transfer
                    && !r.is_starting_balance()
                    && self
                        .names
                        .get(r.note)
                        .is_some_and(|n| n == name || n == "Starting balance")
            })
            .map(|(i, r)| (i, *r))
            .collect();
        for (i, r) in found {
            let mut r = r.as_starting_balance();
            r.category = NO_CATEGORY;
            self.ledger.update(i, r)?;
        }
        Ok(())
    }

    /// Weeks always start on Monday.
    #[allow(clippy::unused_self)] // Kept as a method: every period asks the state.
    pub(crate) fn week_start(&self) -> chrono::Weekday {
        chrono::Weekday::Mon
    }

    pub(crate) fn record(&self, index: u64) -> Result<Record> {
        let r = self
            .ledger
            .records()
            .get(usize_index(index)?)
            .copied()
            .ok_or(BookError::NotFound)?;
        if r.is_deleted() {
            return Err(BookError::NotFound);
        }
        Ok(r)
    }

    /// `old` is the movement being edited: a transfer keeps a deleted
    /// wallet on the side it already had it.
    pub(crate) fn record_from(
        &self,
        input: &MovementInput,
        timestamp: i64,
        old: Option<&Record>,
    ) -> Result<Record> {
        if input.amount_cents <= 0 {
            return Err(BookError::InvalidAmount);
        }
        let kind = match input.kind {
            MoveKind::Expense => Kind::Expense,
            MoveKind::Income => Kind::Income,
            MoveKind::Transfer => Kind::Transfer,
        };
        let was = old.filter(|o| o.kind == Kind::Transfer && kind == Kind::Transfer);
        let usable = |w: u16, had: Option<u16>| {
            let item = self.wallets.get(w).ok_or(BookError::NotFound)?;
            if item.is_deleted() && had != Some(w) {
                return Err(BookError::NotFound);
            }
            Ok(())
        };
        usable(input.from, was.map(|o| o.account))?;
        let mut r = Record::new(timestamp, input.amount_cents, kind);
        r.account = input.from;
        r.category = match kind {
            Kind::Transfer => NO_CATEGORY,
            _ => input
                .category
                .filter(|&c| self.categories.get(c).is_some())
                .unwrap_or(0),
        };
        if kind == Kind::Transfer {
            match input.to {
                Some(to) if to != input.from => {
                    usable(to, was.map(|o| o.to_account))?;
                    r.to_account = to;
                }
                _ => return Err(BookError::SameWallet),
            }
        }
        Ok(r.with_out_of_budget(input.out_of_budget))
    }

    /// A movement that already has a name slot overwrites it, even with an
    /// empty name; one without gets a slot only if `name` is not empty.
    fn save_name(&mut self, record: &mut Record, name: &str) -> Result<()> {
        let name = name.trim();
        if record.note != NO_NOTE {
            self.names.set(record.note, name)?;
        } else if !name.is_empty() {
            record.note = self.names.add(name)?;
        }
        Ok(())
    }

    fn wallet(&self, index: u16) -> WalletInfo {
        let currency = self.settings.currency();
        let balance = self.ledger.wallet_balance(index);
        let w = self.wallets.get(index);
        WalletInfo {
            index,
            name: w.map_or("?", Item::name).to_owned(),
            icon: w.map_or(0, |w| w.icon),
            color: w.map_or(0, |w| w.color),
            balance_cents: balance,
            balance_text: currency.format(balance),
            archived: w.is_some_and(Item::is_archived),
            deleted: w.is_some_and(Item::is_deleted),
            savings: w.is_some_and(Item::is_savings),
        }
    }

    fn category(&self, index: u16) -> Option<CategoryInfo> {
        let c = self.categories.get(index)?;
        Some(CategoryInfo {
            index,
            name: c.name().to_owned(),
            group: c.group,
            icon: c.icon,
            locked: index == 0,
        })
    }

    pub(crate) fn movement(&self, index: usize, r: &Record, date: NaiveDate) -> Movement {
        let currency = self.settings.currency();
        let signed = if r.kind == Kind::Income {
            r.amount_cents
        } else {
            -r.amount_cents
        };
        Movement {
            index: index as u64,
            kind: move_kind(r.kind),
            amount_cents: r.amount_cents,
            // A transfer neither adds nor takes away: in parentheses.
            amount_text: if r.kind == Kind::Transfer {
                format!("({})", currency.format(r.amount_cents))
            } else {
                flow_text(currency, signed)
            },
            name: self.names.get(r.note).unwrap_or("").to_owned(),
            category: match r.kind {
                Kind::Transfer => None,
                _ if r.is_starting_balance() => None,
                _ => self.category(r.category),
            },
            starting_balance: r.is_starting_balance(),
            from: self.wallet(r.account),
            to: (r.kind == Kind::Transfer && r.to_account != NO_ACCOUNT)
                .then(|| self.wallet(r.to_account)),
            date: to_day(date),
            out_of_budget: r.is_out_of_budget(),
            recurring: r.schedule_index(),
        }
    }
}

fn category_item(name: &str, group: u8, icon: u8) -> Result<Item> {
    let name = name.trim();
    if name.is_empty() {
        return Err(BookError::EmptyName);
    }
    Ok(Item::new(name).with_group_index(group).with_look(icon, 0))
}

fn usize_index(index: u64) -> Result<usize> {
    usize::try_from(index).map_err(|_| BookError::NotFound)
}

/// Money that comes in or goes out, as the list shows it: `1200` becomes
/// `+$12.00` and `-1200` becomes `$12.00`.
fn flow_text(currency: Currency, cents: i64) -> String {
    let abs = currency.format(cents.saturating_abs());
    if cents > 0 { format!("+{abs}") } else { abs }
}

/// Whether a movement is `wallet`'s alone: not a transfer.
fn own(r: &Record, wallet: u16) -> bool {
    r.kind != Kind::Transfer && r.account == wallet
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_gains_carry_a_sign() {
        let mxn = Currency::get(0);
        assert_eq!(flow_text(mxn, 120_000), "+$1,200.00");
        assert_eq!(flow_text(mxn, -35_050), "$350.50");
        assert_eq!(flow_text(mxn, 0), "$0.00");
        assert_eq!(flow_text(Currency::get(2), 120_000), "+1.200,00 €");
    }
}
