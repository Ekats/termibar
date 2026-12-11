#pragma once
#include <QQuickItem>
#include <QPointer>
#include <QColor>
#include <QKeyCombination>

namespace KParts { class ReadOnlyPart; }
class QWidget;
class QWindow;

class KonsoleItem : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString command READ command WRITE setCommand NOTIFY commandChanged)
    Q_PROPERTY(QString workingDirectory READ workingDirectory WRITE setWorkingDirectory NOTIFY workingDirectoryChanged)
    Q_PROPERTY(bool keepShell READ keepShell WRITE setKeepShell NOTIFY keepShellChanged)
    // Lets the Konsole profile's background opacity through. Off, the terminal
    // is opaque whatever the profile says.
    Q_PROPERTY(bool translucent READ translucent WRITE setTranslucent NOTIFY translucentChanged)
    // The profile's background colour, alpha = its opacity. Invalid until the
    // first session has started; keeps the last value after the session ends.
    Q_PROPERTY(QColor backgroundColor READ backgroundColor NOTIFY backgroundColorChanged)
    // The Konsole colour scheme's Blur setting, which Konsole uses to blur
    // the desktop behind its window. Keeps the last value after the session ends.
    Q_PROPERTY(bool blur READ blur NOTIFY blurChanged)
    // PortableText key sequence that emits pinToggled() when typed into the
    // terminal; the key is consumed. Empty disables it.
    Q_PROPERTY(QString pinShortcut READ pinShortcut WRITE setPinShortcut NOTIFY pinShortcutChanged)

public:
    explicit KonsoleItem(QQuickItem *parent = nullptr);
    ~KonsoleItem() override;

    QString command() const { return m_command; }
    void setCommand(const QString &cmd);

    QString workingDirectory() const { return m_workingDir; }
    void setWorkingDirectory(const QString &dir);

    bool keepShell() const { return m_keepShell; }
    void setKeepShell(bool keep);

    bool translucent() const { return m_translucent; }
    void setTranslucent(bool translucent);

    QColor backgroundColor() const { return m_backgroundColor; }

    bool blur() const { return m_blur; }

    QString pinShortcut() const { return m_pinShortcut; }
    void setPinShortcut(const QString &shortcut);

    Q_INVOKABLE void start();
    Q_INVOKABLE void shutdown();

Q_SIGNALS:
    void commandChanged();
    void workingDirectoryChanged();
    void keepShellChanged();
    void translucentChanged();
    void backgroundColorChanged();
    void blurChanged();
    void pinShortcutChanged();
    void pinToggled();
    void exited();

protected:
    void geometryChange(const QRectF &newGeom, const QRectF &oldGeom) override;
    void itemChange(ItemChange change, const ItemChangeData &value) override;
    void keyPressEvent(QKeyEvent *event) override;
    void keyReleaseEvent(QKeyEvent *event) override;
    void focusInEvent(QFocusEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    bool eventFilter(QObject *watched, QEvent *event) override;

private Q_SLOTS:
    void onWindowVisibleChanged(bool visible);
    void setBlur(bool blur);

private:
    void embedWidget();
    void detachWidget();
    void syncWidgetGeometry();
    bool canShowWidget() const;
    void applyTranslucency();
    void updateBackgroundColor();
    void watchBlurSetting();

    QString m_command;
    QString m_workingDir;
    bool m_keepShell = false;
    bool m_translucent = false;
    QColor m_backgroundColor;
    bool m_blur = false;
    QString m_pinShortcut;
    QKeyCombination m_pinKey;
    KParts::ReadOnlyPart *m_part = nullptr;
    QPointer<QWidget> m_partWidget;
    QPointer<QWidget> m_termDisplay;
    QPointer<QWindow> m_embeddedWindow;
    QPointer<QQuickWindow> m_watchedWindow;
    bool m_started = false;
};
