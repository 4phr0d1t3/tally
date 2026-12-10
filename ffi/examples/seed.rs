//! Fills a new data folder with the app's made-up data (about a year and a
//! half of movements and a budget, in English), to see how it looks with
//! real use:
//!
//! ```text
//! cargo run -p tally-ffi --example seed -- <folder>
//! (copy it into the app's folder on a simulator or phone to try it)
//! ```
//!
//! Refuses a folder that already has a ledger, so it never touches real data.
//! On `TestFlight` builds, Settings has the same data under "Sample data".

use std::error::Error;
use std::path::PathBuf;

use tally_ffi::{Book, Period, english_sample};

fn main() -> Result<(), Box<dyn Error>> {
    let dir = PathBuf::from(std::env::args().nth(1).ok_or("usage: seed <folder>")?);
    if dir.join("ledger.tly").exists() {
        return Err(format!("{} already has data; pick an empty folder", dir.display()).into());
    }
    let (defaults, names) = english_sample();
    let book = Book::open_sample(dir.to_string_lossy().into_owned(), defaults, names)?;
    let days = book.days(Period::All, book.today());
    let movements: usize = days.iter().map(|d| d.movements.len()).sum();
    println!(
        "{movements} movements on {} days in {}",
        days.len(),
        dir.display()
    );
    Ok(())
}
