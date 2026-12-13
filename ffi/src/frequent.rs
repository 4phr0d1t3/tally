//! What a new movement most likely needs: the categories and wallets used
//! most lately, so the form offers them one tap away.

use std::collections::HashMap;

use tally_core::{Group, Kind};

use crate::book::Book;
use crate::dates::now;
use crate::model::MoveKind;

/// How far back uses count: about six months.
const WINDOW_SECONDS: i64 = 183 * 24 * 60 * 60;

#[uniffi::export]
impl Book {
    /// Up to `limit` categories for movements of `kind`, the most used in
    /// the last six months first (the latest use breaks ties). Without
    /// enough of them, the kind's own fill the rest in list order: income's
    /// for income, the others for expenses. Never archived ones; none for
    /// transfers.
    pub fn frequent_categories(&self, kind: MoveKind, limit: u32) -> Vec<u16> {
        let income = match kind {
            MoveKind::Transfer => return Vec::new(),
            MoveKind::Income => true,
            MoveKind::Expense => false,
        };
        let own: Vec<u16> = self
            .categories()
            .into_iter()
            .filter(|c| (c.group == Group::Income as u8) == income)
            .map(|c| c.index)
            .collect();
        let kind = if income { Kind::Income } else { Kind::Expense };
        let since = now() - WINDOW_SECONDS;
        let s = self.lock();
        let uses = s
            .ledger
            .live()
            .filter(|(_, r)| r.kind == kind && r.timestamp >= since && !r.is_starting_balance())
            .map(|(_, r)| (r.category, r.timestamp));
        rank(uses, &own, limit)
    }

    /// Up to `limit` wallets movements of `kind` come from (for transfers,
    /// the one they leave), as [`Book::frequent_categories`] ranks them;
    /// the rest in the user's order fill in.
    pub fn frequent_wallets(&self, kind: MoveKind, limit: u32) -> Vec<u16> {
        let own: Vec<u16> = self.wallets().into_iter().map(|w| w.index).collect();
        let kind = match kind {
            MoveKind::Expense => Kind::Expense,
            MoveKind::Income => Kind::Income,
            MoveKind::Transfer => Kind::Transfer,
        };
        let since = now() - WINDOW_SECONDS;
        let s = self.lock();
        let uses = s
            .ledger
            .live()
            .filter(|(_, r)| r.kind == kind && r.timestamp >= since && !r.is_starting_balance())
            .map(|(_, r)| (r.account, r.timestamp));
        rank(uses, &own, limit)
    }
}

/// The ids in `uses` that are in `own`, by how often they appear, then by
/// the latest; then the rest of `own`, in order, up to `limit`.
fn rank(uses: impl Iterator<Item = (u16, i64)>, own: &[u16], limit: u32) -> Vec<u16> {
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    let mut seen: HashMap<u16, (u32, i64)> = HashMap::new();
    for (id, at) in uses {
        if own.contains(&id) {
            let e = seen.entry(id).or_insert((0, at));
            e.0 += 1;
            e.1 = e.1.max(at);
        }
    }
    let mut ranked: Vec<(u16, (u32, i64))> = seen.into_iter().collect();
    ranked.sort_unstable_by(|(a, (an, al)), (b, (bn, bl))| {
        bn.cmp(an).then(bl.cmp(al)).then(a.cmp(b))
    });
    let mut out: Vec<u16> = ranked.into_iter().map(|(id, _)| id).take(limit).collect();
    for &id in own {
        if out.len() >= limit {
            break;
        }
        if !out.contains(&id) {
            out.push(id);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::rank;

    #[test]
    fn most_used_then_latest_then_the_rest() {
        let uses = [(3, 10), (5, 20), (3, 30), (5, 40), (7, 50), (9, 60)];
        // 9 is not one of `own` (archived, or another kind's).
        let own = [1, 3, 5, 7, 8];
        assert_eq!(rank(uses.into_iter(), &own, 4), [5, 3, 7, 1]);
        assert_eq!(rank(std::iter::empty(), &own, 3), [1, 3, 5]);
        assert_eq!(rank(uses.into_iter(), &own, 10), [5, 3, 7, 1, 8]);
    }
}
