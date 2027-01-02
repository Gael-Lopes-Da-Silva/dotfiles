// Notice state. Notification server, toast timers, and persistent history.
// Options live in config.json "notices".

pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import qs.lib

Singleton {
	id: root

	property bool paused: false
	property bool replying: false
	property bool quiet: false
	property bool castQuiet: false
	property bool castApplying: false
	property int localSeq: 0
	property string lastNotice: ""
	property real lastNoticeAt: 0
	property int modelRevision: 0
	property int historyRevision: 0
	property int historyStructureRevision: 0
	property int arrivalRevision: 0
	property int faceRevision: 0
	property int replyRevision: 0
	property var closeTimers: ({})
	property var arrivedIds: ({})
	property var faceCache: ({})
	property var replyDrafts: ({})
	signal historyAboutToChange()
	readonly property bool hasExpiring: {
		const _ = modelRevision
		const __ = trackedCount
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.closing === 1 || !(row.duration > 0))
				continue
			if (quiet && !criticalRow(row))
				continue
			return true
		}
		return false
	}
	readonly property alias entries: model
	readonly property alias history: historyModel
	readonly property int count: model.count
	readonly property int historyCount: historyModel.count
	property var trackedById: ({})
	property var trackedWired: ({})
	property int trackedRevision: 0
	readonly property int trackedCount: {
		const _ = trackedRevision
		return Object.keys(trackedById).length
	}
	readonly property bool castActive: {
		const values = NiriState.castList
		for (let i = 0; i < values.length; i++) {
			if (NiriState.castIsLive(values[i]))
				return true
		}
		return false
	}

	function durationOf(notification) {
		const timeout = notification ? notification.expireTimeout : -1
		if (timeout > 0)
			return timeout
		if (timeout === 0)
			return 0
		return Config.notices.hold
	}

	function iconSource(name) {
		const value = String(name || "")
		if (!value)
			return ""
		if (value.indexOf("://") !== -1)
			return value
		if (value.charAt(0) === "/")
			return "file://" + value
		return Quickshell.iconPath(value) || ""
	}

	function markup(text) {
		const allowed = { b: true, i: true, u: true, a: true, img: true, br: true }
		return String(text || "").replace(/\r\n?/g, "\n").replace(/\n/g, "<br/>").replace(/<\/?([a-zA-Z0-9:-]+)(\s[^<>]*)?\s*\/?>/g, (full, name) => {
			return allowed[String(name).toLowerCase()] ? full : ""
		}).replace(/<img\b([^>]*)>/gi, (_, attrs) => {
			const pick = key => {
				const match = new RegExp("\\s" + key + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))", "i").exec(attrs)
				return match ? (match[1] || match[2] || match[3] || "") : ""
			}
			const source = pick("src") || pick("source")
			if (!source)
				return ""
			const label = pick("alt").replace(/"/g, "")
			const alt = label ? " alt=\"" + label + "\"" : ""
			return "<img src=\"" + source.replace(/"/g, "") + "\"" + alt + " style=\"max-width:100%\"/>"
		})
	}

	function openLink(url) {
		const value = String(url || "")
		if (!/^(https?:|mailto:|file:)/i.test(value))
			return
		Quickshell.execDetached(["xdg-open", value])
	}

	function copyText(text) {
		Quickshell.clipboardText = String(text || "")
	}

	function logCommand() {
		return "qs log -i " + Quickshell.instanceId
	}

	function defaultHistoryHeight() {
		return Theme.rowHeight + Theme.inset * 2
	}

	function defaultEntryHeight() {
		return Theme.rowHeight + Theme.padding * 2 + Theme.gap
	}

	function trimHistory() {
		while (historyModel.count > Config.notices.history)
			historyModel.remove(historyModel.count - 1)
	}

	function remember(entry) {
		historyAboutToChange()
		historyStructureRevision++
		historyRevision++
		for (let i = 0; i < historyModel.count; i++) {
			const row = historyModel.get(i)
			if (row.nid === entry.nid) {
				historyModel.setProperty(i, "app", entry.app)
				historyModel.setProperty(i, "summary", entry.summary)
				historyModel.setProperty(i, "body", entry.body)
				historyModel.setProperty(i, "icon", entry.icon || "")
				historyModel.setProperty(i, "urgent", entry.urgent)
				historyModel.setProperty(i, "at", entry.at)
				historyModel.setProperty(i, "kind", entry.kind || "")
				return
			}
		}
		if (entry.rowHeight === undefined)
			entry.rowHeight = defaultHistoryHeight()
		historyModel.insert(0, entry)
		trimHistory()
	}

	function setHistoryHeight(id, height) {
		if (!(height > 0))
			return
		for (let i = 0; i < historyModel.count; i++) {
			const row = historyModel.get(i)
			if (row.nid === id && Math.abs((Number(row.rowHeight) || 0) - height) > 0.5) {
				historyAboutToChange()
				historyStructureRevision++
				historyModel.setProperty(i, "rowHeight", height)
				historyRevision++
				return
			}
		}
	}

	function setEntryHeight(id, height) {
		if (!(height > 0))
			return
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.nid === id && Math.abs((Number(row.rowHeight) || 0) - height) > 0.5) {
				model.setProperty(i, "rowHeight", height)
				modelRevision++
				return
			}
		}
	}

	function clearHistory() {
		if (historyModel.count === 0)
			return
		historyAboutToChange()
		historyStructureRevision++
		historyRevision++
		historyModel.clear()
	}

	function clearEntry(id) {
		for (let i = 0; i < historyModel.count; i++) {
			if (historyModel.get(i).nid === id) {
				historyAboutToChange()
				historyStructureRevision++
				historyRevision++
				historyModel.remove(i)
				return
			}
		}
	}

	function hasArrived(id) {
		const _ = arrivalRevision
		return !!arrivedIds[id]
	}

	function markArrived(id) {
		if (arrivedIds[id])
			return
		const next = Object.assign({}, arrivedIds)
		next[id] = true
		arrivedIds = next
		arrivalRevision++
	}

	function scheduleArrival(id) {
		Qt.callLater(() => {
			for (let i = 0; i < model.count; i++) {
				if (String(model.get(i).nid) !== String(id))
					continue
				markArrived(id)
				return
			}
		})
	}

	function forgetArrival(id) {
		if (!arrivedIds[id])
			return
		const next = Object.assign({}, arrivedIds)
		delete next[id]
		arrivedIds = next
		arrivalRevision++
	}

	function faceFor(id) {
		const _ = faceRevision
		return faceCache[id] || null
	}

	function captureFace(id, notification, synthetic, summary, body, app) {
		if (faceCache[id])
			return
		let faceSummary = ""
		let faceBody = ""
		let faceApp = ""
		if (synthetic) {
			faceSummary = summary
			faceBody = body
			faceApp = app
		} else if (notification) {
			faceSummary = plain(notification.summary)
			faceBody = markup(notification.body)
			faceApp = notification.appName || ""
		} else {
			for (let i = 0; i < historyModel.count; i++) {
				const row = historyModel.get(i)
				if (String(row.nid) !== String(id))
					continue
				faceSummary = row.summary || ""
				faceBody = markup(row.body || "")
				faceApp = row.app || ""
				break
			}
		}
		const next = Object.assign({}, faceCache)
		next[id] = { summary: faceSummary, body: faceBody, app: faceApp }
		faceCache = next
		faceRevision++
	}

	function clearFace(id) {
		if (!faceCache[id])
			return
		const next = Object.assign({}, faceCache)
		delete next[id]
		faceCache = next
		faceRevision++
	}

	function draftFor(id) {
		const _ = replyRevision
		return replyDrafts[id] || ""
	}

	function setDraft(id, text) {
		const value = String(text || "")
		if ((replyDrafts[id] || "") === value)
			return
		const next = Object.assign({}, replyDrafts)
		if (value)
			next[id] = value
		else
			delete next[id]
		replyDrafts = next
		replyRevision++
	}

	function focusSender(notification) {
		if (!notification)
			return
		const keys = []
		const add = value => {
			const key = String(value || "").trim().toLowerCase().replace(/\.desktop$/, "")
			if (key && keys.indexOf(key) === -1)
				keys.push(key)
		}
		add(notification.desktopEntry)
		const entryId = String(notification.desktopEntry || "").replace(/\.desktop$/i, "")
		const entry = entryId ? DesktopEntries.byId(entryId) : null
		if (entry) {
			add(entry.id)
			add(entry.startupClass)
		}
		add(notification.appName)
		if (keys.length === 0)
			return
		const wins = NiriState.windowList
		let best = null
		let bestAt = -1
		for (let i = 0; i < wins.length; i++) {
			const win = wins[i]
			const appId = String(win.app_id || "").toLowerCase()
			if (!appId)
				continue
			let matched = false
			for (let k = 0; k < keys.length; k++) {
				const key = keys[k]
				if (appId === key || appId.endsWith("." + key) || key.endsWith("." + appId)) {
					matched = true
					break
				}
			}
			if (!matched)
				continue
			const stamp = win.focus_timestamp && win.focus_timestamp.secs ? win.focus_timestamp.secs : 0
			if (!best || stamp >= bestAt) {
				best = win
				bestAt = stamp
			}
		}
		if (!best)
			return
		Quickshell.execDetached(["niri", "msg", "action", "focus-window", "--id", String(best.id)])
	}

	function activate(notification) {
		if (!notification)
			return
		focusSender(notification)
		const actions = notification.actions || []
		for (let i = 0; i < actions.length; i++) {
			if (actions[i].identifier === "default") {
				actions[i].invoke()
				return
			}
		}
		notification.dismiss()
	}

	function cancelClose(id) {
		clearFace(id)
		const timer = closeTimers[id]
		if (!timer)
			return
		timer.stop()
		timer.destroy()
		delete closeTimers[id]
	}

	function publish(summary, body, duration, urgent, kind) {
		const key = summary + "\n" + body
		const now = Date.now()
		if (key === lastNotice && now - lastNoticeAt < Config.notices.dedupe)
			return
		lastNotice = key
		lastNoticeAt = now
		const alarm = urgent ? 1 : 0
		const tone = kind || ""
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.local === 1 && row.summary === summary) {
				if (row.closing === 1) {
					cancelClose(row.nid)
					model.setProperty(i, "closing", 0)
				}
				model.setProperty(i, "body", body)
				model.setProperty(i, "duration", duration)
				model.setProperty(i, "remaining", duration)
				model.setProperty(i, "urgent", alarm)
				model.setProperty(i, "kind", tone)
				modelRevision++
				remember({
					nid: row.nid,
					app: Config.notices.name,
					summary: summary,
					body: plain(body),
					icon: "",
					at: now,
					urgent: alarm,
					local: 1,
					kind: tone
				})
				return
			}
		}
		localSeq -= 1
		model.append({
			nid: localSeq,
			duration: duration,
			remaining: duration,
			local: 1,
			summary: summary,
			body: body,
			urgent: alarm,
			closing: 0,
			kind: tone,
			rowHeight: defaultEntryHeight()
		})
		modelRevision++
		scheduleArrival(localSeq)
		remember({
			nid: localSeq,
			app: Config.notices.name,
			summary: summary,
			body: plain(body),
			icon: "",
			at: now,
			urgent: alarm,
			local: 1,
			kind: tone
		})
	}

	function shellNotice(summary, body, failed) {
		publish(summary, body, failed ? Config.notices.reloadFailHold : Config.notices.reloadHold, failed, "reload")
	}

	function powerNotice(summary, body, urgent) {
		publish(summary, body, Config.notices.hold, urgent, "power")
	}

	function syncTracked() {
		const tracked = server.trackedNotifications
		const list = tracked && tracked.values ? tracked.values : []
		const next = {}
		for (let i = 0; i < list.length; i++)
			next[list[i].id] = list[i]
		trackedById = next
		const wired = Object.assign({}, trackedWired)
		const ids = Object.keys(wired)
		for (let i = 0; i < ids.length; i++) {
			if (!next[ids[i]])
				delete wired[ids[i]]
		}
		trackedWired = wired
		trackedRevision++
	}

	function wireNotification(notification) {
		const id = String(notification.id)
		if (trackedWired[id] === notification)
			return
		trackedWired[id] = notification
		notification.closed.connect(() => root.untrack(notification))
		notification.urgencyChanged.connect(() => {
			if (root.trackedById[id] !== notification)
				return
			root.trackedRevision++
			root.modelRevision++
		})
	}

	function untrack(notification) {
		const id = notification.id
		// A replacement with the same id owns the row now; an old closed
		// notification must not close that replacement's toast.
		if (!trackedById[id] || trackedById[id] === notification)
			removeId(id)
		syncTracked()
	}

	function track(notification) {
		if (!notification)
			return
		notification.tracked = true
		wireNotification(notification)
		syncTracked()
		const duration = durationOf(notification)
		remember({
			nid: notification.id,
			app: notification.appName || "",
			summary: plain(notification.summary || ""),
			body: notification.body || "",
			icon: iconSource(notification.appIcon || ""),
			at: Date.now(),
			urgent: notification.urgency === NotificationUrgency.Critical ? 1 : 0,
			local: 0,
			kind: ""
		})
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.nid === notification.id) {
				if (row.closing === 1) {
					cancelClose(row.nid)
					model.setProperty(i, "closing", 0)
				}
				model.setProperty(i, "duration", duration)
				model.setProperty(i, "remaining", duration)
				modelRevision++
				return
			}
		}
		model.append({
			nid: notification.id,
			duration: duration,
			remaining: duration,
			local: 0,
			summary: "",
			body: "",
			urgent: 0,
			closing: 0,
			kind: "",
			rowHeight: defaultEntryHeight()
		})
		modelRevision++
		scheduleArrival(notification.id)
	}

	function removeId(id) {
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.nid === id) {
				if (row.closing === 1)
					return
				const note = lookup(row.nid)
				captureFace(row.nid, note, row.local === 1, row.summary, row.body, Config.notices.name)
				model.setProperty(i, "closing", 1)
				modelRevision++
				const timer = closeTimerComponent.createObject(root, { noticeId: id })
				closeTimers[id] = timer
				timer.start()
				return
			}
		}
	}

	function finishRemove(id) {
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.nid === id) {
				if (row.closing !== 1)
					return
				model.remove(i)
				modelRevision++
				break
			}
		}
		clearFace(id)
		forgetArrival(id)
		setDraft(id, "")
	}

	function lookup(id) {
		const _ = trackedRevision
		return trackedById[id] || null
	}

	function plain(text) {
		return String(text || "").replace(/<[^>]+>/g, "")
	}

	function criticalRow(row) {
		if (!row)
			return false
		if (row.local === 1)
			return row.urgent === 1
		const note = lookup(row.nid)
		return !!(note && note.urgency === NotificationUrgency.Critical)
	}

	function tick() {
		if (paused || replying)
			return
		for (let i = model.count - 1; i >= 0; i--) {
			const row = model.get(i)
			if (row.closing === 1)
				continue
			if (!(row.duration > 0))
				continue
			if (quiet && !criticalRow(row))
				continue
			const next = row.remaining - Config.notices.tick
			if (next > 0) {
				model.setProperty(i, "remaining", next)
				continue
			}
			const notification = lookup(row.nid)
			if (notification)
				notification.expire()
			else
				root.removeId(row.nid)
		}
	}

	// Do-not-disturb follows casts: quiet is forced on while a cast or recording
	// is live, and restored afterwards only when the shell turned it on.
	function syncCastQuiet() {
		if (!Config.cast.quiet)
			return
		if (castActive) {
			if (!quiet) {
				castApplying = true
				quiet = true
				castApplying = false
				castQuiet = true
			}
		} else if (castQuiet) {
			castQuiet = false
			castApplying = true
			quiet = false
			castApplying = false
		}
	}

	onCastActiveChanged: syncCastQuiet()

	Component.onCompleted: {
		syncTracked()
		syncCastQuiet()
	}

	onQuietChanged: {
		// The user overrode quiet during a cast, so stop managing it.
		if (!castApplying && castActive)
			castQuiet = castQuiet && quiet
		if (quiet)
			return
		for (let i = 0; i < model.count; i++) {
			const row = model.get(i)
			if (row.duration > 0)
				model.setProperty(i, "remaining", row.duration)
		}
	}

	ListModel {
		id: model
	}

	ListModel {
		id: historyModel
	}

	Component {
		id: closeTimerComponent
		Timer {
			property var noticeId: null
			interval: Theme.motion
			onTriggered: {
				const id = noticeId
				delete root.closeTimers[id]
				root.finishRemove(id)
				destroy()
			}
		}
	}

	NotificationServer {
		id: server
		bodySupported: true
		bodyMarkupSupported: true
		bodyHyperlinksSupported: true
		bodyImagesSupported: true
		actionsSupported: true
		actionIconsSupported: true
		imageSupported: true
		inlineReplySupported: true
		onNotification: notification => root.track(notification)
	}

	Connections {
		target: server.trackedNotifications
		function onValuesChanged() { root.syncTracked() }
		function onObjectInsertedPost(object, index) { root.syncTracked() }
		function onObjectRemovedPost(object, index) { root.untrack(object) }
	}

	Timer {
		interval: Config.notices.tick
		repeat: true
		running: root.hasExpiring && !root.paused && !root.replying
		onTriggered: root.tick()
	}

	Connections {
		target: Quickshell

		function onReloadCompleted() {
			Quickshell.inhibitReloadPopup()
			root.shellNotice("Config reloaded", "Run " + root.logCommand() + " to view the log.", false)
		}

		function onReloadFailed(errorString) {
			Quickshell.inhibitReloadPopup()
			root.shellNotice("Config reload failed", errorString, true)
		}
	}
}
