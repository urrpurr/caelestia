pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.services
import qs.utils
import qs.modules.bar.components.status

StyledRect {
    id: root

    property color colour: Colours.palette.secondary
    // Fork: mute alarm colour for speaker/mic icons. Theme's m3error (owner
    // tried vivid #ff3333 2026-08-14, chose the theme pastel — swap the value
    // back if a mute ever gets overlooked again).
    readonly property color mutedColour: Colours.palette.error
    readonly property alias items: iconColumn

    // Fork: right-click popout opening (owner dislikes hover triggers).
    // Mirrors the assignments Bar.qml's hover path makes; hover for status
    // icons is disabled via bar.popouts.statusIcons=false in shell.json.
    property var popouts
    property Item barRoot

    function openPopout(name: string, icon: Item): void {
        if (!popouts || !barRoot)
            return;
        popouts.currentName = name;
        popouts.currentCenter = Qt.binding(() => icon.mapToItem(barRoot, 0, icon.implicitHeight / 2).y);
        popouts.hasCurrent = true;
    }

    readonly property int spacing: Tokens.spacing.medium / 2

    // Index of the first/last entry that isn't collapsed, for edge margin gating
    readonly property int firstPresent: {
        const values = model.values;
        for (let i = 0; i < values.length; i++)
            if (!collapsed(values[i]))
                return i;
        return -1;
    }
    readonly property int lastPresent: {
        const values = model.values;
        for (let i = values.length - 1; i >= 0; i--)
            if (!collapsed(values[i]))
                return i;
        return -1;
    }

    // Entries that can shrink to nothing, spacing included
    function collapsed(entry: var): bool {
        if (entry.id === "lockStatus")
            return !Hypr.capsLock && !Hypr.numLock;
        return false;
    }

    color: Colours.tPalette.surfaceContainer
    radius: Tokens.rounding.full

    clip: true
    implicitWidth: Tokens.sizes.bar.innerWidth
    implicitHeight: iconColumn.implicitHeight + Tokens.padding.medium * 2

    ColumnLayout {
        id: iconColumn

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.padding.medium

        spacing: 0

        // Fork addition: brightness icon — hovering opens the per-screen
        // brightness slider popout (name maps to BrightnessPopout via
        // popouts/Content.qml). Mouse-only control; scroll actions are banned.
        Item {
            readonly property string name: "brightness"

            Layout.alignment: Qt.AlignHCenter
            implicitWidth: brightnessIcon.implicitWidth
            implicitHeight: brightnessIcon.implicitHeight + Tokens.padding.small

            MaterialIcon {
                id: brightnessIcon

                anchors.centerIn: parent

                text: "brightness_6"
                color: root.colour
                fontStyle: Tokens.font.icon.medium

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.RightButton
                    onClicked: root.openPopout("brightness", brightnessIcon)
                }
            }
        }

        Repeater {
            model: ScriptModel {
                id: model

                values: root.Config.bar.statusIcons.values.filter(e => e.enabled)
            }

            DelegateChooser {
                role: "id"

                DelegateChoice {
                    roleValue: "lockStatus"
                    delegate: EntryWrapper {
                        LockStatus {
                            colour: root.colour
                            parentSpacing: root.spacing
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "audio"
                    delegate: EntryWrapper {
                        margin: Tokens.spacing.extraSmall / 2

                        MaterialIcon {
                            id: audioIcon

                            animate: true
                            text: Icons.getVolumeIcon(Audio.volume, Audio.muted)
                            // Fork: red when muted — mute state must be glanceable
                            // (owner lost 5 min to an invisible mic mute, 2026-08-14)
                            color: Audio.muted ? root.mutedColour : root.colour
                            fontStyle: Tokens.font.icon.medium
                            fill: 1

                            // Fork: left-click toggles output mute; right-click
                            // opens the audio popout (hover disabled)
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: event => {
                                    if (event.button === Qt.RightButton) {
                                        root.openPopout("audio", audioIcon);
                                        return;
                                    }
                                    const a = Audio.sink?.audio;
                                    if (a)
                                        a.muted = !a.muted;
                                }
                            }
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "microphone"
                    delegate: EntryWrapper {
                        margin: Tokens.spacing.extraSmall / 2
                        // Fork: default name ("microphone") → dedicated MicPopout,
                        // no longer the combined audio popout

                        MaterialIcon {
                            id: micIcon

                            animate: true
                            text: Icons.getMicVolumeIcon(Audio.sourceVolume, Audio.sourceMuted)
                            // Fork: red when muted (see speaker icon comment)
                            color: Audio.sourceMuted ? root.mutedColour : root.colour
                            fontStyle: Tokens.font.icon.medium
                            fill: 1

                            // Fork: left-click toggles mic mute; right-click
                            // opens the mic popout (hover disabled)
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: event => {
                                    if (event.button === Qt.RightButton) {
                                        root.openPopout("microphone", micIcon);
                                        return;
                                    }
                                    const a = Audio.source?.audio;
                                    if (a)
                                        a.muted = !a.muted;
                                }
                            }
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "kbLayout"
                    delegate: EntryWrapper {
                        StyledText {
                            animate: true
                            text: Hypr.kbLayout
                            color: root.colour
                            font: Tokens.font.mono.medium
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "network"
                    delegate: EntryWrapper {
                        MaterialIcon {
                            id: networkIcon

                            animate: true
                            text: Nmcli.activeEthernet ? "cable" : Nmcli.active ? Icons.getNetworkIcon(Nmcli.active.strength ?? 0) : "wifi_off"
                            color: root.colour

                            // Fork: right-click opens the network popout (hover disabled)
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.RightButton
                                onClicked: root.openPopout("network", networkIcon)
                            }
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "bluetooth"
                    delegate: EntryWrapper {
                        BluetoothStatus {
                            colour: root.colour
                        }
                    }
                }
                DelegateChoice {
                    roleValue: "battery"
                    delegate: EntryWrapper {
                        BatteryStatus {
                            colour: root.colour
                        }
                    }
                }
            }
        }
    }

    component EntryWrapper: Item {
        required property var modelData
        required property int index
        property int margin: root.spacing / 2
        readonly property bool present: !root.collapsed(modelData)
        property real topGap: present && index !== root.firstPresent ? margin : 0
        property real bottomGap: present && index !== root.lastPresent ? margin : 0
        default property Item item
        property string name: modelData.id.toLowerCase()

        Layout.topMargin: Math.round(topGap)
        Layout.bottomMargin: Math.round(bottomGap)
        Layout.alignment: Qt.AlignHCenter

        implicitWidth: item?.implicitWidth ?? 0
        implicitHeight: item?.implicitHeight ?? 0

        children: item

        Behavior on topGap {
            Anim {
                type: Anim.SlowEffects
            }
        }

        Behavior on bottomGap {
            Anim {
                type: Anim.SlowEffects
            }
        }
    }
}
