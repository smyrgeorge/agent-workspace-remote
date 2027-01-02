;;; agent-workspace-remote-machines.el --- A project's machines, as its crew.json lists them  -*- lexical-binding: t; -*-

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

;; The machines a project lists in its crew.json, checked:
;;
;;   "settings": {
;;     "remote": {
;;       "machines": {
;;         "buildbox": {"host": "buildbox", "labels": ["linux", "heavy"],
;;                      "max_jobs": 1, "max_agents": 2, "timeout_minutes": 30}
;;       },
;;       "needs": ["emacs", "make", "git"],
;;       "send": [".deps"]
;;     }
;;   }
;;
;; An entry that's wrong is said, and isn't a machine.  Names, hosts and
;; labels are of a few characters only: they're shown to you in a question,
;; and read by a shell script.  So are the commands of `needs', those the
;; project's jobs call on a machine.  `send' has the paths a job needs that
;; git ignores.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'agent-workspace-remote)

;; Agent workspace's, loaded with its parts (agent-workspace-remote-request.el).
(declare-function agent-workspace-crew-read "agent-workspace-saved")

(defconst agent-workspace-remote--machine-keys '(:host :labels :max_jobs :max_agents :timeout_minutes)
  "The keys of a machine's entry in crew.json.")

(defun agent-workspace-remote--name-p (value)
  "Non-nil if VALUE can be a machine's name, or a label: \"buildbox\"."
  (let ((case-fold-search nil))
    (and (stringp value) (string-match-p "\\`[A-Za-z0-9][A-Za-z0-9._-]*\\'" value))))

(defun agent-workspace-remote--host-p (value)
  "Non-nil if VALUE can be a host, as `ssh' takes one: \"buildbox\".
Not what ssh or rsync would read more in: an option, a path, a URL."
  (let ((case-fold-search nil))
    (and (stringp value) (string-match-p "\\`[A-Za-z0-9._@][A-Za-z0-9._@-]*\\'" value))))

(defun agent-workspace-remote--object-p (value)
  "Non-nil if VALUE, JSON as a plist, is an object; {} is nil."
  (or (null value) (and (consp value) (keywordp (car value)))))

(defun agent-workspace-remote--entry-problem (name entry)
  "What's wrong in ENTRY, crew.json's of the machine NAME, or nil.
ENTRY as JSON has it: (:host \"buildbox\" :labels [\"heavy\"])."
  (cond
   ((not (agent-workspace-remote--name-p name))
    "its name has more than letters, digits, \".\", \"_\" and \"-\"")
   ((not (agent-workspace-remote--object-p entry)) "it isn't an object, {\"host\": ...}")
   ((when-let* ((key (cl-loop for (key) on entry by #'cddr
                              unless (memq key agent-workspace-remote--machine-keys) return key)))
      (format "it has an unknown key, %S (known: %s)" (substring (symbol-name key) 1)
              (mapconcat (lambda (known) (substring (symbol-name known) 1))
                         agent-workspace-remote--machine-keys ", "))))
   ((not (plist-member entry :host)) "it has no host")
   ((not (agent-workspace-remote--host-p (plist-get entry :host)))
    "its host isn't a name ssh knows, of letters, digits, \".\", \"_\", \"-\" and \"@\"")
   ((not (vectorp (or (plist-get entry :labels) []))) "its labels aren't a list, [\"heavy\"]")
   ((not (seq-every-p #'agent-workspace-remote--name-p (plist-get entry :labels)))
    "a label of it isn't a string of letters, digits, \".\", \"_\" and \"-\"")
   ((cl-loop for key in '(:max_jobs :max_agents :timeout_minutes)
             for value = (plist-get entry key)
             when (and (plist-member entry key) (not (and (integerp value) (> value 0))))
             return (format "its %s isn't a whole number above 0" (substring (symbol-name key) 1))))))

(defun agent-workspace-remote--machines-read (entries)
  "The machines of ENTRIES, crew.json's `machines' as JSON has it.
\(MACHINES . PROBLEMS): each machine a plist, in ENTRIES' order, its :name,
:host, :labels (a list), :max-jobs, :max-agents and :timeout-minutes (nil:
not said); each problem a string, naming the entry that's wrong and left out."
  (if (not (agent-workspace-remote--object-p entries))
      (list nil "crew.json: the remote machines aren't an object, {\"buildbox\": {\"host\": ...}}: none is used")
    (let (machines problems)
      (cl-loop
       for (key entry) on entries by #'cddr
       for name = (substring (symbol-name key) 1)
       for problem = (or (agent-workspace-remote--entry-problem name entry)
                         (and (seq-find (lambda (machine) (equal (plist-get machine :name) name)) machines)
                              "it's listed twice: only the first is"))
       do (if problem
              (push (format "crew.json: the remote machine %S isn't used: %s" name problem) problems)
            (push (list :name name
                        :host (plist-get entry :host)
                        :labels (append (plist-get entry :labels) nil)
                        :max-jobs (plist-get entry :max_jobs)
                        :max-agents (plist-get entry :max_agents)
                        :timeout-minutes (plist-get entry :timeout_minutes))
                  machines)))
      (cons (nreverse machines) (nreverse problems)))))

(defun agent-workspace-remote--setting (project key)
  "PROJECT's KEY of `remote' in crew.json, as JSON has it: `:machines'.
\((VALUE) . PROBLEMS), or (nil . PROBLEMS) when it says nothing of KEY.
Its own crew.json's, in .agent-shell/, takes the place of the committed
one's.  Both are read each time, not as its crew last read them: a machine
changed by hand, or by a pull, is one to ask about at once."
  (let* ((read (agent-workspace-crew-read project t))
         (remote (seq-find (lambda (settings) (plist-member settings key))
                           (mapcar (lambda (file) (plist-get (plist-get (car read) file) :remote))
                                   '(:settings :project-settings)))))
    (cons (and remote (list (plist-get remote key))) (cdr read))))

(defun agent-workspace-remote--machines (project)
  "The machines of PROJECT, its main checkout, as its crew.json lists them.
As `agent-workspace-remote--machines-read' gives them."
  (pcase (agent-workspace-remote--setting project :machines)
    (`((,machines) . ,_) (agent-workspace-remote--machines-read machines))
    ;; No list: perhaps as a file isn't JSON.
    (`(nil . ,problems) (cons nil problems))))

(defun agent-workspace-remote--command-p (value)
  "Non-nil if VALUE can be a command's name: \"g++\"."
  (let ((case-fold-search nil))
    (and (stringp value) (string-match-p "\\`[A-Za-z0-9_][A-Za-z0-9._+-]*\\'" value))))

(defun agent-workspace-remote--strings (project key predicate wrong)
  "PROJECT's KEY of `remote' in crew.json, a list of strings; nil without it.
A user error, WRONG, if it isn't a list or PREDICATE is nil for one."
  (when-let* ((setting (car (agent-workspace-remote--setting project key)))
              (strings (or (car setting) :none)))
    (unless (and (vectorp strings) (seq-every-p predicate strings))
      (user-error "%s" wrong))
    (append strings nil)))

(defun agent-workspace-remote--needs (project)
  "The commands PROJECT's jobs need on a machine: (\"emacs\" \"make\").
Its crew.json's `needs'; a user error if that's wrong, as a check without
them would find nothing missing."
  (agent-workspace-remote--strings
   project :needs #'agent-workspace-remote--command-p
   "crew.json: the remote needs aren't a list of commands' names, [\"make\", \"git\"]"))

(defun agent-workspace-remote--path-p (value)
  "Non-nil if VALUE can be a path to send, on a line of its own: \".deps\".
That it's one in the folder sent is for the command to see."
  (and (stringp value) (string-match-p "\\`[^\0\n]+\\'" value)))

(defun agent-workspace-remote--send (project)
  "The ignored paths PROJECT's jobs need in their copy: (\".deps\").
Its crew.json's `send'; a user error if that's wrong, as a job without them
would fail, or pass, for no reason of its own."
  (agent-workspace-remote--strings
   project :send #'agent-workspace-remote--path-p
   "crew.json: the remote send isn't a list of paths, [\".deps\"]"))

(defun agent-workspace-remote--max-jobs (machine &optional limit)
  "How many jobs MACHINE takes at once: its `max_jobs', or 1.
Some test suites time what they run, and miss beside another.
LIMIT, the machine's own, which its admin set (nil: none): no more than
that, and as many without a `max_jobs'."
  (let ((most (plist-get machine :max-jobs)))
    (if (and most limit) (min most limit) (or most limit 1))))

(defun agent-workspace-remote--labelled (machines label)
  "Those of MACHINES with LABEL; LABEL nil or empty: all."
  (if (member label '(nil ""))
      machines
    (seq-filter (lambda (machine) (member label (plist-get machine :labels))) machines)))

(defun agent-workspace-remote--machine-text (machine)
  "MACHINE's entry in words, after its name:
\"host buildbox, labels linux and heavy, max_jobs 1\"."
  (string-join
   (delq nil
         (list (concat "host " (plist-get machine :host))
               (if-let* ((labels (plist-get machine :labels)))
                   (concat (if (cdr labels) "labels " "label ") (string-join labels " and "))
                 "no label")
               (when-let* ((jobs (plist-get machine :max-jobs))) (format "max_jobs %d" jobs))
               (when-let* ((agents (plist-get machine :max-agents))) (format "max_agents %d" agents))
               (when-let* ((minutes (plist-get machine :timeout-minutes))) (format "timeout_minutes %d" minutes))))
   ", "))

(provide 'agent-workspace-remote-machines)

;;; agent-workspace-remote-machines.el ends here
