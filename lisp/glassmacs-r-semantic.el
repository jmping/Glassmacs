;;; glassmacs-r-semantic.el --- Conservative R name diagnostics -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'subr-x)

(defgroup glassmacs-r-semantic nil "R identifier diagnostics." :group 'glassmacs)
(defcustom glassmacs-r-semantic-typos t
  "Show high-confidence identifier suggestions when evidence is current."
  :type 'boolean :group 'glassmacs-r-semantic)
(defcustom glassmacs-r-semantic-shadowing nil
  "Show informational competing-binding diagnostics."
  :type 'boolean :group 'glassmacs-r-semantic)
(make-variable-buffer-local 'glassmacs-r-semantic-typos)
(make-variable-buffer-local 'glassmacs-r-semantic-shadowing)

(defface glassmacs-r-semantic-typo
  '((t (:underline (:style wave :color "#c28a24"))))
  "Possible identifier typo." :group 'glassmacs-r-semantic)
(defface glassmacs-r-semantic-shadow
  '((t (:underline "#9472cd")))
  "Competing bindings; informational, not an error." :group 'glassmacs-r-semantic)

(defvar-local glassmacs-r-semantic--snapshot nil)
(defvar-local glassmacs-r-semantic--overlays nil)

(defun glassmacs-r-semantic-clear (&rest _)
  "Remove diagnostics and invalidate evidence without changing source."
  (mapc #'delete-overlay glassmacs-r-semantic--overlays)
  (setq glassmacs-r-semantic--overlays nil
        glassmacs-r-semantic--snapshot nil))

(defun glassmacs-r-semantic--distance (a b)
  "Bounded ordinary edit distance for identifier suggestions."
  (let ((prev (vconcat (number-sequence 0 (length b)))))
    (dotimes (i (length a))
      (let ((row (make-vector (1+ (length b)) 0)))
        (aset row 0 (1+ i))
        (dotimes (j (length b))
          (aset row (1+ j)
                (min (1+ (aref prev (1+ j)))
                     (1+ (aref row j))
                     (+ (aref prev j) (if (= (aref a i) (aref b j)) 0 1)))))
        (setq prev row)))
    (aref prev (length b))))

(defun glassmacs-r-semantic--near (name candidates)
  "Return a unique close candidate; abstain on short or ambiguous names."
  (when (<= 4 (length name) 128)
    (let ((best nil) (distance (if (>= (length name) 9) 2 1)) tied)
      (dolist (candidate (delete-dups (copy-sequence candidates)))
        (when (and (stringp candidate) (<= (length candidate) 128)
                   (<= (abs (- (length name) (length candidate))) distance))
          (let ((d (glassmacs-r-semantic--distance name candidate)))
            (cond ((< d distance) (setq distance d best candidate tied nil))
                  ((= d distance)
                   (if best (setq tied t) (setq best candidate)))))))
      (and (not tied) best))))

(defun glassmacs-r-semantic-resolve (name objects columns definitions scope)
  "Classify NAME with known OBJECTS, COLUMNS, DEFINITIONS and SCOPE.
SCOPE is global, column-only, column-first or unknown.
DEFINITIONS are conservative plausible source bindings.
Return a plist or nil.  Unknown scopes always abstain."
  (when (and (stringp name) (not (member name definitions))
             (memq scope '(global column-only column-first)))
    (let ((column (and (memq scope '(column-only column-first))
                       (member name columns)))
          (object (and (memq scope '(global column-first))
                       (member name objects))))
      (cond
       ((and column object glassmacs-r-semantic-shadowing)
        (list :kind 'shadow :name name :resolves 'column
              :competing 'environment))
       ((or column object) nil)
       (glassmacs-r-semantic-typos
        (let ((candidate
               (glassmacs-r-semantic--near
                name (pcase scope
                       ('global objects)
                       ('column-only columns)
                       ('column-first (append columns objects))))))
          (when candidate
            (list :kind 'typo :name name :suggestion candidate))))))))

(defun glassmacs-r-semantic-accept-snapshot (process tick objects schemas)
  "Accept externally verified successful whole-revision execution evidence.
PROCESS must be live and TICK must equal current buffer revision.
OBJECTS and SCHEMAS are names only, never values.
Caller must verify execution success, session identity and inventory freshness.
No query or execution is performed by this function."
  (glassmacs-r-semantic-clear)
  (when (and (processp process) (process-live-p process)
             (= tick (buffer-chars-modified-tick))
             (not (file-remote-p default-directory)))
    (setq glassmacs-r-semantic--snapshot
          (list :process process :tick tick
                :generation (process-get process 'glassmacs-semantic-generation)
                :objects (copy-tree objects)
                :schemas (copy-tree schemas)))
    (add-hook 'after-change-functions #'glassmacs-r-semantic-clear nil t)
    t))

(defun glassmacs-r-semantic-current-p (process)
  "Whether snapshot belongs to the exact current PROCESS and revision."
  (and glassmacs-r-semantic--snapshot
       (processp process) (process-live-p process)
       (eq process (plist-get glassmacs-r-semantic--snapshot :process))
       (not (process-get process 'busy))
       (equal (process-get process 'glassmacs-semantic-generation)
              (plist-get glassmacs-r-semantic--snapshot :generation))
       (= (buffer-chars-modified-tick)
          (plist-get glassmacs-r-semantic--snapshot :tick))))

(defun glassmacs-r-semantic-report (process references)
  "Display verified REFERENCES without editing source or querying R.
Each reference supplies :start :end :name :scope :columns :definitions.
The producer must establish scope and source spans, not guess from text.
Reject stale evidence and invalid spans."
  (mapc #'delete-overlay glassmacs-r-semantic--overlays)
  (setq glassmacs-r-semantic--overlays nil)
  (when (glassmacs-r-semantic-current-p process)
    (dolist (ref references)
      (let ((start (plist-get ref :start)) (end (plist-get ref :end))
            (name (plist-get ref :name)))
        (when (and (integerp start) (integerp end)
                   (<= (point-min) start) (< start end) (<= end (point-max))
                   (equal name (buffer-substring-no-properties start end)))
          (let ((result (glassmacs-r-semantic-resolve
                         name (plist-get glassmacs-r-semantic--snapshot :objects)
                         (plist-get ref :columns) (plist-get ref :definitions)
                         (plist-get ref :scope))))
            (when result
              (let* ((shadow (eq (plist-get result :kind) 'shadow))
                     (overlay (make-overlay start end nil t nil)))
                (overlay-put overlay 'face (if shadow 'glassmacs-r-semantic-shadow
                                            'glassmacs-r-semantic-typo))
                (overlay-put overlay 'help-echo
                             (if shadow
                                 (format "%s: possible column/environment collision (static schema, user-confirmed run)" name)
                               (format "Possible identifier typo: %s" (plist-get result :suggestion))))
                (overlay-put overlay 'glassmacs-suggestion (plist-get result :suggestion))
                (overlay-put overlay 'evaporate t)
                (push overlay glassmacs-r-semantic--overlays)))))))))

(defun glassmacs-r-semantic-toggle-typos ()
  "Toggle possible identifier typos in this buffer."
  (interactive)
  (setq glassmacs-r-semantic-typos (not glassmacs-r-semantic-typos))
  (glassmacs-r-semantic-clear))
(defun glassmacs-r-semantic-toggle-shadowing ()
  "Toggle competing-binding information in this buffer."
  (interactive)
  (setq glassmacs-r-semantic-shadowing (not glassmacs-r-semantic-shadowing))
  (glassmacs-r-semantic-clear))


(defconst glassmacs-r-semantic--parser
  (expand-file-name "glassmacs-r-source-review.R"
                    (file-name-directory (or load-file-name buffer-file-name)))
  "Bundled parser, never resolved from the user's project.")

(defun glassmacs-r-semantic--parse-rows (rows)
  "Decode parser output, accepting only exact source spans."
  (let (refs)
    (dolist (row (split-string rows "\n" t))
      (let ((fields (split-string row "\t")))
        (when (and (memq (length fields) '(6 7))
                   (cl-every (lambda (x) (string-match-p "^[0-9]+$" x))
                             (cl-subseq fields 0 3))
                   (member (nth 4 fields) '("column-only" "column-first")))
          (let ((line (string-to-number (nth 0 fields)))
                (first (string-to-number (nth 1 fields)))
                (last (string-to-number (nth 2 fields)))
                (name (nth 3 fields)))
            (save-excursion
              (goto-char (point-min))
              (when (and (> line 0) (> first 0) (>= last first)
                         (= 0 (forward-line (1- line))))
                (let ((start (+ (point) (1- first)))
                      (end (+ (point) last)))
                  (when (and (<= end (line-end-position))
                             (equal name (buffer-substring-no-properties start end)))
                    (push (list :start start :end end :name name
                                :scope (if (equal (nth 4 fields) "column-only")
                                           'column-only 'column-first)
                                :columns (unless (equal (nth 5 fields) "-")
                                           (split-string (nth 5 fields) "," t))
                                :dataset (unless (or (= (length fields) 6)
                                                     (equal (nth 6 fields) "-"))
                                           (nth 6 fields)))
                          refs)))))))))
    (nreverse refs)))


(defun glassmacs-r-semantic--source-references ()
  "Parse the exact local source revision without executing it."
  (unless (and (derived-mode-p 'ess-r-mode 'R-mode)
               (not (buffer-base-buffer)) (not (buffer-narrowed-p))
               (not (file-remote-p default-directory)))
    (user-error "Review requires an unrestricted local R source buffer"))
  (when (> (buffer-size) 200000)
    (user-error "Source exceeds bounded review size"))
  (let ((exe (executable-find "Rscript"))
        (output (generate-new-buffer " *glassmacs-r-source-review*"))
        (tick (buffer-chars-modified-tick))
        (default-directory temporary-file-directory))
    (unwind-protect
        (progn
          (unless (and exe (file-readable-p glassmacs-r-semantic--parser))
            (user-error "Rscript or bundled parser unavailable"))
          (let ((status (call-process-region
                         (point-min) (point-max) exe nil output nil
                         "--vanilla" glassmacs-r-semantic--parser)))
            (unless (and (equal status 0) (= tick (buffer-chars-modified-tick)))
              (user-error "Source review failed or source changed"))
            (let ((rows (with-current-buffer output (buffer-string))))
              (when (> (length rows) 500000)
                (user-error "Source review output exceeds limit"))
              (glassmacs-r-semantic--parse-rows rows))))
      (kill-buffer output))))

(defun glassmacs-r-semantic-review-source ()
  "Review static column names without executing source or querying R."
  (interactive)
  (glassmacs-r-semantic-clear)
  (dolist (ref (glassmacs-r-semantic--source-references))
    (when (and (eq (plist-get ref :scope) 'column-only)
               (plist-get ref :columns))
      (let ((result (glassmacs-r-semantic-resolve
                     (plist-get ref :name) nil
                     (plist-get ref :columns) nil 'column-only)))
        (when result
          (let ((ov (make-overlay (plist-get ref :start)
                                  (plist-get ref :end) nil t nil)))
            (overlay-put ov 'face 'glassmacs-r-semantic-typo)
            (overlay-put ov 'help-echo
                         (format "Static schema candidate (not runtime verified): %s"
                                 (plist-get result :suggestion)))
            (overlay-put ov 'glassmacs-suggestion (plist-get result :suggestion))
            (overlay-put ov 'evaporate t)
            (push ov glassmacs-r-semantic--overlays))))))
  (add-hook 'after-change-functions #'glassmacs-r-semantic-clear nil t)
  (message "Static column review: %d suggestion(s); no source executed"
           (length glassmacs-r-semantic--overlays)))

(defun glassmacs-r-semantic-invalidate-process (process)
  "Invalidate all evidence associated with PROCESS before further input."
  (when (processp process)
    (process-put process 'glassmacs-semantic-generation
                 (1+ (or (process-get process 'glassmacs-semantic-generation) 0)))
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (eq process (plist-get glassmacs-r-semantic--snapshot :process))
          (glassmacs-r-semantic-clear))))))

(defun glassmacs-r-semantic--before-send (process &rest _)
  "Invalidate evidence for ESS submissions, including named processes."
  (glassmacs-r-semantic-invalidate-process
   (cond ((processp process) process)
         ((stringp process) (get-process process))
         (t nil))))

(with-eval-after-load 'ess-inf
  (advice-add 'ess-send-string :before #'glassmacs-r-semantic--before-send))

(defun glassmacs-r-semantic--console-input (&rest _)
  "Invalidate evidence when native console input is submitted."
  (glassmacs-r-semantic-invalidate-process (get-buffer-process (current-buffer)))
  t)

(defun glassmacs-r-semantic--watch-console ()
  "Observe native comint submissions without changing their contents."
  (add-hook 'comint-input-filter-functions
            #'glassmacs-r-semantic--console-input nil t))

(add-hook 'inferior-ess-mode-hook #'glassmacs-r-semantic--watch-console)
(add-hook 'inferior-ess-r-mode-hook #'glassmacs-r-semantic--watch-console)


(defconst glassmacs-r-semantic--inventory-command
  (concat "base::local({ e <- base::globalenv(); "
          "n <- base::ls(envir=e, all.names=TRUE); "
          "if (base::length(n) > 5000L) base::stop('Inventory too large'); "
          "base::print(base::c('GLASSMACS_NAMES_BEGIN', n, 'GLASSMACS_NAMES_END'), "
          "max=1000000L) })\n")
  "Read binding names only; do not retrieve values or force promises.")

(defun glassmacs-r-semantic--inventory (process)
  "Return complete global binding names from idle local PROCESS or signal."
  (unless (fboundp 'ess-get-words-from-vector)
    (user-error "ESS name inventory unavailable"))
  (let ((names (ess-get-words-from-vector
                glassmacs-r-semantic--inventory-command nil nil process 10)))
    (unless (and (listp names) (equal (car names) "GLASSMACS_NAMES_BEGIN")
                 (equal (car (last names)) "GLASSMACS_NAMES_END")
                 (<= 2 (length names) 5002))
      (user-error "Incomplete R binding inventory"))
    (butlast (cdr names))))


(defconst glassmacs-r-semantic--schema-command-template
  (concat
   "base::local({ e <- base::globalenv(); "
   "targets <- base::c(%s); "
   "out <- base::c('GLASSMACS_SCHEMA_BEGIN'); "
   "for (nm in targets) { "
   "cols <- base::character(); "
   "if (base::exists(nm, envir=e, inherits=FALSE) && "
   "!base::bindingIsActive(nm, e)) { "
   "value <- base::tryCatch(base::get(nm, envir=e, inherits=FALSE), "
   "error=function(err) NULL); "
   "if (base::is.list(value) && base::inherits(value, 'data.frame')) { "
   "raw <- base::attr(value, 'names', exact=TRUE); "
   "if (base::is.character(raw) && base::length(raw) > 0L && "
   "base::length(raw) <= 128L && !base::anyDuplicated(raw) && "
   "base::all(!base::is.na(raw)) && "
   "base::all(base::nchar(raw, type='bytes') <= 128L) && "
   "base::all(base::grepl('^[A-Za-z.][A-Za-z0-9._]* (entry session source)
  "Check exact full-buffer submission and final queue state, not success."
  (and entry
       (equal (glassmacs-entry-session-id entry) (glassmacs-session-id session))
       (eq (glassmacs-entry-state entry) 'completed)
       (eq (plist-get (glassmacs-entry-origin entry) :operation) 'buffer)
       (equal (plist-get (glassmacs-entry-origin entry) :buffer) (buffer-name))
       (equal (glassmacs-entry-source entry) source)))

(defun glassmacs-r-semantic-review-runtime ()
  "Review against an explicitly confirmed whole-buffer run.
The queue returning to the prompt does not prove success. Require the
user to confirm the outcome; never execute or rerun the source here.
Only known static column references and positive competing bindings
are reported. Absence from the global inventory is not proof of absence
from the full R search path."
  (interactive)
  (glassmacs-r-semantic-clear)
  (let* ((refs (glassmacs-r-semantic--source-references))
         (source (buffer-substring-no-properties (point-min) (point-max)))
         (tick (buffer-chars-modified-tick))
         (session (and glassmacs-r-target-session
                       (glassmacs-sessions-find glassmacs-r-target-session)))
         (process (and session (glassmacs-session-process session)))
         (entry (and session (car (last (glassmacs-session-entries session))))))
    (unless (and session process (process-live-p process)
                 (not (glassmacs-r-session-remote-p session))
                 (not (process-get process 'busy))
                 (not (glassmacs-sessions--continuation-p process))
                 (not (glassmacs-queue-running session))
                 (not (glassmacs-queue-pending session))
                 (glassmacs-r-semantic--whole-entry-p entry session source))
      (user-error "Review requires the latest submission to be this entire buffer in an idle linked local R console"))
    (unless (yes-or-no-p "Did this exact whole-buffer run complete successfully, with no intervening console changes? ")
      (user-error "Runtime review cancelled"))
    (unless (yes-or-no-p
             "Inspect referenced data frames? This may force delayed R bindings; active bindings will be skipped. ")
      (user-error "Dataset review cancelled"))
    (let* ((names (glassmacs-r-semantic--inventory process))
           (schemas (glassmacs-r-semantic--runtime-schemas process refs)))
      (unless (and (= tick (buffer-chars-modified-tick))
                   (equal glassmacs-r-target-session (glassmacs-session-id session))
                   (glassmacs-r-semantic-accept-snapshot process tick names schemas))
        (user-error "Runtime review evidence changed"))
      (setq glassmacs-r-semantic--snapshot
            (plist-put glassmacs-r-semantic--snapshot :provenance 'user-confirmed))
      (let (verified)
        (dolist (ref refs)
          (let* ((dataset (plist-get ref :dataset))
                 (columns (cdr (assoc dataset schemas)))
                 (scope (plist-get ref :scope))
                 (name (plist-get ref :name)))
            (when (and columns
                       (or (eq scope 'column-only)
                           (and (eq scope 'column-first)
                                (member name names)
                                (member name columns))))
              (let ((copy (copy-sequence ref)))
                (setq copy (plist-put copy :columns columns))
                (push copy verified)))))
        (glassmacs-r-semantic-report process (nreverse verified)))
      (message "User-confirmed runtime review: %d diagnostic(s)"
               (length glassmacs-r-semantic--overlays)))))

(defun glassmacs-r-semantic-apply-suggestion ()
  "Explicitly apply the identifier suggestion at point, if still current."
  (interactive)
  (let* ((ov (cl-find-if (lambda (o)
                           (and (memq o glassmacs-r-semantic--overlays)
                                (overlay-get o 'glassmacs-suggestion)))
                         (overlays-at (point))))
         (replacement (and ov (overlay-get ov 'glassmacs-suggestion)))
         (process (plist-get glassmacs-r-semantic--snapshot :process)))
    (unless (and replacement
                 (or (not process) (glassmacs-r-semantic-current-p process)))
      (user-error "No current identifier suggestion at point"))
    (let ((start (overlay-start ov)) (end (overlay-end ov)))
      (when (yes-or-no-p (format "Replace %s with %s? "
                                 (buffer-substring-no-properties start end) replacement))
        (unless (and (overlay-buffer ov)
                     (= start (overlay-start ov)) (= end (overlay-end ov)))
          (user-error "Suggestion changed"))
        (atomic-change-group
          (goto-char start)
          (delete-region start end)
          (insert replacement))))))

(provide 'glassmacs-r-semantic)
;;; glassmacs-r-semantic.el ends here
, raw))) "
   "cols <- raw; } } "
   "out <- base::c(out, 'GLASSMACS_SCHEMA_DATASET', nm, "
   "base::as.character(base::length(cols)), cols); "
   "} "
   "base::print(base::c(out,'GLASSMACS_SCHEMA_END'), max=1000000L) })\n")
  "Read referenced data-frame metadata only after explicit opt-in.
Reading a delayed binding may force it; review must warn first.")

(defun glassmacs-r-semantic--parse-schemas (values targets)
  "Validate the complete length-delimited schema stream for TARGETS."
  (unless (and (listp values)
               (equal (car values) "GLASSMACS_SCHEMA_BEGIN")
               (equal (car (last values)) "GLASSMACS_SCHEMA_END"))
    (user-error "Incomplete dataset schema inventory"))
  (let ((remaining (butlast (cdr values))) (result nil)
        (seen nil))
    (while remaining
      (unless (and (>= (length remaining) 3)
                   (equal (car remaining) "GLASSMACS_SCHEMA_DATASET")
                   (member (cadr remaining) targets)
                   (not (member (cadr remaining) seen))
                   (stringp (nth 2 remaining))
                   (let ((matched (string-match
                                   "^[0-9]+$" (nth 2 remaining))))
                     (and matched (= (match-end 0)
                                     (length (nth 2 remaining))))))
        (user-error "Invalid dataset schema inventory"))
      (let* ((name (cadr remaining))
             (count (string-to-number (nth 2 remaining)))
             (rest (nthcdr 3 remaining)))
        (unless (and (<= count 128) (<= count (length rest)))
          (user-error "Oversized or truncated schema"))
        (let ((columns (cl-subseq rest 0 count)))
          (unless (and (cl-every
                        (lambda (column)
                          (and (stringp column)
                               (<= (length column) 128)
                               (let ((matched (string-match
                                               "^[A-Za-z.][A-Za-z0-9._]*$" column)))
                                 (and matched (= (match-end 0) (length column))))))
                        columns)
                       (= count (length (delete-dups (copy-sequence columns)))))
            (user-error "Malformed column names"))
          (when columns (push (cons name columns) result)))
        (push name seen)
        (setq remaining (nthcdr count rest))))
    (unless (= (length seen) (length targets))
      (user-error "Missing dataset schema results"))
    (nreverse result)))

(defun glassmacs-r-semantic--runtime-schemas (process references)
  "Read bounded referenced data-frame schemas; never evaluate source.
Caller must obtain explicit consent because GET can force promises.
Skip active bindings, non-data-frames and non-ASCII/exotic schemas."
  (unless (fboundp 'ess-get-words-from-vector)
    (user-error "ESS schema inventory unavailable"))
  (let ((targets (delete-dups
                  (delq nil (mapcar (lambda (ref) (plist-get ref :dataset))
                                    references)))))
    (unless (and (<= (length targets) 32)
                 (cl-every
                  (lambda (name)
                    (and (stringp name) (<= (length name) 128)
                         (let ((matched (string-match
                                         "^[A-Za-z.][A-Za-z0-9._]*$" name)))
                           (and matched (= (match-end 0) (length name))))))
                  targets))
      (user-error "Invalid or excessive dataset references"))
    (when targets
      (let* ((quoted (mapconcat (lambda (name) (concat "\"" name "\""))
                               targets ","))
             (command (format glassmacs-r-semantic--schema-command-template
                              quoted))
             (values (ess-get-words-from-vector
                      command nil nil process 10)))
        (glassmacs-r-semantic--parse-schemas values targets)))))

(defun glassmacs-r-semantic--whole-entry-p (entry session source)
  "Check exact full-buffer submission and final queue state, not success."
  (and entry
       (equal (glassmacs-entry-session-id entry) (glassmacs-session-id session))
       (eq (glassmacs-entry-state entry) 'completed)
       (eq (plist-get (glassmacs-entry-origin entry) :operation) 'buffer)
       (equal (plist-get (glassmacs-entry-origin entry) :buffer) (buffer-name))
       (equal (glassmacs-entry-source entry) source)))

(defun glassmacs-r-semantic-review-runtime ()
  "Review against an explicitly confirmed whole-buffer run.
The queue returning to the prompt does not prove success. Require the
user to confirm the outcome; never execute or rerun the source here.
Only known static column references and positive competing bindings
are reported. Absence from the global inventory is not proof of absence
from the full R search path."
  (interactive)
  (glassmacs-r-semantic-clear)
  (let* ((refs (glassmacs-r-semantic--source-references))
         (source (buffer-substring-no-properties (point-min) (point-max)))
         (tick (buffer-chars-modified-tick))
         (session (and glassmacs-r-target-session
                       (glassmacs-sessions-find glassmacs-r-target-session)))
         (process (and session (glassmacs-session-process session)))
         (entry (and session (car (last (glassmacs-session-entries session))))))
    (unless (and session process (process-live-p process)
                 (not (glassmacs-r-session-remote-p session))
                 (not (process-get process 'busy))
                 (not (glassmacs-sessions--continuation-p process))
                 (not (glassmacs-queue-running session))
                 (not (glassmacs-queue-pending session))
                 (glassmacs-r-semantic--whole-entry-p entry session source))
      (user-error "Review requires the latest submission to be this entire buffer in an idle linked local R console"))
    (unless (yes-or-no-p "Did this exact whole-buffer run complete successfully, with no intervening console changes? ")
      (user-error "Runtime review cancelled"))
    (let ((names (glassmacs-r-semantic--inventory process)))
      (unless (and (= tick (buffer-chars-modified-tick))
                   (equal glassmacs-r-target-session (glassmacs-session-id session))
                   (glassmacs-r-semantic-accept-snapshot process tick names nil))
        (user-error "Runtime review evidence changed"))
      (setq glassmacs-r-semantic--snapshot
            (plist-put glassmacs-r-semantic--snapshot :provenance 'user-confirmed))
      (glassmacs-r-semantic-report
       process
       (cl-remove-if-not
        (lambda (ref)
          (or (eq (plist-get ref :scope) 'column-only)
              (and (eq (plist-get ref :scope) 'column-first)
                   (member (plist-get ref :name) names)
                   (member (plist-get ref :name) (plist-get ref :columns)))))
        refs))
      (message "User-confirmed runtime review: %d diagnostic(s)"
               (length glassmacs-r-semantic--overlays)))))

(defun glassmacs-r-semantic-apply-suggestion ()
  "Explicitly apply the identifier suggestion at point, if still current."
  (interactive)
  (let* ((ov (cl-find-if (lambda (o)
                           (and (memq o glassmacs-r-semantic--overlays)
                                (overlay-get o 'glassmacs-suggestion)))
                         (overlays-at (point))))
         (replacement (and ov (overlay-get ov 'glassmacs-suggestion)))
         (process (plist-get glassmacs-r-semantic--snapshot :process)))
    (unless (and replacement
                 (or (not process) (glassmacs-r-semantic-current-p process)))
      (user-error "No current identifier suggestion at point"))
    (let ((start (overlay-start ov)) (end (overlay-end ov)))
      (when (yes-or-no-p (format "Replace %s with %s? "
                                 (buffer-substring-no-properties start end) replacement))
        (unless (and (overlay-buffer ov)
                     (= start (overlay-start ov)) (= end (overlay-end ov)))
          (user-error "Suggestion changed"))
        (atomic-change-group
          (goto-char start)
          (delete-region start end)
          (insert replacement))))))

(provide 'glassmacs-r-semantic)
;;; glassmacs-r-semantic.el ends here
