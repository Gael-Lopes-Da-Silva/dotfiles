// Application search. Options live in config.json "launcher".
import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.lib

Item {
	id: root

	property bool open: false
	property string query: ""
	property int selected: 0
	// Last cursor position (in root coordinates) that drove the selection, so
	// hover only follows real mouse movement, not content scrolling underneath.
	property point lastHover: Qt.point(-1, -1)
	// Height budget handed down by the overlay, screen height included.
	property real room: 0

	readonly property int rowHeight: Config.launcher.rowHeight
	readonly property int iconSize: Config.launcher.iconSize
	readonly property int textSize: Config.launcher.textSize
	readonly property int fieldWidth: Config.launcher.width
	// Room left for the results list once the search field and paddings are paid.
	readonly property real listMax: Math.max(rowHeight, room - Theme.padding * 2 - rowHeight - 12 - 6)
	property var iconFiles: ({})
	property var pendingIconFiles: ({})
	property bool iconFlushScheduled: false
	readonly property var iconSizes: Config.launcher.iconSizes
	readonly property var results: {
		const model = DesktopEntries.applications
		const apps = model && model.values ? model.values : []
		const q = query.trim().toLowerCase()
		const matched = []
		for (let i = 0; i < apps.length; i++) {
			const app = apps[i]
			const name = (app.name || "").toLowerCase()
			const generic = (app.genericName || "").toLowerCase()
			if (q === "" || name.indexOf(q) !== -1 || generic.indexOf(q) !== -1)
				matched.push(app)
		}
		matched.sort((a, b) => String(a.name).localeCompare(String(b.name)))
		return matched
	}

	implicitWidth: column.implicitWidth + Theme.padding * 2
	implicitHeight: column.implicitHeight + Theme.padding * 2

	onResultsChanged: {
		if (selected >= results.length)
			selected = 0
		Qt.callLater(() => {
			if (list)
				list.positionViewAtIndex(selected, ListView.Contain)
		})
	}

	// Icons are resolved lazily, one visible row at a time, then cached.
	// Coalesce cache updates so creating several rows does not reevaluate every
	// other row's icon binding for each individual icon.
	function hasCachedIcon(cache, key) {
		return Object.prototype.hasOwnProperty.call(cache, key)
	}

	function resolveIcon(name) {
		const key = name || "application-x-executable"
		if (!files || hasCachedIcon(iconFiles, key) || hasCachedIcon(pendingIconFiles, key))
			return
		const source = locateIcon(key)
		if (!source)
			return
		pendingIconFiles[key] = source
		if (!iconFlushScheduled) {
			iconFlushScheduled = true
			Qt.callLater(() => root.flushIcons())
		}
	}

	function flushIcons() {
		const pending = pendingIconFiles
		pendingIconFiles = ({})
		iconFlushScheduled = false
		if (Object.keys(pending).length > 0)
			iconFiles = Object.assign({}, iconFiles, pending)
	}

	function iconSource(name) {
		const key = name || "application-x-executable"
		return iconFiles[key] || Quickshell.iconPath(key, "application-x-executable")
	}

	function locateIcon(name) {
		if (name.charAt(0) === "/" || name.indexOf("file://") === 0) {
			const path = name.replace(/^file:\/\//, "")
			const direct = iconUrl(path)
			if (direct)
				return direct
		}

		const raw = Quickshell.env("XDG_DATA_DIRS")
		const dirs = raw ? String(raw).split(":") : []
		for (let d = 0; d < dirs.length; d++) {
			const dir = dirs[d]
			if (!dir)
				continue
			for (let s = 0; s < iconSizes.length; s++) {
				const png = dir + "/icons/hicolor/" + iconSizes[s] + "/apps/" + name + ".png"
				if (fileExists(png))
					return "file://" + png
			}
			const svg = iconUrl(dir + "/icons/hicolor/scalable/apps/" + name + ".svg")
			if (svg)
				return svg
			const pix = dir + "/pixmaps/" + name + ".png"
			if (fileExists(pix))
				return "file://" + pix
		}
		return Quickshell.iconPath(name, "application-x-executable")
	}

	// Qt paints <clipPath> geometry and enable-background as an opaque black square.
	function iconUrl(path) {
		if (path.slice(-4) !== ".svg" && path.slice(-5) !== ".svgz")
			return fileExists(path) ? "file://" + path : ""
		if (path.slice(-5) === ".svgz")
			return fileExists(path) ? "file://" + path : ""
		const text = readText(path)
		if (!text)
			return ""
		if (text.indexOf("clipPath") === -1 && text.indexOf("enable-background") === -1)
			return "file://" + path
		const cleaned = text
			.replace(/enable-background\s*=\s*"[^"]*"/gi, "")
			.replace(/enable-background\s*:\s*[^;"]*/gi, "")
			.replace(/<clipPath\b[^>]*>[\s\S]*?<\/clipPath>/gi, "")
		return "data:image/svg+xml;base64," + base64(cleaned)
	}

	function fileExists(path) {
		files.path = path
		const data = files.data()
		const size = data ? (data.byteLength || data.length || 0) : 0
		return files.loaded && size > 0
	}

	function readText(path) {
		files.path = path
		const text = files.text()
		return files.loaded ? text : ""
	}

	function base64(text) {
		const bytes = []
		for (let i = 0; i < text.length; i++) {
			let c = text.charCodeAt(i)
			if (c < 0x80)
				bytes.push(c)
			else if (c < 0x800)
				bytes.push(0xc0 | (c >> 6), 0x80 | (c & 63))
			else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length) {
				const u = 0x10000 + ((c & 0x3ff) << 10) + (text.charCodeAt(++i) & 0x3ff)
				bytes.push(0xf0 | (u >> 18), 0x80 | ((u >> 12) & 63), 0x80 | ((u >> 6) & 63), 0x80 | (u & 63))
			} else
				bytes.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
		}
		return Qt.btoa(bytes)
	}

	FileView {
		id: files
		preload: false
		blockAllReads: true
		printErrors: false
	}

	Component.onCompleted: {
		if (open)
			Qt.callLater(() => search.forceActiveFocus())
	}

	onOpenChanged: {
		if (!open)
			return
		// The close animation is still showing this list, so reset on the next open.
		query = ""
		selected = 0
		Qt.callLater(() => search.forceActiveFocus())
	}

	function activate(index) {
		const app = results[index]
		if (!app)
			return
		app.execute()
		NiriState.closeLauncher()
	}

	function move(step) {
		if (results.length === 0)
			return
		const last = results.length - 1
		selected = Math.max(0, Math.min(last, selected + step))
		if (list)
			list.positionViewAtIndex(selected, ListView.Contain)
	}

	// Deterministic wheel scrolling: touchpads report pixelDelta (followed 1:1),
	// mice report angleDelta (120 per notch, scaled to whole rows). Deltas are
	// already in the system's scroll direction: positive means up.
	function scrollBy(wheel) {
		if (!list || list.contentHeight <= list.height)
			return
		const pixels = wheel.pixelDelta.y !== 0
			? wheel.pixelDelta.y
			: wheel.angleDelta.y / 120 * rowHeight * Config.launcher.scrollRows
		list.contentY = Math.max(0, Math.min(list.contentHeight - list.height, list.contentY - pixels))
	}

	Column {
		id: column
		width: root.fieldWidth
		anchors.bottom: parent.bottom
		anchors.horizontalCenter: parent.horizontalCenter
		anchors.bottomMargin: Theme.padding
		spacing: 2

		ListView {
			id: list
			width: root.fieldWidth
			implicitHeight: Math.min(contentHeight, root.listMax)
			height: implicitHeight
			clip: true
			cacheBuffer: root.rowHeight * 6
			model: root.results
			spacing: 2
			boundsBehavior: Flickable.StopAtBounds
			// Wheel and drag scrolling are driven by the rows themselves, so the
			// native inertial flick never interferes.
			interactive: false

			delegate: Rectangle {
				id: appRow
				required property var modelData
				required property int index
				readonly property bool chosen: index === root.selected
				readonly property string detail: {
					const generic = modelData.genericName || ""
					if (!generic || generic === modelData.name)
						return ""
					return generic
				}

				width: root.fieldWidth
				height: detail === "" ? root.rowHeight : root.rowHeight + 8
				radius: Theme.radius
				color: chosen ? Theme.ink(Theme.selected) : "transparent"

				Image {
					id: appIcon
					anchors.left: parent.left
					anchors.leftMargin: 12
					anchors.verticalCenter: parent.verticalCenter
					source: root.iconSource(appRow.modelData.icon || "application-x-executable")
					width: root.iconSize
					height: root.iconSize
					sourceSize.width: root.iconSize * 2
					sourceSize.height: root.iconSize * 2
					fillMode: Image.PreserveAspectFit
					smooth: true
					mipmap: true
				}

				Column {
					anchors.left: appIcon.right
					anchors.leftMargin: 12
					anchors.right: parent.right
					anchors.rightMargin: 14
					anchors.verticalCenter: parent.verticalCenter
					spacing: 1

					Text {
						width: parent.width
						text: appRow.modelData.name
						color: Theme.foreground
						font.family: Theme.fontFamily
						font.pixelSize: root.textSize
						elide: Text.ElideRight
					}

					Text {
						width: parent.width
						visible: appRow.detail !== ""
						text: appRow.detail
						color: Theme.ink(Theme.quiet)
						font.family: Theme.fontFamily
						font.pixelSize: Theme.fontSize
						elide: Text.ElideRight
					}
				}

				MouseArea {
					id: rowHover
					// Reaches into the gap below so wheel notches are never swallowed
					// by the spacing between rows.
					anchors.top: parent.top
					anchors.left: parent.left
					anchors.right: parent.right
					height: parent.height + list.spacing
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onPositionChanged: mouse => {
						// Follow real cursor movement only: a list scrolling under a
						// stationary cursor must not steal the keyboard selection.
						const p = root.mapFromItem(rowHover, mouse.x, mouse.y)
						if (p.x === root.lastHover.x && p.y === root.lastHover.y)
							return
						root.lastHover = p
						root.selected = index
					}
					onClicked: root.activate(index)
					onWheel: wheel => {
						root.scrollBy(wheel)
						wheel.accepted = true
					}
				}

				Component.onCompleted: root.resolveIcon(modelData.icon)
				onModelDataChanged: root.resolveIcon(modelData.icon)
			}
		}

		Text {
			visible: root.results.length === 0 && root.query.trim() !== ""
			text: "No matches"
			color: Theme.ink(Theme.muted)
			font.family: Theme.fontFamily
			font.pixelSize: root.textSize
			width: root.fieldWidth
			horizontalAlignment: Text.AlignHCenter
			topPadding: 12
			bottomPadding: 12
		}

		Item {
			width: root.fieldWidth
			height: 12
		}

		Rectangle {
			width: root.fieldWidth
			height: Config.launcher.rowHeight
			radius: Config.launcher.searchRadius
			color: Theme.ink(Theme.wellFill)

			Text {
				anchors.left: parent.left
				anchors.leftMargin: 16
				anchors.verticalCenter: parent.verticalCenter
				text: Config.icon(Config.launcher.searchIcon)
				color: Theme.ink(Theme.iconMuted)
				font.family: Theme.iconFont
				font.pixelSize: Config.launcher.searchIconSize
			}

			TextInput {
				id: search
				anchors.left: parent.left
				anchors.right: parent.right
				anchors.verticalCenter: parent.verticalCenter
				anchors.leftMargin: 44
				anchors.rightMargin: 16
				color: Theme.foreground
				font.family: Theme.fontFamily
				font.pixelSize: root.textSize
				clip: true
				selectByMouse: true
				text: root.query
				onTextChanged: root.query = text

				Keys.onUpPressed: event => {
					root.move(-1)
					event.accepted = true
				}
				Keys.onDownPressed: event => {
					root.move(1)
					event.accepted = true
				}
				Keys.onReturnPressed: event => {
					root.activate(root.selected)
					event.accepted = true
				}
				Keys.onEnterPressed: event => {
					root.activate(root.selected)
					event.accepted = true
				}
				Keys.onEscapePressed: event => {
					NiriState.closeLauncher()
					event.accepted = true
				}
			}

			Text {
				anchors.left: search.left
				anchors.verticalCenter: search.verticalCenter
				text: "Search"
				visible: search.text.length === 0
				color: Theme.ink(Theme.dim)
				font: search.font
			}
		}
	}

	// Position indicator on the results list, same style as the notice center.
	// Anchored to the column (a sibling): QML anchors only accept the parent or
	// siblings, and the list is the column's first child, so their edges match.
	// The negative right margin pushes it into the panel's right padding strip,
	// centered there, clear of the rows.
	Rectangle {
		visible: list.contentHeight > list.height + 1
		width: Theme.scrollSize
		radius: Theme.scrollSize / 2
		color: Theme.ink(Theme.scroll)
		height: Math.max(24, list.height * list.height / Math.max(list.contentHeight, 1))
		anchors.right: column.right
		anchors.rightMargin: -(Theme.padding + Theme.scrollSize) / 2
		anchors.top: column.top
		anchors.topMargin: list.contentY / Math.max(1, list.contentHeight - list.height) * Math.max(0, list.height - height)
	}
}
