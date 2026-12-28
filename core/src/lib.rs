//! BiliView core.
//!
//! Rust owns request signing, response normalization, session keys and the
//! small amount of app state that must survive page swaps. UIKit owns pixels
//! and input. The C ABI lives in `ffi.rs`; every exported string is allocated
//! by Rust and released with `bili_string_free`.

mod blur;
mod cdn;
mod comment;
mod content;
mod danmaku;
mod dash;
mod diagnostics;
mod dock;
mod ffi;
mod json;
mod login;
mod md5;
mod media;
mod model;
mod player;
mod qr;
mod router;
mod social;
mod startup;
mod state;
mod theme_schedule;
mod update;
mod wbi;

pub use ffi::*;

#[cfg(test)]
pub(crate) static TEST_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
