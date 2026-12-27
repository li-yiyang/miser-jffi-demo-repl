;;;; miser-garbage.lisp --- minimal TRIVIAL-GARBAGE for Flexichain on Miser.

(defpackage #:trivial-garbage
  (:use #:cl)
  (:export #:weak-pointer-p #:make-weak-pointer #:weak-pointer-value))

(in-package #:trivial-garbage)

(defun weak-pointer-p (object)
  (miser-ext:weak-pointer-p object))

(defun make-weak-pointer (object)
  (miser-ext:make-weak-pointer object))

(defun weak-pointer-value (weak-pointer)
  (miser-ext:weak-pointer-value weak-pointer))
