// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The handle to the Qt main thread.
//!
//! The backend runs on its own threads and is not allowed to touch Qt. Anything
//! that must happen on the GUI thread — emitting a signal, showing the window,
//! quitting — goes through [`queue`].

use crate::bridge::backend::qobject::Backend;
use core::pin::Pin;
use cxx_qt::{CxxQtThread, Threading};
use std::sync::Mutex;

static HANDLE: Mutex<Option<CxxQtThread<Backend>>> = Mutex::new(None);

/// Records the thread handle of the `Backend` singleton. Called once, when QML
/// creates the singleton.
pub fn install(backend: &Backend) {
    *HANDLE.lock().unwrap_or_else(|error| error.into_inner()) = Some(backend.qt_thread());
}

/// Whether the `Backend` singleton exists, i.e. the UI has been loaded.
pub fn is_installed() -> bool {
    HANDLE.lock().unwrap_or_else(|error| error.into_inner()).is_some()
}

/// Runs a closure on the Qt main thread with the `Backend` singleton.
///
/// Returns false when it could not be queued: the UI is not loaded yet, or it
/// has been destroyed. The closure must not block.
pub fn queue(f: impl FnOnce(Pin<&mut Backend>) + Send + 'static) -> bool {
    let handle = HANDLE.lock().unwrap_or_else(|error| error.into_inner());
    handle.as_ref().is_some_and(|thread| thread.queue(f).is_ok())
}
