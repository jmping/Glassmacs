;;; glassmacs-recovery.el --- Safe document buffer snapshots -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'json)

(defgroup glassmacs-recovery nil
  "Durable recovery for ordinary Glassmacs document buffers."
  :group 'glassmacs)

(defcustom glassmacs-preserve-open-buffers-on-quit nil
  "When non-nil, offer prompt-free quit after preserving document buffers."
  :type 'boolean :group 'glassmacs-recovery)

(defun glassmacs-recovery--default-directory ()
  "Return the recovery directory inside the configured Glassmacs home.
Use the same application-home policy as packages, preferences and workspace
state.  In particular, GLASSMACS_HOME must take precedence over XDG_DATA_HOME
so isolated test launches never inspect another application's snapshots."
  (expand-file-name
   "Recovery/"
   (if (boundp 'glassmacs-home)
       glassmacs-home
     (glassmacs--default-home))))

(defcustom glassmacs-recovery-directory
  (glassmacs-recovery--default-directory)
  "Directory for private recovery snapshots.
Defaults to Recovery/ within GLASSMACS_HOME (or the Glassmacs default
home).  Existing recovery directories are not moved or deleted."
  :type 'directory :group 'glassmacs-recovery)

(defcustom glassmacs-recovery-interval 60
  "Seconds between best-effort snapshots of modified document buffers."
  :type 'integer :group 'glassmacs-recovery)

(defcustom glassmacs-recovery-max-buffer-bytes (* 8 1024 1024)
  "Maximum UTF-8 bytes of a single dirty buffer eligible for a snapshot.
A larger dirty buffer blocks preserve-on-quit rather than being silently
omitted.  Clean file-backed buffers require no snapshot."
  :type 'integer :group 'glassmacs-recovery)

(defcustom glassmacs-recovery-max-total-bytes (* 256 1024 1024)
  "Maximum snapshot storage budget in bytes.
A quit that cannot safely fit within this budget fails closed.  Existing
snapshots are not silently deleted to make room."
  :type 'integer :group 'glassmacs-recovery)

(defvar glassmacs-recovery--timer nil)
(defvar glassmacs-recovery--save-quit-args nil)
(defvar glassmacs-recovery--direct-quit-args nil)
(defvar glassmacs-recovery--discard-ids nil)
(defvar glassmacs-recovery--reported-failures nil
  "Text of the last warning about documents that were not backed up.")
(defvar glassmacs-recovery--last-snapshots (make-hash-table :test 'equal)
  "Cache of (buffer ID . (content hash . snapshot filename)).")
(defvar glassmacs-recovery--save-reviewed-quit nil
  "Dynamically bound when the normal Emacs save/review quit path is active.")
(defvar glassmacs-recovery--restoring-index nil
  "Dynamically bound recovery index used by the restore command.")

(defvar glassmacs-recovery--restoring nil)
(defvar-local glassmacs-recovery--id nil)

;; One definition of a document serves every quit path.  Whether its text
;; may be copied into the recovery directory is a separate, narrower
;; question: a remote file is a document that quitting must ask about, but
;; its contents are never written to the local disk.

(defun glassmacs-recovery--base (buffer)
  "Return the buffer that owns BUFFER's text.
Polymode shows a document through indirect buffers, one per language."
  (or (buffer-base-buffer buffer) buffer))

(defun glassmacs-recovery--file (buffer)
  "Return the file BUFFER's text is visiting, or nil."
  (or (buffer-file-name buffer)
      (buffer-file-name (glassmacs-recovery--base buffer))))

(defun glassmacs-recovery--document-p (&optional buffer)
  "Return non-nil if BUFFER holds a user's document, local or remote.
This includes `*scratch*' and any buffer visiting a file, whatever its
name.  Consoles, special buffers and internal buffers are not documents."
  (with-current-buffer (or buffer (current-buffer))
    (and (not (minibufferp))
         (not (get-buffer-process (current-buffer)))
         (not (derived-mode-p 'special-mode 'comint-mode 'term-mode 'dired-mode))
         (or (glassmacs-recovery--file (current-buffer))
             (equal (buffer-name) "*scratch*")
             (not (string-match-p "\\`[ *]" (buffer-name))))
         t)))

(defun glassmacs-recovery--eligible-p (&optional buffer)
  "Return non-nil if BUFFER is a document that may be snapshotted.
Never snapshot process buffers, remote files, or special buffers."
  (with-current-buffer (or buffer (current-buffer))
    (let ((file (glassmacs-recovery--file (current-buffer))))
      (and (glassmacs-recovery--document-p)
           (not (and file (file-remote-p file)))
           (not (bound-and-true-p glassmacs-recovery-exclude))))))

(defun glassmacs-recovery--select-documents (predicate)
  "Return the live buffers satisfying PREDICATE, one for each document.
Buffers that share their text count once.  Prefer the one the user sees
over a hidden base buffer, whose name starts with a space."
  (let ((hidden-p (lambda (buffer) (string-prefix-p " " (buffer-name buffer))))
        (buffers (buffer-list))
        seen selected)
    (dolist (buffer (append (cl-remove-if hidden-p buffers)
                            (cl-remove-if-not hidden-p buffers)))
      (let ((base (glassmacs-recovery--base buffer)))
        (when (and (not (memq base seen)) (funcall predicate buffer))
          (push base seen)
          (push buffer selected))))
    (nreverse selected)))

(defun glassmacs-recovery--documents ()
  "Return eligible live buffers; include clean file-backed buffers."
  (glassmacs-recovery--select-documents
   (lambda (buffer)
     (and (glassmacs-recovery--eligible-p buffer)
          (or (glassmacs-recovery--file buffer) (buffer-modified-p buffer))))))

(defun glassmacs-recovery--unsaved-documents ()
  "Return every document whose edits quitting would lose.
Unlike `glassmacs-recovery--documents', include documents that cannot be
snapshotted, such as remote files."
  (glassmacs-recovery--select-documents
   (lambda (buffer)
     (and (buffer-modified-p buffer)
          (glassmacs-recovery--document-p buffer)))))

(defun glassmacs-recovery--ensure-directory ()
  "Create a private recovery directory or signal an error."
  (when (file-symlink-p glassmacs-recovery-directory)
    (error "Recovery directory must not be a symbolic link"))
  (make-directory glassmacs-recovery-directory t)
  (when (file-symlink-p glassmacs-recovery-directory)
    (error "Recovery directory must not be a symbolic link"))
  (set-file-modes glassmacs-recovery-directory #o700)
  (unless (file-writable-p glassmacs-recovery-directory)
    (error "Glassmacs recovery directory is not writable")))

(defun glassmacs-recovery--id ()
  "Return a stable unique identifier for the current document.
Buffers that share their text share the identifier."
  (with-current-buffer (glassmacs-recovery--base (current-buffer))
    (or glassmacs-recovery--id
        (setq glassmacs-recovery--id
              (secure-hash 'sha256
                           (format "%s:%s:%s:%s"
                                   (emacs-pid) (float-time)
                                   (random most-positive-fixnum)
                                   (buffer-name)))))))

(defun glassmacs-recovery--set-id (buffer id)
  "Give BUFFER's document the recovered identifier ID."
  (with-current-buffer (glassmacs-recovery--base buffer)
    (setq-local glassmacs-recovery--id id)))

(defun glassmacs-recovery--known-id (buffer)
  "Return the identifier BUFFER's document already has, or nil."
  (buffer-local-value 'glassmacs-recovery--id
                      (glassmacs-recovery--base buffer)))

(defun glassmacs-recovery--write-private (path content)
  "Atomically write CONTENT to PATH with owner-only permissions."
  (unless (and (equal (file-name-directory (expand-file-name path))
                      (file-name-as-directory
                       (expand-file-name glassmacs-recovery-directory)))
               (not (file-symlink-p path)))
    (error "Unsafe recovery destination: %s" path))
  (let ((temporary (make-temp-file
                    (expand-file-name ".pending-" glassmacs-recovery-directory))))
    (unwind-protect
        (progn
          (set-file-modes temporary #o600)
          (with-temp-buffer
            (insert content)
            (let ((coding-system-for-write 'utf-8-unix))
              (write-region (point-min) (point-max) temporary nil 'silent)))
          (rename-file temporary path t))
      (when (file-exists-p temporary)
        (delete-file temporary)))))

(defun glassmacs-recovery--storage-bytes ()
  "Return total bytes in regular files directly inside the recovery directory."
  (let ((total 0))
    (dolist (file (directory-files glassmacs-recovery-directory t
                                   directory-files-no-dot-files-regexp))
      (when (and (file-regular-p file) (not (file-symlink-p file)))
        (cl-incf total (file-attribute-size (file-attributes file)))))
    total))

(defun glassmacs-recovery--read-index (filename)
  "Read FILENAME safely as a recovery index, or return nil if absent."
  (let ((path (expand-file-name filename glassmacs-recovery-directory)))
    (when (file-symlink-p path)
      (error "Refusing symlinked recovery index: %s" filename))
    (when (file-readable-p path)
      (with-temp-buffer
        (let ((coding-system-for-read 'utf-8-unix))
          (insert-file-contents path))
        (let* ((read-eval nil)
               (data (read (current-buffer))))
          (skip-chars-forward " \t\r\n")
          (unless (and (eobp) (listp data)
                       (eq (plist-get data :version) 1)
                       (listp (plist-get data :buffers)))
            (error "Invalid recovery index: %s" filename))
          data)))))

;; Crash indexes.  Each session writes its own index, so a new session never
;; replaces the list of unsaved work a crashed one left behind.  A session
;; that ends normally removes its index; one that is still there, and whose
;; session is not running, is unclaimed and is offered at the next startup.
;; Versions before this one shared "crash.eldata", which is still offered.

(defvar glassmacs-recovery--session-index nil
  "Filename of this session's crash index, once chosen.")

(defun glassmacs-recovery--session-index ()
  "Return the filename of this session's own crash index."
  (or glassmacs-recovery--session-index
      (setq glassmacs-recovery--session-index
            (format "crash-%s-%d-%06x.eldata"
                    (format-time-string "%Y%m%dT%H%M%S" nil t)
                    (emacs-pid) (random #x1000000)))))

(defun glassmacs-recovery--process-start (pid)
  "Return the start time of process PID in seconds, or nil if unknown."
  (let ((start (alist-get 'start (process-attributes pid))))
    (and start (float-time start))))

(defun glassmacs-recovery--owner ()
  "Describe this session, so another one can tell whether it still runs."
  (list :pid (emacs-pid)
        :start (glassmacs-recovery--process-start (emacs-pid))))

(defun glassmacs-recovery--owner-running-p (owner)
  "Return non-nil if the session OWNER describes is another live process.
A process ID can be reused, so its start time must match when known."
  (let ((pid (plist-get owner :pid))
        (start (plist-get owner :start)))
    (and (integerp pid)
         (/= pid (emacs-pid))
         (process-attributes pid)
         (let ((actual (glassmacs-recovery--process-start pid)))
           (or (not (numberp start)) (null actual)
               (< (abs (- actual start)) 5))))))

(defun glassmacs-recovery--crash-indexes ()
  "Return the filenames of all crash indexes, newest first."
  (when (file-directory-p glassmacs-recovery-directory)
    (mapcar #'car
            (sort (directory-files-and-attributes
                   glassmacs-recovery-directory nil
                   "\\`crash\\(?:-[-0-9A-Za-z]+\\)?\\.eldata\\'")
                  (lambda (a b)
                    (time-less-p (file-attribute-modification-time (cdr b))
                                 (file-attribute-modification-time (cdr a))))))))

(defun glassmacs-recovery--unclaimed-crash-indexes ()
  "Return crash indexes left by sessions that ended abnormally, newest first.
Report an unreadable index and leave it in place."
  (cl-remove-if-not
   (lambda (name)
     (and (not (equal name glassmacs-recovery--session-index))
          (condition-case err
              (let ((data (glassmacs-recovery--read-index name)))
                (and data
                     (not (glassmacs-recovery--owner-running-p
                           (plist-get data :owner)))))
            (error
             (display-warning 'glassmacs-recovery
                              (format "Crash index %s skipped: %s" name
                                      (error-message-string err))
                              :warning)
             nil))))
   (glassmacs-recovery--crash-indexes)))

(defun glassmacs-recovery--delete-index (name)
  "Delete the index NAME.  Its snapshot files stay, unreferenced."
  (let ((path (expand-file-name name glassmacs-recovery-directory)))
    (when (file-exists-p path) (delete-file path))))

(defun glassmacs-recovery--transaction-path ()
  "Return the durable in-flight recovery transaction path."
  (expand-file-name "transaction.eldata" glassmacs-recovery-directory))

(defun glassmacs-recovery--resolve-marker ()
  "Accept only a provable commit or rollback of an atomic index rename.
Never write an index based on marker data.  Leave ambiguous cases for review."
  (when (glassmacs-recovery--transaction-pending-p)
    (let* ((tx (glassmacs-recovery--read-index "transaction.eldata"))
           (index (plist-get tx :index))
           (old (plist-get tx :old))
           (new (plist-get tx :new))
           (case-fold-search nil))
      (unless (and (stringp index)
                   (or (equal index "buffers.eldata")
                       (string-match-p "\\`crash\\(?:-[-0-9A-Za-z]+\\)?\\.eldata\\'" index))
                   (plist-member tx :old)
                   (eq (plist-get new :version) 1)
                   (plist-member new :buffers)
                   (listp (plist-get new :buffers))
                   (not (glassmacs-recovery--owner-running-p (plist-get tx :owner)))
                   (let ((current (glassmacs-recovery--read-index index)))
                     (and (or current
                              (not (file-exists-p
                                    (expand-file-name index glassmacs-recovery-directory))))
                          (or (equal current old) (equal current new)))))
        (error "Cannot reconcile recovery transaction. Inspect transaction.eldata"))
      (delete-file (glassmacs-recovery--transaction-path)))))

(defun glassmacs-recovery--set-marker-aside ()
  "Rename an unsettled marker that no running session owns; return non-nil.
Left in place, it would stop every later snapshot.  The indexes are intact,
because each is replaced atomically, and the renamed record stays readable."
  (let ((marker (glassmacs-recovery--transaction-path)))
    (when (and (glassmacs-recovery--transaction-pending-p)
               (not (file-locked-p marker))
               (condition-case nil
                   (not (glassmacs-recovery--owner-running-p
                         (plist-get (glassmacs-recovery--read-index
                                     "transaction.eldata")
                                    :owner)))
                 (error t)))
      (rename-file marker
                   (expand-file-name
                    (format-time-string "unsettled-%Y%m%dT%H%M%S.eldata" nil t)
                    glassmacs-recovery-directory)
                   t)
      t)))

(defconst glassmacs-recovery--stale-lock-seconds 60
  "Age after which a recovery write lock is considered abandoned.
A write takes a fraction of a second.")

(defun glassmacs-recovery--break-stale-lock (path)
  "Delete the lock on PATH if the session that took it is long gone.
Emacs cannot tell this by itself when the computer's name has changed, as
it does on a Mac between networks, or when the process ID was reused."
  (let* ((lock (make-lock-file-name path))
         (attributes (and lock (file-attributes lock))))
    (when (and attributes
               (> (float-time (time-since
                               (file-attribute-modification-time attributes)))
                  glassmacs-recovery--stale-lock-seconds))
      (delete-file lock))))

(defun glassmacs-recovery--with-writer (function)
  "Call FUNCTION while no other local Emacs process writes recovery data.
Settle an interrupted transaction first."
  (let ((path (glassmacs-recovery--transaction-path))
        (create-lockfiles t))
    (when (file-locked-p path)
      (glassmacs-recovery--break-stale-lock path)
      (when (file-locked-p path)
        (error "Another recovery write is active")))
    (cl-letf (((symbol-function 'ask-user-about-lock)
               (lambda (&rest _) (error "Another recovery write is active"))))
      (lock-file path))
    (unwind-protect
        (progn
          (unless (eq t (file-locked-p path))
            (error "Could not lock recovery directory"))
          (glassmacs-recovery--resolve-marker)
          (funcall function))
      (unlock-file path))))

(defun glassmacs-recovery--prune-replaced (old records)
  "Remove only replaced versions of the same document after publication.
Leave closed documents and unrelated orphans to the quarantine policy."
  (let ((protected (glassmacs-recovery--protected-files)))
    (dolist (record (plist-get old :buffers))
      (let* ((id (plist-get record :id))
             (name (plist-get record :snapshot))
             (next (and id (cl-find id records :key (lambda (r) (plist-get r :id))
                                   :test #'equal))))
        (when (and (stringp id) (stringp name)
                   (string-prefix-p (concat id "-") name)
                   (string-suffix-p ".text" name)
                   (equal name (file-name-nondirectory name))
                   (plist-get next :snapshot)
                   (not (member name protected)))
          (let ((path (expand-file-name name glassmacs-recovery-directory)))
            (when (and (not (file-symlink-p path)) (file-regular-p path))
              (delete-file path))))))))

(defun glassmacs-recovery--write-index-transaction (index records &optional windows)
  "Publish RECORDS and WINDOWS under the recovery writer lock."
  (glassmacs-recovery--with-writer
   (lambda () (glassmacs-recovery--publish index records windows))))

(defun glassmacs-recovery--publish (index records &optional windows)
  "Publish RECORDS to INDEX with an in-flight transaction marker.
A failed publication retains the marker, preventing reclamation."
  (glassmacs-recovery--require-clean-transaction)
  (let* ((target (expand-file-name index glassmacs-recovery-directory))
         (marker (glassmacs-recovery--transaction-path))
         (old (glassmacs-recovery--read-index index))
         (new (append (list :version 1 :buffers records)
                      (when windows (list :windows windows))
                      (when (equal index glassmacs-recovery--session-index)
                        (list :owner (glassmacs-recovery--owner))))))
    (glassmacs-recovery--write-private
     marker (prin1-to-string
             (list :version 1 :index index :old old :new new
                   :owner (glassmacs-recovery--owner))))
    (glassmacs-recovery--write-private target (prin1-to-string new))
    (delete-file marker)
    (when (and old (equal index glassmacs-recovery--session-index))
      (with-demoted-errors "Glassmacs snapshot cleanup skipped: %S"
        (glassmacs-recovery--prune-replaced old records)))))

(defun glassmacs-recovery--transaction-pending-p ()
  "Return non-nil if an incomplete index transaction needs review."
  (let ((marker (glassmacs-recovery--transaction-path)))
    (or (file-exists-p marker) (file-symlink-p marker))))

(defun glassmacs-recovery--require-clean-transaction ()
  "Refuse cleanup while any recovery transaction may be incomplete."
  (when (glassmacs-recovery--transaction-pending-p)
    (error "Recovery transaction pending; review before reclaiming snapshots")))

(defun glassmacs-recovery-transaction-status ()
  "Report whether an interrupted recovery transaction needs review."
  (interactive)
  (message "%s" (if (glassmacs-recovery--transaction-pending-p)
                    "Recovery transaction pending: snapshots protected; do not clean"
                  "No pending recovery transaction")))

(defun glassmacs-recovery--protected-files ()
  "Return snapshot filenames referenced by any durable index.
Include the crash indexes of other sessions.  Fail rather than collect if
an index cannot be parsed."
  (let (names)
    (dolist (index (cons "buffers.eldata" (glassmacs-recovery--crash-indexes)))
      (dolist (record (plist-get (glassmacs-recovery--read-index index)
                                :buffers))
        (let ((name (plist-get record :snapshot)))
          (when (and (stringp name)
                     (equal name (file-name-nondirectory name)))
            (push name names)))))
    names))

(defun glassmacs-recovery--reclaimable-files ()
  "Return unreferenced snapshot files, never indexed recovery copies."
  (glassmacs-recovery--require-clean-transaction)
  (let ((protected (glassmacs-recovery--protected-files)))
    (cl-remove-if-not
     (lambda (file)
       (and (string-suffix-p ".text" file)
            (not (file-symlink-p file))
            (file-regular-p file)
            (not (member (file-name-nondirectory file) protected))))
     (directory-files glassmacs-recovery-directory t
                      directory-files-no-dot-files-regexp))))

(defun glassmacs-recovery-reclaim ()
  "Delete unreferenced snapshots only; preserve every recovery index.
Returns reclaimed bytes.  Never remove a file referenced by an index."
  (interactive)
  (glassmacs-recovery--ensure-directory)
  (let ((files (glassmacs-recovery--reclaimable-files))
        (bytes 0))
    (when (or (not (called-interactively-p 'interactive))
              (yes-or-no-p (format "Delete %d unreferenced snapshots? "
                                  (length files))))
      (dolist (file files)
        (cl-incf bytes (file-attribute-size (file-attributes file)))
        (delete-file file)))
    (when (called-interactively-p 'interactive)
      (message "Reclaimed %d bytes" bytes))
    bytes))

(defun glassmacs-recovery-storage-status ()
  "Report recovery storage usage and reclaimable snapshot space."
  (interactive)
  (glassmacs-recovery--ensure-directory)
  (let* ((used (glassmacs-recovery--storage-bytes))
         (files (glassmacs-recovery--reclaimable-files))
         (reclaimable (cl-loop for file in files
                               sum (file-attribute-size (file-attributes file)))))
    (message "Recovery storage: %d / %d bytes; reclaimable: %d bytes (%d files)"
             used glassmacs-recovery-max-total-bytes reclaimable
             (length files))))

(defun glassmacs-recovery--snapshot-reference (id hash)
  "Return an existing immutable snapshot filename for ID and HASH.
Only reuse snapshots that remain protected by a durable index."
  (let ((cached (gethash id glassmacs-recovery--last-snapshots)))
    (when (and cached (equal (car cached) hash)
               (member (cdr cached) (glassmacs-recovery--protected-files))
               (file-readable-p
                (expand-file-name (cdr cached) glassmacs-recovery-directory)))
      (cdr cached))))

(defun glassmacs-recovery--snapshot (buffer)
  "Snapshot dirty BUFFER, reusing an unchanged protected snapshot.
Always copy the whole text, also when BUFFER is narrowed."
  (with-current-buffer buffer
    (let* ((id (glassmacs-recovery--id))
           (dirty (buffer-modified-p))
           (text (and dirty
                      (save-restriction
                        (widen)
                        (buffer-substring-no-properties (point-min) (point-max)))))
           (bytes (and dirty (string-bytes (encode-coding-string text 'utf-8))))
           (hash (and dirty (secure-hash 'sha256 text)))
           (reuse (and dirty (glassmacs-recovery--snapshot-reference id hash)))
           (filename (and dirty
                          (or reuse
                              (concat id "-" (format-time-string "%Y%m%d%H%M%S%N")
                                      "-" (number-to-string
                                           (random most-positive-fixnum))
                                      ".text")))))
      (when dirty
        (when (> bytes glassmacs-recovery-max-buffer-bytes)
          (error "Recovery snapshot for %s exceeds %d bytes; save or review before quit"
                 (buffer-name) glassmacs-recovery-max-buffer-bytes))
        (unless reuse
          (when (> (+ (glassmacs-recovery--storage-bytes) bytes)
                   glassmacs-recovery-max-total-bytes)
            (error "Recovery storage budget exhausted; save or review before quit"))
          (glassmacs-recovery--write-private
           (expand-file-name filename glassmacs-recovery-directory) text))
        (puthash id (cons hash filename) glassmacs-recovery--last-snapshots))
      (list :id id :name (buffer-name)
            :file (glassmacs-recovery--file buffer)
            :modified dirty :snapshot filename :time (float-time)))))

(defun glassmacs-recovery--manifest-path ()
  "Return the latest preserved-buffer manifest path."
  (expand-file-name "buffers.eldata" glassmacs-recovery-directory))

(defun glassmacs-recovery-preserve ()
  "Durably snapshot all eligible document buffers and record a manifest.
Return the number of recorded buffers.  Never write original documents."
  (interactive)
  (glassmacs-recovery--ensure-directory)
  (let* ((records (mapcar #'glassmacs-recovery--snapshot
                          (glassmacs-recovery--documents)))
         (print-length nil)
         (print-level nil))
    (glassmacs-recovery--write-index-transaction "buffers.eldata" records)
    (when (called-interactively-p 'interactive)
      (message "Preserved %d document buffers" (length records)))
    (length records)))

(defun glassmacs-recovery--read-manifest ()
  "Read the stored manifest as data, not executable Lisp."
  (let ((path (glassmacs-recovery--manifest-path)))
    (when (file-symlink-p path)
      (error "Refusing symlinked recovery manifest"))
    (when (file-readable-p path)
      (with-temp-buffer
        (let ((coding-system-for-read 'utf-8-unix))
          (insert-file-contents path))
        (let ((read-eval nil))
          (let ((data (read (current-buffer))))
            (skip-chars-forward " \t\r\n")
            (unless (eobp) (error "Trailing recovery manifest data"))
            data))))))

(defun glassmacs-recovery--safe-frame-dimension (value minimum maximum)
  "Return bounded integer VALUE for a recovered frame, or nil."
  (when (and (integerp value) (<= minimum value) (<= value maximum))
    value))

(defun glassmacs-recovery--restore-view (window record)
  "Restore WINDOW's point and scroll start from bounded data-only RECORD."
  (when (and (window-live-p window) (listp record))
    (let* ((buffer (window-buffer window))
           (limit (with-current-buffer buffer (point-max)))
           (point (plist-get record :point))
           (start (plist-get record :start)))
      (when (and (integerp point) (<= 1 point limit))
        (set-window-point window point))
      (when (and (integerp start) (<= 1 start limit))
        (set-window-start window start t)))))

(defun glassmacs-recovery--buffer-for-id (id)
  "Resolve a durable recovery ID to an existing live document buffer."
  (when (stringp id)
    (cl-find-if (lambda (candidate)
                  (and (buffer-live-p candidate)
                       (equal (glassmacs-recovery--known-id candidate) id)))
                (let ((hidden-p (lambda (buffer)
                                  (string-prefix-p " " (buffer-name buffer)))))
                  (append (cl-remove-if hidden-p (buffer-list))
                          (cl-remove-if-not hidden-p (buffer-list)))))))

(defun glassmacs-recovery--restore-tab (frame record)
  "Restore one document tab RECORD in FRAME, without starting processes.
Return non-nil if the tab has any recoverable documents."
  (when (and (listp record) (listp (plist-get record :buffers)))
    (let ((buffers (delq nil
                         (mapcar #'glassmacs-recovery--buffer-for-id
                                 (plist-get record :buffers)))))
      (when buffers
        (with-selected-frame frame
          (delete-other-windows)
          (set-window-buffer (selected-window) (car buffers))
          (dolist (buffer (cdr buffers))
            (condition-case nil
                (let ((window (split-window (selected-window) nil 'right)))
                  (set-window-buffer window buffer)
                  (select-window window))
              (error
               (display-buffer buffer))))
          (dolist (window (window-list frame 'never))
            (let* ((buffer (window-buffer window))
                   (id (and (buffer-live-p buffer)
                            (glassmacs-recovery--known-id buffer)))
                   (view (cl-find id (plist-get record :views)
                                  :key (lambda (entry)
                                         (plist-get entry :id))
                                  :test #'equal)))
              (glassmacs-recovery--restore-view window view)))
          (let* ((selected-id (plist-get record :selected))
                 (selected (and (stringp selected-id)
                                (cl-find-if
                                 (lambda (window)
                                   (equal (glassmacs-recovery--known-id
                                           (window-buffer window))
                                          selected-id))
                                 (window-list frame 'never)))))
            (when selected (select-window selected))))
        t))))

(defun glassmacs-recovery--restore-window-layout (manifest)
  "Recreate saved document frames and tabs using bounded data-only records.
Legacy frame records without :tabs restore exactly one layout.  Missing
documents are skipped, without launching any R processes."
  (when (display-graphic-p)
    (dolist (record (plist-get manifest :windows))
      (when (listp record)
        (let* ((tabs (if (and (plist-member record :tabs)
                              (listp (plist-get record :tabs)))
                         (plist-get record :tabs)
                       (list record)))
               (recoverable (cl-remove-if-not
                             (lambda (tab)
                               (and (listp tab)
                                    (listp (plist-get tab :buffers))
                                    (cl-some #'glassmacs-recovery--buffer-for-id
                                             (plist-get tab :buffers))))
                             tabs))
               (width (glassmacs-recovery--safe-frame-dimension
                       (plist-get record :width) 20 500))
               (height (glassmacs-recovery--safe-frame-dimension
                        (plist-get record :height) 8 300))
               (left (glassmacs-recovery--safe-frame-dimension
                      (plist-get record :left) -10000 10000))
               (top (glassmacs-recovery--safe-frame-dimension
                     (plist-get record :top) -10000 10000))
               (active (plist-get record :active-tab)))
          (when recoverable
            (let ((frame (make-frame))
                  (restored-indices nil))
              (with-selected-frame frame
                (cl-loop for tab in tabs
                         for index from 1
                         when (memq tab recoverable)
                         do (progn
                              (when restored-indices
                                (require 'tab-bar)
                                (tab-bar-mode 1)
                                (tab-bar-new-tab))
                              (when (glassmacs-recovery--restore-tab frame tab)
                                (push index restored-indices))))
                (when (and (integerp active)
                           (memq active restored-indices)
                           (bound-and-true-p tab-bar-mode))
                  (tab-bar-select-tab
                   (1+ (cl-position active (reverse restored-indices)))))
                (when (and width height)
                  (condition-case nil
                      (set-frame-size frame width height)
                    (error nil)))
                (when (and left top)
                  (condition-case nil
                      (set-frame-position frame left top)
                    (error nil)))))))))))

(defun glassmacs-recovery--retire-index (name)
  "Delete the restored index NAME once this session protects its documents.
Take a snapshot first.  Keep NAME unless this session's own index covers
every unsaved document NAME lists, so a second crash loses nothing."
  (let ((unsaved (cl-remove-if-not
                  (lambda (record) (plist-get record :modified))
                  (plist-get (glassmacs-recovery--read-index name) :buffers))))
    (when (or (null unsaved)
              (and (glassmacs-recovery--periodic-snapshot)
                   (let ((own (plist-get (glassmacs-recovery--read-index
                                          (glassmacs-recovery--session-index))
                                         :buffers)))
                     (cl-every
                      (lambda (record)
                        (cl-some (lambda (mine)
                                   (and (equal (plist-get mine :id)
                                               (plist-get record :id))
                                        ;; Protected, or saved since.
                                        (or (plist-get mine :snapshot)
                                            (not (plist-get mine :modified)))))
                                 own))
                      unsaved))))
      (glassmacs-recovery--delete-index name)
      t)))

(defun glassmacs-recovery-restore-crash ()
  "Restore the documents of every session that ended abnormally.
The preserved-buffer index is not modified."
  (interactive)
  (let ((names (or (glassmacs-recovery--unclaimed-crash-indexes)
                   (user-error "No crash-recovery index available")))
        (count 0))
    (dolist (name names)
      (let ((glassmacs-recovery--restoring-index
             (glassmacs-recovery--read-index name)))
        (cl-incf count (glassmacs-recovery-restore))))
    (dolist (name names)
      (glassmacs-recovery--retire-index name))
    (when (called-interactively-p 'interactive)
      (message "Restored %d documents from an earlier session" count))
    count))

(defun glassmacs-recovery-discard-crash ()
  "Stop offering the documents of sessions that ended abnormally.
Snapshot files are retained for manual recovery until explicit cleanup."
  (interactive)
  (let ((names (or (glassmacs-recovery--unclaimed-crash-indexes)
                   (user-error "No crash-recovery index available"))))
    (when (yes-or-no-p "Discard the crash-recovery list of unsaved documents? ")
      (mapc #'glassmacs-recovery--delete-index names))))

(defun glassmacs-recovery-restore ()
  "Restore preserved document buffers without executing process commands.
Unsaved edits are restored in separate untitled buffers; original files are
never overwritten.  Calling this repeatedly does not duplicate buffers.
The preserved list is removed once this session protects its documents."
  (interactive)
  (let* ((manifest (or glassmacs-recovery--restoring-index
                       (glassmacs-recovery--read-manifest)))
         (records (plist-get manifest :buffers))
         (restored nil)
         (count 0))
    (unless (or (null manifest) (eq (plist-get manifest :version) 1))
      (user-error "Unsupported Glassmacs recovery manifest"))
    (let ((glassmacs-recovery--restoring t))
      (dolist (record records)
        (let* ((id (plist-get record :id))
               (name (plist-get record :name))
               (file (plist-get record :file))
               (dirty (plist-get record :modified))
               (snapshot (plist-get record :snapshot))
               (snapshot-path (and snapshot
                                   (expand-file-name snapshot
                                                     glassmacs-recovery-directory))))
          (when (and (stringp id) (stringp name)
                     (or (null file) (and (stringp file)
                                          (not (file-remote-p file))))
                     (not (glassmacs-recovery--buffer-for-id id)))
            (cond
             ((and dirty (stringp snapshot)
                   (equal snapshot (file-name-nondirectory snapshot))
                   (not (file-symlink-p snapshot-path))
                   (file-readable-p snapshot-path))
              (let ((buffer (generate-new-buffer
                             ;; A name such as *scratch* would mark the
                             ;; recovered text as an internal buffer.
                             (format "%s (Recovered)"
                                     (string-trim name "[ *]+" "[ *]+")))))
                (with-current-buffer buffer
                  (let ((coding-system-for-read 'utf-8-unix))
                    (insert-file-contents snapshot-path))
                  (glassmacs-recovery--set-id buffer id)
                  (setq-local buffer-file-name nil)
                  (setq-local glassmacs-recovery-source-file file)
                  (set-buffer-modified-p t))
                (push buffer restored)
                (cl-incf count)))
             ((and (not dirty) file (file-readable-p file))
              (let ((buffer (find-file-noselect file)))
                (glassmacs-recovery--set-id buffer id)
                (push buffer restored)
                (cl-incf count))))))))
    ;; On confirmed startup recovery, reconstruct visible document frames.
    ;; Older manifests have no :windows metadata and retain the original
    ;; interactive-only presentation behavior.
    (if (plist-get manifest :windows)
        (glassmacs-recovery--restore-window-layout manifest)
      (when (and (called-interactively-p 'interactive)
                 (display-graphic-p)
                 (fboundp 'glassmacs-present-buffer))
        (dolist (buffer (nreverse restored))
          (glassmacs-present-buffer buffer 'open 'new-frame))))
    (when (and manifest (not glassmacs-recovery--restoring-index))
      (glassmacs-recovery--retire-index "buffers.eldata"))
    (when (called-interactively-p 'interactive)
      (message "Restored %d preserved document buffers" count))
    count))

(defun glassmacs-recovery-discard-preserved ()
  "Discard the active manifest after confirmation.
Snapshot files are retained for manual recovery until explicit cleanup."
  (interactive)
  (when (yes-or-no-p "Discard preserved buffer list? ")
    (let ((path (glassmacs-recovery--manifest-path)))
      (when (file-exists-p path) (delete-file path)))))

(defun glassmacs-recovery-toggle-preserve ()
  "Toggle the opt-in buffer-preservation quit policy and persist it."
  (interactive)
  (customize-save-variable
   'glassmacs-preserve-open-buffers-on-quit
   (not glassmacs-preserve-open-buffers-on-quit))
  (message "Preserve Open Buffers on Quit: %s"
           (if glassmacs-preserve-open-buffers-on-quit "on" "off")))

(defcustom glassmacs-recovery-quarantine-days 90
  "Minimum age in days before an unresolved recovery is reviewed for expiry."
  :type 'integer :group 'glassmacs-recovery)

(defcustom glassmacs-recovery-auto-expire-quarantine t
  "Whether twice-reviewed, unclaimed quarantine files may be removed at a later startup."
  :type 'boolean :group 'glassmacs-recovery)

(defvar glassmacs-recovery--quarantine-session-reviewed nil
  "Quarantine items reviewed during this interactive application session.")

(defun glassmacs-recovery--quarantine-path ()
  "Return the persistent quarantine review-state filename."
  (expand-file-name "quarantine.eldata" glassmacs-recovery-directory))

(defun glassmacs-recovery--quarantine-state ()
  "Return saved quarantine entries, rejecting malformed state."
  (let ((path (glassmacs-recovery--quarantine-path)))
    (when (file-symlink-p path)
      (error "Refusing symlinked quarantine state"))
    (if (not (file-exists-p path))
        nil
      (with-temp-buffer
        (let ((coding-system-for-read 'utf-8-unix))
          (insert-file-contents path))
        (let* ((read-eval nil)
               (data (read (current-buffer))))
          (skip-chars-forward " \t\r\n")
          (unless (and (eobp) (listp data)
                       (cl-every
                        (lambda (entry)
                          (and (listp entry)
                               (stringp (plist-get entry :name))
                               (numberp (plist-get entry :since))
                               (integerp (plist-get entry :reviews))
                               (<= 0 (plist-get entry :reviews) 2)
                               (or (null (plist-get entry :queued))
                                   (eq (plist-get entry :queued) t))))
                        data))
            (error "Invalid quarantine state; automatic expiry disabled"))
          data)))))

(defun glassmacs-recovery--quarantine-candidates ()
  "Find unreferenced snapshots and interrupted metadata for review.
Never classify active index references or symlinks as disposable."
  (glassmacs-recovery--ensure-directory)
  (let ((protected (glassmacs-recovery--protected-files))
        (pending (glassmacs-recovery--transaction-pending-p)))
    (cl-loop for file in (directory-files glassmacs-recovery-directory t
                                          directory-files-no-dot-files-regexp)
             for name = (file-name-nondirectory file)
             when (and (file-regular-p file) (not (file-symlink-p file))
                       (or (and (string-suffix-p ".text" name)
                                (not (member name protected)))
                           (and pending (equal name "transaction.eldata"))))
             collect name)))

(defun glassmacs-recovery--quarantine-review (&optional now)
  "Run a single interactive-startup review cycle at timestamp NOW.
No file is deleted until the startup after two unanswered reviews.
A positive retain decision resets the review count for the item."
  (when (and (not noninteractive) (display-graphic-p)
             (not glassmacs-recovery--quarantine-session-reviewed))
    (setq glassmacs-recovery--quarantine-session-reviewed t)
    (condition-case err
        (let* ((now (or now (float-time)))
               (candidates (glassmacs-recovery--quarantine-candidates))
               (state (glassmacs-recovery--quarantine-state))
               (next nil)
               (expired nil))
          (dolist (name candidates)
            (let* ((file (expand-file-name name glassmacs-recovery-directory))
                   (old (cl-find name state :key (lambda (e) (plist-get e :name))
                                 :test #'equal))
                   (since (if old (plist-get old :since)
                            (or (file-attribute-modification-time
                                 (file-attributes file))
                                (current-time))))
                   (since (if (numberp since) since (float-time since)))
                   (reviews (if old (plist-get old :reviews) 0))
                   (queued (and old (plist-get old :queued)))
                   (entry (list :name name :since since
                                :reviews reviews :queued queued)))
              (if (>= (- now since)
                      (* glassmacs-recovery-quarantine-days 86400))
                  (push entry expired)
                (push entry next))))
          (when expired
            (let ((choice (read-char-choice
                           (format
                            "%d expired recovery item(s): [r]etain, [d]etails, [n]ot now? "
                            (length expired))
                           '(?r ?d ?n))))
              (when (= choice ?d)
                (with-help-window "*Glassmacs Expired Recovery*"
                  (princ "Expired recovery candidates (no deletion yet):\n\n")
                  (dolist (entry expired)
                    (princ (format "%s — %d prior review(s)\n"
                                   (plist-get entry :name)
                                   (plist-get entry :reviews)))))
                (setq choice (read-char-choice
                              "Retain [r] or defer [n]? " '(?r ?n))))
              (dolist (entry expired)
                (cond
                 ((= choice ?r)
                  (setq entry (plist-put entry :since now))
                  (setq entry (plist-put entry :reviews 0))
                  (setq entry (plist-put entry :queued nil)))
                 ((and (plist-get entry :queued)
                       glassmacs-recovery-auto-expire-quarantine
                       (not (glassmacs-recovery--transaction-pending-p))
                       (not (member (plist-get entry :name)
                                    (glassmacs-recovery--protected-files)))
                       (not (cl-some
                             (lambda (buffer)
                               (with-current-buffer buffer
                                 (and (buffer-modified-p)
                                      (equal
                                       (cdr (gethash
                                             (glassmacs-recovery--id)
                                             glassmacs-recovery--last-snapshots))
                                       (plist-get entry :name)))))
                             (glassmacs-recovery--documents))))
                  ;; This is the third separate interactive startup.  Only
                  ;; delete exact regular, non-symlinked candidate files.
                  (let ((file (expand-file-name
                               (plist-get entry :name)
                               glassmacs-recovery-directory)))
                    (when (and (file-regular-p file) (not (file-symlink-p file)))
                      (delete-file file)
                      (setq entry nil))))
                 ((>= (plist-get entry :reviews) 1)
                  (setq entry (plist-put entry :reviews 2))
                  (setq entry (plist-put entry :queued t)))
                 (t (setq entry (plist-put entry :reviews 1))))
                (when entry (push entry next)))))
          (glassmacs-recovery--write-private
           (glassmacs-recovery--quarantine-path)
           (prin1-to-string (nreverse next))))
      (error (display-warning 'glassmacs-recovery
                              (format "Quarantine review skipped: %s"
                                      (error-message-string err))
                              :warning)))))

(defun glassmacs-recovery--startup ()
  "Offer preserved documents or crash snapshots on startup."
  (unless noninteractive
    (when (glassmacs-recovery--transaction-pending-p)
      (condition-case err
          (glassmacs-recovery--with-writer #'ignore)
        (error
         (display-warning
          'glassmacs-recovery
          (if (glassmacs-recovery--set-marker-aside)
              (concat "An interrupted recovery write could not be settled. "
                      "Its record was set aside, and recovery continues.")
            (error-message-string err))
          :warning))))
    (glassmacs-recovery--quarantine-review)
    ;; Offer both.  Answering one question must not hide the other list.
    (when (and (file-readable-p (glassmacs-recovery--manifest-path))
               (y-or-n-p "Glassmacs has preserved document buffers. Restore them? "))
      (glassmacs-recovery-restore))
    (when (glassmacs-recovery--unclaimed-crash-indexes)
      (if (y-or-n-p "Glassmacs has crash-recovery snapshots. Review them? ")
          (glassmacs-recovery-restore-crash)
        (message "Kept.  Glassmacs menu > Restore Crash Snapshots opens them")))))

(defun glassmacs-recovery--native-quit-decision (buffer)
  "Return (ACTION . APPLY-ALL) from a fresh macOS alert for BUFFER.
The checkbox is created anew, with state explicitly set to zero.  If
the native dialog cannot run, return nil and use the safe fallback."
  (let* ((open (executable-find "open"))
         (helper-app (expand-file-name
                      "../Helpers/GlassmacsQuitAlert.app" invocation-directory))
         (helper (expand-file-name "Contents/MacOS/GlassmacsQuitAlert"
                                   helper-app)))
    (when (and (eq system-type 'darwin) (display-graphic-p))
      (cond
       ((not open)
        (message "Glassmacs native quit helper unavailable: `open' was not found")
        nil)
       ((not (file-executable-p helper))
        (message "Glassmacs native quit helper is not executable: %s" helper)
        nil)
       (t
        (let ((response-file (make-temp-file "glassmacs-quit-response-"))
              (output (generate-new-buffer " *glassmacs-quit-helper*")))
        (unwind-protect
            (condition-case err
                (let ((status (process-file open nil output nil "-n" "-W" "-a"
                                            helper-app "--args" response-file
                                            (buffer-name buffer))))
                  (if (and (zerop status) (file-readable-p response-file))
                      (with-temp-buffer
                        (let ((json-object-type 'alist))
                          (insert-file-contents response-file)
                          (goto-char (point-min))
                          (let* ((response (json-read))
                                 (error-text (cdr (assq 'error response)))
                                 (action (cdr (assq 'action response)))
                                 (all (cdr (assq 'all response))))
                            (cond
                             (error-text
                              (message "Glassmacs native quit helper failed: %s" error-text)
                              nil)
                             ((member action '("save" "discard" "cancel"))
                              (cons (intern action) (eq all t)))
                             (t
                              (message "Glassmacs native quit helper returned an invalid action")
                              nil)))))
                    (message "Glassmacs native quit helper failed (status %s): %s"
                             status
                             (with-current-buffer output
                               (string-trim (buffer-string))))
                    nil))
              (error
               (message "Glassmacs native quit helper failed: %s"
                         (error-message-string err))
               nil))
          (ignore-errors (delete-file response-file))
          (kill-buffer output))))))))

(defun glassmacs-recovery--quit-decision (buffer)
  "Ask about BUFFER; the scope checkbox defaults unchecked each time.
A non-native fallback asks scope separately, defaulting to current file."
  (or (glassmacs-recovery--native-quit-decision buffer)
      (let* ((action
              (pcase (condition-case nil
                         (car (read-multiple-choice
                               (format "Save changes to %s? " (buffer-name buffer))
                               '((?s "Save" "Save this document")
                                 (?d "Don't Save" "Discard changes on quit")
                                 (?c "Cancel" "Keep Glassmacs open"))))
                       (quit ?c))
                (?s 'save) (?d 'discard) (_ 'cancel)))
             (all (and (not (eq action 'cancel))
                       (eq (condition-case nil
                               (car (read-multiple-choice
                                     "Apply this choice to all remaining documents? "
                                     '((?n "No" "Only this document")
                                       (?y "Yes" "All remaining documents"))))
                             ;; Never broaden the decision on a dismissed or
                             ;; failed scope prompt.
                             ((quit error) ?n))
                           ?y))))
        (cons action all))))

(defun glassmacs-recovery--review-documents (dirty)
  "Ask about each DIRTY document; never reuse checkbox state.
Save the documents to be saved.  Return nil if the user canceled or a
save failed, otherwise (t . DISCARD), where DISCARD lists the documents
whose edits may be dropped.  Their modified flags are left alone."
  (let ((discard nil)
        (apply-action nil))
    (catch 'cancel
      (dolist (buffer dirty)
        (when (and (buffer-live-p buffer) (buffer-modified-p buffer))
          (let* ((decision (if apply-action
                               (cons apply-action nil)
                             (glassmacs-recovery--quit-decision buffer)))
                 (action (car decision)))
            (when (and (cdr decision) (not (eq action 'cancel)))
              (setq apply-action action))
            (pcase action
              ('save
               (condition-case err
                   (with-current-buffer buffer
                     (save-buffer)
                     (when (buffer-modified-p)
                       (error "Document remains modified")))
                 ((error quit)
                  (message "Quit canceled: %s" (error-message-string err))
                  (throw 'cancel nil))))
              ('discard (push buffer discard))
              (_ (message "Quit canceled")
                 (throw 'cancel nil))))))
      (cons t discard))))

(defun glassmacs-recovery--kill-emacs-reviewed (settled &optional discarded)
  "Quit after every document in SETTLED was discarded or preserved.
Clear their modified flags so that Emacs does not ask about them again,
and restore the flags if the quit is vetoed."
  (let ((glassmacs-recovery--discard-ids
         (delq nil (mapcar #'glassmacs-recovery--known-id discarded)))
        (settled (cl-remove-if-not
                  (lambda (buffer)
                    (and (buffer-live-p buffer) (buffer-modified-p buffer)))
                  settled)))
    (unwind-protect
        (progn
          (dolist (buffer settled)
            (with-current-buffer buffer (set-buffer-modified-p nil)))
          ;; Suppress Emacs's nine-choice prompt only after every document
          ;; has been settled; other quit hooks still run.
          (cl-letf (((symbol-function 'save-some-buffers)
                     (lambda (&rest _) nil)))
            (let ((glassmacs-recovery--save-reviewed-quit t))
              (apply #'save-buffers-kill-emacs glassmacs-recovery--save-quit-args))))
      (dolist (buffer settled)
        (when (buffer-live-p buffer)
          (with-current-buffer buffer (set-buffer-modified-p t)))))))

(defun glassmacs-recovery--quit-reviewed ()
  "Review modified documents individually, then quit.
Discard decisions are staged until quit, and restored if quit is vetoed."
  (when-let* ((review (glassmacs-recovery--review-documents
                       (glassmacs-recovery--unsaved-documents))))
    (glassmacs-recovery--kill-emacs-reviewed (cdr review) (cdr review))))

(defun glassmacs-recovery--quit-preserving ()
  "Preserve every document, then quit without per-document prompts.
Ask only about unsaved documents that cannot be preserved, such as remote
files.  If preservation fails, remain in Emacs and display the error."
  (condition-case err
      (when-let* ((review (glassmacs-recovery--review-documents
                           (cl-remove-if #'glassmacs-recovery--eligible-p
                                         (glassmacs-recovery--unsaved-documents)))))
        (glassmacs-recovery-preserve)
        (glassmacs-recovery--kill-emacs-reviewed
         (append (cdr review)
                 (cl-remove-if-not #'glassmacs-recovery--eligible-p
                                   (glassmacs-recovery--unsaved-documents)))
         (cdr review)))
    (error (message "Glassmacs quit canceled: %s" (error-message-string err))
           nil)))

(declare-function glassmacs-sessions-refresh "glassmacs-sessions")
(declare-function glassmacs-sessions-live "glassmacs-sessions")
(declare-function glassmacs-sessions-status-text "glassmacs-sessions")
(declare-function glassmacs-session-process "glassmacs-sessions")
(declare-function glassmacs-dialog-choose "glassmacs-dialogs")
(declare-function glassmacs-workspace-save-for-next-launch "glassmacs-workspace")
(declare-function glassmacs-workspace-forget "glassmacs-workspace")
(defvar desktop-save-mode)

(defun glassmacs-recovery--live-r-sessions ()
  "Return the live R sessions that quitting would end."
  (when (fboundp 'glassmacs-sessions-live)
    (glassmacs-sessions-refresh)
    (glassmacs-sessions-live)))

(defun glassmacs-recovery--r-quit-decision (sessions)
  "Ask how to quit while R SESSIONS run: `save', `discard' or `cancel'."
  (require 'glassmacs-dialogs)
  (glassmacs-dialog-choose
   (if (cdr sessions)
       (format "Quit Glassmacs with %d R sessions running?" (length sessions))
     "Quit Glassmacs with an R session running?")
   '((save "Save Session State & Quit" :key ?s :default t
           :description "Reopen documents and windows next time, then quit")
     (cancel "Cancel" :key ?c :cancel t :description "Return to Glassmacs")
     (discard "Quit Without Saving Session State" :key ?q
              :description "Review unsaved documents; do not reopen this session"))
   (concat (mapconcat #'glassmacs-sessions-status-text sessions "\n")
           "\n\nQuitting ends these R processes.  R objects you have not saved "
           "(for example with save.image()) are lost.\n\n"
           "Save Session State reopens your documents and windows next time, "
           "including unsaved changes.  Quit Without Saving Session State asks "
           "about each unsaved document and does not reopen this session's "
           "windows.  Neither restarts R.")))

(defun glassmacs-recovery--quit-ending-r (sessions thunk on-exit)
  "Call THUNK to quit after the R SESSIONS decision was made.
Emacs's own active-process question is skipped for these R processes
only; other processes still ask.  ON-EXIT runs from `kill-emacs-hook',
so it acts only if the quit really happens.  A canceled quit restores
the processes' exit queries."
  (let* ((processes (mapcar #'glassmacs-session-process sessions))
         (flags (mapcar #'process-query-on-exit-flag processes))
         (kill-emacs-hook (cons on-exit kill-emacs-hook)))
    (unwind-protect
        (progn
          (dolist (process processes)
            (set-process-query-on-exit-flag process nil))
          (funcall thunk))
      ;; Reached only when the quit did not happen.
      (cl-mapc (lambda (process flag)
                 (when (process-live-p process)
                   (set-process-query-on-exit-flag process flag)))
               processes flags))))

(defun glassmacs-recovery-quit ()
  "Quit Glassmacs through the document and R session review.
With live R sessions, first ask natively whether to save the session
state, quit without saving it, or cancel.  Otherwise quit without
per-document prompts only after successful preservation, or review each
modified document, according to `glassmacs-preserve-open-buffers-on-quit'."
  (interactive)
  (let ((sessions (glassmacs-recovery--live-r-sessions)))
    (if (null sessions)
        (if glassmacs-preserve-open-buffers-on-quit
            (glassmacs-recovery--quit-preserving)
          (glassmacs-recovery--quit-reviewed))
      (pcase (glassmacs-recovery--r-quit-decision sessions)
        ('save
         (glassmacs-recovery--quit-ending-r
          sessions #'glassmacs-recovery--quit-preserving
          (lambda ()
            (when (fboundp 'glassmacs-workspace-save-for-next-launch)
              (with-demoted-errors "Glassmacs could not save the workspace: %S"
                (glassmacs-workspace-save-for-next-launch))))))
        ('discard
         (glassmacs-recovery--quit-ending-r
          sessions
          (lambda ()
            ;; Do not record this session's windows for the next start.
            (let ((desktop-save-mode nil))
              (glassmacs-recovery--quit-reviewed)))
          (lambda ()
            (when (fboundp 'glassmacs-workspace-forget)
              (with-demoted-errors "Glassmacs could not remove the workspace: %S"
                (glassmacs-workspace-forget))))))
        (_ (message "Quit canceled") nil)))))

(defun glassmacs-recovery--quit-safety-check ()
  "Prevent native or alternate quit paths from silently losing dirty documents.
This hook runs for `kill-emacs' even if Cocoa bypasses Command-Q.
When preservation is enabled, commit a fresh recovery index before allowing
termination; when disabled, refuse a direct dirty-buffer termination.  A
document that cannot be preserved, such as a remote file, always refuses."
  (let ((dirty (glassmacs-recovery--unsaved-documents)))
    (cond
     ((null dirty) t)
     (glassmacs-recovery--save-reviewed-quit t)
     ((and glassmacs-preserve-open-buffers-on-quit
           (cl-every #'glassmacs-recovery--eligible-p dirty))
      (condition-case err
          (progn (glassmacs-recovery-preserve) t)
        (error (message "Glassmacs blocked quit: %s"
                        (error-message-string err))
               nil)))
     (t
      (message "Glassmacs blocked direct quit with unsaved documents (%s); use Save/Review or Quit Glassmacs"
               (mapconcat #'buffer-name dirty ", "))
      nil))))

(defun glassmacs-recovery--reviewed-quit-advice (original &rest args)
  "Route native direct quit calls through Glassmacs review.
ORIGINAL and ARGS are used only for the guarded, already-reviewed quit."
  (if (or noninteractive glassmacs-recovery--save-reviewed-quit)
      ;; ERT uses (kill-emacs 1) to report failed assertions.  Intercepting
      ;; that call via the GUI quit coordinator discarded its status and made
      ;; failing CI runs appear green.  Batch Emacs has no native quit dialog.
      (apply original args)
    (let ((glassmacs-recovery--save-quit-args args))
      (glassmacs-recovery-quit))))

(defun glassmacs-recovery--direct-quit-advice (original &rest args)
  "Preserve direct kill-emacs arguments (including restart) through review."
  (cond
   (noninteractive (apply original args))
   (glassmacs-recovery--save-reviewed-quit
    (apply original (or glassmacs-recovery--direct-quit-args args)))
   (t (let ((glassmacs-recovery--direct-quit-args args))
        (glassmacs-recovery-quit)))))

(advice-add 'save-buffers-kill-emacs :around
            #'glassmacs-recovery--reviewed-quit-advice)
(advice-add 'kill-emacs :around
            #'glassmacs-recovery--direct-quit-advice)
(add-hook 'kill-emacs-query-functions #'glassmacs-recovery--quit-safety-check)

(defun glassmacs-recovery--tab-window-record (frame)
  "Snapshot the current tab of FRAME using only document identifiers.
A tab without recoverable documents is omitted; R processes and special
buffers are not serialized or restarted."
  (let* ((windows (window-list frame 'never))
         (buffers (cl-remove-duplicates
                   (cl-loop for window in windows
                            for buffer = (window-buffer window)
                            when (glassmacs-recovery--eligible-p buffer)
                            collect (with-current-buffer buffer
                                      (glassmacs-recovery--id)))
                   :test #'equal)))
    (when buffers
      (list :buffers buffers
            :selected (let ((selected (window-buffer
                                       (frame-selected-window frame))))
                        (when (glassmacs-recovery--eligible-p selected)
                          (with-current-buffer selected
                            (glassmacs-recovery--id))))
            :views (cl-loop for window in windows
                            for buffer = (window-buffer window)
                            when (glassmacs-recovery--eligible-p buffer)
                            collect (list :id (with-current-buffer buffer
                                                (glassmacs-recovery--id))
                                          :point (window-point window)
                                          :start (window-start window)))))))

(defun glassmacs-recovery--stored-tab-record (state)
  "Read document views directly from an inactive tab's window STATE.
Return (t . RECORD) if the state contains recognizable leaves, including
tabs containing only special buffers. Return nil for unknown layouts."
  (let (views selected seen)
    (cl-labels ((position (value)
                  (cond ((integerp value) value)
                        ((markerp value) (marker-position value))
                        (t 1)))
                (visit (node)
                  (when (and (consp node) (proper-list-p node))
                    (let ((record (assq 'buffer (cl-remove-if-not #'consp node))))
                      (if (and (memq 'leaf node) record)
                          (progn
                            (setq seen t)
                            (let ((buffer (and (or (stringp (cadr record))
                                                   (bufferp (cadr record)))
                                               (get-buffer (cadr record)))))
                              (when (and (buffer-live-p buffer)
                                         (glassmacs-recovery--eligible-p buffer))
                                (let ((id (with-current-buffer buffer
                                            (glassmacs-recovery--id)))
                                      (params (cddr record)))
                                  (when (alist-get 'selected params)
                                    (setq selected id))
                                  (push (list :id id
                                              :point (position (alist-get 'point params))
                                              :start (position (alist-get 'start params)))
                                        views)))))
                        (mapc #'visit node))))))
      (visit state))
    (when seen
      (setq views (nreverse views))
      (cons t (when views
                (list :buffers (delete-dups (mapcar (lambda (v) (plist-get v :id)) views))
                      :selected selected :views views))))))

(defun glassmacs-recovery--frame-tab-records (frame)
  "Collect recoverable tabs without selecting inactive tabs when possible."
  (with-selected-frame frame
    (let ((tabs (and (bound-and-true-p tab-bar-mode)
                     (funcall tab-bar-tabs-function frame))))
      (if (<= (length tabs) 1)
          (list (glassmacs-recovery--tab-window-record frame))
        (let ((original (1+ (tab-bar--current-tab-index)))
              (index 0) records)
          (dolist (tab tabs)
            (cl-incf index)
            (if (= index original)
                (push (glassmacs-recovery--tab-window-record frame) records)
              (let ((stored (glassmacs-recovery--stored-tab-record (alist-get 'ws (cdr tab)))))
                (push (if stored (cdr stored)
                        ;; Older or third-party tab implementations may lack
                        ;; window state. Fall back to the existing lossless path.
                        (unwind-protect
                            (progn (tab-bar-select-tab index)
                                   (glassmacs-recovery--tab-window-record frame))
                          (tab-bar-select-tab original)))
                      records))))
          (nreverse records))))))

(defun glassmacs-recovery--open-window-records ()
  "Record recoverable document tabs in visible frames without process data.
The :tabs field preserves tab order, including tabs without documents;
:active-tab preserves the selected tab.  Legacy :buffers, :selected and
:views fields mirror the selected tab for older recovery consumers."
  (let (records)
    (dolist (frame (frame-list))
      (when (and (frame-live-p frame) (frame-visible-p frame)
                 (not (frame-parameter frame 'minibuffer-only)))
        (let* ((tabs (glassmacs-recovery--frame-tab-records frame))
               (active (if (and (bound-and-true-p tab-bar-mode)
                                (> (length tabs) 1))
                           (with-selected-frame frame
                             (1+ (tab-bar--current-tab-index)))
                         1))
               (selected (nth (1- active) tabs)))
          (when (cl-some #'identity tabs)
            (push (list :buffers (plist-get selected :buffers)
                        :left (frame-parameter frame 'left)
                        :top (frame-parameter frame 'top)
                        :width (frame-width frame)
                        :height (frame-height frame)
                        :selected (plist-get selected :selected)
                        :views (plist-get selected :views)
                        :tabs tabs :active-tab active)
                  records)))))
    (nreverse records)))

(defun glassmacs-recovery--periodic-snapshot ()
  "Best-effort snapshots for crash recovery; do not replace quit manifest.
Write this session's own crash index only.  Return non-nil on success."
  (unless glassmacs-recovery--restoring
    (condition-case err
        (let ((index (glassmacs-recovery--session-index))
              (print-length nil)
              (print-level nil))
          (glassmacs-recovery--ensure-directory)
          ;; Include clean, file-backed documents so a forced quit can
          ;; reconstruct visible source windows, not just dirty snapshots.
          (let ((previous (plist-get (glassmacs-recovery--read-index index) :buffers))
                (windows (glassmacs-recovery--open-window-records))
                records failures)
            (dolist (buffer (glassmacs-recovery--documents))
              (condition-case problem
                  (push (glassmacs-recovery--snapshot buffer) records)
                (error
                 (push (format "%s (%s)" (buffer-name buffer)
                               (error-message-string problem)) failures)
                 ;; Preserve the last good version, never label it current.
                 (when-let* ((id (glassmacs-recovery--known-id buffer))
                             (prior (cl-find id previous :test #'equal
                                             :key (lambda (r) (plist-get r :id))))
                             (snapshot (plist-get prior :snapshot)))
                   (push prior records)))))
            (cond
             ((or records windows)
              (glassmacs-recovery--write-index-transaction
               index (nreverse records) windows))
             ((null failures) (glassmacs-recovery--delete-index index)))
            ;; Snapshots repeat every idle minute; warn once per problem.
            (setq failures (and failures (string-join (nreverse failures) ", ")))
            (when (and failures
                       (not (equal failures glassmacs-recovery--reported-failures)))
              (display-warning 'glassmacs-recovery
                               (concat "Latest edits not backed up: " failures)
                               :warning))
            (setq glassmacs-recovery--reported-failures failures)
            (null failures)))
      (error (display-warning 'glassmacs-recovery
                              (error-message-string err) :warning)
             nil))))

(defun glassmacs-recovery--end-session ()
  "Remove this session's crash index when Glassmacs exits normally.
Keep it if unsaved documents remain, as when macOS or a signal ends Emacs
without a review; the next startup then offers them."
  (when (and glassmacs-recovery--session-index
             (not (glassmacs-recovery--unsaved-documents)))
    (with-demoted-errors "Glassmacs could not remove its crash index: %S"
      (glassmacs-recovery--delete-index glassmacs-recovery--session-index)))
  ;; Run only after exit was accepted. Never remove a copy still referenced
  ;; by a preserved or other crash index, even for an explicitly discarded ID.
  (when (and glassmacs-recovery--discard-ids
             (file-directory-p glassmacs-recovery-directory))
    (with-demoted-errors "Glassmacs could not remove discarded snapshots: %S"
      (glassmacs-recovery--with-writer
       (lambda ()
         (dolist (path (glassmacs-recovery--reclaimable-files))
           (when (cl-some (lambda (id)
                            (string-prefix-p (concat id "-") (file-name-nondirectory path)))
                          glassmacs-recovery--discard-ids)
             (delete-file path))))))))

(add-hook 'kill-emacs-hook #'glassmacs-recovery--end-session)

(defun glassmacs-recovery-start ()
  "Enable periodic snapshots without modifying visited files."
  (interactive)
  (unless (timerp glassmacs-recovery--timer)
    (setq glassmacs-recovery--timer
          (run-with-idle-timer
           glassmacs-recovery-interval t
           #'glassmacs-recovery--periodic-snapshot))))

(add-hook 'emacs-startup-hook #'glassmacs-recovery--startup)

(provide 'glassmacs-recovery)
;;; glassmacs-recovery.el ends here
