// Hotplug state. Watches external screens and USB devices, announced through the OSD.
// Options live in config.json "hotplug".

pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.lib

Singleton {
	id: root

	property bool primed: false
	property var seen: ({})
	property var fields: ({})
	property int retryDelay: 1000
	property double startedAt: 0
	readonly property var internalScreenRegex: new RegExp(Config.hotplug.internalScreens || "")

	function external(name) {
		return !internalScreenRegex.test(String(name || ""))
	}

	function screenLabel(screen) {
		const model = String(screen.model || "")
		if (model && !/^0x/i.test(model))
			return model
		return screen.name
	}

	function snapshot() {
		const next = {}
		const screens = Quickshell.screens
		for (let i = 0; i < screens.length; i++) {
			const screen = screens[i]
			if (!external(screen.name))
				continue
			next[screen.name] = screenLabel(screen)
		}
		return next
	}

	function noteScreens() {
		const next = snapshot()
		if (!primed) {
			seen = next
			return
		}
		const names = Object.keys(next)
		for (let i = 0; i < names.length; i++) {
			if (!seen[names[i]])
				NiriState.showOsd("screen", next[names[i]] || names[i], true)
		}
		const gone = Object.keys(seen)
		for (let i = 0; i < gone.length; i++) {
			if (!next[gone[i]])
				NiriState.showOsd("screen", seen[gone[i]] || gone[i], false)
		}
		seen = next
	}

	function pretty(value) {
		return String(value || "").replace(/_/g, " ").trim()
	}

	function commitUsb() {
		const action = fields.ACTION || ""
		if (fields.DEVTYPE !== "usb_device")
			return
		if (action !== "add" && action !== "remove")
			return
		const model = pretty(fields.ID_MODEL_FROM_DATABASE || fields.ID_MODEL)
		const vendor = pretty(fields.ID_VENDOR_FROM_DATABASE || fields.ID_VENDOR)
		if (/root hub|host controller|\bhub\b/i.test(model) || /root hub|host controller|\bhub\b/i.test(vendor))
			return
		let name = vendor
		if (model && vendor && model.toLowerCase().indexOf(vendor.toLowerCase()) === -1)
			name = vendor + " " + model
		else
			name = model || vendor
		NiriState.showOsd("usb", name || "USB", action === "add")
	}

	function ingestUsb(line) {
		// SplitParser can attach the blank separator to the next header.
		const text = String(line).replace(/^\s+/, "")
		if (text.indexOf("UDEV") === 0 || text.trim() === "") {
			commitUsb()
			fields = {}
			return
		}
		const eq = text.indexOf("=")
		if (eq <= 0)
			return
		// Parser state is internal; avoid cloning it for every property line.
		fields[text.slice(0, eq)] = text.slice(eq + 1)
	}

	function ingestUsbBlock(block) {
		const lines = String(block).split("\n")
		for (let i = 0; i < lines.length; i++)
			ingestUsb(lines[i])
		commitUsb()
		fields = {}
	}

	Connections {
		target: Quickshell
		function onScreensChanged() {
			root.noteScreens()
		}
	}

	Timer {
		interval: Config.hotplug.screenPrime
		running: true
		onTriggered: {
			root.noteScreens()
			root.primed = true
		}
	}

	function retryBase() {
		return Math.max(1, Number(Config.hotplug.usbRetry) || 1000)
	}

	function retryLimit() {
		const base = retryBase()
		return Math.max(base, Number(Config.hotplug.usbRetryMax) || base * 32)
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
		id: udev
		command: ["stdbuf", "-oL", "udevadm", "monitor", "--udev", "--subsystem-match=usb", "--property"]
		running: true
		stdout: SplitParser {
			splitMarker: "\n\n"
			onRead: block => {
				root.noteActivity()
				root.ingestUsbBlock(block)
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
		interval: Math.max(1, Number(Config.hotplug.usbRetryStable) || 5000)
		onTriggered: root.retryDelay = root.retryBase()
	}

	Timer {
		id: retry
		interval: root.retryDelay
		onTriggered: udev.running = true
	}

	Component.onCompleted: root.retryDelay = root.retryBase()
}
