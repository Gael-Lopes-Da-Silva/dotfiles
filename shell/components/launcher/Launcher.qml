// Launcher. Application search with fuzzy matching and lazy icon loading.
// Options live in config.json "launcher".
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
	readonly property int listSpacing: 2
	readonly property int iconSize: Config.launcher.iconSize
	readonly property int textSize: Config.launcher.textSize
	readonly property int fieldWidth: Config.launcher.width
	// Room left for the results list once the search field and paddings are paid.
	readonly property real listMax: Math.max(rowHeight, room - Theme.padding * 2 - rowHeight - 12 - 6)
	property var iconFiles: ({})
	property var pendingIconFiles: ({})
	property var iconRequests: ({})
	property bool iconFlushScheduled: false
	property var appIndex: []
	property var appWires: ({})
	property bool appSyncScheduled: false
	readonly property var iconSizes: Config.launcher.iconSizes
	readonly property var results: {
		const q = query.trim().toLowerCase()
		const matched = []
		for (let i = 0; i < appIndex.length; i++) {
			const entry = appIndex[i]
			if (q === "" || entry.normalizedName.indexOf(q) !== -1 || entry.normalizedGeneric.indexOf(q) !== -1)
				matched.push(entry)
		}
		return matched
	}

	function rowExtent(entry) {
		const generic = entry.genericName || ""
		return rowHeight + (generic && generic !== entry.name ? 8 : 0)
	}

	readonly property real fullHeight: {
		let total = 0
		for (let i = 0; i < results.length; i++)
			total += rowExtent(results[i])
		return total + Math.max(0, results.length - 1) * listSpacing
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

	// Normalize and sort once per desktop-entry change, not once per keystroke.
	function rebuildIndex() {
		const model = DesktopEntries.applications
		const apps = model && model.values ? model.values : []
		const indexed = []
		for (let i = 0; i < apps.length; i++) {
			const app = apps[i]
			const name = String(app.name || "")
			const generic = String(app.genericName || "")
			const normalizedName = name.toLowerCase()
			indexed.push({
				app: app,
				name: name,
				genericName: generic,
				normalizedName: normalizedName,
				normalizedGeneric: generic.toLowerCase(),
				sortName: normalizedName
			})
		}
		indexed.sort((a, b) => a.sortName.localeCompare(b.sortName))
		appIndex = indexed
	}

	function bindApp(app) {
		if (!app || appWires[String(app)])
			return
		appWires[String(app)] = appWatch.createObject(root, { target: app })
	}

	function forgetApp(app) {
		const key = String(app)
		const wire = appWires[key]
		if (!wire)
			return
		wire.destroy()
		delete appWires[key]
	}

	function scheduleAppSync() {
		if (appSyncScheduled)
			return
		appSyncScheduled = true
		Qt.callLater(() => {
			appSyncScheduled = false
			syncApplications()
		})
	}

	function syncApplications() {
		const model = DesktopEntries.applications
		const apps = model && model.values ? model.values : []
		const seen = {}
		for (let i = 0; i < apps.length; i++) {
			seen[String(apps[i])] = true
			bindApp(apps[i])
		}
		const keys = Object.keys(appWires)
		for (let i = 0; i < keys.length; i++) {
			if (!seen[keys[i]]) {
				appWires[keys[i]].destroy()
				delete appWires[keys[i]]
			}
		}
		rebuildIndex()
		pruneIcons(apps)
	}

	function pruneIcons(apps) {
		const valid = {}
		for (let i = 0; i < apps.length; i++)
			valid[String(apps[i].icon || "application-x-executable")] = true
		let changed = false
		const files = Object.assign({}, iconFiles)
		const fileKeys = Object.keys(files)
		for (let i = 0; i < fileKeys.length; i++) {
			if (!valid[fileKeys[i]]) {
				delete files[fileKeys[i]]
				changed = true
			}
		}
		if (changed)
			iconFiles = files
		const pending = Object.assign({}, pendingIconFiles)
		const pendingKeys = Object.keys(pending)
		for (let i = 0; i < pendingKeys.length; i++) {
			if (!valid[pendingKeys[i]]) {
				delete pending[pendingKeys[i]]
				changed = true
			}
		}
		if (changed)
			pendingIconFiles = pending
		const requests = iconRequests
		const requestKeys = Object.keys(requests)
		for (let i = 0; i < requestKeys.length; i++) {
			const key = requestKeys[i]
			if (valid[key])
				continue
			const view = requests[key].view
			requests[key].view = null
			if (view)
				view.destroy()
			delete requests[key]
			changed = true
		}
		if (changed)
			Qt.callLater(() => root.refreshVisibleIcons())
	}

	function refreshVisibleIcons() {
		if (!list)
			return
		const rows = list.contentItem.children
		for (let i = 0; i < rows.length; i++) {
			const row = rows[i]
			if (row && row.resolveIcon)
				row.resolveIcon()
		}
	}

	// Icons are resolved lazily, one visible row at a time, then cached.
	// Each request owns its FileView: a shared view would change path while
	// another asynchronous read is in flight.
	function hasCachedIcon(cache, key) {
		return Object.prototype.hasOwnProperty.call(cache, key)
	}

	function resolveIcon(name) {
		const key = name || "application-x-executable"
		if (hasCachedIcon(iconFiles, key) || hasCachedIcon(pendingIconFiles, key) || iconRequests[key])
			return
		const request = {
			key: key,
			candidates: iconCandidates(key),
			index: 0,
			view: null
		}
		iconRequests[key] = request
		readNextIcon(request)
	}

	function scheduleIconFlush() {
		if (iconFlushScheduled)
			return
		iconFlushScheduled = true
		Qt.callLater(() => root.flushIcons())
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

	function iconCandidates(name) {
		const candidates = []
		const add = path => candidates.push({ path: path, svg: path.slice(-4) === ".svg" })
		if (name.charAt(0) === "/" || name.indexOf("file://") === 0)
			add(name.replace(/^file:\/\//, ""))

		const raw = Quickshell.env("XDG_DATA_DIRS")
		const dirs = raw ? String(raw).split(":") : []
		for (let d = 0; d < dirs.length; d++) {
			const dir = dirs[d]
			if (!dir)
				continue
			for (let s = 0; s < iconSizes.length; s++)
				add(dir + "/icons/hicolor/" + iconSizes[s] + "/apps/" + name + ".png")
			add(dir + "/icons/hicolor/scalable/apps/" + name + ".svg")
			add(dir + "/pixmaps/" + name + ".png")
		}
		return candidates
	}

	function isCurrentIcon(request) {
		return iconRequests[request.key] === request
	}

	function readNextIcon(request) {
		if (!isCurrentIcon(request) || request.view)
			return
		if (request.index >= request.candidates.length) {
			finishIcon(request, Quickshell.iconPath(request.key, "application-x-executable"))
			return
		}
		const candidate = request.candidates[request.index]
		const view = iconViewComponent.createObject(root, {
			owner: root,
			preload: true,
			blockLoading: false,
			blockAllReads: false,
			printErrors: false
		})
		if (!view) {
			request.index++
			readNextIcon(request)
			return
		}
		view.request = request
		request.view = view
		view.path = candidate.path
	}

	function finishIconRead(request, view, loaded) {
		if (request.view !== view)
			return
		request.view = null
		const current = isCurrentIcon(request)
		const candidate = request.candidates[request.index]
		let source = ""
		if (current && loaded) {
			if (candidate.svg) {
				const text = view.text()
				if (text)
					source = svgIconSource(text, candidate.path)
			} else {
				const data = view.data()
				const size = data ? (data.byteLength || data.length || 0) : 0
				if (size > 0)
					source = "file://" + candidate.path
			}
		}
		view.destroy()
		if (!current)
			return
		if (source) {
			finishIcon(request, source)
			return
		}
		request.index++
		readNextIcon(request)
	}

	function finishIcon(request, source) {
		if (!isCurrentIcon(request))
			return
		delete iconRequests[request.key]
		pendingIconFiles[request.key] = source || ""
		scheduleIconFlush()
	}

	// Qt paints <clipPath> geometry and enable-background as an opaque black square.
	function svgIconSource(text, path) {
		if (text.indexOf("clipPath") === -1 && text.indexOf("enable-background") === -1)
			return "file://" + path
		const cleaned = text
			.replace(/enable-background\s*=\s*"[^"]*"/gi, "")
			.replace(/enable-background\s*:\s*[^;"]*/gi, "")
			.replace(/<clipPath\b[^>]*>[\s\S]*?<\/clipPath>/gi, "")
		return "data:image/svg+xml;base64," + base64(cleaned)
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

	Component {
		id: iconViewComponent
		FileView {
			id: view
			property var owner: null
			property var request: null
			preload: true
			blockLoading: false
			blockAllReads: false
			printErrors: false
			onLoaded: owner.finishIconRead(request, view, true)
			onLoadFailed: owner.finishIconRead(request, view, false)
		}
	}

	Component {
		id: appWatch
		Connections {
			function onNameChanged() { root.rebuildIndex() }
			function onGenericNameChanged() { root.rebuildIndex() }
			function onIconChanged() { root.scheduleAppSync() }
		}
	}

	Connections {
		target: DesktopEntries.applications
		function onValuesChanged() { root.scheduleAppSync() }
		function onObjectInsertedPost(object, index) { root.scheduleAppSync() }
		function onObjectRemovedPre(object, index) { root.forgetApp(object) }
		function onObjectRemovedPost(object, index) { root.scheduleAppSync() }
	}

	Component.onCompleted: {
		syncApplications()
		if (open)
			Qt.callLater(() => search.forceActiveFocus())
	}

	Component.onDestruction: {
		const requests = iconRequests
		iconRequests = ({})
		const requestKeys = Object.keys(requests)
		for (let i = 0; i < requestKeys.length; i++) {
			const view = requests[requestKeys[i]].view
			requests[requestKeys[i]].view = null
			if (view)
				view.destroy()
		}
		const wires = appWires
		appWires = ({})
		const wireKeys = Object.keys(wires)
		for (let i = 0; i < wireKeys.length; i++)
			wires[wireKeys[i]].destroy()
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
		const entry = results[index]
		if (!entry)
			return
		entry.app.execute()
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
			contentWidth: width
			contentHeight: root.fullHeight
			implicitHeight: Math.min(contentHeight, root.listMax)
			height: implicitHeight
			clip: true
			onContentHeightChanged: {
				if (Math.abs(contentHeight - root.fullHeight) > 0.5)
					contentHeight = Qt.binding(() => root.fullHeight)
				contentY = Math.max(0, Math.min(contentY, Math.max(0, contentHeight - height)))
			}
			cacheBuffer: root.rowHeight * 6
			model: root.results
			spacing: root.listSpacing
			boundsBehavior: Flickable.StopAtBounds
			// Wheel and drag scrolling are driven by the rows themselves, so the
			// native inertial flick never interferes.
			interactive: false

			delegate: Rectangle {
				id: appRow
				required property var modelData
				required property int index
				readonly property bool chosen: index === root.selected
				readonly property string iconName: modelData.app.icon || "application-x-executable"
				readonly property string detail: {
					const generic = modelData.genericName || ""
					if (!generic || generic === modelData.name)
						return ""
					return generic
				}

				width: root.fieldWidth
				height: root.rowExtent(modelData)
				radius: Theme.radius
				color: chosen ? Theme.ink(Theme.selected) : "transparent"

				Image {
					id: appIcon
					anchors.left: parent.left
					anchors.leftMargin: 12
					anchors.verticalCenter: parent.verticalCenter
					source: root.iconSource(appRow.iconName)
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

				function resolveIcon() {
					root.resolveIcon(iconName)
				}

				Component.onCompleted: resolveIcon()
				onIconNameChanged: resolveIcon()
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
