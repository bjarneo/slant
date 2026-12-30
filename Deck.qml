import QtQuick
import QtQuick.Window
import qs.Commons
import qs.Commons as Commons
import "DeckModel.js" as Model

// The deck of themes, or of the backgrounds of one theme. `position` is the one
// value that moves. The slices, the parallax, the title and the colors all
// follow from it, so a new key press turns the motion at once, and a deck at
// rest draws no frames.
Item {
  id: deck

  // "themes" or "backgrounds".
  property string kind: "themes"
  // The backgrounds need no panel, as they all have the same colors.
  readonly property bool wide: kind === "backgrounds"
  property var themes: []
  property var deletable: []
  // Images stay loaded while this is true.
  property bool held: false
  property bool interactive: true
  property string filter: ""

  signal applied(var item)
  signal canceled()
  signal deleteRequested(string name)

  // ------------------------------------------------------------- selection

  // The themes that match the filter, as indices into `themes`.
  property var order: []
  // Place `origin` in the ring shows the first of them.
  property int origin: 0
  property int target: 0
  property real position: 0
  property int restPlace: 0
  property bool primed: false
  property bool noMatches: false
  readonly property bool wraps: order.length >= Model.RING_SIZE
  readonly property var selected: themeAt(target)
  readonly property bool canDelete: !wide && selected !== null && deletable.indexOf(selected.name) !== -1

  function indexAt(place) {
    var index = place - origin
    if (wraps) return Model.mod(index, order.length)
    return index >= 0 && index < order.length ? index : -1
  }

  function themeAt(place) {
    var index = indexAt(place)
    return index < 0 ? null : themes[order[index]] || null
  }

  // Put a theme at the place the deck shows now. Its slice then keeps its
  // images, and only the neighbours change.
  function show(nextOrder, name) {
    var index = 0
    for (var i = 0; i < nextOrder.length; i++) if (themes[nextOrder[i]].name === name) index = i
    position = target
    origin = target - index
    order = nextOrder
    restPlace = target
  }

  // The theme to stand on when the selected one goes away.
  function neighbour() {
    var near = [themeAt(target - 1), themeAt(target + 1), themes[order[indexAt(target)] - 1], themes[0]]
    for (var i = 0; i < near.length; i++) if (near[i] && near[i] !== selected) return near[i].name
    return ""
  }

  function start(nextKind, items, name) {
    order = []
    kind = nextKind
    themes = items
    filter = ""
    noMatches = false
    primed = false
    show(Model.matches(themes, ""), name)
  }

  // Take a new list of items, and stay on `name` if it is still there.
  function replaceThemes(next, name) {
    themes = Model.keepShown(themes, next)
    // A deleted theme can be the last match. The whole list then comes back.
    if (Model.matches(next, filter).length === 0) filter = ""
    noMatches = false
    show(Model.matches(next, filter), name)
  }

  function setFilter(text) {
    var name = selected ? selected.name : ""
    filter = text
    var found = Model.matches(themes, text)
    noMatches = found.length === 0
    if (noMatches) return
    var stays = found.some(index => themes[index].name === name)
    show(found, stays ? name : Model.bestMatch(themes, found, text))
  }

  function step(direction) {
    if (order.length < 2 || noMatches) return
    target = wraps ? target + direction : origin + Model.mod(target - origin + direction, order.length)
    if (Style.duration(1) === 0) position = target
  }

  function apply() {
    if (selected && !noMatches) applied(selected)
  }

  function prime() {
    primed = true
  }

  onTargetChanged: restTimer.restart()

  // Full-size images load only for a theme that the user stops on.
  Timer {
    id: restTimer
    interval: 90
    onTriggered: deck.restPlace = deck.target
  }

  // Follow the target by a share of the distance each frame. The motion starts
  // at full speed, and it keeps up with a held key.
  FrameAnimation {
    running: deck.visible && deck.position !== deck.target
    onTriggered: {
      var gap = deck.target - deck.position
      if (Math.abs(gap) < 0.0006) deck.position = deck.target
      else deck.position += gap * (1 - Math.exp(-Math.min(frameTime, 0.05) / 0.07))
    }
  }

  // ---------------------------------------------------------------- layout

  property real reveal: 1
  property real commit: 0
  readonly property real unit: Math.max(0.1, Math.min(height / 1080, width / 1440))
  readonly property real unitsWide: width / unit
  readonly property real unitsHigh: height / unit
  readonly property var box: Model.layout(unitsWide, unitsHigh, wide)
  readonly property int slots: box.slotsLeft + box.stripsRight + 3
  readonly property int whole: Math.floor(position)
  readonly property int base: whole - box.slotsLeft

  // The x of a line that leans with the slices, at a distance from the top.
  function lineAt(topX, y) {
    return (topX - Model.LEAN * y) * unit
  }

  function imageUrl(theme, kind) {
    if (!theme) return ""
    if (theme.ready[kind]) return Util.fileUrl(theme[kind])
    var original = kind === "preview" ? theme.shot : theme.background
    return original && !Util.isVideoPath(original) ? Util.fileUrl(original) : ""
  }

  // ---------------------------------------------------------------- colors

  readonly property var before: themeAt(whole) || selected
  readonly property var after: themeAt(whole + 1) || before
  readonly property real blend: position - whole

  readonly property color bg: mixed("bg")
  readonly property color fg: mixed("fg")
  readonly property color bright: mixed("bright")
  readonly property color accent: mixed("accent")
  readonly property color ink: mixed("ink")
  readonly property color muted: mixed("muted")
  readonly property color raised: mixed("raised")

  function mix(from, to) {
    if (blend === 0 || from === to) return from
    var a = Qt.color(from), b = Qt.color(to)
    return Qt.rgba(a.r + (b.r - a.r) * blend, a.g + (b.g - a.g) * blend, a.b + (b.b - a.b) * blend, 1)
  }

  function mixed(key) {
    return before && after ? mix(before[key], after[key]) : "#16161e"
  }

  // ------------------------------------------------------------------ text

  // Text shows the nearest theme. It fades out and in around the halfway
  // point of a step. In a long run it stays solid, so it does not flicker.
  readonly property int nearest: Math.round(position)
  readonly property var shown: themeAt(nearest) || selected
  readonly property real rush: Math.max(0, Math.min(1, Math.abs(target - position) - 1))
  readonly property real drift: (nearest - position) * (1 - rush)
  readonly property real solid: 1 - 2 * Math.abs(drift)
  readonly property bool searching: filter !== ""
  readonly property string counted: noMatches ? Commons.I18n.t("common.noMatches")
    : strings.t("count").arg(Commons.I18n.formatNumber(indexAt(nearest) + 1)).arg(Commons.I18n.formatNumber(order.length))

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // The deck keeps its direction in every language, and so do its arrow keys.
  LayoutMirroring.enabled: false
  LayoutMirroring.childrenInherit: true

  Rectangle {
    anchors.fill: parent
    color: deck.bg
    opacity: deck.commit < 1 ? deck.reveal : 0
  }

  Repeater {
    id: pool
    model: deck.slots
    delegate: Slice {
      view: deck
      opacity: deck.reveal
    }
  }

  function shotAt(place) {
    var slice = pool.count > 0 ? pool.itemAt(Model.mod(place, pool.count)) : null
    return slice && slice.theme ? slice.shot : null
  }

  // ----------------------------------------------------------------- panel

  Item {
    id: panel
    visible: !deck.wide
    width: deck.width
    height: deck.height
    x: (1 - deck.reveal) * 70 * deck.unit
    opacity: deck.reveal

    readonly property real edge: deck.box.edge
    readonly property real inset: 48
    readonly property real innerWidth: Model.PANEL_WIDTH - inset - 44

    Skew {
      x: deck.lineAt(panel.edge, deck.unitsHigh)
      width: (Model.PANEL_WIDTH + 1) * deck.unit
      height: parent.height
      color: deck.bg
    }

    Skew {
      x: deck.lineAt(panel.edge, deck.unitsHigh)
      width: 12 * deck.unit
      height: parent.height
      color: deck.accent
    }

    // The desktop preview lies over the edge of the panel, nearest to the
    // viewer. A skewed line wipes from one theme to the next.
    ShaderEffect {
      id: preview
      readonly property real unitsY: (deck.unitsHigh - unitsHigh - 86) / 2
      readonly property real unitsHigh: 470
      readonly property real unitsWide: Model.PANEL_WIDTH + Model.PREVIEW_OVERLAP - 44
      readonly property var beforeShot: deck.shotAt(deck.whole)
      readonly property var afterShot: deck.blend > 0 ? deck.shotAt(deck.whole + 1) : beforeShot

      function rect(shot) {
        var aspect = shot && shot.implicitHeight > 0 ? shot.implicitWidth / shot.implicitHeight : 1.6
        var r = Model.coverRect(width, height, aspect)
        return Qt.vector4d(r.x, r.y, r.offsetX, r.offsetY)
      }

      x: deck.lineAt(panel.edge - Model.PREVIEW_OVERLAP, unitsY + unitsHigh)
      y: unitsY * deck.unit
      width: unitsWide * deck.unit + slant
      height: unitsHigh * deck.unit
      blending: true
      fragmentShader: Qt.resolvedUrl("shaders/wipe.frag.qsb")

      // The uniforms of wipe.frag.
      property var before: beforeShot
      property var after: afterShot
      property real slant: Model.LEAN * height
      property real dpr: Screen.devicePixelRatio
      property real progress: deck.blend
      property vector2d size: Qt.vector2d(width, height)
      property vector4d beforeRect: rect(beforeShot)
      property vector4d afterRect: rect(afterShot)
      property color beforeTint: deck.before ? deck.before.raised : deck.raised
      property color afterTint: deck.after ? deck.after.raised : deck.raised
      property color line: deck.accent
      property real border: 4 * deck.unit
      property real beforeMix: beforeShot && beforeShot.status === Image.Ready ? 1 : 0
      property real afterMix: afterShot && afterShot.status === Image.Ready ? 1 : 0
    }

    Row {
      id: swatches
      readonly property real unitsY: preview.unitsY + preview.unitsHigh + 46
      x: deck.lineAt(panel.edge + panel.inset, unitsY + 40)
      y: unitsY * deck.unit
      spacing: 8 * deck.unit

      Repeater {
        model: 8
        delegate: Skew {
          required property int index
          readonly property var from: deck.before ? deck.before.swatches[index] : undefined
          readonly property var to: deck.after ? deck.after.swatches[index] : undefined
          width: (panel.innerWidth * deck.unit - 7 * swatches.spacing) / 8
          height: 40 * deck.unit
          visible: from !== undefined || to !== undefined
          color: deck.mix(from || deck.raised, to || deck.raised)
        }
      }
    }
  }

  // ------------------------------------------------------------------- tag

  // The name and the place in the list are the only text. The tag leans on the
  // left edge of the selected slice, and turns into the search field while the
  // user types.
  Skew {
    id: tag
    readonly property real pad: (deck.wide ? 34 : 44) * deck.unit

    x: deck.lineAt(deck.box.heroX + deck.box.slant, deck.unitsHigh - 56) + (1 - deck.reveal) * 90 * deck.unit
    y: deck.height - 56 * deck.unit - height + deck.commit * 28 * deck.unit
    width: tagText.x + tagText.width + pad - x - lean * height / 2
    height: (deck.wide ? 88 : 112) * deck.unit
    color: deck.searching ? deck.accent : deck.bg
    opacity: deck.reveal * Math.max(0, 1 - deck.commit * 2.2)
  }

  Item {
    id: tagText
    // The tag grows or shrinks from one name to the next during a step. It cuts
    // the name off while it is too narrow. Only a very long name gets dots.
    readonly property real widest: deck.width * 0.45
    readonly property real nameWidth: Math.min(widest, 2 + (deck.searching ? searchText.implicitWidth
      : Model.lerp(beforeName.advanceWidth, afterName.advanceWidth, deck.blend)))

    x: Math.max(tag.x + tag.lean * tag.height / 2 + tag.pad, 56 * deck.unit)
    y: tag.y
    width: nameWidth + tag.pad + tagCount.implicitWidth
    height: tag.height
    opacity: deck.reveal * Math.max(0, 1 - deck.commit * 2.2)

    TextMetrics { id: beforeName; font: tagName.font; text: deck.before ? deck.before.label : "" }
    TextMetrics { id: afterName; font: tagName.font; text: deck.after ? deck.after.label : "" }

    Label {
      id: tagName
      visible: !deck.searching
      x: deck.drift * 60 * deck.unit
      width: parent.nameWidth
      height: parent.height
      text: deck.shown ? deck.shown.label : ""
      elide: implicitWidth > parent.widest ? Text.ElideRight : Text.ElideNone
      clip: true
      color: deck.bright
      opacity: deck.solid
      font.pixelSize: Math.round((deck.wide ? 42 : 56) * deck.unit)
      font.bold: true
    }

    Label {
      id: searchText
      visible: deck.searching
      width: parent.nameWidth
      height: parent.height
      text: "󰍉 " + deck.filter
      elide: Text.ElideLeft
      color: deck.ink
      font: tagName.font
    }

    Label {
      id: tagCount
      anchors.right: parent.right
      height: parent.height
      text: deck.counted
      color: deck.searching ? deck.ink : deck.muted
      font.pixelSize: Math.round(26 * deck.unit)
    }
  }

  // --------------------------------------------------------------- pointer

  // One area finds the slice from the geometry, as the boxes of leaning slices
  // overlap.
  MouseArea {
    anchors.fill: parent
    z: -1
    enabled: deck.interactive
    property real wheelRest: 0

    onClicked: mouse => {
      var offset = Model.offsetAt(deck.box, mouse.x / deck.unit, mouse.y / deck.unit, deck.unitsHigh)
      if (offset === 0) deck.apply()
      else if (offset !== null) for (var i = 0; i < Math.abs(offset); i++) deck.step(offset > 0 ? 1 : -1)
    }

    onWheel: wheel => {
      var turn = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y) ? wheel.angleDelta.x : wheel.angleDelta.y
      wheelRest -= turn
      while (Math.abs(wheelRest) >= 120) {
        deck.step(wheelRest > 0 ? 1 : -1)
        wheelRest -= wheelRest > 0 ? 120 : -120
      }
    }
  }

  // -------------------------------------------------------------- keyboard

  function handleKey(event) {
    var key = event.key
    var plain = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
    if (key === Qt.Key_Escape) {
      if (filter) setFilter("")
      else canceled()
    } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      apply()
    } else if (key === Qt.Key_Delete && plain) {
      if (canDelete && !noMatches) deleteRequested(selected.name)
    } else if (Util.editsFilter(event, filter)) {
      setFilter(Util.editedFilter(event, filter))
    } else if (key === Qt.Key_Left || key === Qt.Key_Backtab || (key === Qt.Key_Tab && event.modifiers & Qt.ShiftModifier)) {
      step(-1)
    } else if (key === Qt.Key_Right || key === Qt.Key_Tab) {
      step(1)
    } else if (plain && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
      setFilter(filter + event.text)
    } else {
      return false
    }
    return true
  }
}
