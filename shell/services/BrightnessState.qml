// Brightness state. Polls the screen backlight and drives the brightness OSD.
// Options live in config.json "brightness".

pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.lib

Singleton {
	id: root

	property real level: 0
	property bool available: false
	property bool primed: false
	property bool watching: true
	property var osdOutputs: ({})
	property int osdVisibleCount: 0
	readonly property bool osdVisible: osdVisibleCount > 0
	readonly property bool fastPoll: osdVisible

	function setOsdVisible(output, visible) {
		const key = String(output || "")
		const wasVisible = !!osdOutputs[key]
		if (wasVisible === visible)
			return
		const next = Object.assign({}, osdOutputs)
		if (visible)
			next[key] = true
		else
			delete next[key]
		osdOutputs = next
		osdVisibleCount += visible ? 1 : -1
		if (visible)
			scanNow()
	}

	function scanNow() {
		if (watching && !scan.running)
			scan.exec(["brightnessctl", "--class=backlight", "-m"])
	}

	function apply(line) {
		const parts = String(line).trim().split(",")
		if (parts.length < 5)
			return
		const cur = parseInt(parts[2], 10)
		const max = parseInt(parts[4], 10)
		if (!Number.isFinite(cur) || !Number.isFinite(max) || max <= 0)
			return
		available = true
		const next = cur / max
		const changed = Math.abs(next - level) > Config.brightness.epsilon
		level = next
		if (!primed) {
			primed = true
			return
		}
		if (changed)
			NiriState.showOsd("brightness")
	}

	Process {
		id: scan
		stdout: StdioCollector {
			onStreamFinished: root.apply(this.text)
		}
		onExited: code => {
			if (code !== 0)
				root.watching = false
		}
	}

	Timer {
		id: pollTimer
		interval: root.fastPoll ? Config.brightness.poll : (Config.brightness.pollIdle || Config.brightness.poll * 4)
		running: root.watching
		repeat: true
		triggeredOnStart: true
		onTriggered: root.scanNow()
	}

	onFastPollChanged: {
		if (fastPoll)
			scanNow()
		if (watching)
			pollTimer.restart()
	}
}
