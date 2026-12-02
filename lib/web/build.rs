/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

use std::env;
use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::SystemTime;

fn collect_files(dir: &Path, out: &mut Vec<PathBuf>) {
    for entry in fs::read_dir(dir).expect("failed to read dist dir") {
        let path = entry.unwrap().path();
        if path.is_dir() {
            collect_files(&path, out);
        } else {
            out.push(path);
        }
    }
}

fn mime_for(path: &Path) -> &'static str {
    match path.extension().and_then(|e| e.to_str()) {
        Some("html") => "text/html; charset=utf-8\0",
        Some("js" | "mjs") => "application/javascript; charset=utf-8\0",
        Some("css") => "text/css; charset=utf-8\0",
        Some("json") => "application/json; charset=utf-8\0",
        Some("svg") => "image/svg+xml\0",
        Some("png") => "image/png\0",
        Some("jpg" | "jpeg") => "image/jpeg\0",
        Some("webp") => "image/webp\0",
        Some("ico") => "image/x-icon\0",
        Some("woff2") => "font/woff2\0",
        Some("wasm") => "application/wasm\0",
        _ => "application/octet-stream\0",
    }
}

fn mtime(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).ok()?.modified().ok()
}

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let bundler_rs = PathBuf::from(env::var("BUNDLER_RS").unwrap());
    let bundler_lib = PathBuf::from(env::var("BUNDLER_LIB").unwrap());
    let rustc = env::var("RUSTC").unwrap();

    let dist_dir = manifest_dir.join("dist");
    let mut files = Vec::new();
    collect_files(&dist_dir, &mut files);
    files.sort();

    let mut content = String::from("static ASSETS: &[WebAsset] = &[\n");
    for abs_path in &files {
        let rel = abs_path.strip_prefix(&dist_dir).unwrap();
        let web_path = format!("/{}\0", rel.to_string_lossy().replace('\\', "/"));
        let mime = mime_for(abs_path);

        writeln!(
            content,
            "    WebAsset {{ path: {:?}.as_ptr().cast(), mime: {:?}.as_ptr().cast(), data: include_bytes!({:?}).as_ptr(), len: include_bytes!({:?}).len() }},",
            web_path, mime, abs_path, abs_path,
        )
        .unwrap();
    }
    content.push_str("];\n");

    let assets_rs = out_dir.join("assets.rs");
    let assets_changed = fs::read_to_string(&assets_rs).ok().as_deref() != Some(&content);
    if assets_changed {
        fs::write(&assets_rs, content).expect("failed to write assets.rs");
    }

    // Recompile only if libweb_bundler.a is missing or older than any input
    let lib_mtime = mtime(&bundler_lib);
    let needs_rebuild = assets_changed
        || lib_mtime.is_none()
        || mtime(&bundler_rs) > lib_mtime
        || files.iter().any(|f| mtime(f) > lib_mtime);

    if needs_rebuild {
        let status = Command::new(&rustc)
            .env("OUT_DIR", &out_dir)
            .args([
                "--crate-type=staticlib",
                "--crate-name=web_bundler",
                "-C",
                "panic=abort",
                "-O",
            ])
            .arg(&bundler_rs)
            .arg("-o")
            .arg(&bundler_lib)
            .status()
            .expect("failed to invoke rustc");

        if !status.success() {
            std::process::exit(status.code().unwrap_or(1));
        }
    }
}
