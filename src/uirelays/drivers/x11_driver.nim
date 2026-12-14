# X11 + Xft backend driver. Sets all hooks from core/input and core/screen.
# Uses Xlib for windowing/events, Xft for antialiased font rendering.
# Double-buffered via X Pixmap.

import ../coords, ../input, ../screen, ../waitinterrupt
from ../pixelutils import resizedRGBA
import std/[strutils, os]
when defined(nimony):
  {.feature: "lenientnils".}
  {.feature: "assumeSync".}
  import std/syncio  # for `quit`

# All X11/Xft entry points below are loaded at runtime via the `dynlib`
# pragma (dlopen of libX11.so / libXft.so), so no link-time `-lX11 -lXft`
# is required and the dev packages need not be installed to build.

# ---- Cross-compiler helpers ----
# Nimony needs `toCString` for runtime string -> cstring; Nim uses the
# `cstring` converter.

proc cstr(s: var string): cstring =
  when defined(nimony): toCString(s)
  else: s.cstring

# GAP: Nimony's system has no `cpuEndian`; it marks big-endian targets with
# `defined(bigEndian)`.
when defined(nimony):
  const HostIsLittleEndian = not defined(bigEndian)
else:
  const HostIsLittleEndian = cpuEndian == littleEndian

# ---- POSIX timing (libc; works under Nim and Nimony) ----

type
  ClockId {.importc: "clockid_t", header: "<time.h>".} = distinct cint
  Timespec {.importc: "struct timespec", header: "<time.h>".} = object
    tv_sec: clong
    tv_nsec: clong

proc c_setlocale(category: cint; locale: cstring): cstring
  {.importc: "setlocale", header: "<locale.h>".}
var LC_CTYPE {.importc: "LC_CTYPE", header: "<locale.h>".}: cint

proc clock_gettime(clk: ClockId; tp: var Timespec): cint
  {.importc, header: "<time.h>".}
proc nanosleep(req: var Timespec; rem: var Timespec): cint
  {.importc, header: "<time.h>".}

# ---- POSIX environment (libc) ----
# Read and unread directly rather than through `std/os`, which the second
# compiler this file is built with does not have all of.

proc c_getenv(name: cstring): cstring
  {.importc: "getenv", header: "<stdlib.h>".}
proc c_unsetenv(name: cstring): cint
  {.importc: "unsetenv", header: "<stdlib.h>".}

proc sleepMs(ms: int) =
  var req = Timespec(tv_sec: clong(ms div 1000),
                     tv_nsec: clong((ms mod 1000) * 1_000_000))
  var rem = Timespec(tv_sec: 0, tv_nsec: 0)
  discard nanosleep(req, rem)

# ---- X11 type definitions ----

const
  libX11 = "libX11.so(|.6)"
  libXft = "libXft.so(|.2)"

type
  XID = culong
  Atom = culong
  XTime = culong
  XKeySym = culong
  XBool = cint
  XStatus = cint

  XRectangle {.pure.} = object
    x, y: cshort
    width, height: cushort

  XClassHint {.pure.} = object
    res_name: cstring
    res_class: cstring

  XColor {.pure, used.} = object
    pixel: culong
    red, green, blue: cushort
    flags: uint8
    pad: uint8

  # ---- Event types ----

  XAnyEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID

  XKeyEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    root: XID
    subwindow: XID
    time: XTime
    x, y: cint
    x_root, y_root: cint
    state: cuint
    keycode: cuint
    same_screen: XBool

  XButtonEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    root: XID
    subwindow: XID
    time: XTime
    x, y: cint
    x_root, y_root: cint
    state: cuint
    button: cuint
    same_screen: XBool

  XMotionEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    root: XID
    subwindow: XID
    time: XTime
    x, y: cint
    x_root, y_root: cint
    state: cuint
    is_hint: uint8
    same_screen: XBool

  XConfigureEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    event: XID
    window: XID
    x, y: cint
    width, height: cint
    border_width: cint
    above: XID
    override_redirect: XBool

  XExposeEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    x, y: cint
    width, height: cint
    count: cint

  XClientMessageEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    message_type: Atom
    format: cint
    data: array[5, clong]

  XFocusChangeEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    window: XID
    mode: cint
    detail: cint

  XSelectionRequestEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    owner: XID
    requestor: XID
    selection: Atom
    target: Atom
    property: Atom
    time: XTime

  XSelectionEvent {.pure.} = object
    theType: cint
    serial: culong
    send_event: XBool
    display: pointer
    requestor: XID
    selection: Atom
    target: Atom
    property: Atom
    time: XTime

  XEvent {.union.} = object
    theType: cint
    xany: XAnyEvent
    xkey: XKeyEvent
    xbutton: XButtonEvent
    xmotion: XMotionEvent
    xconfigure: XConfigureEvent
    xexpose: XExposeEvent
    xclient: XClientMessageEvent
    xfocus: XFocusChangeEvent
    xselection: XSelectionEvent
    xselectionrequest: XSelectionRequestEvent
    pad: array[24, clong]  # XEvent is 192 bytes on 64-bit

  # ---- Xft types ----

  XRenderColor {.pure.} = object
    red, green, blue, alpha: cushort

  XftColor {.pure.} = object
    pixel: culong
    color: XRenderColor

  XftFont {.pure.} = object
    ascent: cint
    descent: cint
    height: cint
    max_advance_width: cint
    charset: pointer
    pattern: pointer

  XGlyphInfo {.pure.} = object
    width, height: cushort
    x, y: cshort
    xOff, yOff: cshort

# ---- X11 constants ----

const
  None = 0.XID
  CurrentTime = 0.XTime
  XA_ATOM = 4.Atom
  XA_STRING = 31.Atom
  XA_CARDINAL = 6.Atom
  PropModeReplace = 0.cint

  # Event types
  KeyPress = 2.cint
  KeyRelease = 3.cint
  ButtonPress = 4.cint
  ButtonRelease = 5.cint
  MotionNotify = 6.cint
  FocusIn = 9.cint
  FocusOut = 10.cint
  Expose = 12.cint
  ConfigureNotify = 22.cint
  SelectionNotify = 31.cint
  SelectionRequest = 30.cint
  ClientMessage = 33.cint

  # Event masks
  ExposureMask = 1 shl 15
  KeyPressMask = 1 shl 0
  KeyReleaseMask = 1 shl 1
  ButtonPressMask = 1 shl 2
  ButtonReleaseMask = 1 shl 3
  PointerMotionMask = 1 shl 6
  StructureNotifyMask = 1 shl 17
  SubstructureNotifyMask = 1 shl 19
  SubstructureRedirectMask = 1 shl 20
  FocusChangeMask = 1 shl 21
  PropertyChangeMask = 1 shl 22

  # Modifier masks
  ShiftMask = 1'u32
  ControlMask = 4'u32
  Mod1Mask = 8'u32   # Alt
  Mod4Mask = 64'u32  # Super/GUI

  # Mouse buttons
  Button1 = 1'u32
  Button2 = 2'u32
  Button3 = 3'u32
  Button4 = 4'u32  # scroll up
  Button5 = 5'u32  # scroll down
  Button1Mask {.used.} = 1'u32 shl 8
  Button2Mask {.used.} = 1'u32 shl 9
  Button3Mask {.used.} = 1'u32 shl 10

  # Cursor shapes
  XC_left_ptr = 68'u32
  XC_xterm = 152'u32
  XC_watch = 150'u32
  XC_crosshair = 34'u32
  XC_hand2 = 60'u32
  XC_sb_v_double_arrow = 116'u32
  XC_sb_h_double_arrow = 108'u32

  # KeySyms
  XK_a = 0x61'u
  XK_z = 0x7a'u
  XK_CapitalA = 0x41'u
  XK_CapitalZ = 0x5a'u
  XK_0 = 0x30'u
  XK_9 = 0x39'u
  XK_F1 = 0xffbe'u
  XK_F12 = 0xffc9'u
  XK_Return = 0xff0d'u
  XK_space = 0x20'u
  XK_Escape = 0xff1b'u
  XK_Tab = 0xff09'u
  XK_ISO_Left_Tab = 0xfe20'u
  XK_BackSpace = 0xff08'u
  XK_Delete = 0xffff'u
  XK_Insert = 0xff63'u
  XK_Left = 0xff51'u
  XK_Up = 0xff52'u
  XK_Right = 0xff53'u
  XK_Down = 0xff54'u
  XK_Page_Up = 0xff55'u
  XK_Page_Down = 0xff56'u
  XK_Home = 0xff50'u
  XK_End = 0xff57'u
  XK_Caps_Lock = 0xffe5'u
  XK_plus = 0x2b'u
  XK_comma = 0x2c'u
  XK_period = 0x2e'u
  XK_minus = 0x2d'u
  XK_equal = 0x3d'u
  XK_slash = 0x2f'u

  # Input method
  XIMPreeditNothing = 0x0008
  XIMStatusNothing = 0x0400
  XBufferOverflow = -1.cint
  XLookupChars = 2.cint
  XLookupKeySymVal = 3.cint
  XLookupBoth = 4.cint

# ---- POSIX select for timeout waiting ----

proc ConnectionNumber(dpy: pointer): cint
  {.cdecl, dynlib: libX11, importc: "XConnectionNumber".}

type
  XFdSet {.importc: "fd_set", header: "<sys/select.h>".} = object
  XTimeval {.importc: "struct timeval", header: "<sys/time.h>".} = object
    tv_sec {.importc.}: clong
    tv_usec {.importc.}: clong

proc xFdZero(s: ptr XFdSet)
  {.importc: "FD_ZERO", header: "<sys/select.h>".}
proc xFdSet(fd: cint; s: ptr XFdSet)
  {.importc: "FD_SET", header: "<sys/select.h>".}
proc xSelect(nfds: cint; readfds, writefds, exceptfds: ptr XFdSet;
             timeout: ptr XTimeval): cint
  {.importc: "select", header: "<sys/select.h>".}

# ---- Self-pipe for interruptWaitEvent ----
# Its read end sits in the select() set next to the X connection, so a byte
# written from any thread ends the wait. Xlib itself is never touched off the
# UI thread. The pipe is never closed: a late writer must not hit a reused fd.

proc c_pipe(fds: ptr cint): cint {.importc: "pipe", header: "<unistd.h>".}
proc c_read(fd: cint; buf: pointer; n: csize_t): int
  {.importc: "read", header: "<unistd.h>".}
proc c_write(fd: cint; buf: pointer; n: csize_t): int
  {.importc: "write", header: "<unistd.h>".}
proc c_fcntl(fd, cmd, arg: cint): cint
  {.importc: "fcntl", header: "<fcntl.h>".}
var F_SETFL {.importc: "F_SETFL", header: "<fcntl.h>".}: cint
var F_SETFD {.importc: "F_SETFD", header: "<fcntl.h>".}: cint
var O_NONBLOCK {.importc: "O_NONBLOCK", header: "<fcntl.h>".}: cint
var FD_CLOEXEC {.importc: "FD_CLOEXEC", header: "<fcntl.h>".}: cint

var gWakeRead: cint = -1
var gWakeWrite: cint = -1

proc openWakePipe() =
  if gWakeRead >= 0: return
  var fds = [cint(-1), cint(-1)]
  if c_pipe(addr fds[0]) != 0: return
  for fd in fds:
    discard c_fcntl(fd, F_SETFL, O_NONBLOCK)
    discard c_fcntl(fd, F_SETFD, FD_CLOEXEC)
  gWakeRead = fds[0]
  gWakeWrite = fds[1]

proc drainWakePipe() =
  if gWakeRead < 0: return
  var buf {.noinit.}: array[64, char]
  while c_read(gWakeRead, addr buf[0], csize_t(buf.len)) > 0: discard

# ---- X11 function imports ----

proc XOpenDisplay(name: cstring): pointer
  {.cdecl, dynlib: libX11, importc.}
proc XResourceManagerString(dpy: pointer): cstring
  {.cdecl, dynlib: libX11, importc.}
proc XDefaultScreen(dpy: pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XDisplayWidth(dpy: pointer; screen: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XDisplayHeight(dpy: pointer; screen: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XRootWindow(dpy: pointer; screen: cint): XID
  {.cdecl, dynlib: libX11, importc.}
proc XDefaultVisual(dpy: pointer; screen: cint): pointer
  {.cdecl, dynlib: libX11, importc.}
proc XDefaultColormap(dpy: pointer; screen: cint): XID
  {.cdecl, dynlib: libX11, importc.}
proc XDefaultDepth(dpy: pointer; screen: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XBlackPixel(dpy: pointer; screen: cint): culong
  {.cdecl, dynlib: libX11, importc.}
proc XWhitePixel(dpy: pointer; screen: cint): culong
  {.cdecl, dynlib: libX11, importc, used.}
proc XCreateSimpleWindow(dpy: pointer; parent: XID;
  x, y: cint; w, h, border: cuint; borderColor, bgColor: culong): XID
  {.cdecl, dynlib: libX11, importc.}
proc XMapWindow(dpy: pointer; w: XID): cint
  {.cdecl, dynlib: libX11, importc.}
proc XDestroyWindow(dpy: pointer; w: XID): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSelectInput(dpy: pointer; w: XID; mask: clong): cint
  {.cdecl, dynlib: libX11, importc.}
proc XCreatePixmap(dpy: pointer; d: XID; w, h, depth: cuint): XID
  {.cdecl, dynlib: libX11, importc.}
proc XFreePixmap(dpy: pointer; p: XID): cint
  {.cdecl, dynlib: libX11, importc.}
proc XCreateGC(dpy: pointer; d: XID; mask: culong; values: pointer): pointer
  {.cdecl, dynlib: libX11, importc.}
proc XFreeGC(dpy: pointer; gc: pointer): cint
  {.cdecl, dynlib: libX11, importc, used.}
proc XSetForeground(dpy: pointer; gc: pointer; pixel: culong): cint
  {.cdecl, dynlib: libX11, importc.}
proc XFillRectangle(dpy: pointer; d: XID; gc: pointer;
  x, y: cint; w, h: cuint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XDrawLine(dpy: pointer; d: XID; gc: pointer;
  x1, y1, x2, y2: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XDrawPoint(dpy: pointer; d: XID; gc: pointer; x, y: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XCopyArea(dpy: pointer; src, dst: XID; gc: pointer;
  srcX, srcY: cint; w, h: cuint; dstX, dstY: cint): cint
  {.cdecl, dynlib: libX11, importc.}

type
  XImageObj = object
    ## The front of Xlib's `XImage`, which is longer than this. Only a prefix
    ## is declared because only a prefix is touched, and a prefix of a C
    ## struct is at the same offsets as the whole of it. Nothing here is ever
    ## allocated on this side -- `XCreateImage` makes it and the fields are
    ## read back through the pointer it returns.
    width, height: cint
    xoffset: cint
    format: cint
    data: pointer
    byteOrder: cint         ## LSBFirst / MSBFirst, the *server's*
    bitmapUnit: cint
    bitmapBitOrder: cint
    bitmapPad: cint
    depth: cint
    bytesPerLine: cint
    bitsPerPixel: cint      ## 32 for the depth-24 visual nearly everything
                            ## has; the one field worth asking about
    redMask, greenMask, blueMask: culong

const
  ZPixmap = 2
  LSBFirst = 0
  MSBFirst = 1

proc XCreateImage(dpy: pointer; visual: pointer; depth: cuint; format: cint;
  offset: cint; data: pointer; w, h: cuint;
  bitmapPad, bytesPerLine: cint): ptr XImageObj
  {.cdecl, dynlib: libX11, importc.}
proc XGetImage(dpy: pointer; d: XID; x, y: cint; w, h: cuint;
  planeMask: culong; format: cint): ptr XImageObj
  {.cdecl, dynlib: libX11, importc.}
proc XPutImage(dpy: pointer; d: XID; gc: pointer; image: ptr XImageObj;
  srcX, srcY: cint; dstX, dstY: cint; w, h: cuint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSetClipRectangles(dpy: pointer; gc: pointer;
  x, y: cint; rects: ptr XRectangle; n, ordering: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSetClipMask(dpy: pointer; gc: pointer; pixmap: XID): cint
  {.cdecl, dynlib: libX11, importc.}
proc XNextEvent(dpy: pointer; ev: ptr XEvent): cint
  {.cdecl, dynlib: libX11, importc.}
proc XPeekEvent(dpy: pointer; ev: ptr XEvent): cint
  {.cdecl, dynlib: libX11, importc.}
proc XkbSetDetectableAutoRepeat(dpy: pointer; detectable: XBool;
                                supported: ptr XBool): XBool
  {.cdecl, dynlib: libX11, importc.}
proc XPending(dpy: pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XFlush(dpy: pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XStoreName(dpy: pointer; w: XID; name: cstring): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSetClassHint(dpy: pointer; w: XID; class_hints: ptr XClassHint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XInternAtom(dpy: pointer; name: cstring; onlyIfExists: XBool): Atom
  {.cdecl, dynlib: libX11, importc.}
proc XSetWMProtocols(dpy: pointer; w: XID; protocols: ptr Atom; count: cint): XStatus
  {.cdecl, dynlib: libX11, importc.}
proc XCreateFontCursor(dpy: pointer; shape: cuint): XID
  {.cdecl, dynlib: libX11, importc.}
proc XDefineCursor(dpy: pointer; w: XID; cursor: XID): cint
  {.cdecl, dynlib: libX11, importc.}
proc XLookupString(ev: ptr XKeyEvent; buf: cstring; bufSize: cint;
  keysym: ptr XKeySym; compose: pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSetLocaleModifiers(modifiers: cstring): cstring
  {.cdecl, dynlib: libX11, importc.}
proc XOpenIM(dpy: pointer; rdb: pointer; resName, resClass: cstring): pointer
  {.cdecl, dynlib: libX11, importc.}
proc XCloseIM(im: pointer): XStatus
  {.cdecl, dynlib: libX11, importc.}
# The two varargs calls take a NULL-terminated list of name/value pairs. Every
# argument is passed as a pointer, so the list is of one type.
proc XCreateIC(im: pointer): pointer
  {.cdecl, dynlib: libX11, importc, varargs.}
proc XGetICValues(ic: pointer): cstring
  {.cdecl, dynlib: libX11, importc, varargs.}
proc XDestroyIC(ic: pointer)
  {.cdecl, dynlib: libX11, importc.}
proc XSetICFocus(ic: pointer)
  {.cdecl, dynlib: libX11, importc.}
proc XUnsetICFocus(ic: pointer)
  {.cdecl, dynlib: libX11, importc.}
proc Xutf8LookupString(ic: pointer; ev: ptr XKeyEvent; buf: cstring;
  bufSize: cint; keysym: ptr XKeySym; status: ptr cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XFilterEvent(ev: ptr XEvent; w: XID): XBool
  {.cdecl, dynlib: libX11, importc.}
proc XSetSelectionOwner(dpy: pointer; selection: Atom; owner: XID; time: XTime): cint
  {.cdecl, dynlib: libX11, importc.}
proc XConvertSelection(dpy: pointer; selection, target, property: Atom;
  requestor: XID; time: XTime): cint
  {.cdecl, dynlib: libX11, importc.}
proc XChangeProperty(dpy: pointer; w: XID; property, propType: Atom;
  format, mode: cint; data: pointer; nelements: cint): cint
  {.cdecl, dynlib: libX11, importc.}
proc XGetWindowProperty(dpy: pointer; w: XID; property: Atom;
  offset, length: clong; delete: XBool; reqType: Atom;
  actualType: ptr Atom; actualFormat: ptr cint;
  nitems, bytesAfter: ptr culong; prop: ptr pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XSendEvent(dpy: pointer; w: XID; propagate: XBool;
  mask: clong; ev: ptr XEvent): XStatus
  {.cdecl, dynlib: libX11, importc.}
proc XFree(data: pointer): cint
  {.cdecl, dynlib: libX11, importc.}
proc XCloseDisplay(dpy: pointer): cint
  {.cdecl, dynlib: libX11, importc.}

# ---- Xft function imports ----

proc XftFontOpenName(dpy: pointer; screen: cint; name: cstring): ptr XftFont
  {.cdecl, dynlib: libXft, importc.}
proc XftFontClose(dpy: pointer; font: ptr XftFont): void
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawCreate(dpy: pointer; d: XID; visual: pointer; cmap: XID): pointer
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawDestroy(draw: pointer): void
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawChange(draw: pointer; d: XID): void
  {.cdecl, dynlib: libXft, importc, used.}
proc XftDrawStringUtf8(draw: pointer; color: ptr XftColor; font: ptr XftFont;
  x, y: cint; text: cstring; len: cint): void
  {.cdecl, dynlib: libXft, importc.}
proc XftTextExtentsUtf8(dpy: pointer; font: ptr XftFont;
  text: cstring; len: cint; extents: ptr XGlyphInfo): void
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawCreateAlpha(dpy: pointer; pixmap: XID; depth: cint): pointer
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawRect(draw: pointer; color: ptr XftColor;
  x, y: cint; w, h: cuint): void
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawSetClipRectangles(draw: pointer; x, y: cint;
  rects: ptr XRectangle; n: cint): XBool
  {.cdecl, dynlib: libXft, importc.}
proc XftDrawSetClip(draw: pointer; region: pointer): XBool
  {.cdecl, dynlib: libXft, importc.}

# ---- Helpers ----

proc toXftColor(c: screen.Color): XftColor =
  result = XftColor(
    pixel: (c.r.culong shl 16) or (c.g.culong shl 8) or c.b.culong,
    color: XRenderColor(
      red: c.r.cushort * 257,
      green: c.g.cushort * 257,
      blue: c.b.cushort * 257,
      alpha: c.a.cushort * 257))

proc toPixel(c: screen.Color): culong {.inline.} =
  (c.r.culong shl 16) or (c.g.culong shl 8) or c.b.culong

# ---- Font handle management ----

type
  FontSlot = object
    xftFont: ptr XftFont
    metrics: FontMetrics

var fonts: seq[FontSlot]

proc getFontPtr(f: screen.Font): ptr XftFont {.inline.} =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len: fonts[idx].xftFont
  else: nil

# ---- Driver state ----

var
  gDisplay: pointer
  gScreen: cint
  gVisual: pointer
  gColormap: XID
  gDepth: cint
  gWindow: XID
  gGC: pointer         # Xlib GC for primitives
  gBackPixmap: XID     # double buffer
  gXftDraw: pointer    # Xft draw context on back pixmap
  gWidth, gHeight: cint
  gWmDeleteWindow: Atom
  gClipboard: Atom
  gUtf8String: Atom
  gTargets: Atom
  gClipboardText: string
  gClipProperty: Atom
  gUiScale: int = 100
  gXim: pointer        # input method, nil if none could be opened
  gXic: pointer        # its input context for `gWindow`

var eventQueue: seq[input.Event]

type XRenderPictFormat = ptr object

proc XRenderFindStandardFormat(display: pointer; format: cint): XRenderPictFormat
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderFindVisualFormat(display, visual: pointer): XRenderPictFormat
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderCreatePicture(display: pointer; drawable: XID;
    format: XRenderPictFormat; mask: culong; attributes: pointer): XID
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderFreePicture(display: pointer; picture: XID)
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderComposite(display: pointer; operation: cint; source, mask, dest: XID;
    sx, sy, mx, my, dx, dy: cint; width, height: cuint)
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderFillRectangle(display: pointer; operation: cint; dest: XID;
    color: ptr XRenderColor; x, y: cint; width, height: cuint)
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}
proc XRenderSetPictureClipRectangles(display: pointer; picture: XID;
    x, y: cint; rectangles: ptr XRectangle; count: cint)
  {.cdecl, dynlib: "libXrender.so(|.1)", importc.}

var
  rgbaClipActive: bool
  rgbaClip: XRectangle

proc pushEvent(e: input.Event) =
  # Pointer motion is coalesced: X11 sends one event per hardware sample --
  # a thousand a second with the mice that report that fast -- and a host that
  # repaints per event would repaint a thousand times to follow one sweep of
  # the pointer. Only the newest position is of any use, so a motion that
  # arrives behind another that nobody has read yet replaces it. Anything
  # else in between (a click, a key) ends the run and is kept in order.
  if e.kind == MouseMoveEvent and eventQueue.len > 0 and
     eventQueue[^1].kind == MouseMoveEvent:
    # NIMONY-BUG(nimony-bugs-llms#892): `eventQueue[^1] = e` finds no `[]=`.
    eventQueue[eventQueue.len - 1] = e
  else:
    eventQueue.add e

# ---- Frame de-duplication ----
#
# What puts a frame on screen is a copy of the whole back pixmap over the
# window, and that copy is the expensive half of drawing one: a maximized
# window on a large display is ten megapixels for the X server to read and
# write, and every one of them is damage the compositor then has to work
# through. An app written as a redraw-and-present loop asks for that copy
# once per turn of the loop whether or not the turn had anything new to show,
# and most turns do not -- a caret that did not blink, a progress line that
# still says what it said thirty milliseconds ago, a timeout that expired
# with nothing behind it.
#
# So the driver checksums the drawing. Everything that can change a pixel of
# the back pixmap folds its arguments into a running hash, and `x11Refresh`
# skips the copy when the hash matches the picture the window is already
# showing: the same calls with the same arguments in the same order cannot
# have produced a different picture, so the copy that is skipped is provably
# the window onto itself. Nothing else depends on it -- `Expose` repaints
# from the pixmap on its own, so a window that was covered still comes back,
# and a resize throws the pixmap away and forces the next copy.

const FrameHashSeed = 0xcbf29ce484222325'u64

var
  gFrameHash = FrameHashSeed  ## the frame being drawn now
  gShownHash = FrameHashSeed  ## the frame the window is showing
  gFrameForced = true         ## the window is showing nothing yet

proc mixFrame(x: uint64) {.inline.} =
  var h = (gFrameHash xor x) * 0x9E3779B97F4A7C15'u64
  gFrameHash = h xor (h shr 29)

proc mixFrame(x: int) {.inline.} =
  mixFrame(cast[uint64](x))

proc mixFrame(c: screen.Color) {.inline.} =
  mixFrame(c.r.uint64 or (c.g.uint64 shl 8) or
           (c.b.uint64 shl 16) or (c.a.uint64 shl 24))

proc mixFrameText(t: cstring; len: cint) =
  let bytes = cast[ptr UncheckedArray[char]](t)
  for i in 0 ..< len.int: mixFrame(bytes[i].uint64)

# ---- Back-buffer management ----

proc recreateBackBuffer() =
  if gBackPixmap != None:
    XftDrawDestroy(gXftDraw)
    discard XFreePixmap(gDisplay, gBackPixmap)
  gBackPixmap = XCreatePixmap(gDisplay, gWindow,
    gWidth.cuint, gHeight.cuint, gDepth.cuint)
  gXftDraw = XftDrawCreate(gDisplay, gBackPixmap, gVisual, gColormap)
  # Clear to black
  discard XSetForeground(gDisplay, gGC, 0)
  discard XFillRectangle(gDisplay, gBackPixmap, gGC, 0, 0,
    gWidth.cuint, gHeight.cuint)
  # A new pixmap is a new window: whatever the next frame hashes to, it has
  # never been on screen.
  gFrameForced = true

# ---- Key translation ----

proc translateKeySym(ks: XKeySym): input.KeyCode =
  if ks >= XK_a and ks <= XK_z:
    return input.KeyCode(ord(KeyA) + (ks.int - XK_a.int))
  # With Shift (or Caps Lock) down, X hands over the capital's keysym. It is
  # the same key: a press has to say so, and a release all the more -- the
  # release of W is what stops the running, Shift or not.
  if ks >= XK_CapitalA and ks <= XK_CapitalZ:
    return input.KeyCode(ord(KeyA) + (ks.int - XK_CapitalA.int))
  if ks >= XK_0 and ks <= XK_9:
    return input.KeyCode(ord(Key0) + (ks.int - XK_0.int))
  if ks >= XK_F1 and ks <= XK_F12:
    return input.KeyCode(ord(KeyF1) + (ks.int - XK_F1.int))
  case ks.uint
  of XK_Return: KeyEnter
  of XK_space: KeySpace
  of XK_Escape: KeyEsc
  of XK_Tab, XK_ISO_Left_Tab: KeyTab
  of XK_BackSpace: KeyBackspace
  of XK_Delete: KeyDelete
  of XK_Insert: KeyInsert
  of XK_Left: KeyLeft
  of XK_Right: KeyRight
  of XK_Up: KeyUp
  of XK_Down: KeyDown
  of XK_Page_Up: KeyPageUp
  of XK_Page_Down: KeyPageDown
  of XK_Home: KeyHome
  of XK_End: KeyEnd
  of XK_Caps_Lock: KeyCapslock
  of XK_plus: KeyPlus
  of XK_comma: KeyComma
  of XK_period: KeyPeriod
  of XK_minus: KeyMinus
  of XK_equal: KeyEqual
  of XK_slash: KeySlash
  else: KeyNone

proc translateMods(state: cuint): set[Modifier] =
  result = {}
  if (state and ShiftMask) != 0: result.incl ShiftPressed
  if (state and ControlMask) != 0: result.incl CtrlPressed
  if (state and Mod1Mask) != 0: result.incl AltPressed
  if (state and Mod4Mask) != 0: result.incl GuiPressed

proc translateButton(button: cuint): MouseButton =
  case button
  of Button1: LeftButton
  of Button3: RightButton
  of Button2: MiddleButton
  else: LeftButton

# ---- Clipboard handling ----

proc handleSelectionRequest(req: XSelectionRequestEvent) =
  var ev {.noinit.}: XEvent
  zeroMem(addr ev, sizeof(XEvent))
  ev.xselection.theType = SelectionNotify
  ev.xselection.requestor = req.requestor
  ev.xselection.selection = req.selection
  ev.xselection.target = req.target
  ev.xselection.time = req.time

  if req.target == gUtf8String or req.target == XA_STRING:
    discard XChangeProperty(gDisplay, req.requestor, req.property,
      gUtf8String, 8, PropModeReplace,
      cast[pointer](cstr(gClipboardText)), gClipboardText.len.cint)
    ev.xselection.property = req.property
  elif req.target == gTargets:
    var targets = [gUtf8String, XA_STRING, gTargets]
    discard XChangeProperty(gDisplay, req.requestor, req.property,
      XA_ATOM, 32, PropModeReplace,
      addr targets[0], 3)
    ev.xselection.property = req.property
  else:
    ev.xselection.property = None

  discard XSendEvent(gDisplay, req.requestor, 0, 0, addr ev)

# ---- Event processing ----

var gRepeatsPaired = true
  ## Whether the server still sends a held key's auto-repeat as release/press
  ## pairs -- set once, by asking for XKB's detectable auto-repeat.

proc isAutoRepeatRelease(xev: XEvent): bool =
  ## A release that auto-repeat made up: the very next event is a press of
  ## the same key with the same timestamp. Only asked where the server could
  ## not be told to leave those out, and only of an event straight off the
  ## queue: an input method that wants releases takes them in through
  ## `XFilterEvent` and hands them back later, by which time the press that
  ## came with a made-up one is no longer next to it.
  if not gRepeatsPaired or XPending(gDisplay) == 0: return false
  var next {.noinit.}: XEvent
  discard XPeekEvent(gDisplay, addr next)
  result = next.xkey.theType == KeyPress and
           next.xkey.keycode == xev.xkey.keycode and
           next.xkey.time == xev.xkey.time

var lastClickTime: XTime
var lastClickX, lastClickY: int
var clickCount: int

proc processXEvent(xev: XEvent) =
  case xev.theType
  of Expose:
    if xev.xexpose.count == 0 and gBackPixmap != None:
      discard XCopyArea(gDisplay, gBackPixmap, gWindow, gGC,
        0, 0, gWidth.cuint, gHeight.cuint, 0, 0)
      # This copy was of a pixmap the frame in progress is halfway through
      # drawing -- an app asks for events in the middle of a frame, and the
      # background it cleared to is all that is on the pixmap by then. So the
      # window is not showing any frame now, and the next `x11Refresh` has to
      # copy however little the frame it finishes turns out to have changed.
      gFrameForced = true

  of ConfigureNotify:
    let newW = xev.xconfigure.width
    let newH = xev.xconfigure.height
    if newW > 0 and newH > 0 and (newW != gWidth or newH != gHeight):
      gWidth = newW
      gHeight = newH
      recreateBackBuffer()
      var e = input.Event(kind: WindowMetricsEvent)
      e.x = gWidth
      e.y = gHeight
      e.scaleX = 1
      e.scaleY = 1
      e.uiScale = gUiScale
      pushEvent(e)

  of ClientMessage:
    if xev.xclient.data[0] == gWmDeleteWindow.clong:
      pushEvent(input.Event(kind: WindowCloseEvent))

  of FocusIn:
    if gXic != nil: XSetICFocus(gXic)
    pushEvent(input.Event(kind: WindowFocusGainedEvent))

  of FocusOut:
    if gXic != nil: XUnsetICFocus(gXic)
    pushEvent(input.Event(kind: WindowFocusLostEvent))

  of KeyPress:
    # The text a key types is UTF-8 from the input method, which is also what
    # composes dead keys and runs an IME. `XLookupString` is only the fallback
    # for a display without one: it speaks ISO 8859-1, so its byte for an 'ä'
    # is re-encoded here -- passed on as it is, it is not UTF-8.
    var buf {.noinit.}: array[64, char]
    var ks: XKeySym = 0
    var text = ""
    var hasKey = true
    if gXic != nil:
      var status: cint = 0
      var n = Xutf8LookupString(gXic, unsafeAddr xev.xkey,
        cast[cstring](addr buf[0]), buf.len.cint, addr ks, addr status)
      if status == XBufferOverflow:
        text = newString(n)
        n = Xutf8LookupString(gXic, unsafeAddr xev.xkey, cstr(text),
          n.cint, addr ks, addr status)
        text.setLen(max(n, 0))
      elif status == XLookupChars or status == XLookupBoth:
        for i in 0 ..< n: text.add buf[i]
      # Text an IME commits arrives without a key to go with it.
      hasKey = status == XLookupKeySymVal or status == XLookupBoth
    else:
      let n = XLookupString(unsafeAddr xev.xkey, cast[cstring](addr buf[0]),
        buf.len.cint, addr ks, nil)
      for i in 0 ..< n:
        let b = buf[i].uint8
        if b < 0x80:
          text.add buf[i]
        else:
          text.add char(0xC0'u8 or (b shr 6))
          text.add char(0x80'u8 or (b and 0x3F))
    if hasKey:
      var e = input.Event(kind: KeyDownEvent)
      e.key = translateKeySym(ks)
      e.mods = translateMods(xev.xkey.state)
      pushEvent(e)
    # Text input (if printable), one event per codepoint
    if text.len > 0 and text[0].uint8 >= 32 and text[0].uint8 != 127:
      var i = 0
      while i < text.len:
        var te = input.Event(kind: TextInputEvent)
        var k = 0
        while true:
          if k < te.text.len: te.text[k] = text[i]
          inc k
          inc i
          if i >= text.len or (text[i].uint8 and 0xC0) != 0x80: break
        pushEvent(te)

  of KeyRelease:
    var ks {.noinit.}: XKeySym
    discard XLookupString(unsafeAddr xev.xkey, nil, 0, addr ks, nil)
    var e = input.Event(kind: KeyUpEvent)
    e.key = translateKeySym(ks)
    e.mods = translateMods(xev.xkey.state)
    pushEvent(e)

  of ButtonPress:
    let btn = xev.xbutton.button
    if btn == Button4 or btn == Button5:
      # Scroll wheel
      var e = input.Event(kind: MouseWheelEvent)
      e.y = if btn == Button4: 1 else: -1
      pushEvent(e)
    else:
      var e = input.Event(kind: MouseDownEvent)
      e.x = xev.xbutton.x
      e.y = xev.xbutton.y
      e.button = translateButton(btn)
      e.mods = translateMods(xev.xbutton.state)
      # Click counting for double/triple click
      let now = xev.xbutton.time
      if now - lastClickTime < 500 and
         abs(e.x - lastClickX) < 4 and abs(e.y - lastClickY) < 4:
        inc clickCount
      else:
        clickCount = 1
      lastClickTime = now
      lastClickX = e.x
      lastClickY = e.y
      e.clicks = clickCount
      pushEvent(e)

  of ButtonRelease:
    let btn = xev.xbutton.button
    if btn != Button4 and btn != Button5:
      var e = input.Event(kind: MouseUpEvent)
      e.x = xev.xbutton.x
      e.y = xev.xbutton.y
      e.button = translateButton(btn)
      pushEvent(e)

  of MotionNotify:
    var e = input.Event(kind: MouseMoveEvent)
    e.x = xev.xmotion.x
    e.y = xev.xmotion.y
    pushEvent(e)

  of SelectionRequest:
    handleSelectionRequest(xev.xselectionrequest)

  else:
    discard

proc dispatchXEvent(xev: var XEvent) =
  ## One event just taken off the queue: a release that auto-repeat made up
  ## goes nowhere, the input method gets the first look at the rest, and
  ## what it leaves is ours.
  if xev.xkey.theType == KeyRelease and isAutoRepeatRelease(xev): return
  if XFilterEvent(addr xev, None) == 0:
    processXEvent(xev)

proc drainXEvents() =
  while XPending(gDisplay) > 0:
    var xev {.noinit.}: XEvent
    discard XNextEvent(gDisplay, addr xev)
    dispatchXEvent(xev)

# ---- Display density ----

proc matchesAt(s: string; i: int; prefix: string): bool =
  if i + prefix.len > s.len: return false
  for k in 0 ..< prefix.len:
    if s[i + k] != prefix[k]: return false
  result = true

proc dpiFromResources(): int =
  ## `Xft.dpi` from the root window's resource manager string, 0 if unset.
  ## The server's own idea of the physical size is no use here -- Xwayland
  ## reports a flat 96 dpi no matter the monitor -- so this resource, which is
  ## what the desktop environment writes, is the only honest source.
  result = 0
  let rm = XResourceManagerString(gDisplay)
  if rm == nil: return
  let db = $rm
  const key = "Xft.dpi:"
  var i = 0
  while i < db.len:
    var lineEnd = i
    while lineEnd < db.len and db[lineEnd] != '\n': inc lineEnd
    if db.matchesAt(i, key):
      var j = i + key.len
      while j < lineEnd and (db[j] == ' ' or db[j] == '\t'): inc j
      var dpi = 0
      while j < lineEnd and db[j] in {'0'..'9'}:
        dpi = dpi * 10 + (ord(db[j]) - ord('0'))
        inc j
      if dpi > 0: return dpi
    i = lineEnd + 1

proc computeUiScale(): int =
  ## X11 coordinates are raw device pixels and nothing on the way to the screen
  ## scales them, so the display's full density has to land in `uiScale`.
  ## Never below 100: shrinking an app's hardcoded sizes is more likely to make
  ## it unusable than to be what the user meant.
  let dpi = dpiFromResources()
  result = if dpi <= 0: 100 else: max(100, dpi * 100 div 96)

# ---- Screen hook implementations ----

# ---- Startup notification ----
#
# A desktop that launches an application from a `.desktop` entry shows launch
# feedback while it comes up: the busy pointer, a bouncing icon, a greyed
# placeholder in the taskbar. It stops when the application says it is up --
# and an application that never says so is fed back until the window manager
# gives up on waiting for it, which is fifteen seconds under mutter and more
# elsewhere. The window is on screen for all but the first of those seconds,
# which is what makes it look like the desktop is stuck rather than the app.
#
# Saying so is `_NET_STARTUP_INFO`: the launcher puts an id in the
# environment, the window carries it as `_NET_STARTUP_ID` so the window
# manager can tell which launch this window is the answer to, and a `remove:`
# message on the root window ends the sequence for the desktops that watch
# for it instead. The id is taken back out of the environment on the way
# past, because it names this one launch: a program started from inside this
# one -- everything a built-in terminal ever runs -- would otherwise inherit
# it and end somebody else's launch feedback with a window of its own.

proc snQuote(s: string): string =
  ## `_NET_STARTUP_INFO` fields are separated by spaces, so a value holding
  ## one -- or a quote, or a backslash -- is quoted and escaped.
  var special = false
  for c in s:
    if c == ' ' or c == '"' or c == '\\': special = true
  if not special: return s
  result = "\""
  for c in s:
    if c == '"' or c == '\\': result.add '\\'
    result.add c
  result.add '"'

proc sendStartupInfo(msg: string) =
  let beginAtom = XInternAtom(gDisplay, "_NET_STARTUP_INFO_BEGIN", 0)
  let moreAtom = XInternAtom(gDisplay, "_NET_STARTUP_INFO", 0)
  if beginAtom == 0 or moreAtom == 0: return
  let root = XRootWindow(gDisplay, gScreen)
  var ev = XEvent()
  ev.xclient.theType = ClientMessage
  ev.xclient.window = gWindow
  ev.xclient.format = 8
  ev.xclient.message_type = beginAtom
  # Twenty bytes to a message, the terminating NUL among them -- so a message
  # whose length is a multiple of twenty still gets the chunk that ends it.
  var i = 0
  while true:
    let bytes = cast[ptr UncheckedArray[char]](addr ev.xclient.data[0])
    for k in 0 ..< 20:
      let j = i + k
      bytes[k] = if j < msg.len: msg[j] else: '\0'
    discard XSendEvent(gDisplay, root, 0, PropertyChangeMask.clong, addr ev)
    ev.xclient.message_type = moreAtom
    i += 20
    if i > msg.len: break
  discard XFlush(gDisplay)

proc openInputMethod() =
  ## The input method the environment asks for (`XMODIFIERS`, an IBus or
  ## Fcitx say), else the one built into Xlib, which does dead keys and
  ## Compose. Either hands out UTF-8. The locale's character type is what
  ## picks the Compose table, so it is taken from the environment first.
  discard c_setlocale(LC_CTYPE, "")
  discard XSetLocaleModifiers("")
  gXim = XOpenIM(gDisplay, nil, nil, nil)
  if gXim == nil:
    discard XSetLocaleModifiers("@im=none")
    gXim = XOpenIM(gDisplay, nil, nil, nil)
  if gXim == nil: return
  gXic = XCreateIC(gXim,
    cstring"inputStyle", cast[pointer](XIMPreeditNothing or XIMStatusNothing),
    cstring"clientWindow", cast[pointer](gWindow),
    cstring"focusWindow", cast[pointer](gWindow),
    nil)
  if gXic == nil:
    discard XCloseIM(gXim)
    gXim = nil

proc x11CreateWindow(layout: var ScreenLayout; icon: pointer; iconLen: int) =
  # Fonts opened before the window already have the connection.
  if gDisplay == nil: gDisplay = XOpenDisplay(nil)
  if gDisplay == nil:
    quit("Cannot open X11 display")
  gUiScale = computeUiScale()
  gScreen = XDefaultScreen(gDisplay)
  gVisual = XDefaultVisual(gDisplay, gScreen)
  gColormap = XDefaultColormap(gDisplay, gScreen)
  gDepth = XDefaultDepth(gDisplay, gScreen)

  if layout.fullScreen:
    layout.width = XDisplayWidth(gDisplay, gScreen)
    layout.height = XDisplayHeight(gDisplay, gScreen)

  # A negative dimension is MaxWindowWidth/MaxWindowHeight. The window is
  # created at the display size and then asked to maximize below: the window
  # manager is the one that knows where its panels are, and it answers with a
  # ConfigureNotify carrying the size that was actually granted.
  let maximized = layout.width < 0 or layout.height < 0
  if layout.width < 0: layout.width = XDisplayWidth(gDisplay, gScreen)
  if layout.height < 0: layout.height = XDisplayHeight(gDisplay, gScreen)

  gWindow = XCreateSimpleWindow(gDisplay, XRootWindow(gDisplay, gScreen),
    0, 0, layout.width.cuint, layout.height.cuint, 0,
    XBlackPixel(gDisplay, gScreen), XBlackPixel(gDisplay, gScreen))

  openInputMethod()
  # Key releases are reported, as every other backend reports them: a game
  # moves for as long as a key is *held*, and only the release says when that
  # ends. What they must not be is one release per auto-repeat. Plain X11
  # repeats a held key as release/press pairs, and a host that repaints per
  # event would pay a frame for every one of them -- the one place where the
  # keyboard produces events faster than a person types. XKB's "detectable
  # auto-repeat" makes the server send the presses alone, so a `KeyUpEvent`
  # means a finger came off the key. A server without XKB gets the pairs, and
  # `isAutoRepeatRelease` takes them apart on this side instead.
  #
  # An input method may ask for events of its own (IBus wants the releases
  # too); it takes what it asked for out again in `XFilterEvent`, before any
  # of it becomes an event here.
  var imEvents: clong = 0
  if gXic != nil:
    discard XGetICValues(gXic, cstring"filterEvents", addr imEvents, nil)
  discard XSelectInput(gDisplay, gWindow,
    (ExposureMask or KeyPressMask or KeyReleaseMask or
     ButtonPressMask or ButtonReleaseMask or PointerMotionMask or
     StructureNotifyMask or FocusChangeMask).clong or imEvents)
  var detectable: XBool = 0
  discard XkbSetDetectableAutoRepeat(gDisplay, 1, addr detectable)
  gRepeatsPaired = detectable == 0

  # Register WM_DELETE_WINDOW
  gWmDeleteWindow = XInternAtom(gDisplay, "WM_DELETE_WINDOW", 0)
  discard XSetWMProtocols(gDisplay, gWindow, addr gWmDeleteWindow, 1)

  # Clipboard atoms
  gClipboard = XInternAtom(gDisplay, "CLIPBOARD", 0)
  gUtf8String = XInternAtom(gDisplay, "UTF8_STRING", 0)
  gTargets = XInternAtom(gDisplay, "TARGETS", 0)
  gClipProperty = XInternAtom(gDisplay, "NIMEDIT_CLIP", 0)

  # See "Startup notification" above. Both names are cleared: X11 launches
  # set the first, Wayland ones the second, and this window is the answer to
  # whichever it was.
  var startupId = ""
  let rawId = c_getenv("DESKTOP_STARTUP_ID")
  if rawId != nil: startupId = $rawId
  discard c_unsetenv("DESKTOP_STARTUP_ID")
  discard c_unsetenv("XDG_ACTIVATION_TOKEN")

  # WM_CLASS: who this window belongs to, which is what groups the windows of
  # one application in a taskbar and what a `.desktop` file's StartupWMClass
  # has to match. It is the name of the executable -- the convention every X11
  # toolkit follows, and the one thing about the window that cannot change
  # while it runs, unlike its title. Nothing configures it: the file that is
  # running is a fact of the running program, so an installed entry that names
  # it cannot be pointing at the wrong thing.
  # Set before mapping: ICCCM has the window manager read it at that point.
  var instName = getAppFilename().extractFilename.changeFileExt("")
  var className = instName
  if className.len > 0: className[0] = className[0].toUpperAscii
  var classHint = XClassHint(res_name: cstr(instName),
                             res_class: cstr(className))
  discard XSetClassHint(gDisplay, gWindow, addr classHint)

  # `_NET_WM_ICON`: the taskbar bitmap, for a window whose application has no
  # installed entry to look one up in. Also before the map, so the window
  # manager has it the first time it draws the window rather than a frame or
  # two later. Xlib's format-32 `XChangeProperty` wants an array of `clong`
  # (8 bytes each on LP64) with the value in the low 32 bits, so the packed
  # `uint32` payload is expanded on the way in.
  if icon != nil and iconLen > 0:
    let iconAtom = XInternAtom(gDisplay, "_NET_WM_ICON", 0)
    if iconAtom != 0:
      let src = cast[ptr UncheckedArray[uint32]](icon)
      var longs = newSeq[clong](iconLen)
      for i in 0 ..< iconLen:
        longs[i] = clong(src[i])
      discard XChangeProperty(gDisplay, gWindow, iconAtom, XA_CARDINAL, 32,
                              PropModeReplace, addr longs[0], iconLen.cint)

  # Before the map, like `WM_CLASS` and for the same reason: this is what the
  # window manager reads the window's identity out of when it takes it over.
  if startupId.len > 0:
    let startupAtom = XInternAtom(gDisplay, "_NET_STARTUP_ID", 0)
    if startupAtom != 0:
      discard XChangeProperty(gDisplay, gWindow, startupAtom, gUtf8String, 8,
                              PropModeReplace,
                              cast[pointer](cstr(startupId)),
                              startupId.len.cint)

  discard XStoreName(gDisplay, gWindow, instName.cstr)
  discard XMapWindow(gDisplay, gWindow)

  if maximized:
    # _NET_WM_STATE_MAXIMIZED_{HORZ,VERT} is what a panel's maximize button
    # sends, so the window manager keeps its panels and docks visible --
    # unlike the _NET_WM_STATE_FULLSCREEN that `layout.fullScreen` asks for.
    # The message goes to the root window, as the EWMH spec requires, and only
    # after XMapWindow: a window manager ignores state changes for a window it
    # has not taken over yet.
    const NetWmStateAdd = 1
    let wmState = XInternAtom(gDisplay, "_NET_WM_STATE", 0)
    let maxHorz = XInternAtom(gDisplay, "_NET_WM_STATE_MAXIMIZED_HORZ", 0)
    let maxVert = XInternAtom(gDisplay, "_NET_WM_STATE_MAXIMIZED_VERT", 0)
    if wmState != 0 and maxHorz != 0 and maxVert != 0:
      var ev = XEvent()
      ev.xclient.theType = ClientMessage
      ev.xclient.window = gWindow
      ev.xclient.message_type = wmState
      ev.xclient.format = 32
      ev.xclient.data[0] = NetWmStateAdd
      ev.xclient.data[1] = maxHorz.clong
      ev.xclient.data[2] = maxVert.clong
      ev.xclient.data[3] = 1  # a normal application, per the spec's source field
      discard XSendEvent(gDisplay, XRootWindow(gDisplay, gScreen), 0,
                         (SubstructureNotifyMask or SubstructureRedirectMask).clong,
                         addr ev)
      discard XFlush(gDisplay)

  # The window is up, so the launch is over. After the map: a desktop that
  # acts on this message drops the feedback the moment it arrives, and it
  # should not drop it before there is a window to drop it for.
  if startupId.len > 0:
    sendStartupInfo("remove: ID=" & snQuote(startupId))

  gGC = XCreateGC(gDisplay, gWindow, 0, nil)

  # Wait for the first Expose/ConfigureNotify to get actual size
  gWidth = layout.width.cint
  gHeight = layout.height.cint
  recreateBackBuffer()

  layout.scaleX = 1
  layout.scaleY = 1
  layout.uiScale = gUiScale

proc x11GetWindowLayout(): ScreenLayout =
  ## Re-reads `Xft.dpi`: X11 has no event for a density change, so an app that
  ## cares has to ask. `WindowMetricsEvent` carries the value cached at
  ## startup.
  if gDisplay != nil:
    gUiScale = computeUiScale()
  ScreenLayout(width: gWidth.int, height: gHeight.int,
               scaleX: 1, scaleY: 1, uiScale: gUiScale)

proc x11Refresh() =
  if gBackPixmap != None and (gFrameForced or gFrameHash != gShownHash):
    discard XCopyArea(gDisplay, gBackPixmap, gWindow, gGC,
      0, 0, gWidth.cuint, gHeight.cuint, 0, 0)
    gShownHash = gFrameHash
    gFrameForced = false
  gFrameHash = FrameHashSeed
  discard XFlush(gDisplay)

proc x11SaveState() = discard
proc x11RestoreState() =
  rgbaClipActive = false
  # Reset clip on both GC and XftDraw
  mixFrame(1)
  discard XSetClipMask(gDisplay, gGC, None)
  discard XftDrawSetClip(gXftDraw, nil)

proc x11SetClipRect(r: coords.Rect) =
  mixFrame(2); mixFrame(r.x); mixFrame(r.y); mixFrame(r.w); mixFrame(r.h)
  var xr = XRectangle(
    x: r.x.cshort, y: r.y.cshort,
    width: r.w.cushort, height: r.h.cushort)
  rgbaClipActive = true
  rgbaClip = xr
  discard XSetClipRectangles(gDisplay, gGC, 0, 0, addr xr, 1, 0)
  discard XftDrawSetClipRectangles(gXftDraw, 0, 0, addr xr, 1)

proc ensureDisplay(): bool =
  ## Fonts are opened before the window, and without one by a renderer that
  ## draws in a window of its own; either way they need the connection.
  if gDisplay == nil:
    gDisplay = XOpenDisplay(nil)
    if gDisplay == nil: return false
    gScreen = XDefaultScreen(gDisplay)
  true

proc x11OpenFont(path: string; size: int; style: FontStyles;
                 metrics: var FontMetrics): screen.Font =
  if not ensureDisplay(): return screen.Font(0)
  # Asked for outright, or -- for a path that names one face of a family --
  # detected from the filename.
  # Note: `substr in str` is avoided on purpose -- Nimony's system `in`
  # template early-binds `contains` and never sees strutils' string overload,
  # so we call `.contains` explicitly here.
  let lpath = path.toLowerAscii()
  let isBold = FontStyle.bold in style or lpath.contains("bold")
  let isItalic = FontStyle.italics in style or
                 lpath.contains("italic") or lpath.contains("oblique")

  # Map known font filenames to fontconfig names
  var faceName = "monospace"  # safe default
  let baseName = path.extractFilename.toLowerAscii
  if baseName.contains("dejavu") and baseName.contains("mono"):
    faceName = "DejaVu Sans Mono"
  elif baseName.contains("dejavu"):
    faceName = "DejaVu Sans"
  elif baseName.contains("consola"):
    faceName = "Consolas"
  elif baseName.contains("courier"):
    faceName = "Courier New"
  elif baseName.contains("arial"):
    faceName = "Arial"
  elif baseName.contains("cascadia"):
    if baseName.contains("mono"): faceName = "Cascadia Mono"
    else: faceName = "Cascadia Code"
  elif baseName.contains("hack"):
    faceName = "Hack"
  elif baseName.contains("fira") and baseName.contains("code"):
    faceName = "Fira Code"
  elif baseName.contains("roboto") and baseName.contains("mono"):
    faceName = "Roboto Mono"
  elif baseName.contains("source") and baseName.contains("code"):
    faceName = "Source Code Pro"
  elif baseName.contains("jetbrains"):
    faceName = "JetBrains Mono"

  # Build Xft/fontconfig pattern
  var pattern = faceName & ":pixelsize=" & $size
  if isBold: pattern &= ":weight=bold"
  if isItalic: pattern &= ":slant=italic"

  let f = XftFontOpenName(gDisplay, gScreen, cstr(pattern))
  if f == nil: return screen.Font(0)

  metrics.ascent = f.ascent
  metrics.descent = f.descent
  metrics.lineHeight = f.height
  fonts.add FontSlot(xftFont: f, metrics: metrics)
  result = screen.Font(fonts.len)

proc x11CloseFont(f: screen.Font) =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len and fonts[idx].xftFont != nil:
    XftFontClose(gDisplay, fonts[idx].xftFont)
    fonts[idx].xftFont = nil

proc x11MeasureText(f: screen.Font; text: string): TextExtent =
  result = TextExtent(w: 0, h: 0)
  let fp = getFontPtr(f)
  if fp != nil and text.len > 0:
    var t = text
    var extents {.noinit.}: XGlyphInfo
    XftTextExtentsUtf8(gDisplay, fp, cstr(t), text.len.cint, addr extents)
    result = TextExtent(w: extents.xOff.int, h: fp.height.int)

proc paintText(fp: ptr XftFont; x, y: int; t: cstring; len: cint;
               w: cuint; fg, bg: screen.Color) =
  ## The drawing both entry points below share, once the width of the
  ## background is known -- by measuring, or because the caller said so.
  mixFrame(3); mixFrame(cast[int](fp)); mixFrame(x); mixFrame(y)
  mixFrame(w.int); mixFrame(fg); mixFrame(bg); mixFrameText(t, len)
  var bgColor = toXftColor(bg)
  XftDrawRect(gXftDraw, addr bgColor, x.cint, y.cint, w, fp.height.cuint)
  # `y` is the top of the line, Xft draws from the baseline.
  var fgColor = toXftColor(fg)
  XftDrawStringUtf8(gXftDraw, addr fgColor, fp,
    x.cint, (y + fp.ascent).cint, t, len)

proc x11DrawText(f: screen.Font; x, y: int; text: string;
                 fg, bg: screen.Color): TextExtent =
  result = TextExtent(w: 0, h: 0)
  let fp = getFontPtr(f)
  if fp == nil or text.len == 0: return
  var t = text
  # Measure first for background fill
  var extents {.noinit.}: XGlyphInfo
  XftTextExtentsUtf8(gDisplay, fp, cstr(t), text.len.cint, addr extents)
  result = TextExtent(w: extents.xOff.int, h: fp.height.int)
  paintText(fp, x, y, cstr(t), text.len.cint, extents.xOff.cuint, fg, bg)

proc x11DrawMeasuredText(f: screen.Font; x, y: int; text: string;
                         fg, bg: screen.Color; size: TextExtent) =
  ## `x11DrawText` without the measuring: an editor measures every run it
  ## draws anyway, to know where it ends, and walking the same glyphs again
  ## here was a second pass over every character on the screen per frame.
  let fp = getFontPtr(f)
  if fp == nil or text.len == 0: return
  var t = text
  paintText(fp, x, y, cstr(t), text.len.cint, size.w.cuint, fg, bg)

proc x11RenderText(f: screen.Font; text: string; fg: screen.Color;
                  pixels: var seq[uint32]): TextExtent =
  ## Xft draws the run into an 8-bit alpha pixmap of its own: what lands
  ## there is coverage, and coverage times `fg` is the premultiplied pixel.
  result = TextExtent()
  pixels.setLen 0
  let fp = getFontPtr(f)
  if fp == nil or text.len == 0: return
  var t = text
  var extents {.noinit.}: XGlyphInfo
  XftTextExtentsUtf8(gDisplay, fp, cstr(t), text.len.cint, addr extents)
  let w = extents.xOff.int
  let h = fp.height.int
  if w <= 0 or h <= 0: return
  let pixmap = XCreatePixmap(gDisplay, XRootWindow(gDisplay, gScreen),
    w.cuint, h.cuint, 8)
  let draw = XftDrawCreateAlpha(gDisplay, pixmap, 8)
  if draw == nil:
    discard XFreePixmap(gDisplay, pixmap)
    return
  # A new pixmap holds garbage; Xft fills rectangles with PictOpSrc.
  var clear = XftColor()
  XftDrawRect(draw, addr clear, 0, 0, w.cuint, h.cuint)
  var ink = XftColor(color: XRenderColor(red: 0xFFFF, green: 0xFFFF,
                                         blue: 0xFFFF, alpha: 0xFFFF))
  XftDrawStringUtf8(draw, addr ink, fp, 0, fp.ascent, cstr(t), text.len.cint)
  let image = XGetImage(gDisplay, pixmap, 0, 0, w.cuint, h.cuint,
    not 0.culong, ZPixmap.cint)
  XftDrawDestroy(draw)
  discard XFreePixmap(gDisplay, pixmap)
  if image == nil: return
  defer:
    # What `XDestroyImage` -- a macro -- does for an image Xlib allocated.
    discard XFree(image.data)
    discard XFree(cast[pointer](image))
  if image.depth != 8 or image.bitsPerPixel != 8: return
  let src = cast[ptr UncheckedArray[uint8]](image.data)
  pixels.setLen w * h
  for y in 0 ..< h:
    for x in 0 ..< w:
      let a = src[y * image.bytesPerLine.int + x].uint32 * fg.a.uint32 div 255
      pixels[y * w + x] = (a shl 24) or ((fg.r.uint32 * a div 255) shl 16) or
                          ((fg.g.uint32 * a div 255) shl 8) or
                          (fg.b.uint32 * a div 255)
  result = TextExtent(w: w, h: h)

proc x11GetFontMetrics(f: screen.Font): FontMetrics =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len: fonts[idx].metrics
  else: screen.FontMetrics()

proc x11FillRect(r: coords.Rect; color: screen.Color) =
  if r.w <= 0 or r.h <= 0 or color.a == 0: return
  mixFrame(4); mixFrame(r.x); mixFrame(r.y); mixFrame(r.w); mixFrame(r.h)
  mixFrame(color)
  var c = toXftColor(color)
  # XRender's source channels are premultiplied, including solid Xft fills.
  let alpha = color.a.uint32
  c.color.red = ((c.color.red.uint32 * alpha + 127) div 255).cushort
  c.color.green = ((c.color.green.uint32 * alpha + 127) div 255).cushort
  c.color.blue = ((c.color.blue.uint32 * alpha + 127) div 255).cushort
  if color.a < 255:
    # XftDrawRect replaces destination pixels; translucent fills need Over.
    let format = XRenderFindVisualFormat(gDisplay, gVisual)
    if format == nil:
      # GAP: Nimony aborts here; the relay's proc type cannot raise.
      when defined(nimony): quit "Cannot find the XRender destination format"
      else: raise newException(ValueError, "Cannot find the XRender destination format")
    let dest = XRenderCreatePicture(gDisplay, gBackPixmap, format, 0, nil)
    if dest == None:
      # GAP: Nimony aborts here; the relay's proc type cannot raise.
      when defined(nimony): quit "Cannot create the XRender destination"
      else: raise newException(ValueError, "Cannot create the XRender destination")
    defer: XRenderFreePicture(gDisplay, dest)
    if rgbaClipActive:
      XRenderSetPictureClipRectangles(gDisplay, dest, 0, 0, addr rgbaClip, 1)
    XRenderFillRectangle(gDisplay, 3, dest, addr c.color,
      r.x.cint, r.y.cint, r.w.cuint, r.h.cuint)
  else:
    XftDrawRect(gXftDraw, addr c, r.x.cint, r.y.cint, r.w.cuint, r.h.cuint)

proc x11DrawLine(x1, y1, x2, y2: int; color: screen.Color) =
  mixFrame(5); mixFrame(x1); mixFrame(y1); mixFrame(x2); mixFrame(y2)
  mixFrame(color)
  discard XSetForeground(gDisplay, gGC, toPixel(color))
  discard XDrawLine(gDisplay, gBackPixmap, gGC,
    x1.cint, y1.cint, x2.cint, y2.cint)

proc x11DrawPoint(x, y: int; color: screen.Color) =
  mixFrame(6); mixFrame(x); mixFrame(y); mixFrame(color)
  discard XSetForeground(gDisplay, gGC, toPixel(color))
  discard XDrawPoint(gDisplay, gBackPixmap, gGC, x.cint, y.cint)

# ---- Pixel blitting ----

var gBlitVerdict = 0
  ## 0 = nobody has asked yet, 1 = the surface takes pixels, -1 = it does not.
  ## Whether it does is a property of the visual, which does not change while
  ## the program runs, so the answer is worth keeping rather than building a
  ## throwaway XImage every frame to hear it again.

proc x11BlendRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                  dst: coords.Rect): bool =
  if gDisplay == nil or gBackPixmap == None: return false
  if w > 65535 or h > 65535: return false # X11 pixmap dimensions are CARD16.
  let sourceFormat = XRenderFindStandardFormat(gDisplay, 0) # PictStandardARGB32
  let destFormat = XRenderFindVisualFormat(gDisplay, gVisual)
  if sourceFormat == nil or destFormat == nil: return false
  let pixmap = XCreatePixmap(gDisplay, gWindow, w.cuint, h.cuint, 32)
  if pixmap == None: return false
  defer: discard XFreePixmap(gDisplay, pixmap)
  let gc = XCreateGC(gDisplay, pixmap, 0, nil)
  if gc == nil: return false
  defer: discard XFreeGC(gDisplay, gc)
  let image = XCreateImage(gDisplay, gVisual, 32, ZPixmap.cint, 0,
    cast[pointer](pixels), w.cuint, h.cuint, 32, (w * 4).cint)
  if image == nil: return false
  defer:
    image.data = nil
    discard XFree(cast[pointer](image))
  when HostIsLittleEndian:
    let hostOrder = LSBFirst
  else:
    let hostOrder = MSBFirst
  if image.bitsPerPixel != 32 or image.byteOrder != hostOrder:
    return false
  discard XPutImage(gDisplay, pixmap, gc, image, 0, 0, 0, 0, w.cuint, h.cuint)
  let source = XRenderCreatePicture(gDisplay, pixmap, sourceFormat, 0, nil)
  if source == None: return false
  defer: XRenderFreePicture(gDisplay, source)
  let dest = XRenderCreatePicture(gDisplay, gBackPixmap, destFormat, 0, nil)
  if dest == None: return false
  defer: XRenderFreePicture(gDisplay, dest)
  if rgbaClipActive:
    XRenderSetPictureClipRectangles(gDisplay, dest, 0, 0, addr rgbaClip, 1)
  let cw = min(w, dst.w)
  let ch = min(h, dst.h)
  mixFrame(8); mixFrame(dst.x); mixFrame(dst.y)
  mixFrame(w); mixFrame(h); mixFrame(cw); mixFrame(ch)
  for i in 0 ..< w * h: mixFrame(pixels[i].uint64)
  XRenderComposite(gDisplay, 3, source, None, dest, 0, 0, 0, 0,
    dst.x.cint, dst.y.cint, cw.cuint, ch.cuint) # PictOpOver
  true

proc x11BlitRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                 dst: coords.Rect; format: RGBAFormat): bool =
  if pixels == nil or w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0: return false
  if format == RGBAFormat.argbPremultiplied:
    return x11BlendRGBA(pixels, w, h, dst)
  if gDisplay == nil or gBackPixmap == None or gBlitVerdict < 0: return false
  if pixels == nil or w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0: return false

  var img = XCreateImage(gDisplay, gVisual, gDepth.cuint, ZPixmap.cint, 0,
                         cast[pointer](pixels), w.cuint, h.cuint, 32, 0)
  if img == nil:
    gBlitVerdict = -1
    return false

  # What came in is one `uint32` per pixel in this machine's byte order, so
  # the server has to want exactly that: 32 bits to a pixel, and the same end
  # of the word first. Both hold on every ordinary desktop -- the depth-24
  # TrueColor visual nearly everything has is padded to 32 bits a pixel, and
  # a client almost always talks to a server on its own machine. Where they
  # do not hold there is no fix worth having here, so the answer is no, once,
  # and the caller draws whatever it draws when there is no picture.
  let hostOrder = (if HostIsLittleEndian: LSBFirst else: MSBFirst).cint
  if img.bitsPerPixel != 32 or img.byteOrder != hostOrder:
    img.data = nil
    discard XFree(cast[pointer](img))
    gBlitVerdict = -1
    return false
  gBlitVerdict = 1

  let cw = min(w, dst.w)
  let ch = min(h, dst.h)

  # Every pixel that lands has to reach the frame hash. The hash is what
  # decides whether the finished back buffer is worth copying to the window,
  # and two different pictures of one size in one place are the same frame to
  # a hash that only saw the rectangle -- the second one would never appear.
  # Walking the buffer costs a fraction of sending it to the server, which is
  # the very next thing that happens to it.
  mixFrame(7); mixFrame(dst.x); mixFrame(dst.y)
  mixFrame(w); mixFrame(h); mixFrame(cw); mixFrame(ch)
  for i in 0 ..< w * h: mixFrame(pixels[i].uint64)

  discard XPutImage(gDisplay, gBackPixmap, gGC, img, 0, 0,
                    dst.x.cint, dst.y.cint, cw.cuint, ch.cuint)

  # `XDestroyImage` is a C macro, not a symbol to bind, and it frees the
  # pixels along with the struct -- but the pixels are the caller's and it
  # still wants them. Letting go of them first leaves `XFree` exactly what
  # `XCreateImage` allocated, which is the struct.
  img.data = nil
  discard XFree(cast[pointer](img))
  result = true

proc x11DrawRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                 dst: coords.Rect; format: RGBAFormat): bool =
  if pixels == nil or w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0:
    return false
  if w == dst.w and h == dst.h:
    return x11BlitRGBA(pixels, w, h, dst, format)
  var resized: seq[uint32]
  try:
    resized = resizedRGBA(pixels, w, h, dst.w, dst.h,
      preserveAlpha = format == RGBAFormat.argbPremultiplied)
  except:
    return false # cannot happen: the sizes were checked above
  x11BlitRGBA(cast[ptr UncheckedArray[uint32]](unsafeAddr resized[0]),
              dst.w, dst.h, dst, format)

proc x11SetCursor(c: CursorKind) =
  let shape = case c
    of curDefault, curArrow: XC_left_ptr
    of curIbeam: XC_xterm
    of curWait: XC_watch
    of curCrosshair: XC_crosshair
    of curHand: XC_hand2
    of curSizeNS: XC_sb_v_double_arrow
    of curSizeWE: XC_sb_h_double_arrow
  let cur = XCreateFontCursor(gDisplay, shape)
  discard XDefineCursor(gDisplay, gWindow, cur)

proc x11SetWindowTitle(title: string) =
  var t = title
  discard XStoreName(gDisplay, gWindow, cstr(t))

# ---- Input hook implementations ----

proc x11PollEvent(e: var input.Event; flags: set[InputFlag]): bool =
  drainXEvents()
  if eventQueue.len > 0:
    e = eventQueue[0]
    eventQueue.delete(0)
    return true
  return false

proc x11WaitEvent(e: var input.Event; timeoutMs: int;
                  flags: set[InputFlag]): bool =
  if eventQueue.len > 0:
    e = eventQueue[0]
    eventQueue.delete(0)
    return true
  if x11PollEvent(e, flags): return true
  if takeInterrupt():
    drainWakePipe()
    return false

  # Block on the X11 connection fd (and the wake pipe) using select().
  let xfd = ConnectionNumber(gDisplay)
  var fds {.noinit.}: XFdSet
  xFdZero(addr fds)
  xFdSet(xfd, addr fds)
  var nfds = xfd + 1
  if gWakeRead >= 0:
    xFdSet(gWakeRead, addr fds)
    nfds = max(nfds, gWakeRead + 1)

  if timeoutMs < 0:
    discard xSelect(nfds, addr fds, nil, nil, nil)
  else:
    var tv = XTimeval(tv_sec: (timeoutMs div 1000).clong,
                      tv_usec: ((timeoutMs mod 1000) * 1000).clong)
    discard xSelect(nfds, addr fds, nil, nil, addr tv)

  # select() returned -- drain whatever arrived
  drainWakePipe()
  drainXEvents()
  if eventQueue.len > 0:
    e = eventQueue[0]
    eventQueue.delete(0)
    return true  # a pending interrupt stays set for the next call
  discard takeInterrupt()
  return false

proc x11GetClipboardText(): string =
  result = ""
  discard XConvertSelection(gDisplay, gClipboard, gUtf8String,
    gClipProperty, gWindow, CurrentTime)
  discard XFlush(gDisplay)
  # Wait for SelectionNotify (with timeout)
  let deadline = getTicks() + 500  # 500ms timeout
  while getTicks() < deadline:
    if XPending(gDisplay) > 0:
      var xev {.noinit.}: XEvent
      discard XNextEvent(gDisplay, addr xev)
      if xev.theType == SelectionNotify:
        if xev.xselection.property != None:
          var actualType {.noinit.}: Atom
          var actualFormat {.noinit.}: cint
          var nitems {.noinit.}: culong
          var bytesAfter {.noinit.}: culong
          var data {.noinit.}: pointer
          discard XGetWindowProperty(gDisplay, gWindow, gClipProperty,
            0, 1024*1024, 1, 0, # delete=True, AnyPropertyType
            addr actualType, addr actualFormat,
            addr nitems, addr bytesAfter, addr data)
          if data != nil:
            result = $cast[cstring](data)
            discard XFree(data)
        return
      else:
        dispatchXEvent(xev)
    else:
      sleepMs(5)

proc x11PutClipboardText(text: string) =
  gClipboardText = text
  discard XSetSelectionOwner(gDisplay, gClipboard, gWindow, CurrentTime)

proc x11GetTicks(): int =
  # Use POSIX clock
  var ts {.noinit.}: Timespec
  discard clock_gettime(0.ClockId, ts)  # CLOCK_REALTIME = 0
  result = int(ts.tv_sec.int64 * 1000 + ts.tv_nsec.int64 div 1_000_000)

proc x11Delay(ms: int) =
  # Drain events during delay to stay responsive
  let deadline = x11GetTicks() + ms
  while true:
    let now = x11GetTicks()
    if now >= deadline: break
    drainXEvents()
    sleepMs(min(deadline - now, 10))

proc x11InterruptWaitEvent() {.gcsafe.} =
  if raiseInterrupt() and gWakeWrite >= 0:
    var b = 'w'
    discard c_write(gWakeWrite, addr b, 1)  # EAGAIN: pipe full, already awake

proc x11QuitRequest() =
  if gDisplay != nil:
    if gXic != nil: XDestroyIC(gXic)
    if gXim != nil: discard XCloseIM(gXim)
    discard XDestroyWindow(gDisplay, gWindow)
    discard XCloseDisplay(gDisplay)


# ---- Init ----

proc initX11Driver*() =
  windowRelays = WindowRelays(
    createWindow: x11CreateWindow, getWindowLayout: x11GetWindowLayout,
    refresh: x11Refresh,
    saveState: x11SaveState, restoreState: x11RestoreState,
    setClipRect: x11SetClipRect, setCursor: x11SetCursor,
    setWindowTitle: x11SetWindowTitle)
  fontRelays = FontRelays(
    openFont: x11OpenFont, closeFont: x11CloseFont,
    getFontMetrics: x11GetFontMetrics, measureText: x11MeasureText,
    drawText: x11DrawText, drawMeasuredText: x11DrawMeasuredText,
    renderText: x11RenderText)
  drawRelays = DrawRelays(
    fillRect: x11FillRect, drawLine: x11DrawLine, drawPoint: x11DrawPoint,
    blitRGBA: x11BlitRGBA, drawRGBA: x11DrawRGBA)
    # No `loadImage` here, and so no `imageSize` either: this driver does not
    # decode pictures. `blitRGBA` is how one gets on the screen -- whoever
    # can turn a file into pixels hands them over and gets the clip rectangle
    # and the frame's dirty tracking of this driver for free.
  inputRelays = InputRelays(
    pollEvent: x11PollEvent, waitEvent: x11WaitEvent,
    interruptWaitEvent: x11InterruptWaitEvent,
    getTicks: x11GetTicks, sleep: x11Delay,
    shutdown: x11QuitRequest)
  openWakePipe()
  clipboardRelays = ClipboardRelays(
    getText: x11GetClipboardText, putText: x11PutClipboardText)

proc attachSiwinSurface*(display: pointer; window: uint64; width, height: int) =
  ## Borrow Siwin's X11 connection/window, retaining native Xft/XRender drawing.
  if gDisplay != display or gWindow != XID(window) or gGC == nil:
    gDisplay = display
    gWindow = XID(window)
    gScreen = XDefaultScreen(display)
    gVisual = XDefaultVisual(display, gScreen)
    gColormap = XDefaultColormap(display, gScreen)
    gDepth = XDefaultDepth(display, gScreen)
    gGC = XCreateGC(display, gWindow, 0, nil)
  if gWidth != width.cint or gHeight != height.cint or gBackPixmap == None:
    let previousPixmap = gBackPixmap
    let previousDraw = gXftDraw
    let previousWidth = gWidth
    let previousHeight = gHeight
    gBackPixmap = None
    gXftDraw = nil
    gWidth = width.cint
    gHeight = height.cint
    recreateBackBuffer()
    if previousPixmap != None:
      let copyGC = XCreateGC(gDisplay, gBackPixmap, 0, nil)
      discard XCopyArea(gDisplay, previousPixmap, gBackPixmap, copyGC, 0, 0,
        min(previousWidth, gWidth).cuint, min(previousHeight, gHeight).cuint, 0, 0)
      discard XFreeGC(gDisplay, copyGC)
      XftDrawDestroy(previousDraw)
      discard XFreePixmap(gDisplay, previousPixmap)

proc presentSiwinSurface*() =
  ## Repaint exposed areas even when the application's frame hash is unchanged.
  if gDisplay != nil and gBackPixmap != None:
    discard XCopyArea(gDisplay, gBackPixmap, gWindow, gGC, 0, 0,
      gWidth.cuint, gHeight.cuint, 0, 0)
    discard XFlush(gDisplay)

proc detachSiwinSurface*() =
  ## Release our drawing resources without closing Siwin's borrowed connection.
  if gDisplay != nil:
    for font in fonts.mitems:
      if font.xftFont != nil: XftFontClose(gDisplay, font.xftFont)
      font.xftFont = nil
    if gXftDraw != nil: XftDrawDestroy(gXftDraw)
    if gBackPixmap != None: discard XFreePixmap(gDisplay, gBackPixmap)
    if gGC != nil: discard XFreeGC(gDisplay, gGC)
  fonts.setLen(0)
  gXftDraw = nil
  gBackPixmap = None
  gGC = nil
  gDisplay = nil
  gWindow = None
  gWidth = 0
  gHeight = 0
