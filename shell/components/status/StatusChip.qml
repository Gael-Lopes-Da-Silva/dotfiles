// Top-right chip: battery, clock, and the notice bell. Options live in config.json "status".
import QtQuick
import Quickshell
import qs.services
import qs.lib

Item {
	id: root

	signal timeClicked()
	signal batteryClicked()
	signal noticesClicked()

	property string activePage: ""
	readonly property real buttonPadX: Config.status.padX
	readonly property real buttonPadY: Config.status.padY
	readonly property real buttonGap: Config.status.gap
	readonly property real noticeWidth: Math.max(timeRow.implicitHeight + buttonPadY * 2, noticeRow.implicitWidth + buttonPadX * 2)
	readonly property real contentWidth: noticeWidth + buttonGap + timeRow.implicitWidth + buttonPadX * 2 + (batteryHit.visible ? buttonGap + batteryRow.implicitWidth + buttonPadX * 2 : 0)
	readonly property real contentHeight: Math.max(timeRow.implicitHeight, noticeRow.implicitHeight, batteryHit.visible ? batteryRow.implicitHeight : 0)

	implicitWidth: contentWidth + Theme.padding * 2
	implicitHeight: contentHeight + Theme.padding * 2

	property string timeText: Qt.formatTime(clock.now, Config.status.timeFormat)

	function clockGlyph() {
		return Config.icon(Config.status.clockIcon)
	}

	function syncClock() {
		const current = new Date()
		if (Qt.formatTime(current, Config.status.timeFormat) !== Qt.formatTime(clock.now, Config.status.timeFormat))
			clock.now = current
	}

	QtObject {
		id: clock
		property date now: new Date()
	}

	Timer {
		interval: Config.status.tick
		running: true
		repeat: true
		triggeredOnStart: true
		onTriggered: root.syncClock()
	}

	Row {
		id: row
		anchors.right: parent.right
		anchors.rightMargin: Theme.padding
		anchors.verticalCenter: parent.verticalCenter
		spacing: root.buttonGap

		Item {
			id: batteryHit
			visible: PowerState.hasBattery
			implicitWidth: batteryRow.implicitWidth + root.buttonPadX * 2
			implicitHeight: batteryRow.implicitHeight + root.buttonPadY * 2

			Rectangle {
				anchors.fill: parent
				radius: Theme.buttonRadius
				color: {
					if (batteryHover.containsMouse)
						return Theme.ink(root.activePage === "battery" ? Theme.buttonHover : Theme.hover)
					return root.activePage === "battery" ? Theme.ink(Theme.selected) : "transparent"
				}
			}

			Row {
				id: batteryRow
				anchors.centerIn: parent
				spacing: Theme.gap

				Text {
					text: PowerState.batteryGlyph()
					color: Theme.foreground
					font.family: Theme.iconFont
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}

				Text {
					text: PowerState.percent + "%"
					color: Theme.foreground
					font.family: Theme.fontFamily
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}
			}

			MouseArea {
				id: batteryHover
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.batteryClicked()
			}
		}

		Item {
			implicitWidth: timeRow.implicitWidth + root.buttonPadX * 2
			implicitHeight: timeRow.implicitHeight + root.buttonPadY * 2

			Rectangle {
				anchors.fill: parent
				radius: Theme.buttonRadius
				color: {
					if (timeHover.containsMouse)
						return Theme.ink(root.activePage === "time" ? Theme.buttonHover : Theme.hover)
					return root.activePage === "time" ? Theme.ink(Theme.selected) : "transparent"
				}
			}

			Row {
				id: timeRow
				anchors.centerIn: parent
				spacing: Theme.gap

				Text {
					text: root.clockGlyph()
					color: Theme.foreground
					font.family: Theme.iconFont
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}

				Text {
					text: root.timeText
					color: Theme.foreground
					font.family: Theme.fontFamily
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}
			}

			MouseArea {
				id: timeHover
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.timeClicked()
			}
		}

		Item {
			id: noticeHit
			implicitWidth: root.noticeWidth
			implicitHeight: timeRow.implicitHeight + root.buttonPadY * 2

			Rectangle {
				anchors.fill: parent
				radius: Theme.buttonRadius
				color: {
					if (noticeHover.containsMouse)
						return Theme.ink(root.activePage === "notices" ? Theme.buttonHover : Theme.hover)
					return root.activePage === "notices" ? Theme.ink(Theme.selected) : "transparent"
				}
			}

			Row {
				id: noticeRow
				anchors.centerIn: parent
				spacing: Theme.gap

				Text {
					text: Config.icon(NoticeState.quiet ? Config.notices.bellOffIcon : Config.notices.bellIcon)
					color: Theme.foreground
					font.family: Theme.iconFont
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}

				Text {
					visible: NoticeState.historyCount > 0
					text: NoticeState.historyCount
					color: Theme.foreground
					font.family: Theme.fontFamily
					font.pixelSize: Theme.chipIcon
					anchors.verticalCenter: parent.verticalCenter
				}
			}

			MouseArea {
				id: noticeHover
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: root.noticesClicked()
			}
		}
	}
}
