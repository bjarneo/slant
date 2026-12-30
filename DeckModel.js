// The layout and selection math of the deck. It has no QML types, so node can
// test it. Lengths are in layout units: 1080 units fill the screen height.

var LEAN = 0.2204        // Horizontal units for each vertical unit.
var STRIP_STEP = 178
var WIDE_STEP = 300      // The same, in the deck without a panel.
var GAP = 14
var PANEL_WIDTH = 610
var RING_SIZE = 3        // From this many items on, the deck goes round.
var PREVIEW_OVERLAP = 58 // How far the desktop preview reaches over the wallpaper.

function mod(value, count) {
  return count > 0 ? ((value % count) + count) % count : 0
}

function clamp(value, low, high) {
  return Math.max(low, Math.min(high, value))
}

function lerp(a, b, amount) {
  return a + (b - a) * amount
}

function labelFor(name) {
  return String(name || "").replace(/[-_]+/g, " ").trim().replace(/(^|\s)\S/g, function(c) { return c.toUpperCase() })
}

// The label of a file: "1-sake-canyon.webp" gives "Sake Canyon".
function fileLabel(file) {
  var name = String(file || "").replace(/\.[^.]+$/, "")
  return labelFor(name.replace(/^\d+[-_ ]+(?=.)/, ""))
}

// Where the pieces sit on a screen of this size. The deck has a panel to the
// right of the selected slice. A wide deck has none, and that slice is larger
// and in the middle.
function layout(width, height, wide) {
  var slant = height * LEAN
  var step = wide ? WIDE_STEP : STRIP_STEP
  var heroX = wide ? Math.round((width * 0.28 - slant) / 2) : -64
  var edge = Math.round(wide ? heroX + width * 0.72 + slant : width * 0.581)
  var stripsX = edge + (wide ? 0 : PANEL_WIDTH) - slant
  return {
    slant: slant,
    step: step,
    heroX: heroX,
    heroWidth: edge - heroX,
    edge: edge,
    overlap: wide ? 0 : PREVIEW_OVERLAP,
    stripsX: stripsX,
    // One slice more than the screen shows, so it loads ahead.
    slotsLeft: Math.max(1, Math.ceil((heroX + slant) / step)) + 1,
    stripsRight: Math.max(1, Math.ceil((width - stripsX - GAP) / step))
  }
}

// The left edge of a slice, `offset` places from the selected one. Whole
// offsets are the resting places. The rest lie on a line between them.
function sliceLeft(box, offset) {
  if (offset <= 0) return box.heroX + offset * box.step
  if (offset < 1) return lerp(box.heroX, box.stripsX + GAP, offset)
  return box.stripsX + GAP + (offset - 1) * box.step
}

// A slice ends where the next one starts, so no hole opens during a move. The
// selected slice goes on under the panel, up to the first strip.
function sliceSpan(box, offset) {
  return sliceLeft(box, offset + 1) - GAP - sliceLeft(box, offset) + box.slant
}

// How far the image leans to one side, from -1 to 1. It moves against its
// slice, so it seems to lie further away.
function parallax(offset) {
  var near = clamp(offset, -1, 1)
  return near * 0.72 + clamp(offset - near, -4, 4) * 0.05
}

// Where the image of a slice lies on the screen. At rest it is centered in the
// part of the selected slice that the panel and the preview leave free.
function imageBox(box, offset, height, aspect) {
  var far = Math.min(1, Math.abs(offset))
  var drawnHeight = Math.max(height, box.heroWidth / aspect) * (1 + 0.07 * far)
  var drawnWidth = drawnHeight * aspect
  var spare = drawnWidth - lerp(box.heroWidth, box.step - GAP + box.slant, far)
  var hidden = Math.min(spare, spare / 2 * (1 + parallax(offset)) + box.overlap / 2 * (1 - far))
  return {
    x: sliceLeft(box, offset) - hidden,
    y: (height - drawnHeight) / 2,
    width: drawnWidth,
    height: drawnHeight
  }
}

// Where a slice and its image sit while committing a background selection.
// At commit = 0 this matches the resting deck; at commit = 1 the selected
// slice covers the full screen with exact PreserveAspectCrop geometry while
// neighbor slices slide off the edges.
function commitGeometry(box, offset, dir, unitsWide, unitsHigh, aspect, commit) {
  var baseStart = sliceLeft(box, offset)
  var baseSpan = sliceSpan(box, offset)
  var basePic = imageBox(box, offset, unitsHigh, aspect)
  var baseLight = 1 - 0.42 * Math.min(1, Math.abs(offset))
  if (!(commit > 0)) {
    return { start: baseStart, span: baseSpan, picture: basePic, light: baseLight }
  }
  if (dir === 0) {
    var fullStart = -box.slant - 4
    var fullSpan = unitsWide + 2 * box.slant + 8
    var fullH = Math.max(unitsHigh, unitsWide / aspect)
    var fullW = fullH * aspect
    var fullPic = {
      x: (unitsWide - fullW) / 2,
      y: (unitsHigh - fullH) / 2,
      width: fullW,
      height: fullH
    }
    return {
      start: lerp(baseStart, fullStart, commit),
      span: lerp(baseSpan, fullSpan, commit),
      picture: {
        x: lerp(basePic.x, fullPic.x, commit),
        y: lerp(basePic.y, fullPic.y, commit),
        width: lerp(basePic.width, fullPic.width, commit),
        height: lerp(basePic.height, fullPic.height, commit)
      },
      light: lerp(baseLight, 1, commit)
    }
  }
  var push = (dir < 0 ? -(box.heroX + box.slant + 140) : (unitsWide - box.stripsX + 140)) * commit
  return {
    start: baseStart + push,
    span: baseSpan,
    picture: { x: basePic.x + push, y: basePic.y, width: basePic.width, height: basePic.height },
    light: baseLight
  }
}

// An image that covers a box, as the scale and offset of its coordinates.
function coverRect(width, height, aspect) {
  var scale = Math.max(width / aspect, height)
  var x = width / (scale * aspect)
  var y = height / scale
  return { x: x, y: y, offsetX: (1 - x) / 2, offsetY: (1 - y) / 2 }
}

// The place in the ring that a pooled slot shows. One step of `base` moves
// one slot to the other end. All the other slots keep their images.
function slotPlace(slot, base, slots) {
  return base + mod(slot - base, slots)
}

// The offset of the slice under a point at rest, or null over the panel.
function offsetAt(box, x, y, height) {
  var foot = x - box.slant * (1 - y / height)
  if (foot < box.heroX) return Math.floor((foot - box.heroX) / box.step)
  if (foot < box.edge - box.slant) return 0
  var strip = Math.floor((foot - box.stripsX - GAP) / box.step)
  return strip < 0 ? null : strip + 1
}

function matches(themes, filter) {
  var needle = String(filter || "").toLowerCase().trim()
  var spaced = needle.replace(/[-_]+/g, " ")
  var out = []
  for (var i = 0; i < themes.length; i++) {
    if (!needle || themes[i].name.toLowerCase().indexOf(needle) !== -1
        || themes[i].label.toLowerCase().indexOf(spaced) !== -1) out.push(i)
  }
  return out
}

// The theme to select for a filter: the first one that starts with it, or else
// the first match.
function bestMatch(themes, found, filter) {
  var needle = String(filter || "").toLowerCase().trim().replace(/[-_]+/g, " ")
  for (var i = 0; i < found.length; i++)
    if (themes[found[i]].label.toLowerCase().indexOf(needle) === 0) return themes[found[i]].name
  return found.length > 0 ? themes[found[0]].name : ""
}

function parseIndex(text) {
  var data
  try { data = JSON.parse(text) } catch (e) { return [] }
  if (!data || !Array.isArray(data.themes)) return []
  return data.themes.filter(function(t) { return t && t.name }).map(function(t) {
    t.label = labelFor(t.name)
    t.ready = t.ready || {}
    return t
  })
}

// One line from `themes.py --backgrounds`. Each background gets the colors of
// its theme, so the deck treats it like a theme.
function parseBackgrounds(text) {
  var data
  try { data = JSON.parse(text) } catch (e) { return null }
  if (!data || !Array.isArray(data.items)) return null
  data.items = data.items.map(function(item) {
    return Object.assign({ ready: {} }, data.palette, item, { label: fileLabel(item.name) })
  })
  return data
}

// Take fresh items while the deck shows the old ones. A slice that already
// shows an original keeps it, as a change to the small copy would flash.
function keepShown(before, next) {
  var old = {}
  before.forEach(function(item) { old[item.name] = item })
  return next.map(function(item) {
    var shown = old[item.name]
    if (!shown || shown.background !== item.background) return item
    return Object.assign({}, item, { ready: {
      hero: !!item.ready.hero,
      strip: !!(item.ready.strip && shown.ready.strip),
      preview: !!(item.ready.preview && shown.ready.preview)
    } })
  })
}

function indexOfName(themes, name) {
  for (var i = 0; i < themes.length; i++) if (themes[i].name === name) return i
  return -1
}

if (typeof module !== "undefined") {
  module.exports = {
    mod: mod, labelFor: labelFor, layout: layout, sliceLeft: sliceLeft, sliceSpan: sliceSpan, parallax: parallax,
    imageBox: imageBox, commitGeometry: commitGeometry, coverRect: coverRect, slotPlace: slotPlace, offsetAt: offsetAt, matches: matches, bestMatch: bestMatch,
    parseIndex: parseIndex, fileLabel: fileLabel, parseBackgrounds: parseBackgrounds, keepShown: keepShown, indexOfName: indexOfName, GAP: GAP
  }
}
