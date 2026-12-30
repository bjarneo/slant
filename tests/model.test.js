const test = require("node:test")
const assert = require("node:assert")
const M = require("../DeckModel.js")

const screens = [[1728, 1080], [1920, 1080], [2580, 1080], [3840, 1080], [1440, 1080], [1440, 2560]]
  .flatMap(([w, h]) => [[w, h, false], [w, h, true]])

test("slices move without a jump between resting places", () => {
  for (const [w, h, wide] of screens) {
    const box = M.layout(w, h, wide)
    for (const at of [-2, -1, 0, 1, 2]) {
      const image = offset => M.imageBox(box, offset, h, 16 / 9).x
      for (const f of [o => M.sliceLeft(box, o), o => M.sliceSpan(box, o), image])
        assert.ok(Math.abs(f(at - 1e-6) - f(at + 1e-6)) < 0.01, `at ${at}`)
    }
  }
})

test("a slice always touches the next one", () => {
  const box = M.layout(1728, 1080)
  for (let offset = -2; offset < 5; offset += 0.07) {
    const end = M.sliceLeft(box, offset) + M.sliceSpan(box, offset) - box.slant
    assert.ok(Math.abs(end + M.GAP - M.sliceLeft(box, offset + 1)) < 1e-6)
  }
})

// The shader mirrors an image past its edge. That may only happen while a
// slice moves, or under the panel.
test("a slice at rest never shows past the edge of its image", () => {
  for (const [w, h, wide] of screens) {
    const box = M.layout(w, h, wide)
    for (const aspect of [0.5, 1, 4 / 3, 16 / 10, 16 / 9, 21 / 9, 4]) {
      for (let offset = -2; offset <= 8; offset++) {
        const image = M.imageBox(box, offset, h, aspect)
        const left = Math.max(M.sliceLeft(box, offset), 0)
        const right = Math.min(offset === 0 ? box.edge : M.sliceLeft(box, offset) + M.sliceSpan(box, offset), w)
        if (right <= left) continue
        assert.ok(image.x <= left + 1e-9 && image.x + image.width >= right - 1e-9, `x ${w} ${aspect} ${offset}`)
        assert.ok(image.y <= 1e-9 && image.y + image.height >= h - 1e-9, `y ${w} ${aspect} ${offset}`)
      }
    }
  }
})

test("the wallpaper moves the same way as its slice, and slower", () => {
  const box = M.layout(1920, 1080)
  const screenX = offset => M.imageBox(box, offset, 1080, 16 / 9).x
  for (let step = 0; step < 10; step++) {
    const offset = step / 10
    const image = screenX(offset + 0.1) - screenX(offset)
    const slice = M.sliceLeft(box, offset + 0.1) - M.sliceLeft(box, offset)
    assert.ok(image > 0 && image < slice * 0.6, `at ${offset}: image ${image}, slice ${slice}`)
  }
})

test("one step gives one slot a new place", () => {
  const slots = 9
  for (let base = -20; base < 20; base++) {
    const before = [], after = []
    for (let s = 0; s < slots; s++) {
      before.push(M.slotPlace(s, base, slots))
      after.push(M.slotPlace(s, base + 1, slots))
    }
    assert.deepStrictEqual([...before].sort((a, b) => a - b), Array.from({ length: slots }, (_, i) => base + i))
    assert.strictEqual(before.filter((v, i) => v !== after[i]).length, 1)
  }
})

test("a click finds the slice under it", () => {
  const box = M.layout(1920, 1080)
  assert.strictEqual(M.offsetAt(box, 600, 400, 1080), 0)
  assert.strictEqual(M.offsetAt(box, 20, 20, 1080), -1)
  assert.strictEqual(M.offsetAt(box, 1300, 500, 1080), null)
  for (const offset of [1, 2]) {
    const middle = M.sliceLeft(box, offset) + 80 + box.slant / 2
    assert.strictEqual(M.offsetAt(box, middle, 540, 1080), offset)
  }
})

test("the wide deck puts the selected slice in the middle", () => {
  for (const [w, h] of screens) {
    const box = M.layout(w, h, true)
    const right = M.sliceLeft(box, 0) + M.sliceSpan(box, 0)
    assert.ok(Math.abs(box.heroX - (w - right)) <= 2, `${w}x${h}`)
    // The pool reaches past both sides of the screen.
    assert.ok(M.sliceLeft(box, -box.slotsLeft) + M.sliceSpan(box, -box.slotsLeft) <= 0)
    assert.ok(M.sliceLeft(box, box.stripsRight + 1) >= w)
  }
  const box = M.layout(1920, 1080, true)
  assert.deepStrictEqual([20, 960, 1900].map(x => M.offsetAt(box, x, 540, 1080)), [-1, 0, 1])
})

test("the filter reads names and labels", () => {
  const themes = M.parseIndex(JSON.stringify({ themes: [{ name: "tokyo-night" }, { name: "Osaka_jade" }, { name: "nord" }] }))
  assert.deepStrictEqual(themes.map(t => t.label), ["Tokyo Night", "Osaka Jade", "Nord"])
  assert.deepStrictEqual(M.matches(themes, "tokyo n"), [0])
  assert.deepStrictEqual(M.matches(themes, "TOKYO-N"), [0])
  assert.deepStrictEqual(M.matches(themes, "o"), [0, 1, 2])
  assert.deepStrictEqual(M.matches(themes, "zzz"), [])
})

test("a name that starts with the filter comes first", () => {
  const themes = M.parseIndex(JSON.stringify({ themes: [{ name: "fireplace-gruvbox" }, { name: "gruvbox" }, { name: "gruvbox-v2" }] }))
  const best = filter => M.bestMatch(themes, M.matches(themes, filter), filter)
  assert.strictEqual(best("gruv"), "gruvbox")
  assert.strictEqual(best("place"), "fireplace-gruvbox")
  assert.strictEqual(best("zzz"), "")
})

test("a background takes its label from the file and its colors from the theme", () => {
  assert.strictEqual(M.fileLabel("1-sake-canyon.webp"), "Sake Canyon")
  assert.strictEqual(M.fileLabel("0-omarchy-wordmark.jpg"), "Omarchy Wordmark")
  assert.strictEqual(M.fileLabel("1.jpg"), "1")
  assert.strictEqual(M.fileLabel("2-.jpg"), "2")
  const data = M.parseBackgrounds(JSON.stringify({
    theme: "tokyo-night", current: "2-b.png", palette: { bg: "#112233" }, items: [{ name: "1-a.png" }, { name: "2-b.png" }]
  }))
  assert.deepStrictEqual(data.items.map(i => [i.label, i.bg]), [["A", "#112233"], ["B", "#112233"]])
  assert.strictEqual(M.parseBackgrounds("{"), null)
  assert.strictEqual(M.parseBackgrounds("{}"), null)
})

test("a slice on the screen keeps the original it shows", () => {
  const item = (name, background, strip, hero) => ({ name, background, ready: { strip, hero, preview: strip } })
  const before = [item("a", "/a", false, false), item("b", "/b", true, true), item("c", "/c", false, false)]
  const next = [item("a", "/a", true, true), item("b", "/b", true, true), item("c", "/new", true, true), item("d", "/d", true, true)]
  assert.deepStrictEqual(M.keepShown(before, next).map(i => [i.ready.strip, i.ready.hero]),
    [[false, true], [true, true], [true, true], [true, true]])
})

test("a broken index gives no themes", () => {
  assert.deepStrictEqual(M.parseIndex(""), [])
  assert.deepStrictEqual(M.parseIndex("{"), [])
  assert.deepStrictEqual(M.parseIndex('{"themes":{}}'), [])
})

test("commitGeometry expands the selected slice to fullscreen cover and pushes neighbors off-screen", () => {
  for (const [w, h] of [[1920, 1080], [1620, 1080], [2580, 1080]]) {
    const box = M.layout(w, h, true)
    for (const aspect of [4 / 3, 16 / 10, 16 / 9, 21 / 9]) {
      const rest = M.commitGeometry(box, 0, 0, w, h, aspect, 0)
      assert.strictEqual(rest.start, M.sliceLeft(box, 0))
      assert.strictEqual(rest.span, M.sliceSpan(box, 0))

      const full = M.commitGeometry(box, 0, 0, w, h, aspect, 1)
      assert.ok(full.start + box.slant < 0, "top-left covers x=0")
      assert.ok(full.start + full.span - box.slant > w, "bottom-right covers x=w")
      assert.ok(full.picture.x <= 1e-9 && full.picture.x + full.picture.width >= w - 1e-9)
      assert.ok(full.picture.y <= 1e-9 && full.picture.y + full.picture.height >= h - 1e-9)
      assert.strictEqual(full.light, 1)

      const leftNeighbor = M.commitGeometry(box, -1, -1, w, h, aspect, 1)
      const rightNeighbor = M.commitGeometry(box, 1, 1, w, h, aspect, 1)
      assert.ok(leftNeighbor.start + leftNeighbor.span <= 0, "left neighbor pushed off-screen")
      assert.ok(rightNeighbor.start >= w, "right neighbor pushed off-screen")
    }
  }
})
