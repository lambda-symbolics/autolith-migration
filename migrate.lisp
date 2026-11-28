(defpackage #:autolith-migration
  (:use #:cl)
  (:export #:migrate))

(in-package #:autolith-migration)

(defun migration--configuration ()
  "Use the active application's roots or load the ordinary process configuration."
  (or (funcall autolith::*configuration-default-function*)
      (autolith::configuration-create :defer-provider-validation-p t)))

(defun migration--canonical-identifier-p (identifier)
  "Return true when IDENTIFIER is a canonical conversation storage ID."
  (handler-case
      (string= identifier (autolith::conversation-identifier-normalize identifier))
    (autolith::conversation-identifier-error () nil)))

(defun migration--settings (conversation)
  "Return the saved model settings accepted by the world store."
  (loop for (key value) on (list :model (autolith::conversation-model conversation)
                                :model-provider (autolith::conversation-model-provider conversation)
                                :reasoning-effort (autolith::conversation-reasoning-effort conversation))
        by #'cddr
        when (and value (autolith::world--portable-value-p value))
          append (list key value)))
(defun migration--read (identity)
  "Return a migration entry for IDENTITY without repairing its history."
  (let ((identifier (pathname-name identity)))
    (flet ((result (status &rest fields)
             (list* :id identifier :status status fields)))
      (handler-case
          (cond
            ((not (autolith::conversation-storage-active-pathname identity))
             (result ':no-history))
            ((not (migration--canonical-identifier-p identifier))
             (result ':unsupported-id))
            ((not (autolith::conversation-peek-header identity))
             (result ':unreadable))
            ((not (autolith::conversation--pathname-non-empty-p identity))
             (result ':no-history))
            (t
             (let* ((conversation (autolith::conversation-load-snapshot identity))
                    (directory (autolith::conversation-origin-directory conversation))
                    (parent (autolith::conversation-parent-identifier conversation)))
               (cond
                 ((autolith::conversation-inbox-p conversation)
                  (result ':inbox))
                 ((autolith::conversation-incomplete-tail-p conversation)
                  (result ':incomplete-history))
                 ((not (and directory (plusp (length directory))
                            (uiop:absolute-pathname-p (autolith::platform-pathname directory))))
                  (result ':missing-workspace))
                 (t
                  (let ((title (autolith::conversation-title conversation)))
                    (result ':candidate :parent parent
                            :workspace (autolith::world-workspace-name directory)
                            :title (and (autolith::world--name-p title) title)
                            :name (autolith::conversation-agent-name conversation)
                            :settings (migration--settings conversation)
                            :created-at (autolith::conversation-created-at conversation))))))))
        (error (cause)
          (result ':unreadable :condition (type-of cause)))))))

(defun migration--register (configuration entry)
  "Register ENTRY by its exact ID and saved metadata."
  (autolith::world-channel-register
   configuration (getf entry :id)
   :workspace (getf entry :workspace)
   :parent (getf entry :parent)
   :title (getf entry :title)
   :name (getf entry :name)
   :settings (getf entry :settings)
   :now (getf entry :created-at)))

(defun migration--existing-status (world identifier)
  "Return the reason to skip IDENTIFIER, or NIL when the ID is available."
  (when world
    (cond
      ((autolith::world-channel-find world identifier) ':already-registered)
      ((gethash identifier (autolith::world--deleted-channel-table world)) ':deleted)
      ((autolith::world-participant-find world identifier) ':participant-collision))))

(defun migration--agent-channel-p (world identifier)
  "Return true when IDENTIFIER names a channel with a resident agent."
  (and world
       (autolith::world-channel-find world identifier)
       (find ':agent (autolith::world-channel-residents world identifier)
             :key #'autolith::participant-kind)
       t))

(defun migrate (&key configuration apply)
  "Preview or register saved conversations missing from the Autolith world.

Return one status plist per candidate storage identity. With APPLY, publish
channels and their agents in parent-first order through the current world
store. Existing entries and deleted IDs are skipped."
  (check-type apply boolean)
  (unless (string= autolith::*autolith-version* "0.72.0")
    (error "This script uses the world store API of Autolith 0.72.0, not ~A."
           autolith::*autolith-version*))
  (let* ((configuration (or configuration (migration--configuration)))
         (world-path (autolith::configuration-world-path configuration))
         (world (when (probe-file world-path)
                  (autolith::world-load configuration)))
         (identities (sort (autolith::conversation-storage-identities
                            (autolith::configuration-conversation-root configuration))
                           #'string< :key #'pathname-name))
         (entries (make-hash-table :test #'equal))
         (ordered nil))
    (dolist (identity identities)
      (let* ((identifier (pathname-name identity))
             (status (migration--existing-status world identifier))
             (entry (if status
                        (list :id identifier :status status)
                        (migration--read identity))))
        (setf (gethash identifier entries) entry)
        (push entry ordered)))
    (setf ordered (nreverse ordered))
    (labels ((visit (entry)
               (when (eq (getf entry :status) ':candidate)
                 (setf (getf entry :status) ':visiting)
                 (let* ((parent (getf entry :parent))
                        (parent-entry (and parent (gethash parent entries))))
                   (setf (getf entry :status)
                         (cond
                           ((or (null parent)
                                (migration--agent-channel-p world parent)
                                (and parent-entry
                                     (member (visit parent-entry) '(:would-register :registered))))
                            (if apply
                                (let* ((current (autolith::world-load configuration))
                                       (status (migration--existing-status current (getf entry :id))))
                                  (cond
                                    (status status)
                                    ((and parent (not (migration--agent-channel-p current parent)))
                                     ':unresolved-parent)
                                    (t
                                     (migration--register configuration entry)
                                     ':registered)))
                                ':would-register))
                           (t ':unresolved-parent)))))
               (getf entry :status)))
      (dolist (entry ordered)
        (visit entry)))
    (loop for entry in ordered
          collect (loop for (key value) on entry by #'cddr
                        when (member key '(:id :status :workspace :parent :condition))
                          append (list key value)))))
