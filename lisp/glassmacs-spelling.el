;;; glassmacs-spelling.el --- Check-only spell checking -*- lexical-binding: t; -*-

;; Aquamacs checked spelling with the macOS system spell checker, built into
;; its patched Emacs.  GNU Emacs has no such integration; it talks to an
;; external checker through ispell.el.  Glassmacs finds one (preferring
;; enchant-2, whose AppleSpell provider uses the macOS system dictionaries;
;; `brew install enchant'), and offers spell checking that only ever
;; reports misspellings.
;;
;; Literal text policy: spell checking never changes text by itself.  There
;; is no autocorrect, no correction while typing and no abbrev creation
;; from corrections.  A word changes only when you choose a correction
;; explicitly (from the right-click menu, `ispell-word', or flyspell's
;; C-. and C-; commands).  Checking while typing is on by default and,
;; when turned on, applies to prose modes only, never to source code.

(require 'cl-lib)
(require 'subr-x)

(defgroup glassmacs-spelling nil
  "Spell checking for Glassmacs."
  :group 'glassmacs)

(defcustom glassmacs-spelling-programs '("enchant-2" "hunspell" "aspell")
  "Spell checking programs to use, in order of preference.
enchant-2 uses the macOS system dictionaries through its AppleSpell
provider (install it with `brew install enchant')."
  :type '(repeat string)
  :group 'glassmacs-spelling)

(defun glassmacs-spelling--set-while-typing (symbol value)
  "Set SYMBOL to VALUE and apply it to open prose buffers."
  (set-default symbol value)
  (when (fboundp 'glassmacs-spelling--apply-to-buffers)
    (glassmacs-spelling--apply-to-buffers)))

(defcustom glassmacs-check-spelling-while-typing t
  "Whether prose buffers underline misspelled words as you type.
This only marks words with a wavy underline; it never changes text.  It applies to
`text-mode' and modes derived from it, not to programming modes."
  :type 'boolean
  :set #'glassmacs-spelling--set-while-typing
  :group 'glassmacs-spelling)

(defvar-local glassmacs-spelling-buffer-policy 'inherit
  "Buffer override: inherit, on or off.  Never saved to preferences.")
(put 'glassmacs-spelling-buffer-policy 'permanent-local t)

(defun glassmacs-spelling--prose-p ()
  "Whether Glassmacs may enable checking in this buffer."
  (and (derived-mode-p 'text-mode)
       (not (or (minibufferp) buffer-read-only
                (derived-mode-p 'prog-mode 'comint-mode 'special-mode)))))

(defun glassmacs-spelling-buffer-enabled-p ()
  "Return effective check-while-typing preference for this buffer."
  (and (glassmacs-spelling--prose-p)
       (pcase glassmacs-spelling-buffer-policy
         ('off nil) ('on t) (_ glassmacs-check-spelling-while-typing))))

(defun glassmacs-spelling--apply-buffer ()
  "Apply current buffer policy without altering global preferences."
  (if (glassmacs-spelling-buffer-enabled-p)
      (glassmacs-spelling--maybe-enable)
    (when (bound-and-true-p flyspell-mode)
      (flyspell-mode -1))))

(defun glassmacs-toggle-buffer-spelling ()
  "Toggle checking in this buffer only."
  (interactive)
  (unless (glassmacs-spelling--prose-p)
    (user-error "Glassmacs spelling is available in editable prose buffers"))
  (let ((enable (not (or (bound-and-true-p flyspell-mode)
                         (glassmacs-spelling-buffer-enabled-p)))))
    (when enable (glassmacs-spelling--require-program))
    (setq glassmacs-spelling-buffer-policy (if enable 'on 'off))
    (glassmacs-spelling--apply-buffer)
    (message "Spelling in this buffer: %s" (if enable "on" "off"))))

(defun glassmacs-reset-buffer-spelling ()
  "Restore the global spelling preference in this buffer."
  (interactive)
  (setq glassmacs-spelling-buffer-policy 'inherit)
  (glassmacs-spelling--apply-buffer))

(defvar ispell-program-name)
(defvar flyspell-mode-map)

;; Keep M-TAB as completion rather than a correction key.  Set before
;; flyspell.el loads, because flyspell builds its keymap from this value.
(unless (boundp 'flyspell-use-meta-tab)
  (defvar flyspell-use-meta-tab)
  (setq flyspell-use-meta-tab nil))
;; Never turn a correction into an abbrev, which would later rewrite text
;; automatically when `abbrev-mode' is on.
(unless (boundp 'flyspell-abbrev-p)
  (defvar flyspell-abbrev-p)
  (setq flyspell-abbrev-p nil))

(with-eval-after-load 'flyspell
  ;; Respect saved face customizations; use native Emacs wavy underlines.
  (unless (get 'flyspell-incorrect 'saved-face)
    (face-spec-set 'flyspell-incorrect
                   '((t (:underline (:style wave :color "#d34b4b")))) 'face-defface-spec))
  (unless (get 'flyspell-duplicate 'saved-face)
    (face-spec-set 'flyspell-duplicate
                   '((t (:underline (:style wave :color "#b87928")))) 'face-defface-spec))
  (unless (get 'flyspell-use-meta-tab 'saved-value)
    (define-key flyspell-mode-map (kbd "M-TAB") nil)))

(defun glassmacs-spelling-program ()
  "Return the full name of the first available spell checking program."
  (cl-some #'executable-find glassmacs-spelling-programs))

(defun glassmacs-spelling-configure ()
  "Use the preferred available checker unless the user chose one.
Return the program, or nil when none is installed."
  (let ((program (glassmacs-spelling-program)))
    (when (and program
               (not (get 'ispell-program-name 'saved-value))
               (not (get 'ispell-program-name 'customized-value)))
      (require 'ispell)
      (setq ispell-program-name program))
    program))

(defun glassmacs-spelling--maybe-enable ()
  "Turn on check-only spell checking in this prose buffer when enabled."
  (when (and (glassmacs-spelling-buffer-enabled-p)
             (not (bound-and-true-p flyspell-mode))
             (glassmacs-spelling-program))
    (condition-case nil
        (progn (setq-local flyspell-abbrev-p nil)
               (flyspell-mode 1))
      (error (when (bound-and-true-p flyspell-mode) (flyspell-mode -1))))))

(add-hook 'after-change-major-mode-hook #'glassmacs-spelling--maybe-enable)

(defun glassmacs-spelling--apply-to-buffers ()
  "Apply `glassmacs-check-spelling-while-typing' to open prose buffers."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (derived-mode-p 'text-mode)
        (glassmacs-spelling--apply-buffer)))))

(defun glassmacs-spelling--require-program ()
  "Return the configured checker or explain how to install one."
  (or (glassmacs-spelling-configure)
      (user-error "No spell checker found; install one with `brew install enchant' (uses the macOS dictionaries) or `brew install hunspell'")))

(defun glassmacs-toggle-spell-checking ()
  "Toggle and persist checking spelling while typing in prose buffers."
  (interactive)
  (unless glassmacs-check-spelling-while-typing
    (glassmacs-spelling--require-program))
  (customize-save-variable 'glassmacs-check-spelling-while-typing
                           (not glassmacs-check-spelling-while-typing))
  (message "Check spelling while typing: %s"
           (if glassmacs-check-spelling-while-typing "on" "off")))

(defun glassmacs-spelling--protected-position-p (position)
  "Return non-nil for a protected code position, irrespective of word shape."
  (or (glassmacs-spelling--code-face-p position)
      (and (fboundp 'glassmacs-chunks-code-position-p)
           (glassmacs-chunks-code-position-p position))))

(defun glassmacs-spelling--review-word-allowed-p (start end)
  "Check a complete word span and the major mode's own predicate."
  (and (not (glassmacs-spelling-skip-word-p start end))
       (not (cl-loop for pos from start below end
                     thereis (glassmacs-spelling--protected-position-p pos)))
       (let ((predicate (if (eq flyspell-generic-check-word-predicate
                                #'glassmacs-spelling--flyspell-predicate)
                            glassmacs-spelling--mode-predicate
                          flyspell-generic-check-word-predicate)))
         (or (not (functionp predicate))
             (save-excursion (goto-char end)
                             (save-match-data (funcall predicate)))))))

(defun glassmacs-check-spelling ()
  "Review eligible prose words in the region or document, without editing code.
Use upstream interactive word correction, not document-wide replacement.
Protected occurrences do not exempt identical words elsewhere."
  (interactive)
  (when (or (eq glassmacs-spelling-buffer-policy 'off)
            (minibufferp) buffer-read-only
            (derived-mode-p 'prog-mode 'comint-mode 'special-mode))
    (user-error "Spelling is disabled or unsafe in this buffer"))
  (glassmacs-spelling--require-program)
  (require 'ispell)
  (require 'flyspell)
  (when glassmacs-spelling-skip-r-names
    (ignore-errors (glassmacs-spelling-refresh-r-names t)))
  (let ((start (if (use-region-p) (region-beginning) (point-min)))
        (limit (copy-marker (if (use-region-p) (region-end) (point-max)) t))
        (flyspell-abbrev-p nil))
    (unwind-protect
        (save-excursion
          (goto-char start)
          (when (and (> (point) (point-min))
                     (looking-at-p "[[:alpha:]]")
                     (save-excursion (backward-char) (looking-at-p "[[:alpha:]]")))
            (skip-chars-forward "[:alpha:]" limit))
          (while (re-search-forward "[[:alpha:]]+" limit t)
            (let* ((from (match-beginning 0))
                   (to (match-end 0))
                   (next (copy-marker to t)))
              (unwind-protect
                  (when (and (not (and (= to limit) (looking-at-p "[[:alpha:]]")))
                             (glassmacs-spelling--review-word-allowed-p from to))
                    ;; Narrow to this exact occurrence: even an upstream
                    ;; replace-all action cannot reach protected siblings.
                    (save-restriction
                      (narrow-to-region from to)
                      (goto-char (point-min))
                      (ispell-word)))
                (goto-char next)
                (set-marker next nil)))))
      (set-marker limit nil))))

;;; Words that are not prose
;;
;; Code, identifiers and the names of loaded R objects and functions are
;; not misspellings.  They are skipped by checking, never added to a file:
;; flyspell asks a buffer-local predicate before checking each word, which
;; Glassmacs chains after the mode's own predicate (which already skips,
;; for example, Markdown code), and explicit review checks eligible occurrences individually.

(defcustom glassmacs-spelling-skip-code t
  "Whether spell checking skips code.
Skips R chunks and inline R code in R Markdown, Quarto and Sweave
documents, words shown in a code face (`glassmacs-spelling-code-faces') and
identifier-shaped words: containing an underscore, a dot or a digit, or a
lowercase letter followed by a capital (my_data, data.frame, ggplot2,
readRDS)."
  :type 'boolean
  :group 'glassmacs-spelling)

(defcustom glassmacs-spelling-code-faces
  '(markdown-code-face markdown-inline-code-face markdown-pre-face
    font-latex-math-face font-latex-verbatim-face)
  "Faces marking code or math, whose words spell checking skips."
  :type '(repeat face)
  :group 'glassmacs-spelling)

(defcustom glassmacs-spelling-skip-r-names t
  "Whether spell checking skips the names of loaded R objects and functions.
The names come from the buffer's R session: its explicit target, or the
only live session.  Glassmacs reads them with a hidden ls() over the
workspace and attached packages, only while R is idle (it never waits
for, queues behind or interrupts your work), when spell checking starts
in a buffer or a document check begins, and on
\[glassmacs-spelling-refresh-r-names].  While R is busy the previous
list is kept."
  :type 'boolean
  :group 'glassmacs-spelling)

(defcustom glassmacs-spelling-skip-emacs-symbols nil
  "Whether spell checking skips names of loaded Emacs functions and variables.
Off by default: ordinary words such as \"list\" and \"message\" are also
Emacs function names, so this mainly helps when writing about Emacs."
  :type 'boolean
  :group 'glassmacs-spelling)

(defvar glassmacs-r-target-session)
(declare-function glassmacs-sessions-live "glassmacs-sessions" ())
(declare-function glassmacs-sessions-find "glassmacs-sessions" (id-or-process))
(declare-function glassmacs-session-process "glassmacs-sessions" (session))
(declare-function ess-get-words-from-vector "ess-inf"
                  (command &optional no-prompt-check wait proc timeout))
(declare-function flyspell-get-word "flyspell" (&optional following extra-otherchars))
(defvar flyspell-generic-check-word-predicate)
(defvar ispell-buffer-session-localwords)

(defvar-local glassmacs-spelling--r-names nil
  "Hash table of R names read from a session, or nil before the first read.")

(defvar-local glassmacs-spelling--r-process nil
  "Exact process incarnation owning this buffer's name cache.")

(defun glassmacs-spelling--invalidate-r-names ()
  "Drop names when the target process changes or disappears."
  (when glassmacs-spelling--r-process
    (let* ((session (glassmacs-spelling--r-session))
           (process (and session (glassmacs-session-process session))))
      (unless (and (eq process glassmacs-spelling--r-process)
                   (process-live-p process))
        (setq glassmacs-spelling--r-names nil
              glassmacs-spelling--r-process nil)))))

(defconst glassmacs-spelling--r-names-command
  (concat "local({ out <- try({ envs <- c(list(globalenv()), "
          "lapply(search()[-1], as.environment)); "
          "unique(unlist(lapply(envs, function(e) tryCatch(ls(e, all.names = TRUE), "
          "error = function(c) character())))) }, silent = TRUE); "
          "if (inherits(out, \"try-error\")) out <- character(); "
          "print(out, max = 1e6) })\n")
  "R code listing workspace objects and attached packages' names.
It only reads; `print' with a large max avoids truncating long lists.")

(defun glassmacs-spelling--r-session ()
  "Return this buffer's R session without prompting, or nil.
That is its explicit target when live, otherwise the only live session."
  (when (fboundp 'glassmacs-sessions-live)
    (let ((live (glassmacs-sessions-live)))
      (if (bound-and-true-p glassmacs-r-target-session)
          (car (memq (glassmacs-sessions-find glassmacs-r-target-session) live))
        (and live (null (cdr live)) (car live))))))

(defun glassmacs-spelling-refresh-r-names (&optional quiet)
  "Read the loaded R object and function names spell checking skips.
Only reads when the buffer's R session is idle.  With QUIET, report
nothing.  Return the number of names, or nil when nothing was read."
  (interactive)
  (let* ((session (glassmacs-spelling--r-session))
         (process (and session (glassmacs-session-process session))))
    (glassmacs-spelling--invalidate-r-names)
    (cond
     ((or (and session (fboundp 'glassmacs-r-session-remote-p)
               (glassmacs-r-session-remote-p session))
          (file-remote-p default-directory))
      (setq glassmacs-spelling--r-names nil glassmacs-spelling--r-process nil)
      (unless quiet (message "Spelling does not query remote R sessions"))
      nil)
     ((not (and process (process-live-p process)
                (fboundp 'ess-get-words-from-vector)))
      (unless quiet (message "No R session to read names from"))
      nil)
     ((process-get process 'busy)
      (unless quiet (message "R is busy; keeping the previous names"))
      nil)
     (t
      (let ((names (ess-get-words-from-vector
                    glassmacs-spelling--r-names-command nil nil process 10))
            (table (make-hash-table :test #'equal)))
        (dolist (name names)
          (puthash name t table))
        (setq glassmacs-spelling--r-names table
              glassmacs-spelling--r-process process)
        (unless quiet
          (message "Spell checking skips %d R names" (hash-table-count table)))
        (hash-table-count table))))))

(defun glassmacs-spelling--identifier (start end characters)
  "Return the run of CHARACTERS around the word from START to END.
Trailing dots are dropped, so a sentence's final period is not part of it."
  (save-excursion
    (let ((from (progn (goto-char start) (skip-chars-backward characters) (point)))
          (to (progn (goto-char end) (skip-chars-forward characters) (point))))
      (string-trim-right (buffer-substring-no-properties from to) "\\.+"))))

(defun glassmacs-spelling--code-face-p (position)
  "Return non-nil when POSITION has one of `glassmacs-spelling-code-faces'."
  (let ((face (get-text-property position 'face)))
    (cl-some (lambda (f) (memq f glassmacs-spelling-code-faces))
             (if (listp face) face (list face)))))

(defun glassmacs-spelling--code-like-p (identifier)
  "Return non-nil when IDENTIFIER looks like code rather than a word."
  (let ((case-fold-search nil))
    (string-match-p "[_.0-9]\\|[[:lower:]][[:upper:]]" identifier)))

(defun glassmacs-spelling-skip-word-p (start end)
  "Return non-nil when the word from START to END is not prose to check."
  (glassmacs-spelling--invalidate-r-names)
  (save-match-data
   (let ((word (buffer-substring-no-properties start end))
        (identifier (glassmacs-spelling--identifier start end "[:alnum:]_.")))
    (or (and glassmacs-spelling-skip-code
             (or (glassmacs-spelling--code-face-p start)
                 ;; R chunks and inline R code in R Markdown, Quarto, Sweave.
                 (and (fboundp 'glassmacs-chunks-code-position-p)
                      (glassmacs-chunks-code-position-p start))
                 (glassmacs-spelling--code-like-p identifier)
                 (let ((symbol (intern-soft
                                (glassmacs-spelling--identifier
                                 start end "[:alnum:]_.-"))))
                   (and symbol (commandp symbol)
                        (string-match-p "-" (symbol-name symbol))))))
        (and glassmacs-spelling-skip-r-names
             glassmacs-spelling--r-names
             (or (gethash identifier glassmacs-spelling--r-names)
                 (gethash word glassmacs-spelling--r-names)))
        (and glassmacs-spelling-skip-emacs-symbols
             (let ((symbol (intern-soft
                            (glassmacs-spelling--identifier start end "[:alnum:]_.-"))))
               (and symbol (or (fboundp symbol) (boundp symbol)))))))))

(defvar-local glassmacs-spelling--mode-predicate nil
  "The mode's own flyspell word predicate, called before Glassmacs's.")

(defun glassmacs-spelling--flyspell-predicate ()
  "Check the word at point only if the mode and Glassmacs both allow it."
  (and (or (not (functionp glassmacs-spelling--mode-predicate))
           (funcall glassmacs-spelling--mode-predicate))
       (let ((word (save-excursion (flyspell-get-word))))
         (not (and word
                   (glassmacs-spelling-skip-word-p (nth 1 word) (nth 2 word)))))))

(defun glassmacs-spelling--install-predicate ()
  "Chain Glassmacs's word filter after the mode's flyspell predicate."
  (when (and (bound-and-true-p flyspell-mode)
             (not (eq flyspell-generic-check-word-predicate
                      #'glassmacs-spelling--flyspell-predicate)))
    (setq glassmacs-spelling--mode-predicate flyspell-generic-check-word-predicate)
    (setq flyspell-generic-check-word-predicate
          #'glassmacs-spelling--flyspell-predicate)
    (when glassmacs-spelling-skip-r-names
      (ignore-errors (glassmacs-spelling-refresh-r-names t)))))

(add-hook 'flyspell-mode-hook #'glassmacs-spelling--install-predicate)

(defun glassmacs-spelling--skipped-words (start end)
  "Return the distinct words from START to END that checking should skip."
  (let ((case-fold-search nil) (skipped (make-hash-table :test 'equal)) words)
    (save-excursion
      (goto-char start)
      (while (re-search-forward "[[:alpha:]]+" end t)
        (let ((word (match-string-no-properties 0)))
          (when (and (not (gethash word skipped))
                     (glassmacs-spelling-skip-word-p (match-beginning 0)
                                                     (match-end 0)))
            (puthash word t skipped)
            (push word words)))))
    words))

(provide 'glassmacs-spelling)
;;; glassmacs-spelling.el ends here
