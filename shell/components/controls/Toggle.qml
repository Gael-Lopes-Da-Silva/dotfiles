// Toggle. On/off switch for wifi, bluetooth, and the notice-center quiet control.
// Sizes live in config.json "theme".
import QtQuick
import qs.lib

Item {
	id: root

	property bool on: false

	implicitWidth: Theme.toggleWidth
	implicitHeight: Theme.toggleHeight

	Rectangle {
		anchors.fill: parent
		radius: height / 2
		color: root.on ? Theme.foreground : Theme.ink(Theme.track)
	}

	Rectangle {
		width: Theme.toggleKnob
		height: Theme.toggleKnob
		radius: Theme.toggleKnob / 2
		anchors.verticalCenter: parent.verticalCenter
		x: root.on ? parent.width - width - Theme.toggleInset : Theme.toggleInset
		color: root.on ? Theme.background : Theme.foreground
	}
}
