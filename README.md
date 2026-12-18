# Money Tally

A simple, fast personal finance app for iPhone. Everything stays on your device: no account, no ads, no tracking.

## Features

- Expenses, income and transfers, grouped by day
- Wallets with their balance: cash, cards, debts and savings
- Categories grouped by type, with your own names, icons and colors
- Recurring movements, with optional notifications
- A monthly budget by category or by type
- Insights: where your money goes, 12 months of income and spending, and comparisons with the period before
- Lock with Face ID, Touch ID or your passcode
- Backup and restore, and CSV export
- An "Add movement" action for the Shortcuts app
- 9 languages and many currencies

## How it is built

- **Rust** for the data and the logic: `core/` stores everything in small binary files of fixed-size records, with no runtime dependencies; `ffi/` is what the app sees.
- **SwiftUI** for the interface, with Apple's own components (`ios/`).
- **[UniFFI](https://github.com/mozilla/uniffi-rs)** generates the Swift side of the Rust code.
- **GitHub Actions** builds it on macOS, signs it and uploads it to TestFlight (`.github/workflows/ios.yml`).

## Commands

```
cargo test
cargo build --release
cargo bench -p tally-core
```

## License

All rights reserved. The code is public to read, but it may not be copied, modified or distributed without permission.
