//! Budgets: add, edit and archive them, and how each one is going in a
//! period. Only expenses count, never transfers nor movements marked out of
//! budgets.

use chrono::NaiveDate;
use tally_core::{Budget, Kind, Limit, Target};

use crate::book::{Book, State};
use crate::dates::{from_day, local_date, to_day, today};
use crate::error::{BookError, Result};
use crate::model::{
    BudgetInfo, BudgetInput, BudgetLimit, BudgetLine, BudgetProgress, Day, LimitTarget, Money,
};
use crate::period::{self, DAYS_MAX, Period};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// Budgets that are not archived, in the order they were added.
    pub fn budgets(&self) -> Vec<BudgetInfo> {
        let s = self.lock();
        s.budgets
            .active()
            .map(|(i, b)| s.budget_info(i, b))
            .collect()
    }

    /// The budget at `index` in its period around `anchor`.
    ///
    /// # Errors
    /// `NotFound` if there is no budget there.
    pub fn budget_progress(&self, index: u16, anchor: Day) -> Result<BudgetProgress> {
        let s = self.lock();
        let budget = s.budgets.get(index).ok_or(BookError::NotFound)?;
        let info = s.budget_info(index, budget);
        let anchor = from_day(anchor).unwrap_or_else(today);
        let week = s.week_start();
        let (first, last) = period::range(info.period, anchor, week).ok_or(BookError::NotFound)?;

        let carried = if budget.rolls_over() {
            period::shift(info.period, anchor, -1)
                .and_then(|before| period::range(info.period, before, week))
                .map_or(0, |(f, l)| {
                    (budget.amount_cents - s.spent(f, l).total).max(0)
                })
        } else {
            0
        };

        let spent = s.spent(first, last);
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };
        let line = |target: Option<LimitTarget>, planned: i64, spent: i64| BudgetLine {
            target,
            planned: money(planned),
            spent: money(spent),
            left: money(planned - spent),
        };
        let lines = info
            .limits
            .iter()
            .map(|l| {
                let used = match l.target {
                    LimitTarget::Category { index } => spent.category(index),
                    LimitTarget::Group { index } => spent.group(index),
                };
                line(Some(l.target), l.amount_cents, used)
            })
            .collect();
        Ok(BudgetProgress {
            total: line(None, budget.amount_cents + carried, spent.total),
            carried: money(carried),
            first: to_day(first),
            last: to_day(last),
            lines,
            budget: info,
        })
    }

    /// Adds a budget and returns its index.
    ///
    /// # Errors
    /// `EmptyName`, `InvalidAmount`, or I/O failures.
    pub fn add_budget(&self, input: BudgetInput) -> Result<u16> {
        let mut s = self.lock();
        let (budget, limits) = s.budget_from(&input, None)?;
        Ok(s.budgets.add(budget, &limits)?)
    }

    /// # Errors
    /// `EmptyName`, `InvalidAmount`, `NotFound`, or I/O failures.
    pub fn update_budget(&self, index: u16, input: BudgetInput) -> Result<()> {
        let mut s = self.lock();
        let old = s.budgets.get(index).ok_or(BookError::NotFound)?;
        let (budget, limits) = s.budget_from(&input, Some(old))?;
        Ok(s.budgets.update(index, budget, &limits)?)
    }

    /// # Errors
    /// `NotFound`, or I/O failures.
    pub fn archive_budget(&self, index: u16) -> Result<()> {
        Ok(self.lock().budgets.archive(index)?)
    }
}

/// Expenses of a span of days: in total, by category and by type.
pub(crate) struct Spent {
    pub(crate) total: i64,
    by_category: Vec<i64>,
    by_group: Vec<i64>,
}

impl Spent {
    pub(crate) fn category(&self, index: u16) -> i64 {
        self.by_category
            .get(usize::from(index))
            .copied()
            .unwrap_or(0)
    }

    pub(crate) fn group(&self, index: u8) -> i64 {
        self.by_group.get(usize::from(index)).copied().unwrap_or(0)
    }
}

impl State {
    /// Expenses from `first` to `last`, leaving out what is out of budgets.
    pub(crate) fn spent(&self, first: NaiveDate, last: NaiveDate) -> Spent {
        let mut spent = Spent {
            total: 0,
            by_category: vec![0; self.categories.all().len()],
            by_group: vec![0; tally_core::Group::ALL.len()],
        };
        for (_, r) in self.ledger.live() {
            if r.kind != Kind::Expense || r.is_out_of_budget() {
                continue;
            }
            let day = local_date(r.timestamp);
            if day < first || day > last {
                continue;
            }
            spent.total += r.amount_cents;
            if let Some(c) = spent.by_category.get_mut(usize::from(r.category)) {
                *c += r.amount_cents;
            }
            if let Some(g) = self
                .categories
                .get(r.category)
                .and_then(|c| spent.by_group.get_mut(c.group as usize))
            {
                *g += r.amount_cents;
            }
        }
        spent
    }

    fn budget_info(&self, index: u16, b: Budget) -> BudgetInfo {
        BudgetInfo {
            index,
            name: self.names.get(b.name).unwrap_or("").to_owned(),
            amount_cents: b.amount_cents,
            period: to_period(b.period, b.days),
            rollover: b.rolls_over(),
            limits: self
                .budgets
                .limits(index)
                .into_iter()
                .map(|l| BudgetLimit {
                    target: match l.target {
                        Target::Category(index) => LimitTarget::Category { index },
                        Target::Group(index) => LimitTarget::Group { index },
                    },
                    amount_cents: l.amount_cents,
                })
                .collect(),
        }
    }

    /// The budget to store for `input`; an edit keeps its name slot.
    fn budget_from(
        &mut self,
        input: &BudgetInput,
        old: Option<Budget>,
    ) -> Result<(Budget, Vec<Limit>)> {
        let name = input.name.trim();
        if name.is_empty() {
            return Err(BookError::EmptyName);
        }
        if input.amount_cents <= 0 || input.limits.iter().any(|l| l.amount_cents <= 0) {
            return Err(BookError::InvalidAmount);
        }
        let name = match old {
            Some(b) => {
                self.names.set(b.name, name)?;
                b.name
            }
            None => self.names.add(name)?,
        };
        let (period, days) = from_period(input.period);
        let budget = Budget {
            period,
            days,
            name,
            amount_cents: input.amount_cents,
            flags: old.map_or(0, |b| b.flags),
        }
        .with_rollover(input.rollover);
        let limits = input
            .limits
            .iter()
            .map(|l| Limit {
                target: match l.target {
                    LimitTarget::Category { index } => Target::Category(index),
                    LimitTarget::Group { index } => Target::Group(index),
                },
                amount_cents: l.amount_cents,
            })
            .collect();
        Ok((budget, limits))
    }
}

/// As the budgets file stores it; "all" is not a budget's period, so it is
/// kept as a month.
fn from_period(period: Period) -> (u8, u16) {
    match period {
        Period::Day => (0, 0),
        Period::Week => (1, 0),
        Period::Month | Period::All => (2, 0),
        Period::Year => (3, 0),
        Period::LastDays { days } => (
            4,
            u16::try_from(days.clamp(1, DAYS_MAX)).unwrap_or(u16::MAX),
        ),
    }
}

fn to_period(period: u8, days: u16) -> Period {
    match period {
        0 => Period::Day,
        1 => Period::Week,
        3 => Period::Year,
        4 => Period::LastDays { days: days.into() },
        _ => Period::Month,
    }
}
