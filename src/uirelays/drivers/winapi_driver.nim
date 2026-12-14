# WinAPI (GDI) backend driver. Sets all hooks from core/input and core/screen.
# Uses a double-buffered GDI approach: draw to an off-screen bitmap,
# BitBlt to window on refresh.

import ../coords, ../input, ../screen, ../waitinterrupt
import std/[widestrs, strutils, os]

{.passL: "-lgdi32 -luser32 -lkernel32".}

when defined(nimony):
  {.feature: "lenientnils".}
  {.feature: "assumeSync".}
  import std/syncio # `quit`, `readFile`
  {.pragma: canRaise, raises.}
else:
  {.pragma: canRaise.}

proc toWide(s: string): WideCStringObj =
  # Nimony strings have no terminating zero; `newWideCString` needs a `var string`.
  var t = s
  result = newWideCString(t)

# ---- Win32 type definitions ----

type
  UINT = uint32
  DWORD = uint32
  LONG = int32
  BOOL = int32
  BYTE = uint8
  WORD = uint16
  WPARAM = uint
  LPARAM = int
  LRESULT = int
  ATOM = WORD
  HANDLE = pointer
  HWND = HANDLE
  HDC = HANDLE
  HINSTANCE = HANDLE
  HBRUSH = HANDLE
  HBITMAP = HANDLE
  HFONT = HANDLE
  HCURSOR = HANDLE
  HICON = HANDLE
  HGDIOBJ = HANDLE
  HMENU = HANDLE
  HRGN = HANDLE
  HGLOBAL = HANDLE
  COLORREF = DWORD

  WNDCLASSEXW {.pure.} = object
    cbSize: UINT
    style: UINT
    lpfnWndProc: proc (hwnd: HWND; msg: UINT; wp: WPARAM; lp: LPARAM): LRESULT {.stdcall.}
    cbClsExtra: int32
    cbWndExtra: int32
    hInstance: HINSTANCE
    hIcon: HICON
    hCursor: HCURSOR
    hbrBackground: HBRUSH
    lpszMenuName: ptr uint16
    lpszClassName: ptr uint16
    hIconSm: HICON

  MSG {.pure.} = object
    hwnd: HWND
    message: UINT
    wParam: WPARAM
    lParam: LPARAM
    time: DWORD
    x: LONG
    y: LONG

  WINAPIPOINT {.pure.} = object
    x, y: LONG

  WINAPIRECT {.pure.} = object
    left, top, right, bottom: LONG

  BITMAPINFOHEADER {.pure.} = object
    biSize: DWORD
    biWidth: LONG
    biHeight: LONG
    biPlanes: uint16
    biBitCount: uint16
    biCompression: DWORD
    biSizeImage: DWORD
    biXPelsPerMeter: LONG
    biYPelsPerMeter: LONG
    biClrUsed: DWORD
    biClrImportant: DWORD

  BITMAPINFO {.pure.} = object
    ## The colour table after the header is what a palettised bitmap needs and
    ## a 32-bit `BI_RGB` one does not, so the one entry here is only there to
    ## make the struct the shape the API expects.
    bmiHeader: BITMAPINFOHEADER
    bmiColors: array[1, DWORD]

  PAINTSTRUCT {.pure.} = object
    hdc: HDC
    fErase: BOOL
    rcPaint: WINAPIRECT
    fRestore: BOOL
    fIncUpdate: BOOL
    rgbReserved: array[32, BYTE]

  TEXTMETRICW {.pure.} = object
    tmHeight: LONG
    tmAscent: LONG
    tmDescent: LONG
    tmInternalLeading: LONG
    tmExternalLeading: LONG
    tmAveCharWidth: LONG
    tmMaxCharWidth: LONG
    tmWeight: LONG
    tmOverhang: LONG
    tmDigitizedAspectX: LONG
    tmDigitizedAspectY: LONG
    tmFirstChar: uint16
    tmLastChar: uint16
    tmDefaultChar: uint16
    tmBreakChar: uint16
    tmItalic: BYTE
    tmUnderlined: BYTE
    tmStruckOut: BYTE
    tmPitchAndFamily: BYTE
    tmCharSet: BYTE

  SIZE {.pure.} = object
    cx, cy: LONG

# ---- Win32 constants ----

const
  CS_HREDRAW = 0x0002'u32
  CS_VREDRAW = 0x0001'u32
  WS_OVERLAPPEDWINDOW = 0x00CF0000'u32
  WS_VISIBLE = 0x10000000'u32

  WM_DESTROY = 0x0002'u32
  WM_SIZE = 0x0005'u32
  WM_PAINT = 0x000F'u32
  WM_CLOSE = 0x0010'u32
  WM_QUIT = 0x0012'u32
  WM_ERASEBKGND = 0x0014'u32
  WM_KEYDOWN = 0x0100'u32
  WM_KEYUP = 0x0101'u32
  WM_CHAR = 0x0102'u32
  WM_MOUSEMOVE = 0x0200'u32
  WM_LBUTTONDOWN = 0x0201'u32
  WM_LBUTTONUP = 0x0202'u32
  WM_RBUTTONDOWN = 0x0204'u32
  WM_RBUTTONUP = 0x0205'u32
  WM_MBUTTONDOWN = 0x0207'u32
  WM_MBUTTONUP = 0x0208'u32
  WM_MOUSEWHEEL = 0x020A'u32
  WM_SETFOCUS = 0x0007'u32
  WM_KILLFOCUS = 0x0008'u32
  WM_DPICHANGED = 0x02E0'u32

  PM_REMOVE = 0x0001'u32
  INFINITE = 0xFFFFFFFF'u32

  MK_LBUTTON = 0x0001'u32
  MK_RBUTTON = 0x0002'u32
  MK_MBUTTON = 0x0010'u32

  SW_SHOW = 5'i32
  SW_MAXIMIZE = 3'i32
  TRANSPARENT = 1
  OPAQUE = 2

# NIMONY-BUG(nimony-bugs-llms#894): Nimony cannot evaluate an integer cast to a
# pointer at compile time, so the cursor IDs are `let` there.
when defined(nimony):
  let
    IDC_ARROW = cast[ptr uint16](32512)
    IDC_IBEAM = cast[ptr uint16](32513)
    IDC_WAIT = cast[ptr uint16](32514)
    IDC_CROSS = cast[ptr uint16](32515)
    IDC_HAND = cast[ptr uint16](32649)
    IDC_SIZENS = cast[ptr uint16](32645)
    IDC_SIZEWE = cast[ptr uint16](32644)
else:
  const
    IDC_ARROW = cast[ptr uint16](32512)
    IDC_IBEAM = cast[ptr uint16](32513)
    IDC_WAIT = cast[ptr uint16](32514)
    IDC_CROSS = cast[ptr uint16](32515)
    IDC_HAND = cast[ptr uint16](32649)
    IDC_SIZENS = cast[ptr uint16](32645)
    IDC_SIZEWE = cast[ptr uint16](32644)

const
  SRCCOPY = 0x00CC0020'u32
  BI_RGB = 0'u32          ## uncompressed, and for 32 bits a pixel that is
                          ## one `0x00RRGGBB` word each -- what `blitRGBA` has
  DIB_RGB_COLORS = 0'u32


  VK_BACK = 0x08'u32
  VK_TAB = 0x09'u32
  VK_RETURN = 0x0D'u32
  VK_ESCAPE = 0x1B'u32
  VK_SPACE = 0x20'u32
  VK_DELETE = 0x2E'u32
  VK_INSERT = 0x2D'u32
  VK_LEFT = 0x25'u32
  VK_UP = 0x26'u32
  VK_RIGHT = 0x27'u32
  VK_DOWN = 0x28'u32
  VK_PRIOR = 0x21'u32  # Page Up
  VK_NEXT = 0x22'u32   # Page Down
  VK_HOME = 0x24'u32
  VK_END = 0x23'u32
  VK_CAPITAL = 0x14'u32
  VK_F1 = 0x70'u32
  VK_F12 = 0x7B'u32
  VK_OEM_PLUS = 0xBB'u32
  VK_OEM_COMMA = 0xBC'u32
  VK_OEM_MINUS = 0xBD'u32
  VK_OEM_PERIOD = 0xBE'u32
  VK_OEM_2 = 0xBF'u32
  VK_SHIFT = 0x10'u32
  VK_CONTROL = 0x11'u32
  VK_MENU = 0x12'u32   # Alt

  FW_NORMAL = 400'i32
  DEFAULT_CHARSET = 1'u8
  OUT_TT_PRECIS = 4'u32
  CLIP_DEFAULT_PRECIS = 0'u32
  CLEARTYPE_QUALITY = 5'u32
  FF_DONTCARE = 0'u32
  DEFAULT_PITCH = 0'u32

  CF_UNICODETEXT = 13'u32
  GMEM_MOVEABLE = 0x0002'u32

  WAIT_TIMEOUT = 258'u32
  WAIT_OBJECT_0 = 0'u32
  QS_ALLINPUT = 0x04FF'u32

# ---- Win32 API imports ----

proc GetModuleHandleW(lpModuleName: ptr uint16): HINSTANCE
  {.stdcall, dynlib: "kernel32", importc.}
proc GetLastError(): DWORD
  {.stdcall, dynlib: "kernel32", importc.}
proc GetTickCount(): DWORD
  {.stdcall, dynlib: "kernel32", importc.}
proc Sleep(dwMilliseconds: DWORD)
  {.stdcall, dynlib: "kernel32", importc.}
proc CreateEventW(lpEventAttributes: pointer; bManualReset, bInitialState: BOOL;
                  lpName: ptr uint16): HANDLE
  {.stdcall, dynlib: "kernel32", importc.}
proc SetEvent(hEvent: HANDLE): BOOL
  {.stdcall, dynlib: "kernel32", importc, gcsafe.}
proc GlobalAlloc(uFlags: UINT; dwBytes: uint): HGLOBAL
  {.stdcall, dynlib: "kernel32", importc.}
proc GlobalLock(hMem: HGLOBAL): pointer
  {.stdcall, dynlib: "kernel32", importc.}
proc GlobalUnlock(hMem: HGLOBAL): BOOL
  {.stdcall, dynlib: "kernel32", importc.}
proc GlobalSize(hMem: HGLOBAL): uint
  {.stdcall, dynlib: "kernel32", importc.}

proc RegisterClassExW(lpwcx: ptr WNDCLASSEXW): ATOM
  {.stdcall, dynlib: "user32", importc.}
proc CreateWindowExW(dwExStyle: DWORD; lpClassName, lpWindowName: ptr uint16;
  dwStyle: DWORD; x, y, nWidth, nHeight: int32;
  hWndParent: HWND; hMenu: HMENU; hInstance: HINSTANCE;
  lpParam: pointer): HWND
  {.stdcall, dynlib: "user32", importc.}
proc ShowWindow(hWnd: HWND; nCmdShow: int32): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc UpdateWindow(hWnd: HWND): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc DestroyWindow(hWnd: HWND): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc PostQuitMessage(nExitCode: int32)
  {.stdcall, dynlib: "user32", importc.}
proc DefWindowProcW(hWnd: HWND; msg: UINT; wParam: WPARAM; lParam: LPARAM): LRESULT
  {.stdcall, dynlib: "user32", importc.}
proc PeekMessageW(lpMsg: ptr MSG; hWnd: HWND; wMsgFilterMin, wMsgFilterMax: UINT;
  wRemoveMsg: UINT): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc TranslateMessage(lpMsg: ptr MSG): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc DispatchMessageW(lpMsg: ptr MSG): LRESULT
  {.stdcall, dynlib: "user32", importc.}
proc GetClientRect(hWnd: HWND; lpRect: ptr WINAPIRECT): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc InvalidateRect(hWnd: HWND; lpRect: ptr WINAPIRECT; bErase: BOOL): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc BeginPaint(hWnd: HWND; lpPaint: ptr PAINTSTRUCT): HDC
  {.stdcall, dynlib: "user32", importc.}
proc EndPaint(hWnd: HWND; lpPaint: ptr PAINTSTRUCT): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc GetDC(hWnd: HWND): HDC
  {.stdcall, dynlib: "user32", importc.}
proc ReleaseDC(hWnd: HWND; hDC: HDC): int32
  {.stdcall, dynlib: "user32", importc.}
proc SetWindowTextW(hWnd: HWND; lpString: ptr uint16): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc LoadCursorW(hInstance: HINSTANCE; lpCursorName: ptr uint16): HCURSOR
  {.stdcall, dynlib: "user32", importc.}
proc LoadIconW(hInstance: HINSTANCE; lpIconName: ptr uint16): HICON
  {.stdcall, dynlib: "user32", importc.}
proc SetCursorWin(hCursor: HCURSOR): HCURSOR
  {.stdcall, dynlib: "user32", importc: "SetCursor".}
proc GetKeyState(nVirtKey: int32): int16
  {.stdcall, dynlib: "user32", importc.}
proc OpenClipboard(hWndNewOwner: HWND): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc CloseClipboard(): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc EmptyClipboard(): BOOL
  {.stdcall, dynlib: "user32", importc.}
proc GetClipboardData(uFormat: UINT): HANDLE
  {.stdcall, dynlib: "user32", importc.}
proc SetClipboardData(uFormat: UINT; hMem: HANDLE): HANDLE
  {.stdcall, dynlib: "user32", importc.}
proc MsgWaitForMultipleObjects(nCount: DWORD; pHandles: pointer;
  fWaitAll: BOOL; dwMilliseconds: DWORD; dwWakeMask: DWORD): DWORD
  {.stdcall, dynlib: "user32", importc.}

proc CreateCompatibleDC(hdc: HDC): HDC
  {.stdcall, dynlib: "gdi32", importc.}
proc CreateCompatibleBitmap(hdc: HDC; cx, cy: int32): HBITMAP
  {.stdcall, dynlib: "gdi32", importc.}
proc SelectObject(hdc: HDC; h: HGDIOBJ): HGDIOBJ
  {.stdcall, dynlib: "gdi32", importc.}
proc DeleteObject(ho: HGDIOBJ): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc DeleteDC(hdc: HDC): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc BitBlt(hdc: HDC; x, y, cx, cy: int32; hdcSrc: HDC;
  x1, y1: int32; rop: DWORD): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc SetBkMode(hdc: HDC; mode: int32): int32
  {.stdcall, dynlib: "gdi32", importc.}
proc SetBkColor(hdc: HDC; color: COLORREF): COLORREF
  {.stdcall, dynlib: "gdi32", importc.}
proc SetTextColor(hdc: HDC; color: COLORREF): COLORREF
  {.stdcall, dynlib: "gdi32", importc.}
proc TextOutW(hdc: HDC; x, y: int32; lpString: ptr uint16; c: int32): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc GdiFlush(): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc GetTextExtentPoint32W(hdc: HDC; lpString: ptr uint16; c: int32;
  lpSize: ptr SIZE): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc GetTextMetricsW(hdc: HDC; lptm: ptr TEXTMETRICW): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc CreateFontW(cHeight, cWidth, cEscapement, cOrientation, cWeight: int32;
  bItalic, bUnderline, bStrikeOut: DWORD;
  iCharSet: DWORD; iOutPrecision, iClipPrecision, iQuality: DWORD;
  iPitchAndFamily: DWORD; pszFaceName: ptr uint16): HFONT
  {.stdcall, dynlib: "gdi32", importc.}
proc CreateSolidBrush(color: COLORREF): HBRUSH
  {.stdcall, dynlib: "gdi32", importc.}
proc FillRectGdi(hDC: HDC; lprc: ptr WINAPIRECT; hbr: HBRUSH): int32
  {.stdcall, dynlib: "user32", importc: "FillRect".}
proc MoveToEx(hdc: HDC; x, y: int32; lppt: ptr WINAPIPOINT): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc LineTo(hdc: HDC; x, y: int32): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc CreatePen(iStyle, cWidth: int32; color: COLORREF): HGDIOBJ
  {.stdcall, dynlib: "gdi32", importc.}
proc SetPixel(hdc: HDC; x, y: int32; color: COLORREF): COLORREF
  {.stdcall, dynlib: "gdi32", importc.}
proc StretchDIBits(hdc: HDC; xDest, yDest, destW, destH: int32;
  xSrc, ySrc, srcW, srcH: int32; lpBits: pointer; lpbmi: pointer;
  iUsage: uint32; rop: DWORD): int32
  {.stdcall, dynlib: "gdi32", importc.}
proc SaveDC(hdc: HDC): int32
  {.stdcall, dynlib: "gdi32", importc.}
type BlendFunction {.bycopy.} = object
  operation, flags, alpha, format: uint8

proc AlphaBlend(dst: HDC; x, y, w, h: int32; src: HDC;
                sx, sy, sw, sh: int32; blend: BlendFunction): BOOL
  {.stdcall, dynlib: "msimg32", importc.}
proc CreateDIBSection(dc: HDC; info: ptr BITMAPINFO; usage: UINT;
                      bits: ptr pointer; section: HANDLE; offset: DWORD): HBITMAP
  {.stdcall, dynlib: "gdi32", importc.}
proc RestoreDC(hdc: HDC; nSavedDC: int32): BOOL
  {.stdcall, dynlib: "gdi32", importc.}
proc IntersectClipRect(hdc: HDC; left, top, right, bottom: int32): int32
  {.stdcall, dynlib: "gdi32", importc.}
proc SelectClipRgn(hdc: HDC; hrgn: HRGN): int32
  {.stdcall, dynlib: "gdi32", importc.}
proc CreateRectRgn(x1, y1, x2, y2: int32): HRGN
  {.stdcall, dynlib: "gdi32", importc.}
proc AddFontResourceExW(name: ptr uint16; fl: DWORD; res: pointer): int32
  {.stdcall, dynlib: "gdi32", importc.}
proc RemoveFontResourceExW(name: ptr uint16; fl: DWORD; res: pointer): BOOL
  {.stdcall, dynlib: "gdi32", importc.}

# ---- Helpers ----

proc rgb(c: screen.Color): COLORREF {.inline.} =
  COLORREF(c.r.uint32 or (c.g.uint32 shl 8) or (c.b.uint32 shl 16))

proc loWord(lp: LPARAM): int {.inline.} = int(lp and 0xFFFF)
proc hiWord(lp: LPARAM): int {.inline.} = int((lp shr 16) and 0xFFFF)
proc signedHiWord(wp: WPARAM): int {.inline.} =
  ## For WM_MOUSEWHEEL: wParam high word is signed
  cast[int16](uint16((wp shr 16) and 0xFFFF)).int

# ---- Font handle management ----

type
  FontSlot = object
    hFont: HFONT
    metrics: FontMetrics
    faceName: string
    size: int
    registeredPath: string

var fonts: seq[FontSlot]

proc getFontHandle(f: screen.Font): HFONT {.inline.} =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len: fonts[idx].hFont
  else: nil

# ---- Driver state ----

var
  gHwnd: HWND
  gHinstance: HINSTANCE
  gBackDC: HDC        # off-screen DC for double buffering
  gBackBmp: HBITMAP   # off-screen bitmap
  gOldBmp: HGDIOBJ    # original bitmap selected into gBackDC
  gWidth, gHeight: int32
  gQuitFlag: bool
  gSavedClipRgn: HRGN
  gUiScale: int = 100

# Event queue: WndProc pushes events, pollEvent/waitEvent consumes them
var eventQueue: seq[input.Event]

proc pushEvent(e: input.Event) =
  eventQueue.add e

# ---- Display density ----

const LOGPIXELSX = 88.int32

proc GetDeviceCaps(hdc: HDC; index: int32): int32
  {.stdcall, dynlib: "gdi32", importc.}

proc uiScaleFromDpi(dpi: int): int {.inline.} =
  ## 96 dpi is Windows' 100%; the usual steps are 120, 144 and 192 dpi, which
  ## come out as exactly 125, 150 and 200 percent.
  if dpi <= 0: 100 else: max(100, dpi * 100 div 96)

proc currentUiScale(): int =
  ## The process is per-monitor DPI aware, so window coordinates are physical
  ## pixels and nothing on the way to the screen scales the drawing -- the
  ## monitor's DPI has to land in `uiScale`.
  if gHwnd != nil:
    try:
      proc GetDpiForWindow(hwnd: HWND): UINT
        {.stdcall, dynlib: "user32", importc.}
      return uiScaleFromDpi(GetDpiForWindow(gHwnd).int)
    except: discard
  # Before Windows 10 1607 there is only the one system-wide DPI.
  let dc = GetDC(nil)
  if dc != nil:
    let dpi = GetDeviceCaps(dc, LOGPIXELSX).int
    discard ReleaseDC(nil, dc)
    return uiScaleFromDpi(dpi)
  result = 100

# ---- Back-buffer management ----

proc recreateBackBuffer() =
  let screenDC = GetDC(gHwnd)
  let newBmp = CreateCompatibleBitmap(screenDC, gWidth, gHeight)
  if gBackDC == nil:
    gBackDC = CreateCompatibleDC(screenDC)
  if gBackBmp != nil:
    discard SelectObject(gBackDC, cast[HGDIOBJ](newBmp))
    discard DeleteObject(cast[HGDIOBJ](gBackBmp))
  else:
    gOldBmp = SelectObject(gBackDC, cast[HGDIOBJ](newBmp))
  gBackBmp = newBmp
  # Clear to opaque black -- CreateCompatibleBitmap inits to all zeros which
  # DWM interprets as fully transparent on 32-bit displays.
  var rc = WINAPIRECT(left: 0, top: 0, right: gWidth, bottom: gHeight)
  let blackBrush = CreateSolidBrush(0x00000000'u32)
  discard FillRectGdi(gBackDC, addr rc, blackBrush)
  discard DeleteObject(cast[HGDIOBJ](blackBrush))
  discard ReleaseDC(gHwnd, screenDC)

# ---- WndProc ----

proc translateVK(vk: WPARAM): input.KeyCode =
  let vk = vk.uint32
  if vk >= ord('A').uint32 and vk <= ord('Z').uint32:
    return input.KeyCode(ord(KeyA) + (vk.int - ord('A')))
  if vk >= ord('0').uint32 and vk <= ord('9').uint32:
    return input.KeyCode(ord(Key0) + (vk.int - ord('0')))
  if vk >= VK_F1 and vk <= VK_F12:
    return input.KeyCode(ord(KeyF1) + (vk.int - VK_F1.int))
  case vk
  of VK_RETURN: KeyEnter
  of VK_SPACE: KeySpace
  of VK_ESCAPE: KeyEsc
  of VK_TAB: KeyTab
  of VK_BACK: KeyBackspace
  of VK_DELETE: KeyDelete
  of VK_INSERT: KeyInsert
  of VK_LEFT: KeyLeft
  of VK_RIGHT: KeyRight
  of VK_UP: KeyUp
  of VK_DOWN: KeyDown
  of VK_PRIOR: KeyPageUp
  of VK_NEXT: KeyPageDown
  of VK_HOME: KeyHome
  of VK_END: KeyEnd
  of VK_CAPITAL: KeyCapslock
  of VK_OEM_COMMA: KeyComma
  of VK_OEM_PERIOD: KeyPeriod
  of VK_OEM_2: KeySlash
  of VK_OEM_MINUS: KeyMinus
  of VK_OEM_PLUS: KeyEqual
  else: KeyNone

proc getModifiers(): set[Modifier] =
  result = {}
  if GetKeyState(VK_SHIFT.int32) < 0: result.incl ShiftPressed
  if GetKeyState(VK_CONTROL.int32) < 0: result.incl CtrlPressed
  if GetKeyState(VK_MENU.int32) < 0: result.incl AltPressed

var lastClickTime: DWORD
var lastClickX, lastClickY: int
var clickCount: int

proc pumpMessages() =
  ## Drain Win32 message queue. Must be called frequently to prevent
  ## the "Not Responding" ghost window (Windows triggers it after ~5s
  ## of not processing sent messages).
  var msg {.noinit.}: MSG
  while PeekMessageW(addr msg, nil, 0, 0, PM_REMOVE) != 0:
    discard TranslateMessage(addr msg)
    discard DispatchMessageW(addr msg)
    if msg.message == WM_QUIT:
      pushEvent(input.Event(kind: QuitEvent))

proc wndProc(hwnd: HWND; msg: UINT; wp: WPARAM; lp: LPARAM): LRESULT {.stdcall.} =
  # Capture gHwnd from the first message -- WM_SIZE etc. arrive
  # during CreateWindowExW, *before* it returns and assigns gHwnd.
  if gHwnd == nil and hwnd != nil:
    gHwnd = hwnd
  case msg
  of WM_DESTROY:
    PostQuitMessage(0)
    pushEvent(input.Event(kind: QuitEvent))
    return 0

  of WM_CLOSE:
    pushEvent(input.Event(kind: WindowCloseEvent))
    return 0  # don't call DestroyWindow yet; let the app decide

  of WM_ERASEBKGND:
    return 1  # we handle erasing via double buffer

  of WM_SIZE:
    let newW = loWord(lp).int32
    let newH = hiWord(lp).int32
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
    return 0

  of WM_DPICHANGED:
    # Dragged to a monitor of another density. The window keeps its pixel size
    # -- so it stays physically the same -- and the app enlarges its own
    # drawing by the new `uiScale`.
    gUiScale = currentUiScale()
    var e = input.Event(kind: WindowMetricsEvent)
    e.x = gWidth
    e.y = gHeight
    e.scaleX = 1
    e.scaleY = 1
    e.uiScale = gUiScale
    pushEvent(e)
    return 0

  of WM_PAINT:
    var ps {.noinit.}: PAINTSTRUCT
    let hdc = BeginPaint(hwnd, addr ps)
    if gBackDC != nil:
      discard BitBlt(hdc, 0, 0, gWidth, gHeight, gBackDC, 0, 0, SRCCOPY)
    discard EndPaint(hwnd, addr ps)
    return 0

  of WM_KEYDOWN:
    var e = input.Event(kind: KeyDownEvent)
    e.key = translateVK(wp)
    e.mods = getModifiers()
    pushEvent(e)
    return 0

  of WM_KEYUP:
    var e = input.Event(kind: KeyUpEvent)
    e.key = translateVK(wp)
    e.mods = getModifiers()
    pushEvent(e)
    return 0

  of WM_CHAR:
    # wp is a UTF-16 code unit. For BMP characters, emit TextInputEvent.
    let ch = wp.uint16
    if ch >= 32 and ch != 127:
      var e = input.Event(kind: TextInputEvent)
      # Convert UTF-16 to UTF-8 into e.text[0..3]
      let codepoint = ch.uint32
      if codepoint < 0x80:
        e.text[0] = char(codepoint)
      elif codepoint < 0x800:
        e.text[0] = char(0xC0 or (codepoint shr 6))
        e.text[1] = char(0x80 or (codepoint and 0x3F))
      else:
        e.text[0] = char(0xE0 or (codepoint shr 12))
        e.text[1] = char(0x80 or ((codepoint shr 6) and 0x3F))
        e.text[2] = char(0x80 or (codepoint and 0x3F))
      pushEvent(e)
    return 0

  of WM_SETFOCUS:
    pushEvent(input.Event(kind: WindowFocusGainedEvent))
    return 0

  of WM_KILLFOCUS:
    pushEvent(input.Event(kind: WindowFocusLostEvent))
    return 0

  of WM_LBUTTONDOWN, WM_RBUTTONDOWN, WM_MBUTTONDOWN:
    var e = input.Event(kind: MouseDownEvent)
    e.x = loWord(lp)
    e.y = hiWord(lp)
    e.mods = getModifiers()
    case msg
    of WM_LBUTTONDOWN: e.button = LeftButton
    of WM_RBUTTONDOWN: e.button = RightButton
    else: e.button = MiddleButton
    # Track click count for double/triple click
    let now = GetTickCount()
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
    return 0

  of WM_LBUTTONUP, WM_RBUTTONUP, WM_MBUTTONUP:
    var e = input.Event(kind: MouseUpEvent)
    e.x = loWord(lp)
    e.y = hiWord(lp)
    case msg
    of WM_LBUTTONUP: e.button = LeftButton
    of WM_RBUTTONUP: e.button = RightButton
    else: e.button = MiddleButton
    pushEvent(e)
    return 0

  of WM_MOUSEMOVE:
    var e = input.Event(kind: MouseMoveEvent)
    e.x = loWord(lp)
    e.y = hiWord(lp)
    pushEvent(e)
    return 0

  of WM_MOUSEWHEEL:
    var e = input.Event(kind: MouseWheelEvent)
    let delta = signedHiWord(wp)
    e.y = delta div 120  # standard wheel delta
    var pt {.used.} = WINAPIPOINT(x: loWord(lp).LONG, y: hiWord(lp).LONG)
    # wheel coords are screen-relative; could ScreenToClient but
    # Nimedit only uses e.y for scroll direction
    pushEvent(e)
    return 0

  else:
    discard

  return DefWindowProcW(hwnd, msg, wp, lp)

# ---- Screen hook implementations ----

proc winCreateWindow(layout: var ScreenLayout; icon: pointer; iconLen: int) =
  # Seed the scale before there is a window: `CreateWindowExW` and `ShowWindow`
  # below both send WM_SIZE synchronously, and the event that lands in the
  # queue carries `gUiScale` with it. Left at the 100 default, that event
  # reaches the app one frame later and tells it the display is a 96 dpi one,
  # undoing the real scale this proc goes on to report.
  gUiScale = currentUiScale()
  gHinstance = GetModuleHandleW(nil)
  let className = toWide("NimEditWinAPI")

  var wc = WNDCLASSEXW()
  wc.cbSize = UINT(sizeof(WNDCLASSEXW))
  wc.style = CS_HREDRAW or CS_VREDRAW
  wc.lpfnWndProc = wndProc
  wc.hInstance = gHinstance
  # Resource ID 1 is the app icon when the binary was linked with a `.res`
  # -- `1 ICON "app.ico"` in the `.rc` the application compiled. Nil is fine
  # when no such resource was linked.
  wc.hIcon = LoadIconW(gHinstance, cast[ptr uint16](1))
  wc.hIconSm = LoadIconW(gHinstance, cast[ptr uint16](1))
  wc.hCursor = LoadCursorW(nil, IDC_ARROW)
  wc.lpszClassName = cast[ptr uint16](toWideCString(className))

  discard RegisterClassExW(addr wc)

  let title = toWide("NimEdit")
  gHwnd = CreateWindowExW(
    0,
    cast[ptr uint16](toWideCString(className)),
    cast[ptr uint16](toWideCString(title)),
    WS_OVERLAPPEDWINDOW or WS_VISIBLE,
    0x80000000'i32, 0x80000000'i32, # CW_USEDEFAULT
    (if layout.width < 0: 0x80000000'i32 else: layout.width.int32),
    (if layout.height < 0: 0x80000000'i32 else: layout.height.int32),
    nil, nil, gHinstance, nil)

  if gHwnd == nil:
    quit("CreateWindowExW failed")

  # A negative dimension is MaxWindowWidth/MaxWindowHeight. SW_MAXIMIZE is the
  # shell's own idea of how large a window may be, so it stops at the taskbar
  # instead of covering it -- this is not a fullscreen window. GetClientRect
  # below then reports whatever size that worked out to.
  let maximized = layout.width < 0 or layout.height < 0
  discard ShowWindow(gHwnd, if maximized: SW_MAXIMIZE else: SW_SHOW)
  discard UpdateWindow(gHwnd)

  var rc {.noinit.}: WINAPIRECT
  discard GetClientRect(gHwnd, addr rc)
  gWidth = rc.right - rc.left
  gHeight = rc.bottom - rc.top
  layout.width = gWidth
  layout.height = gHeight
  layout.scaleX = 1
  layout.scaleY = 1
  gUiScale = currentUiScale()
  layout.uiScale = gUiScale
  # The seed above is the system DPI, which is not this window's on a desktop
  # of mixed density -- only now can `GetDpiForWindow` be asked. Anything the
  # messages during creation already queued gets the same answer this call
  # hands back, so that no event ever contradicts it.
  for e in eventQueue.mitems:
    if e.kind == WindowMetricsEvent: e.uiScale = gUiScale

  recreateBackBuffer()

proc winGetWindowLayout(): ScreenLayout =
  gUiScale = currentUiScale()
  ScreenLayout(width: gWidth.int, height: gHeight.int,
               scaleX: 1, scaleY: 1, uiScale: gUiScale)

proc winRefresh() =
  discard InvalidateRect(gHwnd, nil, 0)
  discard UpdateWindow(gHwnd)

proc winSaveState() =
  # Save current clip region
  gSavedClipRgn = CreateRectRgn(0, 0, 0, 0)
  # GetClipRgn not easily available; we just reset to full on restore
  discard

proc winRestoreState() =
  # Restore by removing clip region
  if gBackDC != nil:
    discard SelectClipRgn(gBackDC, nil)
  if gSavedClipRgn != nil:
    discard DeleteObject(cast[HGDIOBJ](gSavedClipRgn))
    gSavedClipRgn = nil

proc winSetClipRect(r: coords.Rect) =
  if gBackDC != nil:
    # Reset clip region first, then set new one
    discard SelectClipRgn(gBackDC, nil)
    discard IntersectClipRect(gBackDC,
      r.x.int32, r.y.int32, (r.x + r.w).int32, (r.y + r.h).int32)

proc winPutRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                dst: coords.Rect; scaleImage: bool; format: RGBAFormat): bool =
  ## This driver decodes no pictures, so it fills in none of the image
  ## relays. What it can do is take finished pixels from whoever does.
  if gBackDC == nil or pixels == nil: return false
  if w <= 0 or h <= 0 or dst.w <= 0 or dst.h <= 0: return false
  var bmi = BITMAPINFO()
  bmi.bmiHeader.biSize = DWORD(sizeof(BITMAPINFOHEADER))
  bmi.bmiHeader.biWidth = w.LONG
  # Negative, which is how a DIB says its rows run top to bottom. They are
  # handed over that way and a DIB is bottom-up unless told otherwise, so
  # without the sign the picture arrives upside down.
  bmi.bmiHeader.biHeight = LONG(-h)
  bmi.bmiHeader.biPlanes = 1
  bmi.bmiHeader.biBitCount = 32
  bmi.bmiHeader.biCompression = BI_RGB
  if format == RGBAFormat.argbPremultiplied:
    let dc = CreateCompatibleDC(gBackDC)
    if dc == nil: return false
    defer: discard DeleteDC(dc)
    var data: pointer = nil
    let bitmap = CreateDIBSection(dc, addr bmi, DIB_RGB_COLORS, addr data, nil, 0)
    if bitmap == nil: return false
    defer: discard DeleteObject(cast[HGDIOBJ](bitmap))
    copyMem(data, pixels, w * h * 4)
    let previous = SelectObject(dc, cast[HGDIOBJ](bitmap))
    defer: discard SelectObject(dc, previous)
    let drawW = if scaleImage: dst.w else: min(w, dst.w)
    let drawH = if scaleImage: dst.h else: min(h, dst.h)
    return AlphaBlend(gBackDC, dst.x.int32, dst.y.int32, drawW.int32, drawH.int32,
      dc, 0, 0, (if scaleImage: w else: drawW).int32,
      (if scaleImage: h else: drawH).int32, BlendFunction(alpha: 255, format: 1)) != 0
  # Blits clip a source-sized rectangle. Image draws map the full source
  # into the logical destination, using the same top-down DIB data.
  let drawW = if scaleImage: dst.w else: w
  let drawH = if scaleImage: dst.h else: h
  let clipW = if scaleImage: dst.w else: min(w, dst.w)
  let clipH = if scaleImage: dst.h else: min(h, dst.h)
  let saved = SaveDC(gBackDC)
  discard IntersectClipRect(gBackDC, dst.x.int32, dst.y.int32,
    int32(dst.x + clipW), int32(dst.y + clipH))
  discard StretchDIBits(gBackDC,
    dst.x.int32, dst.y.int32, drawW.int32, drawH.int32,
    0, 0, w.int32, h.int32,
    cast[pointer](pixels), addr bmi, DIB_RGB_COLORS, SRCCOPY)
  if saved != 0:
    discard RestoreDC(gBackDC, saved)
  result = true

proc winBlitRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                 dst: coords.Rect; format: RGBAFormat): bool =
  winPutRGBA(pixels, w, h, dst, false, format)

proc winDrawRGBA(pixels: ptr UncheckedArray[uint32]; w, h: int;
                 dst: coords.Rect; format: RGBAFormat): bool =
  winPutRGBA(pixels, w, h, dst, true, format)

type FaceInfo = object
  family: string     ## the name GDI selects the face by; "" if unknown
  weight: int
  italic: bool

proc readFaceInfo(path: string; faceIndex: int): FaceInfo =
  ## The GDI family name (`name` ID 1), weight and slant (`OS/2`) of the
  ## selected face in a TrueType/OpenType file or collection.
  result = FaceInfo()
  var data: string
  try: data = readFile(path)
  except: return
  proc u16(at: int): int {.closure.} =
    if at + 2 > data.len: 0
    else: (data[at].ord shl 8) or data[at+1].ord
  proc u32(at: int): int {.closure.} = (u16(at) shl 16) or u16(at + 2)
  var face = 0
  if data.len >= 16 and data[0 ..< 4] == "ttcf":
    if faceIndex < 0 or faceIndex >= u32(8): return
    face = u32(12 + faceIndex * 4)
  elif faceIndex != 0:
    return
  var nameAt, os2At = -1
  for i in 0 ..< u16(face + 4):
    let rec = face + 12 + i * 16
    if rec + 16 > data.len: break
    case data[rec ..< rec + 4]
    of "name": nameAt = u32(rec + 8)
    of "OS/2": os2At = u32(rec + 8)
    else: discard
  if os2At >= 0:
    result.weight = u16(os2At + 4)
    result.italic = (u16(os2At + 62) and 1) != 0
  if nameAt < 0: return
  let strings = nameAt + u16(nameAt + 4)
  var best = -1
  for i in 0 ..< u16(nameAt + 2):
    let rec = nameAt + 6 + i * 12
    # Windows Unicode BMP; the US English record is the one GDI matches.
    if u16(rec) == 3 and u16(rec + 2) == 1 and u16(rec + 6) == 1:
      if best < 0 or u16(rec + 4) == 0x409: best = rec
  if best < 0: return
  let start = strings + u16(best + 10)
  var w = newSeq[Utf16Char](u16(best + 8) div 2)
  for i in 0 ..< w.len: w[i] = Utf16Char(u16(start + 2 * i))
  w.add Utf16Char(0)
  result.family = $cast[WideCString](addr w[0])

proc winOpenFontFace(path: string; faceIndex, size: int; style: FontStyles;
                     metrics: var FontMetrics): screen.Font =
  # Ensure the font file is available as a private resource (needed for
  # fonts outside C:\Windows\Fonts, harmless for system-installed ones).
  let wpath = toWide(path)
  let FR_PRIVATE = 0x10'u32
  let info = readFaceInfo(path, faceIndex)
  if faceIndex < 0 or (faceIndex != 0 and info.family.len == 0):
    return screen.Font(0)
  let registered = path.len > 0 and
    AddFontResourceExW(cast[ptr uint16](toWideCString(wpath)), FR_PRIVATE, nil) > 0
  var keepRegistration = false
  defer:
    if registered and not keepRegistration:
      discard RemoveFontResourceExW(cast[ptr uint16](toWideCString(wpath)), FR_PRIVATE, nil)

  # Asked for outright, or -- for a path that names one face of a family --
  # read from the file, or detected from the filename.
  let lpath = path.toLowerAscii()
  let isBold = FontStyle.bold in style or
               (info.weight == 0 and "bold" in lpath)
  let isItalic = FontStyle.italics in style or info.italic or
                 (info.family.len == 0 and
                  ("italic" in lpath or "oblique" in lpath))
  let weight = if isBold: 700'i32
               elif info.weight > 0: info.weight.int32
               else: FW_NORMAL
  let italic = if isItalic: 1'u32 else: 0'u32
  let FIXED_PITCH = 1'u32

  # Map known font filenames to their GDI face names.
  # Consolas is the safe default -- ships since Vista with excellent
  # ClearType hinting.
  var faceName = "Consolas"
  let baseName = path.extractFilename.toLowerAscii
  if info.family.len > 0:
    faceName = info.family
  elif "dejavu" in baseName and "mono" in baseName:
    faceName = "DejaVu Sans Mono"
  elif "dejavu" in baseName:
    faceName = "DejaVu Sans"
  elif "consola" in baseName:
    faceName = "Consolas"
  elif "courier" in baseName:
    faceName = "Courier New"
  elif "arial" in baseName:
    faceName = "Arial"
  elif "segoe" in baseName:
    faceName = "Segoe UI"
  elif "cascadia" in baseName:
    if "mono" in baseName: faceName = "Cascadia Mono"
    else: faceName = "Cascadia Code"
  elif "hack" in baseName:
    faceName = "Hack"
  elif "fira" in baseName and "code" in baseName:
    faceName = "Fira Code"
  elif "roboto" in baseName and "mono" in baseName:
    faceName = "Roboto Mono"
  elif "source" in baseName and "code" in baseName:
    faceName = "Source Code Pro"
  elif "jetbrains" in baseName:
    faceName = "JetBrains Mono"
  else:
    # Unknown font -- use the filename stem as face name
    var stem = path.extractFilename
    let dot = stem.rfind('.')
    if dot >= 0: stem = stem[0 ..< dot]
    for suffix in ["-BoldOblique", "-BoldItalic", "-Bold", "-Oblique",
                   "-Italic", "-Regular"]:
      if stem.endsWith(suffix):
        stem = stem[0 ..< stem.len - suffix.len]
        break
    faceName = stem

  let wface = newWideCString(faceName)
  let hf = CreateFontW(
    -size.int32,          # negative = character height in pixels
    0, 0, 0,              # width, escapement, orientation
    weight,
    italic, 0, 0,         # italic, underline, strikeout
    DEFAULT_CHARSET.DWORD,
    OUT_TT_PRECIS,
    CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY,
    FIXED_PITCH or FF_DONTCARE,
    cast[ptr uint16](toWideCString(wface))
  )

  if hf == nil:
    return screen.Font(0)

  # Get font metrics
  let dc = CreateCompatibleDC(nil)
  if dc == nil:
    discard DeleteObject(cast[HGDIOBJ](hf))
    return screen.Font(0)
  defer: discard DeleteDC(dc)
  let oldFont = SelectObject(dc, cast[HGDIOBJ](hf))
  var tm {.noinit.}: TEXTMETRICW
  discard GetTextMetricsW(dc, addr tm)
  discard SelectObject(dc, oldFont)

  metrics.ascent = tm.tmAscent.int
  metrics.descent = tm.tmDescent.int
  metrics.lineHeight = tm.tmHeight.int + tm.tmExternalLeading.int

  let slot = FontSlot(hFont: hf, metrics: metrics, faceName: path, size: size,
    registeredPath: (if registered: path else: ""))
  keepRegistration = registered
  for i in 0 ..< fonts.len:
    if fonts[i].hFont == nil:
      fonts[i] = slot
      return screen.Font(i + 1)
  fonts.add slot
  result = screen.Font(fonts.len)

proc winOpenFont(path: string; size: int; style: FontStyles;
                 metrics: var FontMetrics): screen.Font =
  winOpenFontFace(path, 0, size, style, metrics)

proc winCloseFont(f: screen.Font) =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len and fonts[idx].hFont != nil:
    discard DeleteObject(cast[HGDIOBJ](fonts[idx].hFont))
    fonts[idx].hFont = nil
    if fonts[idx].registeredPath.len > 0:
      let path = newWideCString(fonts[idx].registeredPath)
      discard RemoveFontResourceExW(cast[ptr uint16](toWideCString(path)), 0x10, nil)
      fonts[idx].registeredPath.setLen(0)

proc winMeasureText(f: screen.Font; text: string): TextExtent =
  result = TextExtent()
  let hf = getFontHandle(f)
  if hf == nil or text.len == 0: return
  let dc = CreateCompatibleDC(nil)
  if dc == nil: return
  defer: discard DeleteDC(dc)
  let oldFont = SelectObject(dc, cast[HGDIOBJ](hf))
  let wtext = toWide(text)
  var sz {.noinit.}: SIZE
  discard GetTextExtentPoint32W(dc, cast[ptr uint16](toWideCString(wtext)),
    wtext.len.int32, addr sz)
  discard SelectObject(dc, oldFont)
  result = TextExtent(w: sz.cx.int, h: sz.cy.int)

proc winDrawText(f: screen.Font; x, y: int; text: string;
                 fg, bg: screen.Color): TextExtent =
  result = TextExtent()
  let hf = getFontHandle(f)
  if hf == nil or text.len == 0: return
  let oldFont = SelectObject(gBackDC, cast[HGDIOBJ](hf))
  discard SetBkMode(gBackDC, OPAQUE.cint)
  discard SetBkColor(gBackDC, rgb(bg))
  discard SetTextColor(gBackDC, rgb(fg))
  let wtext = toWide(text)
  let wlen = wtext.len.int32
  discard TextOutW(gBackDC, x.int32, y.int32,
    cast[ptr uint16](toWideCString(wtext)), wlen)
  var sz {.noinit.}: SIZE
  discard GetTextExtentPoint32W(gBackDC, cast[ptr uint16](toWideCString(wtext)),
    wlen, addr sz)
  discard SelectObject(gBackDC, oldFont)
  result = TextExtent(w: sz.cx.int, h: sz.cy.int)

proc winRenderText(f: screen.Font; text: string; fg: screen.Color;
                   pixels: var seq[uint32]): TextExtent =
  result = TextExtent()
  pixels.setLen 0
  let hf = getFontHandle(f)
  if hf == nil or text.len == 0: return
  let dc = CreateCompatibleDC(nil)
  if dc == nil: return
  defer: discard DeleteDC(dc)
  let oldFont = SelectObject(dc, cast[HGDIOBJ](hf))
  defer: discard SelectObject(dc, oldFont)
  let wtext = toWide(text)
  let wlen = wtext.len.int32
  var sz {.noinit.}: SIZE
  discard GetTextExtentPoint32W(dc, cast[ptr uint16](toWideCString(wtext)), wlen, addr sz)
  if sz.cx <= 0 or sz.cy <= 0: return
  var bmi = BITMAPINFO()
  bmi.bmiHeader.biSize = DWORD(sizeof(BITMAPINFOHEADER))
  bmi.bmiHeader.biWidth = sz.cx
  bmi.bmiHeader.biHeight = -sz.cy # top to bottom, as the pixels are handed out
  bmi.bmiHeader.biPlanes = 1
  bmi.bmiHeader.biBitCount = 32
  bmi.bmiHeader.biCompression = BI_RGB
  var data: pointer = nil
  let bitmap = CreateDIBSection(dc, addr bmi, DIB_RGB_COLORS, addr data, nil, 0)
  if bitmap == nil: return
  defer: discard DeleteObject(cast[HGDIOBJ](bitmap))
  let oldBmp = SelectObject(dc, cast[HGDIOBJ](bitmap))
  defer: discard SelectObject(dc, oldBmp)
  # White on the black a new DIB starts as: what GDI writes is coverage, and
  # coverage times `fg` is the premultiplied pixel. ClearType coverage differs
  # per channel; its mean is the plain antialiased value.
  discard SetBkMode(dc, TRANSPARENT.cint)
  discard SetTextColor(dc, rgb(screen.Color(r: 255, g: 255, b: 255, a: 255)))
  discard TextOutW(dc, 0, 0, cast[ptr uint16](toWideCString(wtext)), wlen)
  discard GdiFlush()
  let n = sz.cx.int * sz.cy.int
  let src = cast[ptr UncheckedArray[uint32]](data)
  pixels.setLen n
  for i in 0 ..< n:
    let p = src[i]
    let coverage = (((p shr 16) and 0xFF) + ((p shr 8) and 0xFF) + (p and 0xFF)) div 3
    let a = coverage * fg.a.uint32 div 255
    pixels[i] = (a shl 24) or ((fg.r.uint32 * a div 255) shl 16) or
                ((fg.g.uint32 * a div 255) shl 8) or (fg.b.uint32 * a div 255)
  result = TextExtent(w: sz.cx.int, h: sz.cy.int)

proc winGetFontMetrics(f: screen.Font): FontMetrics =
  let idx = f.int - 1
  if idx >= 0 and idx < fonts.len: fonts[idx].metrics
  else: screen.FontMetrics()

proc winFillRect(r: coords.Rect; color: screen.Color) =
  if r.w <= 0 or r.h <= 0 or color.a == 0: return
  if color.a < 255:
    let a = color.a.uint32
    var pixel = (a shl 24) or
      (((color.r.uint32 * a + 127) div 255) shl 16) or
      (((color.g.uint32 * a + 127) div 255) shl 8) or
      ((color.b.uint32 * a + 127) div 255)
    if not winDrawRGBA(cast[ptr UncheckedArray[uint32]](addr pixel),
        1, 1, r, RGBAFormat.argbPremultiplied):
      # GAP: Nimony aborts here; the relay's proc type cannot raise.
      when defined(nimony): quit "Cannot blend a native GDI rectangle"
      else: raise newException(ValueError, "Cannot blend a native GDI rectangle")
    return
  let brush = CreateSolidBrush(rgb(color))
  var wr = WINAPIRECT(
    left: r.x.int32, top: r.y.int32,
    right: (r.x + r.w).int32, bottom: (r.y + r.h).int32)
  discard FillRectGdi(gBackDC, addr wr, brush)
  discard DeleteObject(cast[HGDIOBJ](brush))

proc winDrawLine(x1, y1, x2, y2: int; color: screen.Color) =
  let pen = CreatePen(0, 1, rgb(color)) # PS_SOLID = 0
  let oldPen = SelectObject(gBackDC, pen)
  discard MoveToEx(gBackDC, x1.int32, y1.int32, nil)
  discard LineTo(gBackDC, x2.int32, y2.int32)
  discard SelectObject(gBackDC, oldPen)
  discard DeleteObject(pen)

proc winDrawPoint(x, y: int; color: screen.Color) =
  discard SetPixel(gBackDC, x.int32, y.int32, rgb(color))

proc winSetCursor(c: CursorKind) =
  let id = case c
    of curDefault, curArrow: IDC_ARROW
    of curIbeam: IDC_IBEAM
    of curWait: IDC_WAIT
    of curCrosshair: IDC_CROSS
    of curHand: IDC_HAND
    of curSizeNS: IDC_SIZENS
    of curSizeWE: IDC_SIZEWE
  let cur = LoadCursorW(nil, id)
  discard SetCursorWin(cur)

proc winSetWindowTitle(title: string) =
  if gHwnd != nil:
    let wtitle = toWide(title)
    discard SetWindowTextW(gHwnd, cast[ptr uint16](toWideCString(wtitle)))

# ---- Input hook implementations ----

proc winPollEvent(e: var input.Event; flags: set[InputFlag]): bool =
  pumpMessages()
  if eventQueue.len > 0:
    e = eventQueue[0]
    eventQueue.delete(0)
    return true
  return false

# Auto-reset event that interruptWaitEvent signals; waited on next to the
# message queue. Never closed: a late SetEvent must not hit a reused handle.
var gWakeEvent: HANDLE = nil

proc winInterruptWaitEvent() {.gcsafe.} =
  if raiseInterrupt() and gWakeEvent != nil:
    discard SetEvent(gWakeEvent)

proc winWaitEvent(e: var input.Event; timeoutMs: int;
                  flags: set[InputFlag]): bool =
  # Check already-queued events first
  if eventQueue.len > 0:
    e = eventQueue[0]
    eventQueue.delete(0)
    return true
  # Drain any pending Win32 messages before blocking
  if winPollEvent(e, flags):
    return true
  if takeInterrupt():
    return false
  let nHandles = if gWakeEvent != nil: 1'u32 else: 0'u32
  # Pump messages in a loop with short sleeps, like SDL does internally.
  # A single MWFMO(INFINITE) would block the thread entirely, causing
  # Windows to show the "Not Responding" ghost window after ~5 seconds
  # which then intercepts all user input -- deadlock.
  let deadline = if timeoutMs < 0: uint32.high
                 else: GetTickCount() + timeoutMs.uint32
  while true:
    let now = GetTickCount()
    if now >= deadline: return false
    let remaining = if timeoutMs < 0: 100'u32
                    else: min(deadline - now, 100'u32)
    let res = MsgWaitForMultipleObjects(nHandles, addr gWakeEvent, 0,
                                        remaining, QS_ALLINPUT)
    if nHandles == 1 and res == WAIT_OBJECT_0:
      # Woken by interruptWaitEvent. A message that came in at the same
      # time wins; the flag then stays set for the next call.
      if winPollEvent(e, flags): return true
      discard takeInterrupt()
      return false
    elif res != WAIT_TIMEOUT:
      if winPollEvent(e, flags): return true
    elif timeoutMs >= 0:
      # Finite timeout: check if expired
      if GetTickCount() >= deadline: return false

proc winGetClipboardText(): string =
  result = ""
  if OpenClipboard(gHwnd) == 0: return ""
  let hData = GetClipboardData(CF_UNICODETEXT)
  if hData != nil:
    let p = cast[ptr UncheckedArray[uint16]](GlobalLock(cast[HGLOBAL](hData)))
    if p != nil:
      var wlen = 0
      while p[wlen] != 0: inc wlen
      var ws = newWideCString("", wlen)
      copyMem(toWideCString(ws), p, wlen * 2)
      result = $ws
      discard GlobalUnlock(cast[HGLOBAL](hData))
  discard CloseClipboard()

proc winPutClipboardText(text: string) =
  if OpenClipboard(gHwnd) == 0: return
  discard EmptyClipboard()
  let ws = toWide(text)
  let bytes = (ws.len + 1) * 2
  let hMem = GlobalAlloc(GMEM_MOVEABLE, bytes.uint)
  if hMem != nil:
    let p = GlobalLock(hMem)
    if p != nil:
      copyMem(p, toWideCString(ws), bytes)
      discard GlobalUnlock(hMem)
      discard SetClipboardData(CF_UNICODETEXT, cast[HANDLE](hMem))
  discard CloseClipboard()

proc winGetTicks(): int = GetTickCount().int
proc winDelay(ms: int) =
  let msU = ms.DWORD
  let deadline = GetTickCount() + msU
  while true:
    let now = GetTickCount()
    if now >= deadline: break
    let remaining = min(deadline - now, msU)
    discard MsgWaitForMultipleObjects(0, nil, 0, remaining, QS_ALLINPUT)
    pumpMessages()
proc winQuitRequest() =
  gQuitFlag = true
  if gHwnd != nil:
    discard DestroyWindow(gHwnd)

# ---- Init ----

proc setDpiAware() =
  # Try the modern API first (Windows 10 1703+), fall back to older ones.
  # Without this, Windows bitmap-scales the window on high-DPI displays,
  # causing blurry/pixelated rendering.
  type DPI_AWARENESS_CONTEXT = HANDLE
  try:
    proc SetProcessDpiAwarenessContext(value: DPI_AWARENESS_CONTEXT): BOOL
      {.stdcall, dynlib: "user32", importc.}
    let DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = cast[DPI_AWARENESS_CONTEXT](-4)
    if SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) != 0:
      return
  except: discard
  try:
    proc SetProcessDPIAware(): BOOL
      {.stdcall, dynlib: "user32", importc.}
    discard SetProcessDPIAware()
  except: discard

proc winapiFontRelays*(): FontRelays =
  ## A font provider independent of the installed window/drawing relays.
  FontRelays(
    openFont: winOpenFont, openFontFace: winOpenFontFace, closeFont: winCloseFont,
    getFontMetrics: winGetFontMetrics, measureText: winMeasureText,
    drawText: winDrawText, renderText: winRenderText)

proc initWinapiFontRelays*() =
  ## Installs only the Win32 font provider.
  fontRelays = winapiFontRelays()

proc initWinapiDriver*() =
  setDpiAware()
  windowRelays = WindowRelays(
    createWindow: winCreateWindow, getWindowLayout: winGetWindowLayout,
    refresh: winRefresh,
    saveState: winSaveState, restoreState: winRestoreState,
    setClipRect: winSetClipRect, setCursor: winSetCursor,
    setWindowTitle: winSetWindowTitle)
  initWinapiFontRelays()
  drawRelays = DrawRelays(
    fillRect: winFillRect, drawLine: winDrawLine, drawPoint: winDrawPoint,
    blitRGBA: winBlitRGBA, drawRGBA: winDrawRGBA)
  inputRelays = InputRelays(
    pollEvent: winPollEvent, waitEvent: winWaitEvent,
    interruptWaitEvent: winInterruptWaitEvent,
    getTicks: winGetTicks, sleep: winDelay,
    shutdown: winQuitRequest)
  if gWakeEvent == nil:
    gWakeEvent = CreateEventW(nil, 0, 0, nil)
  clipboardRelays = ClipboardRelays(
    getText: winGetClipboardText, putText: winPutClipboardText)

var siwinSurfaceOwned = false

proc detachSiwinSurface*() =
  if siwinSurfaceOwned and gBackDC != nil:
    discard SelectObject(gBackDC, gOldBmp)
    discard DeleteObject(cast[HGDIOBJ](gBackBmp))
    discard DeleteDC(gBackDC)
  gBackDC = nil
  gBackBmp = nil
  gOldBmp = nil
  gWidth = 0
  gHeight = 0
  siwinSurfaceOwned = false

proc attachSiwinSurface*(dc: pointer; width, height: int) {.canRaise.} =
  ## Own a persistent GDI compositor, independent of Siwin's replaceable DIB.
  if dc == nil or width <= 0 or height <= 0: return
  if siwinSurfaceOwned and gWidth == width.int32 and gHeight == height.int32: return
  let nextDC = CreateCompatibleDC(cast[HDC](dc))
  if nextDC == nil:
    when defined(nimony): raise ValueError
    else: raise newException(ValueError, "Cannot create the GDI compositor")
  let nextBitmap = CreateCompatibleBitmap(cast[HDC](dc), width.int32, height.int32)
  if nextBitmap == nil:
    discard DeleteDC(nextDC)
    when defined(nimony): raise ValueError
    else: raise newException(ValueError, "Cannot create the GDI backing bitmap")
  let previous = SelectObject(nextDC, cast[HGDIOBJ](nextBitmap))
  var area = WINAPIRECT(left: 0, top: 0, right: width.int32, bottom: height.int32)
  let brush = CreateSolidBrush(0)
  discard FillRectGdi(nextDC, addr area, brush)
  discard DeleteObject(cast[HGDIOBJ](brush))
  if siwinSurfaceOwned:
    discard BitBlt(nextDC, 0, 0, min(width.int32, gWidth), min(height.int32, gHeight),
      gBackDC, 0, 0, SRCCOPY)
    detachSiwinSurface()
  gBackDC = nextDC
  gBackBmp = nextBitmap
  gOldBmp = previous
  gWidth = width.int32
  gHeight = height.int32
  siwinSurfaceOwned = true

proc presentSiwinSurface*(dc: pointer): bool =
  gBackDC != nil and dc != nil and BitBlt(cast[HDC](dc), 0, 0, gWidth, gHeight,
    gBackDC, 0, 0, SRCCOPY) != 0
