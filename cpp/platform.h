// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include "rust/cxx.h"

#include <cstdint>

// The Qt and KDE pieces that cxx-qt-lib does not expose. Every function here
// has to be called on the Qt GUI thread.
namespace clash_kde {

void
setQuitOnLastWindowClosed(bool value);

void
exitApp(::std::int32_t code);

// 0 visible and focused, 1 visible and unfocused, 2 minimised, 3 hidden, 4 no window.
::std::int32_t
mainWindowState();

void
showMainWindow(bool activate);

void
hideMainWindow();

// Selects the Breeze icon theme when the platform did not select one, as
// happens under the offscreen and xvfb platforms. A no-op in a Plasma session.
void
ensureIconTheme();

// Sets the icon of every window from PNG bytes, for sessions where no icon
// theme provides the application icon yet.
void
setApplicationIcon(::rust::Slice<const ::std::uint8_t> png);

// Renders the main window into a PNG; false when there is no window yet.
bool
grabMainWindow(::rust::String path);

// Sets QCoreApplication's metadata so QtCore.Settings can persist preferences.
void
setApplicationIdentity(::rust::Str appName, ::rust::Str orgName, ::rust::Str orgDomain);

// Copies UTF-8 text to the session clipboard.
void
setClipboardText(::rust::Str text);

// Makes the whole application use the colours of one of two colour schemes
// ("light" takes `lightScheme`, "dark" takes `darkScheme`: KDE colour scheme
// files) or the session's colours again (anything else). The colours are
// saved with the application's own settings, so the choice stands at the next
// start until this says otherwise.
void
setColorScheme(::rust::Str mode, ::rust::Str lightScheme, ::rust::Str darkScheme);

// Keeps the layout left-to-right for every language, as Clash Verge Rev does.
// Qt mirrors an application whose process locale reads right to left (Arabic,
// Persian), and the tables and the sidebar of this application place things
// by coordinates, so they would end up half mirrored. Call once on the Qt
// thread, after the application exists and before the UI is loaded.
void
keepLeftToRight();

// Loads Qt's and Kirigami's own translation catalogs for the process locale:
// the texts the application does not translate itself (standard buttons,
// search fields). Call once on the Qt thread, after the application exists
// and before the UI is loaded.
void
installQtTranslations();

} // namespace clash_kde
