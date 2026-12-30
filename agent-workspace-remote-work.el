;;; agent-workspace-remote-work.el --- An agent's work that's still on a machine  -*- lexical-binding: t; -*-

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

;; A turn that's cut off, its connection lost for good, Emacs killed or the
;; computer switched off, leaves its work on the machine.  Which side has the
;; files of a worktree is noted in its git folder by each sync
;; (bin/agent-workspace-remote, names_here) and as a turn begins
;; (agent-workspace-remote-turns.el), so it's known here after Emacs starts
;; again, with no machine asked:
;;
;; - the agent goes home saying why, and that its work may be left;
;; - its worktree stays as it is until that's back, and forgetting the agent
;;   asks first (`agent-workspace-work-elsewhere-functions');
;; - its next session starts once the work is back, and not before
;;   (agent-workspace-remote-agents.el);
;; - you bring it back, or give it up, without starting the agent.
;;
;; "May be": the machine has the files from the start of a turn on, whether the
;; agent changed one or not.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'agent-workspace)
(require 'agent-workspace-remote)
(require 'agent-workspace-remote-flows)
(require 'agent-workspace-remote-readings)
(require 'agent-workspace-remote-turns)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-agent-name "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-project "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-repositories "agent-workspace-worktree-repositories")
(declare-function agent-workspace-agent-state "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agent-worktree "agent-workspace-core" (agent) t)
(declare-function agent-workspace-agents "agent-workspace-core")
(declare-function agent-workspace-buffer-agent "agent-workspace-core")
(declare-function agent-workspace-live-p "agent-workspace-core")
(declare-function agent-workspace-repositories-directory "agent-workspace-worktree-repositories")
(declare-function agent-workspace-room-post "agent-workspace-room")

;; ====== IS THERE ANY ======

(defun agent-workspace-remote--noted (notes name)
  "The first line of the file NAME in the folder NOTES, or nil if it isn't there."
  (condition-case nil
      (with-temp-buffer
        (insert-file-contents (expand-file-name name notes))
        (buffer-substring (point-min) (line-end-position)))
    ;; Not looked for first: a sync that runs may remove it in between.
    (file-missing nil)))

(defun agent-workspace-remote--others (agent)
  "The folder of AGENT's worktrees of other repositories, there or not.
\"/home/me/demo/.agent-shell/repositories/ada\"."
  (directory-file-name (agent-workspace-repositories-directory (agent-workspace-agent-project agent)
                                                               (agent-workspace-agent-name agent))))

(defun agent-workspace-remote--work-left (agent)
  "The machine that may have work of AGENT that isn't back here, or nil: none.
Of its own worktree, or of one of another repository."
  (seq-some #'agent-workspace-remote--work-left-in
            (delq nil (cons (agent-workspace-agent-worktree agent)
                            (mapcar (lambda (repository) (plist-get repository :worktree))
                                    (agent-workspace-agent-repositories agent))))))

(defun agent-workspace-remote--work-left-in (worktree)
  "The machine that may have work of WORKTREE that isn't back here, or nil: none.
Read from what's noted here; no machine is asked."
  (when-let* ((notes (agent-workspace-remote-turns--notes worktree))
              ((file-directory-p notes)))
    ;; `half': work in what a send that was cut off left there.
    (or (agent-workspace-remote--noted notes "half")
        (agent-workspace-remote--work-left-noted notes))))

(defun agent-workspace-remote--work-left-noted (notes)
  "The machine that has the files, by the last sync that ended, or nil: none.
NOTES: the folder with what's noted of their worktree.  A sync that ends
meanwhile replaces it: it's read again then, for one sync's notes, whole."
  (let ((again t) machine)
    (while again
      (let* ((last (agent-workspace-remote--last-noted notes))
             (folder (and last (agent-workspace-remote--folder-number notes last))))
        (setq machine (and last (agent-workspace-remote--work-left-by notes last))
              again (and last (not (and folder (equal folder (agent-workspace-remote--folder-number notes last))))))))
    machine))

(defun agent-workspace-remote--last-noted (notes)
  "The folder in NOTES of the last sync that ended, \"now/\", or nil: none did.
\"next/\" for a sync that is, or was cut off, between note_sync's last steps."
  (seq-find (lambda (name) (file-exists-p (expand-file-name (concat name "whole") notes)))
            ;; `now' again: `next' became it since the first look.
            '("now/" "next/" "now/")))

(defun agent-workspace-remote--folder-number (notes name)
  "What tells the folder NAME in NOTES from another put in its place, or nil."
  (when-let* ((attributes (file-attributes (directory-file-name (expand-file-name name notes)))))
    (file-attribute-file-identifier attributes)))

(defun agent-workspace-remote--work-left-by (notes last)
  "The machine that has the files by LAST, a folder in NOTES, or nil: none."
  (when-let* ((machine (agent-workspace-remote--noted notes (concat last "machine"))))
    (when (or
           ;; A bring that was cut off as it put the files here.
           (file-exists-p (expand-file-name "coming" notes))
           (not (or (equal (agent-workspace-remote--noted notes (concat last "owner")) "here")
                    ;; Its session started, and had no turn yet.
                    (file-exists-p (expand-file-name (concat last "unused") notes)))))
      machine)))

(defun agent-workspace-remote--work-elsewhere (agent)
  "Where work of AGENT may still be, in words, or nil.
In `agent-workspace-work-elsewhere-functions'."
  (when-let* ((machine (agent-workspace-remote--work-left agent)))
    (format "its last work may still be on %s" machine)))

(defun agent-workspace-remote--repository-elsewhere (_agent worktree)
  "Where work of WORKTREE, an agent's of another repository, may be, or nil.
In `agent-workspace-repository-elsewhere-functions'."
  (when-let* ((machine (agent-workspace-remote--work-left-in worktree)))
    (format "its last work may still be on %s" machine)))

(defun agent-workspace-remote--ended (agent)
  "Why AGENT's program on its machine ended by itself, in words, or nil.
As its command said it (note_end in bin/agent-workspace-remote), and whether
its work may be left there."
  (let* ((worktree (agent-workspace-agent-worktree agent))
         (notes (and worktree (agent-workspace-remote-turns--notes worktree)))
         (why (and notes (agent-workspace-remote--noted notes "ended")))
         (machine (agent-workspace-remote--work-left agent)))
    (cond ((and why machine)
           (format "%s; its last work may still be there, and comes back as it starts again" why))
          (machine (format "its last work may still be on %s, and comes back as it starts again" machine))
          (t why))))

(defun agent-workspace-remote--not-started (agent why)
  "WHY AGENT's place couldn't be prepared, and its work left there, if any."
  (if-let* ((machine (agent-workspace-remote--work-left agent)))
      (format "its last work may still be on %s, and couldn't be brought back:\n%s\n%s" machine why
              "It starts once that work is back: try again.  To start it without that work, give it up first: \
M-x agent-workspace-remote-give-up")
    why))

;; ====== BROUGHT BACK, OR GIVEN UP ======

(defun agent-workspace-remote--read-left (prompt)
  "An agent of this project's crew with work left on a machine, read with PROMPT.
The one whose buffer this is first."
  (let* ((agents (or (seq-filter #'agent-workspace-remote--work-left (agent-workspace-agents))
                     (user-error "No agent of this crew has work left on a machine")))
         (own (agent-workspace-buffer-agent))
         (names (mapcar #'agent-workspace-agent-name agents))
         (name (completing-read prompt names nil t nil nil
                                (if (memq own agents) (agent-workspace-agent-name own) (car names)))))
    (seq-find (lambda (agent) (equal (agent-workspace-agent-name agent) name)) agents)))

(defun agent-workspace-remote--left-there (agent)
  "The machine with work left of AGENT, which doesn't run; else a user error."
  (let ((name (agent-workspace-agent-name agent)))
    (when (or (agent-workspace-live-p agent) (eq (agent-workspace-agent-state agent) 'waking))
      (user-error "%s runs: its work comes back as its turn ends" name))
    (or (agent-workspace-remote--work-left agent)
        (user-error "%s has no work left on a machine" name))))

(defun agent-workspace-remote--work-call (agent operation then)
  "Run OPERATION, a list, for AGENT's worktrees in the background.
Then call THEN with its status and what it said."
  (let ((project (agent-workspace-agent-project agent)))
    (agent-workspace-remote--call
     project
     (append (list "env" (agent-workspace-remote--flow-server) agent-workspace-remote--program)
             operation
             (list "--folder" (directory-file-name (agent-workspace-agent-worktree agent))
                   "--project" (directory-file-name project)
                   "--others" (agent-workspace-remote--others agent)))
     (lambda (status _out err)
       (funcall then status (replace-regexp-in-string "^agent-workspace-remote: " "" (string-trim err)))))))

(defun agent-workspace-remote--work-say (agent text)
  "Say TEXT of AGENT, in its crew's Activity panel and the echo area."
  (let ((name (agent-workspace-agent-name agent)))
    (agent-workspace-room-post (agent-workspace-agent-project agent) :kind 'note :agent name :text text)
    (message "%s: %s" name text)))

(defun agent-workspace-remote-bring-back (agent)
  "Bring back AGENT's last work, left on its machine, without starting AGENT.
Its commits and uncommitted changes, into its worktrees here.  Nothing is
overwritten: when both sides changed, it says which files.  In the
background; how it went is said in the Activity panel."
  (interactive (list (agent-workspace-remote--read-left "Bring back the work of: ")))
  (let ((machine (agent-workspace-remote--left-there agent)))
    (message "Bringing back the work of %s from %s..." (agent-workspace-agent-name agent) machine)
    (agent-workspace-remote--work-call
     agent '("bring" "--agent")
     (lambda (status said)
       (agent-workspace-remote--work-say
        agent (if (eql status 0)
                  (concat (format "its work is back from %s" machine) (unless (string-empty-p said) (concat "\n" said)))
                (format "its work couldn't be brought back from %s:\n%s" machine said)))))))

(defun agent-workspace-remote-give-up (agent)
  "Give up AGENT's last work, left on its machine, once you confirm it.
The files here are the ones that count from now on, and AGENT starts on
them.  The machine needn't be reached.  Until AGENT is sent there again, what
it did is still in its worktrees there."
  (interactive (list (agent-workspace-remote--read-left "Give up the work of: ")))
  (let ((machine (agent-workspace-remote--left-there agent))
        (name (agent-workspace-agent-name agent)))
    (unless (yes-or-no-p (format "Give up what %s did on %s since its files were last here, commits too? " name machine))
      (user-error "Not given up: it's still on %s" machine))
    ;; It may have been started while you were asked.
    (agent-workspace-remote--left-there agent)
    (agent-workspace-remote--work-call
     agent '("give-up")
     (lambda (status said)
       (agent-workspace-remote--work-say
        agent (if (eql status 0) said (format "its work on %s couldn't be given up:\n%s" machine said)))))))

(provide 'agent-workspace-remote-work)

;;; agent-workspace-remote-work.el ends here
