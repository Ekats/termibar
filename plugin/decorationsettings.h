#pragma once
#include <QObject>
#include <QtQml/qqmlregistration.h>
#include <KConfigWatcher>
#include <KSharedConfig>

// KWin's window-decoration border size in logical pixels, so the popup can
// give the terminal the same frame as a normal window.
class DecorationSettings : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // Left, right and top border.
    Q_PROPERTY(int borderSize READ borderSize NOTIFY bordersChanged)
    // Differs from borderSize for Tiny (and None/NoSides, which use Tiny).
    Q_PROPERTY(int bottomBorderSize READ bottomBorderSize NOTIFY bordersChanged)

public:
    explicit DecorationSettings(QObject *parent = nullptr);

    int borderSize() const { return m_borderSize; }
    int bottomBorderSize() const { return m_bottomBorderSize; }

Q_SIGNALS:
    void bordersChanged();

private Q_SLOTS:
    void reload();

private:
    KSharedConfig::Ptr m_config;
    KConfigWatcher::Ptr m_watcher;
    int m_borderSize = 0;
    int m_bottomBorderSize = 0;
};
