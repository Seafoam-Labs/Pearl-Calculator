# Devario Calculator

A basic Windows-style calculator written in **Zig 0.17.1 and GTK4** for
Devario, using **libpearl** for its GUI. It evaluates from a keypad or from
typed expressions, and keeps every calculation of the current session in a
history panel that expands out of the side. A segmented row switches between the
**Basic**, **Scientific**, and **Programmer** grammars and the **Units** page for
everyday conversions, so the mode in use is always visible.

## Build and run

Use Zig 0.17.1, `pkg-config`, a C toolchain, GTK **4.16+**, and the installed
`libpearl-1` shared library. The
build stages its desktop entry, icon, and AppStream metadata under
`zig-out/share/`.

```sh
zig build -Doptimize=safe
zig build run
zig build test
```

The executable is `zig-out/bin/devario-calc`. Use `zig build --prefix PATH` to
stage elsewhere. `zig build test` runs headless: the test module covers the
pure contracts only, so no display is needed.

The calculator links the installed `libpearl-1` shared library directly; no
libpearl checkout, symlink, or Zig package ref is required. The pure appearance
types and parsers used by the UI are included locally under `src/pearl_pure/`.

## Namespace

Application ID `org.devario.Calc`, binary `devario-calc`, GPL-3.0-only. The
desktop entry, icon, and metainfo file are installed under the application ID
following the Coral convention.

## Calculator

Type an expression or press keypad keys; both share one buffer and one evaluate
path, so keypad entry and typing behave identically. The entry is the calculator's
display and is given a larger face than the rest of the interface (1.4em, 26
characters wide) so long programmer expressions in any base stay readable; only its
size is set, so its colors still come from the user's Pearl palette. Card content reads
to the same middle: keys center in their cells, and the display and the status line are
centered to match, so the card is not left-aligned under a centered keypad. Supported
arithmetic:

- `+ - * /`, `^` (right-associative), `mod(a, b)`, unary signs, parentheses,
  decimals, and scientific notation (`1e308`) — available in both modes, and shared
  through `src/core.zig`.
Scientific mode (`src/modes/scientific.zig`) adds `pi` and Pearl's function set: `abs sqrt exp ln log log2
  sin cos tan asin acos atan ceil floor round trunc`. Trig is in radians. The
  mode selector is the only gate: a function name typed while Basic is selected is
  reported as `UnknownFunction`. Its keys are shown in a second keypad above the
  basic one, and it is a mode segment or a history row that switches between them.
Programmer mode is its own grammar (`src/modes/prog.zig`) and reads integers only, so
  decimals, scientific notation, `pi`, and every function except `mod` are
  refused there. It adds the bitwise operators `AND OR XOR NAND NOR LSH RSH`, and
  `NOT(a)` as the only function, which is also the only way `mod` can be written
  as a name there since the infix form is accepted too. Operator names carry spaces
  on both sides, because `and` is a name in hex even though `a` is a hex digit there.
- `^` binds above unary signs (`-2^2` is `-4`). A negative base with `^` needs
  an integer exponent; `mod` keeps the sign of the dividend.
- Results display to 15 significant digits and round-trip: a recalled entry
  re-evaluates to the same display value. In programmer mode the result is printed
  in the base in use, signed in Dec and as the unsigned bit pattern in the other
  three.
- Programmer arithmetic is hardware-register arithmetic: the result is the word, so
  it wraps (`FF+1` in a byte is `0`), while a literal larger than the word is
  `Overflow`. Division, mod, and power read the word as signed; a shift count at or
  past the word size, or a negative one, is `Out of range`. `^` stays power, so XOR
  is the word `xor`. Precedence follows the usual bitwise order: `or`/`nor` below
  `xor` below `and`/`nand` below shifts below additive below multiplicative and
  `mod`, with unary signs at 7 and power at 8. The word size is QWORD
  (`prog.default_word`); the core accepts byte, word, dword, and qword, so a
  picker can be added later.
- Limits are 512 input characters, 256 tokens, 32 nesting levels, and 256
  operations. Malformed input produces a diagnostic with the failure kind and
  the caret position rather than a crash.

Keypad (always shown) follows the standard calculator arrangement: the digit
block is `7 8 9` over `4 5 6` over `1 2 3`, with `÷ × − +` running down the
right column, `0` spanning two cells, and `.` and `=` completing the bottom row.
Above it are the clear row (`CE C ⌫`) and this grammar's function row
(`^ ( ) mod`), which have no place in the standard block. The scientific keys
appear above that only while Scientific is the mode in use, in the standard
grouping order (trigonometry, its inverses, logarithms, rounding) with `pi` and
`e` at the end, and each opens its parenthesis so one press continues into the
argument. Constants are scientific-only: basic mode resolves names to `mod` and
rejects anything else. Percent is not in any grammar.

Programmer mode replaces the keypad with its own, but keeps the standard block in
the same place: `7 8 9` / `4 5 6` / `1 2 3`, `÷ × − +` down the right column, `0`
spanning two cells, and `=` bottom-right; the clear row (`CE C ⌫`) is above the
digit block, and this grammar's function row (`^ ( ) mod`) above that. Above it are
the hex digit rows (`A B C D` / `E F`, each spanning two cells) and the bitwise rows
(`AND OR XOR NOT` / `NAND NOR LSH RSH`). Operator keys append their spaces, so a
key pressed straight after a digit does not run into it. Digit keys that the base in
use does not have are greyed out. There is no decimal point, since nothing in this
mode is fractional, so `=` takes the whole bottom row after `0`.

## Units

The Units segment switches the main area to its own page: a category dropdown at the
top, the quantity entry with its unit selector on the left, a swap button (`⇄`) in
the middle, and the conversion result with its unit selector on the right. No unit
notation is appended to the readings — the selector beside each names the unit. The
swap trades the two readings: each number moves to the other side together with the
unit beside it, so the quantity becomes what the result was and the result shows what
the quantity was. The pair is traded as well, so the number that arrives is read in the
unit it came from and converts back the other way; the entry keeps no notation of its
own, because the swapped selectors name the units. A swap twice is the identity.
Temperature is affine rather than proportional, so a quantity typed by hand is not its
own inverse; only the round-trip through a swap and back is.

Categories cover everyday units: length, area, volume, mass, speed, temperature,
time, data, angle, pressure, energy, and power (95 units, one file per category in
`src/modes/units/`, joined by the hub `src/modes/units.zig`). The
page has no keypad; digits are typed in the quantity entry. Its two halves are the same
width and each entry and selector fills its half, so the selectors sit square under the
entries instead of being pulled to the left, with the swap button between them.
Conversion happens live as you type, pick a unit, or change the category. The units page is not part of
history: a conversion is live rather than a completed calculation, and a keystroke
cannot be told from a completed reading, so nothing on this page is ever recorded.
History rules are unchanged for the expression modes: memory-only session, newest
first, capped at 1000 entries, and rows can be clicked as many times as you want.

The options area sits at the top of the window, so it stays reachable while the units
page is showing, and the window refits itself for the page in view. The mode selector is
one linked row of mutually exclusive segments — every mode is visible at once, the one in
use is filled with the palette accent, and switching is a single click rather than a click
plus a popover — and the history chip ends that same row, so it reads as part of the control
instead of a lone widget on a line by itself, anchored to the calculator column so it stays
in place when the history panel opens. The base selector gets its own line, which only exists
in Programmer mode, so it does not take room from the segments it belongs to. On the units
page the history toggle is hidden — nothing on that page is recorded — and it returns for a
mode that records.

The calculator column's width is dynamic (`src/layout.zig`): it is the widest of the
parts that share it — the options area and whichever page is in view, plus any visible
page the window has measured while it was showing — and `fitWindow` sizes the window as
the sum of that column, the margins, and the history panel's contribution. Because a
horizontal Box gives any leftover to the child that expands, a window that is exactly the
sum of its parts leaves nothing for the column to absorb, so the right edge of the options
area — where the history toggle sits — does not move when the panel opens. A page that is hidden
gives up its width, so leaving the units page lets the window return to the size of the
page in view; the high-water mark is kept only while a page is showing, which stops
content inside a page from pulling the edge back in. The panel's host takes no space while
the panel is closed, so the closed window is one part rather than a part plus the gap a
Box would put after a visible-but-empty child — that gap was the extra space on the right.
The floor keeps basic mode at its
usual size when every part measures narrower than the opening width, and it is enforced
on the widget as well as in the arithmetic, so measurement and allocation agree.

Height follows the same rule in the other direction (`layout.windowHeight`): every page is
sized by what it actually shows, so a keypad that measures shorter than the opening height
ends at its last row of keys instead of being stretched to a floor it does not use. The
opening height only decides the size the window is created at before the first measurement.

## History

The clock toggle expands the history panel out of the side of the window, so the
keypad stays in view while you browse. It lists every calculation completed in
this session — the units page is not recorded, so conversions do not appear here and
the history toggle is hidden while that page is in view —
newest first, capped at 1000 entries (the oldest is dropped when full). Selecting a
row recalls its expression into the entry **and switches the calculator to the
mode that entry was calculated in** — and, for a programmer entry, to the base it
was read in — so a scientific entry can be re-evaluated and a programmer entry
re-evaluates to the same result. Rows can be clicked as many times as you want.
Programmer rows also show the numeral system they were read in, since the same
digits mean different values in different bases. The panel is headed **Session** and
**Clear** empties it. History is memory-only: nothing is ever written to disk, and nothing
survives the run.

## Tests

`zig build test` covers 75 tests across `src/core.zig`, `src/modes/basic.zig`,
`src/modes/scientific.zig`, `src/modes/prog.zig`, `src/modes/units.zig`, `src/modes/units/*.zig`,
`src/history.zig`, `src/security.zig`, `src/layout.zig`, `src/appearance/decode.zig`,
and `src/tests.zig`:

- Exhaustive binary operators and `mod` over the operand set, exhaustive
  single-token inputs, precedence and associativity, display formatting, every
  outcome class, resource limits, and a fuzz pass — in `src/modes/basic.zig`.
- Exhaustive scientific functions over the operand set (domain, overflow, and
  the basic-mode gate for every function name).
- Constants, function precedence, and case-insensitive names in scientific
  mode.
- Every outcome class: value, incomplete, and each failure kind, for basic, and
  the same failure classes under scientific's gate.
- Mode gating: the same expression is `UnknownFunction` in Basic and resolves in
  Scientific, with shared arithmetic unchanged; history holds entries from both.
  A test asserts that the same expressions resolve identically through both gates,
  so Scientific is Basic plus a gate rather than a second grammar.
- Resource limits: bounded input never panics.
- Fuzz: malformed input never panics and values remain display-stable.
- History append, storage order, selection, bounded eviction, and clear.
- Programmer mode: exhaustive bitwise operators over the operand set, the same
  expressions at every word size, wrap-versus-literal for arithmetic, signed
  division/mod/power, digit validation against the base in use, signed-in-Dec and
  unsigned-otherwise display, bitwise precedence, every outcome class, resource
  limits, and a fuzz pass over four bases at four word sizes.
- History remembers the base a programmer entry was read in, so a row recalls it
  and re-evaluates to the same result.
- The modes share one set of types and limits, so an entry recorded by any of them
  can be re-evaluated by any of them.
- Units: every unit pair in every category over the operand set, the tables checked
  against the published definitions, temperature as affine, direct entry with typed
  units overriding the selectors, every outcome class, and the swap — the number
  carrying its unit, the round-trip returning the original reading, double-swap
  identity, entries that name no result, and cross-category lookup. The units page is
  not recorded, so history is not part of these tests.
- Input surface: every byte outside the grammar is refused as a diagnostic in every
  mode; names resolve only through the function enum, so nothing outside it can be
  invoked; and no input can make a formatter write past its fixed buffer. There is
  no execution, file, socket, URI, or markup path anywhere in the code.
- End-to-end: a completed calculation appears in history, its row is selected,
  and the recalled expression re-evaluates to the stored result.
- Recall restores the recorded mode, and changing the mode after a recall does
  not rewrite the entry, so the same row can be recalled repeatedly.
- Appearance: the committed-preference shape is parsed from a bounded buffer,
  only a quoted `dark` or `light` inside `theme.variant` is read, anything else
  (`system`, `auto`, malformed, truncated, oversized, or a variant outside
  `theme`) returns no claim rather than a guess; the GTK fallback, the resolution
  order, the scope each variant produces, and the config-path join are tested.

Window rendering is not automated; run `zig build run` to check the visual
layout. The window is not resizable and refits itself to what is visible: it
opens at 360×480 for Basic, grows for the Scientific keypad, grows again for the
Programmer keypad, and on the units page it takes only the height its content
needs — so switching to it lets the window shrink back — growing again when the
history panel is expanded, so no key is ever reached through a scrollbar. The
panel is capped at 190×240, so a long session scrolls inside it instead of
stretching the window, and a live font/theme change refits it too. The history
list is the only scrolling area.

Theming follows the user. Pearl's committed appearance is consulted first: the
startup read of the committed preference is the authority, so a Pearl session that
is dark renders dark even when the GTK setting reports light. The GTK dark setting
is the fallback, used when the committed preference makes no claim (e.g. `system`
or `auto`), and a GTK change restyles a running window by updating that fallback —
it does not override a Pearl claim. If neither source claims a variant, the app
dark default. Palette edits made while running need a restart, as libpearl has no
file monitor and the committed read happens once at startup.

## Layout

| Path | Role |
| --- | --- |
| `src/core.zig` | Shared types, limits, formatting, and the grammar skeleton the f64 modes share |
| `src/modes/basic.zig` | Basic grammar: decimal numbers, `+ - * / ^`, `mod(a,b)`, and its tests |
| `src/modes/scientific.zig` | Scientific grammar: the function gate, constants, and its tests |
| `src/modes/prog.zig` | Programmer grammar: word arithmetic, bitwise operators, bases, and its tests |
| `src/history.zig` | Session record and its tests |
| `src/modes/units.zig` | Units hub: the category list, table mapping, display names, default pairs, entry parsing, the swap, and the cross-category tests |
| `src/modes/units/unit.zig` | Shared unit shape, conversion formula (affine or proportional), grammar, and the ground-truth test helper |
| `src/modes/units/<category>.zig` | One file per category: its table, display name, default pair, and its own ground-truth tests |
| `src/security.zig` | Input-surface tests: refused bytes, closed name resolution, buffer bounds |
| `src/appearance/decode.zig` | Local pure appearance contract: bounded parse of Pearl's published and committed documents, resolution order, scope, density class, token sheet, config paths, and its tests |
| `src/pearl.zig` | Minimal facade over the installed libpearl-1 shared library |
| `src/pearl_pure.zig` and `src/pearl_pure/` | Local pure appearance types, parsing, and style-token support |
| `src/appearance/gtk.zig` | The startup-only GTK settings fallback: preferred-dark flag and font name |
| `src/appearance/monitor.zig` | The live file watch on Pearl's committed and published files, including atomic writes |
| `src/tests.zig` | Aggregated contracts, including the end-to-end history test |
| `src/main.zig` | GTK UI using the local libpearl facade: keypad, entry, mode and base selectors, units page, history panel, clock toggle |
| `packaging/` | Desktop entry, icon, and AppStream metadata |
