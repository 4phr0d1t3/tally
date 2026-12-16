//! Tally core: data model and local storage. No UI and no runtime dependencies,
//! so it can be reused with any interface or platform.

pub mod backup;
pub mod budget;
pub mod catalog;
pub mod ledger;
pub mod money;
pub mod names;
pub mod palette;
pub mod record;
pub mod recurring;
pub mod settings;
mod store;

pub use budget::{Budgets, Plan};
pub use catalog::{Catalog, Group, Item};
pub use ledger::Ledger;
pub use names::Names;
pub use palette::Palette;
pub use record::{Kind, Record};
pub use recurring::{Recurring, Rule, Schedule};
pub use settings::Settings;
pub use store::cut;
