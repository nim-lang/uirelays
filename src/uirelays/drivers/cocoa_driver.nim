# Cocoa/AppKit backend driver for macOS.
# Sets all hooks from core/input and core/screen.
#
# Build:  nim c -d:cocoa app/nimedit.nim
# Requires macOS 10.15+ (Catalina). No external dependencies.

{.compile("cocoa_backend.m", "-fobjc-arc").}
{.passL: "-framework Cocoa -framework CoreText -framework CoreGraphics -framework QuartzCore".}

{.emit: """
typedef struct {
  int kind;
  int key;
  int mods;
  char text[4];
  int x, y;
  int xrel, yrel;
  int button;
  int buttons;
  int clicks;
} NEEvent;
""".}

import ../coords, ../input, ../screen, ../waitinterrupt

when defined(nimony):
  {.feature: "lenientnils".}
  {.feature: "assumeSync".}
  {.feature: "staticContracts".}

# Nim 2 / Nimony shims: `cstr`.
include ../private/compat

proc prepareSiwinSurface*(width, height: cint; scale: cdouble): cint
  {.importc: "cocoa_prepareSiwinSurface", cdecl.}
proc presentSiwinSurface*(pixels: pointer; width, height: cint): cint
  {.importc: "cocoa_presentSiwinSurface", cdecl.}
proc detachSiwinSurface*() {.importc: "cocoa_detachSurface", cdecl.}

# --- C bindings to cocoa_backend.m ---
# All procs use {.importc.} with explicit C names to avoid Nim's
# identifier normalisation colliding with the Nim wrapper procs.

type
  NEEvent {.importc, nodecl.} = object
    kind: cint
    key: cint
    mods: cint
    text: array[4, char]
    x, y: cint
    xrel, yrel: cint
    button: cint
    buttons: cint
    clicks: cint

# Event kinds (must match cocoa_backend.m)
const
  neNone = 0.cint
  neKeyDown = 1.cint
  neKeyUp = 2.cint
  neTextInput = 3.cint
  neMouseDown = 4.cint
  neMouseUp = 5.cint
  neMouseMove = 6.cint
  neMouseWheel = 7.cint
  neWindowResize = 8.cint
  neWindowClose = 9.cint
  neWindowFocusGained = 10.cint
  neWindowFocusLost = 11.cint
  neQuit = 12.cint

  neModShift = 1.cint
  neModCtrl = 2.cint
  neModAlt = 4.cint
  neModGui = 8.cint

proc cCreateWindow(w, h: cint; outW, outH, outScaleX, outScaleY: ptr cint)
  {.importc: "cocoa_createWindow", cdecl.}
proc cGetWindowLayout(outW, outH, outScaleX, outScaleY: ptr cint)
  {.importc: "cocoa_getWindowLayout", cdecl.}
proc cRefresh() {.importc: "cocoa_refresh", cdecl.}
proc cPollEvent(ev: ptr NEEvent): cint {.importc: "cocoa_pollEvent", cdecl.}
proc cWaitEvent(ev: ptr NEEvent; timeoutMs: cint): cint {.importc: "cocoa_waitEvent", cdecl.}
proc cPostWake() {.importc: "cocoa_postWake", cdecl, gcsafe.}

proc cOpenFont(path: cstring; size, bold, italic: cint;
               outAsc, outDesc, outLH: ptr cint): cint {.importc: "cocoa_openFont", cdecl.}
proc cCloseFont(handle: cint) {.importc: "cocoa_closeFont", cdecl.}
proc cGetFontMetrics(handle: cint; asc, desc, lh: ptr cint) {.importc: "cocoa_getFontMetrics", cdecl.}
proc cMeasureText(handle: cint; text: cstring;
                  outW, outH: ptr cint) {.importc: "cocoa_measureText", cdecl.}
proc cRenderText(handle: cint; text: cstring; w, h: cint;
                 r, g, b, a: cint; pixels: ptr uint32)
  {.importc: "cocoa_renderText", cdecl.}
proc cDrawText(handle: cint; x, y: cint; text: cstring;
               fgR, fgG, fgB, fgA: cint;
               bgR, bgG, bgB, bgA: cint;
               outW, outH: ptr cint) {.importc: "cocoa_drawText", cdecl.}

proc cFillRect(x, y, w, h: cint; r, g, b, a: cint) {.importc: "cocoa_fillRect", cdecl.}
proc cDrawLine(x1, y1, x2, y2: cint; r, g, b, a: cint) {.importc: "cocoa_drawLine", cdecl.}
proc cDrawPoint(x, y: cint; r, g, b, a: cint) {.importc: "cocoa_drawPoint", cdecl.}

proc cLoadImage(path: cstring): cint {.importc: "cocoa_loadImage", cdecl.}
proc cDrawImage(handle, srcX, srcY, srcW, srcH, dstX, dstY, dstW, dstH: cint)
  {.importc: "cocoa_drawImage", cdecl.}
proc cFreeImage(handle: cint) {.importc: "cocoa_freeImage", cdecl.}
proc cImageSize(handle: cint; outW, outH: ptr cint)
  {.importc: "cocoa_imageSize", cdecl.}
proc cBlitRGBA(pixels: pointer; w, h, dstX, dstY, dstW, dstH, format: cint): cint
  {.importc: "cocoa_blitRGBA", cdecl.}
proc cDrawRGBA(pixels: pointer; w, h, dstX, dstY, dstW, dstH, format: cint): cint
  {.importc: "cocoa_drawRGBA", cdecl.}

proc cSetClipRect(x, y, w, h: cint) {.importc: "cocoa_setClipRect", cdecl.}
proc cSaveState() {.importc: "cocoa_saveState", cdecl.}
proc cRestoreState() {.importc: "cocoa_restoreState", cdecl.}

proc cGetClipboardText(): cstring {.importc: "cocoa_getClipboardText", cdecl.}
proc cPutClipboardText(text: cstring) {.importc: "cocoa_putClipboardText", cdecl.}

proc cGetModState(): cint {.importc: "cocoa_getModState", cdecl.}
proc cGetTicks(): uint32 {.importc: "cocoa_getTicks", cdecl.}
proc cDelay(ms: uint32) {.importc: "cocoa_delay", cdecl.}

proc cSetCursor(kind: cint) {.importc: "cocoa_setCursor", cdecl.}
proc cSetWindowTitle(title: cstring) {.importc: "cocoa_setWindowTitle", cdecl.}
proc cStartTextInput() {.importc: "cocoa_startTextInput", cdecl.}
proc cShutdown() {.importc: "cocoa_shutdown", cdecl.}

# --- Relay implementations ---

proc cocoaCreateWindow(layout: var ScreenLayout; icon: pointer; iconLen: int) =
  var w, h, sx, sy = 0.cint
  cCreateWindow(layout.width.cint, layout.height.cint,
                addr w, addr h, addr sx, addr sy)
  layout.width = w
  layout.height = h
  layout.scaleX = sx
  layout.scaleY = sy
  # Cocoa coordinates are points and AppKit renders into a backing store of
  # `scale` pixels per point, so text is already crisp and physically right at
  # whatever size the app asked for: nothing for the app to enlarge.
  layout.uiScale = 100

proc cocoaGetWindowLayout(): ScreenLayout =
  var w, h, sx, sy = 0.cint
  cGetWindowLayout(addr w, addr h, addr sx, addr sy)
  ScreenLayout(width: w, height: h,
               scaleX: max(1, sx.int), scaleY: max(1, sy.int), uiScale: 100)

proc cocoaRefresh() = cRefresh()
proc cocoaSaveState() = cSaveState()
proc cocoaRestoreState() = cRestoreState()

proc cocoaSetClipRect(r: Rect) =
  cSetClipRect(r.x.cint, r.y.cint, r.w.cint, r.h.cint)

proc cocoaLoadImage(path: string): Image =
  var p = path
  let handle = cLoadImage(cstr(p))
  result = Image(handle)

proc cocoaDrawImage(img: Image; src, dst: Rect) =
  cDrawImage(img.int.cint,
             src.x.cint, src.y.cint, src.w.cint, src.h.cint,
             dst.x.cint, dst.y.cint, dst.w.cint, dst.h.cint)

proc cocoaFreeImage(img: Image) =
  ## The relay this driver was missing. The three image relays go together --
  ## a caller checks for all of them before it asks for any -- so a driver
  ## that loads and draws but cannot free was a driver that never got asked,
  ## and every picture on macOS came out as the caller's placeholder.
  cFreeImage(img.int.cint)

proc cocoaImageSize(img: Image): tuple[w, h: int] =
  var w, h = 0.cint
  cImageSize(img.int.cint, addr w, addr h)
  (w.int, h.int)

proc cocoaBlitRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                   dst: Rect; format: RGBAFormat): bool =
  if pixels == nil: return false
  cBlitRGBA(cast[pointer](pixels), w.cint, h.cint,
            dst.x.cint, dst.y.cint, dst.w.cint, dst.h.cint, format.ord.cint) != 0

proc cocoaDrawRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                   dst: Rect; format: RGBAFormat): bool =
  if pixels == nil: return false
  cDrawRGBA(cast[pointer](pixels), w.cint, h.cint,
            dst.x.cint, dst.y.cint, dst.w.cint, dst.h.cint, format.ord.cint) != 0

proc cocoaOpenFont(path: string; size: int; style: FontStyles;
                   metrics: var FontMetrics): Font =
  var asc, desc, lh = 0.cint
  var p = path
  let handle = cOpenFont(cstr(p), size.cint,
                         cint(FontStyle.bold in style),
                         cint(FontStyle.italics in style),
                         addr asc, addr desc, addr lh)
  if handle == 0: return Font(0)
  metrics.ascent = asc
  metrics.descent = desc
  metrics.lineHeight = lh
  result = Font(handle)

proc cocoaCloseFont(f: Font) =
  cCloseFont(f.int.cint)

proc cocoaMeasureText(f: Font; text: string): TextExtent =
  if text == "": return TextExtent()
  var w, h = 0.cint
  var t = text
  cMeasureText(f.int.cint, cstr(t), addr w, addr h)
  result = TextExtent(w: w, h: h)

proc cocoaDrawText(f: Font; x, y: int; text: string;
                   fg, bg: Color): TextExtent =
  if text == "": return TextExtent()
  var w, h = 0.cint
  var t = text
  cDrawText(f.int.cint, x.cint, y.cint, cstr(t),
            fg.r.cint, fg.g.cint, fg.b.cint, fg.a.cint,
            bg.r.cint, bg.g.cint, bg.b.cint, bg.a.cint,
            addr w, addr h)
  result = TextExtent(w: w, h: h)

proc cocoaRenderText(f: Font; text: string; fg: Color;
                     pixels: var seq[uint32]): TextExtent =
  pixels.setLen 0
  if text == "": return TextExtent()
  let size = cocoaMeasureText(f, text)
  if size.w <= 0 or size.h <= 0: return TextExtent()
  pixels.setLen max(size.w * size.h, 0)  # zeroed: transparent until drawn on
  var t = text
  if pixels.len <= 0: return TextExtent() # cannot happen: both are positive
  let data = addr pixels[0]
  cRenderText(f.int.cint, cstr(t), size.w.cint, size.h.cint,
              fg.r.cint, fg.g.cint, fg.b.cint, fg.a.cint, data)
  result = size

proc cocoaGetFontMetrics(f: Font): FontMetrics =
  var asc, desc, lh = 0.cint
  cGetFontMetrics(f.int.cint, addr asc, addr desc, addr lh)
  result = FontMetrics(ascent: asc, descent: desc, lineHeight: lh)

proc cocoaFillRect(r: Rect; color: Color) =
  cFillRect(r.x.cint, r.y.cint, r.w.cint, r.h.cint,
            color.r.cint, color.g.cint, color.b.cint, color.a.cint)

proc cocoaDrawLine(x1, y1, x2, y2: int; color: Color) =
  cDrawLine(x1.cint, y1.cint, x2.cint, y2.cint,
            color.r.cint, color.g.cint, color.b.cint, color.a.cint)

proc cocoaDrawPoint(x, y: int; color: Color) =
  cDrawPoint(x.cint, y.cint,
             color.r.cint, color.g.cint, color.b.cint, color.a.cint)

proc cocoaSetCursor(c: CursorKind) =
  cSetCursor(ord(c).cint)

proc cocoaSetWindowTitle(title: string) =
  var t = title
  cSetWindowTitle(cstr(t))

# --- Event translation ---

proc translateNEEvent(ne: NEEvent; e: var input.Event) =
  e = input.Event(kind: NoEvent)
  # Translate modifiers
  if (ne.mods and neModShift) != 0: e.mods.incl ShiftPressed
  if (ne.mods and neModCtrl) != 0: e.mods.incl CtrlPressed
  if (ne.mods and neModAlt) != 0: e.mods.incl AltPressed
  if (ne.mods and neModGui) != 0: e.mods.incl GuiPressed

  case ne.kind
  of neQuit:
    e.kind = QuitEvent
  of neWindowResize:
    # A resize is also how a move between a Retina and a non-Retina display
    # surfaces, so re-read the backing scale rather than trusting the last one.
    let layout = cocoaGetWindowLayout()
    e.kind = WindowMetricsEvent
    e.x = ne.x
    e.y = ne.y
    e.scaleX = layout.scaleX
    e.scaleY = layout.scaleY
    e.uiScale = layout.uiScale
  of neWindowClose:
    e.kind = WindowCloseEvent
  of neWindowFocusGained:
    e.kind = WindowFocusGainedEvent
  of neWindowFocusLost:
    e.kind = WindowFocusLostEvent
  of neKeyDown:
    e.kind = KeyDownEvent
    e.key = KeyCode(ne.key)
  of neKeyUp:
    e.kind = KeyUpEvent
    e.key = KeyCode(ne.key)
  of neTextInput:
    e.kind = TextInputEvent
    for i in 0..3:
      e.text[i] = ne.text[i]
  of neMouseDown:
    e.kind = MouseDownEvent
    e.x = ne.x
    e.y = ne.y
    e.clicks = ne.clicks
    case ne.button
    of 0: e.button = LeftButton
    of 1: e.button = RightButton
    of 2: e.button = MiddleButton
    else: e.button = LeftButton
  of neMouseUp:
    e.kind = MouseUpEvent
    e.x = ne.x
    e.y = ne.y
    case ne.button
    of 0: e.button = LeftButton
    of 1: e.button = RightButton
    of 2: e.button = MiddleButton
    else: e.button = LeftButton
  of neMouseMove:
    e.kind = MouseMoveEvent
    e.x = ne.x
    e.y = ne.y
  of neMouseWheel:
    e.kind = MouseWheelEvent
    e.x = ne.x
    e.y = ne.y
  else: discard

proc cocoaPollEvent(e: var input.Event; flags: set[InputFlag]): bool =
  var ne {.noinit.}: NEEvent
  if cPollEvent(addr ne) == 0:
    return false
  translateNEEvent(ne, e)
  result = true

proc cocoaWaitEvent(e: var input.Event; timeoutMs: int;
                    flags: set[InputFlag]): bool =
  var ne {.noinit.}: NEEvent
  # Do not pump the native event queue here when our own queue already has
  # events: doing so fills the queue with every intermediate mouse-move event
  # instead of letting AppKit coalesce them, causing input/hover lag.
  # ``cWaitEvent`` returns immediately when the queue is non-empty.
  if takeInterrupt(): return false
  if cWaitEvent(addr ne, timeoutMs.cint) == 0:
    discard takeInterrupt()  # woken by cocoa_postWake, or timed out
    return false
  translateNEEvent(ne, e)
  result = true

proc cocoaGetClipboardText(): string =
  let t = cGetClipboardText()
  if t != nil: result = $t
  else: result = ""

proc cocoaPutClipboardText(text: string) =
  var t = text
  cPutClipboardText(cstr(t))

proc cocoaInterruptWaitEvent() {.gcsafe.} =
  if raiseInterrupt(): cPostWake()

proc cocoaGetTicks(): int = cGetTicks().int
proc cocoaDelay(ms: int) = cDelay(ms.uint32)
proc cocoaShutdown() = cShutdown()

# --- Init ---

proc initCocoaDriver*() =
  windowRelays = WindowRelays(
    createWindow: cocoaCreateWindow, getWindowLayout: cocoaGetWindowLayout,
    refresh: cocoaRefresh,
    saveState: cocoaSaveState, restoreState: cocoaRestoreState,
    setClipRect: cocoaSetClipRect, setCursor: cocoaSetCursor,
    setWindowTitle: cocoaSetWindowTitle)
  fontRelays = FontRelays(
    openFont: cocoaOpenFont, closeFont: cocoaCloseFont,
    getFontMetrics: cocoaGetFontMetrics, measureText: cocoaMeasureText,
    drawText: cocoaDrawText, renderText: cocoaRenderText)
  drawRelays = DrawRelays(
    fillRect: cocoaFillRect, drawLine: cocoaDrawLine,
    drawPoint: cocoaDrawPoint,
    loadImage: cocoaLoadImage, freeImage: cocoaFreeImage,
    drawImage: cocoaDrawImage,
    imageSize: cocoaImageSize, blitRGBA: cocoaBlitRGBA, drawRGBA: cocoaDrawRGBA)
  inputRelays = InputRelays(
    pollEvent: cocoaPollEvent, waitEvent: cocoaWaitEvent,
    interruptWaitEvent: cocoaInterruptWaitEvent,
    getTicks: cocoaGetTicks, sleep: cocoaDelay,
    shutdown: cocoaShutdown)
  clipboardRelays = ClipboardRelays(
    getText: cocoaGetClipboardText, putText: cocoaPutClipboardText)
