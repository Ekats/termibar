#include "konsoleitem.h"

#include <KParts/ReadOnlyPart>
#include <KParts/PartLoader>
#include <KPluginMetaData>
#include <kde_terminal_interface.h>

#include <QQuickWindow>
#include <QWidget>
#include <QWindow>
#include <QDir>
#include <QProcess>
#include <QKeyEvent>
#include <QCoreApplication>
#include <QDebug>

static QWidget *findTerminalDisplay(QWidget *root) {
    if (!root) return nullptr;
    for (auto *child : root->findChildren<QWidget *>()) {
        if (QString::fromUtf8(child->metaObject()->className())
                .contains(QLatin1String("TerminalDisplay"))) {
            return child;
        }
    }
    QWidget *best = root;
    for (auto *child : root->findChildren<QWidget *>()) {
        if (child->focusPolicy() != Qt::NoFocus) {
            best = child;
        }
    }
    return best;
}

KonsoleItem::KonsoleItem(QQuickItem *parent)
    : QQuickItem(parent)
{
    setFlag(ItemHasContents, false);
    setFlag(ItemAcceptsInputMethod, true);
    setAcceptedMouseButtons(Qt::AllButtons);
    setFiltersChildMouseEvents(false);
    setFocus(true);
    setActiveFocusOnTab(true);
}

KonsoleItem::~KonsoleItem()
{
    detachWidget();
    if (m_part) {
        // Same reason as in shutdown(): don't emit exited() while this item is
        // being torn down.
        disconnect(m_part, &QObject::destroyed, this, nullptr);
        delete m_part;
    }
}

void KonsoleItem::setCommand(const QString &cmd)
{
    if (m_command == cmd) return;
    m_command = cmd;
    Q_EMIT commandChanged();
}

void KonsoleItem::setWorkingDirectory(const QString &dir)
{
    if (m_workingDir == dir) return;
    m_workingDir = dir;
    Q_EMIT workingDirectoryChanged();
}

void KonsoleItem::setKeepShell(bool keep)
{
    if (m_keepShell == keep) return;
    m_keepShell = keep;
    Q_EMIT keepShellChanged();
}

void KonsoleItem::setPinShortcut(const QString &shortcut)
{
    if (m_pinShortcut == shortcut) return;
    m_pinShortcut = shortcut;
    // Only single-key sequences are supported; anything longer is ignored.
    const QKeySequence seq = QKeySequence::fromString(shortcut, QKeySequence::PortableText);
    m_pinKey = seq.count() == 1 ? seq[0] : QKeyCombination();
    Q_EMIT pinShortcutChanged();
}

void KonsoleItem::setTranslucent(bool translucent)
{
    if (m_translucent == translucent) return;
    m_translucent = translucent;
    Q_EMIT translucentChanged();
    if (!m_partWidget) return;

    // The alpha channel only changes with a new platform window, so take the
    // widget out, drop its native window and embed it again. The shell
    // process belongs to the part and does not notice. Hidden first so that
    // unparenting the window does not map it as a top-level for a moment.
    m_partWidget->hide();
    detachWidget();
    applyTranslucency();
    if (QWindow *handle = m_partWidget->windowHandle())
        handle->destroy();
    if (window())
        embedWidget();
}

void KonsoleItem::applyTranslucency()
{
    // Konsole's MainWindow does this for its own windows; a KPart host has to
    // do it itself or the profile's background opacity is flattened.
    // Setting WA_TranslucentBackground also sets WA_NoSystemBackground, but
    // clearing it does not clear that.
    m_partWidget->setAttribute(Qt::WA_TranslucentBackground, m_translucent);
    if (!m_translucent)
        m_partWidget->setAttribute(Qt::WA_NoSystemBackground, false);
}

void KonsoleItem::updateBackgroundColor()
{
    // Konsole's TerminalColor puts the scheme background, with the scheme
    // opacity as alpha, into the TerminalDisplay's Window role.
    if (!m_termDisplay) return;
    const QColor color = m_termDisplay->palette().color(QPalette::Window);
    if (color == m_backgroundColor) return;
    m_backgroundColor = color;
    Q_EMIT backgroundColorChanged();
}

void KonsoleItem::setBlur(bool blur)
{
    if (m_blur == blur) return;
    m_blur = blur;
    Q_EMIT blurChanged();
}

void KonsoleItem::watchBlurSetting()
{
    // Konsole's ViewManager (a child of the part, not exported) announces the
    // scheme's Blur on every profile change, but the first announcement comes
    // from the part's constructor, so the current value is asked for first.
    // Both are Konsole internals; without them blur stays false.
    bool blur = false;
    if (QMetaObject::invokeMethod(m_part, "isBlurEnabled", Q_RETURN_ARG(bool, blur)))
        setBlur(blur);
    for (QObject *child : m_part->findChildren<QObject *>()) {
        const QMetaObject *mo = child->metaObject();
        const int signal = mo->indexOfSignal("blurSettingChanged(bool)");
        if (signal < 0) continue;
        const int slot = metaObject()->indexOfSlot("setBlur(bool)");
        QObject::connect(child, mo->method(signal), this, metaObject()->method(slot));
        return;
    }
    qWarning() << "Termibar: Konsole's blurSettingChanged signal not found";
}

void KonsoleItem::start()
{
    if (m_part) return;

    const KPluginMetaData metaData(QStringLiteral("kf6/parts/konsolepart"));
    if (!metaData.isValid()) {
        qWarning() << "Termibar: konsolepart metadata not found";
        return;
    }

    auto result = KParts::PartLoader::instantiatePart<KParts::ReadOnlyPart>(
        metaData, nullptr, this);

    if (!result.plugin) {
        qWarning() << "Termibar: failed to load konsolepart:" << result.errorString;
        return;
    }

    m_part = result.plugin;
    m_partWidget = m_part->widget();

    if (!m_partWidget) {
        qWarning() << "Termibar: konsolepart has no widget";
        delete m_part;
        m_part = nullptr;
        return;
    }

    // Before the first winId(): the alpha channel is fixed when the platform
    // window is created.
    applyTranslucency();

    auto *termIface = qobject_cast<TerminalInterface *>(m_part);
    if (termIface) {
        QString dir = m_workingDir;
        if (dir.startsWith(QLatin1Char('~')))
            dir = QDir::homePath() + dir.mid(1);
        if (dir.isEmpty())
            dir = QDir::homePath();
        if (m_command.isEmpty() || m_command == QLatin1String("/bin/bash")) {
            termIface->showShellInDir(dir);
        } else {
            QString cmd = m_command;
            if (cmd.startsWith(QLatin1Char('~')))
                cmd = QDir::homePath() + cmd.mid(1);
            QString shell = qEnvironmentVariable("SHELL", QStringLiteral("/bin/sh"));
            // startProgram takes no working directory, so cd there first.
            QString quotedDir = dir;
            quotedDir.replace(QLatin1String("'"), QLatin1String("'\\''"));
            cmd = QStringLiteral("cd '%1' && %2").arg(quotedDir, cmd);
            if (m_keepShell) {
                // konsolepart deletes itself, scrollback included, when the
                // program exits; exec a shell in the same pty to keep the output.
                QString quotedShell = shell;
                quotedShell.replace(QLatin1String("'"), QLatin1String("'\\''"));
                cmd += QStringLiteral("; exec '%1' -l").arg(quotedShell);
            }
            // -i matters: PATH additions for user-installed tools (~/.local/bin,
            // pipx, cargo, nvm) usually live in the interactive rc file (.zshrc,
            // .bashrc), which a non-interactive shell never reads. Without it,
            // anything outside the system PATH dies with "command not found"
            // the moment the session starts.
            qDebug() << "Termibar: startProgram cmd:" << cmd << "shell:" << shell;
            termIface->startProgram(shell, {shell, QStringLiteral("-lic"), cmd});
        }
    }

    watchBlurSetting();

    // See eventFilter(): the part widget has to be hidden before Qt decides
    // whether the application may quit.
    QCoreApplication::instance()->installEventFilter(this);

    connect(m_part, &QObject::destroyed, this, [this]() {
        QCoreApplication::instance()->removeEventFilter(this);
        detachWidget();
        m_part = nullptr;
        // ~KParts::Part deletes the widget before ~QObject emits destroyed(),
        // so m_partWidget and m_embeddedWindow are already null here — both are
        // QPointers precisely because this runs after the widget is gone.
        m_started = false;
        Q_EMIT exited();
    });

    m_started = true;

    if (window()) {
        embedWidget();
    } else {
        // Konsole sizes the pty only once the widget is laid out. Without a
        // window that never happens, the pty stays 0x0 and programs such as
        // btop refuse to start. Lay it out offscreen; embedWidget() takes it
        // back off before reparenting, so no top-level window is mapped.
        m_partWidget->setAttribute(Qt::WA_DontShowOnScreen, true);
        const QSize size = (width() > 0 && height() > 0)
            ? QSize(int(width()), int(height())) : QSize(800, 500);
        m_partWidget->resize(size);
        m_partWidget->show();
    }
}

void KonsoleItem::detachWidget()
{
    if (m_watchedWindow) {
        disconnect(m_watchedWindow, &QWindow::visibleChanged,
                   this, &KonsoleItem::onWindowVisibleChanged);
        m_watchedWindow = nullptr;
    }
    if (m_termDisplay) {
        m_termDisplay->removeEventFilter(this);
        m_termDisplay = nullptr;
    }
    if (m_embeddedWindow) {
        m_embeddedWindow->setParent(nullptr);
        m_embeddedWindow = nullptr;
    }
    if (m_partWidget) {
        m_partWidget->hide();
    }
}

void KonsoleItem::embedWidget()
{
    if (!m_partWidget || !window() || m_embeddedWindow) return;

    if (m_partWidget->testAttribute(Qt::WA_DontShowOnScreen)) {
        m_partWidget->hide();
        m_partWidget->setAttribute(Qt::WA_DontShowOnScreen, false);
    }
    m_partWidget->winId();
    QWindow *widgetWindow = m_partWidget->windowHandle();
    if (!widgetWindow) {
        qWarning() << "Termibar: could not get widget window handle";
        return;
    }

    widgetWindow->setParent(window());
    m_embeddedWindow = widgetWindow;

    m_watchedWindow = window();
    // Qt::UniqueConnection guards against double-connection during the
    // null→same-window ItemSceneChange sequence (detach then re-embed into
    // the same QWindow).
    connect(m_watchedWindow, &QWindow::visibleChanged,
            this, &KonsoleItem::onWindowVisibleChanged,
            Qt::UniqueConnection);

    // Only show if this item is actually visible — a session started while its
    // tab is inactive (e.g. several autostart terminals) must not put its
    // subsurface on top of the active terminal. ItemVisibleHasChanged shows it
    // when the tab becomes current. Likewise the host window must be visible:
    // a preloaded item sits in a hidden popup, and showing the widget then
    // would map it as a stray top-level window. onWindowVisibleChanged shows
    // it when the window appears.
    const bool itemVisible = isVisible();
    if (canShowWidget())
        m_partWidget->show();

    m_termDisplay = findTerminalDisplay(m_partWidget);
    if (m_termDisplay)
        m_termDisplay->installEventFilter(this);
    updateBackgroundColor();

    syncWidgetGeometry();

    // Grab QML keyboard focus so keyPressEvent forwards to the terminal.
    // This fires focusInEvent, which sends FocusIn to m_termDisplay so
    // Konsole's TerminalDisplay starts processing key events.
    if (itemVisible)
        forceActiveFocus(Qt::OtherFocusReason);
}

bool KonsoleItem::canShowWidget() const
{
    return m_embeddedWindow && window() && window()->isVisible() && isVisible();
}

void KonsoleItem::syncWidgetGeometry()
{
    if (!m_embeddedWindow || !window()) return;

    QPointF scenePos = mapToScene(QPointF(0, 0));
    QPoint windowPos = scenePos.toPoint();

    m_embeddedWindow->setGeometry(
        windowPos.x(), windowPos.y(),
        static_cast<int>(width()), static_cast<int>(height()));
}

void KonsoleItem::geometryChange(const QRectF &newGeom, const QRectF &oldGeom)
{
    QQuickItem::geometryChange(newGeom, oldGeom);
    syncWidgetGeometry();
}

void KonsoleItem::itemChange(ItemChange change, const ItemChangeData &value)
{
    QQuickItem::itemChange(change, value);

    switch (change) {
    case ItemSceneChange:
        if (!value.window) {
            detachWidget();
        } else if (m_started) {
            if (m_embeddedWindow) {
                // Window object changed (e.g. reparented to a different QQuickWindow).
                // Update the visibleChanged watch before re-parenting.
                if (m_watchedWindow && m_watchedWindow != value.window) {
                    disconnect(m_watchedWindow, &QWindow::visibleChanged,
                               this, &KonsoleItem::onWindowVisibleChanged);
                    m_watchedWindow = nullptr;
                }
                m_embeddedWindow->setParent(value.window);
                m_watchedWindow = value.window;
                connect(m_watchedWindow, &QWindow::visibleChanged,
                        this, &KonsoleItem::onWindowVisibleChanged,
                        Qt::UniqueConnection);
                syncWidgetGeometry();
            } else {
                embedWidget();
            }
        }
        break;

    case ItemVisibleHasChanged:
        // This fires when the QML item's own visible property (or a parent
        // item's) changes — e.g. StackLayout hiding a non-active tab.
        // It does NOT fire when the QQuickWindow hides/shows (popup open/close),
        // which is handled by onWindowVisibleChanged.
        // Show/hide the widget to prevent inactive tabs' subsurfaces from
        // overlapping the active terminal. Do NOT detach the subsurface —
        // that would destroy the wl_subsurface relationship.
        if (!m_partWidget) break;
        if (value.boolValue) {
            if (!canShowWidget()) break;
            m_partWidget->show();
            syncWidgetGeometry();
            forceActiveFocus(Qt::OtherFocusReason);
            if (m_termDisplay) {
                QFocusEvent focusIn(QEvent::FocusIn, Qt::OtherFocusReason);
                QCoreApplication::sendEvent(m_termDisplay, &focusIn);
            }
        } else {
            m_partWidget->hide();
        }
        break;

    default:
        break;
    }
}

void KonsoleItem::onWindowVisibleChanged(bool visible)
{
    if (!m_partWidget)
        return;

    if (!visible) {
        // Plasma only hides the popup window, it does not close it, so nothing
        // else takes the part widget down. Left shown it stays a visible
        // top-level QWidget whose QWindow we have reparented away, and that
        // makes QApplication refuse to quit — SIGTERM, logout and
        // `killall plasmashell` are all ignored until the session ends. Hiding
        // costs nothing here (the popup surface is gone anyway) and does not
        // touch the running process.
        m_partWidget->hide();
        return;
    }

    if (!m_watchedWindow || !m_embeddedWindow)
        return;

    // Re-parent subsurface into the new Wayland parent surface.
    m_embeddedWindow->setParent(m_watchedWindow);

    if (!isVisible()) {
        // Tab is not currently active — keep the widget hidden so its
        // subsurface doesn't overlap the visible terminal.
        m_partWidget->hide();
        return;
    }

    // The AppletPopup QQuickWindow is persistent, but its Wayland xdg_toplevel
    // surface is destroyed on close and recreated on open. Calling
    // setParent(same_QWindow_pointer) alone may be a no-op in Qt's Wayland
    // backend if the pointer hasn't changed — even though the underlying Wayland
    // surface is now a different object. hide()+show() forces Qt to destroy and
    // recreate the platform window (wl_surface + wl_subsurface), causing the
    // new subsurface to be properly parented to the current surface of
    // m_watchedWindow. If this hypothesis is wrong, replace with
    // m_partWidget->windowHandle()->destroy() + m_partWidget->show().
    m_partWidget->hide();
    m_partWidget->show();
    syncWidgetGeometry();

    // After hide/show, TerminalDisplay loses its internal focus state.
    // forceActiveFocus fires focusInEvent if we didn't already have activeFocus;
    // the explicit sendEvent covers the case where we already did.
    forceActiveFocus(Qt::OtherFocusReason);
    if (m_termDisplay) {
        QFocusEvent focusIn(QEvent::FocusIn, Qt::OtherFocusReason);
        QCoreApplication::sendEvent(m_termDisplay, &focusIn);
    }
}

void KonsoleItem::keyPressEvent(QKeyEvent *event)
{
    if (!m_termDisplay) {
        QQuickItem::keyPressEvent(event);
        return;
    }
    auto *cloned = new QKeyEvent(event->type(), event->key(), event->modifiers(),
                                  event->text(), event->isAutoRepeat(), event->count());
    QCoreApplication::postEvent(m_termDisplay, cloned);
    event->accept();
}

void KonsoleItem::keyReleaseEvent(QKeyEvent *event)
{
    if (!m_termDisplay) {
        QQuickItem::keyReleaseEvent(event);
        return;
    }
    auto *cloned = new QKeyEvent(event->type(), event->key(), event->modifiers(),
                                  event->text(), event->isAutoRepeat(), event->count());
    QCoreApplication::postEvent(m_termDisplay, cloned);
    event->accept();
}

void KonsoleItem::focusInEvent(QFocusEvent *)
{
    if (!m_termDisplay) return;
    QFocusEvent focusIn(QEvent::FocusIn, Qt::OtherFocusReason);
    QCoreApplication::sendEvent(m_termDisplay, &focusIn);
}

bool KonsoleItem::eventFilter(QObject *watched, QEvent *event)
{
    if (event->type() == QEvent::Quit && watched == QCoreApplication::instance()) {
        // On QEvent::Quit, QApplication closes every visible top-level widget
        // through its QWindow, and QWindow::close() refuses (returns false,
        // no QCloseEvent) for a window that is not top-level — which ours is
        // not, since embedWidget() reparents it into the QQuickWindow. One
        // refusal aborts the quit, so with the popup open SIGTERM, logout and
        // `killall plasmashell` were ignored. A hidden widget is skipped, and
        // the app is going away, so hiding it here is enough. Not consumed:
        // the quit must carry on.
        if (m_partWidget)
            m_partWidget->hide();
        return false;
    }
    if (watched == m_termDisplay && event->type() == QEvent::PaletteChange)
        updateBackgroundColor();
    if (watched == m_termDisplay && m_pinKey.key() != Qt::Key_unknown
        && (event->type() == QEvent::ShortcutOverride || event->type() == QEvent::KeyPress)) {
        auto *ke = static_cast<QKeyEvent *>(event);
        constexpr Qt::KeyboardModifiers mask = Qt::ShiftModifier | Qt::ControlModifier
                                             | Qt::AltModifier | Qt::MetaModifier;
        if (QKeyCombination(ke->modifiers() & mask, Qt::Key(ke->key())) == m_pinKey) {
            // Accepting ShortcutOverride keeps global shortcuts away from the
            // key; swallowing both events keeps it from the terminal program.
            event->accept();
            if (event->type() == QEvent::KeyPress && !ke->isAutoRepeat())
                Q_EMIT pinToggled();
            return true;
        }
    }
    if (watched == m_termDisplay && event->type() == QEvent::FocusOut) {
        auto *fe = static_cast<QFocusEvent *>(event);
        if (fe->reason() != Qt::PopupFocusReason)
            return true;
    }
    return QQuickItem::eventFilter(watched, event);
}

void KonsoleItem::mousePressEvent(QMouseEvent *event)
{
    forceActiveFocus(Qt::MouseFocusReason);
    event->accept();
}

void KonsoleItem::shutdown()
{
    QCoreApplication::instance()->removeEventFilter(this);
    detachWidget();
    if (m_part) {
        // Disconnect the destroyed lambda so it doesn't emit exited() during
        // an explicit config-driven shutdown — the session is being removed,
        // not exiting naturally.
        disconnect(m_part, &QObject::destroyed, this, nullptr);
        delete m_part;
        m_part = nullptr;
    }
    m_started = false;
}
