// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

#include "clash-kde/platform.h"

#include <QtGui/QClipboard>
#include <QtGui/QGuiApplication>
#include <QtGui/QStyleHints>
#include <QtGui/QIcon>
#include <QtGui/QImage>
#include <QtGui/QPixmap>
#include <QtQuick/QQuickWindow>
#include <QtCore/QDir>
#include <QtCore/QFileInfo>
#include <QtCore/QLibraryInfo>
#include <QtCore/QLocale>
#include <QtCore/QStandardPaths>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtCore/QTranslator>
#include <QtCore/QUrl>

namespace clash_kde {

namespace {

QQuickWindow*
mainWindow()
{
  const auto windows = QGuiApplication::topLevelWindows();
  for (QWindow* window : windows) {
    if (auto* quick = qobject_cast<QQuickWindow*>(window)) {
      return quick;
    }
  }
  return nullptr;
}

}

void
setQuitOnLastWindowClosed(const bool value)
{
  QGuiApplication::setQuitOnLastWindowClosed(value);
}

void
exitApp(const ::std::int32_t code)
{
  QGuiApplication::exit(code);
}

::std::int32_t
mainWindowState()
{
  const auto* window = mainWindow();
  if (window == nullptr) {
    return 4;
  }
  if (window->isExposed() && QGuiApplication::focusWindow() == window) {
    return 0;
  }
  if (window->isExposed()) {
    return 1;
  }
  if (window->windowStates().testFlag(Qt::WindowMinimized)) {
    return 2;
  }
  return 3;
}

void
showMainWindow(const bool activate)
{
  auto* window = mainWindow();
  if (window == nullptr) {
    return;
  }
  window->setWindowStates(window->windowStates() & ~Qt::WindowMinimized);
  window->show();
  window->raise();
  if (activate) {
    window->requestActivate();
  }
}

void
hideMainWindow()
{
  auto* window = mainWindow();
  if (window == nullptr) {
    return;
  }
  window->hide();
}

void
ensureIconTheme()
{
  if (QIcon::themeName().isEmpty()) {
    QIcon::setThemeName(QStringLiteral("breeze"));
  }
}

void
setApplicationIcon(const ::rust::Slice<const ::std::uint8_t> png)
{
  const auto* data = reinterpret_cast<const uchar*>(png.data());
  const auto size = static_cast<qsizetype>(png.size());
  const QImage image = QImage::fromData(data, size, "PNG");
  if (!image.isNull()) {
    QGuiApplication::setWindowIcon(QIcon(QPixmap::fromImage(image)));
  }
}

bool
grabMainWindow(::rust::String path)
{
  auto* window = mainWindow();
  if (window == nullptr) {
    return false;
  }
  const QString target = QString::fromUtf8(path.data(), static_cast<qsizetype>(path.size()));
  const QDir directory = QFileInfo(target).absoluteDir();
  if (!directory.exists() && !QDir().mkpath(directory.absolutePath())) {
    return false;
  }
  const QImage image = window->grabWindow();
  return !image.isNull() && image.save(target);
}

void
setApplicationIdentity(const ::rust::Str appName, const ::rust::Str orgName, const ::rust::Str orgDomain)
{
  QCoreApplication::setApplicationName(QString::fromUtf8(appName.data(), static_cast<qsizetype>(appName.size())));
  QCoreApplication::setOrganizationName(QString::fromUtf8(orgName.data(), static_cast<qsizetype>(orgName.size())));
  QCoreApplication::setOrganizationDomain(QString::fromUtf8(orgDomain.data(), static_cast<qsizetype>(orgDomain.size())));
}

void
setClipboardText(const ::rust::Str text)
{
  if (auto* clipboard = QGuiApplication::clipboard()) {
    clipboard->setText(QString::fromUtf8(text.data(), static_cast<qsizetype>(text.size())));
  }
}

void
setColorScheme(const ::rust::Str mode)
{
  auto* hints = QGuiApplication::styleHints();
  if (hints == nullptr) {
    return;
  }
  const QString value = QString::fromUtf8(mode.data(), static_cast<qsizetype>(mode.size())).toLower();
  if (value == QStringLiteral("dark")) {
    hints->setColorScheme(Qt::ColorScheme::Dark);
  } else if (value == QStringLiteral("light")) {
    hints->setColorScheme(Qt::ColorScheme::Light);
  } else {
    hints->unsetColorScheme();
  }
}

void
keepLeftToRight()
{
  QGuiApplication::setLayoutDirection(Qt::LeftToRight);
}

void
installQtTranslations()
{
  auto* app = QCoreApplication::instance();
  const QString locale = QLocale::system().name();
  const QString qtCatalogs = QLibraryInfo::path(QLibraryInfo::TranslationsPath);
  const QString kdeCatalogs =
    QStandardPaths::locate(QStandardPaths::GenericDataLocation, QStringLiteral("locale"), QStandardPaths::LocateDirectory);
  const QStringList catalogs = {
    // Standard buttons and messages of Qt and Qt Quick Controls.
    qtCatalogs + QStringLiteral("/qtbase_") + locale + QStringLiteral(".qm"),
    qtCatalogs + QStringLiteral("/qtdeclarative_") + locale + QStringLiteral(".qm"),
    // The QML of the KDE libraries.
    kdeCatalogs + QLatin1Char('/') + locale + QStringLiteral("/LC_MESSAGES/libkirigami6_qt.qm"),
    kdeCatalogs + QLatin1Char('/') + locale + QStringLiteral("/LC_MESSAGES/qqc2desktopstyle_qt.qm"),
  };
  for (const QString& path : catalogs) {
    auto* translator = new QTranslator(app);
    if (!translator->load(path)) {
      delete translator;
      continue;
    }
    app->installTranslator(translator);
  }
}

} // namespace clash_kde
