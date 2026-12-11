#include "decorationsettings.h"

#include <KConfigGroup>
#include <KPluginMetaData>

#include <QDBusConnection>
#include <QFontDatabase>
#include <QFontMetrics>
#include <QJsonObject>

#include <algorithm>
#include <cmath>

static const QLatin1String kDecorationGroup("org.kde.kdecoration2");

DecorationSettings::DecorationSettings(QObject *parent)
    : QObject(parent)
    , m_config(KSharedConfig::openConfig(QStringLiteral("kwinrc"), KConfig::NoGlobals))
{
    // Catches writes made with KConfig::Notify (e.g. kwriteconfig6 --notify).
    m_watcher = KConfigWatcher::create(m_config);
    connect(m_watcher.data(), &KConfigWatcher::configChanged, this,
            [this](const KConfigGroup &group) {
                if (group.name() == kDecorationGroup)
                    reload();
            });
    // System Settings' window decoration page does not write with Notify; like
    // every KWin KCM it broadcasts reloadConfig after saving instead.
    QDBusConnection::sessionBus().connect(QString(), QStringLiteral("/KWin"),
                                          QStringLiteral("org.kde.KWin"),
                                          QStringLiteral("reloadConfig"),
                                          this, SLOT(reload()));
    reload();
}

// Mirrors KWin's settings.cpp (border size name and auto mode) and Breeze's
// Decoration::borderSize() as of Plasma 6.8, at scale 1.
void DecorationSettings::reload()
{
    m_config->reparseConfiguration();
    const KConfigGroup group = m_config->group(kDecorationGroup);

    QString size = group.readEntry("BorderSize", QStringLiteral("Normal"));
    if (group.readEntry("BorderSizeAuto", true)) {
        // KWin then uses the decoration plugin's recommendation (Breeze: None),
        // and Normal if it has none.
        const QString library = group.readEntry("library", QStringLiteral("org.kde.breeze"));
        const KPluginMetaData md = KPluginMetaData::findPluginById(
            QStringLiteral("org.kde.kdecoration3"), library);
        size = md.rawData()
                   .value(QStringLiteral("org.kde.kdecoration3")).toObject()
                   .value(QStringLiteral("recommendedBorderSize")).toString();
    }

    // KDecoration's smallSpacing: a quarter of the title font's 'M' height,
    // rounded up to even, at least 2.
    int gridUnit = QFontMetrics(QFontDatabase::systemFont(QFontDatabase::TitleFont))
                       .boundingRect(QLatin1Char('M')).height();
    if (gridUnit % 2 != 0)
        gridUnit++;
    const int base = std::max(2, gridUnit / 4);

    int side = base * 2; // Normal, also KWin's fallback for unknown names
    int bottom = -1;     // same as side unless set
    if (size == QLatin1String("None")) {
        side = 0;
    } else if (size == QLatin1String("NoSides")) {
        side = 0;
        bottom = static_cast<int>(std::round(std::max(4.0, base + 2.5)));
    } else if (size == QLatin1String("Tiny")) {
        side = base;
        bottom = std::max(4, base);
    } else if (size == QLatin1String("Large")) {
        side = base * 3;
    } else if (size == QLatin1String("VeryLarge")) {
        side = base * 4;
    } else if (size == QLatin1String("Huge")) {
        side = base * 5;
    } else if (size == QLatin1String("VeryHuge")) {
        side = base * 6;
    } else if (size == QLatin1String("Oversized")) {
        side = base * 10;
    }
    if (bottom < 0)
        bottom = side;

    if (side == m_borderSize && bottom == m_bottomBorderSize)
        return;
    m_borderSize = side;
    m_bottomBorderSize = bottom;
    Q_EMIT bordersChanged();
}
