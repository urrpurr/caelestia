pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Caelestia
import Caelestia.Components
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.services

ClipRect {
    id: root

    required property ShellScreen screen
    required property bool fullscreen

    readonly property HyprlandMonitor monitor: Hypr.monitorFor(screen)
    readonly property bool onSpecial: !!Hypr.specialWorkspaceFor(monitor)

    // Custom: every screen's workspaces, grouped per screen (upstream's shown/showUnoccupied/perMonitor
    // windowing doesn't apply). Monitors sorted by physical x position, so index 0 is the leftmost screen.
    readonly property var monitorsByPos: [...Hypr.monitors.values].sort((a, b) => (a.lastIpcObject?.x ?? 0) - (b.lastIpcObject?.x ?? 0))

    property real blur: onSpecial ? 1 : 0

    implicitWidth: Tokens.sizes.bar.innerWidth
    implicitHeight: groups.implicitHeight

    // Custom: no shared background; each screen group draws its own pill below
    color: "transparent"
    radius: Tokens.rounding.full

    Item {
        anchors.fill: parent
        scale: root.onSpecial ? 0.8 : 1
        opacity: root.onSpecial ? 0.5 : 1
        visible: !root.fullscreen

        layer.enabled: root.blur > 0
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: root.blur
            blurMax: 32
        }

        // One pill per screen (leftmost screen on top), no header. The pill of the screen this bar
        // is on gets a faint accent tint. Filled accent capsule = focused screen's active workspace;
        // outline ring = other screens' active one.
        ColumnLayout {
            id: groups

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top

            spacing: Tokens.padding.small

            Repeater {
                model: root.monitorsByPos.length

                Item {
                    id: group

                    required property int index
                    readonly property HyprlandMonitor mon: root.monitorsByPos[index] ?? null
                    // Numbered workspaces only, same predicate as upstream (address is "1", "2", ... since Hyprland 0.57)
                    readonly property var wsAddresses: Hypr.workspaces.values.filter(w => w.monitor === group.mon && Number.isInteger(Number(w.address))).map(w => w.address).sort((a, b) => Number(a) - Number(b))
                    readonly property string activeWsAddress: mon?.activeWorkspace?.address ?? ""
                    readonly property bool isThisScreen: root.monitor === mon
                    readonly property bool monFocused: Hypr.focusedMonitor === mon
                    readonly property Workspace activeItem: {
                        CUtils.dependency(list.itemsDirty);
                        return list.itemAtIndex(wsAddresses.indexOf(activeWsAddress)) as Workspace;
                    }

                    Layout.fillWidth: true
                    implicitHeight: list.layoutHeight + Tokens.padding.extraSmall * 2

                    StyledRect {
                        anchors.fill: parent
                        radius: Tokens.rounding.full
                        color: group.isThisScreen ? Qt.tint(Colours.tPalette.surfaceContainer, Qt.alpha(Colours.palette.primary, 0.12)) : Colours.tPalette.surfaceContainer
                    }

                    StyledRect {
                        visible: group.activeItem !== null
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: list.y + (group.activeItem?.LazyListView.layoutY ?? 0)
                        implicitWidth: Tokens.sizes.bar.innerWidth - Tokens.padding.small
                        implicitHeight: group.activeItem?.LazyListView.preferredHeight ?? 0
                        radius: Tokens.rounding.full
                        color: group.monFocused ? Colours.palette.primary : "transparent"
                        border.width: group.monFocused ? 0 : 1
                        border.color: Colours.palette.outline

                        Behavior on y {
                            Anim {}
                        }

                        Behavior on implicitHeight {
                            Anim {}
                        }
                    }

                    LazyListView {
                        id: list

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Tokens.padding.extraSmall
                        implicitHeight: contentHeight

                        spacing: 0
                        removeDuration: Tokens.anim.durations.expressiveDefaultEffects

                        model: ScriptModel {
                            values: group.wsAddresses
                        }

                        delegate: Workspace {
                            activeWsAddress: group.activeWsAddress
                            ws: modelData
                            monitor: group.mon
                            monFocused: group.monFocused
                            // Number comes from the stock Text display (empty labels in shell.json)
                            showNumber: false

                            displayType: Config.bar.workspaces.displayType
                            showWindows: Config.bar.workspaces.showWindows
                            iconRules: GlobalConfig.bar.workspaces.workspaceIcons
                            activeLabel: Config.bar.workspaces.activeLabel
                            occupiedLabel: Config.bar.workspaces.occupiedLabel
                            label: Config.bar.workspaces.label
                        }
                    }

                    MouseArea {
                        // Fork: workspace clicks disabled. Owner switches workspaces
                        // by keyboard only, and clicking the active workspace toggled
                        // the empty "special" special workspace (★), which looked like
                        // the bar broke. Scrolling is off via bar.scrollActions.workspaces.
                        enabled: false
                        anchors.fill: list
                        onClicked: event => {
                            const ws = (list.itemAt(event.x, event.y) as Workspace)?.ws;
                            if (!ws)
                                return;
                            if (Hypr.focusedWorkspace?.address !== ws)
                                Hypr.focusWorkspace(ws);
                            else
                                Hypr.toggleSpecial("special");
                        }
                    }
                }
            }
        }

        Behavior on scale {
            Anim {}
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }

    Loader {
        id: specialWs

        anchors.fill: parent

        asynchronous: true
        active: opacity > 0
        opacity: root.onSpecial ? 1 : 0

        sourceComponent: Item {
            StyledRect {
                anchors.fill: parent
                radius: Tokens.rounding.full
                color: Qt.alpha("black", Colours.mode === ColoursImpl.Light ? 0 : 0.2)
            }

            SpecialWorkspaces {
                anchors.fill: parent
                anchors.margins: Tokens.padding.extraSmall
                monitor: root.monitor

                scale: 0.5
                Component.onCompleted: scale = Qt.binding(() => root.onSpecial ? 1 : 0.5)

                Behavior on scale {
                    Anim {}
                }
            }
        }

        Behavior on opacity {
            Anim {
                type: Anim.DefaultEffects
            }
        }
    }

    Behavior on blur {
        Anim {
            type: Anim.StandardSmall
        }
    }

    Behavior on implicitHeight {
        Anim {}
    }
}
