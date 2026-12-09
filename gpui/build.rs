fn main() {
    println!("cargo:rerun-if-changed=native/contacts.m");
    cc::Build::new()
        .file("native/contacts.m")
        .flag("-fobjc-arc")
        .flag("-fblocks")
        .compile("recount_contacts");
    println!("cargo:rustc-link-lib=framework=Contacts");
    println!("cargo:rustc-link-lib=framework=Foundation");
}
