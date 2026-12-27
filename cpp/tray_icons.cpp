// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

#include "clash-kde/platform.h"

#include <KConfig>
#include <KConfigBase>
#include <KConfigGroup>
#include <QtCore/QBuffer>
#include <QtCore/QByteArray>
#include <QtCore/QCoreApplication>
#include <QtCore/QIODevice>
#include <QtCore/QRect>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtGui/QColor>
#include <QtGui/QGuiApplication>
#include <QtGui/QIcon>
#include <QtGui/QImage>
#include <QtGui/QPainter>
#include <QtGui/QStyleHints>

namespace clash_kde {

namespace {

// How a drawing of the application's own reaches the tray menu.
//
// The tray host draws the menu itself, in the session's colours, and looks the
// icon of an entry up in the desktop's icon theme by its name. A drawing of
// the application's own is in no icon theme, so it cannot come by name: the
// menu of a StatusNotifierItem takes image data beside an entry instead, which
// the host draws as it is. So the drawing is rendered here, in the colour the
// host writes in, and handed over as pixels.
//
// That colour is the session's, read from `kdeglobals` as KDE's windows read
// it, and not the application's theme setting: the two differ where the
// setting names a scheme of its own. The application builds the menu afresh
// whenever the host is about to show it, so the drawing follows a change of
// the session's colours from the next time the menu opens.

//! The colour the session's menus write in: that of normal text on a window in
//! the session's colour scheme, which Breeze's icons in the same menu take too.
QColor
sessionTextColour()
{
  // The session's file in an object of its own, read anew each time (the
  // scheme may have changed): what KDE's windows read from it, and none of
  // the application's settings, which rank above the session's in the
  // configuration of the application itself. The object the application
  // shares for the file is left alone: to read that again would take changes
  // away that others made in it and have not saved.
  KConfig session(QStringLiteral("kdeglobals"), KConfig::FullConfig);
  // As a colour scheme file writes it: the three parts in decimal, by commas.
  const QStringList parts = KConfigGroup(static_cast<KConfigBase*>(&session), QStringLiteral("Colors:Window"))
                              .readEntry("ForegroundNormal", QString())
                              .split(QLatin1Char(','));
  if (parts.size() == 3) {
    bool redOk = false;
    bool greenOk = false;
    bool blueOk = false;
    const int red = parts.at(0).trimmed().toInt(&redOk);
    const int green = parts.at(1).trimmed().toInt(&greenOk);
    const int blue = parts.at(2).trimmed().toInt(&blueOk);
    if (redOk && greenOk && blueOk && QColor(red, green, blue).isValid()) {
      return QColor(red, green, blue);
    }
  }
  // A session that has no colours on record: Breeze's, by whether it is light or dark.
  const bool dark = QGuiApplication::styleHints()->colorScheme() == Qt::ColorScheme::Dark;
  return QColor(dark ? QStringLiteral("#fcfcfc") : QStringLiteral("#232629"));
}

} // namespace

::rust::Vec<::std::uint8_t>
ownIconAsPng(const ::rust::Str resource, const ::std::int32_t size)
{
  ::rust::Vec<::std::uint8_t> png;
  if (size <= 0 || QCoreApplication::instance() == nullptr) {
    return png;
  }
  // An icon of the file, drawn by the engine that Qt's SVG module provides
  // for them: the application does not link that module, and where it is not
  // installed there is nothing to draw. The engine takes a file name, so the
  // address is that of the resources, with the `:` in front and no `qrc`: it
  // would look for an address with `qrc:` under the working directory.
  const QIcon icon(
    QStringLiteral(":") + QString::fromUtf8(resource.data(), static_cast<qsizetype>(resource.size())));
  if (icon.isNull()) {
    return png;
  }
  QImage image(size, size, QImage::Format_ARGB32_Premultiplied);
  image.fill(Qt::transparent);
  {
    QPainter painter(&image);
    icon.paint(&painter, QRect(0, 0, size, size));
  }
  // The drawing is of one colour, as the application's own icons are: where it
  // is, is all it tells. It goes down in the colour of the menu's text, as
  // the window draws it in its own.
  image = image.convertToFormat(QImage::Format_ARGB32);
  const QColor ink = sessionTextColour();
  bool inked = false;
  for (int y = 0; y < image.height(); ++y) {
    for (int x = 0; x < image.width(); ++x) {
      const QRgb pixel = image.pixel(x, y);
      inked = inked || qAlpha(pixel) != 0;
      image.setPixel(x, y, qRgba(ink.red(), ink.green(), ink.blue(), qAlpha(pixel)));
    }
  }
  // A file with nothing in it leaves no picture to give.
  if (!inked) {
    return ::rust::Vec<::std::uint8_t>();
  }
  QBuffer buffer;
  const QByteArray data =
    buffer.open(QIODevice::WriteOnly) && image.save(&buffer, "PNG") ? buffer.data() : QByteArray();
  png.reserve(static_cast<std::size_t>(data.size()));
  for (const char byte : data) {
    png.push_back(static_cast<::std::uint8_t>(byte));
  }
  return png;
}

} // namespace clash_kde
