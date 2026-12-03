;;; glassmacs-characters.el --- Unicode and coding safety -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'subr-x)
(require 'ucs-normalize)

(defgroup glassmacs-characters nil "Character safety." :group 'glassmacs)
(defcustom glassmacs-characters-auto-review t
  "Review definitely problematic characters in editable buffers."
  :type 'boolean :group 'glassmacs-characters)
(defcustom glassmacs-characters-max-scan 200000
  "Limit per-pass scan length for responsive editing."
  :type 'integer :group 'glassmacs-characters)
(defface glassmacs-characters-warning
  '((t (:underline (:style wave :color "#4389bd"))))
  "Nonmutating diagnostic underline." :group 'glassmacs-characters)
(defconst glassmacs-characters--mapping
  '((?“ . "\"") (?” . "\"") (?‘ . "'") (?’ . "'")
    (?− . "-") (?– . "-") (?— . "--")
    (?× . "*") (?÷ . "/") (?≤ . "<=") (?≥ . ">=")
    (?≠ . "!=") (?… . "...") (?← . "<-") (?→ . "->") (?ﬁ . "fi") (?ﬂ . "fl")
    (?\u00a0 . " ") (?\u2007 . " ") (?\u202f . " ")
    (?\u200b . "") (?\u200c . "") (?\u200d . "") (?\ufeff . "")
    (?\u2060 . "") (?\u00ad . "")
    (?\u202a . "") (?\u202b . "") (?\u202c . "")
    (?\u202d . "") (?\u202e . "")
    (?\u2066 . "") (?\u2067 . "") (?\u2068 . "") (?\u2069 . "")
    (?α . "alpha") (?β . "beta") (?γ . "gamma")
    (?а . "a") (?е . "e") (?о . "o") (?р . "p"))
  "Possible plain text equivalents, never automatic corrections.")
(defconst glassmacs-characters--hidden
  '(?\u200b ?\u200c ?\u200d ?\ufeff ?\u2060 ?\u00ad
    ?\u202a ?\u202b ?\u202c ?\u202d ?\u202e
    ?\u2066 ?\u2067 ?\u2068 ?\u2069))
(defconst glassmacs-characters--unsafe-ascii-controls
  '(0 1 2 3 4 5 6 7 8 11 12 14 15 16 17 18 19 20 21 22
    23 24 25 26 27 28 29 30 31 127)
  "ASCII control characters except standard tab, LF and CR.")
(defconst glassmacs-characters--odd-spaces
  '(?\u00a0 ?\u2007 ?\u202f))
(defconst glassmacs-characters--r-operators
  '(?− ?× ?÷ ?≤ ?≥ ?≠ ?… ?← ?→ ?“ ?” ?‘ ?’))
(defconst glassmacs-characters--confusables '(?а ?е ?о ?р))
(defconst glassmacs-characters--single-only-replacements
  '(?а ?е ?о ?р ?α ?β ?γ)
  "Characters not safe to transliterate individually during bulk conversion.
Otherwise a partially recognized Greek or Cyrillic word could become
a misleading mixed-script word.  Single-character replacement remains
available explicitly.")
(defvar-local glassmacs-characters--overlays nil)
(defvar-local glassmacs-characters--timer nil)
(defvar-local glassmacs-characters--encoding-cache nil)
(defvar-local glassmacs-characters-show-all nil
  "When non-nil, also annotate all otherwise valid non-ASCII characters.")

(defun glassmacs-characters--target-coding ()
  "Return buffer target coding when it is explicitly constrained."
  (let ((base (and buffer-file-coding-system
                   (coding-system-base buffer-file-coding-system))))
    (unless (memq base '(nil undecided utf-8 utf-8-auto)) base)))

(defun glassmacs-characters--unencodable-p (char)
  "Whether CHAR cannot be represented in the buffer target encoding.
Cache by character and target encoding so multilingual documents remain fast."
  (when-let ((coding (and (> char 127) (glassmacs-characters--target-coding))))
    ;; Plain ASCII is representable in the supported text encodings, even
    ;; when find-coding-systems-string lists an ASCII-compatible alias.
    (unless (hash-table-p glassmacs-characters--encoding-cache)
      (setq glassmacs-characters--encoding-cache (make-hash-table :test 'equal)))
    (let* ((key (cons coding char))
           (cached (gethash key glassmacs-characters--encoding-cache :unknown)))
      (if (eq cached :unknown)
          (let ((unsupported
                 (not (cl-some (lambda (candidate)
                                 (eq coding (coding-system-base candidate)))
                               (find-coding-systems-string (char-to-string char))))))
            (puthash key unsupported glassmacs-characters--encoding-cache)
            unsupported)
        cached))))

(defun glassmacs-characters--r-code-p (pos)
  "Only R source code, excluding strings and comments."
  (and (derived-mode-p 'ess-r-mode 'R-mode)
       (let ((parse (syntax-ppss pos)))
         (not (or (nth 3 parse) (nth 4 parse))))))

(defun glassmacs-characters--ascii-letter-p (ch)
  (and ch (or (<= ?a ch ?z) (<= ?A ch ?Z))))

(defun glassmacs-characters--problem (ch pos)
  "Return warning reason or nil, respecting valid multilingual prose."
  (cond
   ((memq ch glassmacs-characters--unsafe-ascii-controls)
    "Unexpected ASCII control character")
   ((memq ch glassmacs-characters--hidden) "Invisible Unicode character")
   ((= ch #xfffd) "Unicode replacement character: source may be damaged")
   ((memq ch glassmacs-characters--odd-spaces) "Nonstandard whitespace")
   ((glassmacs-characters--unencodable-p ch)
    (format "Not representable in %s" buffer-file-coding-system))
   ((and (glassmacs-characters--r-code-p pos)
         (memq ch glassmacs-characters--r-operators))
    "Typographic character in R source; use the ASCII syntax")
   ((and (glassmacs-characters--r-code-p pos)
         (memq ch glassmacs-characters--confusables)
         (or (glassmacs-characters--ascii-letter-p (char-before pos))
             (glassmacs-characters--ascii-letter-p (char-after (1+ pos)))))
    "Mixed-script identifier has a confusable character")
   ((and glassmacs-characters-show-all (> ch 127))
    "Non-ASCII character (informational; valid Unicode is allowed)")))

(defun glassmacs-characters--clear ()
  (mapc #'delete-overlay glassmacs-characters--overlays)
  (setq glassmacs-characters--overlays nil))

(defun glassmacs-characters-scan ()
  "Underline suspicious characters; do not change any buffer content."
  (interactive)
  (when (timerp glassmacs-characters--timer)
    (cancel-timer glassmacs-characters--timer))
  (setq glassmacs-characters--timer nil)
  (glassmacs-characters--clear)
  (save-excursion
    (save-restriction
      (widen)
      ;; For long analyses, review around the current editing point rather
      ;; than silently ignoring characters after the first 200k bytes.
      (let* ((limit (max 1 glassmacs-characters-max-scan))
             (start (max (point-min) (- (point) (/ limit 2))))
             (end (min (point-max) (+ start limit)))
             (warnings 0))
        (goto-char start)
        (while (and (< (point) end) (< warnings 200))
          (let ((ch (char-after)) (pos (point)))
            (when (and ch (or (> ch 127)
                              (memq ch glassmacs-characters--unsafe-ascii-controls)))
              (when-let ((reason (glassmacs-characters--problem ch pos)))
                (let ((overlay (make-overlay pos (1+ pos) nil t nil)))
                  (overlay-put overlay 'face 'glassmacs-characters-warning)
                  (overlay-put overlay 'help-echo
                               (format "%s (U+%04X); inspect or replace explicitly" reason ch))
                  (overlay-put overlay 'evaporate t)
                  (push overlay glassmacs-characters--overlays)
                  (cl-incf warnings)))))
          (forward-char 1)))))
  (when (called-interactively-p 'interactive)
    (message "Character review: %d warning(s)%s"
             (length glassmacs-characters--overlays)
             (if (> (buffer-size) glassmacs-characters-max-scan)
                 " (review window centered near point)" ""))))

(defun glassmacs-characters--rescan-buffer (buffer)
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq glassmacs-characters--timer nil)
      (when glassmacs-characters-mode (glassmacs-characters-scan)))))

(defun glassmacs-characters--changed (&rest _)
  (when (timerp glassmacs-characters--timer)
    (cancel-timer glassmacs-characters--timer))
  (glassmacs-characters--clear)
  (unless noninteractive
    (setq glassmacs-characters--timer
          (run-with-idle-timer 0.35 nil #'glassmacs-characters--rescan-buffer
                               (current-buffer)))))

(define-minor-mode glassmacs-characters-mode
  "Show nonmutating character diagnostics; conversions are explicit."
  :init-value nil :lighter ""
  (if glassmacs-characters-mode
      (progn
        (add-hook 'after-change-functions #'glassmacs-characters--changed nil t)
        (glassmacs-characters-scan))
    (remove-hook 'after-change-functions #'glassmacs-characters--changed t)
    (when (timerp glassmacs-characters--timer)
      (cancel-timer glassmacs-characters--timer))
    (setq glassmacs-characters--timer nil)
    (glassmacs-characters--clear)))

(defun glassmacs-characters-toggle-show-all ()
  "Toggle highlighting of all non-ASCII characters in this buffer.
Ordinary Unicode remains valid and is never automatically replaced."
  (interactive)
  (setq-local glassmacs-characters-show-all (not glassmacs-characters-show-all))
  (glassmacs-characters-scan)
  (message "Highlight all non-ASCII: %s"
           (if glassmacs-characters-show-all "on" "off")))

(defun glassmacs-characters--maybe-enable ()
  (when (and glassmacs-characters-auto-review
             (derived-mode-p 'text-mode 'prog-mode 'ess-r-mode 'R-mode)
             (not (derived-mode-p 'comint-mode))
             (not (minibufferp)))
    (glassmacs-characters-mode 1)))
(add-hook 'after-change-major-mode-hook #'glassmacs-characters--maybe-enable)

(defun glassmacs-characters--ascii (char &optional bulk)
  "Known ASCII equivalent, or nil; BULK avoids partial-script corruption."
  (unless (and bulk (memq char glassmacs-characters--single-only-replacements))
    (or (cdr (assq char glassmacs-characters--mapping))
      (let* ((norm (ucs-normalize-NFKD-string (char-to-string char)))
             (plain (replace-regexp-in-string "[\u0300-\u036f]" "" norm)))
        (and (not (equal norm (char-to-string char)))
             (cl-every (lambda (c) (< c 128)) (string-to-list plain))
             plain)))))

(defun glassmacs-characters--position-and-char ()
  (let ((pos (if (char-after) (point) (1- (point)))))
    (when (>= pos (point-min))
      (cons pos (char-after pos)))))

(defun glassmacs-characters-inspect-at-point ()
  "Show Unicode code point, name, warning and plain-text option."
  (interactive)
  (let* ((entry (or (glassmacs-characters--position-and-char)
                    (user-error "No character at point")))
         (pos (car entry)) (ch (cdr entry)))
    (message "U+%04X %s; %s; plain text: %s"
             ch (or (get-char-code-property ch 'name) "Unnamed")
             (or (glassmacs-characters--problem ch pos) "No detected problem")
             (or (glassmacs-characters--ascii ch) "no known equivalent"))))

(defun glassmacs-characters-replace-at-point ()
  "Explicitly replace one character with its proposed plain-text equivalent."
  (interactive)
  (let* ((entry (or (glassmacs-characters--position-and-char)
                    (user-error "No character at point")))
         (pos (car entry)) (ch (cdr entry))
         (replacement (glassmacs-characters--ascii ch)))
    (unless replacement
      (user-error "No known plain-text equivalent for U+%04X" ch))
    (atomic-change-group (goto-char pos) (delete-char 1) (insert replacement))
    (message "Replaced U+%04X with %S; undo available" ch replacement)))

(defun glassmacs-characters--convert (text target)
  "Convert TEXT to ascii or to the actual buffer encoding when possible.
Never discard unknown characters."
  (mapconcat
   (lambda (ch)
     (let ((raw (char-to-string ch)))
       (if (and (> ch 127)
                (or (eq target 'ascii)
                    (and (eq target 'encoding)
                         (glassmacs-characters--unencodable-p ch))))
           (or (glassmacs-characters--ascii ch t) raw)
         raw)))
   (string-to-list text) ""))

(defun glassmacs-characters--preview (start end replacement label)
  "Show BEFORE/AFTER and confirm changes to the selected region."
  (let ((original (buffer-substring-no-properties start end)))
    (if (equal original replacement)
        (message "No convertible characters; nothing changed")
      (let ((source (current-buffer))
            (tick (buffer-chars-modified-tick))
            (preview (get-buffer-create "*Glassmacs Character Preview*")))
        (with-current-buffer preview
          (let ((inhibit-read-only t))
            (erase-buffer)
            (insert label "\n\nBefore:\n" original "\n\nAfter:\n"
                    replacement "\n")
            (goto-char (point-min))
            (setq buffer-read-only t)))
        (display-buffer preview)
        (when (yes-or-no-p (format "Apply %s to selection? " label))
          (with-current-buffer source
            (unless (= tick (buffer-chars-modified-tick))
              (user-error "Source changed during preview; cancelled"))
            (atomic-change-group
              (goto-char start) (delete-region start end) (insert replacement))
            (message "Conversion applied; undo available")))))))

(defun glassmacs-characters-convert-region-ascii (start end)
  "Preview replacing known special characters with ASCII equivalents."
  (interactive "r")
  (glassmacs-characters--preview
   start end
   (glassmacs-characters--convert
    (buffer-substring-no-properties start end) 'ascii)
   "Convert to plain text"))

(defun glassmacs-characters-convert-region-encoding (start end)
  "Preview replacing only characters unsupported by file encoding."
  (interactive "r")
  (unless (glassmacs-characters--target-coding)
    (user-error "Select a restricted file coding system first"))
  (glassmacs-characters--preview
   start end
   (glassmacs-characters--convert
    (buffer-substring-no-properties start end) 'encoding)
   (format "Convert for %s" buffer-file-coding-system)))

(defun glassmacs-characters-normalize-region (start end)
  "Preview canonical NFC normalization of selected Unicode."
  (interactive "r")
  (glassmacs-characters--preview
   start end
   (ucs-normalize-NFC-string (buffer-substring-no-properties start end))
   "Normalize Unicode to NFC"))

(defun glassmacs-characters--install-edit-menu ()
  "Add Character Tools beneath the existing native Edit menu."
  (let ((edit (lookup-key global-map [menu-bar edit]))
        (menu (make-sparse-keymap "Character Tools")))
    (when (keymapp edit)
      (define-key menu [scan] '(menu-item "Review Special Characters"
                                         glassmacs-characters-scan))
      (define-key menu [show-all]
        '(menu-item "Highlight All Non-ASCII Characters"
                    glassmacs-characters-toggle-show-all
                    :button (:toggle . glassmacs-characters-show-all)))
      (define-key menu [inspect] '(menu-item "Inspect Character"
                                            glassmacs-characters-inspect-at-point))
      (define-key menu [replace] '(menu-item "Replace with Plain Text"
                                            glassmacs-characters-replace-at-point))
      (define-key menu [ascii] '(menu-item "Convert Selection to Plain Text…"
                                          glassmacs-characters-convert-region-ascii
                                          :enable mark-active))
      (define-key menu [coding] '(menu-item "Make Selection Compatible with Encoding…"
                                           glassmacs-characters-convert-region-encoding
                                           :enable mark-active))
      (define-key menu [nfc] '(menu-item "Normalize Selection to Unicode NFC…"
                                        glassmacs-characters-normalize-region
                                        :enable mark-active))
      (define-key-after edit [glassmacs-character-tools]
        (cons "Character Tools" menu)))))
(glassmacs-characters--install-edit-menu)
(provide 'glassmacs-characters)
;;; glassmacs-characters.el ends here
