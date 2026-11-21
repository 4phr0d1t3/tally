//! Amounts as integer cents: no floating point, no rounding errors.

use std::fmt::Write;

/// Parses what a person types into cents.
///
/// Accepts `125`, `125.5`, `125.50`, `125,50`, `1,250.50`, `1.250,50` and an
/// optional leading `$`. The last `.` or `,` is the decimal separator when it
/// is followed by one or two digits; otherwise separators split thousands.
/// Returns `None` for anything else, including negative numbers.
#[must_use]
pub fn parse_cents(input: &str) -> Option<i64> {
    let s = input.trim();
    let s = s.strip_prefix('$').unwrap_or(s).trim_start();

    let (whole, frac) = match s.rfind(['.', ',']) {
        Some(i) if s.len() - i - 1 <= 2 => (&s[..i], &s[i + 1..]),
        _ => (s, ""),
    };
    if whole.is_empty() && frac.is_empty() {
        return None;
    }

    let grouped = whole.contains(['.', ',']);
    let mut units: i64 = 0;
    for (i, group) in whole.split(['.', ',']).enumerate() {
        let len_ok = match (grouped, i) {
            (false, _) => true,
            (true, 0) => (1..=3).contains(&group.len()),
            (true, _) => group.len() == 3,
        };
        if !len_ok {
            return None;
        }
        for b in group.bytes() {
            units = units.checked_mul(10)?.checked_add(digit(b)?)?;
        }
    }

    let cents = match frac.as_bytes() {
        [] => 0,
        [d] => digit(*d)? * 10,
        [d1, d2] => digit(*d1)? * 10 + digit(*d2)?,
        _ => return None,
    };
    units.checked_mul(100)?.checked_add(cents)
}

/// Formats cents as `1,234.50`, with a leading `-` when negative.
#[must_use]
pub fn format_cents(cents: i64) -> String {
    group(cents, ',', '.')
}

/// Most digits [`typed_cents`] keeps: 9,999,999,999,999.99 at most, far
/// from overflowing.
pub const TYPED_DIGITS_MAX: usize = 15;

/// Cents from what is typed in an amount field that fills from the right, as
/// in a cash register: every digit counts and anything else is ignored, so
/// `1,230.00`, `1.230,00` and `123000` are all 123,000 cents. Digits past
/// [`TYPED_DIGITS_MAX`] are dropped from the end.
#[must_use]
pub fn typed_cents(input: &str) -> i64 {
    input
        .bytes()
        .filter_map(digit)
        .take(TYPED_DIGITS_MAX)
        .fold(0, |cents, d| cents * 10 + d)
}

/// How a currency writes amounts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Currency {
    pub code: &'static str,
    /// Written before the number, spaces included: `"$"`, `"CHF "`.
    pub prefix: &'static str,
    /// Written after the number, spaces included: `" €"`.
    pub suffix: &'static str,
    pub thousands: char,
    pub decimal: char,
}

/// The currencies the user can pick. The position is stored in the settings:
/// only append.
pub const CURRENCIES: [Currency; 6] = [
    Currency {
        code: "MXN",
        prefix: "$",
        suffix: "",
        thousands: ',',
        decimal: '.',
    },
    Currency {
        code: "USD",
        prefix: "$",
        suffix: "",
        thousands: ',',
        decimal: '.',
    },
    Currency {
        code: "EUR",
        prefix: "",
        suffix: " €",
        thousands: '.',
        decimal: ',',
    },
    Currency {
        code: "GBP",
        prefix: "£",
        suffix: "",
        thousands: ',',
        decimal: '.',
    },
    Currency {
        code: "CHF",
        prefix: "CHF ",
        suffix: "",
        thousands: '\'',
        decimal: '.',
    },
    Currency {
        code: "COP",
        prefix: "$",
        suffix: "",
        thousands: '.',
        decimal: ',',
    },
];

impl Currency {
    /// The currency at `index` in [`CURRENCIES`]; the first one if unknown.
    #[must_use]
    pub fn get(index: u8) -> Self {
        CURRENCIES
            .get(usize::from(index))
            .copied()
            .unwrap_or(CURRENCIES[0])
    }

    /// The number alone: `1,230.00` or `1.230,00`, with a leading `-` when
    /// negative.
    #[must_use]
    pub fn number(&self, cents: i64) -> String {
        group(cents, self.thousands, self.decimal)
    }

    /// The amount with its symbol: `-$1,230.00`, `1.230,00 €`, `CHF 1'230.00`.
    #[must_use]
    pub fn format(&self, cents: i64) -> String {
        let number = self.number(cents.saturating_abs());
        let sign = if cents < 0 { "-" } else { "" };
        format!("{sign}{}{number}{}", self.prefix, self.suffix)
    }
}

/// `cents` with `thousands` between groups of three and `decimal` before the
/// cents.
fn group(cents: i64, thousands: char, decimal: char) -> String {
    let abs = cents.unsigned_abs();
    let units = (abs / 100).to_string();
    let mut out = String::with_capacity(units.len() + units.len() / 3 + 4);
    if cents < 0 {
        out.push('-');
    }
    for (i, ch) in units.chars().enumerate() {
        if i > 0 && (units.len() - i).is_multiple_of(3) {
            out.push(thousands);
        }
        out.push(ch);
    }
    let _ = write!(out, "{decimal}{:02}", abs % 100);
    out
}

fn digit(b: u8) -> Option<i64> {
    b.is_ascii_digit().then(|| i64::from(b - b'0'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_common_inputs() {
        assert_eq!(parse_cents("125"), Some(12_500));
        assert_eq!(parse_cents("125.5"), Some(12_550));
        assert_eq!(parse_cents("125.50"), Some(12_550));
        assert_eq!(parse_cents("125,50"), Some(12_550));
        assert_eq!(parse_cents(" $1,250.50 "), Some(125_050));
        assert_eq!(parse_cents("1.250,50"), Some(125_050));
        assert_eq!(parse_cents("1,250"), Some(125_000));
        assert_eq!(parse_cents("1.250"), Some(125_000));
        assert_eq!(parse_cents("12."), Some(1_200));
        assert_eq!(parse_cents(".5"), Some(50));
    }

    #[test]
    fn rejects_bad_inputs() {
        for bad in [
            "",
            " ",
            "$",
            "abc",
            "-5",
            "1.2345",
            "12,34,5",
            "1,2345.00",
            "1.2.3",
            "5x",
            "99999999999999999999",
        ] {
            assert_eq!(parse_cents(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn formats() {
        assert_eq!(format_cents(0), "0.00");
        assert_eq!(format_cents(5), "0.05");
        assert_eq!(format_cents(12_550), "125.50");
        assert_eq!(format_cents(123_456_789), "1,234,567.89");
        assert_eq!(format_cents(-100_000), "-1,000.00");
        assert_eq!(format_cents(i64::MIN), "-92,233,720,368,547,758.08");
    }

    #[test]
    fn typing_fills_from_the_right() {
        let mxn = Currency::get(0);
        let mut text = String::new();
        let mut shown = Vec::new();
        for key in "123000".chars() {
            text.push(key);
            text = mxn.number(typed_cents(&text));
            shown.push(text.clone());
        }
        assert_eq!(
            shown,
            ["0.01", "0.12", "1.23", "12.30", "123.00", "1,230.00"]
        );
        // Deleting the last digit moves everything back.
        text.pop();
        assert_eq!(mxn.number(typed_cents(&text)), "123.00");
    }

    #[test]
    fn typing_ignores_separators_and_stops_at_the_limit() {
        assert_eq!(typed_cents("1.230,00"), 123_000);
        assert_eq!(typed_cents("CHF 1'230.00"), 123_000);
        assert_eq!(typed_cents(""), 0);
        assert_eq!(typed_cents(&"9".repeat(30)), 999_999_999_999_999);
    }

    #[test]
    fn currencies_write_their_own_way() {
        let [mxn, _, eur, gbp, chf, cop] = CURRENCIES;
        assert_eq!(mxn.format(123_000), "$1,230.00");
        assert_eq!(mxn.format(-123_000), "-$1,230.00");
        assert_eq!(eur.format(123_000), "1.230,00 €");
        assert_eq!(gbp.format(5), "£0.05");
        assert_eq!(chf.format(123_456_700), "CHF 1'234'567.00");
        assert_eq!(cop.number(123_000), "1.230,00");
        assert_eq!(Currency::get(200), mxn);
    }
}
