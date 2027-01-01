//! What crosses to Swift: plain values, copied both ways.

use tally_core::Kind;

use crate::period::Period;

/// A calendar day, in local time. `month` is 1 to 12.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Day {
    pub year: i32,
    pub month: u32,
    pub day: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum MoveKind {
    Expense,
    Income,
    /// Between two of the user's wallets; does not change the total.
    Transfer,
}

/// One movement as the list shows it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Movement {
    /// Position in the ledger: what editing and deleting take.
    pub index: u64,
    pub kind: MoveKind,
    /// Always positive; `kind` gives the direction.
    pub amount_cents: i64,
    /// As the list shows it: "+$12,000.00" for income, "$350.50" otherwise.
    pub amount_text: String,
    /// The name the user gave it, or "".
    pub name: String,
    /// `None` for transfers and starting balances.
    pub category: Option<CategoryInfo>,
    pub from: WalletInfo,
    /// Transfers only.
    pub to: Option<WalletInfo>,
    pub date: Day,
    /// Left out of budgets.
    pub out_of_budget: bool,
    /// What its wallet held when added: counts in that balance only.
    pub starting_balance: bool,
    /// The repeating movement that made it, if one did.
    pub recurring: Option<u16>,
}

/// The movements of one day, newest first, with the day's total
/// (transfers count 0).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DayGroup {
    pub date: Day,
    pub total_cents: i64,
    /// "+$1,200.00" when the day adds up, "$350.50" when it takes away.
    pub total_text: String,
    pub movements: Vec<Movement>,
}

/// What the movement form edits.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MovementInput {
    pub kind: MoveKind,
    /// More than zero.
    pub amount_cents: i64,
    pub name: String,
    /// For expenses and income; `None` means "Other".
    pub category: Option<u16>,
    pub from: u16,
    /// Transfers only.
    pub to: Option<u16>,
    pub date: Day,
    /// Left out of budgets.
    pub out_of_budget: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WalletInfo {
    pub index: u16,
    pub name: String,
    /// Which icon: the app maps it to an SF Symbol.
    pub icon: u8,
    /// Position in the app's palette.
    pub color: u8,
    pub balance_cents: i64,
    pub balance_text: String,
    pub archived: bool,
    /// Deleted: only its transfers still show it.
    pub deleted: bool,
    /// Money put aside, rather than for spending.
    pub savings: bool,
}

/// An amount of money, and how the app writes it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Money {
    pub cents: i64,
    pub text: String,
}

/// The wallets added up, archived ones included (their money is still
/// there).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Totals {
    /// Every wallet.
    pub all: Money,
    /// Spending wallets with money in them.
    pub positive: Money,
    /// Spending wallets below zero: negative.
    pub debt: Money,
    /// Savings wallets.
    pub savings: Money,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategoryInfo {
    pub index: u16,
    pub name: String,
    /// Position in [`Group::ALL`]: its type, which gives its color.
    pub group: u8,
    pub icon: u8,
    /// "Other" catches everything, so it cannot be archived.
    pub locked: bool,
}

/// How a category group looks: the user's name for it ("" for the default
/// one, which the app translates) and its color.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct GroupInfo {
    pub index: u8,
    pub name: String,
    pub color: u8,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CurrencyInfo {
    pub code: String,
    /// Written before the number, spaces included: "$", "CHF ".
    pub prefix: String,
    /// Written after it: " €".
    pub suffix: String,
}

/// What the first launch creates, in the user's language (Swift translates).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Defaults {
    pub wallet_name: String,
    pub wallet_icon: u8,
    pub wallet_color: u8,
    /// "Other" first: movements made before categories existed point to 0.
    pub categories: Vec<DefaultCategory>,
    /// One per group, in [`Group::ALL`] order.
    pub group_colors: Vec<u8>,
    /// Name of the movement that holds a new wallet's starting balance.
    pub starting_balance_name: String,
    /// The colors the user starts with, as 0xRRGGBB, in the order their
    /// positions (`wallet_color`, `group_colors`...) point to.
    pub colors: Vec<u32>,
    /// The category of balance adjustments ("Adjustment", of type Other):
    /// made the first time a wallet's balance is changed by hand.
    pub adjustment_name: String,
    pub adjustment_icon: u8,
}

/// How a movement repeats.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Repeat {
    /// Every `every` days.
    Days { every: u8 },
    /// Every `every` weeks, on `weekday`: 1 Monday to 7 Sunday.
    Weeks { every: u8, weekday: u8 },
    /// Every `every` months (12: every year), on `day`, 1 to 31: past a
    /// month's end, on its last day.
    Months { every: u8, day: u8 },
}

/// What the form of a repeating movement edits.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct RecurringInput {
    /// Its `date` is the first day it may fall on: the next one, when
    /// editing.
    pub movement: MovementInput,
    pub repeats: Repeat,
    /// The last day it may fall on; `None` never ends.
    pub until: Option<Day>,
    /// A notification each time it falls, at `hour:minute`, which is also
    /// the time of the movements it makes.
    pub notify: bool,
    pub hour: u8,
    pub minute: u8,
}

/// A repeating movement, as its list shows it.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct RecurringInfo {
    pub index: u16,
    /// As the movements list would show the next one: its `date` is the
    /// next day it falls on.
    pub movement: Movement,
    pub repeats: Repeat,
    pub until: Option<Day>,
    pub notify: bool,
    pub hour: u8,
    pub minute: u8,
}

/// A day a repeating movement falls on, for its notification.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Occurrence {
    pub recurring: u16,
    pub date: Day,
    pub hour: u8,
    pub minute: u8,
}

/// One of the user's colors.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ColorInfo {
    /// What wallets, types and the accent store.
    pub index: u8,
    /// 0xRRGGBB.
    pub rgb: u32,
    /// Wallets (archived too), category types and the accent painted with
    /// it: it cannot be deleted while above zero.
    pub uses: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DefaultCategory {
    pub name: String,
    pub group: u8,
    pub icon: u8,
}

pub(crate) fn move_kind(kind: Kind) -> MoveKind {
    match kind {
        Kind::Expense => MoveKind::Expense,
        Kind::Income => MoveKind::Income,
        Kind::Transfer => MoveKind::Transfer,
    }
}

/// What an amount in the budget is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum PlanTarget {
    Category {
        index: u16,
    },
    /// A whole category type, by its position.
    Group {
        index: u8,
    },
}

/// An amount in the budget and its period, as edit mode shows it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PlanInfo {
    pub target: PlanTarget,
    pub period: Period,
    pub amount_cents: i64,
    /// What is left of a period adds to the next one.
    pub rollover: bool,
}

/// How a category is going in its own period: spent for expenses, received
/// for income.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetLine {
    pub category: u16,
    pub group: u8,
    /// Expected money in, rather than money to spend.
    pub income: bool,
    pub period: Period,
    pub first: Day,
    pub last: Day,
    /// What can be spent (or is expected): the plan plus what rolled over.
    pub planned: Money,
    /// Left from the period before, when it rolls over.
    pub carried: Money,
    pub used: Money,
    /// Below zero once overspent (or, for income, once more came in).
    pub left: Money,
    pub rollover: bool,
}

/// Planned, used and left, added up.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetSum {
    pub planned: Money,
    pub used: Money,
    pub left: Money,
}

/// A category type in the budget: its own amount if it has one (then
/// `used` is every expense of the type in that period), or else its
/// categories' added up.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetSection {
    pub group: u8,
    pub sum: BudgetSum,
    /// The type's own amount, when it has one.
    pub plan: Option<BudgetLine>,
}

/// What was spent in a category.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategorySpend {
    pub category: u16,
    pub spent: Money,
}

/// The budget around a day: every planned category or type, each in its
/// own period. Movements marked out of the budget and starting balances
/// never count.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetView {
    pub expenses: BudgetSum,
    pub income: BudgetSum,
    /// Expected income less planned expenses: what is left to plan.
    pub unassigned: Money,
    /// Spent in the day's month where nothing was planned, and where.
    pub unplanned: Money,
    pub unplanned_categories: Vec<CategorySpend>,
    /// Received in that month where nothing was expected.
    pub unplanned_income: Vec<CategorySpend>,
    /// Types with planned expenses, in order.
    pub sections: Vec<BudgetSection>,
    /// Categories with their own amount.
    pub lines: Vec<BudgetLine>,
}

/// Expenses of a category type, or of one category (with its type).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Share {
    pub group: u8,
    pub category: Option<u16>,
    pub spent: Money,
}

/// Income and expenses of one month.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MonthFlow {
    pub year: i32,
    pub month: u32,
    pub income_cents: i64,
    pub expense_cents: i64,
    /// Every wallet added up at the month's end: what the user owns less
    /// what they owe.
    pub net_worth_cents: i64,
}

/// Spending under one name (a shop, a service...).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct NameSpend {
    pub name: String,
    pub spent: Money,
    pub count: u32,
}

/// A charge that comes back month after month with about the same amount.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Subscription {
    pub name: String,
    /// Its usual amount.
    pub amount: Money,
    /// In how many of the last twelve months it showed up.
    pub months: u32,
    /// The usual amount, twelve times.
    pub yearly: Money,
}

/// What was spent on one day.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DaySpend {
    pub day: Day,
    pub cents: i64,
}

/// A category's expenses in a period and in the one before.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategoryChange {
    pub category: u16,
    pub now_cents: i64,
    pub before_cents: i64,
}

/// Spending on one day of the week over a period.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct WeekdaySpend {
    /// 1 Monday to 7 Sunday.
    pub weekday: u8,
    pub total: Money,
    /// The total over how many of that weekday the period has had so far.
    pub average: Money,
}

/// What the repeating movements will do in a month, up to its end.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Coming {
    /// Each time one falls from `first` (from tomorrow, if it is today) to
    /// `last`, soonest first; `date` is that day and `recurring` its
    /// schedule.
    pub movements: Vec<Movement>,
    /// Today, or the first day of a month to come.
    pub first: Day,
    /// Every wallet added up as `first` starts: now, and what repeats
    /// before it.
    pub balance: Money,
    /// And on `last`, with those movements.
    pub expected: Money,
    /// The month's last day.
    pub last: Day,
}

/// What the Insights page shows for a period. Transfers never count.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Insights {
    pub spent: Money,
    pub income: Money,
    /// The same in the period before; `None` for "all".
    pub spent_before: Option<Money>,
    pub income_before: Option<Money>,
    /// Monday first.
    pub by_weekday: Vec<WeekdaySpend>,
    /// Put into savings wallets, from spending ones or as income.
    pub saved: Money,
    /// Most first.
    pub by_group: Vec<Share>,
    /// Most first.
    pub by_category: Vec<Share>,
    /// The twelve months ending with the period's, oldest first.
    pub months: Vec<MonthFlow>,
    /// Where expenses end at this pace, while the period is under way.
    pub projected: Option<Money>,
    pub days_elapsed: u32,
    pub days_total: u32,
    /// Against the period before; the largest change first. Empty for
    /// "all".
    pub changes: Vec<CategoryChange>,
    /// Where the period's spending went by name; the most first.
    pub top_names: Vec<NameSpend>,
    /// Over the last twelve months; the largest yearly first.
    pub subscriptions: Vec<Subscription>,
    /// Every day of the period's month (for a calendar).
    pub days: Vec<DaySpend>,
}
