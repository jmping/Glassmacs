;;; test-glassmacs-recovery-loss.el --- Unsaved work survives quit and crash -*- lexical-binding: t; -*-

;; Regression tests for findings C1 to C3 of docs/code-audit-2026-12-23.md:
;; quitting must ask about every unsaved document, a snapshot must hold the
;; whole text, and a new session must not replace a crashed session's list.

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-recovery)

(defvar glassmacs-loss-test--asked nil "Names of the documents asked about.")
(defvar glassmacs-loss-test--quit nil "Non-nil once Emacs was told to quit.")

(defmacro glassmacs-loss-test--with (&rest body)
  "Run BODY with a private recovery directory and no unsaved documents.
Afterwards kill the buffers BODY created."
  (declare (indent 0) (debug t))
  `(let* ((glassmacs-recovery-directory
           (file-name-as-directory (make-temp-file "glassmacs-loss-" t)))
          (glassmacs-recovery--last-snapshots (make-hash-table :test 'equal))
          (glassmacs-recovery--session-index nil)
          (glassmacs-preserve-open-buffers-on-quit nil)
          (glassmacs-loss-test--asked nil)
          (glassmacs-loss-test--quit nil)
          (before (buffer-list))
          (hidden (mapcar (lambda (buffer) (cons buffer (buffer-modified-p buffer)))
                          before)))
     (unwind-protect
         (save-window-excursion
           (dolist (buffer before)
             (with-current-buffer buffer (set-buffer-modified-p nil)))
           ,@body)
       (glassmacs-loss-test--end-session before)
       (pcase-dolist (`(,buffer . ,modified) hidden)
         (when (buffer-live-p buffer)
           (with-current-buffer buffer (set-buffer-modified-p modified))))
       (delete-directory glassmacs-recovery-directory t))))

(defun glassmacs-loss-test--end-session (before)
  "Forget everything a session holds in memory: buffers not in BEFORE,
their edits, and the name of its crash index."
  (dolist (buffer (buffer-list))
    (unless (memq buffer before)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer)))))
  ;; Buffers that outlive the pretend session must not look restored.
  (dolist (buffer before)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (kill-local-variable 'glassmacs-recovery--id))))
  (clrhash glassmacs-recovery--last-snapshots)
  (setq glassmacs-recovery--session-index nil))

(defun glassmacs-loss-test--document (name text &optional file)
  "Create a modified document NAME holding TEXT, visiting FILE if non-nil."
  (let ((buffer (generate-new-buffer name)))
    (with-current-buffer buffer
      (insert text)
      (setq buffer-file-name file)
      (set-buffer-modified-p t))
    buffer))

(defmacro glassmacs-loss-test--answering (action &rest body)
  "Run BODY, answering each save question with ACTION and recording it.
Quitting only sets `glassmacs-loss-test--quit'; any other question fails."
  (declare (indent 1) (debug t))
  `(cl-letf (((symbol-function 'glassmacs-recovery--quit-decision)
              (lambda (buffer)
                (push (buffer-name buffer) glassmacs-loss-test--asked)
                (cons ,action nil)))
             ((symbol-function 'yes-or-no-p)
              (lambda (prompt) (error "Unexpected question: %s" prompt)))
             ((symbol-function 'kill-emacs)
              (lambda (&rest _) (setq glassmacs-loss-test--quit t))))
     ,@body))

(defun glassmacs-loss-test--crash-names ()
  "Return the unsaved documents listed by unclaimed crash indexes."
  (cl-loop for index in (glassmacs-recovery--unclaimed-crash-indexes)
           append (cl-loop for record in (plist-get
                                          (glassmacs-recovery--read-index index)
                                          :buffers)
                           when (plist-get record :modified)
                           collect (plist-get record :name))))

(defun glassmacs-loss-test--recovered ()
  "Return how many documents were recovered with unsaved edits."
  (cl-count-if (lambda (buffer)
                 (string-suffix-p " (Recovered)" (buffer-name buffer)))
               (buffer-list)))

;;; C1: quitting

(ert-deftest glassmacs-quit-asks-about-scratch-and-remote-documents ()
  (glassmacs-loss-test--with
    (let ((remote (glassmacs-loss-test--document
                   "remote.R" "x" "/ssh:host:/home/me/remote.R"))
          (internal (glassmacs-loss-test--document "*internal*" "x")))
      (with-current-buffer (get-buffer-create "*scratch*")
        (set-buffer-modified-p t))
      (glassmacs-loss-test--answering 'discard
        (glassmacs-recovery--quit-reviewed)
        (should glassmacs-loss-test--quit)
        (should (equal (sort (copy-sequence glassmacs-loss-test--asked) #'string<)
                       '("*scratch*" "remote.R"))))
      ;; The stubbed quit returned, as a vetoed one does: edits are kept.
      (should (buffer-modified-p remote))
      (should (buffer-modified-p (get-buffer "*scratch*")))
      (should (buffer-modified-p internal)))))

(ert-deftest glassmacs-quit-cancel-on-remote-document-stays-open ()
  (glassmacs-loss-test--with
    (let ((remote (glassmacs-loss-test--document
                   "remote.R" "x" "/ssh:host:/home/me/remote.R")))
      (dolist (quit '(glassmacs-recovery--quit-reviewed
                      glassmacs-recovery--quit-preserving))
        (glassmacs-loss-test--answering 'cancel
          (should-not (funcall quit))
          (should-not glassmacs-loss-test--quit)))
      (should (buffer-modified-p remote)))))

(ert-deftest glassmacs-preserving-quit-asks-only-about-what-it-cannot-keep ()
  "Local edits are preserved without a question, `*scratch*' included.
A remote file is asked about by name, and its text is never copied."
  (glassmacs-loss-test--with
    (let ((glassmacs-preserve-open-buffers-on-quit t)
          (before (buffer-list)))
      (glassmacs-loss-test--document "notes" "local edit")
      (glassmacs-loss-test--document
       "saved.txt" "file edit"
       (expand-file-name "saved.txt" glassmacs-recovery-directory))
      (glassmacs-loss-test--document
       "remote.R" "remote secret" "/ssh:host:/home/me/remote.R")
      (with-current-buffer (get-buffer-create "*scratch*")
        (insert "scratch edit"))
      (glassmacs-loss-test--answering 'discard
        (glassmacs-recovery--quit-preserving)
        (should glassmacs-loss-test--quit)
        (should (equal glassmacs-loss-test--asked '("remote.R"))))
      (let ((names (mapcar (lambda (record) (plist-get record :name))
                           (plist-get (glassmacs-recovery--read-manifest)
                                      :buffers))))
        (should (member "notes" names))
        (should (member "saved.txt" names))
        (should (member "*scratch*" names))
        (should-not (member "remote.R" names)))
      (with-current-buffer "*scratch*" (erase-buffer))
      (glassmacs-loss-test--end-session before)
      ;; The recovered text must itself count as a document.
      (glassmacs-recovery-restore)
      (with-current-buffer "scratch (Recovered)"
        (should (string-match-p "scratch edit" (buffer-string)))
        (should (glassmacs-recovery--document-p))))))

(ert-deftest glassmacs-direct-quit-refuses-an-unpreservable-document ()
  (glassmacs-loss-test--with
    (glassmacs-loss-test--document
     "remote.R" "x" "/ssh:host:/home/me/remote.R")
    (dolist (glassmacs-preserve-open-buffers-on-quit '(nil t))
      (should-not (glassmacs-recovery--quit-safety-check)))))

(ert-deftest glassmacs-quit-asks-once-about-buffers-sharing-text ()
  "Polymode's hidden base buffer and its views are one document."
  (glassmacs-loss-test--with
    (let* ((base (glassmacs-loss-test--document " report.Rmd" "text"))
           (view (make-indirect-buffer base "report.Rmd[R]"))
           (other (make-indirect-buffer base "report.Rmd")))
      (with-current-buffer base
        (setq buffer-file-name (expand-file-name
                                "report.Rmd" glassmacs-recovery-directory)))
      (should (= 1 (length (glassmacs-recovery--unsaved-documents))))
      (should-not (memq base (glassmacs-recovery--unsaved-documents)))
      (should (equal (with-current-buffer view (glassmacs-recovery--id))
                     (with-current-buffer other (glassmacs-recovery--id))))
      ;; With no view left, the hidden document still counts.
      (let ((kill-buffer-query-functions nil))
        (kill-buffer view)
        (kill-buffer other))
      (should (equal (glassmacs-recovery--unsaved-documents) (list base))))))

;;; C2: narrowing

(ert-deftest glassmacs-recovery-snapshots-the-whole-narrowed-document ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list))
          (text "first\nsecond\nthird\n"))
      (with-current-buffer (glassmacs-loss-test--document "narrowed" text)
        (narrow-to-region 7 13)
        (glassmacs-recovery-preserve)
        ;; The user's view is left as it was.
        (should (equal (buffer-string) "second")))
      (glassmacs-loss-test--end-session before)
      (glassmacs-recovery-restore)
      (with-current-buffer "narrowed (Recovered)"
        (should (equal (buffer-string) text))))))

;;; C3: crash indexes

(ert-deftest glassmacs-recovery-new-session-keeps-a-crashed-sessions-list ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      ;; A session never offers its own index.
      (should-not (glassmacs-recovery--unclaimed-crash-indexes))
      (glassmacs-loss-test--end-session before)
      ;; The next session snapshots before the user has restored anything.
      (glassmacs-loss-test--document "newer" "other work")
      (should (glassmacs-recovery--periodic-snapshot))
      (should (equal (glassmacs-loss-test--crash-names) '("lost")))
      ;; It crashes as well: both sessions are offered, and both restored.
      (glassmacs-loss-test--end-session before)
      (should (equal (sort (glassmacs-loss-test--crash-names) #'string<)
                     '("lost" "newer")))
      (glassmacs-recovery-restore-crash)
      (should (= 2 (glassmacs-loss-test--recovered)))
      (with-current-buffer "lost (Recovered)"
        (should (equal (buffer-string) "unsaved work")))
      ;; Restored lists are retired, because this session now covers them.
      (should-not (glassmacs-recovery--unclaimed-crash-indexes))
      (glassmacs-loss-test--end-session before)
      (should (= 2 (length (glassmacs-loss-test--crash-names)))))))

(ert-deftest glassmacs-recovery-offers-an-older-versions-crash-index ()
  (glassmacs-loss-test--with
    (glassmacs-recovery--ensure-directory)
    (glassmacs-recovery--write-private
     (expand-file-name "old.text" glassmacs-recovery-directory) "old text")
    (glassmacs-recovery--write-index-transaction
     "crash.eldata"
     '((:id "old" :name "old" :modified t :snapshot "old.text")))
    (should (member "old.text" (glassmacs-recovery--protected-files)))
    (should (= 1 (glassmacs-recovery-restore-crash)))
    (should-not (file-exists-p (expand-file-name
                                "crash.eldata" glassmacs-recovery-directory)))))

(ert-deftest glassmacs-recovery-restore-keeps-a-list-it-could-not-protect ()
  "The old list stays if this session cannot snapshot what it restored."
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      (glassmacs-loss-test--end-session before)
      (cl-letf (((symbol-function 'glassmacs-recovery--periodic-snapshot)
                 #'ignore))
        (glassmacs-recovery-restore-crash)
        (should (= 1 (glassmacs-loss-test--recovered))))
      (should (equal (glassmacs-loss-test--crash-names) '("lost"))))))

(ert-deftest glassmacs-recovery-never-offers-a-running-sessions-index ()
  (glassmacs-loss-test--with
    (let* ((process (start-process "glassmacs-loss-owner" nil "sleep" "60"))
           (pid (process-id process))
           (start (glassmacs-recovery--process-start pid)))
      (set-process-query-on-exit-flag process nil)
      (unwind-protect
          (progn
            (should (glassmacs-recovery--owner-running-p
                     (list :pid pid :start start)))
            ;; The same process ID, reused by a later process.
            (when start
              (should-not (glassmacs-recovery--owner-running-p
                           (list :pid pid :start (- start 3600)))))
            (should-not (glassmacs-recovery--owner-running-p nil))
            (glassmacs-recovery--ensure-directory)
            (glassmacs-recovery--write-private
             (expand-file-name "crash-other.eldata" glassmacs-recovery-directory)
             (prin1-to-string
              (list :version 1 :buffers '((:id "b" :name "busy"))
                    :owner (list :pid pid :start start))))
            (should-not (glassmacs-recovery--unclaimed-crash-indexes)))
        (delete-process process)))))

(ert-deftest glassmacs-recovery-clean-exit-removes-only-its-own-index ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      ;; Ended by a signal: unsaved work remains, so the list does too.
      (glassmacs-recovery--end-session)
      (glassmacs-loss-test--end-session before)
      (should (equal (glassmacs-loss-test--crash-names) '("lost")))
      ;; A later session with nothing unsaved leaves no list of its own.
      (let ((buffer (glassmacs-loss-test--document "saved" "x")))
        (should (glassmacs-recovery--periodic-snapshot))
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (glassmacs-recovery--end-session)
        (glassmacs-loss-test--end-session before))
      (should (equal (glassmacs-loss-test--crash-names) '("lost"))))))

(ert-deftest glassmacs-recovery-startup-offers-both-lists ()
  "Restoring a preserved list must not hide a crashed session's list."
  (glassmacs-loss-test--with
    (let ((before (buffer-list))
          (questions nil))
      (glassmacs-loss-test--document "preserved" "one")
      (glassmacs-recovery-preserve)
      (glassmacs-loss-test--end-session before)
      (glassmacs-loss-test--document "crashed" "two")
      (should (glassmacs-recovery--periodic-snapshot))
      (glassmacs-loss-test--end-session before)
      (cl-letf (((symbol-function 'y-or-n-p)
                 (lambda (prompt) (push prompt questions) t)))
        (let ((noninteractive nil))
          (glassmacs-recovery--startup)
          (should (= 2 (length questions)))
          (should (get-buffer "preserved (Recovered)"))
          (should (get-buffer "crashed (Recovered)"))
          ;; Neither list is offered a second time.
          (glassmacs-recovery--startup)
          (should (= 2 (length questions))))))))

(ert-deftest glassmacs-recovery-interrupted-rename-only-repairs-known-states ()
  (glassmacs-loss-test--with
    (let ((marker (glassmacs-recovery--transaction-path))
          (index (glassmacs-recovery--manifest-path))
          (new '(:version 1 :buffers nil)))
      (dolist (state '(before after conflict))
        (glassmacs-recovery--write-private
         marker (prin1-to-string (list :version 1 :index "buffers.eldata"
                                      :old nil :new new)))
        (unless (eq state 'before)
          (glassmacs-recovery--write-private
           index (prin1-to-string (if (eq state 'after) new
                                    '(:version 1 :buffers ((:id "other")))))))
        (if (eq state 'conflict)
            (progn
              (should-error (glassmacs-recovery--with-writer #'ignore))
              (should (file-exists-p marker)))
          (glassmacs-recovery--with-writer #'ignore)
          (should-not (file-exists-p marker))
          (should (equal (glassmacs-recovery--read-index "buffers.eldata")
                         (and (eq state 'after) new))))))))

(ert-deftest glassmacs-recovery-partial-backup-retains-last-good-copy ()
  (glassmacs-loss-test--with
    (let* ((large (glassmacs-loss-test--document "large.csv" "old"))
           (small (glassmacs-loss-test--document "small.R" "a"))
           (glassmacs-recovery-max-buffer-bytes 8)
           warning)
      (should (glassmacs-recovery--periodic-snapshot))
      (with-current-buffer large (insert "123456789"))
      (with-current-buffer small (insert "b"))
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (_ text &rest _) (setq warning text))))
        (should-not (glassmacs-recovery--periodic-snapshot)))
      (should (string-match-p "large.csv" warning))
      (should-error (glassmacs-recovery-preserve))
      (dolist (pair (list (cons large "old") (cons small "ab")))
        (let* ((index (glassmacs-recovery--read-index (glassmacs-recovery--session-index)))
               (record (cl-find (glassmacs-recovery--known-id (car pair))
                                (plist-get index :buffers)
                                :key (lambda (r) (plist-get r :id)) :test #'equal)))
          (with-temp-buffer
            (insert-file-contents (expand-file-name (plist-get record :snapshot)
                                                    glassmacs-recovery-directory))
            (should (equal (buffer-string) (cdr pair)))))))))

(ert-deftest glassmacs-recovery-rotation-respects-preserved-versions ()
  (glassmacs-loss-test--with
    (let ((doc (glassmacs-loss-test--document "rotate.R" "a")))
      (glassmacs-recovery-preserve)
      (dotimes (_ 4)
        (should (glassmacs-recovery--periodic-snapshot))
        (with-current-buffer doc (insert "b")))
      (should (= 2 (length (directory-files glassmacs-recovery-directory nil "\\.text\\'"))))
      (should-not (glassmacs-recovery--reclaimable-files)))))

(ert-deftest glassmacs-recovery-ignores-original-coding-cookie ()
  (glassmacs-loss-test--with
    (let* ((text "# -*- coding: latin-1 -*-\ncafé")
           (doc (glassmacs-loss-test--document "accent.R" text)))
      (glassmacs-recovery-preserve)
      (with-current-buffer doc (set-buffer-modified-p nil))
      (kill-buffer doc)
      (glassmacs-recovery-restore)
      (with-current-buffer "accent.R (Recovered)"
        (should (equal (buffer-string) text))))))

(ert-deftest glassmacs-close-indirect-chunk-discards-the-document ()
  (glassmacs-loss-test--with
    (let* ((base (glassmacs-loss-test--document "report.Rmd" "edited"))
           (chunk (make-indirect-buffer base "report-chunk"))
           (calls 0))
      (switch-to-buffer chunk)
      (cl-letf (((symbol-function 'read-multiple-choice)
                 (lambda (&rest _) (cl-incf calls) '(?d))))
        (should (glassmacs--close-documents-in-windows (list (selected-window)))))
      (should (= calls 1))
      (should-not (buffer-live-p base))
      (should-not (buffer-live-p chunk)))))

(ert-deftest glassmacs-close-indirect-chunk-keeps-sibling-view ()
  (glassmacs-loss-test--with
    (let* ((base (glassmacs-loss-test--document "shared.Rmd" "edited"))
           (chunk (make-indirect-buffer base "shared-chunk")))
      (switch-to-buffer chunk)
      (set-window-buffer (split-window) base)
      (should (glassmacs--close-documents-in-windows (list (selected-window))))
      (should (buffer-modified-p base))
      (should (buffer-live-p chunk)))))

(ert-deftest glassmacs-customize-matches-before-and-after-mode-setup ()
  (with-temp-buffer
    (rename-buffer "*Customize Group: Glassmacs*" t)
    (should (glassmacs--preferences-buffer-p (buffer-name) nil))
    (rename-buffer "ordinary" t)
    (should-not (glassmacs--preferences-buffer-p (current-buffer) nil))
    (setq major-mode 'Custom-mode)
    (should (glassmacs--preferences-buffer-p (current-buffer) nil)))
  (should (memq #'glassmacs-buffer-placement--context-menu context-menu-functions)))

(ert-deftest glassmacs-shiny-unsaved-sibling-can-cancel-launch ()
  (glassmacs-loss-test--with
    (let* ((dir glassmacs-recovery-directory)
           (doc (glassmacs-loss-test--document "server.R" "edit"
                                               (expand-file-name "server.R" dir))))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
        (should-error (glassmacs-shiny--save-app-sources dir) :type 'user-error)
        (should (buffer-modified-p doc))))))

(ert-deftest glassmacs-recovery-stored-tab-record-reads-views ()
  (glassmacs-loss-test--with
    (let* ((doc (glassmacs-loss-test--document "hidden.R" "abc"))
           (id (with-current-buffer doc (glassmacs-recovery--id)))
           (state (list nil 'leaf
                        (list 'buffer (buffer-name doc) '(selected . t)
                              '(point . 3) '(start . 1)))))
      (should (equal (glassmacs-recovery--stored-tab-record state)
                     (cons t (list :buffers (list id) :selected id
                                   :views (list (list :id id :point 3 :start 1)))))))))

(ert-deftest glassmacs-recovery-discard-cleans-only-unreferenced-snapshots ()
  (glassmacs-loss-test--with
    (let* ((doc (glassmacs-loss-test--document "discard.R" "old"))
           (id (with-current-buffer doc (glassmacs-recovery--id))))
      (glassmacs-recovery-preserve)
      (with-current-buffer doc (insert "new"))
      (should (glassmacs-recovery--periodic-snapshot))
      (with-current-buffer doc (set-buffer-modified-p nil))
      (let ((glassmacs-recovery--discard-ids (list id)))
        (glassmacs-recovery--end-session))
      (should (= (length (directory-files glassmacs-recovery-directory nil "\\.text\\'")) 1))
      (should (glassmacs-recovery--read-index "buffers.eldata")))))

(ert-deftest glassmacs-recovery-write-lock-is-released-and-exclusive ()
  "A write leaves no lock, waits for no dead session, and never races one."
  (glassmacs-loss-test--with
    (glassmacs-loss-test--document "notes" "edit")
    (glassmacs-recovery--ensure-directory)
    (let ((lock (make-lock-file-name (glassmacs-recovery--transaction-path)))
          (warnings 0))
      (should (glassmacs-recovery--periodic-snapshot))
      (should-not (file-symlink-p lock))
      (should-error (glassmacs-recovery--with-writer (lambda () (error "Full disk"))))
      (should-not (file-symlink-p lock))
      ;; Another computer name: Emacs cannot check whether that session lives.
      (make-symbolic-link "me@other-host.1:1" lock)
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (&rest _) (cl-incf warnings))))
        (should-not (glassmacs-recovery--periodic-snapshot)))
      (should (= warnings 1))
      (should (file-symlink-p lock))
      (let ((glassmacs-recovery--stale-lock-seconds -1))
        (should (glassmacs-recovery--periodic-snapshot)))
      (should-not (file-symlink-p lock)))))

(ert-deftest glassmacs-recovery-startup-sets-an-unsettled-marker-aside ()
  "A marker that cannot be settled must not stop recovery for good."
  (glassmacs-loss-test--with
    (glassmacs-loss-test--document "notes" "edit")
    (glassmacs-recovery--ensure-directory)
    (let ((marker (glassmacs-recovery--transaction-path))
          (process (start-process "glassmacs-marker-owner" nil "sleep" "60")))
      (set-process-query-on-exit-flag process nil)
      (unwind-protect
          (cl-letf (((symbol-function 'display-warning) #'ignore))
            ;; A running session may still finish its own write.
            (glassmacs-recovery--write-private
             marker (prin1-to-string
                     (list :version 1 :index "buffers.eldata" :old nil
                           :new '(:version 1 :buffers nil)
                           :buffers nil
                           :owner (list :pid (process-id process)))))
            (let ((noninteractive nil)) (glassmacs-recovery--startup))
            (should (file-exists-p marker))
            (glassmacs-recovery--write-private marker "damaged")
            (should-not (glassmacs-recovery--periodic-snapshot))
            (let ((noninteractive nil)) (glassmacs-recovery--startup))
            (should-not (file-exists-p marker))
            (should (directory-files glassmacs-recovery-directory nil
                                     "\\`unsettled-"))
            (should (glassmacs-recovery--periodic-snapshot)))
        (delete-process process)))))

(ert-deftest glassmacs-recovery-warns-once-about-an-oversized-document ()
  (glassmacs-loss-test--with
    (glassmacs-loss-test--document "large.csv" "123456789")
    (let ((glassmacs-recovery-max-buffer-bytes 8)
          (glassmacs-recovery--reported-failures nil)
          (warnings 0))
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (&rest _) (cl-incf warnings))))
        (dotimes (_ 3) (glassmacs-recovery--periodic-snapshot))
        (should (= warnings 1))))))

(provide 'test-glassmacs-recovery-loss)
;;; test-glassmacs-recovery-loss.el ends here
