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
  '((t (:underline (:style dots :color "#c28a24"))))
  "Possible identifier typo." :group 'glassmacs-r-semantic)
(defface glassmacs-r-semantic-shadow
  '((t (:underline (:style line :color "#9472cd"))))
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
          (list :process process :tick tick :objects (copy-tree objects)
                :schemas (copy-tree schemas)))
    (add-hook 'after-change-functions #'glassmacs-r-semantic-clear nil t)
    t))

(defun glassmacs-r-semantic-current-p (process)
  "Whether snapshot belongs to the exact current PROCESS and revision."
  (and glassmacs-r-semantic--snapshot
       (processp process) (process-live-p process)
       (eq process (plist-get glassmacs-r-semantic--snapshot :process))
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
                                 (format "%s: column takes precedence over enclosing binding" name)
                               (format "Possible identifier typo: %s" (plist-get result :suggestion))))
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

(provide 'glassmacs-r-semantic)
;;; glassmacs-r-semantic.el ends here
