import QtQuick
import QtQuick.Window
import qs.Commons
import "DeckModel.js" as Model

// One pooled slice. A step gives a slot a new theme only when the slot moves
// from one end of the deck to the other. All the others keep their images.
ShaderEffect {
  id: slice

  required property int index
  required property var view

  readonly property int place: Model.slotPlace(index, view.base, view.slots)
  readonly property var theme: view.themeAt(place)
  readonly property real offset: place - view.position
  readonly property real aspect: strip.implicitHeight > 0 ? strip.implicitWidth / strip.implicitHeight : 16 / 9
  readonly property var geom: Model.commitGeometry(view.box, offset, place - view.target, view.unitsWide, view.unitsHigh, aspect, view.commit)
  readonly property var picture: geom.picture
  readonly property real start: geom.start
  readonly property real span: geom.span
  // Nothing but the selected image loads until that one shows.
  readonly property bool wanted: view.held && theme !== null && (view.primed || place === view.target)
  readonly property bool settled: !theme || !theme.background || strip.status === Image.Ready || strip.status === Image.Error
  readonly property alias shot: shotImage

  // The uniforms of slice.frag.
  property var low: strip
  property var high: hero
  property real slant: view.box.slant * view.unit
  property real dpr: Screen.devicePixelRatio
  property real light: geom.light
  property vector2d size: Qt.vector2d(width, height)
  property vector2d uvScale: Qt.vector2d(span / picture.width, view.unitsHigh / picture.height)
  property vector2d uvOffset: Qt.vector2d((start - picture.x) / picture.width, -picture.y / picture.height)
  property color tint: view.raised
  property real lowMix: 0
  property real highMix: 0

  z: view.commit > 0 && place === view.target ? 2 : 0
  x: (start + (1 - view.reveal) * (1 - view.commit) * (90 + 70 * Math.max(0, offset))) * view.unit
  width: span * view.unit
  height: view.height
  visible: theme !== null && x < view.width && x + width > 0
  blending: true
  fragmentShader: Qt.resolvedUrl("shaders/slice.frag.qsb")

  onSettledChanged: if (settled && place === view.target) view.prime()

  Image {
    id: strip
    visible: false
    asynchronous: true
    cache: false
    source: slice.wanted ? slice.view.imageUrl(slice.theme, "strip") : ""
    // This bound only matters for an original, before its small copy exists.
    sourceSize: Qt.size(1280, 1280)
    onStatusChanged: {
      if (status === Image.Ready) {
        lowFade.restart()
      } else {
        lowFade.stop()
        slice.lowMix = 0
      }
    }
  }

  Image {
    id: hero
    visible: false
    asynchronous: true
    cache: false
    source: slice.wanted && slice.theme.ready.hero && Math.abs(slice.place - slice.view.restPlace) <= 1
      ? Util.fileUrl(slice.theme.hero) : ""
    onStatusChanged: {
      if (status === Image.Ready) {
        highFade.restart()
      } else {
        highFade.stop()
        slice.highMix = 0
      }
    }
  }

  // The desktop preview of the same theme. The panel draws it, if there is one.
  Image {
    id: shotImage
    visible: false
    asynchronous: true
    cache: false
    source: slice.wanted && !slice.view.wide && Math.abs(slice.place - slice.view.whole - 0.5) < 2
      ? slice.view.imageUrl(slice.theme, "preview") : ""
    sourceSize: Qt.size(1024, 1024)
  }

  NumberAnimation { id: lowFade; target: slice; property: "lowMix"; from: 0; to: 1; duration: Style.duration(120) }
  NumberAnimation { id: highFade; target: slice; property: "highMix"; from: 0; to: 1; duration: Style.duration(160) }
}
