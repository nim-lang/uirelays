## layout_demo.nim -- Demonstrates the layout manager.
## Parses a NIF layout into named screen regions, draws them,
## highlights the region under the mouse, and resizes dynamically.
##
## Compile:
##   nim c examples/layout_demo.nim

import uirelays
import uirelays/layout
when defined(nimony):
  import std/syncio
  # GAP: Nimony's std/assertions has no `doAssert`.
  template doAssert(cond: bool; msg = "") =
    if not cond: quit msg
import std/tables

const LayoutSpec = """
(layout
  (toolbar (px 30))
  (cols
    (sidebar (px 200))
    (divider (px 4))
    (editor))
  (status (lines 1)))
"""

const
  bg       = color(30, 30, 46)
  panelBg  = color(49, 50, 68)
  hoverBg  = color(69, 71, 90)
  divColor = color(88, 91, 112)
  fg       = color(205, 214, 244)
  accent   = color(137, 180, 250)

proc main =
  let win = createWindow(900, 600)
  var width = win.width
  var height = win.height

  var fm = FontMetrics()
  let font = openFont("", win.scaled(16), fm)
  setWindowTitle("Layout Demo")

  let parsed = parseLayout(LayoutSpec)
  doAssert parsed.error.len == 0, parsed.error

  var running = true
  var mouseX, mouseY = 0
  var hovered = ""

  while running:
    var e = default Event
    while pollEvent(e):
      case e.kind
      of QuitEvent, WindowCloseEvent:
        running = false
      of WindowResizeEvent, WindowMetricsEvent:
        width = e.x
        height = e.y
      of MouseMoveEvent:
        mouseX = e.x
        mouseY = e.y
      of KeyDownEvent:
        if e.key == KeyEsc or (e.key == KeyQ and CtrlPressed in e.mods):
          running = false
      else: discard

    # `uiScale` is what makes the `(px 30)` and `(px 200)` above hold as many
    # pixels as they are worth on this display, exactly as `scaled` did for
    # the font size.
    let cells = parsed.resolve(width, height, fm.lineHeight,
                               uiScale = win.uiScale)

    # hit test
    let hit = cells.hitTest(mouseX, mouseY)
    hovered = hit.name

    # background
    fillRect(rect(0, 0, width, height), bg)

    # draw each cell
    for name, r in cells:
      let isHover = name == hovered
      let cellBg = if name == "divider": divColor
                   elif isHover: hoverBg
                   else: panelBg
      fillRect(r, cellBg)

      # label
      let label = if isHover:
                    name & " (" & $r.w & "x" & $r.h & ")"
                  else:
                    name
      let labelFg = if isHover: accent else: fg
      discard drawText(font, r.x + 8, r.y + 6, label, labelFg, cellBg)

    # outline separators between cells
    for name, r in cells:
      drawLine(r.x, r.y, r.x + r.w, r.y, divColor)

    refresh()
    sleep(16)

  closeFont(font)
  shutdown()

main()
