#pragma once
#include <QObject>
#include <QWindow>
#include <QtQml/qqmlregistration.h>

// KWin blur and background contrast for the transparent popup, set the way
// Konsole sets them for its own windows instead of the way Plasma does.
class WindowEffects : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    explicit WindowEffects(QObject *parent = nullptr);

    // Transparent: blur behind the window's mask iff blur, never contrast.
    // Not transparent: does nothing, Plasma's own effects stand.
    Q_INVOKABLE void apply(QWindow *window, bool transparent, bool blur);
};
