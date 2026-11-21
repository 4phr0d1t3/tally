//! Draws the UI, without a window, at the sizes of recent iPhones and of the
//! foldable one, with sample data. For each size it writes one BMP with every
//! state side by side: the tabs, the settings pages and every sheet.
//!
//! `cargo run -p tally --example screens -- <output dir>`
//!
//! Each device gets Apple's safe area insets, and its notch, Dynamic Island
//! or camera hole and home indicator are drawn in black on top, to see that
//! nothing important is under them.

use std::rc::Rc;
use std::time::Duration;

use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Platform, WindowAdapter, WindowEvent};
use slint::{ComponentHandle, ModelRc, PhysicalSize, PlatformError, Rgb8Pixel, VecModel};

slint::include_modules!();

/// What covers the top of the screen (the left side, in landscape).
#[derive(Clone, Copy)]
enum Cutout {
    Notch,
    Island,
    Hole,
    /// iOS 27.1 on iPhone Duo: the Dynamic Island stands on the right edge.
    SideIsland,
}

struct Device {
    name: &'static str,
    /// In points.
    w: u32,
    h: u32,
    cutout: Cutout,
    /// Top, left, right, bottom, in points.
    insets: [u16; 4],
}

impl Device {
    fn landscape(&self) -> bool {
        self.w > self.h
    }
}

/// Apple's safe areas: 47 (notch) or 62 (Dynamic Island) on top in portrait,
/// on both sides in landscape; 34 below in portrait, 21 in landscape.
const fn portrait(name: &'static str, w: u32, h: u32, cutout: Cutout, top: u16) -> Device {
    Device {
        name,
        w,
        h,
        cutout,
        insets: [top, 0, 0, 34],
    }
}

const fn landscape(name: &'static str, w: u32, h: u32, cutout: Cutout, side: u16) -> Device {
    Device {
        name,
        w,
        h,
        cutout,
        insets: [0, side, side, 21],
    }
}

const DEVICES: [Device; 11] = [
    portrait("17e", 390, 844, Cutout::Notch, 47),
    landscape("17e-landscape", 844, 390, Cutout::Notch, 47),
    portrait("17-pro", 402, 874, Cutout::Island, 62),
    portrait("air", 420, 912, Cutout::Island, 62),
    portrait("17-pro-max", 440, 956, Cutout::Island, 62),
    landscape("17-pro-max-landscape", 956, 440, Cutout::Island, 62),
    // Foldable: leaked pixel sizes at @3x and a camera hole, not official.
    // Its insets are guesses: like an iPhone with a hole (48).
    portrait("fold-outer", 474, 696, Cutout::Hole, 48),
    landscape("fold-outer-landscape", 696, 474, Cutout::Hole, 48),
    portrait("fold-inner", 640, 904, Cutout::Hole, 48),
    landscape("fold-inner-landscape", 904, 640, Cutout::Hole, 48),
    // iOS 27.1 moves the system bars of the outer display to the right side;
    // its size and insets are guesses.
    Device {
        name: "duo-outer-ios27",
        w: 474,
        h: 696,
        cutout: Cutout::SideIsland,
        insets: [16, 0, 54, 20],
    },
];

struct Headless(Rc<MinimalSoftwareWindow>);

impl Platform for Headless {
    fn create_window_adapter(&self) -> Result<Rc<dyn WindowAdapter>, PlatformError> {
        Ok(self.0.clone())
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let out = std::path::PathBuf::from(std::env::args().nth(1).unwrap_or_else(|| ".".into()));
    std::fs::create_dir_all(&out)?;

    let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Headless(window.clone())))
        .map_err(|e| format!("{e:?}"))?;
    let ui = AppWindow::new()?;
    sample_data(&ui);
    ui.show()?;
    window.dispatch_event(WindowEvent::ScaleFactorChanged { scale_factor: 1.0 });

    for d in &DEVICES {
        let (name, w, h) = (d.name, d.w, d.h);
        let [top, left, right, bottom] = d.insets.map(f32::from);
        ui.set_inset_top(top);
        ui.set_inset_left(left);
        ui.set_inset_right(right);
        ui.set_inset_bottom(bottom);
        let mut shots = Vec::new();
        // Movements, wallets, settings, the new movement sheet, the category
        // picker over it, the wallet, category, period and currency sheets,
        // and the categories, types and type pages of settings.
        for state in 0..12 {
            ui.set_tab(state.min(2));
            ui.set_settings_page(match state {
                9 => 1,
                10 | 11 => 2,
                _ => 0,
            });
            window.set_size(PhysicalSize::new(w, h));
            if state == 3 {
                ui.set_tab(0);
                settle(&window);
                ui.invoke_new_movement();
                // As if editing one, so the delete button shows too.
                ui.global::<Tally>().set_editing_movement(0);
            }
            if state == 4 {
                ui.set_tab(0);
                ui.invoke_pick(0);
            }
            if state >= 5 {
                ui.invoke_close_sheet();
                settle(&window);
                match state {
                    5 => ui.invoke_new_wallet(),
                    6 => ui.invoke_new_category(),
                    7 => ui.invoke_pick_period(),
                    8 => ui.invoke_open_sheet(4),
                    11 => ui.invoke_edit_group(2),
                    _ => {}
                }
            }
            let mut shot = render(&window, w, h);
            draw_hardware(&mut shot, d);
            shots.push(shot);
        }
        ui.invoke_close_sheet();
        write_bmp(&out.join(format!("{name}.bmp")), &shots, w, h)?;
        println!("{name}: {w}x{h}");
    }
    Ok(())
}

/// Lets change handlers and animations (the sheet slides in) finish.
fn settle(window: &MinimalSoftwareWindow) {
    for _ in 0..8 {
        slint::platform::update_timers_and_animations();
        window.request_redraw();
        window.draw_if_needed(|_| {});
        std::thread::sleep(Duration::from_millis(50));
    }
}

fn render(window: &MinimalSoftwareWindow, w: u32, h: u32) -> Vec<Rgb8Pixel> {
    settle(window);
    let mut buf = vec![Rgb8Pixel::new(0, 0, 0); (w * h) as usize];
    window.request_redraw();
    window.draw_if_needed(|r| {
        r.render(&mut buf, w as usize);
    });
    buf
}

/// The cutout and the home indicator, in black.
fn draw_hardware(buf: &mut [Rgb8Pixel], d: &Device) {
    // Portrait sizes: width, height, distance from the top edge.
    let (cw, ch, gap) = match d.cutout {
        Cutout::Island | Cutout::SideIsland => (126, 37, 11),
        Cutout::Notch => (162, 34, 0),
        Cutout::Hole => (12, 12, 14),
    };
    let radius = ch / 2;
    if let Cutout::SideIsland = d.cutout {
        // Standing on the right edge, near the top.
        fill_round_rect(buf, d.w, (d.w - gap - ch, 24), (ch, cw), radius);
        fill_round_rect(buf, d.w, ((d.w - 134) / 2, d.h - 13), (134, 5), 2);
    } else if d.landscape() {
        // On the left side, centered vertically.
        fill_round_rect(buf, d.w, (gap, (d.h - cw) / 2), (ch, cw), radius);
        fill_round_rect(buf, d.w, ((d.w - 200) / 2, d.h - 10), (200, 5), 2);
    } else {
        fill_round_rect(buf, d.w, ((d.w - cw) / 2, gap), (cw, ch), radius);
        fill_round_rect(buf, d.w, ((d.w - 134) / 2, d.h - 13), (134, 5), 2);
    }
}

/// Fills a rectangle at `at` of `size`, with corners of `radius`, in black.
fn fill_round_rect(
    buf: &mut [Rgb8Pixel],
    stride: u32,
    at: (u32, u32),
    size: (u32, u32),
    radius: u32,
) {
    let (width, height) = (i64::from(size.0), i64::from(size.1));
    let r = i64::from(radius).min((width.min(height) - 1) / 2);
    for row in 0..height {
        for col in 0..width {
            // Distance into the nearest corner's circle.
            let dx = col.clamp(r, width - 1 - r) - col;
            let dy = row.clamp(r, height - 1 - r) - row;
            if dx * dx + dy * dy <= r * r {
                let index = (i64::from(at.1) + row) * i64::from(stride) + i64::from(at.0) + col;
                if let Some(p) = usize::try_from(index).ok().and_then(|i| buf.get_mut(i)) {
                    *p = Rgb8Pixel::new(0, 0, 0);
                }
            }
        }
    }
}

/// The shots side by side, 8 px apart, as a 24-bit BMP.
fn write_bmp(
    path: &std::path::Path,
    shots: &[Vec<Rgb8Pixel>],
    w: u32,
    h: u32,
) -> std::io::Result<()> {
    let gap = 8;
    let count = u32::try_from(shots.len()).unwrap_or(u32::MAX);
    let total_w = count * (w + gap) - gap;
    let row = (total_w * 3).div_ceil(4) * 4;
    let size = 54 + row * h;
    let mut b = Vec::with_capacity(size as usize);
    b.extend_from_slice(b"BM");
    b.extend_from_slice(&size.to_le_bytes());
    b.extend_from_slice(&[0; 4]);
    b.extend_from_slice(&54u32.to_le_bytes());
    b.extend_from_slice(&40u32.to_le_bytes());
    b.extend_from_slice(&total_w.to_le_bytes());
    b.extend_from_slice(&h.to_le_bytes());
    b.extend_from_slice(&1u16.to_le_bytes());
    b.extend_from_slice(&24u16.to_le_bytes());
    b.extend_from_slice(&[0; 24]);
    // Bottom-up rows of BGR.
    for y in (0..h).rev() {
        let start = b.len();
        for (i, shot) in shots.iter().enumerate() {
            if i > 0 {
                b.extend(std::iter::repeat_n(128, (gap * 3) as usize));
            }
            for p in &shot[(y * w) as usize..((y + 1) * w) as usize] {
                b.extend_from_slice(&[p.b, p.g, p.r]);
            }
        }
        b.resize(start + row as usize, 0);
    }
    std::fs::write(path, b)
}

#[allow(clippy::too_many_lines)] // Plain data, easier to read in one place.
fn sample_data(ui: &AppWindow) {
    let t = ui.global::<Tally>();
    let day = |relative, weekday, d| Day {
        relative,
        weekday,
        day: d,
        month: 11,
        year: 2026,
        show_year: false,
    };
    let entry = |kind, amount: &str, title: &str, detail: &str, (icon, group)| Entry {
        kind,
        amount: amount.into(),
        title: title.into(),
        detail: detail.into(),
        icon,
        group,
        ..Entry::default()
    };
    let mut entries = Vec::new();
    for (d, rel, wd, total, gain) in [
        (21, 0, 5, "$470.50", false),
        (20, 1, 4, "+$11,880.00", true),
        (19, 2, 3, "$125.00", false),
        (17, 2, 1, "$2,300.00", false),
    ] {
        let rows = [
            entry(
                MoveKind::Expense,
                "$350.50",
                "Groceries",
                "Santander débito",
                (9, 2),
            ),
            entry(
                MoveKind::Expense,
                "$120.00",
                "Uber to the airport at night",
                "Uber · Santander Crédito Oro",
                (12, 3),
            ),
            entry(
                MoveKind::Income,
                "+$12,000.00",
                "Salary",
                "Nómina",
                (29, 10),
            ),
            entry(
                MoveKind::Transfer,
                "$2,000.00",
                "",
                "Nómina → Ahorro",
                (35, -2),
            ),
        ];
        for (n, mut row) in rows.into_iter().enumerate() {
            if n == 0 {
                row.first = true;
                row.date = day(rel, wd, d);
                row.day_total = total.into();
                row.day_gain = gain;
            }
            entries.push(row);
        }
    }
    t.set_entries(ModelRc::new(VecModel::from(entries)));

    // Name, balance, icon, color.
    let wallets = [
        ("Cash", "$1,250.00", 4, 4),
        ("Santander débito", "$18,430.75", 3, 1),
        ("Santander Crédito Oro", "-$4,120.30", 2, 1),
        ("Ahorro", "$52,000.00", 8, 6),
    ];
    t.set_wallets(ModelRc::new(VecModel::from(
        wallets
            .iter()
            .map(|(n, b, icon, color)| WalletRow {
                name: (*n).into(),
                balance: (*b).into(),
                negative: b.starts_with('-'),
                icon: *icon,
                color: *color,
            })
            .collect::<Vec<_>>(),
    )));
    t.set_balance("$67,560.45".into());

    // Name, group, icon.
    let categories = [
        ("Rent", 1, 5),
        ("Maintenance", 1, 31),
        ("Groceries", 2, 9),
        ("Restaurants", 2, 10),
        ("Coffee", 2, 11),
        ("Uber", 3, 12),
        ("Metro", 3, 13),
        ("Parking", 3, 14),
        ("Cinema", 4, 15),
        ("Bowling", 4, 16),
        ("Billiards", 4, 17),
        ("Concerts", 4, 18),
        ("Streaming", 4, 19),
        ("Gym", 5, 22),
        ("Other", 0, 0),
    ];
    t.set_categories(ModelRc::new(VecModel::from(
        categories
            .iter()
            .enumerate()
            .map(|(i, (n, g, icon))| CategoryRow {
                name: (*n).into(),
                group: *g,
                first: i == 0 || categories[i - 1].1 != *g,
                locked: *g == 0,
                icon: *icon,
            })
            .collect::<Vec<_>>(),
    )));
    let choices: Vec<Choice> = categories
        .iter()
        .zip(0..)
        .map(|((n, g, icon), row)| Choice {
            name: (*n).into(),
            icon: *icon,
            group: *g,
            row,
        })
        .collect();
    let sections: Vec<ChoiceSection> = choices
        .chunk_by(|a, b| a.group == b.group)
        .map(|same| ChoiceSection {
            group: same[0].group,
            items: ModelRc::new(VecModel::from(same.to_vec())),
        })
        .collect();
    t.set_expense_categories(ModelRc::new(VecModel::from(choices)));
    t.set_expense_sections(ModelRc::new(VecModel::from(sections)));
    t.set_category_index(2);

    let today = Date {
        year: 2026,
        month: 11,
        day: 21,
    };
    t.set_today(today.clone());
    t.set_date_input(today);
    t.set_period_kind(2);
    t.set_period_start(day(2, 6, 1));
    t.set_period_end(day(2, 0, 30));
    t.set_name_max(32);
    t.set_item_max(24);
    t.on_cut(|text, _| text);
    t.set_currency_prefix("$".into());
    t.set_group_names(ModelRc::new(VecModel::from(vec![
        slint::SharedString::new();
        12
    ])));
    t.set_group_colors(ui.get_default_group_colors());
    t.set_currencies(ModelRc::new(VecModel::from(
        ["MXN · $", "USD · $", "EUR · €", "GBP · £", "CHF", "COP · $"]
            .map(slint::SharedString::from)
            .to_vec(),
    )));
    t.on_day_of(move |_| day(0, 5, 21));
}
