;;; agent-workspace-remote-trust.el --- The machines you trust, each for a project  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace-remote

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; A project's committed crew.json names machines, and whoever changes it
;; could send your files, and your commands, to another one.  So a machine is
;; used for a project only once you said yes to its entry there, and you're
;; asked again when anything in that entry changes.
;;
;; What you trust is in a file of its own, by the project's main checkout
;; (its worktrees share it), the machine's name, and a hash of its entry.
;;
;; You're asked in the crew's Activity panel, the job waiting for your
;; answer; with no crew open, by M-x agent-workspace-remote-trust.  No shell
;; command trusts one: an agent could run it.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-machines)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-crews "agent-workspace-core")
(declare-function agent-workspace-project "agent-workspace-core")
(declare-function agent-workspace-question "agent-workspace-coordinator-questions")
(declare-function agent-workspace-question-open "agent-workspace-coordinator-questions")

(defvar agent-workspace-remote--trust-file
  (locate-user-emacs-file "agent-workspace-remote/trusted.eld")
  "Where the machines you trust are kept: (PROJECT NAME HASH) each.")

;; ====== WHAT YOU TRUST ======

(defun agent-workspace-remote--hash (machine)
  "A hash of MACHINE's whole entry: another once anything in it changes."
  (secure-hash 'sha256 (json-serialize
                        (vconcat (list (plist-get machine :host)
                                       (vconcat (plist-get machine :labels))
                                       (or (plist-get machine :max-jobs) :null)
                                       (or (plist-get machine :timeout-minutes) :null))
                                 ;; Only when it's set: those trusted before there
                                 ;; was one aren't asked about again.
                                 (when-let* ((agents (plist-get machine :max-agents)))
                                   (list agents))))))

(defun agent-workspace-remote--trusted ()
  "What you trust, as `agent-workspace-remote--trust-file' has it."
  (when (file-exists-p agent-workspace-remote--trust-file)
    (let ((entries (condition-case nil
                       (with-temp-buffer
                         (insert-file-contents agent-workspace-remote--trust-file)
                         (read (current-buffer)))
                     ((end-of-file invalid-read-syntax) 'wrong))))
      (unless (and (listp entries) (seq-every-p #'proper-list-p entries))
        (user-error "%s isn't what was written there: delete it, and you're asked about each machine again"
                    (abbreviate-file-name agent-workspace-remote--trust-file)))
      entries)))

(defun agent-workspace-remote--trusted-p (project machine)
  "Non-nil if you trust MACHINE, its entry as it is now, for PROJECT."
  (and (member (list project (plist-get machine :name) (agent-workspace-remote--hash machine))
               (agent-workspace-remote--trusted))
       t))

(defun agent-workspace-remote--trust-before-p (project machine)
  "Non-nil if you trusted PROJECT's MACHINE with this entry or another."
  (seq-some (lambda (entry) (equal (seq-take entry 2) (list project (plist-get machine :name))))
            (agent-workspace-remote--trusted)))

(defun agent-workspace-remote--trust (project machine)
  "Trust MACHINE, its entry as it is, for PROJECT.
In place of the entry it had."
  (let ((entries (seq-remove (lambda (entry) (equal (seq-take entry 2) (list project (plist-get machine :name))))
                             (agent-workspace-remote--trusted)))
        (coding-system-for-write 'utf-8-unix)
        (print-length nil)
        (print-level nil))
    (make-directory (file-name-directory agent-workspace-remote--trust-file) t)
    (with-temp-file agent-workspace-remote--trust-file
      (insert ";; Agent workspace remote: the machines you trust, each for a project:\n"
              ";; (PROJECT NAME HASH), the hash its entry's in the project's crew.json.\n")
      ;; A line each: one is yours to delete.
      (insert "(" (mapconcat #'prin1-to-string
                             (append entries (list (list project (plist-get machine :name)
                                                         (agent-workspace-remote--hash machine))))
                             "\n ")
              ")\n"))))

(defun agent-workspace-remote--trust-text (project machine)
  "What you're asked of MACHINE for PROJECT, its entry shown."
  (format "Trust the remote machine %s (%s) for %s?%s Jobs and agents send it the project's files, and those of the \
other repositories that its roles name, and run commands there."
          (plist-get machine :name) (agent-workspace-remote--machine-text machine)
          (file-name-nondirectory (directory-file-name project))
          (if (agent-workspace-remote--trust-before-p project machine)
              " Its entry in crew.json changed since you did." "")))

;; ====== ASKED IN EMACS ======

(defun agent-workspace-remote-trust (project name)
  "Trust the machine NAME of PROJECT's crew.json, once you say yes.
Interactively, one of the current project's that you don't trust yet, or
whose entry changed since.  Jobs and agents of PROJECT, its main checkout,
and of its worktrees may then run there:

  agent-workspace-remote run --on heavy -- make test"
  (interactive
   (progn
     (require 'agent-workspace-parts)
     (let* ((project (or (agent-workspace-project) (user-error "No git repository here")))
            (read (agent-workspace-remote--machines project))
            (new (seq-remove (lambda (machine) (agent-workspace-remote--trusted-p project machine)) (car read))))
       (unless new
         (user-error "%s%s"
                     (if (car read) "You trust each machine of this project"
                       "This project lists no machine: settings.remote.machines in its .agent-workspace/crew.json")
                     (mapconcat (lambda (problem) (concat "\n" problem)) (cdr read) "")))
       (list project
             (completing-read "Trust the machine: " (mapcar (lambda (machine) (plist-get machine :name)) new)
                              nil t nil nil (plist-get (car new) :name))))))
  (require 'agent-workspace-parts)
  (let ((machine (or (seq-find (lambda (machine) (equal (plist-get machine :name) name))
                               (car (agent-workspace-remote--machines project)))
                     (user-error "%s lists no machine %s" (abbreviate-file-name project) name))))
    (unless (yes-or-no-p (concat (agent-workspace-remote--trust-text project machine) " "))
      (user-error "%s isn't trusted" name))
    (agent-workspace-remote--trust project machine)
    (message "%s is trusted for %s" name (abbreviate-file-name project))))

;; ====== ASKED IN THE CREW'S ACTIVITY PANEL ======

(defconst agent-workspace-remote--trust-yes "Trust it" "The answer that trusts a machine.")

(defvar agent-workspace-remote--asked nil
  "The questions open about a machine, a plist each.
Its :id (the question's), :project, :name and :hash (the machine's), and
:waiting, (DIR . THEN) for each job that waits: see
`agent-workspace-remote--trust-ask'.")

(defun agent-workspace-remote--trust-ask (project machine dir then)
  "Ask you in PROJECT's crew's Activity panel whether you trust MACHINE.
THEN is called with nil once you do, else with why not, a string.  DIR:
the folder of the job that waits, gone when it's stopped.  Jobs that need
the same answer share a question."
  (let* ((name (plist-get machine :name))
         (hash (agent-workspace-remote--hash machine))
         (asked (seq-find (lambda (asked)
                            (and (equal (plist-get asked :project) project)
                                 (equal (plist-get asked :name) name)
                                 (equal (plist-get asked :hash) hash)
                                 (agent-workspace-question (plist-get asked :id))))
                          agent-workspace-remote--asked)))
    (unless asked
      (setq asked (list :id nil :project project :name name :hash hash :waiting nil))
      (add-hook 'agent-workspace-question-functions #'agent-workspace-remote--question-h)
      (plist-put asked :id
                 (plist-get
                  (agent-workspace-question-open
                   project (agent-workspace-remote--trust-text project machine)
                   (list (list :label agent-workspace-remote--trust-yes
                               :help "Jobs and agents of this project may run there, until its entry changes"
                               :do (lambda (done)
                                     (agent-workspace-remote--trust project machine)
                                     (funcall done nil)))
                         (list :label "Refuse" :help "What waits for it fails; the next one asks again"
                               :do (lambda (done) (funcall done nil))))
                   :short "a new machine"
                   :stands (lambda (_issue) (agent-workspace-remote--asked-stands-p asked)))
                  :id))
      (push asked agent-workspace-remote--asked))
    (plist-put asked :waiting (cons (cons dir then) (plist-get asked :waiting)))))

(defun agent-workspace-remote--asked-stands-p (asked)
  "Non-nil if ASKED's answer is still needed.
A job waits for it, and the machine's entry is the one it shows."
  (and (seq-some (lambda (waiting) (file-directory-p (car waiting))) (plist-get asked :waiting))
       (seq-some (lambda (machine)
                   (and (equal (plist-get machine :name) (plist-get asked :name))
                        (equal (agent-workspace-remote--hash machine) (plist-get asked :hash))))
                 (car (agent-workspace-remote--machines (plist-get asked :project))))))

(defun agent-workspace-remote--question-h (question what)
  "QUESTION, a crew's, opened or closed (WHAT): the jobs that wait told.
In `agent-workspace-question-functions'."
  (when-let* (((eq what 'closed))
              (asked (seq-find (lambda (asked) (equal (plist-get asked :id) (plist-get question :id)))
                               agent-workspace-remote--asked)))
    (setq agent-workspace-remote--asked (delq asked agent-workspace-remote--asked))
    (let ((why (cond ((equal (plist-get question :answered) agent-workspace-remote--trust-yes) nil)
                     ((plist-get question :answered)
                      (format "the user refused the machine %s" (plist-get asked :name)))
                     (t (format "the question whether %s is trusted closed without an answer"
                                (plist-get asked :name))))))
      (dolist (waiting (reverse (plist-get asked :waiting)))
        (funcall (cdr waiting) why)))))

(defun agent-workspace-remote-waits-p (dir)
  "Non-nil if the job whose folder is DIR still waits for your answer.
Asked by bin/agent-workspace-remote as it waits: its crew closed, or Emacs
started again, nobody would answer."
  (seq-some (lambda (asked)
              (and (assoc dir (plist-get asked :waiting))
                   (agent-workspace-question (plist-get asked :id))
                   (member (plist-get asked :project) (agent-workspace-crews))
                   t))
            agent-workspace-remote--asked))

(provide 'agent-workspace-remote-trust)

;;; agent-workspace-remote-trust.el ends here
