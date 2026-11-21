fn main() {
    // Translations live in translations/<lang>/LC_MESSAGES/tally.po and are
    // compiled into the binary. At startup Slint picks the one matching the
    // system language; English (the text in the .slint files) is the fallback.
    // Cupertino everywhere, so Windows shows what the iPhone will show.
    let config = slint_build::CompilerConfiguration::new()
        .with_style("cupertino".into())
        .with_bundled_translations("translations");
    slint_build::compile_with_config("ui/app.slint", config)
        .expect("failed to compile the Slint UI");
    // Slint only asks to be rerun when the .slint files change: without this,
    // a change to a translation alone would not reach the binary.
    println!("cargo:rerun-if-changed=translations");
}
