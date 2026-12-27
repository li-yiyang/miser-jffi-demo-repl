;;;; repl.lisp --- Event-driven REPL with a configurable readline function.

(defpackage #:repl
  (:use #:cl)
  (:export
   #:start
   #:handle-input-string
   #:handle-resize
   #:suspend-prompt
   #:resume-prompt
   #:set-input-handler
   #:set-resize-handler
   #:*readline-function*
   #:prompt-string
   #:evaluate-line)
  (:documentation
   "Event-driven REPL for the Miser Wasm example.

The REPL does not know about TTYs or JavaScript. The browser layer supplies
one writer function, and line input is delegated to *READLINE-FUNCTION*:
a function of PROMPT, WRITE and CONTINUATION that returns an input handler.
The handler accepts xterm.js data strings and calls CONTINUATION with the
submitted line. The default readline only supports input, backspace/delete
and Enter; it intentionally has no cursor movement or line history."))

(in-package #:repl)

;;;; Terminal-independent output

(defvar *write-function* nil
  "Function of one string that writes to the active terminal.")

(defun emit (string)
  "Write STRING directly to the terminal and return it."
  (if *write-function*
      (funcall *write-function* string)
      (write-string string *standard-output*))
  string)

;;;; Input and prompt state

(defvar *input-handler* nil
  "Current handler for raw terminal input strings.")

(defvar *resize-handler* nil
  "Current function called after a terminal resize.")

(defvar *prompt-suspended-p* nil
  "True while another interaction (such as the editor) owns the terminal.")

(defvar *current-package* (find-package "CL-USER")
  "The package used by the next form.")

(defun prompt-string ()
  "Return the prompt for *CURRENT-PACKAGE*."
  (format nil "~A> " (let ((name (package-name *current-package*)))
                       (dolist (nickname (package-nicknames *current-package*) name)
                         (when (< (length nickname) (length name))
                           (setq name nickname))))))

(defun set-input-handler (function)
  "Install FUNCTION as the handler for raw terminal input strings."
  (setq *input-handler* function))

(defun set-resize-handler (function)
  "Install FUNCTION as the resize callback."
  (setq *resize-handler* function))

(defun suspend-prompt ()
  "Stop the REPL from resuming its prompt after the current evaluation."
  (setq *prompt-suspended-p* t
        *input-handler* nil
        *resize-handler* nil)
  nil)

;;;; REPL history and evaluation

(defun %eval-and-print (form output print)
  "Evaluate FORM, update the REPL history variables, and print its values."
  (setq - form)
  (let ((values (multiple-value-list (eval form))))
    (setq +++ ++ ++ + + form
          /// // // / / values
          *** ** ** * * (car values))
    (when print
      (dolist (value values)
        (fresh-line output)
        (prin1 value output))
      (fresh-line output))))

(defun evaluate-line (line)
  "Evaluate LINE, collect its output, and return true on success.

When an interaction such as the editor suspends the prompt during evaluation,
the collected REPL output is discarded so it cannot corrupt the other screen."
  (let ((output (make-string-output-stream))
        (succeeded t))
    (let ((*package* *current-package*)
          (*standard-output* output)
          (*error-output* output))
      (unwind-protect
           (handler-case
               (let ((input (make-string-input-stream line))
                     (end (list 'end)))
                 (loop
                   (let ((form (read input nil end)))
                     (when (eq form end) (return))
                     (%eval-and-print form *standard-output* t))))
             (error (condition)
               (fresh-line *standard-output*)
               (format *standard-output* "; Error: ~A~%" condition)
               (setq succeeded nil)))
        (setq *current-package* *package*)))
    (unless *prompt-suspended-p*
      (let ((text (get-output-stream-string output)))
        (unless (zerop (length text))
          (emit text))))
    succeeded))

;;;; Minimal default readline

(defun default-readline (prompt write continuation)
  "Read one line without cursor movement or history.

PROMPT is printed with WRITE. The returned handler accepts raw terminal data
strings. Enter calls CONTINUATION with the accumulated line. Backspace and
the Delete key remove the last character; escape sequences for cursor keys
and history are ignored."
  (let ((line (make-array 16 :element-type 'character
                             :fill-pointer 0 :adjustable t))
        (escape-state 0)
        (parameters (make-array 8 :element-type 'character
                                  :fill-pointer 0 :adjustable t)))
    (labels ((line-string ()
               (copy-seq (coerce line 'string)))
             (redraw ()
               (funcall write
                        (concatenate 'string
                                     (string #\Return)
                                     prompt
                                     (line-string)
                                     (string #\Escape) "[K")))
             (delete-last ()
               (when (plusp (length line))
                 (decf (fill-pointer line))
                 (redraw)))
             (submit ()
               (let ((text (line-string)))
                 (funcall write
                          (coerce (list #\Return #\Newline) 'string))
                 (funcall continuation text)))
             (process (data)
               (loop for index from 0 below (length data)
                     for character = (char data index)
                     for code = (char-code character)
                     do (case escape-state
                          (0
                           (cond
                             ((= code 27)
                              (setq escape-state 1))
                             ((or (= code 13) (= code 10))
                              (submit)
                              (return))
                             ((or (= code 8) (= code 127))
                              (delete-last))
                             ((= code 3)
                              (setf (fill-pointer line) 0)
                              (redraw))
                             ((or (< code 32) (= code 127))
                              nil)
                             (t
                              (vector-push-extend character line)
                              (redraw))))
                          (1
                           (setq escape-state
                                 (cond ((= code 91) 2)
                                       ((= code 79) 3)
                                       ((= code 27) 1)
                                       (t 0))))
                          (2
                           (cond
                             ((<= 64 code 126)
                              (let ((final character)
                                    (parameter (copy-seq (coerce parameters 'string))))
                                (setf escape-state 0
                                      (fill-pointer parameters) 0)
                                (when (and (char= final #\~)
                                           (string= parameter "3"))
                                  (delete-last))))
                             ((and (< (fill-pointer parameters) 8)
                                   (or (<= 48 code 57) (= code 59)))
                              (vector-push-extend character parameters))))
                          (3
                           (setq escape-state 0))))))
      (setf escape-state 0
            (fill-pointer parameters) 0)
      (setq *resize-handler* #'redraw)
      (redraw)
      (lambda (data)
        (process data)))))

(defvar *readline-function* #'default-readline
  "Configurable readline function.

It is called as (FUNCALL *READLINE-FUNCTION* PROMPT WRITE CONTINUATION) and
must return a function accepting raw terminal input strings. When a line is
complete it calls CONTINUATION with the line string.")

;;;; REPL loop and terminal callbacks

(defun begin-readline ()
  (setq *prompt-suspended-p* nil
        *input-handler* nil
        *resize-handler* nil)
  (setq *input-handler*
        (funcall *readline-function*
                 (prompt-string)
                 #'emit
                 (lambda (line)
                   (submit-line line)))))

(defun submit-line (line)
  (setq *input-handler* nil
        *resize-handler* nil)
  (evaluate-line line)
  (unless *prompt-suspended-p*
    (begin-readline)))

(defun resume-prompt ()
  "Return control to the REPL prompt."
  (setq *prompt-suspended-p* nil)
  (begin-readline))

(defun handle-input-string (data)
  "Deliver raw terminal input DATA to the current handler."
  (handler-case
      (when *input-handler*
        (funcall *input-handler* data))
    (error (condition)
      (unless *prompt-suspended-p*
        (emit (format nil "~&; Input error: ~A~%" condition))
        (begin-readline))))
  nil)

(defun handle-resize ()
  "Notify the current interaction that the terminal was resized."
  (when *resize-handler*
    (handler-case (funcall *resize-handler*)
      (error (condition)
        (emit (format nil "~&; Resize error: ~A~%" condition)))))
  nil)

(defun start (&key write-function)
  "Start a REPL session using WRITE-FUNCTION for terminal output."
  (setq *write-function* write-function
        *current-package* (or (find-package "CL-USER") *package*)
        *prompt-suspended-p* nil
        *input-handler* nil
        *resize-handler* nil)
  (begin-readline)
  nil)

;;;; ED entry point

(defvar *ed-entry* nil
  "Editor entry point installed by ED.TAPE.")

(defun enter-editor (&optional target)
  "Load the editor on first use and open or resume it.
TARGET is a file designator, a symbol to locate through Miser, or NIL to
resume the current editor session."
  (unless *ed-entry*
    (require "miser-term")
    (load "MISER:ED.TAPE" :verbose nil))
  (funcall *ed-entry* target))

(miser-ext:with-unlocked-packages (:cl)
  (setf (symbol-function 'cl:ed) #'enter-editor))
