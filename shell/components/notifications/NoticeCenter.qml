// Notice center. Notification history page inside the status menu.
// Options live in config.json "notices".
import QtQuick
import qs.components.controls
import qs.services
import qs.lib

Column {
	id: root

	property real maxHeight: 480
	readonly property real listLimit: {
		let used = quietRow.height
		if (clearRow.visible)
			used += spacing + clearRow.height
		if (NoticeState.historyCount > 0)
			used += spacing
		return Math.max(Theme.rowHeight * 2, maxHeight - used)
	}
	readonly property real fullHeight: {
		const _ = NoticeState.historyRevision
		const count = NoticeState.historyCount
		let total = 0
		for (let i = 0; i < count; i++) {
			const row = NoticeState.history.get(i)
			const height = Number(row.rowHeight)
			total += height > 0 ? height : NoticeState.defaultHistoryHeight()
		}
		return total + Math.max(0, count - 1) * Theme.menuSpacing
	}
	property string anchorNid: ""
	property real anchorOffset: 0
	property real anchorY: 0
	property bool anchorValid: false

	function captureAnchor() {
		anchorY = flick.contentY
		anchorValid = false
		if (anchorY <= 0)
			return
		const index = flick.indexAt(0, anchorY)
		const item = index >= 0 ? flick.itemAtIndex(index) : null
		if (!item)
			return
		anchorNid = String(item.nid)
		anchorOffset = anchorY - item.y
		anchorValid = true
	}

	function restoreAnchor() {
		const revision = NoticeState.historyStructureRevision
		const y = anchorY
		const nid = anchorNid
		const offset = anchorOffset
		const valid = anchorValid
		Qt.callLater(() => {
			if (revision !== NoticeState.historyStructureRevision)
				return
			const maximum = Math.max(0, fullHeight - flick.height)
			if (y <= 0) {
				flick.contentY = 0
				anchorValid = false
				return
			}
			if (valid) {
				for (let i = 0; i < NoticeState.historyCount; i++) {
					if (String(NoticeState.history.get(i).nid) !== nid)
						continue
					flick.positionViewAtIndex(i, ListView.Beginning)
					flick.contentY = Math.max(0, Math.min(maximum, flick.contentY + offset))
					anchorValid = false
					return
				}
			}
			flick.contentY = Math.max(0, Math.min(maximum, y))
			anchorValid = false
		})
	}

	spacing: 2

	Connections {
		target: NoticeState
		function onHistoryAboutToChange() {
			root.captureAnchor()
		}
		function onHistoryStructureRevisionChanged() {
			root.restoreAnchor()
		}
	}

	function when(at) {
		return Qt.formatTime(new Date(at), Config.status.timeFormat)
	}

	function glyph(local, urgent) {
		if (Number(urgent) === 1)
			return Config.icon(Config.notices.alertIcon)
		if (Number(local) === 1)
			return Config.icon(Config.notices.checkIcon)
		return Config.icon(Config.notices.bellIcon)
	}

	Item {
		id: quietRow
		width: parent.width
		height: Theme.rowHeight

		Rectangle {
			anchors.fill: parent
			anchors.leftMargin: Theme.inset
			anchors.rightMargin: Theme.inset
			radius: Theme.radius
			color: quietHover.containsMouse ? Theme.ink(Theme.buttonHover) : Theme.ink(Theme.wash)
		}

		Text {
			id: quietIcon
			anchors.left: parent.left
			anchors.leftMargin: Theme.menuInset
			anchors.verticalCenter: parent.verticalCenter
			text: Config.icon(NoticeState.quiet ? Config.notices.bellOffIcon : Config.notices.bellIcon)
			color: Theme.foreground
			font.family: Theme.iconFont
			font.pixelSize: Theme.iconSize
		}

		Text {
			anchors.left: quietIcon.right
			anchors.leftMargin: Theme.gap
			anchors.right: quietSwitch.left
			anchors.rightMargin: Theme.gap
			anchors.verticalCenter: parent.verticalCenter
			text: "Do not disturb"
			color: Theme.foreground
			font.family: Theme.fontFamily
			font.pixelSize: Theme.headingSize
			elide: Text.ElideRight
		}

		Toggle {
			id: quietSwitch
			anchors.right: parent.right
			anchors.rightMargin: Theme.menuEdge
			anchors.verticalCenter: parent.verticalCenter
			on: NoticeState.quiet
		}

		MouseArea {
			id: quietHover
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: NoticeState.quiet = !NoticeState.quiet
		}
	}

	Item {
		id: clearRow
		width: parent.width
		height: 28
		visible: NoticeState.historyCount > 0

		Item {
			anchors.right: parent.right
			anchors.rightMargin: Theme.inset
			anchors.verticalCenter: parent.verticalCenter
			implicitWidth: clearLabel.implicitWidth + 16
			implicitHeight: clearLabel.implicitHeight + 8
			width: implicitWidth
			height: implicitHeight

			Rectangle {
				anchors.fill: parent
				radius: Theme.buttonRadius
				color: clearHover.containsMouse ? Theme.ink(Theme.hover) : "transparent"
			}

			Text {
				id: clearLabel
				anchors.centerIn: parent
				text: "Clear"
				color: clearHover.containsMouse ? Theme.foreground : Theme.ink(Theme.muted)
				font.family: Theme.fontFamily
				font.pixelSize: Theme.smallSize
			}

			MouseArea {
				id: clearHover
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: NoticeState.clearHistory()
			}
		}
	}

	Text {
		id: emptyNote
		visible: NoticeState.historyCount === 0
		width: parent.width
		text: "No notifications"
		color: Theme.ink(Theme.muted)
		font.family: Theme.fontFamily
		font.pixelSize: Theme.fontSize
		horizontalAlignment: Text.AlignHCenter
		topPadding: 12
		bottomPadding: 16
	}

	Item {
		width: parent.width
		visible: NoticeState.historyCount > 0
		implicitHeight: Math.min(root.fullHeight, root.listLimit)
		height: implicitHeight

		ListView {
			id: flick
			anchors.fill: parent
			contentWidth: width
			contentHeight: root.fullHeight
			model: NoticeState.history
			spacing: Theme.menuSpacing
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			flickableDirection: Flickable.VerticalFlick
			interactive: contentHeight > height + 1
			cacheBuffer: Math.max(120, Theme.rowHeight * 3)
			onContentHeightChanged: {
				if (Math.abs(contentHeight - root.fullHeight) > 0.5)
					contentHeight = Qt.binding(() => root.fullHeight)
				contentY = Math.max(0, Math.min(contentY, Math.max(0, contentHeight - height)))
			}

			delegate: Item {
				id: row
				required property int index
				required property var nid
				required property string app
				required property string summary
				required property string body
				required property string icon
				required property real at
				required property var urgent
				required property var local
				required property string kind
				required property real rowHeight
				readonly property real measuredHeight: copy.implicitHeight + Theme.inset * 2
				readonly property bool shell: Number(local) === 1
				readonly property bool alarm: Number(urgent) === 1
				readonly property bool marked: shell || icon !== ""

				width: flick.width
				implicitHeight: measuredHeight
				height: rowHeight
				onMeasuredHeightChanged: NoticeState.setHistoryHeight(nid, measuredHeight)
				Component.onCompleted: NoticeState.setHistoryHeight(nid, measuredHeight)

				Rectangle {
					anchors.fill: parent
					anchors.leftMargin: Theme.inset
					anchors.rightMargin: Theme.inset
					radius: Theme.rowRadius
					color: rowHover.hovered ? Theme.ink(Theme.hover) : "transparent"
				}

				HoverHandler {
					id: rowHover
				}

				Column {
					id: copy
					anchors.left: parent.left
					anchors.right: parent.right
					anchors.top: parent.top
					anchors.leftMargin: Theme.inset + 6
					anchors.rightMargin: Theme.inset + 6
					anchors.topMargin: Theme.inset
					spacing: Theme.menuSpacing

					Item {
						width: parent.width
						implicitHeight: Math.max(Config.notices.iconSize, nameRow.implicitHeight, stamp.implicitHeight, dismiss.height)
						height: implicitHeight

						Row {
							id: nameRow
							width: Math.max(0, parent.width - stamp.implicitWidth - dismiss.width - 16)
							spacing: 8
							anchors.verticalCenter: parent.verticalCenter

							Text {
								visible: row.shell
								text: root.glyph(row.local, row.urgent)
								color: row.alarm ? Theme.recording : Theme.foreground
								font.family: Theme.iconFont
								font.pixelSize: Config.notices.iconSize
							}

							Image {
								width: Config.notices.iconSize
								height: Config.notices.iconSize
								visible: !row.shell && row.icon !== "" && status === Image.Ready
								source: row.icon
								sourceSize.width: Config.notices.iconSize * 2
								sourceSize.height: Config.notices.iconSize * 2
								fillMode: Image.PreserveAspectFit
								asynchronous: true
							}

							Text {
								width: Math.max(0, nameRow.width - (row.marked ? Config.notices.iconSize + nameRow.spacing : 0))
								text: row.app
								color: Theme.ink(Theme.iconMuted)
								font.family: Theme.fontFamily
								font.pixelSize: Theme.labelSize
								elide: Text.ElideRight
							}
						}

						Text {
							id: stamp
							anchors.right: dismiss.left
							anchors.rightMargin: 8
							anchors.verticalCenter: parent.verticalCenter
							text: root.when(row.at)
							color: Theme.ink(Theme.iconMuted)
							font.family: Theme.fontFamily
							font.pixelSize: Theme.labelSize
						}

						Item {
							id: dismiss
							anchors.right: parent.right
							anchors.verticalCenter: parent.verticalCenter
							width: Config.notices.iconSize
							height: Config.notices.iconSize

							Rectangle {
								anchors.fill: parent
								radius: width / 2
								color: dismissHover.containsMouse ? Theme.ink(Theme.buttonHover) : "transparent"
							}

							Text {
								anchors.centerIn: parent
								text: Config.icon(Config.notices.closeIcon)
								color: dismissHover.containsMouse ? Theme.foreground : Theme.ink(Theme.iconMuted)
								font.family: Theme.iconFont
								font.pixelSize: Theme.labelSize
							}

							MouseArea {
								id: dismissHover
								anchors.fill: parent
								hoverEnabled: true
								cursorShape: Qt.PointingHandCursor
								onClicked: NoticeState.clearEntry(row.nid)
							}
						}
					}

					Text {
						width: parent.width
						visible: text !== ""
						text: row.summary
						color: Theme.foreground
						font.family: Theme.fontFamily
						font.pixelSize: Theme.fontSize
						wrapMode: Text.WordWrap
						maximumLineCount: Config.notices.summaryLines
						elide: Text.ElideRight
					}

					Text {
						id: bodyText
						width: parent.width
						visible: text !== ""
						clip: true
						text: row.shell ? row.body : NoticeState.markup(row.body)
						color: Theme.ink(Theme.body)
						linkColor: Theme.link
						font.family: row.kind === "reload" && row.alarm ? Theme.monoFamily : Theme.fontFamily
						font.pixelSize: Theme.fontSize
						wrapMode: Text.WordWrap
						maximumLineCount: row.kind === "reload" ? Config.notices.errorLines : Config.notices.bodyLines
						elide: Text.ElideRight
						textFormat: row.shell ? Text.PlainText : Text.RichText
						onLinkActivated: link => NoticeState.openLink(link)

						HoverHandler {
							cursorShape: bodyText.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
						}
					}
				}
			}
		}

		Rectangle {
			visible: flick.contentHeight > flick.height + 1
			width: Theme.scrollSize
			radius: Theme.scrollSize / 2
			color: Theme.ink(Theme.scroll)
			height: Math.max(24, flick.height * flick.height / Math.max(flick.contentHeight, 1))
			x: parent.width - width - Theme.inset
			y: flick.contentY / Math.max(1, flick.contentHeight - flick.height) * Math.max(0, flick.height - height)
		}
	}
}
