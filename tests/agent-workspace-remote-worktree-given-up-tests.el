;;; agent-workspace-remote-worktree-given-up-tests.el --- Work on a machine given up, or found again  -*- lexical-binding: t; -*-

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

;; `agent-workspace-remote give-up', and a worktree that was renamed here while
;; a machine had its files.  Its machine is all these tests' (docs/worktree.md).

;;; Code:

(require 'ert)
(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-worktree)

(ert-deftest agent-workspace-remote-worktree-given-up/until-the-next-send ()
  "Given up, it stays there until the next send, and still comes back if asked.
The next send writes over it, commits and a rebase under way too."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (cl-flet ((there (script) (agent-workspace-remote-test-worktree--there machine folder script))
              (give-up (says)
                (agent-workspace-remote-test-ends (agent-workspace-remote-test-worktree--call machine dir "give-up") 0 says)))
      (there "echo there >>a; git commit -q -a -m There; echo x >new")
      (agent-workspace-remote-test-worktree--refused machine dir "send" "buildbox has work that isn't back yet")
      (give-up "given up: what buildbox has of .* stays in ~/\\.cache/.*/files there until the next send")
      (give-up "given up: what buildbox has")
      (should (equal (there "cat a new") "a\nthere\nx"))
      ;; Not by a send that was refused for something else.
      (agent-workspace-remote-test-machine-call
       "sh" "-c" "cd \"$1\" && git rev-parse HEAD >\"$(git rev-parse --git-path MERGE_HEAD)\"" "sh" dir)
      (should (equal 1 (plist-get (agent-workspace-remote-test-worktree--call
                                   machine dir "send" "--machine" "buildbox" "--bring")
                                  :status)))
      (should (equal (agent-workspace-remote-test-machine-call "sh" "-c" "cd \"$1\" && ls; cat a; git merge --abort" "sh" dir)
                     "a\na"))
      (agent-workspace-remote-test-worktree--bring machine dir)
      (agent-workspace-remote-test-worktree--same machine dir folder)
      (give-up "no machine has work of")
      (agent-workspace-remote-test-worktree--send machine dir)
      (there "git switch -q -c side HEAD~1; echo side >a; git commit -q -a -m Side; git switch -q agent; git rebase -q side 2>/dev/null; :")
      (agent-workspace-remote-test-worktree--refused machine dir "bring" "a rebase under way")
      (give-up "given up: what buildbox has")
      (agent-workspace-remote-test-worktree--send machine dir)
      (should-not (string-search "Side" (agent-workspace-remote-test-worktree--same machine dir folder)))
      (there "echo again >>a")
      (agent-workspace-remote-test-worktree--bring machine dir)
      (agent-workspace-remote-test-worktree--same machine dir folder))))

(ert-deftest agent-workspace-remote-worktree-given-up/moved-meanwhile ()
  "The worktree and its branch renamed here, as an agent's are with it: the work
left there is found under its old name, and comes back."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (moved (concat (directory-file-name dir) "-moved")))
    (agent-workspace-remote-test-worktree--there machine folder "echo there >>a; git commit -q -a -m There; echo x >new")
    (agent-workspace-remote-test-machine-call
     "sh" "-c" "cd \"$1\" && git branch -m agent renamed && git worktree move \"$1\" \"$2\"" "sh" (directory-file-name dir) moved)
    (agent-workspace-remote-test-worktree--bring machine moved)
    (should (equal (agent-workspace-remote-test-machine-call
                    "sh" "-c" "cd \"$1\" && git branch --show-current; git log -1 --format=%s; cat a new" "sh" moved)
                   "renamed\nThere\na\nthere\nx"))
    ;; Sent under its new name from then on, the copy of the old one removed.
    (let ((run (agent-workspace-remote-test-worktree--call machine moved "send" "--on" "heavy")))
      (agent-workspace-remote-test-ends run 0 "removed the copy of .*/agent, a folder that is gone")
      (should-not (string-search folder (plist-get run :out))))))

;; ====== SEVERAL MACHINES ======

(defun agent-workspace-remote-worktree-given-up-tests--with-two (function)
  "Call FUNCTION with a worktree sent nowhere yet, and what works on it.
Two machines are the project's: `one', labelled heavy, and `two', other.
FUNCTION gets the worktree's folder, a function that runs the command with
MACHINES reached, a list of them, and ARGS, and the two machines."
  (let ((one (agent-workspace-remote-test-machine-start "host-one"))
        two)
    (unwind-protect
        (let ((project (agent-workspace-remote-test-project
                        '(:one (:host "host-one" :labels ["heavy"]) :two (:host "host-two" :labels ["other"])))))
          (setq two (agent-workspace-remote-test-machine-start "host-two"))
          (dolist (name '("one" "two")) (agent-workspace-remote-test-trust project name))
          (let ((dir (agent-workspace-remote-test-worktree--new "a" "a\n")))
            (funcall function dir
                     (lambda (machines operation &rest args)
                       (apply #'agent-workspace-remote-test-command
                              (plist-get (apply #'agent-workspace-remote-test-machine-ssh machines) :path)
                              dir operation "--project" project args))
                     one two)))
      (agent-workspace-remote-test-machine-remove one)
      (when two (agent-workspace-remote-test-machine-remove two)))))

(defun agent-workspace-remote-worktree-given-up-tests--sent (run name)
  "The folder on the machine NAME that RUN, a send's, put the files in."
  (should (equal 0 (plist-get run :status)))
  (should (string-match (concat "\\`" name ":\\(/home/builder/\\.cache/.+\\)\n\\'") (plist-get run :out)))
  (match-string 1 (plist-get run :out)))

(ert-deftest agent-workspace-remote-worktree-given-up/another-machine-meanwhile ()
  "Given up on a machine that's away, it stays so while another has the files.
What that one did comes back all the same, and the first takes the files again."
  (agent-workspace-remote-worktree-given-up-tests--with-two
   (lambda (dir call one two)
     (let* ((both (list one two))
            (at-one (agent-workspace-remote-worktree-given-up-tests--sent (funcall call both "send" "--on" "heavy") "one"))
            at-two)
       (agent-workspace-remote-test-worktree--there one at-one "echo there >>a")
       (agent-workspace-remote-test-ends (funcall call (list two) "give-up") 0 "one couldn't be told")
       (setq at-two (agent-workspace-remote-worktree-given-up-tests--sent
                     (funcall call (list two) "send" "--bring" "--on" "other") "two"))
       (agent-workspace-remote-test-worktree--there two at-two "echo new >new")
       (agent-workspace-remote-test-ends (funcall call (list two) "bring") 0)
       ;; From a command that still ran on the other: not passed over for the first's.
       (agent-workspace-remote-test-worktree--there two at-two "echo late >late")
       (agent-workspace-remote-worktree-given-up-tests--sent
        (funcall call (list two) "send" "--bring" "--on" "other") "two")
       (should (equal "a\nlate\nnew" (agent-workspace-remote-test-machine-call "ls" dir)))
       (agent-workspace-remote-test-ends (funcall call (list two) "bring") 0)
       (should (equal at-one (agent-workspace-remote-worktree-given-up-tests--sent
                              (funcall call both "send" "--bring" "--on" "heavy") "one")))
       (should (equal "a\nlate\nnew\na" (agent-workspace-remote-test-worktree--there one at-one "ls; cat a")))
       ;; It has the files again: what's done there now isn't given up.
       (agent-workspace-remote-test-worktree--there one at-one "echo again >>a")
       (let ((run (funcall call both "send" "--on" "heavy")))
         (should (equal 1 (plist-get run :status)))
         (should (string-match-p "one has work that isn't back yet" (plist-get run :err))))))))

(ert-deftest agent-workspace-remote-worktree-given-up/on-two-machines ()
  "Given up on two machines that are away: neither is forgotten for the other.
Run again, each that's reached is told, and one told stays so."
  (agent-workspace-remote-worktree-given-up-tests--with-two
   (lambda (_dir call one two)
     (let ((both (list one two)))
       (cl-flet ((send (label name)
                   (agent-workspace-remote-worktree-given-up-tests--sent
                    (funcall call both "send" "--bring" "--on" label) name))
                 (give-up (machines &rest says)
                   (let ((run (funcall call machines "give-up")))
                     (dolist (text says) (agent-workspace-remote-test-ends run 0 text)))))
         (agent-workspace-remote-test-worktree--there one (send "heavy" "one") "echo one >>a")
         (give-up nil "one couldn't be told")
         (agent-workspace-remote-test-worktree--there two (send "other" "two") "echo two >>a")
         (give-up nil "two couldn't be told")
         (give-up (list one) "what one has of .* until the next send" "two couldn't be told")
         (give-up nil "what one has of .* until the next send" "two couldn't be told")
         (give-up both "what one has of .* until the next send" "what two has of .* until the next send")
         (agent-workspace-remote-test-worktree--there one (send "heavy" "one") "echo one >>a")
         (give-up nil "one couldn't be told")
         (should (equal "a" (agent-workspace-remote-test-worktree--there two (send "other" "two") "cat a")))
         (agent-workspace-remote-test-ends (funcall call both "bring") 0)
         (should (equal "a" (agent-workspace-remote-test-worktree--there one (send "heavy" "one") "cat a"))))))))

(provide 'agent-workspace-remote-worktree-given-up-tests)

;;; agent-workspace-remote-worktree-given-up-tests.el ends here
