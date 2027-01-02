// Cast indicator. Recording badge shown in the top-left corner during a cast.
// Options live in config.json "cast".
import QtQuick
import qs.lib

Item {
	implicitWidth: icon.implicitWidth + Theme.padding * 2
	implicitHeight: icon.implicitHeight + Theme.padding * 2

	Text {
		id: icon
		anchors.centerIn: parent
		text: Config.icon(Config.cast.icon)
		color: Theme.recording
		font.family: Theme.iconFont
		font.pixelSize: Theme.iconSize
	}
}
