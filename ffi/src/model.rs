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

/// The first day of a week.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum WeekStart {
    Monday,
    Sunday,
    Saturday,
}

impl WeekStart {
    /// As the settings file stores it.
    pub(crate) fn from_u8(value: u8) -> Self {
        match value {
            1 => Self::Sunday,
            2 => Self::Saturday,
            _ => Self::Monday,
        }
    }

    pub(crate) fn to_u8(self) -> u8 {
        match self {
            Self::Monday => 0,
            Self::Sunday => 1,
            Self::Saturday => 2,
        }
    }

    pub(crate) fn weekday(self) -> chrono::Weekday {
        match self {
            Self::Monday => chrono::Weekday::Mon,
            Self::Sunday => chrono::Weekday::Sun,
            Self::Saturday => chrono::Weekday::Sat,
        }
    }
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

/// What part of a budget is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum LimitTarget {
    Category {
        index: u16,
    },
    /// A category type, by its position in `Group::ALL`.
    Group {
        index: u8,
    },
}

/// Part of a budget set aside for a category or a type, within its total.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetLimit {
    pub target: LimitTarget,
    pub amount_cents: i64,
}

/// What the budget form edits.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetInput {
    pub name: String,
    /// More than zero.
    pub amount_cents: i64,
    /// Any period but "all".
    pub period: Period,
    /// What is left of a period adds to the next one.
    pub rollover: bool,
    pub limits: Vec<BudgetLimit>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetInfo {
    pub index: u16,
    pub name: String,
    pub amount_cents: i64,
    pub period: Period,
    pub rollover: bool,
    pub limits: Vec<BudgetLimit>,
}

/// How a budget, or one of its limits, is going.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetLine {
    /// `None` for the budget's total.
    pub target: Option<LimitTarget>,
    /// What can be spent: for the total, the amount plus what rolled over.
    pub planned: Money,
    pub spent: Money,
    /// Below zero once overspent.
    pub left: Money,
}

/// A budget in one of its periods: expenses only, leaving out transfers and
/// movements marked out of budgets.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct BudgetProgress {
    pub budget: BudgetInfo,
    pub first: Day,
    pub last: Day,
    /// Left from the period before, when the budget rolls over.
    pub carried: Money,
    pub total: BudgetLine,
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
}

/// A category's expenses in a period and in the one before.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategoryChange {
    pub category: u16,
    pub now_cents: i64,
    pub before_cents: i64,
}

/// What the Insights page shows for a period. Transfers never count.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Insights {
    pub spent: Money,
    pub income: Money,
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
}
