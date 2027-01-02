// Frame. Shader-drawn screen border that cuts rounded panels for each open widget.
// Options live in config.json "frame".
import QtQuick
import qs.lib

Item {
	id: root

	property real thickness: 0
	property real radius: 0
	property real smoothing: Config.frame.smoothing
	property color color: Theme.background
	property color border: Config.frame.border
	property real borderWidth: Config.frame.borderWidth
	property vector4d panel0: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel1: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel2: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel3: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel4: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel5: Qt.vector4d(0, 0, 0, 0)
	property vector4d panel6: Qt.vector4d(0, 0, 0, 0)
	property vector4d panelRadius: Qt.vector4d(0, 0, 0, 0)
	property real panel4Radius: 0
	property real panel5Radius: 0
	property real panel6Radius: 0

	function panelVisible(panel) {
		return panel.z >= 1 && panel.w >= 1
	}

	readonly property bool hasPanels: panelVisible(panel0) || panelVisible(panel1) || panelVisible(panel2) || panelVisible(panel3) || panelVisible(panel4) || panelVisible(panel5) || panelVisible(panel6)

	ShaderEffect {
		anchors.fill: parent
		visible: root.thickness >= 0.5 || root.hasPanels
		blending: true
		fragmentShader: Qt.resolvedUrl("../../assets/frame.frag.qsb")

		property real fieldWidth: width
		property real fieldHeight: height
		property real thickness: root.thickness
		property real radius: root.radius
		property real smoothing: root.smoothing
		property vector4d panel0: root.panel0
		property vector4d panel1: root.panel1
		property vector4d panel2: root.panel2
		property vector4d panel3: root.panel3
		property vector4d panelRadius: root.panelRadius
		property color surface: root.color
		property vector4d panel4: root.panel4
		property real panel4Radius: root.panel4Radius
		property vector4d panel5: root.panel5
		property real panel5Radius: root.panel5Radius
		property vector4d panel6: root.panel6
		property real panel6Radius: root.panel6Radius
		property color border: root.border
		property real borderWidth: root.borderWidth
	}
}


