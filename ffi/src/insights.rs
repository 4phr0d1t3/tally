//! Insights: where the money goes in a period, month by month, where the
//! period is headed, and how it compares with the one before. Transfers
//! never count; movements marked out of budgets count unless the user
//! leaves them out.

use std::collections::HashMap;

use chrono::{Datelike, Months, NaiveDate};
use tally_core::Kind;

use crate::book::{Book, State};
use crate::dates::{from_day, local_date, to_day, today};
use crate::error::Result;
use crate::model::{
    CategoryChange, Day, DaySpend, Insights, Money, MonthFlow, NameSpend, Share, Subscription,
    WeekdaySpend,
};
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
                group: s.categories.get(c).map_or(0, |i| i.group),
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

        let before = period::shift(period, anchor, -1)
            .and_then(|b| period::range(period, b, week))
            .map(|b| s.flows(Some(b)));
        let changes = match &before {
            Some(before) => {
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
            spent_before: before.as_ref().map(|b| money(b.expense)),
            income_before: before.as_ref().map(|b| money(b.income)),
            by_weekday: s.by_weekday(range, &money),
            saved: money(now.saved),
            by_group,
            by_category,
            months: s.months(range.map_or(anchor, |(_, last)| last)),
            top_names: s.top_names(range, &money),
            subscriptions: s.subscriptions(range.map_or(anchor, |(_, last)| last), &money),
            days: s.days_of_month(anchor),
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
    /// Put into savings wallets, from spending ones or as income.
    saved: i64,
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
            saved: 0,
            by_category: vec![0; self.categories.all().len()],
            by_group: vec![0; self.groups.all().len()],
        };
        let is_savings = |w: u16| {
            self.wallets
                .get(w)
                .is_some_and(tally_core::Item::is_savings)
        };
        for (_, r) in self.ledger.live() {
            if let Some((first, last)) = range {
                let day = local_date(r.timestamp);
                if day < first || day > last {
                    continue;
                }
            }
            // Into a savings wallet: from a spending one, or as income.
            let skipped = r.is_starting_balance()
                || (r.is_out_of_budget() && self.settings.insights_skip_out_of_budget());
            let into_savings = match r.kind {
                Kind::Transfer => is_savings(r.to_account) && !is_savings(r.account),
                Kind::Income => is_savings(r.account),
                Kind::Expense => false,
            };
            if into_savings && !skipped {
                f.saved += r.amount_cents;
            }
            if !self.counts(r) {
                continue;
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
                .and_then(|c| f.by_group.get_mut(usize::from(c.group)))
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
                net_worth_cents: 0,
            })
            .collect();
        // Net worth: every movement up to each month's end, whatever its
        // kind (starting balances and the out-of-budget included).
        let mut before = 0;
        let mut change = vec![0i64; months.len()];
        for (_, r) in self.ledger.live() {
            let day = local_date(r.timestamp);
            match months
                .iter()
                .position(|m| m.year == day.year() && m.month == day.month())
            {
                Some(i) => change[i] += r.signed_cents(),
                None if day < first => before += r.signed_cents(),
                None => {}
            }
        }
        let mut worth = before;
        for (m, c) in months.iter_mut().zip(change) {
            worth += c;
            m.net_worth_cents = worth;
        }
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

impl State {
    /// A movement's name, as spending is grouped by it: trimmed, and the
    /// same whatever the case.
    fn spend_name(&self, r: &tally_core::Record) -> Option<(String, String)> {
        let name = self.names.get(r.note)?.trim();
        (!name.is_empty()).then(|| (name.to_lowercase(), name.to_owned()))
    }

    fn top_names(
        &self,
        range: Option<(NaiveDate, NaiveDate)>,
        money: &dyn Fn(i64) -> Money,
    ) -> Vec<NameSpend> {
        let mut by: HashMap<String, (String, i64, u32)> = HashMap::new();
        for (_, r) in self.ledger.live() {
            if r.kind != Kind::Expense || !self.counts(r) {
                continue;
            }
            if let Some((first, last)) = range {
                let day = local_date(r.timestamp);
                if day < first || day > last {
                    continue;
                }
            }
            if let Some((key, shown)) = self.spend_name(r) {
                let e = by.entry(key).or_insert((shown, 0, 0));
                e.1 += r.amount_cents;
                e.2 += 1;
            }
        }
        let mut list: Vec<NameSpend> = by
            .into_values()
            .map(|(name, cents, count)| NameSpend {
                name,
                spent: money(cents),
                count,
            })
            .collect();
        list.sort_by_key(|n| std::cmp::Reverse(n.spent.cents));
        list.truncate(10);
        list
    }

    /// Named expenses seen in at least three of the twelve months ending
    /// with `end`'s, mostly (three in four) within a fifth of their usual
    /// amount, about once a month.
    fn subscriptions(&self, end: NaiveDate, money: &dyn Fn(i64) -> Money) -> Vec<Subscription> {
        let Some(last_month) = end.with_day(1) else {
            return Vec::new();
        };
        let Some(first) = last_month.checked_sub_months(Months::new(11)) else {
            return Vec::new();
        };
        let Some(last) = last_month
            .checked_add_months(Months::new(1))
            .and_then(|d| d.pred_opt())
        else {
            return Vec::new();
        };
        let mut by: HashMap<String, Seen> = HashMap::new();
        for (_, r) in self.ledger.live() {
            if r.kind != Kind::Expense || !self.counts(r) {
                continue;
            }
            let day = local_date(r.timestamp);
            if day < first || day > last {
                continue;
            }
            if let Some((key, shown)) = self.spend_name(r) {
                let e = by.entry(key).or_insert((shown, Vec::new(), Vec::new()));
                e.1.push((day.year(), day.month()));
                e.2.push(r.amount_cents);
            }
        }
        let mut found: Vec<Subscription> = by
            .into_values()
            .filter_map(|(name, mut months, mut amounts)| {
                months.sort_unstable();
                months.dedup();
                let n = u32::try_from(months.len()).unwrap_or(0);
                if n < 3 || amounts.len() > months.len() + 2 {
                    return None;
                }
                amounts.sort_unstable();
                let usual = amounts[amounts.len() / 2];
                let close = amounts
                    .iter()
                    .filter(|&&a| (a - usual).abs() * 5 <= usual)
                    .count();
                (close * 4 >= amounts.len() * 3).then(|| Subscription {
                    name,
                    amount: money(usual),
                    months: n,
                    yearly: money(usual * 12),
                })
            })
            .collect();
        found.sort_by_key(|s| std::cmp::Reverse(s.yearly.cents));
        found
    }

    /// Spending by day of the week over `range` (`None`: since the first
    /// movement), up to today: the total, and on average per day.
    fn by_weekday(
        &self,
        range: Option<(NaiveDate, NaiveDate)>,
        money: &dyn Fn(i64) -> Money,
    ) -> Vec<WeekdaySpend> {
        let today = today();
        let (first, last) = range.unwrap_or_else(|| {
            let first = self
                .ledger
                .live()
                .map(|(_, r)| local_date(r.timestamp))
                .min()
                .unwrap_or(today);
            (first, today)
        });
        // A period under way counts up to today; one still to come, whole.
        let end = if first <= today {
            last.min(today)
        } else {
            last
        };
        let mut totals = [0i64; 7];
        let mut days = [0i64; 7];
        for d in first.iter_days().take_while(|d| *d <= end) {
            days[d.weekday().num_days_from_monday() as usize] += 1;
        }
        for (_, r) in self.ledger.live() {
            if r.kind != Kind::Expense || !self.counts(r) {
                continue;
            }
            let day = local_date(r.timestamp);
            if day >= first && day <= end {
                totals[day.weekday().num_days_from_monday() as usize] += r.amount_cents;
            }
        }
        (1..=7u8)
            .zip(totals.iter().zip(&days))
            .map(|(weekday, (&total, &n))| WeekdaySpend {
                weekday,
                total: money(total),
                average: money(if n > 0 { total / n } else { 0 }),
            })
            .collect()
    }

    /// Spending on each day of `anchor`'s month.
    fn days_of_month(&self, anchor: NaiveDate) -> Vec<DaySpend> {
        let Some(first) = anchor.with_day(1) else {
            return Vec::new();
        };
        let mut days: Vec<DaySpend> = first
            .iter_days()
            .take_while(|d| d.month() == first.month())
            .map(|d| DaySpend {
                day: to_day(d),
                cents: 0,
            })
            .collect();
        for (_, r) in self.ledger.live() {
            if r.kind != Kind::Expense || !self.counts(r) {
                continue;
            }
            let day = local_date(r.timestamp);
            if day.year() == first.year()
                && day.month() == first.month()
                && let Some(d) = days.get_mut(day.day0() as usize)
            {
                d.cents += r.amount_cents;
            }
        }
        days
    }
}

/// A name as shown, the months it showed up in, and its amounts.
type Seen = (String, Vec<(i32, u32)>, Vec<i64>);

/// Days from `first` to `last`, both counted.
fn days_between(first: NaiveDate, last: NaiveDate) -> u32 {
    u32::try_from((last - first).num_days() + 1).unwrap_or(0)
}
