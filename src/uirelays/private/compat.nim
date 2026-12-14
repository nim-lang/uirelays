## Shims that let a uirelays module compile under both Nim 2 and Nimony.
##
## This follows Nimony's own `src/lib/compat2.nim`: each place where the two
## compilers differ gets one `when defined(nimony)` ladder here, so call sites
## stay unconditional (`doc/porting.md`, section 0: no `when defined(nimony)`
## inside routine bodies).
##
## Must be `include`d, not `import`ed. Nim does not export custom pragmas
## across module boundaries, and an include gives every module its own
## private copy, so two modules never see an ambiguous shim.

when defined(nimony):
  import std/syncio # `quit`

when defined(nimony):
  {.pragma: canRaise, raises.}
else:
  {.pragma: canRaise.}

proc cstr(s: var string): cstring {.used.} =
  ## A runtime string as a `cstring`. A Nimony `string` has no terminating
  ## zero, so it goes through `toCString`, which appends one
  ## (`doc/porting.md`, section 7). Nim converts directly.
  when defined(nimony): toCString(s)
  else: s.cstring

template raiseValueError(msg: string) {.used.} =
  ## Nimony raises error codes, not exception objects, so `msg` is dropped.
  when defined(nimony): raise ValueError
  else: raise newException(ValueError, msg)

template relayFailure(msg: string) {.used.} =
  ## A failure inside a relay. The relay proc types cannot raise under Nimony,
  ## so Nimony quits with `msg`. Nim raises `ValueError` as before.
  when defined(nimony): quit msg
  else: raise newException(ValueError, msg)

# Nimony's `system` has no `cpuEndian`; it marks big-endian targets with
# `defined(bigEndian)`.
when defined(nimony):
  const HostIsLittleEndian {.used.} = not defined(bigEndian)
else:
  const HostIsLittleEndian {.used.} = cpuEndian == littleEndian

when defined(nimony):
  # Nimony's `std/assertions` has only `assert`, which `-d:danger` compiles
  # out (planetis-m/nimony-bugs-llms#898).
  template doAssert(cond: bool; msg = "") {.used.} =
    if not cond: quit "doAssert failed: " & astToStr(cond) & " " & msg
