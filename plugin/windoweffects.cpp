#include "windoweffects.h"

#include <KWindowEffects>

WindowEffects::WindowEffects(QObject *parent)
    : QObject(parent)
{
}

void WindowEffects::apply(QWindow *window, bool transparent, bool blur)
{
    if (!window || !transparent)
        return;
    // Plasma's handler for a mask change sets the window mask (and its own
    // effects) before main.qml's runs, so the mask is current here.
    KWindowEffects::enableBlurBehind(window, blur, window->mask());
    KWindowEffects::enableBackgroundContrast(window, false);
}
