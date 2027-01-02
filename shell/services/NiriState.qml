// Niri state. Consumes the event stream for focus, fullscreen, casts, and window tracking.
// Options live in config.json "niri".

pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.lib

Singleton {
	id: root

	property var workspaces: []
	property var windows: ({})
	property var casts: ({})
	property var lastFocused: ({})
	property int revision: 0
	property var windowList: []
	property var castList: []
	property var windowsByWorkspace: ({})
	property var workspaceById: ({})
	property var activeWorkspaces: ({})
	property var outputStates: ({})
	property int retryDelay: 1000
	property double startedAt: 0

	property bool launcherOpen: false
	property string launcherOutput: ""
	property bool hidden: false

	property string osdKind: ""
	property string osdText: ""
	property bool osdOn: true
	property bool osdOpen: false

	readonly property string focusedOutput: {
		const _ = revision
		for (let i = 0; i < workspaces.length; i++) {
			const ws = workspaces[i]
			if (ws.is_focused && ws.output)
				return ws.output
		}
		return ""
	}

	function coversScreen(win, screenWidth, screenHeight) {
		if (win.is_fullscreen === true)
			return true
		const tile = win.layout && win.layout.tile_size
		if (!tile)
			return false
		return Math.abs(tile[0] - screenWidth) <= Config.niri.fullscreenSlack && Math.abs(tile[1] - screenHeight) <= Config.niri.fullscreenSlack
	}

	function computeFullscreen(name, screenWidth, screenHeight) {
		if (screenWidth < Config.niri.fullscreenMin || screenHeight < Config.niri.fullscreenMin)
			return false
		const active = activeWorkspaces[name]
		if (!active)
			return false

		let focused = null
		let anyCovered = false
		const values = windowsByWorkspace[active.id] || []
		for (let i = 0; i < values.length; i++) {
			const win = values[i]
			if (win.is_focused)
				focused = win
			if (coversScreen(win, screenWidth, screenHeight))
				anyCovered = true
		}
		if (focused)
			return coversScreen(focused, screenWidth, screenHeight)
		const lastId = lastFocused[active.id]
		const last = lastId === undefined ? null : windows[lastId]
		if (last && last.workspace_id === active.id)
			return coversScreen(last, screenWidth, screenHeight)
		return anyCovered
	}

	function isFullscreen(name, screenWidth, screenHeight) {
		const _ = revision
		const state = outputStates[name]
		if (state && state.width === screenWidth && state.height === screenHeight)
			return state.fullscreen
		return computeFullscreen(name, screenWidth, screenHeight)
	}

	function rememberFocus(win) {
		if (!win || win.is_focused !== true)
			return
		const next = Object.assign({}, lastFocused)
		next[win.workspace_id] = win.id
		lastFocused = next
	}

	function outputMetrics(name) {
		const screens = Quickshell.screens || []
		for (let i = 0; i < screens.length; i++) {
			if (screens[i].name === name)
				return { width: screens[i].width, height: screens[i].height }
		}
		return null
	}

	function rebuildDerived() {
		windowList = Object.values(windows)
		castList = Object.values(casts)

		const byWorkspace = {}
		for (let i = 0; i < windowList.length; i++) {
			const win = windowList[i]
			const key = String(win.workspace_id)
			if (!byWorkspace[key])
				byWorkspace[key] = []
			byWorkspace[key].push(win)
		}
		const byId = {}
		const active = {}
		const names = {}
		for (let i = 0; i < workspaces.length; i++) {
			const ws = workspaces[i]
			byId[ws.id] = ws
			if (ws.is_active)
				active[ws.output] = ws
			if (ws.output)
				names[ws.output] = true
		}
		windowsByWorkspace = byWorkspace
		workspaceById = byId
		activeWorkspaces = active

		// Drop focuses for removed workspaces, windows, and moved windows.
		const focus = Object.assign({}, lastFocused)
		let focusChanged = false
		const focusKeys = Object.keys(focus)
		for (let i = 0; i < focusKeys.length; i++) {
			const key = focusKeys[i]
			const win = windows[focus[key]]
			if (!byId[key] || !win || String(win.workspace_id) !== key) {
				delete focus[key]
				focusChanged = true
			}
		}
		if (focusChanged)
			lastFocused = focus

		const screens = Quickshell.screens
		for (let i = 0; i < screens.length; i++)
			names[screens[i].name] = true
		const nextStates = {}
		const outputNames = Object.keys(names)
		for (let i = 0; i < outputNames.length; i++) {
			const name = outputNames[i]
			const metrics = outputMetrics(name)
			const previous = outputStates[name] || {}
			const width = metrics ? metrics.width : (previous.width || 0)
			const height = metrics ? metrics.height : (previous.height || 0)
			nextStates[name] = {
				width: width,
				height: height,
				fullscreen: computeFullscreen(name, width, height),
				cast: computeCast(name)
			}
		}
		outputStates = nextStates
	}

	function bump(windowsChanged, castsChanged) {
		rebuildDerived()
		revision++
	}

	Component.onCompleted: {
		rebuildDerived()
		retryDelay = retryBase()
	}

	function toggleLauncher() {
		if (hidden)
			hidden = false
		if (launcherOpen) {
			closeLauncher()
			return
		}
		launcherOutput = focusedOutput
		launcherOpen = true
		osdOpen = false
	}

	function toggleHidden() {
		hidden = !hidden
		if (!hidden)
			return
		closeLauncher()
		osdOpen = false
		NoticeState.replying = false
		PowerState.closeMenu()
		RadioState.closeMenu()
	}

	function closeLauncher() {
		launcherOpen = false
		if (osdTimer.running)
			osdOpen = true
	}

	function castIsLive(cast) {
		if (!cast)
			return false
		const target = cast.target || {}
		return cast.is_active === true || !!target.Output || !!target.Window
	}

	function castAffects(cast, outputName) {
		if (!castIsLive(cast))
			return false
		const target = cast.target || {}
		if (target.Output)
			return target.Output.name === outputName
		if (target.Window) {
			const win = windows[target.Window.id]
			if (!win)
				return true
			const ws = workspaceById[win.workspace_id]
			if (ws)
				return ws.output === "" || ws.output === outputName
			return true
		}
		return true
	}

	function computeCast(outputName) {
		let recording = false
		let casting = false
		const values = castList
		for (let i = 0; i < values.length; i++) {
			const cast = values[i]
			if (!castAffects(cast, outputName))
				continue
			const target = cast.target || {}
			if (target.Window && !target.Output)
				casting = true
			else
				recording = true
		}
		if (recording)
			return "recording"
		if (casting)
			return "casting"
		return ""
	}

	function castMode(outputName) {
		const _ = revision
		const state = outputStates[outputName]
		return state && state.cast !== undefined ? state.cast : computeCast(outputName)
	}

	function showOsd(kind, text, on) {
		if (hidden && kind !== "usb")
			return
		osdKind = kind
		osdText = text || ""
		osdOn = on !== false
		if (!launcherOpen)
			osdOpen = true
		osdTimer.restart()
	}

	function ingest(line) {
		let event
		try {
			event = JSON.parse(line)
		} catch (e) {
			return
		}

		let windowsChanged = false
		let castsChanged = false

		if (event.WorkspacesChanged) {
			workspaces = event.WorkspacesChanged.workspaces
		} else if (event.WorkspaceActivated) {
			const id = event.WorkspaceActivated.id
			const focused = event.WorkspaceActivated.focused
			let output = ""
			for (let i = 0; i < workspaces.length; i++) {
				if (workspaces[i].id === id)
					output = workspaces[i].output
			}
			const next = []
			for (let i = 0; i < workspaces.length; i++) {
				const ws = workspaces[i]
				const sameOutput = output !== "" && ws.output === output
				next.push(Object.assign({}, ws, {
					is_active: ws.id === id ? true : (sameOutput ? false : ws.is_active),
					is_focused: focused ? ws.id === id : (ws.id === id ? false : ws.is_focused)
				}))
			}
			workspaces = next
		} else if (event.WindowsChanged) {
			const next = {}
			const list = event.WindowsChanged.windows
			let focused = null
			for (let i = 0; i < list.length; i++) {
				next[list[i].id] = list[i]
				if (list[i].is_focused)
					focused = list[i]
			}
			windows = next
			windowsChanged = true
			if (focused)
				rememberFocus(focused)
		} else if (event.WindowOpenedOrChanged) {
			const win = event.WindowOpenedOrChanged.window
			const next = Object.assign({}, windows)
			if (win.is_focused) {
				const keys = Object.keys(next)
				for (let i = 0; i < keys.length; i++) {
					const key = keys[i]
					if (Number(key) !== win.id && next[key].is_focused)
						next[key] = Object.assign({}, next[key], { is_focused: false })
				}
			}
			next[win.id] = win
			windows = next
			windowsChanged = true
			rememberFocus(win)
		} else if (event.WindowClosed) {
			const next = Object.assign({}, windows)
			delete next[event.WindowClosed.id]
			windows = next
			windowsChanged = true
		} else if (event.WindowFocusChanged) {
			const id = event.WindowFocusChanged.id
			const next = Object.assign({}, windows)
			const keys = Object.keys(next)
			for (let i = 0; i < keys.length; i++) {
				const key = keys[i]
				const win = next[key]
				const focused = id !== null && id !== undefined && Number(key) === id
				if (win.is_focused !== focused)
					next[key] = Object.assign({}, win, { is_focused: focused })
			}
			windows = next
			windowsChanged = true
			if (id !== null && id !== undefined && next[id])
				rememberFocus(next[id])
		} else if (event.CastsChanged) {
			const next = {}
			const list = event.CastsChanged.casts || []
			for (let i = 0; i < list.length; i++)
				next[list[i].stream_id] = list[i]
			casts = next
			castsChanged = true
		} else if (event.CastStartedOrChanged) {
			const cast = event.CastStartedOrChanged.cast
			const next = Object.assign({}, casts)
			next[cast.stream_id] = cast
			casts = next
			castsChanged = true
		} else if (event.CastStopped) {
			const next = Object.assign({}, casts)
			delete next[event.CastStopped.stream_id]
			casts = next
			castsChanged = true
		} else if (event.WindowLayoutsChanged) {
			const next = Object.assign({}, windows)
			const changes = event.WindowLayoutsChanged.changes
			for (let i = 0; i < changes.length; i++) {
				const id = changes[i][0]
				const layout = changes[i][1]
				if (next[id])
					next[id] = Object.assign({}, next[id], { layout: layout })
			}
			windows = next
			windowsChanged = true
		} else {
			return
		}

		bump(windowsChanged, castsChanged)
	}

	function retryBase() {
		return Math.max(1, Number(Config.niri.retry) || 1000)
	}

	function retryLimit() {
		const base = retryBase()
		return Math.max(base, Number(Config.niri.retryMax) || base * 32)
	}

	function noteActivity() {
		if (startedAt > 0 && Date.now() - startedAt >= stableRetry.interval)
			retryDelay = retryBase()
	}

	function scheduleRetry() {
		startedAt = 0
		stableRetry.stop()
		retry.interval = retryDelay
		retry.restart()
		retryDelay = Math.min(retryLimit(), Math.max(retryBase(), retryDelay * 2))
	}

	Process {
		id: stream
		command: Config.niri.eventCommand
		running: true
		stdout: SplitParser {
			onRead: line => {
				root.noteActivity()
				root.ingest(String(line))
			}
		}
		onStarted: {
			root.startedAt = Date.now()
			stableRetry.restart()
		}
		onExited: root.scheduleRetry()
	}

	Timer {
		id: stableRetry
		interval: Math.max(1, Number(Config.niri.retryStable) || 5000)
		onTriggered: root.retryDelay = root.retryBase()
	}

	Timer {
		id: retry
		interval: root.retryDelay
		onTriggered: stream.running = true
	}

	Timer {
		id: osdTimer
		interval: Config.osd.hold
		onTriggered: root.osdOpen = false
	}
}
