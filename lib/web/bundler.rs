/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#![no_std]

use core::ffi::{c_char, CStr};
use core::panic::PanicInfo;
use core::ptr;
use core::slice;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[no_mangle]
pub extern "C" fn rust_eh_personality() {}

#[repr(C)]
#[allow(private_interfaces)]
struct WebAsset {
    pub path: *const c_char,
    pub mime: *const c_char,
    pub data: *const u8,
    pub len: usize,
}

#[repr(C)]
#[allow(private_interfaces)]
#[allow(non_snake_case)]
struct WebNamespace {
    pub assets: *const WebAsset,
    pub count: usize,
    pub GetAsset: Option<unsafe extern "C" fn(path: CString) -> *const WebAsset>,
}

#[repr(C)]
#[derive(Debug, Copy, Clone)]
#[allow(private_interfaces)]
struct CString {
    pub data: *mut c_char,
    pub len: usize,
}

#[no_mangle]
#[allow(private_interfaces)]
unsafe extern "C" fn web_get_asset(path: CString) -> *const WebAsset {
    if path.data.is_null() {
        return ptr::null();
    }

    let target = slice::from_raw_parts(path.data as *const u8, path.len);

    for asset in ASSETS {
        if asset.path.is_null() {
            continue;
        }
        let asset_path = CStr::from_ptr(asset.path).to_bytes();

        if asset_path.get(..path.len) == Some(target) {
            return asset as *const WebAsset;
        }
    }

    ptr::null()
}

// Pointers refer to immutable static storage.
unsafe impl Sync for WebAsset {}
unsafe impl Sync for WebNamespace {}

include!(concat!(env!("OUT_DIR"), "/assets.rs"));

#[no_mangle]
#[allow(private_interfaces)]
pub static Web: WebNamespace = WebNamespace {
    assets: ASSETS.as_ptr(),
    count: ASSETS.len(),
    GetAsset: Some(web_get_asset),
};
