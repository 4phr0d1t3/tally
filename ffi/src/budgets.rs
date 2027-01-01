//! The budget: one, the user's own. A category, or a whole category type,
//! can have an amount with its own period (a month, a year...): to spend,
//! or for income, expected. An amount is set for one period only or from
//! that period on.

use std::collections::HashMap;

use chrono::NaiveDate;
use tally_core::{Group, Kind, Plan, Record};

use crate::book::{Book, State};
use crate::dates::{day_number, from_day, local_date, to_day, today};
use crate::error::{BookError, Result};
use crate::model::{
    BudgetLine, BudgetSection, BudgetSum, BudgetView, CategorySpend, Day, DayGroup, Money,
    PlanInfo, PlanTarget,
};
use crate::period::{self, DAYS_MAX, Period};

const INCOME: u8 = Group::Income as u8;
const SAVINGS: u8 = Group::Savings as u8;

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// The budget around `anchor`: each planned category and type in its
    /// period.
    #[allow(clippy::too_many_lines)] // One view, built in one place.
    pub fn budget(&self, anchor: Day) -> BudgetView {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };
        let mut flows: HashMap<(NaiveDate, NaiveDate), Flows> = HashMap::new();
        let mut line = |target: PlanTarget, group: u8| -> Option<BudgetLine> {
            let (plan, first, last) = s.plan_at(target, anchor)?;
            let income = group == INCOME;
            let used = flows
                .entry((first, last))
                .or_insert_with(|| s.budget_flows(first, last))
                .of(target, income);
            let carried = if plan.rolls_over() && !income {
                s.carried(target, plan, anchor)
            } else {
                0
            };
            let planned = plan.amount_cents + carried;
            Some(BudgetLine {
                category: match target {
                    PlanTarget::Category { index } => index,
                    PlanTarget::Group { .. } => u16::MAX,
                },
                group,
                income,
                period: to_period(plan.period, plan.days),
                first: to_day(first),
                last: to_day(last),
                planned: money(planned),
                carried: money(carried),
                used: money(used),
                left: money(planned - used),
                rollover: plan.rolls_over(),
            })
        };

        let lines: Vec<BudgetLine> = s
            .categories
            .active()
            .filter_map(|(index, item)| line(PlanTarget::Category { index }, item.group))
            .collect();
        let group_count = u8::try_from(s.groups.all().len()).unwrap_or(u8::MAX);
        let group_plans: Vec<BudgetLine> = (0..group_count)
            .filter(|&g| g != INCOME)
            .filter_map(|g| line(PlanTarget::Group { index: g }, g))
            .collect();

        let sum = |planned: i64, used: i64| BudgetSum {
            planned: money(planned),
            used: money(used),
            left: money(planned - used),
        };
        let add = |of: &mut dyn Iterator<Item = &BudgetLine>| {
            of.fold((0, 0), |(p, u), l| (p + l.planned.cents, u + l.used.cents))
        };
        let sections: Vec<BudgetSection> = (0..group_count)
            .filter(|&g| g != INCOME)
            .filter_map(|group| {
                let plan = group_plans.iter().find(|l| l.group == group).cloned();
                let (planned, used) = match &plan {
                    Some(p) => (p.planned.cents, p.used.cents),
                    None => add(&mut lines.iter().filter(|l| l.group == group)),
                };
                (plan.is_some() || lines.iter().any(|l| l.group == group)).then(|| BudgetSection {
                    group,
                    sum: sum(planned, used),
                    plan,
                })
            })
            .collect();

        let (spent_planned, spent_used) = sections.iter().fold((0, 0), |(p, u), s| {
            (p + s.sum.planned.cents, u + s.sum.used.cents)
        });
        let (income_planned, income_used) = add(&mut lines.iter().filter(|l| l.income));

        // What came in or was spent this month where nothing is planned.
        let month = period::range(Period::Month, anchor, s.week_start());
        let mut unplanned_categories = Vec::new();
        let mut unplanned_income = Vec::new();
        if let Some((first, last)) = month {
            let month_flows = s.budget_flows(first, last);
            for (index, item) in s.categories.active() {
                let received = month_flows
                    .income
                    .get(usize::from(index))
                    .copied()
                    .unwrap_or(0);
                if received > 0 && !lines.iter().any(|l| l.income && l.category == index) {
                    unplanned_income.push(CategorySpend {
                        category: index,
                        spent: money(received),
                    });
                }
                let spent = month_flows
                    .expense
                    .get(usize::from(index))
                    .copied()
                    .unwrap_or(0);
                let planned = lines.iter().any(|l| l.category == index)
                    || sections
                        .iter()
                        .any(|sec| sec.group == item.group && sec.plan.is_some());
                if spent > 0 && !planned && item.group != INCOME {
                    unplanned_categories.push(CategorySpend {
                        category: index,
                        spent: money(spent),
                    });
                }
            }
        }
        unplanned_categories.sort_by_key(|c| std::cmp::Reverse(c.spent.cents));
        unplanned_income.sort_by_key(|c| std::cmp::Reverse(c.spent.cents));
        let total = |list: &[CategorySpend]| list.iter().map(|c| c.spent.cents).sum::<i64>();
        let unplanned = total(&unplanned_categories);

        BudgetView {
            // Everything spent and received, planned or not, against
            // what is planned.
            expenses: sum(spent_planned, spent_used + unplanned),
            income: sum(income_planned, income_used + total(&unplanned_income)),
            unassigned: money(income_planned - spent_planned),
            unplanned: money(unplanned),
            unplanned_categories,
            unplanned_income,
            sections,
            lines,
        }
    }

    /// The movements that count in `line`, by day, newest first: the same
    /// ones its amount adds up.
    pub fn budget_movements(&self, line: BudgetLine) -> Vec<DayGroup> {
        let s = self.lock();
        let (Some(first), Some(last)) = (from_day(line.first), from_day(line.last)) else {
            return Vec::new();
        };
        let whole_type = line.category == u16::MAX;
        let counts = |(category, income): (u16, bool)| {
            if whole_type {
                !income
                    && s.categories
                        .get(category)
                        .is_some_and(|c| c.group == line.group)
            } else {
                category == line.category && income == line.income
            }
        };
        let savings = s.savings_category();
        let mut found: Vec<(NaiveDate, usize, &Record)> = s
            .ledger
            .live()
            .map(|(i, r)| (local_date(r.timestamp), i, r))
            .filter(|(d, _, r)| {
                first <= *d
                    && *d <= last
                    && s.budget_targets(r, savings)
                        .into_iter()
                        .flatten()
                        .any(counts)
            })
            .collect();
        found.sort_unstable_by_key(|&(_, i, r)| std::cmp::Reverse((r.timestamp, i)));
        found
            .chunk_by(|a, b| a.0 == b.0)
            .map(|same_day| DayGroup {
                date: to_day(same_day[0].0),
                total_cents: 0,
                total_text: String::new(),
                movements: same_day
                    .iter()
                    .map(|&(d, i, r)| s.movement(i, r, d))
                    .collect(),
            })
            .collect()
    }

    /// The amount that applies to `target` around `anchor`, if any.
    pub fn plan(&self, target: PlanTarget, anchor: Day) -> Option<PlanInfo> {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        s.plan_at(target, anchor).map(|(p, _, _)| PlanInfo {
            target,
            period: to_period(p.period, p.days),
            amount_cents: p.amount_cents,
            rollover: p.rolls_over(),
        })
    }

    /// Plans `amount_cents` for `target` in `period`, from the period around
    /// `anchor`: for that period only, or from it on. Zero takes it out of
    /// the budget.
    ///
    /// # Errors
    /// `InvalidAmount` below zero, `NotFound` for an unknown category or
    /// type, or I/O failures.
    pub fn set_plan(
        &self,
        target: PlanTarget,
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
        let (index, for_type) = match target {
            PlanTarget::Category { index } => {
                s.categories.get(index).ok_or(BookError::NotFound)?;
                (index, false)
            }
            PlanTarget::Group { index } => {
                s.groups.get(index.into()).ok_or(BookError::NotFound)?;
                (u16::from(index), true)
            }
        };
        let anchor = from_day(anchor).unwrap_or_else(today);
        let (kind, days) = from_period(period);
        let (first, _) = period::range(to_period(kind, days), anchor, s.week_start())
            .ok_or(BookError::NotFound)?;
        let plan = Plan {
            category: index,
            period: kind,
            days,
            start: day_number(first),
            amount_cents,
            flags: 0,
        }
        .with_flags(only_this_period, rollover, for_type);
        Ok(s.budgets.add(plan)?)
    }
}

/// Income and expenses of a span of days, by category and by type,
/// leaving out what is out of the budget and starting balances.
struct Flows {
    income: Vec<i64>,
    expense: Vec<i64>,
    expense_by_group: Vec<i64>,
}

impl Flows {
    fn of(&self, target: PlanTarget, income: bool) -> i64 {
        let (list, i) = match target {
            PlanTarget::Category { index } => (
                if income { &self.income } else { &self.expense },
                usize::from(index),
            ),
            PlanTarget::Group { index } => (&self.expense_by_group, usize::from(index)),
        };
        list.get(i).copied().unwrap_or(0)
    }
}

impl State {
    /// The category money coming into savings counts in: the first of the
    /// Savings type.
    fn savings_category(&self) -> Option<u16> {
        self.categories
            .active()
            .find(|(_, c)| c.group == SAVINGS)
            .map(|(i, _)| i)
    }

    /// Where a movement counts in the budget: each category it adds to, and
    /// whether as income. Nothing for one out of the budget or a starting
    /// balance. Money that comes into a savings wallet, from a spending one
    /// or as income (interest...), is saving too.
    fn budget_targets(&self, r: &Record, savings: Option<u16>) -> [Option<(u16, bool)>; 2] {
        if r.is_out_of_budget() || r.is_starting_balance() {
            return [None, None];
        }
        let is_savings = |w: u16| {
            self.wallets
                .get(w)
                .is_some_and(tally_core::Item::is_savings)
        };
        match r.kind {
            Kind::Expense => [Some((r.category, false)), None],
            Kind::Income => [
                Some((r.category, true)),
                savings
                    .filter(|_| is_savings(r.account))
                    .map(|c| (c, false)),
            ],
            Kind::Transfer => [
                savings
                    .filter(|_| is_savings(r.to_account) && !is_savings(r.account))
                    .map(|c| (c, false)),
                None,
            ],
        }
    }

    fn budget_flows(&self, first: NaiveDate, last: NaiveDate) -> Flows {
        let n = self.categories.all().len();
        let mut f = Flows {
            income: vec![0; n],
            expense: vec![0; n],
            expense_by_group: vec![0; self.groups.all().len()],
        };
        let savings = self.savings_category();
        for (_, r) in self.ledger.live() {
            let day = local_date(r.timestamp);
            if day < first || day > last {
                continue;
            }
            for (category, income) in self.budget_targets(r, savings).into_iter().flatten() {
                let i = usize::from(category);
                if income {
                    if let Some(c) = f.income.get_mut(i) {
                        *c += r.amount_cents;
                    }
                    continue;
                }
                if let Some(e) = f.expense.get_mut(i) {
                    *e += r.amount_cents;
                }
                if let Some(g) = self
                    .categories
                    .get(category)
                    .and_then(|c| f.expense_by_group.get_mut(usize::from(c.group)))
                {
                    *g += r.amount_cents;
                }
            }
        }
        f
    }

    /// The plan for `target` that covers `day`, with its period's first and
    /// last day: the last one written whose period is `day`'s (if for that
    /// period only) or started by then. `None` without one, or when it is
    /// zero.
    fn plan_at(&self, target: PlanTarget, day: NaiveDate) -> Option<(Plan, NaiveDate, NaiveDate)> {
        let (index, for_type) = match target {
            PlanTarget::Category { index } => (index, false),
            PlanTarget::Group { index } => (u16::from(index), true),
        };
        let week = self.week_start();
        self.budgets
            .plans()
            .iter()
            .rev()
            .filter(|p| p.category == index && p.for_type() == for_type)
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

    /// What was left of `target` in the period before `day`'s.
    fn carried(&self, target: PlanTarget, plan: Plan, day: NaiveDate) -> i64 {
        let Some(before) = period::shift(to_period(plan.period, plan.days), day, -1) else {
            return 0;
        };
        let Some((p, first, last)) = self.plan_at(target, before) else {
            return 0;
        };
        (p.amount_cents - self.budget_flows(first, last).of(target, false)).max(0)
    }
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
