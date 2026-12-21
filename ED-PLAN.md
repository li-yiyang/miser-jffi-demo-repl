# Restructure the Wasm REPL editor

**Original implementation plan.** See the [README](README.md) for the implemented API and checks. Keep `(ed)` fast to load and make two extensions possible without editing the command loop: a user can define and bind a command, and a frontend can display the same view by implementing a small window protocol.

Ship one active window, one input cursor, and the `:xterm` port. Keep horizontal scrolling, not soft wrapping. Test multi-row layout with a synthetic line; defer image transport, HTML, split windows, multiple cursors, and incremental damage tracking. Do not add CLIM, ESA, or a second event loop.

## Files and dependencies

Relative to `examples/wasm/repl/`, in frontend compilation order:

| File | Package | Responsibility |
| --- | --- | --- |
| `src/ed/gui.lisp` | `repl/ed/gui` | Window class, line/cursor/event records, port registry, measurement, layout and drawing protocol. No REPL or JS dependency. |
| `src/ed/ed.lisp` | `repl/ed` | Public API, application, selection and lifecycle, file/definition visits, editing helpers, prompts, event dispatch, composition of visible lines, and command registration. |
| `src/ed/syntax.lisp` | `repl/ed` | Incrementalist integration, semantic styles, signatures, indentation and form extraction. |
| `src/ed/completion.lisp` | `repl/ed` | Symbol, file, buffer and command completion. |
| `src/ed/commands.lisp` | `repl/ed` | Built-in interactive commands and default bindings. Keep policy here, not in the frontend. |
| `src/ed/xterm.lisp` | `repl/ed/gui/xterm` | `xterm-window`, terminal adapter, metrics, ANSI output, activation and restoration. Register `:xterm` at load time. |

`src/repl.lisp` stays outside the editor tape. Keep its lazy `CL:ED` shim, shared escape parser, input batching and JS listeners. No reference to an editor package may be needed to read `repl.tape`. Load the frontend files in the explicit order above, not wildcard order. `tools/build-module.lisp` loads each compiled part before compiling the next. Keep cross-file forward declarations small. No new top-level ASDF project.

Define each package in its first file. Use local nicknames (`base`, `edit`, `c`, `ip`, `gui`, `cmd`), not broad `:use` lists. `repl/ed` imports and re-exports the public GUI symbols **by identity** alongside its own API. Users need only `repl/ed:`; private registries, parser state, ANSI helpers and upstream internals stay private. Core never names `xterm-window` or reads the terminal. The only default selection is `*port*` = `:xterm`.

## State and lifecycle

- **Application:** retain `base:application` and its MRU `base:views` across exits. Keep one active window reference. Group pending keymap, prompt/answer/completer, message, help and choices in a small interaction record. Keep messages separate from prompts. Store live state explicitly; JFFI callbacks do not retain dynamic bindings.
- **Window:** a CLOS `window` with width, height, `base:view`, top logical line, left display offset and last visible layout. Store the **view**, not a second buffer slot. Derive buffer via `base:buffer` of `base:analyzer` and point via `edit:point` of `base:site`. The site still owns mark, preferred column and editing state. Keep existing per-site file and scratch metadata.
- **Selection:** use one helper for switching, hiding and closing. Hide the old view, update the window link, expose the new view, reset viewport and invalidate layout. A hidden view has no window. Never discard its edits on a switch. One view is attached to at most one window.
- **Entry:** keep `repl::*ed-entry*` installed after loading and `repl::*editor*` active only while attached. Preserve `(ed)`, file/pathname and symbol visits, including byte-offset lookup and unsaved buffers. Preserve supplied-argument semantics during the move; any change to explicit `(ed nil)` deserves a separate compatibility test. Resolve the target and port before switching terminal modes. Re-entry must not attach duplicate handlers.
- **Exit:** share an idempotent detach path between quit, buffer evaluation and fatal frontend errors. Clear transient state and callback, hide the view and restore mouse, alternate screen, styles and cursor even on partial activation failure. Use cleanup around each synchronous transition, not around an asynchronous session. Evaluate after detaching; reset scratch only on success and don't redraw the REPL over a reopened editor. Recoverable command errors cancel pending interaction and show a message. A failing redraw must not recurse into another failing redraw.

## GUI contract

Use generic functions only where ports differ, ordinary functions for shared logic, and simple records for data. Proposed public operations (names schematic):

| Operation | Contract |
| --- | --- |
| `register-port keyword window-class`, `make-window keyword` | Map a keyword to a `window` subclass; allow reload of the same registration, reject unknown ports before side effects. No port class hierarchy. |
| `activate-window window send-event`, `deactivate-window window` | Connect the port to an event sink, establish dimensions and restore prior modes on exit. The xterm adapter bridges `repl::*editor*`; no second `onData` subscription. |
| `measure-text window text end`, `hit-test window x y` | Convert a character boundary to display width, or a displayed position to a source line and character boundary using the visible layout. |
| `present-lines window lines cursor` | Present one complete visible layout. Call `draw-line window line` for its lines and place the cursor last. The port owns batching and clearing stale rows. |
| `dispatch-event window event` | Deliver normalized input to the editor. Commands change state, not terminal output. |

Expose the records, constructors and relevant accessors through the same API. Coordinates are zero-based internally; convert to one-based CSI/SGR coordinates only in xterm. Use frontend layout units consistently within a window (cells and rows for xterm).

**Line** is a display record, not a Cluffer line. Give it role (`:text`, `:mode`, `:echo`, `:help`, `:choices`), source line number or `nil`, content, semantic styles, origin, measured width and positive height. Keep source offsets in characters, not cells. **Cursor** is the projected input position `(x, y, visible-p)` for point or the active prompt; it never becomes a second editable point. **Event** carries kind and the relevant payload: key and modifiers, pointer action and coordinates (click/drag), scroll delta, resize dimensions, redraw or error. Keyboard motion is a command; a pointer event requests a new position through hit-testing.

### One layout for drawing and input

1. The xterm adapter translates the REPL's `:key`, `:meta`, `:csi` and `:mouse` callbacks. Preserve `:draw` once per input batch. On draw, detect dimension changes and update the window **before** `base:update-window`. Resize must not dismiss help or an unfinished prompt.
2. Keep Base's update sequence: analyzer → view → `base:update-window-from-view`. Specialize the last step on the abstract window in `repl/ed`. Bound Incrementalist by the viewport and point, retaining the null-analyzer fallback. Replace terminal reads in syntax, help, recentering and scrolling with window metrics. Replace literal SGR strings in syntax and selection with roles such as `:comment`, `:error` and `:selection`.
3. Reserve mode and echo/help space, then fit visible content by **summing heights**. Keep point visible, clip to the actual viewport, and degrade gracefully below three rows. Record each visible line's physical span `[y, y + height)`; clip the last span if needed. A completion overlay replaces the hit target beneath it. Status, help and overlays are not editable text.
4. Use the same spans for cursor projection, click/drag, wheel bounds and clearing. Example: heights `1, 3, 1` occupy rows `0`, `1–3`, `4`. A click on row `2` belongs to the second line; the third starts at `4`. If the middle line shrinks to height `1`, clear the vacated rows. Never compute the source line as `top + y`.
5. Share the horizontal measurement rules across clipping, indentation, selection, cursor and inverse lookup. Keep two-cell tab stops, control substitution, wide-character edge clipping and zero-width marks. Use `miser-term:char-display-width` in xterm; test actual xterm cells, since xterm 5.5's default Unicode tables differ from Miser's. Do not promise full grapheme support in this change.
6. Start with full visible redraw, one buffered `repl:emit` per frame, not a JS call per line. Only xterm emits escapes, sanitizes untrusted text, maps roles to SGR, and positions the hardware cursor. No renderer-specific strings in buffer contents or syntax results.

## Commands users can define

Use **both** pinned systems. `second-climacs-base` supplies the editing model and update protocol. `second-climacs-command` supplies callable generic-function commands. At revision `6cf7c3d`, its package exports nothing and `invocation.lisp` calls an undefined `invoke-command`. Isolate `cmd::define-command` in one public wrapper; call the resulting generic function directly. Do not depend on `cmd::invoke`, invent a typed argument reader, or expose double-colon names to users.

Proposed example, evaluated at the REPL after opening and leaving ED once so its package exists:

```lisp
(repl/ed:define-command insert-todo ()
  (repl/ed:insert-text ";; TODO: "))

(repl/ed:bind-key '((:control #\c) #\t) 'insert-todo)
```

Both `M-x insert-todo` and `C-c t` now invoke the same command. `insert-text` goes through the normal edit path so selection replacement, mark handling and modified state remain correct. Also expose `current-window`, `current-view`, `buffer`, `site`, `point`, `execute-command`, `command-names`, `bind-key`, `unbind-key` and the public lifecycle operations `start` and `quit`.

- Begin with zero-argument interactive commands. Reuse asynchronous `ask` continuations for file, buffer and symbol input. Keep self-insertion and pointer handling parameterized rather than registering a command per character or coordinate.
- Keep one case-insensitive name → command symbol registry. Register on load/evaluation, resolve the current function at invocation, and let redefining the same symbol update existing bindings without duplicating completion. Reject ambiguous same-name symbols from different packages. Never `read` or `intern` an `M-x` string.
- Use a small nested keymap: a binding is a command symbol or another keymap. Normalize keys once, preserve `C-x`, `C-c`, `C-h`, Meta and shifted movement. Check cancellation and active prompts before normal lookup. `C-g`, undefined sequences and errors clear pending prefixes. `M-x`, Tab completion and bindings share the registry and execution path. Retire the hard-coded `*commands*` list and parallel `case` trees.

## Migration and acceptance gates

Keep each stage runnable. Do not mix the mechanical move with a new renderer or keymap.

1. **Move and rename.** Move `ed.lisp`, `syntax.lisp` and `completion.lisp` together. Finish the partial `repl-ed` → `repl/ed` rename, including the package-sensitive completion fixture in `tools/check.cjs`. Update `Makefile`'s `EDITOR` and source asset tar list to include `examples/wasm/repl/src/ed/*.lisp`. Keep repository-relative paths for `(ed 'repl/ed:...)`. Rebuild and establish browser and timing baselines; cached tapes still use the old package.
2. **Build and prove commands.** In `tools/sources.lisp`, append only unseen paths from the Command ASDF plan to Base in original order. Exclude the combined set from Incrementalist's plan; keep Spell substitutions. The current pin adds only `Code/Command/{packages,command,invocation}.lisp`; no new download. Compile into `core.tape`, not `repl.tape`. Prove a compiled command and a live redefinition under Miser before migrating built-ins.
3. **Extract the window and lifetime.** Introduce `gui.lisp` and `xterm.lisp`, keyword registration and explicit interaction state. Move terminal access and mode transitions behind the port while retaining existing editing behavior. Exercise repeated entry, failed visits, switch/kill, quit and evaluation. Add a recording window in tests, not a second product frontend.
4. **Extract layout and rendering.** Replace direct redisplay with line production and cursor projection. Migrate measurement, semantic styles and mouse hit-testing together. Unit-test the `1,3,1` example, clipping, shrinking, horizontal pan, help/choices, tiny resize and prompt cursor. Check one write per frame and bounded parsing on a large source file.
5. **Migrate input and commands.** Normalize events in xterm, move defaults into `commands.lisp`, and switch `M-x` and completion to the registry. Test the example above via both paths, redefinition, unbinding, unknown commands, prompt cancellation, split escape sequences and a multi-character input batch. Preserve all README bindings.
6. **Verify the assembled site.** Document the API and lazy-load prerequisite in `README.md`. Run a fresh `make` from this directory, then `node tools/check.cjs chrome` and `node tools/check.cjs safari` where available. Extend the checks for nested source lookup, active-editor resize, Unicode/selection, control sanitization, OPFS persistence, scratch success/error, terminal restoration and exactly one lazy `ed.tape` request. Compare first ED, edit, completion and source-visit timings against stage 1. Rebuild after touching a frontend file and verify dependency tapes stay cached.

For fast tests, add `tools/check-ed.lisp` with an in-memory recording port. Run from the repository root using `build/miser-vm build/miser.mir -l tools/wasm-host.lisp -l examples/wasm/repl/build/repl.tape -l examples/wasm/repl/build/ed.tape -l examples/wasm/repl/tools/check-ed.lisp`. Loading the tape must not access JS until xterm is activated.

## Evidence behind the choices

- [Second Climacs Base and Command](https://github.com/robert-strandh/Second-Climacs/tree/6cf7c3d53c8d6fcaea3241f14081ff8656fdca99/Code): `Base/{view,window,standard-buffer}.lisp` and `Command/{packages,command,invocation}.lisp`. A temporary native Miser tape compiled and loaded a command; direct invocation and live redefinition worked. The upstream undefined-function warning is real. Browser verification remains an implementation gate.
- [McCLIM ports](https://github.com/McCLIM/McCLIM/blob/master/Core/windowing/ports.lisp) and [original Climacs](https://github.com/robert-strandh/Climacs) (`gui.lisp`, `typeout.lisp`): separate device input, command policy and transient display without adopting the toolkit.
- [Emacs window point](https://www.gnu.org/software/emacs/manual/html_node/elisp/Window-Point.html), [prefix keys](https://www.gnu.org/software/emacs/manual/html_node/elisp/Prefix-Keys.html) and [redisplay](https://www.gnu.org/software/emacs/manual/html_node/elisp/Forcing-Redisplay.html): separate viewport from editing position, use prefix maps and batch display.
- [xterm.js 5.5.0](https://github.com/xtermjs/xterm.js/tree/5.5.0) (`typings/xterm.d.ts`, `Buffer.ts`, `UnicodeService.ts`): physical terminal rows are output, not the document. [SBCL customization hooks](https://www.sbcl.org/manual/#customization-hooks-for-users) and [CLHS ED](https://www.lispworks.com/documentation/HyperSpec/Body/f_ed.htm): keep the editor entry point separate from frontend selection; Miser needs no SBCL hook chain.
