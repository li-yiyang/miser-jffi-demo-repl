;;;; xterm.lisp --- Thin wrapper around the browser's xterm.js Terminal.

(defpackage #:xterm
  (:use #:cl)
  (:export
   #:*terminal*
   #:terminal
   #:make-terminal
   #:terminal-write
   #:terminal-size
   #:terminal-focus
   #:terminal-clear-screen
   #:set-input-function
   #:set-resize-function
   #:set-editor-input-active
   #:editor-input-shift
   #:editor-input-clear
   #:main)
  (:documentation
   "Minimal xterm.js adapter for the browser demo.

This layer owns every JavaScript access to xterm.js: writing output, reading
dimensions, focusing, and installing onData/onResize callbacks. It contains
no REPL evaluation or editor policy."))

(in-package #:xterm)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require "jffi"))

(defstruct (terminal (:constructor %make-terminal))
  js
  input-function
  resize-function
  data-callback
  resize-callback
  data-subscription
  resize-subscription)

(defvar *terminal* nil
  "The active browser-terminal wrapper, or NIL before MAIN runs.")

(defun make-terminal (js)
  "Wrap the xterm.js Terminal object JS."
  (%make-terminal :js js))

(defun terminal-write (terminal string)
  "Write STRING to TERMINAL."
  (j:call (j:oget (terminal-js terminal) "write") string)
  nil)

(defun terminal-size (terminal)
  "Return (VALUES COLS ROWS) for TERMINAL."
  (let ((js (terminal-js terminal)))
    (values (truncate (j:oget js "cols"))
            (truncate (j:oget js "rows")))))

(defun terminal-focus (terminal)
  "Give keyboard focus to TERMINAL."
  (j:call (j:oget (terminal-js terminal) "focus"))
  nil)

(defun terminal-clear-screen (terminal)
  "Clear the normal screen and show the cursor."
  (terminal-write terminal
                  (concatenate 'string
                               (string #\Escape) "[2J"
                               (string #\Escape) "[H"
                               (string #\Escape) "[?25h")))

(defun install-data-callback (terminal)
  (unless (terminal-data-subscription terminal)
    (let ((callback
            (j:callback
             (lambda (data)
               (let ((function (terminal-input-function terminal)))
                 (when function
                   (handler-case (funcall function data)
                     (error (condition)
                       (terminal-write
                        terminal
                        (format nil "~&; Terminal input error: ~A~%"
                                condition))))))))))
      ;; Route data in JavaScript so an editor callback can queue input
      ;; without re-entering a suspended Lisp callback.
      (setf (j:oget #j:window "miserTerminalLispInput") callback
            (terminal-data-callback terminal) callback
            (terminal-data-subscription terminal)
            (j:eval
             "(function () {
                const term = globalThis.miserTerminal;
                globalThis.miserEditorInputQueue = [];
                globalThis.miserEditorInputActive = false;
                globalThis.miserEditorInputShift = function () {
                  return globalThis.miserEditorInputQueue.length
                    ? globalThis.miserEditorInputQueue.shift() : false;
                };
                globalThis.miserEditorInputClear = function () {
                  globalThis.miserEditorInputQueue.length = 0;
                };
                return term.onData(function (data) {
                  if (globalThis.miserEditorInputActive) {
                    globalThis.miserEditorInputQueue.push(data);
                  } else if (globalThis.miserTerminalLispInput) {
                    globalThis.miserTerminalLispInput(data);
                  }
                });
              })()")))))

(defun install-resize-callback (terminal)
  (unless (terminal-resize-subscription terminal)
    (let ((callback
            (j:callback
             (lambda (event &optional ignored)
               (declare (ignore event ignored))
               (let ((function (terminal-resize-function terminal)))
                 (when function
                   (funcall function)))))))
      (setf (terminal-resize-callback terminal) callback
            (terminal-resize-subscription terminal)
            (j:call (j:oget (terminal-js terminal) "onResize") callback)))))

(defun set-input-function (terminal function)
  "Call FUNCTION with each input string delivered by xterm.js.
The onData subscription is created at most once per Terminal."
  (setf (terminal-input-function terminal) function)
  (install-data-callback terminal)
  function)

(defun set-resize-function (terminal function)
  "Call FUNCTION after each xterm.js resize.
The onResize subscription is created at most once per Terminal."
  (setf (terminal-resize-function terminal) function)
  (install-resize-callback terminal)
  function)

(defun set-editor-input-active (active)
  "Route xterm.js input to the editor queue while ACTIVE is true."
  (setf (j:oget #j:window "miserEditorInputActive") (if active t nil))
  nil)

(defun editor-input-shift ()
  "Return and remove the next queued xterm.js input string, or NIL."
  (j:call #j:window:miserEditorInputShift))

(defun editor-input-clear ()
  "Discard queued xterm.js input strings."
  (j:call #j:window:miserEditorInputClear)
  nil)

(defun main ()
  "Attach the REPL to the xterm.js terminal supplied by index.html."
  (let ((js #j:miserTerminal))
    (when (or (eq js j:+undefined+) (eq js j:+null+))
      (error "index.html did not define globalThis.miserTerminal."))
    (let ((terminal (make-terminal js)))
      (setq *terminal* terminal)
      (terminal-focus terminal)
      (terminal-clear-screen terminal)
      (set-input-function terminal
                          (lambda (data)
                            (repl:handle-input-string data)))
      (set-resize-function terminal
                           (lambda ()
                             (repl:handle-resize)))
      (repl:start :write-function
                  (lambda (string)
                    (terminal-write terminal string)))))
  nil)
