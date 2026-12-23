// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

#include "clash-kde/platform.h"

#include <KConfig>
#include <KConfigBase>
#include <KConfigGroup>
#include <KSharedConfig>
#include <QtDBus/QDBusConnection>
#include <QtDBus/QDBusMessage>
#include <QtCore/QCoreApplication>
#include <QtCore/QDebug>
#include <QtCore/QDir>
#include <QtCore/QEvent>
#include <QtCore/QFile>
#include <QtCore/QFileInfo>
#include <QtCore/QList>
#include <QtCore/QMap>
#include <QtCore/QObject>
#include <QtCore/QRegularExpression>
#include <QtCore/QSet>
#include <QtCore/QStandardPaths>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtCore/QTemporaryFile>
#include <QtGui/QColor>
#include <QtGui/QGuiApplication>
#include <QtGui/QPalette>

#include <memory>

namespace clash_kde {

namespace {

// How the theme setting reaches the whole application. Kirigami's colours, the
// icons and the palette each have a source of their own, and none is the
// override Qt 6 offers for it (QStyleHints::setColorScheme), which no platform
// theme on Linux acts on:
//
// - Kirigami's colours come from KDE's KColorScheme, which reads the colours
//   from the application's configuration: its own file (`clash-kderc`) over
//   the session's `kdeglobals`. So the colours of the chosen scheme are saved
//   in that file, where they rank above the session's. They are still there
//   at the next start, and whatever makes the application read its settings
//   again reads them again.
// - The icons take their colours from Kirigami's.
// - The palette is set here from a table, because the platform theme's own is
//   the session's. Under Plasma the KDE platform theme is told that the
//   colours changed, which makes it read the palette from the application's
//   file too.
// - The KDE platform theme hands the path in `KDE_COLOR_SCHEME_PATH` to the
//   window manager, which paints the title bar from that colour scheme file:
//   the scheme is written to a temporary file, and that path is named.

//! A colour role of a Breeze scheme in every colour group: what KDE's
//! KColorScheme::createApplicationPalette makes of the scheme's file
//! (KDE Frameworks 6.24).
struct PaletteRole
{
  QPalette::ColorRole role;
  const char* active;
  const char* disabled;
  const char* inactive;
};

constexpr PaletteRole kBreezeLight[] = {
    {QPalette::Window, "#eff0f1", "#e3e5e7", "#eff0f1"},
    {QPalette::WindowText, "#232629", "#a0a1a3", "#232629"},
    {QPalette::Base, "#ffffff", "#f3f3f3", "#ffffff"},
    {QPalette::AlternateBase, "#f7f7f7", "#ebebeb", "#f7f7f7"},
    {QPalette::ToolTipBase, "#f7f7f7", "#f7f7f7", "#f7f7f7"},
    {QPalette::ToolTipText, "#232629", "#232629", "#232629"},
    {QPalette::PlaceholderText, "#707d8a", "#c2c8ce", "#707d8a"},
    {QPalette::Text, "#232629", "#aaabac", "#232629"},
    {QPalette::Button, "#fcfcfc", "#f0f0f0", "#fcfcfc"},
    {QPalette::ButtonText, "#232629", "#a8a9aa", "#232629"},
    {QPalette::BrightText, "#ffffff", "#ffffff", "#ffffff"},
    {QPalette::Light, "#ffffff", "#ffffff", "#ffffff"},
    {QPalette::Midlight, "#f6f7f7", "#ebedee", "#f6f7f7"},
    {QPalette::Mid, "#c4c8cc", "#bbc0c5", "#c4c8cc"},
    {QPalette::Dark, "#888e93", "#82878c", "#888e93"},
    {QPalette::Shadow, "#474a4c", "#474a4c", "#474a4c"},
    {QPalette::Highlight, "#3daee9", "#e3e5e7", "#c2e0f5"},
    {QPalette::HighlightedText, "#ffffff", "#a0a1a3", "#232629"},
    {QPalette::Link, "#2980b9", "#a3cae2", "#2980b9"},
    {QPalette::LinkVisited, "#9b59b6", "#d6bae1", "#9b59b6"},
};

constexpr PaletteRole kBreezeDark[] = {
    {QPalette::Window, "#202326", "#1f2124", "#202326"},
    {QPalette::WindowText, "#fcfcfc", "#686a6c", "#fcfcfc"},
    {QPalette::Base, "#141618", "#131517", "#141618"},
    {QPalette::AlternateBase, "#1d1f22", "#1c1e20", "#1d1f22"},
    {QPalette::ToolTipBase, "#292c30", "#292c30", "#292c30"},
    {QPalette::ToolTipText, "#fcfcfc", "#fcfcfc", "#fcfcfc"},
    {QPalette::PlaceholderText, "#a1a9b1", "#42464a", "#a1a9b1"},
    {QPalette::Text, "#fcfcfc", "#606263", "#fcfcfc"},
    {QPalette::Button, "#292c30", "#272a2e", "#292c30"},
    {QPalette::ButtonText, "#fcfcfc", "#6d6f72", "#fcfcfc"},
    {QPalette::BrightText, "#ffffff", "#ffffff", "#ffffff"},
    {QPalette::Light, "#393e43", "#383d42", "#393e43"},
    {QPalette::Midlight, "#2e3337", "#2d3136", "#2e3337"},
    {QPalette::Mid, "#1c1f21", "#1b1d20", "#1c1f21"},
    {QPalette::Dark, "#131516", "#121415", "#131516"},
    {QPalette::Shadow, "#0e0f10", "#0d0e0f", "#0e0f10"},
    {QPalette::Highlight, "#3daee9", "#1f2124", "#1b4155"},
    {QPalette::HighlightedText, "#fcfcfc", "#686a6c", "#fcfcfc"},
    {QPalette::Link, "#1d99f3", "#164160", "#1d99f3"},
    {QPalette::LinkVisited, "#9b59b6", "#402b4c", "#9b59b6"},
};

template<std::size_t N>
QPalette
paletteOf(const PaletteRole (&roles)[N])
{
  QPalette palette;
  for (const PaletteRole& role : roles) {
    palette.setColor(QPalette::Active, role.role, QColor(role.active));
    palette.setColor(QPalette::Disabled, role.role, QColor(role.disabled));
    palette.setColor(QPalette::Inactive, role.role, QColor(role.inactive));
  }
  return palette;
}

enum class Mode
{
  System,
  Light,
  Dark
};

QGuiApplication*
guiApplication()
{
  return static_cast<QGuiApplication*>(QCoreApplication::instance());
}

//! An entry of a colour scheme file.
struct Entry
{
  //! As written between the brackets, a group in a group included:
  //! "Colors:Header][Inactive".
  QString group;
  QString key;
  QString value;
};

QList<Entry>
parseScheme(const QString& text)
{
  QList<Entry> entries;
  QString group;
  for (const QString& raw : text.split(QLatin1Char('\n'))) {
    const QString line = raw.trimmed();
    if (line.isEmpty() || line.startsWith(QLatin1Char('#')) || line.startsWith(QLatin1Char(';'))) {
      continue;
    }
    if (line.startsWith(QLatin1Char('['))) {
      group = line.mid(1, line.lastIndexOf(QLatin1Char(']')) - 1);
      continue;
    }
    const auto equals = line.indexOf(QLatin1Char('='));
    if (equals > 0 && !group.isEmpty()) {
      entries.append(Entry{group, line.left(equals).trimmed(), line.mid(equals + 1).trimmed()});
    }
  }
  return entries;
}

bool
isColourGroup(const QString& group)
{
  return group.startsWith(QLatin1String("Colors:")) || group.startsWith(QLatin1String("ColorEffects:"));
}

//! The group a scheme file names, made when it is a group in a group.
KConfigGroup
groupIn(const KSharedConfig::Ptr& config, const QString& path)
{
  const QStringList parts = path.split(QLatin1String("]["));
  KConfigGroup group(config, parts.first());
  for (int i = 1; i < parts.size(); ++i) {
    group = group.group(parts.at(i));
  }
  return group;
}

//! Saves every colour of a scheme with the application's own settings, where
//! it ranks above the session's. An entry whose value is already the one
//! written is not written again.
void
saveColours(const KSharedConfig::Ptr& own, const QList<Entry>& scheme)
{
  for (const Entry& entry : scheme) {
    if (isColourGroup(entry.group)) {
      groupIn(own, entry.group).writeEntry(entry.key.toUtf8().constData(), entry.value);
    }
  }
  own->sync();
}

//! Takes the colours the schemes hold out of the application's own settings
//! file, so that the session's show through again. Returns whether there were
//! any.
bool
takeColoursOut(const KSharedConfig::Ptr& own, const QList<QList<Entry>>& schemes)
{
  // The groups and keys the schemes hold, for an entry is only taken out when a scheme put it there.
  QMap<QString, QSet<QString>> known;
  for (const QList<Entry>& scheme : schemes) {
    for (const Entry& entry : scheme) {
      if (isColourGroup(entry.group)) {
        known[entry.group].insert(entry.key);
      }
    }
  }

  // The file on its own: there an entry does not stand in for one of the
  // session's, so taking it out removes it instead of hiding that one.
  const KSharedConfig::Ptr file = KSharedConfig::openConfig(own->name(), KConfig::NoGlobals);
  file->reparseConfiguration(); // The file may have been written since this was last looked at.
  bool removed = false;
  for (auto it = known.cbegin(); it != known.cend(); ++it) {
    KConfigGroup group = groupIn(file, it.key());
    for (const QString& key : it.value()) {
      if (group.hasKey(key)) {
        group.deleteEntry(key);
        removed = true;
      }
    }
  }
  if (!removed) {
    return false;
  }
  file->sync();
  const QFileInfo physical(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QLatin1Char('/') +
                           own->name());
  if (physical.size() == 0) {
    QFile::remove(physical.filePath());
  }
  own->reparseConfiguration();
  return true;
}

//! What System Settings sends after it has changed the colours. The KDE
//! platform theme then reads the palette again, and sets it unless the
//! application has a scheme of its own (`KDE_COLOR_SCHEME_PATH`).
void
tellThePlatformTheme()
{
  QDBusMessage message = QDBusMessage::createSignal(QStringLiteral("/KGlobalSettings"),
                                                    QStringLiteral("org.kde.KGlobalSettings"),
                                                    QStringLiteral("notifyChange"));
  message.setArguments(QVariantList{0 /* palette */, 0});
  QDBusConnection::sessionBus().send(message);
}

//! The name every scheme file starts with: the process it was written for
//! follows, so that a file can be told from one of an application still
//! running.
const QString kSchemeFilePrefix = QStringLiteral("clash-kde-");

//! Takes away the scheme files of applications that did not end cleanly, and
//! so could not remove theirs.
void
sweepSchemeFiles()
{
  const QDir directory(QStandardPaths::writableLocation(QStandardPaths::TempLocation));
  const QRegularExpression stale(QStringLiteral("^") + kSchemeFilePrefix + QStringLiteral("(\\d+)-.*\\.colors$"));
  const QString mine = QString::number(QCoreApplication::applicationPid());
  for (const QFileInfo& file : directory.entryInfoList({kSchemeFilePrefix + QStringLiteral("*.colors")}, QDir::Files)) {
    const auto match = stale.match(file.fileName());
    const QString owner = match.hasMatch() ? match.captured(1) : QString();
    // A process is there as long as /proc has a directory of its number.
    if (owner != mine && (owner.isEmpty() || !QFileInfo::exists(QStringLiteral("/proc/") + owner))) {
      QFile::remove(file.absoluteFilePath());
    }
  }
}

struct State
{
  Mode mode = Mode::System;
  QPalette palette; //!< The palette of the chosen scheme.
  //! The scheme written to a file of its own: the KDE platform theme hands
  //! this path to the window manager, which paints the title bar from it.
  QString schemePath;
  std::unique_ptr<QTemporaryFile> schemeFile;
};

State&
state()
{
  static State the;
  return the;
}

//! Whether the palette of the chosen scheme is the application's, and the
//! window manager is told of the scheme's file.
bool
inForce()
{
  State& the = state();
  auto* app = guiApplication();
  return app->property("KDE_COLOR_SCHEME_PATH").toString() == the.schemePath && app->palette() == the.palette;
}

//! Makes the palette of the setting the application's. `setPalette` then
//! tells the themes that it changed, whereupon Kirigami reads its colours
//! again.
void
applyPalette()
{
  State& the = state();
  auto* app = guiApplication();
  if (the.mode == Mode::System) {
    app->setProperty("KDE_COLOR_SCHEME_PATH", QString());
    app->setPalette(QPalette()); // Qt asks the platform theme for its palette, which may have changed meanwhile
  } else {
    if (app->property("KDE_COLOR_SCHEME_PATH").toString() != the.schemePath) {
      app->setProperty("KDE_COLOR_SCHEME_PATH", the.schemePath);
    }
    if (app->palette() != the.palette) {
      app->setPalette(the.palette);
    }
  }
}

//! Keeps the palette of the setting in force. The icon theme's scheme manager
//! resets the palette when the session changes scheme, and nothing else knows
//! of the setting. An event that follows from setting the palette finds it in
//! force and is left alone.
class Watch : public QObject
{
protected:
  bool eventFilter(QObject* watched, QEvent* event) override
  {
    if (event->type() == QEvent::ApplicationPaletteChange && watched == QCoreApplication::instance() &&
        state().mode != Mode::System && !inForce()) {
      applyPalette();
    }
    return QObject::eventFilter(watched, event);
  }
};

} // namespace

void
setColorScheme(const ::rust::Str mode, const ::rust::Str lightScheme, const ::rust::Str darkScheme)
{
  auto* app = guiApplication();
  if (app == nullptr) {
    return;
  }
  const QString schemes[2] = {
      QString::fromUtf8(lightScheme.data(), static_cast<qsizetype>(lightScheme.size())),
      QString::fromUtf8(darkScheme.data(), static_cast<qsizetype>(darkScheme.size())),
  };
  const QList<QList<Entry>> parsed = {parseScheme(schemes[0]), parseScheme(schemes[1])};

  State& the = state();
  static Watch watch;
  static bool watching = false;
  if (!watching) {
    app->installEventFilter(&watch);
    sweepSchemeFiles();
    watching = true;
  }

  const QString asked = QString::fromUtf8(mode.data(), static_cast<qsizetype>(mode.size())).trimmed().toLower();
  const bool wasChosen = the.mode != Mode::System;
  the.mode = asked == QStringLiteral("dark") ? Mode::Dark : asked == QStringLiteral("light") ? Mode::Light : Mode::System;

  // The application's own settings, which rank above the session's.
  const KSharedConfig::Ptr own = KSharedConfig::openConfig();
  if (the.mode != Mode::System && own->accessMode() != KConfigBase::ReadWrite) {
    qWarning() << "clash-kde: the settings file of the application cannot be written, so the theme stays the session's";
    the.mode = Mode::System;
  }

  if (the.mode == Mode::System) {
    const bool removed = takeColoursOut(own, parsed);
    if (!removed && !wasChosen) {
      return; // Nothing of the schemes is in force.
    }
    the.palette = QPalette();
    the.schemeFile.reset();
    the.schemePath.clear();
  } else {
    const int which = the.mode == Mode::Dark ? 1 : 0;
    saveColours(own, parsed.at(which));
    the.palette = the.mode == Mode::Dark ? paletteOf(kBreezeDark) : paletteOf(kBreezeLight);

    the.schemeFile = std::make_unique<QTemporaryFile>(QStandardPaths::writableLocation(QStandardPaths::TempLocation) +
                                                       QLatin1Char('/') + kSchemeFilePrefix +
                                                       QString::number(QCoreApplication::applicationPid()) +
                                                       QStringLiteral("-XXXXXX.colors"));
    the.schemePath.clear();
    if (the.schemeFile->open()) {
      the.schemeFile->write(schemes[which].toUtf8());
      the.schemeFile->flush();
      the.schemePath = the.schemeFile->fileName(); // removed when the application ends
    }
  }
  tellThePlatformTheme();
  applyPalette();
  // `setPalette` sends this itself, but only while the application runs, and
  // the colours may have changed where the palette has not: Kirigami has to
  // read them again all the same.
  QEvent change(QEvent::ApplicationPaletteChange);
  QCoreApplication::sendEvent(app, &change);
}

} // namespace clash_kde
