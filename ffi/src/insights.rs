//! Insights: where the money goes in a period, month by month, where the
//! period is headed, and how it compares with the one before. Transfers
//! never count; movements marked out of budgets count unless the user
//! leaves them out.

use chrono::{Datelike, Months, NaiveDate};
use tally_core::{Group, Kind};

use crate::book::{Book, State};
use crate::dates::{from_day, local_date, today};
use crate::error::Result;
use crate::model::{CategoryChange, Day, Insights, Money, MonthFlow, Share};
use crate::period::{self, Period};

#[allow(clippy::needless_pass_by_value)] // UniFFI hands every argument over owned.
#[uniffi::export]
impl Book {
    /// What the Insights page shows for `period` around `anchor`.
    pub fn insights(&self, period: Period, anchor: Day) -> Insights {
        let s = self.lock();
        let anchor = from_day(anchor).unwrap_or_else(today);
        let week = s.week_start();
        let range = period::range(period, anchor, week);
        let now = s.flows(range);
        let currency = s.settings.currency();
        let money = |cents: i64| Money {
            cents,
            text: currency.format(cents),
        };

        let mut by_group: Vec<Share> = (0..=u8::MAX)
            .zip(&now.by_group)
            .filter(|(_, cents)| **cents > 0)
            .map(|(group, &cents)| Share {
                group,
                category: None,
                spent: money(cents),
            })
            .collect();
        by_group.sort_by_key(|g| std::cmp::Reverse(g.spent.cents));
        let mut by_category: Vec<Share> = (0..=u16::MAX)
            .zip(&now.by_category)
            .filter(|(_, cents)| **cents > 0)
            .map(|(c, &cents)| Share {
                group: s.categories.get(c).map_or(0, |i| i.group as u8),
                category: Some(c),
                spent: money(cents),
            })
            .collect();
        by_category.sort_by_key(|c| std::cmp::Reverse(c.spent.cents));

        // The pace so far, while the period is under way.
        let (mut days_elapsed, mut days_total, mut projected) = (0, 0, None);
        if let Some((first, last)) = range {
            let today = today();
            days_total = days_between(first, last);
            if first <= today && today <= last {
                days_elapsed = days_between(first, today);
                let pace = i128::from(now.expense) * i128::from(days_total)
                    / i128::from(days_elapsed.max(1));
                projected = Some(money(i64::try_from(pace).unwrap_or(i64::MAX)));
            } else if today > last {
                days_elapsed = days_total;
            }
        }

        let changes = match period::shift(period, anchor, -1)
            .and_then(|b| period::range(period, b, week))
        {
            Some(before) => {
                let before = s.flows(Some(before));
                let mut changes: Vec<CategoryChange> = (0..=u16::MAX)
                    .zip(now.by_category.iter().zip(&before.by_category))
                    .filter(|(_, (n, b))| **n != 0 || **b != 0)
                    .map(|(category, (&now_cents, &before_cents))| CategoryChange {
                        category,
                        now_cents,
                        before_cents,
                    })
                    .collect();
                changes.sort_by_key(|c| std::cmp::Reverse((c.now_cents - c.before_cents).abs()));
                changes
            }
            None => Vec::new(),
        };

        Insights {
            spent: money(now.expense),
            income: money(now.income),
            by_group,
            by_category,
            months: s.months(range.map_or(anchor, |(_, last)| last)),
            projected,
            days_elapsed,
            days_total,
            changes,
        }
    }

    /// Whether Insights count movements marked out of budgets.
    pub fn insights_count_out_of_budget(&self) -> bool {
        !self.lock().settings.insights_skip_out_of_budget()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_insights_count_out_of_budget(&self, count: bool) -> Result<()> {
        Ok(self
            .lock()
            .settings
            .set_insights_skip_out_of_budget(!count)?)
    }
}

/// Income and expenses of a span of days (`None`: every day).
struct Flows {
    income: i64,
    expense: i64,
    by_category: Vec<i64>,
    by_group: Vec<i64>,
}

impl State {
    fn counts(&self, r: &tally_core::Record) -> bool {
        r.kind != Kind::Transfer
            && !r.is_starting_balance()
            && !(r.is_out_of_budget() && self.settings.insights_skip_out_of_budget())
    }

    fn flows(&self, range: Option<(NaiveDate, NaiveDate)>) -> Flows {
        let mut f = Flows {
            income: 0,
            expense: 0,
            by_category: vec![0; self.categories.all().len()],
            by_group: vec![0; Group::ALL.len()],
        };
        for (_, r) in self.ledger.live() {
            if !self.counts(r) {
                continue;
            }
            if let Some((first, last)) = range {
                let day = local_date(r.timestamp);
                if day < first || day > last {
                    continue;
                }
            }
            if r.kind == Kind::Income {
                f.income += r.amount_cents;
                continue;
            }
            f.expense += r.amount_cents;
            if let Some(c) = f.by_category.get_mut(usize::from(r.category)) {
                *c += r.amount_cents;
            }
            if let Some(g) = self
                .categories
                .get(r.category)
                .and_then(|c| f.by_group.get_mut(c.group as usize))
            {
                *g += r.amount_cents;
            }
        }
        f
    }

    /// The twelve months ending with `end`'s, oldest first.
    fn months(&self, end: NaiveDate) -> Vec<MonthFlow> {
        let Some(last) = end.with_day(1) else {
            return Vec::new();
        };
        let first = last.checked_sub_months(Months::new(11)).unwrap_or(last);
        let mut months: Vec<MonthFlow> = (0..12)
            .filter_map(|i| first.checked_add_months(Months::new(i)))
            .map(|d| MonthFlow {
                year: d.year(),
                month: d.month(),
                income_cents: 0,
                expense_cents: 0,
            })
            .collect();
        for (_, r) in self.ledger.live() {
            if !self.counts(r) {
                continue;
            }
            let day = local_date(r.timestamp);
            let Some(m) = months
                .iter_mut()
                .find(|m| m.year == day.year() && m.month == day.month())
            else {
                continue;
            };
            if r.kind == Kind::Income {
                m.income_cents += r.amount_cents;
            } else {
                m.expense_cents += r.amount_cents;
            }
        }
        months
    }
}

/// Days from `first` to `last`, both counted.
fn days_between(first: NaiveDate, last: NaiveDate) -> u32 {
    u32::try_from((last - first).num_days() + 1).unwrap_or(0)
}
