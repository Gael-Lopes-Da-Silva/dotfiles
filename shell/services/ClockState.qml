// Clock state. Shared time source aligned to the next displayed unit and midnight.
// Options live in config.json "status" and "clock".

pragma Singleton

import QtQuick
import Quickshell
import qs.lib

Singleton {
	id: root

	property date now: new Date()
	property date today: new Date()
	readonly property string timeText: Qt.formatTime(now, Config.status.timeFormat)

	function sameDay(a, b) {
		return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate()
	}

	function nextDelay() {
		const current = new Date()
		const next = new Date(current.getTime())
		next.setMilliseconds(0)
		// Keep supporting formats with seconds, while the usual HH:mm clock
		// wakes only when its displayed minute changes.
		if (String(Config.status.timeFormat).indexOf("s") !== -1)
			next.setSeconds(next.getSeconds() + 1)
		else {
			next.setSeconds(0)
			next.setMinutes(next.getMinutes() + 1)
		}
		const midnight = new Date(current.getFullYear(), current.getMonth(), current.getDate() + 1)
		return Math.max(16, Math.min(next.getTime(), midnight.getTime()) - current.getTime())
	}

	function advance() {
		const current = new Date()
		now = current
		if (!sameDay(current, today))
			today = current
		ticker.interval = nextDelay()
		ticker.start()
	}

	Timer {
		id: ticker
		repeat: false
		onTriggered: root.advance()
	}

	Component.onCompleted: root.advance()
}
