;;;; Native checks for the split REPL/editor tapes. Run with make check-ed.

(defpackage #:repl/tests
  (:use #:cl))

(in-package #:repl/tests)

;;; The default readline supports printable input, backspace/delete and Enter,
;;; and ignores cursor/history escape sequences.

(let (writes line)
  (let ((handler (funcall repl:*readline-function*
                          "CL-USER> "
                          (lambda (string) (push string writes))
                          (lambda (string) (setq line string)))))
    (funcall handler "ab")
    (funcall handler (string (code-char 127)))
    (funcall handler "c")
    (funcall handler (concatenate 'string
                                 (string (code-char 27)) "[A"))
    (funcall handler (concatenate 'string
                                 (string (code-char 27)) "[D"))
    (funcall handler "d")
    (funcall handler (concatenate 'string
                                 (string (code-char 27)) "[3~"))
    (assert (null line))
    (funcall handler (string (code-char 13))))
  (assert (equal line "ac") () "line=~S" line)
  (assert (some (lambda (text) (search "CL-USER> " text)) writes))
  (assert (equal (car (last writes)) (concatenate 'string
                                             (string #\Return)
                                             "CL-USER> "
                                             (string #\Escape) "[K"))))
(format t "~&Default readline passed.~%")

;;; *READLINE-FUNCTION* is replaceable; the REPL evaluates the submitted line
;;; and begins the next readline through the configured function.

(let ((output (make-string-output-stream))
      (calls 0))
  (let ((repl:*readline-function*
          (lambda (prompt write continuation)
            (incf calls)
            (funcall write prompt)
            (lambda (data)
              (declare (ignore data))
              (funcall continuation "(+ 1 2)")))))
    (repl:start :write-function
                (lambda (string)
                  (write-string string output)))
    (repl:handle-input-string "ignored")
    (let ((text (get-output-stream-string output)))
      (assert (search "CL-USER> " text))
      (assert (search "3" text) () "output=~S" text)
      (assert (= calls 2) () "calls=~D" calls))))
(format t "~&Custom readline passed.~%")

;;; The editor tape loaded and installed its entry point.

(assert (fboundp 'browser-ed:start))
(assert (eq (symbol-function 'cl:ed) #'repl::enter-editor))
(format t "~&ED entry passed.~%")

;;; Miser definition lookup classifies symbols and converts UTF-8 byte offsets.

(assert (eq :function (first (browser-ed::definition-kind-candidates 'car))))
(assert (eq :macro (first (browser-ed::definition-kind-candidates 'when))))
(assert (eq :variable (first (browser-ed::definition-kind-candidates '*package*))))
(assert (eq :constant (first (browser-ed::definition-kind-candidates 'nil))))
(multiple-value-bind (file position kind)
    (browser-ed::symbol-definition-source 'car)
  (assert (stringp file) () "file=~S" file)
  (assert (and (integerp position) (>= position 0)) () "position=~S" position)
  (assert (eq kind :function) () "kind=~S" kind))
(assert (equal (namestring
                (browser-ed::resolve-definition-pathname "src/kernel/lists.lisp"))
               "/miser/src/kernel/lists.lisp"))

(let* ((path (concatenate 'string "/tmp/miser-ed-offset-"
                          (write-to-string (get-universal-time)) ".lisp"))
       (content (concatenate 'string "ab" (string #\Newline)
                             "cd" (string #\Newline)
                             (string (code-char #x3bb)) "e")))
  (unwind-protect
       (progn
         (with-open-file (stream path :direction :output
                                      :if-exists :supersede
                                      :external-format :utf-8)
           (write-string content stream))
         (flet ((position (offset)
                  (multiple-value-list
                   (browser-ed::byte-offset-position path offset))))
           (assert (equal '(0 0) (position 0)))
           (assert (equal '(0 2) (position 2)))
           (assert (equal '(1 0) (position 3)))
           (assert (equal '(1 2) (position 5)))
           (assert (equal '(2 0) (position 6)))
           (assert (equal '(2 1) (position 8)))
           (assert (equal '(2 2) (position 9)))))
    (when (probe-file path) (delete-file path))))
(format t "~&ED definition helpers passed.~%")

;;; Drive the upstream frame with a recording terminal: display, insertion,
;;; newline, and movement all succeed without JavaScript.

(let* ((outputs '())
       (terminal
         (term::make-terminal
          :dimensions (lambda () (values 40 8))
          :reader (lambda (buffer timeout)
                    (declare (ignore buffer timeout))
                    (values 0 :timeout))
          :writer (lambda (string) (push string outputs))))
       (frame (second-climacs-term-base::make-frame terminal))
       (dispatch (lambda (event)
                   (second-climacs-term-base:dispatch-event frame event))))
  (second-climacs-term-base:redisplay frame)
  (assert (some (lambda (string) (search "Climacs" string)) outputs))
  (assert (eq (funcall dispatch '(:key #\a)) :redraw))
  (assert (equal "" (second-climacs-term-base::frame-message frame)))
  (assert (eq (funcall dispatch '(:key :return)) :redraw))
  (assert (equal "" (second-climacs-term-base::frame-message frame)))
  (assert (eq (funcall dispatch '(:key :left)) :redraw))
  (assert (equal "" (second-climacs-term-base::frame-message frame)))
  (second-climacs-term-base:redisplay frame))
(format t "~&ED frame dispatch passed.~%")

(format t "~&All editor/REPL checks passed.~%")
