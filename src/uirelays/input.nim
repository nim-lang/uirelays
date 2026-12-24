# Platform-independent input events and relays.
# Part of the core stdlib abstraction.

when defined(nimony):
  {.feature: "assumeSync".}
  {.feature: "staticContracts".}

type
  KeyCode* = enum
    KeyNone,
    KeyA, KeyB, KeyC, KeyD, KeyE, KeyF, KeyG, KeyH, KeyI, KeyJ,
    KeyK, KeyL, KeyM, KeyN, KeyO, KeyP, KeyQ, KeyR, KeyS, KeyT,
    KeyU, KeyV, KeyW, KeyX, KeyY, KeyZ,
    Key0, Key1, Key2, Key3, Key4, Key5, Key6, Key7, Key8, Key9,
    KeyF1, KeyF2, KeyF3, KeyF4, KeyF5, KeyF6,
    KeyF7, KeyF8, KeyF9, KeyF10, KeyF11, KeyF12,
    KeyEnter, KeySpace, KeyEsc, KeyTab,
    KeyBackspace, KeyDelete, KeyInsert,
    KeyLeft, KeyRight, KeyUp, KeyDown,
    KeyPageUp, KeyPageDown, KeyHome, KeyEnd,
    KeyCapslock, KeyComma, KeyPeriod, KeySlash,
    KeyMinus, KeyEqual, KeyPlus

  EventKind* = enum
    NoEvent,
    KeyDownEvent, KeyUpEvent, TextInputEvent,
    MouseDownEvent, MouseUpEvent, MouseMoveEvent, MouseWheelEvent,
    WindowResizeEvent, WindowMetricsEvent, WindowCloseEvent,
    WindowFocusGainedEvent, WindowFocusLostEvent,
    QuitEvent

  Modifier* = enum
    ShiftPressed, CtrlPressed, AltPressed, GuiPressed

  MouseButton* = enum
    LeftButton, RightButton, MiddleButton

  InputFlag* = enum
    WantTextInput   ## show on-screen keyboard / enable IME

  Event* = object
    kind*: EventKind
    key*: KeyCode
    mods*: set[Modifier]
    text*: array[4, char]  ## TextInputEvent: one UTF-8 codepoint, no alloc
    x*, y*: int            ## mouse position, scroll delta, or new window size
    scaleX*, scaleY*: int  ## WindowMetricsEvent: device pixels per coordinate
                           ## unit, as in `ScreenLayout`
    uiScale*: int          ## WindowMetricsEvent: percent to enlarge the UI by,
                           ## as in `ScreenLayout`. A change here means the
                           ## window moved to a display of another density.
    button*: MouseButton   ## MouseDownEvent/MouseUpEvent: which button
    clicks*: int           ## number of consecutive clicks (double-click = 2)
    preciseLines*: int     ## MouseWheelEvent: lines to scroll, from a driver
                           ## that tracks fine-grained (touchpad) scrolling;
                           ## 0 = derive from `y` notches (see `wheelLines`)

  ClipboardRelays* = object
    getText*: proc (): string {.nimcall.}
    putText*: proc (text: string) {.nimcall.}

  InputRelays* = object
    pollEvent*: proc (e: var Event; flags: set[InputFlag]): bool {.nimcall.}
    waitEvent*: proc (e: var Event; timeoutMs: int;
                      flags: set[InputFlag]): bool {.nimcall.}
    interruptWaitEvent*: proc () {.nimcall, gcsafe.}
    getTicks*: proc (): int {.nimcall.}
    sleep*: proc (ms: int) {.nimcall.}
    shutdown*: proc () {.nimcall.}

var clipboardRelays* = ClipboardRelays(
  getText: proc (): string = "",
  putText: proc (text: string) = discard)

var inputRelays* = InputRelays(
  pollEvent: proc (e: var Event; flags: set[InputFlag]): bool = false,
  waitEvent: proc (e: var Event; timeoutMs: int;
                   flags: set[InputFlag]): bool = false,
  interruptWaitEvent: proc () {.gcsafe.} = discard,
  getTicks: proc (): int = 0,
  sleep: proc (ms: int) = discard,
  shutdown: proc () = discard)

proc pollEvent*(e: var Event; flags: set[InputFlag] = {}): bool =
  inputRelays.pollEvent(e, flags)
proc waitEvent*(e: var Event; timeoutMs: int = -1;
                flags: set[InputFlag] = {}): bool =
  inputRelays.waitEvent(e, timeoutMs, flags)
proc interruptWaitEvent*() =
  ## Makes a blocked `waitEvent` return `false` as soon as possible. Safe to
  ## call from any thread once the backend is initialized. Sticky: when no
  ## `waitEvent` is in progress, the next one returns `false` immediately.
  ## Repeated calls before that coalesce into one. `pollEvent` ignores it.
  ##
  ## Use it to wake the UI thread after handing it work from another thread
  ## (a finished job, a channel message): enqueue the work first, then call
  ## this. The woken loop drains its queue; like a timeout, the `false`
  ## carries no event.
  when defined(nimony):
    inputRelays.interruptWaitEvent()
  else:
    {.cast(gcsafe).}:
      inputRelays.interruptWaitEvent()
proc getClipboardText*(): string = clipboardRelays.getText()
proc putClipboardText*(text: string) = clipboardRelays.putText(text)
proc getTicks*(): int = inputRelays.getTicks()
proc sleep*(ms: int) = inputRelays.sleep(ms)
proc shutdown*() = inputRelays.shutdown()

proc wheelLines*(e: Event): int =
  ## How many lines a MouseWheelEvent scrolls (positive = up): the driver's
  ## precise count when it gives one, else 3 a wheel notch.
  if e.preciseLines != 0: e.preciseLines else: e.y * 3
