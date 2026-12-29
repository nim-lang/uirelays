# Platform-independent screen/drawing relays.
# Part of the core stdlib abstraction (plan.md).

import coords

when defined(nimony):
  {.feature: "assumeSync".}
  {.feature: "lenientnils".}
  {.feature: "staticContracts".}

type
  Color* = object
    r*, g*, b*, a*: uint8

  Font* = distinct int    ## opaque handle; 0 = invalid
  Image* = distinct int   ## opaque handle; 0 = invalid

  RGBAFormat* {.pure.} = enum
    rgbOpaque        ## 0x00RRGGBB; the top byte is ignored (legacy default).
    argbPremultiplied ## 0xAARRGGBB; RGB channels are multiplied by alpha.

  FontStyle* {.pure.} = enum
    bold, italics
  FontStyles* = set[FontStyle]
    ## What a font is asked to look like beyond its size. `{}` is the upright
    ## regular face every driver can produce; the rest are a wish. A family
    ## without a bold or an italic face -- and a driver that cannot ask for one
    ## -- draws the regular face instead, so styled text is at worst plain,
    ## never missing.

  TextExtent* = object
    w*, h*: int

  FontMetrics* = object
    ascent*, descent*, lineHeight*: int

  ScreenLayout* = object
    ## Everything here is integers on purpose: a display's scale is either a
    ## whole number of device pixels per coordinate unit, or -- for the 125%
    ## and 150% displays where that is not true -- a percentage, which is
    ## still an integer.
    width*, height*: int  ## window size, in the unit the driver draws in
    pitch*: int
    scaleX*, scaleY*: int ## device pixels the driver *already* puts per
                          ## coordinate unit, so `width * scaleX` is the
                          ## physical width. Purely informational: an app
                          ## must not scale its own drawing by this.
    uiScale*: int         ## percent an app should enlarge its fonts and
                          ## hardcoded pixel sizes by to keep them physically
                          ## the same on any display. 100 means the driver or
                          ## the platform already accounts for the display's
                          ## density; 200 means the app draws twice as large.
    fullScreen*: bool

  CursorKind* = enum
    curDefault, curArrow, curIbeam, curWait,
    curCrosshair, curHand, curSizeNS, curSizeWE

  WindowRelays* = object
    createWindow*: proc (layout: var ScreenLayout;
                         icon: pointer; iconLen: int) {.nimcall.}
      ## `icon` is a packed `_NET_WM_ICON` payload -- `iconLen` `uint32`s of
      ## (width, height, then ARGB pixels), or nil. Everything a window is
      ## given once and for its whole life is given here: its size, and the
      ## picture and the name a desktop knows it by. The name is not a
      ## parameter, because a driver can read it off the executable itself.
      ## Ignored by the backends that take their icon from a PE resource, from
      ## a bundle, or from an icon theme.
    getWindowLayout*: proc (): ScreenLayout {.nimcall.}
    refresh*: proc () {.nimcall.}
    saveState*: proc () {.nimcall.}
    restoreState*: proc () {.nimcall.}
    setClipRect*: proc (r: Rect) {.nimcall.}
    setCursor*: proc (c: CursorKind) {.nimcall.}
    setWindowTitle*: proc (title: string) {.nimcall.}
      ## What the window says it is *showing* -- a document name, typically,
      ## and it changes as often as that does. What it says it *is* is
      ## `WM_CLASS`, which `createWindow` sets and nothing changes.

  FontRelays* = object
    openFont*: proc (path: string; size: int; style: FontStyles;
                     metrics: var FontMetrics): Font {.nimcall.}
    openFontFace*: proc (path: string; faceIndex, size: int; style: FontStyles;
                         metrics: var FontMetrics): Font {.nimcall.}
      ## Optional exact collection-face selector. Zero is the first face;
      ## callers must not silently substitute another face when unavailable.
    closeFont*: proc (f: Font) {.nimcall.}
    getFontMetrics*: proc (f: Font): FontMetrics {.nimcall.}
    measureText*: proc (f: Font; text: string): TextExtent {.nimcall.}
    drawText*: proc (f: Font; x, y: int; text: string;
                     fg, bg: Color): TextExtent {.nimcall.}
    drawMeasuredText*: proc (f: Font; x, y: int; text: string;
                             fg, bg: Color; size: TextExtent) {.nimcall.}
      ## `drawText` for a caller that has measured the text already: the
      ## driver is handed the extent instead of walking the glyphs a second
      ## time to find how wide a background to fill. Optional, and a shortcut
      ## rather than a second way to draw -- a driver that leaves it nil is
      ## called through `drawText` and draws exactly what it drew before.
    renderText*: proc (f: Font; text: string; fg: Color;
                       pixels: var seq[uint32]): TextExtent {.nimcall.}
      ## `drawText` into a picture of its own instead of the window: the run,
      ## as the platform shapes and smooths it, in `fg` on transparency.
      ## `pixels` becomes `w` * `h` argbPremultiplied pixels, top to bottom,
      ## for a renderer that keeps text in textures -- a GPU one draws no
      ## other way, and the window it draws in is not one this driver made.
      ## Every driver here provides it, and works without a window of its own
      ## (X11 still needs a display). A driver that cannot leaves it nil, and
      ## `screen.renderText` then answers with a zero extent.

  DrawRelays* = object
    fillRect*: proc (r: Rect; color: Color) {.nimcall.}
    drawLine*: proc (x1, y1, x2, y2: int; color: Color) {.nimcall.}
    drawPoint*: proc (x, y: int; color: Color) {.nimcall.}
    loadImage*: proc (path: string): Image {.nimcall.}
    freeImage*: proc (img: Image) {.nimcall.}
    drawImage*: proc (img: Image; src, dst: Rect) {.nimcall.}
    imageSize*: proc (img: Image): tuple[w, h: int] {.nimcall.}
      ## The picture's own size, in its own pixels. `drawImage`'s `src` is a
      ## rectangle in exactly those, so without this a caller can crop but
      ## cannot say "all of it": it has no idea how big all of it is, and a
      ## whole image drawn as `rect(0, 0, dst.w, dst.h)` is the top-left
      ## corner of it, cropped to the shape of the hole it was going into.
      ## Optional, and `(0, 0)` when a driver leaves it nil -- a caller that
      ## wants the aspect ratio has to have another plan for that case.
    blitRGBA*: proc (pixels: ptr UncheckedArray[uint32]; w, h: int;
                     dst: Rect; format: RGBAFormat): bool {.nimcall.}
      ## Put `w` * `h` pixels at `dst`, top to bottom, in host byte order.
      ## rgbOpaque takes 0x00RRGGBB and ignores the top byte (legacy default).
      ## argbPremultiplied takes 0xAARRGGBB and composites source-over;
      ## each RGB channel is already multiplied by alpha.
      ## The caller retains the buffer and may reuse it after this returns.
      ##
      ## No scaling -- `w` and `h` are what lands, and `dst.w` and `dst.h`
      ## only clip. A caller with a picture of another size resizes it first,
      ## which is where it belongs: the caller knows whether this is a
      ## thumbnail or a print, and the surface would only ever nearest-
      ## neighbour it.
      ##
      ## This is the escape hatch for anything a driver has no relay for.
      ## An application that can produce pixels -- a picture decoder, a chart,
      ## a PDF page -- needs nothing of the driver but somewhere to put them,
      ## and gets the clip rectangle and the frame's dirty tracking for free
      ## by going through the driver rather than around it.
      ##
      ## `false` when the surface cannot take them at all: too odd a pixel
      ## format, or no window yet. It is not an error the caller can fix, so
      ## the answer is meant for choosing a fallback to draw instead, and it
      ## is the same answer every time for a given surface.

    drawRGBA*: proc (pixels: ptr UncheckedArray[uint32]; w, h: int;
                     dst: Rect; format: RGBAFormat): bool {.nimcall.}
      ## Draw the entire image into `dst` in driver
      ## coordinates. Unlike blitRGBA, source and destination sizes may differ.
      ## A Retina caller supplies two source pixels per point to match
      ## ScreenLayout.scaleX/scaleY without upscaling. Pixels are borrowed
      ## only until this callback returns. Optional.

func `==`*(a, b: Font): bool {.borrow.}
func `==`*(a, b: Image): bool {.borrow.}

var windowRelays* = WindowRelays(
  createWindow: proc (layout: var ScreenLayout;
                      icon: pointer; iconLen: int) = discard,
  getWindowLayout: proc (): ScreenLayout =
    ScreenLayout(scaleX: 1, scaleY: 1, uiScale: 100),
  refresh: proc () = discard,
  saveState: proc () = discard,
  restoreState: proc () = discard,
  setClipRect: proc (r: Rect) = discard,
  setCursor: proc (c: CursorKind) = discard,
  setWindowTitle: proc (title: string) = discard)

var fontRelays* = FontRelays(
  openFont: proc (path: string; size: int; style: FontStyles;
                  metrics: var FontMetrics): Font = Font(0),
  closeFont: proc (f: Font) = discard,
  getFontMetrics: proc (f: Font): FontMetrics = FontMetrics(),
  measureText: proc (f: Font; text: string): TextExtent = TextExtent(),
  drawText: proc (f: Font; x, y: int; text: string;
                  fg, bg: Color): TextExtent = TextExtent())

var drawRelays* = DrawRelays(
  fillRect: proc (r: Rect; color: Color) = discard,
  drawLine: proc (x1, y1, x2, y2: int; color: Color) = discard,
  drawPoint: proc (x, y: int; color: Color) = discard,
  loadImage: proc (path: string): Image = Image(0),
  freeImage: proc (img: Image) = discard,
  drawImage: proc (img: Image; src, dst: Rect) = discard)

const
  MaxWindowWidth* = -1
    ## Pass as `createWindow`'s width for "every bit of width the desktop
    ## gives a window". See `MaxWindowHeight`.
  MaxWindowHeight* = -1
    ## Pass as `createWindow`'s height for "every bit of height the desktop
    ## gives a window" -- the screen minus the menu bar, the Dock, the
    ## taskbar, whatever the platform reserves.
    ##
    ## This is not `fullScreen`: the window keeps its title bar and its place
    ## among the other windows, and on macOS it does not move to a Space of
    ## its own. Either dimension can be given on its own, so a window can
    ## span the full width at a fixed height.

# Convenience wrappers
proc createWindow*(requestedW, requestedH: int; fullScreen = false;
                   icon: openArray[uint32] = []): ScreenLayout =
  ## The defaults are what a driver that knows nothing about display density
  ## reports, so a driver only has to write back what it actually knows.
  ##
  ## `MaxWindowWidth` / `MaxWindowHeight` ask for as much space as a window
  ## may have. The layout that comes back always holds the real size in
  ## pixels -- the sentinel never survives the call, so the rest of an app
  ## never has to know about it.
  ##
  ## `icon` is the taskbar and title-bar bitmap, in the layout X11 asks for:
  ## one or more images, each `width`, `height`, then `width*height` pixels as
  ## `0xAARRGGBB`. It belongs here rather than in a call of its own because it
  ## is wanted before the window is on screen -- a window that is mapped first
  ## and given its icon afterwards shows the desktop's placeholder in between.
  ##
  ## Who the window *belongs to* is not passed in and cannot be: it is the name
  ## of the executable, which the driver reads for itself and puts in
  ## `WM_CLASS`. That is what a `.desktop` file's `StartupWMClass` matches, and
  ## matching it is the other way an icon reaches the taskbar -- through the
  ## entry's `Icon=` and the icon theme. `icon` is for the window itself, and
  ## for the desktops and the moments where no entry is installed to look up.
  result = ScreenLayout(width: requestedW, height: requestedH,
                        scaleX: 1, scaleY: 1, uiScale: 100,
                        fullScreen: fullScreen)
  windowRelays.createWindow(result,
    if icon.len > 0: cast[pointer](unsafeAddr icon[0]) else: nil, icon.len)

proc getWindowLayout*(): ScreenLayout =
  ## The current size and scale. Worth re-reading after the window moved to
  ## another monitor; `WindowMetricsEvent` reports the same numbers.
  windowRelays.getWindowLayout()

proc scaled*(layout: ScreenLayout; value: int): int =
  ## Enlarge a hardcoded font size or pixel dimension for this display.
  ## Integer arithmetic throughout, so 125% and 150% displays stay exact.
  value * layout.uiScale div 100

proc refresh*() = windowRelays.refresh()
proc saveState*() = windowRelays.saveState()
proc restoreState*() = windowRelays.restoreState()
proc setClipRect*(r: Rect) = windowRelays.setClipRect(r)
proc setCursor*(c: CursorKind) = windowRelays.setCursor(c)
proc setWindowTitle*(title: string) = windowRelays.setWindowTitle(title)

type
  StyledSlot = object
    ## What `styledFont` needs to open a bold or italic version of a font that
    ## is already open: the very arguments it was opened with.
    base: Font
    path: string
    size: int
    variants: array[3, Font]  ## {bold}, {italics}, {bold, italics}

var openedFonts: seq[StyledSlot]
  ## Only the upright fonts an app opened itself; the variants hang off them
  ## and are closed with them, so an app never has to know they exist.

proc variantIndex(style: FontStyles): range[0..2] {.inline.} =
  ## `{bold}` -> 0, `{italics}` -> 1, `{bold, italics}` -> 2.
  ## Not for `{}`, which has no variant.
  if FontStyle.bold notin style: 1
  elif FontStyle.italics in style: 2
  else: 0

proc openedIndex(f: Font): int =
  ## Where `f` is in `openedFonts`, or -1.
  for i in 0 ..< openedFonts.len:
    if openedFonts[i].base == f: return i
  result = -1

proc openFont*(path: string; size: int; metrics: var FontMetrics;
               style: FontStyles = {}): Font =
  ## `path` is a font file, or "" for the platform's monospaced default.
  ## A styled font asked for here is opened outright; `styledFont` is the way
  ## to get one from a font that is already open.
  result = fontRelays.openFont(path, size, style, metrics)
  if result.int != 0 and style == {}:
    openedFonts.add StyledSlot(base: result, path: path, size: size)

proc styledFont*(f: Font; style: FontStyles): Font =
  ## The same font in bold, in italics, or in both -- opened the first time it
  ## is asked for and closed together with `f`, so this can sit in a drawing
  ## loop.
  ##
  ## Hands back `f` itself when there is nothing to do: the plain style, a font
  ## this module never saw opened, or a face the driver could not produce. The
  ## worst case is text drawn upright, never text not drawn at all.
  if style == {} or f.int == 0: return f
  let k = variantIndex(style)
  let i = openedIndex(f)
  if i < 0 or i >= openedFonts.len: return f
  result = openedFonts[i].variants[k]
  if result.int == 0:
    let path = openedFonts[i].path
    let size = openedFonts[i].size
    var metrics = FontMetrics()
    result = fontRelays.openFont(path, size, style, metrics)
    # A failure is remembered as `f`, or every frame would try again.
    if result.int == 0: result = f
    # Checked again: the prover cannot know that the relay left the list alone.
    if i < openedFonts.len: openedFonts[i].variants[k] = result

proc closeFont*(f: Font) =
  let i = openedIndex(f)
  if i >= 0 and i < openedFonts.len:
    let variants = openedFonts[i].variants
    openedFonts.del i
    for v in variants:
      # `v == f` is the remembered failure above, closed once, below.
      if v.int != 0 and v != f: fontRelays.closeFont(v)
  fontRelays.closeFont(f)

proc getFontMetrics*(f: Font): FontMetrics = fontRelays.getFontMetrics(f)
proc fontLineSkip*(f: Font): int = fontRelays.getFontMetrics(f).lineHeight
proc measureText*(f: Font; text: string): TextExtent =
  fontRelays.measureText(f, text)
proc drawText*(f: Font; x, y: int; text: string; fg, bg: Color;
               known = TextExtent()): TextExtent =
  ## `known` is what `measureText` answered for this very text in this very
  ## font. A caller that has asked already -- an editor has, to know where the
  ## run it is drawing ends -- passes it on, and the driver draws without
  ## measuring. It is a shortcut and not an instruction: a driver that does
  ## not offer one measures as it always did, so a wrong `known` is a wrong
  ## background on some platforms and nothing at all on others. Pass what
  ## `measureText` said or pass nothing.
  if known.w > 0 and fontRelays.drawMeasuredText != nil:
    fontRelays.drawMeasuredText(f, x, y, text, fg, bg, known)
    result = known
  else:
    result = fontRelays.drawText(f, x, y, text, fg, bg)

proc renderText*(f: Font; text: string; fg: Color;
                 pixels: var seq[uint32]): TextExtent =
  ## See `FontRelays.renderText`. A zero extent and no pixels when the driver
  ## has no such relay.
  if fontRelays.renderText != nil:
    result = fontRelays.renderText(f, text, fg, pixels)
  else:
    result = TextExtent()
    pixels.setLen 0

proc fillRect*(r: Rect; color: Color) = drawRelays.fillRect(r, color)
proc drawFrame*(r: Rect; color: Color; width = 1) =
  ## An outline `width` pixels thick, drawn just inside `r`. Four `fillRect`s,
  ## so it needs nothing of a driver that `fillRect` does not already need.
  if r.w <= 0 or r.h <= 0 or width <= 0: return
  let w = min(width, min(r.w, r.h))
  fillRect(rect(r.x, r.y, r.w, w), color)
  fillRect(rect(r.x, r.y + r.h - w, r.w, w), color)
  fillRect(rect(r.x, r.y, w, r.h), color)
  fillRect(rect(r.x + r.w - w, r.y, w, r.h), color)
proc drawLine*(x1, y1, x2, y2: int; color: Color) =
  drawRelays.drawLine(x1, y1, x2, y2, color)
proc drawPoint*(x, y: int; color: Color) = drawRelays.drawPoint(x, y, color)
proc loadImage*(path: string): Image = drawRelays.loadImage(path)
proc freeImage*(img: Image) = drawRelays.freeImage(img)
proc drawImage*(img: Image; src, dst: Rect) = drawRelays.drawImage(img, src, dst)
proc imageSize*(img: Image): tuple[w, h: int] =
  ## `(0, 0)` from a driver that does not offer it. See the relay.
  if drawRelays.imageSize != nil: drawRelays.imageSize(img)
  else: (0, 0)
proc blitRGBA*(pixels: ptr UncheckedArray[uint32]; w, h: int; dst: Rect;
               format = RGBAFormat.rgbOpaque): bool =
  ## `false` from a driver that does not offer it, which is the same answer
  ## it gives for a surface that cannot take the pixels: either way the
  ## caller draws something else. See the relay.
  if pixels == nil or w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0 or
      w > int32.high div 4 or h > int32.high or w > int.high div 4 div h or
      dst.w > int32.high div 4 or dst.h > int32.high or
      dst.w > int.high div 4 div dst.h:
    return false
  if drawRelays.blitRGBA != nil: drawRelays.blitRGBA(pixels, w, h, dst, format)
  else: false

proc drawRGBA*(pixels: ptr UncheckedArray[uint32]; w, h: int; dst: Rect;
               format = RGBAFormat.rgbOpaque): bool =
  ## Draw a full-resolution image into a logical destination rectangle.
  ## Falls back to blitRGBA only when source and destination sizes match.
  ## False means the driver cannot draw the requested image.
  if pixels == nil or w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0 or
      w > int32.high div 4 or h > int32.high or w > int.high div 4 div h or
      dst.w > int32.high div 4 or dst.h > int32.high or
      dst.w > int.high div 4 div dst.h:
    return false
  if drawRelays.drawRGBA != nil:
    drawRelays.drawRGBA(pixels, w, h, dst, format)
  elif w == dst.w and h == dst.h:
    blitRGBA(pixels, w, h, dst, format)
  else:
    false

# Color constructors
proc color*(r, g, b: uint8; a: uint8 = 255): Color =
  Color(r: r, g: g, b: b, a: a)
