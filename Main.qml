import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DeckModel.js" as Model

// Slant takes the place of omarchy.image-picker. It shows the themes and the
// backgrounds itself, and hands every other request to the built-in picker:
// the image menus of other commands.
Item {
  id: root

  // Injected by omarchy-shell.
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")

  readonly property string home: Quickshell.env("HOME")
  readonly property string cachePath: (Quickshell.env("XDG_CACHE_HOME") || home + "/.cache") + "/omarchy/slant"
  readonly property bool opened: deckOpen || (stock.item !== null && stock.item.opened === true)

  property bool deckOpen: false
  // The deck fades out for a moment after it closes, without the keyboard.
  property bool deckShown: false
  // Images stay for a short time after a close, so a quick reopen is instant.
  property bool warm: false
  // The kind of deck that opens as soon as its data is here.
  property string openPending: ""
  property var themes: []
  property var backgrounds: null

  // Set while `omarchy theme switcher` waits for an answer in a file.
  property string selectionFile: ""
  property string doneFile: ""

  property string pendingDelete: ""
  property string themeAfterDelete: ""
  property var pendingTransition: null

  // --------------------------------------------- requests from omarchy-shell

  function open(payload) {
    var args = {}
    try { args = JSON.parse(payload || "{}") || {} } catch (e) { args = {} }

    if (args.source === "themes") {
      openThemes("", "")
    } else if (args.source === "backgrounds") {
      openBackgrounds()
    } else if (args.themeDelete === true || args.themeDelete === "true") {
      openThemes(String(args.selectionFile || ""), String(args.doneFile || ""))
    } else {
      closeDeck()
      withStock(function(picker) { picker.open(payload) })
    }
  }

  function close() {
    closeDeck()
    if (stock.item) stock.item.close()
  }

  function preloadRows(rows, selected, showLabels, filterable) {
    withStock(function(picker) { picker.preloadRows(rows, selected, showLabels, filterable) })
  }

  function closeSelector(file) {
    if (file && file === doneFile) closeDeck()
    else if (stock.item) stock.item.closeSelector(file)
    else answer("", "", file)
  }

  // --------------------------------------------------------------- the deck

  function claim(kind, nextSelectionFile, nextDoneFile) {
    if (stock.item && stock.item.opened) stock.item.close()
    if (doneFile && doneFile !== nextDoneFile) answer("", "", doneFile)
    selectionFile = nextSelectionFile
    doneFile = nextDoneFile
    openPending = kind
  }

  function openThemes(nextSelectionFile, nextDoneFile) {
    claim("themes", nextSelectionFile, nextDoneFile)
    refresh()
    if (themes.length > 0) showDeck("themes", themes, currentTheme())
  }

  // The list takes about 50 ms. The deck waits for it, as a theme switch or
  // another command can change the backgrounds at any time.
  function openBackgrounds() {
    claim("backgrounds", "", "")
    if (!lister.running) lister.running = true
    else if (backgrounds && backgrounds.theme === currentTheme()) showBackgrounds()
    else lister.queued = true
  }

  function showBackgrounds() {
    if (backgrounds.items.length === 0) {
      closeDeck()
      Util.notify(Commons.I18n.t("theme.noBackground"), "", "low")
      return
    }
    showDeck("backgrounds", backgrounds.items, backgrounds.current)
  }

  function showDeck(kind, items, name) {
    openPending = ""
    if (deckOpen && deck.kind === kind) return
    pendingDelete = ""
    warmTimer.stop()
    warm = true
    deck.start(kind, items, name)
    if (deckOpen) return
    deckOpen = true
    deckShown = true
    flushPendingTransition()
    fadeOut.stop()
    commitAnim.stop()
    commitFadeOut.stop()
    deck.commit = 0
    deck.reveal = 0
    revealTimeout.restart()
    revealWhenReady()
  }

  function flushPendingTransition() {
    commitTransitionTimer.stop()
    var next = pendingTransition
    if (!next) return
    pendingTransition = null
    if (Commons.IpcRegistry) Commons.IpcRegistry.call("background", "transition", [next.hero, next.full])
  }

  function revealWhenReady() {
    if (!deckOpen || deck.reveal > 0 || fadeIn.running || !deck.primed) return
    revealTimeout.stop()
    fadeIn.restart()
  }

  // Close the deck. A caller that waits for a file gets an empty answer,
  // unless a choice went out before. When `committing` is true, expand the
  // selected wallpaper slice to fullscreen before dissolving onto the desktop.
  function closeDeck(committing) {
    openPending = ""
    if (doneFile) answer("", "", doneFile)
    selectionFile = ""
    doneFile = ""
    pendingDelete = ""
    if (!deckOpen) return
    deckOpen = false
    revealTimeout.stop()
    fadeIn.stop()
    warmTimer.restart()
    if (committing) {
      fadeOut.stop()
      commitFadeOut.stop()
      deck.reveal = 1
      commitAnim.restart()
    } else {
      flushPendingTransition()
      commitAnim.stop()
      commitFadeOut.stop()
      deck.commit = 0
      fadeOut.restart()
    }
  }

  function apply(item) {
    if (removal.running) return
    if (deck.kind === "backgrounds") {
      var targetPath = item.realPath || item.path
      var hasHero = !!(item.ready && item.ready.hero && item.hero)
      var hasBg = Commons.IpcRegistry && Commons.IpcRegistry.handlerFor("background") !== null
      var busyRes = Commons.IpcRegistry ? Commons.IpcRegistry.call("shell", "themeIntroBusy", []) : { ran: false }
      var curRes = Commons.IpcRegistry ? Commons.IpcRegistry.call("shell", "selectedBackground", []) : { ran: false }
      var currentBg = curRes.ran ? String(curRes.output || "").trim() : ""
      var canSmooth = !item.video && !item.hasIntro && hasHero && Style.duration(1) > 0
        && hasBg && !Util.isVideoPath(currentBg)
        && (!busyRes.ran || busyRes.output !== "pending")

      if (canSmooth) {
        var same = currentBg === targetPath
        if (!same) {
          Quickshell.execDetached(["ln", "-nsf", "--", targetPath, root.home + "/.local/state/omarchy/current/background"])
          // Mirror Background.qml's non-clearing transition stack: probe/warm
          // the fast hero first so oldFrame paints it ahead of the full-res
          // original decode, without ever calling setInstant (which clears base).
          Commons.IpcRegistry.call("background", "prepare", [item.hero])
          pendingTransition = { hero: item.hero, full: targetPath }
          commitTransitionTimer.restart()
        } else {
          commitTransitionTimer.stop()
          pendingTransition = null
        }
        closeDeck(true)
      } else {
        commitTransitionTimer.stop()
        pendingTransition = null
        var switched = false
        if (!item.hasIntro && Commons.IpcRegistry) {
          var res = Commons.IpcRegistry.call("shell", "switchBackground", [targetPath, ""])
          switched = res.ran && res.output === "ok"
        }
        if (!switched) {
          Util.execArgv(["omarchy-theme-bg-set", targetPath])
        }
        closeDeck(false)
      }
      return
    } else if (doneFile) {
      answer(item.name + ".theme", selectionFile, doneFile)
      doneFile = ""
    } else {
      Util.execArgv(["omarchy-theme-set", item.name])
    }
    closeDeck(false)
  }

  // The caller reads the choice as a file name without its extension.
  function answer(choice, choiceFile, file) {
    if (!file) return
    Quickshell.execDetached(["bash", "-c", '[[ -z $2 ]] || printf "%s\\n" "$1" >"$2"; : >"$3"', "bash", choice, choiceFile, file])
  }

  function currentTheme() {
    return String(themeName.text() || "").trim()
  }

  Timer {
    id: revealTimeout
    interval: 200
    onTriggered: {
      deck.prime()
      root.revealWhenReady()
    }
  }

  Timer {
    id: warmTimer
    interval: 30000
    onTriggered: root.warm = false
  }

  NumberAnimation {
    id: fadeIn
    target: deck
    property: "reveal"
    to: 1
    duration: Style.duration(220)
    easing.type: Easing.Bezier
    easing.bezierCurve: Style.easeOut
  }

  NumberAnimation {
    id: fadeOut
    target: deck
    property: "reveal"
    to: 0
    duration: Style.duration(110)
    easing.type: Easing.OutCubic
    onFinished: {
      root.deckShown = root.deckOpen
      if (!root.deckOpen) deck.commit = 0
    }
  }

  // Once hero's header has been probed by prepare(), hand off to
  // background.transition(hero, full) so oldFrame paints hero immediately
  // while base stays intact (zero black flash) and incomingFrame upgrades to
  // the full-resolution original behind it.
  Timer {
    id: commitTransitionTimer
    interval: 50
    repeat: false
    onTriggered: root.flushPendingTransition()
  }

  // Expand the chosen background slice to fullscreen while Background.qml
  // paints the cached hero copy into oldFrame without clearing base, then
  // dissolve seamlessly onto the desktop.
  NumberAnimation {
    id: commitAnim
    target: deck
    property: "commit"
    from: 0
    to: 1
    duration: Style.duration(2700)
    easing.type: Easing.InOutCubic
    onFinished: {
      root.flushPendingTransition()
      if (!root.deckOpen) commitFadeOut.restart()
    }
  }

  NumberAnimation {
    id: commitFadeOut
    target: deck
    property: "reveal"
    to: 0
    duration: Style.duration(450)
    easing.type: Easing.OutCubic
    onFinished: {
      root.deckShown = root.deckOpen
      if (!root.deckOpen) deck.commit = 0
    }
  }

  // ------------------------------------------------------------------- data

  // The index is on disk, so the first open needs no scan. Each open checks
  // it again behind the deck.
  function refresh() {
    if (indexer.running) indexer.queued = true
    else indexer.running = true
    if (!extraThemes.running) extraThemes.running = true
  }

  function loadIndex() {
    var next = Model.parseIndex(index.text())
    if (next.length === 0) return
    themes = next
    if (openPending === "themes") {
      showDeck("themes", themes, currentTheme())
    } else if (deckOpen && deck.kind === "themes") {
      if (Model.indexOfName(next, pendingDelete) === -1) pendingDelete = ""
      deck.replaceThemes(next, themeAfterDelete || (deck.selected ? deck.selected.name : currentTheme()))
    }
    themeAfterDelete = ""
  }

  function loadBackgrounds(line) {
    var next = Model.parseBackgrounds(line)
    if (!next) return
    backgrounds = next
    if (lister.queued) return
    if (openPending === "backgrounds") {
      showBackgrounds()
    } else if (deckOpen && deck.kind === "backgrounds" && next.items.length > 0) {
      deck.replaceThemes(next.items, deck.selected ? deck.selected.name : next.current)
    }
  }

  FileView {
    id: index
    path: root.cachePath + "/index.json"
    printErrors: false
    onLoaded: root.loadIndex()
  }

  FileView {
    id: themeName
    path: root.home + "/.local/state/omarchy/current/theme.name"
    watchChanges: true
    onFileChanged: {
      reload()
      prepareTimer.restart()
    }
  }

  readonly property string script: decodeURIComponent(Qt.resolvedUrl("themes.py").toString().replace(/^file:\/\//, ""))

  Process {
    id: lister
    property bool queued: false
    command: [root.script, root.omarchyPath, "--backgrounds"]
    stdout: SplitParser { onRead: line => root.loadBackgrounds(line) }
    onExited: {
      if (!queued) return
      queued = false
      running = true
    }
  }

  // Make the small copies soon after a theme switch, so they are ready when
  // the user opens the backgrounds.
  Process {
    id: prepare
    command: ["nice", "-n", "19", root.script, root.omarchyPath, "--backgrounds"]
  }

  Timer {
    id: prepareTimer
    interval: 3000
    onTriggered: prepare.running = true
  }

  Process {
    id: indexer
    property bool queued: false
    command: [root.script, root.omarchyPath]
    stdout: SplitParser {
      onRead: line => { if (line === "changed") index.reload() }
    }
    onExited: {
      if (!queued) return
      queued = false
      running = true
    }
  }

  // The themes that omarchy-theme-remove can delete: real folders of the user
  // that do not cover a built-in theme.
  Process {
    id: extraThemes
    command: ["bash", "-c", 'for path in "$1"/* "$1"/.[!.]*; do name=${path##*/}; [[ -d $path && ! -L $path && ! -e $2/themes/$name ]] && printf "%s\\n" "$name"; done; true', "bash", root.home + "/.config/omarchy/themes", root.omarchyPath]
    stdout: StdioCollector {
      onStreamFinished: deck.deletable = String(text || "").split("\n").filter(name => name !== "")
    }
  }

  Process {
    id: removal
    onExited: exitCode => {
      if (exitCode !== 0) root.themeAfterDelete = ""
      root.refresh()
    }
  }

  function confirmDelete() {
    var name = pendingDelete
    pendingDelete = ""
    if (!name || removal.running) return
    themeAfterDelete = deck.neighbour()
    removal.command = ["omarchy-theme-remove", name]
    removal.running = true
  }

  // The built-in picker prepares the boot intro of the theme under the cursor,
  // so the switch can play it. This one waits until the user stops on a theme.
  Process {
    id: intro
  }

  Timer {
    id: introTimer
    interval: 250
    running: root.deckOpen && deck.kind === "themes" && deck.restPlace === deck.target
    onTriggered: {
      if (!deck.selected || intro.running) return
      intro.command = ["omarchy-theme-bg-boot-intro", "--prepare-theme", deck.selected.name]
      intro.running = true
    }
  }

  // ------------------------------------------------------ the built-in picker

  property var stockCalls: []

  function withStock(call) {
    if (stock.item) call(stock.item)
    else stockCalls.push(call)
  }

  Loader {
    id: stock
    asynchronous: true
    source: root.omarchyPath ? Util.fileUrl(root.omarchyPath + "/shell/plugins/image-picker/ImagePicker.qml") : ""
    onLoaded: {
      item.omarchyPath = root.omarchyPath
      var calls = root.stockCalls
      root.stockCalls = []
      for (var i = 0; i < calls.length; i++) calls[i](item)
    }
  }

  Component.onCompleted: startup.start()

  // Leave the start of the shell to more urgent work.
  Timer {
    id: startup
    interval: 4000
    onTriggered: {
      root.refresh()
      prepareTimer.restart()
    }
  }

  // ------------------------------------------------------------------ window

  Region { id: emptyRegion }

  OverlayWindow {
    id: window
    shown: root.deckShown
    shownKeyboardFocus: root.deckOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: root.deckOpen ? null : emptyRegion
    WlrLayershell.namespace: "omarchy-slant"

    Item {
      anchors.fill: parent
      focus: true

      Keys.onPressed: event => {
        // Before the deck shows, only a way out works.
        if (!root.deckOpen) event.accepted = true
        else if (root.pendingDelete) event.accepted = confirm.handleKey(event)
        else if (deck.reveal === 0 && !fadeIn.running) {
          if (event.key === Qt.Key_Escape) root.closeDeck()
          event.accepted = true
        } else event.accepted = deck.handleKey(event)
      }

      Deck {
        id: deck
        anchors.fill: parent
        reveal: 0
        held: root.warm || root.deckOpen
        interactive: root.deckOpen && !root.pendingDelete
        onPrimedChanged: root.revealWhenReady()
        onApplied: item => root.apply(item)
        onCanceled: root.closeDeck()
        onDeleteRequested: name => {
          if (removal.running) return
          confirm.selectedIndex = 1
          root.pendingDelete = name
        }
      }

      ConfirmDialog {
        id: confirm
        anchors.fill: parent
        opened: root.pendingDelete !== ""
        message: Commons.I18n.t("imagePicker.deleteTheme").arg(Model.labelFor(root.pendingDelete))
        confirmText: Commons.I18n.t("common.delete")
        background: deck.bg
        foreground: deck.fg
        selectedText: deck.accent
        scrim: Util.alpha(deck.bg, 0.7)
        onCanceled: root.pendingDelete = ""
        onConfirmed: root.confirmDelete()
      }
    }
  }
}
