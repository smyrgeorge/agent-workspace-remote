;;; agent-workspace-remote-work-tests.el --- Work left on a machine by a lost connection  -*- lexical-binding: t; -*-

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

;; A crew's agent whose connection is lost for good, or whose Emacs is gone, in
;; the middle of a turn: its work comes back before it starts again, or is given
;; up.  On a machine of its own each, its network cut (docs/crew-agents.md).

;;; Code:

(require 'ert)
(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-crew)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-work)

(defmacro agent-workspace-remote-work-tests--with (&rest body)
  "Run BODY with a crew whose machine's loss is seen in seconds.
A connection is given up after 10 seconds, and the machine stops the agent
after 20."
  (declare (indent 0) (debug t))
  `(agent-workspace-remote-test-crew
     (let ((process-environment
            (append (list "AGENT_WORKSPACE_REMOTE_RECONNECT=10"
                          (concat "PATH=" (agent-workspace-remote-test-machine-path
                                           (agent-workspace-remote-test-jobs--quick machine))))
                    process-environment)))
       ,@body)))

(defconst agent-workspace-remote-work-tests--work
  "sh: echo done >done; git add done; git commit -qm Built; echo there >>one; echo new >new; touch ~/worked; sleep 4321"
  "A prompt whose turn commits, changes files, and goes on.")

(defun agent-workspace-remote-work-tests--works (agent)
  "AGENT at work on its machine, its turn's changes made there."
  (agent-workspace-send agent agent-workspace-remote-work-tests--work :submit t)
  (agent-workspace-remote-test-wait
   (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works"))

(defun agent-workspace-remote-work-tests--lost (machine agent)
  "AGENT's connection to MACHINE lost for good in a turn: it's gone home."
  (agent-workspace-remote-work-tests--works agent)
  (agent-workspace-remote-test-jobs--network machine "down")
  (should (eq (agent-workspace-remote-test-crew--in agent 'home) 'home)))

(defun agent-workspace-remote-work-tests--back-p (agent)
  "Non-nil if all of that turn's work is in AGENT's worktree here."
  (equal (agent-workspace-remote-test-crew--here agent "git log -1 --format=%s; cat done one new")
         "Built\ndone\none\nthere\nnew"))

(defun agent-workspace-remote-work-tests--said (agent regexp)
  "Wait until AGENT's crew was told what matches REGEXP; return it."
  (agent-workspace-remote-test-wait
   (lambda ()
     (seq-find (lambda (text) (string-match-p regexp text))
               (with-temp-buffer
                 (insert-file-contents (expand-file-name ".agent-shell/agent-workspace/room.jsonl"
                                                         (agent-workspace-agent-project agent)))
                 (mapcar (lambda (line) (or (plist-get (json-parse-string line :object-type 'plist) :text) ""))
                         (split-string (buffer-string) "\n" t)))))
   (format "said: %s" regexp)))

;; ====== LOST FOR GOOD ======

(ert-deftest agent-workspace-remote-work/lost-for-good ()
  "The connection lost for too long in a turn: it goes home, naming the machine.
Its worktree stays as it is, and forgetting it asks.  With the machine away it
doesn't start, and says why; with it back, its work is here before it does."
  (agent-workspace-remote-work-tests--with
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (branch nil))
      ;; Its session started, and nothing else: no work of its is there.
      (should-not (agent-workspace-remote--work-left ada))
      (agent-workspace-remote-work-tests--lost machine ada)
      (setq branch (agent-workspace-remote-test-crew--here ada "git branch --show-current"))
      (should (string-match-p "the connection to buildbox was lost for 10 seconds; its last work may still be there"
                              (agent-workspace-agent-error ada)))
      (agent-workspace-remote-work-tests--said ada "went home: the connection to buildbox was lost")
      (should (equal (agent-workspace-remote--work-left ada) "buildbox"))
      ;; Its issue given back, say: its worktree isn't switched meanwhile.
      (should (string-search "its last work may still be on buildbox" (agent-workspace-branch-blocker ada)))
      (let ((asked nil))
        (cl-letf (((symbol-function 'read-multiple-choice)
                   (lambda (&rest _)
                     (setq asked (buffer-string))
                     (keyboard-quit))))
          (should (eq 'quit (condition-case nil (agent-workspace-forget ada) (quit 'quit)))))
        (should (string-search "its last work may still be on buildbox" asked)))
      (should (memq ada (agent-workspace-agents project)))
      ;; Still away.
      (agent-workspace-wake ada)
      (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'stuck))
      (should-not (agent-workspace-live-p ada))
      (should (string-match-p "its last work may still be on buildbox, and couldn't be brought back:\n\\(?:.*\n\\)*.*can't be reached"
                              (agent-workspace-agent-error ada)))
      (should (string-search "agent-workspace-remote-give-up" (agent-workspace-agent-error ada)))
      (should (equal (agent-workspace-remote-test-crew--here ada "git log -1 --format=%s; git branch --show-current; cat one")
                     (format "The crew\n%s\none" branch)))
      ;; Back.
      (agent-workspace-remote-test-jobs--network machine "up")
      (agent-workspace-wake ada)
      (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'desk))
      (should (agent-workspace-remote-work-tests--back-p ada))
      (should-not (agent-workspace-remote--work-left ada))
      (should-not (agent-workspace-branch-blocker ada branch))
      ;; The turn before doesn't go on there beside it.
      (agent-workspace-remote-test-jobs--none-left machine "sleep 4321")
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat one; git log -1 --format=%s") 'done))
      (should (string-search "[one there Built ]" (agent-workspace-remote-test-crew--session ada))))))

(ert-deftest agent-workspace-remote-work/lost-in-each-repository ()
  "The connection lost for good: the work in each repository comes back too.
Its worktree of one, no longer its issue's, isn't removed before."
  (agent-workspace-remote-work-tests--with
    (agent-workspace-remote-test-crew-repositories
      (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
             (_ (agent-workspace-remote-test-crew--give ada "build,ui,flow"))
             (here (lambda (name) (directory-file-name (agent-workspace-repository-worktree ada name)))))
        ;; None in its own worktree, nor in ui's.
        (agent-workspace-send
         ada (format "sh: cd %s; echo done >done; git add done; git commit -qm Built; echo new >new; touch ~/worked; sleep 4321"
                     (funcall here "flow"))
         :submit t)
        (agent-workspace-remote-test-wait
         (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works")
        (agent-workspace-remote-test-jobs--network machine "down")
        (should (eq (agent-workspace-remote-test-crew--in ada 'home) 'home))
        (should (equal (agent-workspace-remote--work-left ada) "buildbox"))
        (should (string-search "its last work may still be on buildbox"
                               (agent-workspace-remote--repository-elsewhere ada (funcall here "flow"))))
        (agent-workspace-give ada nil)
        (agent-workspace-remote-work-tests--said ada "keeps its worktree of flow.* its last work may still be on buildbox")
        ;; Not reached: each is named, though it was tried once.
        (agent-workspace-remote-bring-back ada)
        (agent-workspace-remote-work-tests--said
         ada "flow, the worktree of another repository in .*, didn't come back: buildbox can't be reached over SSH")
        (agent-workspace-remote-test-jobs--network machine "up")
        (agent-workspace-remote-bring-back ada)
        (agent-workspace-remote-test-wait (lambda () (not (agent-workspace-remote--work-left ada))) "its work is back")
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "flow" "git log -1 --format=%s; cat done new")
                       "Built\ndone\nnew"))))))

(ert-deftest agent-workspace-remote-work/started-while-it-runs-there ()
  "Started again before the machine stopped the session that was cut off.
That one is stopped first: what it had done is back, and it does no more."
  (agent-workspace-remote-work-tests--with
    ;; For longer than this test takes.
    (let* ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=300" process-environment))
           (ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-remote-work-tests--works ada)
      ;; Killed with no time to stop anything, as by a computer switched off.
      (agent-workspace-remote-work-tests--cut-off ada)
      (should (string-search "sleep 4321" (agent-workspace-remote-test-jobs--left machine "sleep 4321")))
      (agent-workspace-wake ada)
      (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'desk))
      (should (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 4321")))
      (should (agent-workspace-remote-work-tests--back-p ada)))))

(defun agent-workspace-remote-work-tests--cut-off (agent)
  "Kill all that carries AGENT here, at once, as Emacs and the computer going."
  (let* ((pid (agent-workspace--agent-pid agent))
         (all (mapcar (lambda (line) (mapcar #'string-to-number (split-string line)))
                      (split-string (agent-workspace-remote-test-machine-call "ps" "-A" "-o" "pid=,ppid=") "\n" t)))
         (ours (list pid))
         (more t))
    (while more
      (setq more nil)
      (pcase-dolist (`(,child ,parent) all)
        (when (and (memq parent ours) (not (memq child ours)))
          (push child ours)
          (setq more t))))
    (dolist (each ours) (signal-process each 'KILL))
    (agent-workspace-remote-test-crew--in agent 'home)))

(ert-deftest agent-workspace-remote-work/emacs-gone ()
  "Emacs gone in the middle of a turn: another one knows of the work left.
It's back before the agent of that name starts there."
  (agent-workspace-remote-work-tests--with
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-remote-work-tests--works ada)
      (agent-workspace-remote-work-tests--cut-off ada)
      ;; All that this Emacs knew of the crew, gone with it.
      (agent-workspace-close project)
      (should-not (agent-workspace-agents project))
      (agent-workspace-open project)
      (let ((ada (agent-workspace-remote-test-wait
                  (lambda () (car (agent-workspace-agents project))) "the crew")))
        (should-not (agent-workspace-live-p ada))
        (should (equal (agent-workspace-remote--work-left ada) "buildbox"))
        (agent-workspace-wake ada)
        (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'desk))
        (should (agent-workspace-remote-work-tests--back-p ada))))))

;; ====== WORK WITH NO SYNC BEFORE IT ======

(ert-deftest agent-workspace-remote-work/with-no-prompt ()
  "While a command that it left running goes on there, and in a turn that it
started by itself, its work may be there; once that's back, no more.
The work of a turn of its own is here as soon as that turn is over."
  (agent-workspace-remote-work-tests--with
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (cl-flet ((left (expected what)
                  (agent-workspace-remote-test-wait
                   (lambda () (equal (agent-workspace-remote--work-left ada) expected)) what)))
        (agent-workspace-send ada "left: until [ -e ~/go ]; do sleep 0.1; done; echo late >late" :submit t)
        (agent-workspace-remote-test-crew--in ada 'waiting)
        (left "buildbox" "the command's work may be there")
        (agent-workspace-remote-test-crew--there "touch go")
        (left nil "the command's work is back")
        (should (equal (agent-workspace-remote-test-crew--here ada "cat late") "late"))
        (agent-workspace-remote-test-crew--in ada 'done 'desk)
        (should (eq (agent-workspace-remote-test-crew--prompt ada "later: echo own >own") 'done))
        (left nil "its turn's work is back")
        (agent-workspace-remote-test-crew--there "touch wake")
        (agent-workspace-remote-test-crew--in ada 'working)
        (should (eq (agent-workspace-remote-test-crew--in ada 'done 'stuck) 'done))
        ;; At once: nothing is waited for.
        (should (equal (agent-workspace-remote-test-crew--here ada "cat own") "own"))
        (left nil "its own turn's work is back")))))

;; ====== BROUGHT BACK, OR GIVEN UP ======

(ert-deftest agent-workspace-remote-work/both-sides-changed ()
  "Something changed here too: it doesn't start, naming the files and where the
other version is.  Neither is lost; undone here, it comes back, by the command
too, which starts nothing."
  (agent-workspace-remote-work-tests--with
    (let ((ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-remote-work-tests--lost machine ada)
      (agent-workspace-remote-test-crew--here ada "echo here >>one")
      (agent-workspace-remote-test-jobs--network machine "up")
      (agent-workspace-wake ada)
      (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'stuck))
      (let ((why (agent-workspace-agent-error ada)))
        (should (string-match-p "changed in .* since it was sent to buildbox:\n  one\n" why))
        (should (string-match-p "waits there, in ~/\\.cache/agent-workspace-remote/clones/.*/files:" why)))
      (agent-workspace-remote-bring-back ada)
      (agent-workspace-remote-work-tests--said ada "couldn't be brought back from buildbox:\nchanged in")
      (should (equal (agent-workspace-remote-test-crew--here ada "cat one; git log -1 --format=%s") "one\nhere\nThe crew"))
      (should (equal (agent-workspace-remote-test-crew--there
                      "cd .cache/agent-workspace-remote/clones/*/worktrees/*/files && cat one done")
                     "one\nthere\ndone"))
      (agent-workspace-remote-test-crew--here ada "git checkout -q one")
      (agent-workspace-remote-bring-back ada)
      (agent-workspace-remote-work-tests--said ada "its work is back from buildbox")
      (should (agent-workspace-remote-work-tests--back-p ada))
      (should-not (agent-workspace-live-p ada))
      (should-error (agent-workspace-remote-bring-back ada) :type 'user-error))))

(ert-deftest agent-workspace-remote-work/given-up ()
  "Given up with the machine away, once confirmed: the agent starts on the files
here, and the machine has those."
  (agent-workspace-remote-work-tests--with
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (asked nil))
      (should-error (agent-workspace-remote-give-up ada) :type 'user-error)
      (agent-workspace-remote-work-tests--lost machine ada)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (question) (push question asked) nil)))
        (should-error (agent-workspace-remote-give-up ada) :type 'user-error)
        (should (string-search "Give up what ada did on buildbox" (car asked)))
        (should (agent-workspace-remote--work-left ada)))
      (cl-letf (((symbol-function 'yes-or-no-p) #'always))
        (agent-workspace-remote-give-up ada))
      (agent-workspace-remote-work-tests--said ada "given up: what buildbox has of .* couldn't be told")
      (should-not (agent-workspace-remote--work-left ada))
      (should-not (agent-workspace-live-p ada))
      (agent-workspace-remote-test-crew--here ada "echo here >>one")
      (agent-workspace-remote-test-jobs--network machine "up")
      (agent-workspace-wake ada)
      (should (eq (agent-workspace-remote-test-crew--in ada 'desk 'stuck) 'desk))
      (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat one; ls; git log -1 --format=%s") 'done))
      (should (string-search "[one here one The crew ]" (agent-workspace-remote-test-crew--session ada))))))

;; ====== A SHORT DROP ======

(ert-deftest agent-workspace-remote-work/a-short-drop ()
  "The connection lost for a while in a turn: the session says so, and that it's
back; the turn goes on, and its work comes."
  (agent-workspace-remote-work-tests--with
    (let* ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=60" process-environment))
           (ada (agent-workspace-remote-test-crew--new "ada")))
      (agent-workspace-send ada "sh: echo there >there; touch ~/worked; until [ -e ~/go ]; do sleep 0.1; done" :submit t)
      (agent-workspace-remote-test-wait
       (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works")
      (agent-workspace-remote-test-jobs--network machine "down")
      (agent-workspace-remote-test-wait
       (lambda () (string-search "the connection to buildbox was lost; trying again" (agent-workspace-remote-test-crew--session ada)))
       "the loss in its session")
      (should (eq (agent-workspace-agent-state ada) 'working))
      (agent-workspace-remote-test-jobs--network machine "up")
      (agent-workspace-remote-test-wait
       (lambda () (string-search "buildbox: connected again" (agent-workspace-remote-test-crew--session ada)))
       "its end in its session")
      (agent-workspace-remote-test-crew--there "touch go")
      (should (eq (agent-workspace-remote-test-crew--in ada 'done 'stuck 'home) 'done))
      (should (equal (agent-workspace-remote-test-crew--here ada "cat there") "there")))))

;; ====== ON NO MACHINE ======

(ert-deftest agent-workspace-remote-work/noted-as-it-is-read ()
  "A sync ends as what's noted is read, each of its steps at any moment.
What's read is what one of the two syncs noted, and never that there's none."
  (let* ((dir (file-name-as-directory (make-temp-file "work" t)))
         (notes (expand-file-name "notes/" dir))
         (looks 0) (first 0) (steps nil))
    (cl-labels ((note (name owner)
                  (make-directory (expand-file-name name notes) t)
                  (pcase-dolist (`(,file . ,text) `(("machine" . "buildbox\n") ("owner" . ,owner) ("whole" . "")))
                    (write-region text nil (expand-file-name (concat name "/" file) notes) nil 'silent)))
                (put (from to) (rename-file (expand-file-name from notes) (expand-file-name to notes)))
                ;; The steps of note_sync, the second as many looks later as the test says.
                (look (&rest _)
                  (setq looks (1+ looks))
                  (while (and steps (>= looks (caar steps)))
                    (apply #'put (cdr (pop steps)))))
                (left (owner)
                  (delete-directory notes t)
                  (note "now" "buildbox\n")
                  (note "next" owner)
                  (setq looks 0)
                  (dolist (function '(file-exists-p file-attributes insert-file-contents))
                    (advice-add function :before #'look))
                  (unwind-protect (agent-workspace-remote--work-left-noted notes)
                    (dolist (function '(file-exists-p file-attributes insert-file-contents))
                      (advice-remove function #'look)))))
      (make-directory notes)
      (while (progn
               (setq first (1+ first))
               (dolist (later '(0 1 2 3 4 5 6 7 8))
                 (let ((these `((,first "now" "before") (,(+ first later) "next" "now"))))
                   (setq steps (copy-sequence these))
                   (should (equal (list these (left "buildbox")) (list these "buildbox")))
                   ;; Brought back by the sync that ends: either is right, by when it's read.
                   (setq steps (copy-sequence these))
                   (should (member (left "here") '(nil "buildbox")))))
               ;; Until the reading ends before the first step.
               (< first looks)))
      (should (> first 5)))))

(ert-deftest agent-workspace-remote-work/what-is-noted ()
  "Whether work may be left there, from what's noted in the worktree's git folder."
  (let* ((dir (file-name-as-directory (make-temp-file "work" t)))
         (notes (expand-file-name "git/agent-workspace-remote/" dir))
         (agent (agent-workspace--make-agent :name "ada" :worktree (expand-file-name "tree/" dir))))
    (cl-flet ((note (name &optional text)
                (let ((file (expand-file-name name notes)))
                  (make-directory (file-name-directory file) t)
                  (write-region (or text "") nil file nil 'silent)))
              (left () (agent-workspace-remote--work-left agent)))
      (should-not (left))
      (make-directory (expand-file-name "tree" dir))
      (should-not (left))
      (write-region "gitdir: ../git\n" nil (expand-file-name "tree/.git" dir) nil 'silent)
      (should-not (left))
      (note "now/machine" "buildbox\n")
      (note "now/owner" "buildbox\n")
      (note "now/whole")
      (should (equal (left) "buildbox"))
      (should (equal (agent-workspace-remote--ended agent)
                     "its last work may still be on buildbox, and comes back as it starts again"))
      (should (equal (agent-workspace-remote--work-elsewhere agent) "its last work may still be on buildbox"))
      (note "now/unused")
      (should-not (left))
      (should-not (agent-workspace-remote--ended agent))
      (should (equal (agent-workspace-remote--not-started agent "no place") "no place"))
      (note "ended" "the connection to buildbox was lost for 5 minutes\n")
      (should (equal (agent-workspace-remote--ended agent) "the connection to buildbox was lost for 5 minutes"))
      ;; A turn begins.
      (let ((agent-workspace-remote-turns--folder (agent-workspace-agent-worktree agent))
            (agent-workspace-remote-turns--machine "buildbox"))
        (note "now/owner" "here\n")
        (agent-workspace-remote-turns--there-now)
        (should (equal (left) "buildbox")))
      (note "now/owner" "here\n")
      (should-not (left))
      ;; Cut off as it put the files here; and between a sync's last two steps.
      (note "coming")
      (should (equal (left) "buildbox"))
      (delete-file (expand-file-name "coming" notes))
      (rename-file (expand-file-name "now" notes) (expand-file-name "next" notes))
      (should-not (left))
      (note "next/owner" "buildbox\n")
      (should (equal (left) "buildbox")))
    (delete-directory dir t)))

(provide 'agent-workspace-remote-work-tests)

;;; agent-workspace-remote-work-tests.el ends here
