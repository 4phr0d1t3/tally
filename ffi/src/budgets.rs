//! The budget: one, the user's own. Each category can have an amount with
//! its own period (a month, a year...): to spend, or for income, expected.
//! An amount is set for one period only or from that period on.

use std::collections::HashMap;

use chrono::NaiveDate;
use tally_core::{Group, Kind, Plan};

use crate::book::{Book, State};
use crate::dates::{from_day, local_date, to_day, today};
use crate::error::{BookError, Result};
use crate::model::{BudgetLine, BudgetSection, BudgetSum, BudgetView, Day, Money, PlanInfo};
use crate::period::{self, DAYS_MAX, Period};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// The budget around `anchor`: each planned category in its period.
    pub fn budget(&self, anchor: Day) -> BudgetView {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };
        let mut flows: HashMap<(NaiveDate, NaiveDate), Flows> = HashMap::new();
        let mut lines = Vec::new();
        for (index, item) in s.categories.active() {
            let Some((plan, first, last)) = s.plan_at(index, anchor) else {
                continue;
            };
            let income = item.group == Group::Income;
            let used = flows
                .entry((first, last))
                .or_insert_with(|| s.budget_flows(first, last))
                .of(index, income);
            let carried = if plan.rolls_over() && !income {
                s.carried(index, plan, anchor, &mut flows)
            } else {
                0
            };
            let planned = plan.amount_cents + carried;
            lines.push(BudgetLine {
                category: index,
                group: item.group as u8,
                income,
                period: to_period(plan.period, plan.days),
                first: to_day(first),
                last: to_day(last),
                planned: money(planned),
                carried: money(carried),
                used: money(used),
                left: money(planned - used),
                rollover: plan.rolls_over(),
            });
        }

        let sum = |of: &mut dyn Iterator<Item = &BudgetLine>| {
            let (planned, used) =
                of.fold((0, 0), |(p, u), l| (p + l.planned.cents, u + l.used.cents));
            BudgetSum {
                planned: money(planned),
                used: money(used),
                left: money(planned - used),
            }
        };
        let sections = (0..=u8::MAX)
            .zip(Group::ALL)
            .filter(|(_, g)| *g != Group::Income)
            .filter_map(|(group, _)| {
                let mut of = lines.iter().filter(|l| l.group == group);
                lines
                    .iter()
                    .any(|l| l.group == group)
                    .then(|| BudgetSection {
                        group,
                        sum: sum(&mut of),
                    })
            })
            .collect();
        BudgetView {
            expenses: sum(&mut lines.iter().filter(|l| !l.income)),
            income: sum(&mut lines.iter().filter(|l| l.income)),
            sections,
            lines,
        }
    }

    /// The amount that applies to `category` around `anchor`, if any.
    pub fn plan(&self, category: u16, anchor: Day) -> Option<PlanInfo> {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        s.plan_at(category, anchor).map(|(p, _, _)| PlanInfo {
            category,
            period: to_period(p.period, p.days),
            amount_cents: p.amount_cents,
            rollover: p.rolls_over(),
        })
    }

    /// Plans `amount_cents` for `category` in `period`, from the period
    /// around `anchor`: for that period only, or from it on. Zero takes the
    /// category out of the budget.
    ///
    /// # Errors
    /// `InvalidAmount` below zero, `NotFound` for an unknown category, or
    /// I/O failures.
    pub fn set_plan(
        &self,
        category: u16,
        period: Period,
        amount_cents: i64,
        rollover: bool,
        anchor: Day,
        only_this_period: bool,
    ) -> Result<()> {
        let mut s = self.lock();
        if amount_cents < 0 {
            return Err(BookError::InvalidAmount);
        }
        s.categories.get(category).ok_or(BookError::NotFound)?;
        let anchor = from_day(anchor).unwrap_or_else(today);
        let (kind, days) = from_period(period);
        let (first, _) = period::range(to_period(kind, days), anchor, s.week_start())
            .ok_or(BookError::NotFound)?;
        let plan = Plan {
            category,
            period: kind,
            days,
            start: day_number(first),
            amount_cents,
            flags: 0,
        }
        .with_flags(only_this_period, rollover);
        Ok(s.budgets.add(plan)?)
    }
}

/// Income and expenses of a span of days, by category, leaving out what is
/// out of the budget.
struct Flows {
    income: Vec<i64>,
    expense: Vec<i64>,
}

impl Flows {
    fn of(&self, category: u16, income: bool) -> i64 {
        let list = if income { &self.income } else { &self.expense };
        list.get(usize::from(category)).copied().unwrap_or(0)
    }
}

impl State {
    fn budget_flows(&self, first: NaiveDate, last: NaiveDate) -> Flows {
        let n = self.categories.all().len();
        let mut f = Flows {
            income: vec![0; n],
            expense: vec![0; n],
        };
        // Money put into a savings wallet from a spending one is saving:
        // it counts in the first category of the Savings type.
        let savings = self
            .categories
            .active()
            .find(|(_, c)| c.group == Group::Savings)
            .map(|(i, _)| i);
        let is_savings = |w: u16| {
            self.wallets
                .get(w)
                .is_some_and(tally_core::Item::is_savings)
        };
        for (_, r) in self.ledger.live() {
            if r.is_out_of_budget() || r.is_starting_balance() {
                continue;
            }
            let day = local_date(r.timestamp);
            if day < first || day > last {
                continue;
            }
            if r.kind == Kind::Transfer {
                if let Some(c) = savings
                    && is_savings(r.to_account)
                    && !is_savings(r.account)
                    && let Some(e) = f.expense.get_mut(usize::from(c))
                {
                    *e += r.amount_cents;
                }
                continue;
            }
            let bucket = if r.kind == Kind::Income {
                &mut f.income
            } else {
                &mut f.expense
            };
            if let Some(c) = bucket.get_mut(usize::from(r.category)) {
                *c += r.amount_cents;
            }
        }
        f
    }

    /// The plan for `category` that covers `day`, with its period's first
    /// and last day: the last one written whose period is `day`'s (if for
    /// that period only) or started by then. `None` without one, or when it
    /// is zero.
    fn plan_at(&self, category: u16, day: NaiveDate) -> Option<(Plan, NaiveDate, NaiveDate)> {
        let week = self.week_start();
        self.budgets
            .plans()
            .iter()
            .rev()
            .filter(|p| p.category == category)
            .find_map(|p| {
                let (first, last) = period::range(to_period(p.period, p.days), day, week)?;
                let start = day_number(first);
                let applies = if p.only_once() {
                    p.start == start
                } else {
                    p.start <= start
                };
                applies.then_some((*p, first, last))
            })
            .filter(|(p, _, _)| p.amount_cents > 0)
    }

    /// What was left of `category` in the period before `day`'s.
    fn carried(
        &self,
        category: u16,
        plan: Plan,
        day: NaiveDate,
        flows: &mut HashMap<(NaiveDate, NaiveDate), Flows>,
    ) -> i64 {
        let Some(before) = period::shift(to_period(plan.period, plan.days), day, -1) else {
            return 0;
        };
        let Some((p, first, last)) = self.plan_at(category, before) else {
            return 0;
        };
        let used = flows
            .entry((first, last))
            .or_insert_with(|| self.budget_flows(first, last))
            .of(category, false);
        (p.amount_cents - used).max(0)
    }
}

/// Days since 1970-01-01.
fn day_number(day: NaiveDate) -> i32 {
    let epoch = NaiveDate::from_ymd_opt(1970, 1, 1).unwrap_or_default();
    i32::try_from((day - epoch).num_days()).unwrap_or(i32::MAX)
}

/// As the budget file stores it; "all" is no period for an amount, so it is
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
