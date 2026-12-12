// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The runtime the backend runs on.
//!
//! The Qt event loop owns the main thread, so the backend gets a runtime of its
//! own, as Clash Verge Rev's did (at most four workers, twice as many blocking
//! threads). The application installs it with [`AsyncHandler::install`] before
//! it starts the backend.
//!
//! When none is installed — in tests, or wherever the backend runs inside a
//! runtime that already exists — the work goes to the runtime of the thread
//! that asks. That is what the command runner of upstream did, and its tests
//! count on it.

use std::future::Future;
use std::sync::OnceLock;
use tokio::task::JoinHandle;

static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

/// Runs work for the backend.
pub struct AsyncHandler;

impl AsyncHandler {
    /// Installs the runtime. `Err` carries it back if one is already installed.
    pub fn install(runtime: tokio::runtime::Runtime) -> Result<(), tokio::runtime::Runtime> {
        RUNTIME.set(runtime)
    }

    /// Whether a runtime is installed.
    pub fn is_installed() -> bool {
        RUNTIME.get().is_some()
    }

    /// Runs `fut` to completion on a worker. The caller keeps running.
    #[track_caller]
    pub fn spawn<F, Fut>(f: F) -> JoinHandle<()>
    where
        F: FnOnce() -> Fut + Send + 'static,
        Fut: Future<Output = ()> + Send + 'static,
    {
        match RUNTIME.get() {
            Some(runtime) => runtime.spawn(f()),
            None => tokio::spawn(f()),
        }
    }

    /// Starts `driver` on the runtime and hands back the handle it came with.
    #[track_caller]
    pub fn start_driver<H>((handle, driver): (H, impl Future<Output = ()> + Send + 'static)) -> H {
        Self::spawn(move || driver);
        handle
    }

    /// Runs a blocking task on the blocking pool.
    #[track_caller]
    pub fn spawn_blocking<T, F>(f: F) -> JoinHandle<T>
    where
        F: FnOnce() -> T + Send + 'static,
        T: Send + 'static,
    {
        match RUNTIME.get() {
            Some(runtime) => runtime.spawn_blocking(f),
            None => tokio::task::spawn_blocking(f),
        }
    }

    /// Runs `fut` on the calling thread until it completes.
    ///
    /// With an installed runtime, only for threads that are not its workers: the
    /// Qt main thread, or a task on the blocking pool. A worker would deadlock.
    #[track_caller]
    pub fn block_on<Fut>(fut: Fut) -> Fut::Output
    where
        Fut: Future + Send + 'static,
        Fut::Output: Send + 'static,
    {
        match RUNTIME.get() {
            Some(runtime) => runtime.block_on(fut),
            None => tokio::runtime::Handle::current().block_on(fut),
        }
    }
}
