;;; test-glassmacs-characters.el --- Character and R assignment tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'glassmacs-characters)
(require 'glassmacs-r)

(ert-deftest glassmacs-characters-known-plain-text-equivalents ()
  (should (equal (glassmacs-characters--ascii ?“) "\""))
  (should (equal (glassmacs-characters--ascii ?−) "-"))
  (should (equal (glassmacs-characters--ascii ?ﬁ) "fi"))
  (should (equal (glassmacs-characters--ascii ?é) "e"))
  (should (equal (glassmacs-characters--ascii ?\u200b) ""))
  (should-not (glassmacs-characters--ascii ?漢)))

(ert-deftest glassmacs-characters-only-warns-on-real-problems ()
  (with-temp-buffer
    (text-mode)
    (insert "naïve café — 中文\n")
    (glassmacs-characters-scan)
    (should-not glassmacs-characters--overlays)
    (insert "bad\u200bspace")
    (glassmacs-characters-scan)
    (should (= (length glassmacs-characters--overlays) 1))
    (should (equal (buffer-substring-no-properties (point-min) (point-max))
                   "naïve café — 中文\nbad\u200bspace"))))

(ert-deftest glassmacs-characters-opt-in-review-all-keeps-valid-unicode ()
  (with-temp-buffer
    (text-mode)
    (insert "café α")
    (glassmacs-characters-scan)
    (should-not glassmacs-characters--overlays)
    (glassmacs-characters-toggle-show-all)
    (should (= 2 (length glassmacs-characters--overlays)))
    (should (equal (buffer-string) "café α"))))

(ert-deftest glassmacs-characters-flags-bidi-and-hidden-control ()
  (with-temp-buffer
    (fundamental-mode)
    (insert "a\u202e b" (string 27))
    (glassmacs-characters-scan)
    (should (= 2 (length glassmacs-characters--overlays)))))

(ert-deftest glassmacs-characters-r-operator-not-typographic-prose ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (setq major-mode 'ess-r-mode)
    (insert "x ← 3\nvalue ≤ 3\n")
    (glassmacs-characters-scan)
    (should (= 2 (length glassmacs-characters--overlays))))
  (with-temp-buffer
    (text-mode)
    (insert "a ≤ b — explanatory text")
    (glassmacs-characters-scan)
    (should-not glassmacs-characters--overlays)))

(ert-deftest glassmacs-characters-long-scripts-scan-near-point ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (setq major-mode 'ess-r-mode)
    (insert (make-string 500 ?x) " ≤ ")
    (goto-char (point-max))
    (let ((glassmacs-characters-max-scan 60))
      (glassmacs-characters-scan)
      (should (= 1 (length glassmacs-characters--overlays))))))

(ert-deftest glassmacs-characters-encoding-compatibility ()
  (with-temp-buffer
    (setq buffer-file-coding-system 'us-ascii)
    (should (glassmacs-characters--unencodable-p ?é))
    (should-not (glassmacs-characters--unencodable-p ?a))
    (should (equal (glassmacs-characters--convert "café α" 'encoding)
                   "cafe α"))
    (setq buffer-file-coding-system 'utf-8-unix)
    (should-not (glassmacs-characters--unencodable-p ?漢))
    (should (equal (glassmacs-characters--convert "café α" 'encoding)
                   "café α"))))

(ert-deftest glassmacs-characters-unknowns-preserved-on-bulk-conversion ()
  (with-temp-buffer
    (should (equal (glassmacs-characters--convert "汉字 — test" 'ascii)
                   "汉字 -- test"))
    (should (equal (glassmacs-characters--convert "Москва αβ —" 'ascii)
                   "Москва αβ --"))))

(ert-deftest glassmacs-characters-conversion-requires-approval ()
  (with-temp-buffer
    (insert "“café”")
    (cl-letf (((symbol-function 'display-buffer) (lambda (&rest _) nil))
              ((symbol-function 'yes-or-no-p) (lambda (&rest _) nil)))
      (glassmacs-characters-convert-region-ascii (point-min) (point-max)))
    (should (equal (buffer-string) "“café”"))
    (cl-letf (((symbol-function 'display-buffer) (lambda (&rest _) nil))
              ((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
      (glassmacs-characters-convert-region-ascii (point-min) (point-max)))
    (should (equal (buffer-string) "\"cafe\""))))

(ert-deftest glassmacs-r-aquamacs-hyphen-inserts-assignment-and-double-escapes ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (setq major-mode 'ess-r-mode)
    (glassmacs-r-assignment-mode 1)
    (should (eq (lookup-key glassmacs-r-assignment-mode-map (kbd "-"))
                #'glassmacs-r-insert-assignment-or-hyphen))
    (glassmacs-r-insert-assignment-or-hyphen)
    (should (equal (buffer-string) "<-"))
    (let ((last-command 'glassmacs-r-insert-assignment-or-hyphen))
      (glassmacs-r-insert-assignment-or-hyphen))
    (should (equal (buffer-string) "-"))
    (glassmacs-r-assignment-mode -1)
    (should-not glassmacs-r-assignment-mode)))

(ert-deftest glassmacs-r-aquamacs-hyphen-is-literal-in-strings ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (setq major-mode 'ess-r-mode)
    (insert "\"inside ")
    (glassmacs-r-insert-assignment-or-hyphen)
    (should (equal (buffer-string) "\"inside -"))
    (let ((last-command 'glassmacs-r-insert-assignment-or-hyphen))
      (glassmacs-r-insert-assignment-or-hyphen))
    (should (equal (buffer-string) "\"inside --"))))

(ert-deftest glassmacs-r-aquamacs-hyphen-never-rewrites-stale-input ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (setq major-mode 'ess-r-mode)
    (glassmacs-r-insert-assignment-or-hyphen)
    (insert "x")
    (let ((last-command 'glassmacs-r-insert-assignment-or-hyphen))
      (glassmacs-r-insert-assignment-or-hyphen))
    (should (equal (buffer-string) "<-x<-"))))

(ert-deftest glassmacs-r-assignment-preserves-explicit-operators ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (dolist (prefix '("<" "<<"))
      (erase-buffer)
      (insert prefix)
      (glassmacs-r-insert-assignment-or-hyphen)
      (should (equal (buffer-string) (concat prefix "-"))))))

(provide 'test-glassmacs-characters)
