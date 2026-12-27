# Wasm REPL and Second-Climacs Editor

Run `make` here, then `python3 -m http.server --directory build/www 8000`.
Open <http://localhost:8000/>. The build clones the `jffi` branch of
<https://github.com/li-yiyang/miser> into `build/miser` (override with
`MISER_DIR`, `MISER_REPO` or `MISER_BRANCH`), builds its browser Wasm runtime,
release world and modules with Emscripten and SBCL, and compiles the frontend
tapes with that checkout's native `miser-vm`. It needs `git`, `curl`,
`shasum` or `sha256sum`, `tar`, `patch`, `sbcl`, `emcc` (Emscripten
4.x) and `node`; run `make update-miser` to refresh the Miser checkout.

The editor is the unmodified upstream
[Second-Climacs](https://github.com/li-yiyang/Second-Climacs) terminal
frontend. Its repository is fetched without a pinned revision during the
build, together with its current direct dependencies (`text.editing`,
`text.editor-buffer`, `incrementalist` and `Eclector`). Host SBCL/ASDF orders
the editor sources; Miser compiles them into the lazy `ed.tape`.

```lisp
(+ 1 2)                      ; 3
(ed)                         ; resume the editor session
(ed nil)                     ; same: resume only
(ed "notes.lisp")            ; open a file name or pathname
(ed 'car)                    ; open CAR's Miser definition source and position
```

`(ed)` and `(ed nil)` never open a new target; they resume the persistent
editor session. `(ed FILE)` keeps its file-opening behavior. `(ed SYMBOL)`
uses Miser's `definition-source` (after testing the symbol's definition kind
through Miser introspection), resolves its recorded source path, converts
Miser's byte offset to a line/column, opens the file and moves point there.

In the editor, `C-x C-f` finds a file, `C-x C-s` saves, `C-x b` switches
buffers, `C-x C-c` quits the editor frontend (buffers remain available for
the next `(ed)`), and `M-x` invokes a named command. Basic Emacs movement and
editing commands are available; see the upstream Second-Climacs documentation
for the full set. Leaving the editor returns to the REPL prompt.

## Files and architecture

| File | Responsibility |
| --- | --- |
| `src/xterm.lisp` | Wraps the browser's xterm.js `Terminal`: output, dimensions, focus, input routing/queue, and the single `onData`/`onResize` subscriptions. No REPL or editor policy. |
| `src/repl.lisp` | Event-driven, terminal-independent REPL evaluation and output. Line input is delegated to `repl:*readline-function*`; provides the `CL:ED` entry point and lazy-loads `ed.tape`. |
| `src/ed.lisp` | Browser adapter over `second-climacs-term-base`. Supplies a queue-backed terminal driver to upstream `run-editor`, handles `(ed ...)` targets (file or Miser symbol definition), and manages the browser screen. |
| `src/miser-compat.lisp` | Small UIOP subset on Miser needed by the unmodified upstream editor. |
| `index.html` | Creates xterm.js and calls `(xterm:main)`. |
| `tools/fetch.sh` | Fetches build-only sources, including Second-Climacs and its dependencies. |
| `tools/sources.lisp` | Uses host ASDF to order editor sources and pack the English dictionary. |
| `tools/closer-mop.asd`, `tools/closer-mop.lisp` | Minimal CLOSER-MOP package aliases for unmodified Eclector on Miser. |
| `tools/miser-garbage.lisp` | Minimal TRIVIAL-GARBAGE weak-pointer shim for Flexichain. |
| `tools/spell-english.lisp` | Packed-dictionary English wrapper replacing Spell's slow loader. |

`repl.lisp` does not call xterm.js. `xterm:main` creates the terminal wrapper,
clears and focuses the terminal, and starts the REPL with a writer function;
it installs callbacks that forward raw data and resize notifications to the
current REPL handler.

The demo does not replace upstream's event loop: `ed.lisp` builds a
`term:terminal` backed by a JavaScript input queue, calls upstream
`second-climacs-term-base::run-editor`, and lets upstream handle event
decoding, command dispatch, redisplay and its persistent session frame.
xterm.js input is routed in JavaScript into an editor queue while the editor
is active, so input can be consumed at cooperative browser yields without
re-entering a suspended Lisp callback. On exit upstream suspends the frame;
the demo leaves the alternate screen and returns to the REPL. A later
`(ed)`/`(ed nil)` resumes the same frame, buffers, point and viewports.

## Miser definition lookup

`(ed SYMBOL)` first classifies the symbol with Miser predicates (macro,
function/generic-function, compiler macro, variable/constant, class/type and
fallback definition kinds), then asks `miser-ext:definition-source` for the
matching `(file position)`. Miser records files relative to its source tree,
so the demo maps `src/` to `/miser/src/` through
`miser-ext:*source-lookup-translations*` and converts the zero-based UTF-8
byte position to an editor line/column before opening the file. Missing
definition or source files report an error without creating an empty buffer.

## Readline

REPL line editing goes through `repl:*readline-function*`, which is called as
`(funcall *readline-function* prompt write continuation)` and returns a
function accepting raw terminal input strings. When a line is complete it
calls `continuation` with the line string.

The default is intentionally minimal: printable input, backspace/Delete, and
Enter. It has no cursor movement, arrow-key history, or line history. Bind
`repl:*readline-function*` to replace it:

```lisp
(setf repl:*readline-function*
      (lambda (prompt write continuation)
        (funcall write prompt)
        (lambda (data)
          ;; Inspect DATA, echo as desired, then:
          (funcall continuation data))))
```

A custom function can maintain its own input state and redraw through `write`;
call `repl:*readline-function*` replacement before evaluation, since the REPL
starts the next line immediately after `continuation` returns.

## Build and checks

`make` builds the Wasm runtime and tapes into `build/www/`. The editor tape is
loaded lazily on the first `(ed)` call.

`make check-ed` runs native Miser checks without JavaScript: default readline
input/delete/Enter and ignored arrow sequences, a custom `*readline-function*`,
the lazy editor entry, Miser definition-kind/byte-offset helpers, and upstream
frame typing/movement/redisplay using a recording terminal.

Run `node tests/check.cjs chrome` (requires Playwright and its Chrome for
Testing install, or set `CHROME` to the browser executable) and
`node tests/check.cjs safari` (opens a Safari tab on macOS). These check
startup, REPL evaluation, minimal readline delete and ignored arrows, lazy
editor loading, alternate-screen mouse tracking, editing commands, immediate
frontend exit, resuming the same buffer/point with `(ed)` and `(ed nil)`, file
targets, `(ed 'car)` Miser definition lookup, and restoration of the REPL
screen and modes. Set `XTERM_MODULES` to a directory containing
`@xterm/xterm@5.5.0` and `@xterm/addon-fit@0.10.0` installed by npm to avoid
CDN latency.

Upstream Second-Climacs itself is unmodified. The only remaining source
patches are two minimal Miser compatibility patches for external libraries
(`text.editing` congruent CLOS method lambda lists and `trivial-gray-streams`
Gray-stream support); the other compatibility glue lives in demo-local shims.
The editor's direct sources are published in `build/www/ed-sources.tar.gz`.
