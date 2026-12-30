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

(provide 'agent-workspace-remote-worktree-given-up-tests)

;;; agent-workspace-remote-worktree-given-up-tests.el ends here
