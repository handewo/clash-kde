// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The Rust side of the QML boundary.
//!
//! Every file with a `#[cxx_qt::bridge]` has to live in this directory
//! (QTBUG-93443), and each one has to be listed in `build.rs`.

pub mod backend;
pub mod platform;
