import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Window
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami
import org.kde.ksvg as KSvg
import "utils.js" as Utils

PlasmoidItem {
    id: root

    readonly property string terminalsConfig: Plasmoid.configuration.terminals
    readonly property string title: {
        if (sessionsModel.count === 1) {
            let cmd = (sessionsModel.get(0).command || "/bin/bash").split("/").pop().split(" ")[0];
            return cmd || "Terminal";
        }
        return "Termibar";
    }

    ListModel {
        id: sessionsModel
    }

    property int activeSessionIndex: 0
    property int runningCount: 0
    // Resolved once in Component.onCompleted; see Utils.hasTerminalPlugin.
    property bool pluginAvailable: true
    // KWin's window border size (the plugin's DecorationSettings singleton).
    // main.qml cannot import the plugin, so this is a proxy object built in
    // Component.onCompleted; null without the plugin.
    property QtObject decoration: null
    // Proxy for the plugin's WindowEffects singleton, built the same way.
    property QtObject windowEffects: null
    // True when any session is configured to autostart; kept current by
    // initSessions/reconcileSessions.
    property bool hasAutoStart: false

    preferredRepresentation: compactRepresentation
    // Keeps the popup open when it loses focus; toggled by the pin shortcut
    // typed in a terminal, and kept across close/reopen.
    property bool pinned: false
    hideOnWindowDeactivate: !pinned

    toolTipMainText: title
    toolTipSubText: {
        if (runningCount === 0)
            return i18n("Click to launch");
        if (sessionsModel.count <= 1)
            return i18n("Running");
        return i18np("%1 session running", "%1 sessions running", runningCount);
    }

    Plasmoid.icon: Plasmoid.configuration.iconName || "utilities-terminal"

    readonly property int stateDead: 0
    readonly property int stateRunning: 1
    readonly property int stateBackgrounded: 2
    readonly property int stateExited: 3

    function buildConfigs() {
        let configs = [];
        let termList = Utils.parseTerminalList(Plasmoid.configuration.terminals);
        for (let i = 0; i < termList.length; i++) {
            let name = termList[i].name || "Terminal " + (i + 1);
            configs.push({
                // Identity used by reconcileSessions. Entries written before ids
                // existed fall back to their name, i.e. the previous behaviour.
                key: termList[i].id ? "id:" + termList[i].id : "name:" + name,
                name: name,
                // Empty means "just a shell"; the role must stay a string so the
                // delegate's required property resolves.
                command: typeof termList[i].command === "string" ? termList[i].command : "",
                workingDirectory: termList[i].workingDirectory || "",
                icon: termList[i].icon || "utilities-terminal",
                autoStart: termList[i].autoStart || false,
                startOnOpen: termList[i].startOnOpen || false,
                keepShell: termList[i].keepShell || false
            });
        }
        if (configs.length === 0) {
            configs.push({
                key: "name:Terminal",
                name: "Terminal",
                command: "/bin/bash",
                workingDirectory: "",
                icon: "utilities-terminal",
                autoStart: false,
                startOnOpen: false,
                keepShell: false
            });
        }
        return configs;
    }

    function initSessions() {
        sessionsModel.clear();
        let configs = buildConfigs();
        for (let i = 0; i < configs.length; i++) {
            sessionsModel.append({
                key: configs[i].key,
                name: configs[i].name,
                command: configs[i].command,
                workingDirectory: configs[i].workingDirectory,
                icon: configs[i].icon,
                autoStart: configs[i].autoStart,
                startOnOpen: configs[i].startOnOpen,
                keepShell: configs[i].keepShell,
                sessionState: stateDead
            });
        }
        activeSessionIndex = 0;
        updateRunningCount();
        updateHasAutoStart();
    }

    function reconcileSessions() {
        let newConfigs = buildConfigs();

        // Sessions started before their config entry had an id are keyed by name.
        // Re-key them so the one-time id migration adopts the running process
        // instead of dropping it below. Removable once no pre-id configs remain.
        for (let j = 0; j < newConfigs.length; j++) {
            if (newConfigs[j].key.indexOf("id:") !== 0)
                continue;
            for (let k = 0; k < sessionsModel.count; k++) {
                if (sessionsModel.get(k).key === "name:" + newConfigs[j].name) {
                    sessionsModel.setProperty(k, "key", newConfigs[j].key);
                    break;
                }
            }
        }

        for (let i = sessionsModel.count - 1; i >= 0; i--) {
            let existing = sessionsModel.get(i);
            let found = false;
            for (let j = 0; j < newConfigs.length; j++) {
                if (newConfigs[j].key === existing.key) {
                    found = true;
                    break;
                }
            }
            // Removing the row destroys the delegate, and TerminalSession's
            // Component.onDestruction shuts its KPart down.
            if (!found)
                sessionsModel.remove(i);
        }

        for (let j = 0; j < newConfigs.length; j++) {
            let nc = newConfigs[j];
            let existingIndex = -1;
            for (let k = j; k < sessionsModel.count; k++) {
                if (sessionsModel.get(k).key === nc.key) {
                    existingIndex = k;
                    break;
                }
            }
            if (existingIndex === -1) {
                sessionsModel.append({
                    key: nc.key,
                    name: nc.name,
                    command: nc.command,
                    workingDirectory: nc.workingDirectory,
                    icon: nc.icon,
                    autoStart: nc.autoStart,
                    startOnOpen: nc.startOnOpen,
                    keepShell: nc.keepShell,
                    sessionState: stateDead
                });
            } else {
                // A command edit lands in the model but does not kill a running
                // process — it takes effect on the next start.
                sessionsModel.setProperty(existingIndex, "name", nc.name);
                sessionsModel.setProperty(existingIndex, "command", nc.command);
                sessionsModel.setProperty(existingIndex, "icon", nc.icon);
                sessionsModel.setProperty(existingIndex, "workingDirectory", nc.workingDirectory);
                sessionsModel.setProperty(existingIndex, "autoStart", nc.autoStart);
                sessionsModel.setProperty(existingIndex, "startOnOpen", nc.startOnOpen);
                sessionsModel.setProperty(existingIndex, "keepShell", nc.keepShell);
                if (existingIndex !== j) {
                    sessionsModel.move(existingIndex, j, 1);
                }
            }
        }

        updateRunningCount();
        updateHasAutoStart();
        if (activeSessionIndex >= sessionsModel.count) {
            activeSessionIndex = Math.max(0, sessionsModel.count - 1);
        }
    }

    function updateRunningCount() {
        let count = 0;
        for (let i = 0; i < sessionsModel.count; i++) {
            let s = sessionsModel.get(i).sessionState;
            if (s === stateRunning || s === stateBackgrounded)
                count++;
        }
        runningCount = count;
    }

    function setSessionState(index, newState) {
        if (index < 0 || index >= sessionsModel.count)
            return;
        sessionsModel.setProperty(index, "sessionState", newState);
        updateRunningCount();
    }

    function updateHasAutoStart() {
        let any = false;
        for (let i = 0; i < sessionsModel.count; i++) {
            let s = sessionsModel.get(i);
            if (s.autoStart && !s.startOnOpen) {
                any = true;
                break;
            }
        }
        hasAutoStart = any;
    }

    // Setting the state to Running is what starts the KPart: TerminalSession
    // reacts to it. The delegate itself is unreachable from here — its
    // Repeater id lives in the fullRepresentation component scope — and when
    // the popup does not exist yet, its Component.onCompleted picks the
    // session up instead.
    function startSession(index) {
        setSessionState(index, stateRunning);
        activeSessionIndex = index;
    }

    function launchSession(index) {
        startSession(index);
        if (!expanded)
            expanded = true;
    }

    Component.onCompleted: {
        pluginAvailable = Utils.hasTerminalPlugin(root);
        initSessions();
        if (!pluginAvailable) {
            console.warn("Termibar: org.termibar plugin not found — run install.sh");
            return;
        }
        decoration = Qt.createQmlObject("import QtQml\nimport org.termibar 1.0\nQtObject {\n"
            + "readonly property int borderSize: DecorationSettings.borderSize\n"
            + "readonly property int bottomBorderSize: DecorationSettings.bottomBorderSize\n}", root, "decoration");
        windowEffects = Qt.createQmlObject("import QtQml\nimport org.termibar 1.0\nQtObject {\n"
            + "function apply(window, transparent, blur) { WindowEffects.apply(window, transparent, blur); }\n}",
            root, "windowEffects");
        // Autostart must not pop the popup open at login; the full
        // representation is preloaded instead (preloadFullRepresentation).
        // startOnOpen entries wait for the first expand (onExpandedChanged).
        let first = true;
        for (let i = 0; i < sessionsModel.count; i++) {
            let s = sessionsModel.get(i);
            if (s.autoStart && !s.startOnOpen) {
                setSessionState(i, stateRunning);
                if (first)
                    activeSessionIndex = i;
                first = false;
            }
        }
    }

    onTerminalsConfigChanged: reconcileSessions()

    // First expand has started the startOnOpen autostart terminals.
    property bool openedOnce: false

    onExpandedChanged: {
        if (root.expanded) {
            if (!openedOnce) {
                openedOnce = true;
                // Without a non-deferred autostart session, the first deferred
                // one becomes the active tab.
                let first = !hasAutoStart;
                for (let i = 0; i < sessionsModel.count; i++) {
                    let s = sessionsModel.get(i);
                    if (s.autoStart && s.startOnOpen && s.sessionState === stateDead) {
                        setSessionState(i, stateRunning);
                        if (first)
                            activeSessionIndex = i;
                        first = false;
                    }
                }
            }
            for (let i = 0; i < sessionsModel.count; i++) {
                if (sessionsModel.get(i).sessionState === stateBackgrounded) {
                    setSessionState(i, stateRunning);
                }
            }
        } else {
            for (let i = 0; i < sessionsModel.count; i++) {
                if (sessionsModel.get(i).sessionState === stateRunning) {
                    setSessionState(i, stateBackgrounded);
                }
            }
        }
    }

    compactRepresentation: MouseArea {
        id: compactRoot
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton

        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton)
            // TODO: restart active session
            {} else {
                root.expanded = !root.expanded;
            }
        }

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            active: compactRoot.containsMouse
        }

        Rectangle {
            visible: root.runningCount > 0
            width: Kirigami.Units.smallSpacing * 2
            height: width
            radius: width / 2
            color: Kirigami.Theme.positiveTextColor
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 1
        }

        PlasmaComponents.Label {
            visible: sessionsModel.count > 1
            text: root.runningCount > 0 ? root.runningCount : ""
            font.pixelSize: Kirigami.Units.iconSizes.small * 0.6
            font.bold: true
            color: Kirigami.Theme.backgroundColor
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 1

            background: Rectangle {
                visible: root.runningCount > 0
                color: Kirigami.Theme.highlightColor
                radius: height / 2
            }
        }
    }

    fullRepresentation: PlasmaExtras.Representation {
        id: popupRoot

        readonly property int configuredWidth: Math.round(Kirigami.Units.gridUnit * Plasmoid.configuration.terminalColumns * 0.35)
        readonly property int configuredHeight: Math.round(Kirigami.Units.gridUnit * Plasmoid.configuration.terminalRows * 0.75)

        // Only used for the very first open of a fresh widget; after that Plasma
        // has a saved size and ignores these (see applyPopupSize).
        Layout.preferredWidth: popupRoot.configuredWidth
        Layout.preferredHeight: popupRoot.configuredHeight
        Layout.minimumWidth: Kirigami.Units.gridUnit * 12
        Layout.minimumHeight: Kirigami.Units.gridUnit * 8

        // The terminal sits KWin's window border size away from the popup
        // edges, whatever padding the popup itself puts around us, so it is
        // framed like a normal window. Paddings may go negative.
        readonly property int windowLeftPadding: Window.window?.leftPadding ?? 0
        readonly property int windowRightPadding: Window.window?.rightPadding ?? 0
        readonly property int windowTopPadding: Window.window?.topPadding ?? 0
        readonly property int windowBottomPadding: Window.window?.bottomPadding ?? 0
        readonly property int sideBorder: root.decoration ? root.decoration.borderSize : 0
        readonly property int bottomBorder: root.decoration ? root.decoration.bottomBorderSize : 0
        readonly property bool framed: root.decoration !== null
        readonly property bool transparent: Plasmoid.configuration.transparentBackground
        // Without the plugin there is no border size to draw our own frame
        // around, so Plasma's stays.
        readonly property bool ownFrame: framed
        // The frame takes the terminal's background colour (theme colour until
        // a session reports one); text on it follows its lightness.
        readonly property color frameBase: terminalBackground.a > 0
            ? Qt.rgba(terminalBackground.r, terminalBackground.g, terminalBackground.b, 1)
            : Kirigami.Theme.backgroundColor
        readonly property color frameText: 0.299 * frameBase.r + 0.587 * frameBase.g + 0.114 * frameBase.b < 0.5
            ? "#fcfcfc" : "#232629"
        // A preloaded popup can exist before the plugin proxy does.
        onOwnFrameChanged: applyBackgroundSetting()

        leftPadding: framed ? sideBorder - windowLeftPadding : 0
        rightPadding: framed ? sideBorder - windowRightPadding : 0
        topPadding: framed && !header.visible ? sideBorder - windowTopPadding : 0
        bottomPadding: framed ? bottomBorder - windowBottomPadding : 0

        // Active session's Konsole background (alpha = profile opacity), set by
        // the session delegates.
        property color terminalBackground: "transparent"
        // Active session's Konsole colour scheme Blur setting, set likewise.
        property bool terminalBlur: false
        onTerminalBlurChanged: applyWindowEffects()

        // Plasma's own popup background is always hidden, and everything around
        // the terminal (border strips and the tab header) is a rounded,
        // outlined frame of ours in the terminal's background colour: opaque, or
        // at the terminal's opacity with a transparent popup, so the popup
        // reads as one surface. Our own because the terminal is a separate
        // surface with square corners that cannot be clipped: its corner has
        // to sit inside the frame's curve, which only holds for our radius
        // (Kirigami.Units.cornerRadius), not Plasma's larger one. Never painted
        // under the terminal, which would blend its translucency twice. The
        // negative insets stretch the background over the whole popup window.
        leftInset: -windowLeftPadding
        rightInset: -windowRightPadding
        topInset: -windowTopPadding
        bottomInset: -windowBottomPadding
        background: Item {
            id: frameTint
            visible: popupRoot.ownFrame

            readonly property real termLeft: popupRoot.windowLeftPadding + popupRoot.contentItem.x
            readonly property real termTop: popupRoot.windowTopPadding + popupRoot.contentItem.y
            readonly property real termRight: termLeft + popupRoot.contentItem.width
            readonly property real termBottom: termTop + popupRoot.contentItem.height

            // The terminal's own opacity with a transparent popup (opaque until
            // the first session reports), else fully opaque.
            readonly property real frameAlpha: popupRoot.transparent && popupRoot.terminalBackground.a > 0 ? popupRoot.terminalBackground.a : 1
            readonly property color frameColor: Qt.alpha(popupRoot.frameBase, frameAlpha)
            readonly property color lineColor: Qt.alpha(root.pinned ? Kirigami.Theme.highlightColor
                : Kirigami.ColorUtils.linearInterpolation(
                    popupRoot.frameBase, popupRoot.frameText, 0.2), frameAlpha)

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                ShapePath { // frame, with a hole where the terminal is
                    fillColor: frameTint.frameColor
                    strokeColor: "transparent"
                    fillRule: ShapePath.OddEvenFill
                    PathRectangle {
                        width: frameTint.width
                        height: frameTint.height
                        radius: Kirigami.Units.cornerRadius
                        bottomLeftRadius: 0
                        bottomRightRadius: 0
                    }
                    PathRectangle {
                        x: frameTint.termLeft
                        y: frameTint.termTop
                        width: frameTint.termRight - frameTint.termLeft
                        height: frameTint.termBottom - frameTint.termTop
                    }
                }
                ShapePath { // 1px outline of the outer edge
                    fillColor: "transparent"
                    strokeColor: frameTint.lineColor
                    strokeWidth: 1
                    PathRectangle {
                        x: 0.5
                        y: 0.5
                        width: frameTint.width - 1
                        height: frameTint.height - 1
                        radius: Kirigami.Units.cornerRadius - 0.5
                        bottomLeftRadius: 0
                        bottomRightRadius: 0
                    }
                }
            }
        }

        function applyAnimationSetting() {
            if (!Plasmoid.configuration.disableAnimation)
                return;
            let win = popupRoot.Window.window;
            if (win && typeof win.animated !== "undefined") {
                win.animated = false;
            }
        }

        // Plasma offers no way to turn the popup background off, so hide its
        // DialogBackground item (an unexported child of the window's contentItem)
        // in favour of our own frame (see frameTint). Relies on a Plasma
        // internal: if the item is not found Plasma's frame simply stays,
        // opaque.
        // backgroundHints must not be assigned here — that would replace a
        // binding in Plasma's CompactApplet.qml.
        function applyBackgroundSetting() {
            let win = popupRoot.Window.window;
            if (!win || !win.contentItem)
                return;
            let kids = win.contentItem.children;
            for (let i = 0; i < kids.length; i++) {
                if (String(kids[i]).indexOf("DialogBackground") !== -1) {
                    kids[i].visible = !popupRoot.ownFrame;
                    dialogBackground = kids[i];
                    return;
                }
            }
        }

        // The DialogBackground found by applyBackgroundSetting, or null. var:
        // its maskChanged signal is not known to the type checker.
        property var dialogBackground: null

        // Plasma sets its own blur and background contrast on the popup window
        // whenever the DialogBackground's mask changes, which Konsole would
        // not (it blurs only for a colour scheme with Blur set, and never adds
        // contrast). So a transparent popup gets Konsole's effects after every
        // such change; otherwise Plasma's stand.
        function applyWindowEffects() {
            let win = popupRoot.Window.window;
            if (root.windowEffects && win)
                root.windowEffects.apply(win, Plasmoid.configuration.transparentBackground, popupRoot.terminalBlur);
        }

        // Makes Plasma set its effects again once the popup is no longer
        // transparent: flipping the frame's SVG status and back makes the
        // frame re-announce its mask, and leaves it as it was.
        function restorePlasmaEffects() {
            let frame = dialogBackground ? dialogBackground.children[0] : null;
            if (!frame || frame.status === undefined)
                return;
            const status = frame.status;
            frame.status = status === KSvg.Svg.Normal ? KSvg.Svg.Selected : KSvg.Svg.Normal;
            frame.status = status;
        }

        Connections {
            target: popupRoot.dialogBackground
            // Deferred: QML handlers run before C++ connections, so Plasma's
            // own handler has not set its effects yet at this point.
            function onMaskChanged() {
                Qt.callLater(popupRoot.applyWindowEffects);
            }
        }

        // AppletPopup writes popupWidth/popupHeight into the applet config on
        // every hide, and once such a size exists its updateSize() returns early
        // and never looks at Layout.preferredWidth/Height again. So the configured
        // size has to be pushed onto the popup window itself, on every open.
        // Consequence: dragging the popup edge works but is not remembered.
        function applyPopupSize() {
            let win = popupRoot.Window.window;
            if (!win)
                return;
            win.width = popupRoot.configuredWidth;
            win.height = popupRoot.configuredHeight;
        }

        // Sessions autostarted before the popup existed start themselves: each
        // TerminalSession checks its state once its own bindings are ready.
        Component.onCompleted: {
            applyAnimationSetting();
            applyBackgroundSetting();
            applyPopupSize();
            applyWindowEffects();
        }
        onWindowChanged: {
            applyAnimationSetting();
            applyBackgroundSetting();
            applyPopupSize();
            applyWindowEffects();
        }
        onConfiguredWidthChanged: applyPopupSize()
        onConfiguredHeightChanged: applyPopupSize()

        // The popup window outlives a single open/close cycle, so the handlers
        // above only ever fire once. Plasma restores its saved size on each show
        // (including a size the user dragged to), which is why the configured
        // size has to be re-applied every time the popup becomes visible.
        Connections {
            target: popupRoot.Window.window
            function onVisibleChanged(visible) {
                if (visible) {
                    popupRoot.applyBackgroundSetting();
                    popupRoot.applyPopupSize();
                    popupRoot.applyWindowEffects();
                }
            }
        }

        Connections {
            target: Plasmoid.configuration
            function onTransparentBackgroundChanged() {
                popupRoot.applyBackgroundSetting();
                if (Plasmoid.configuration.transparentBackground)
                    popupRoot.applyWindowEffects();
                else
                    popupRoot.restorePlasmaEffects();
            }
        }

        header: PlasmaExtras.PlasmoidHeading {
            visible: sessionsModel.count > 1
            height: visible ? implicitHeight : 0
            // The heading's background already reaches the window edges; this
            // lines the tabs up with the terminal below.
            leftPadding: popupRoot.framed ? popupRoot.sideBorder - popupRoot.windowLeftPadding : 0
            rightPadding: popupRoot.framed ? popupRoot.sideBorder - popupRoot.windowRightPadding : 0
            topPadding: popupRoot.framed ? popupRoot.sideBorder - popupRoot.windowTopPadding : 0
            // frameTint paints this area instead.
            background.opacity: popupRoot.ownFrame ? 0 : 1
            Kirigami.Theme.textColor: popupRoot.frameText

            // TabButton's own contentItem must stay in place (its internals
            // reach into contentItem.label) and it must sit in a TabBar (its
            // focus binding reads TabBar.tabBar), so the state dot is a plain
            // child in the left padding rather than part of the content.
            PlasmaComponents.TabBar {
                id: tabBar
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Math.min(parent.width, sessionsModel.count * Kirigami.Units.gridUnit * 8)

                // activeSessionIndex is the single source of truth; the bar only
                // mirrors it and owns checked. The bar writes currentIndex itself
                // (clicks, its ListView resetting to 0 after it fills, arrow keys,
                // tab removal), which would destroy a plain property binding, so a
                // Binding element re-asserts on every activeSessionIndex change and
                // followActive() snaps any other move back. Clicks reach
                // activeSessionIndex through onClicked below.
                Binding {
                    target: tabBar
                    property: "currentIndex"
                    value: root.activeSessionIndex
                    when: tabBar.count === sessionsModel.count
                }
                function followActive() {
                    if (count !== sessionsModel.count)
                        return;
                    if (currentIndex !== root.activeSessionIndex)
                        currentIndex = root.activeSessionIndex;
                    // Removing the current tab at index 0 leaves currentIndex at 0
                    // without checking the tab that slid into place.
                    if (currentItem)
                        currentItem.checked = true;
                }
                onCurrentIndexChanged: Qt.callLater(followActive)
                onCountChanged: Qt.callLater(followActive)

                Repeater {
                    model: sessionsModel

                    PlasmaComponents.TabButton {
                        leftPadding: Kirigami.Units.smallSpacing * 2 + stateDot.width

                        text: model.name
                        icon.name: model.icon
                        icon.width: Kirigami.Units.iconSizes.small
                        icon.height: Kirigami.Units.iconSizes.small

                        onClicked: {
                            root.activeSessionIndex = index;
                        }

                        Rectangle {
                            id: stateDot
                            anchors.left: parent.left
                            anchors.leftMargin: Kirigami.Units.smallSpacing
                            anchors.verticalCenter: parent.verticalCenter
                            width: Kirigami.Units.smallSpacing * 1.5
                            height: width
                            radius: width / 2
                            color: {
                                switch (model.sessionState) {
                                case root.stateRunning:
                                case root.stateBackgrounded:
                                    return Kirigami.Theme.positiveTextColor;
                                case root.stateExited:
                                    return Kirigami.Theme.negativeTextColor;
                                default:
                                    return Kirigami.Theme.disabledTextColor;
                                }
                            }
                        }
                    }
                }
            }
        }

        // Without the native plugin TerminalSession.qml cannot even compile, so
        // it must not be instantiated at all in that case.
        contentItem: Loader {
            sourceComponent: root.pluginAvailable ? sessionsView : missingPluginView
        }

        Component {
            id: sessionsView

            StackLayout {
                id: terminalStack
                currentIndex: root.activeSessionIndex

                Repeater {
                    id: sessionsRepeater
                    model: sessionsModel

                    TerminalSession {
                        id: session
                        isActive: root.activeSessionIndex === index
                        translucent: Plasmoid.configuration.transparentBackground
                        pinShortcut: Plasmoid.configuration.pinShortcut
                        onPinToggled: root.pinned = !root.pinned

                        Binding {
                            target: popupRoot
                            property: "terminalBackground"
                            value: session.backgroundColor
                            when: session.isActive && session.backgroundColor.valid
                            restoreMode: Binding.RestoreNone
                        }
                        Binding {
                            target: popupRoot
                            property: "terminalBlur"
                            value: session.blur
                            when: session.isActive
                            restoreMode: Binding.RestoreNone
                        }

                        onExited: {
                            root.setSessionState(sessionIndex, root.stateExited);

                            if (Plasmoid.configuration.closeOnExit && sessionsModel.count <= 1) {
                                root.expanded = false;
                            }
                        }
                        onRestartRequested: {
                            root.launchSession(sessionIndex);
                        }
                    }
                }
            }
        }

        Component {
            id: missingPluginView

            ColumnLayout {
                spacing: Kirigami.Units.largeSpacing

                Item { Layout.fillHeight: true }

                Kirigami.Icon {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: Kirigami.Units.iconSizes.large
                    Layout.preferredHeight: Kirigami.Units.iconSizes.large
                    source: "dialog-error"
                }

                PlasmaComponents.Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: i18n("Terminal plugin not found")
                }

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.gridUnit
                    Layout.rightMargin: Kirigami.Units.gridUnit
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    opacity: 0.7
                    text: i18n("Termibar needs its native QML plugin, which is not part of the widget package. Run install.sh from the Termibar source to build and install it.")
                }

                Item { Layout.fillHeight: true }
            }
        }
    }

    // Builds the full representation (and so starts autostart sessions) without
    // opening the popup. Must come after the fullRepresentation assignment:
    // the setter is a no-op while fullRepresentation is unset.
    preloadFullRepresentation: root.pluginAvailable && root.hasAutoStart
}
