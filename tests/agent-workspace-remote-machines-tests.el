;;; agent-workspace-remote-machines-tests.el --- Tests for Agent workspace remote: a project's machines  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-machines.el: the machines a crew.json lists, in its
;; order, your own list in place of the committed one, and the entries that
;; are wrong, said and left out.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-emacs)

(defun agent-workspace-remote-test-machines--names (project)
  "The names of PROJECT's machines, in order."
  (mapcar (lambda (machine) (plist-get machine :name)) (car (agent-workspace-remote--machines project))))

(ert-deftest agent-workspace-remote-machines/as-listed ()
  "The machines in the list's order, each with what its entry says."
  (should (equal (agent-workspace-remote--machines
                  (agent-workspace-remote-test-project
                   '(:zed (:host "me@zed.example" :labels ["linux" "heavy"] :max_jobs 2 :max_agents 4 :timeout_minutes 30)
                     :a.b-c_1 (:host "alpha"))))
                 '(((:name "zed" :host "me@zed.example" :labels ("linux" "heavy") :max-jobs 2 :max-agents 4 :timeout-minutes 30)
                    (:name "a.b-c_1" :host "alpha" :labels nil :max-jobs nil :max-agents nil :timeout-minutes nil))))))

(ert-deftest agent-workspace-remote-machines/your-list-in-place-of-the-projects ()
  "The machines of .agent-shell/'s crew.json replace the committed ones.
A change by hand to either is read at once."
  (let ((project (agent-workspace-remote-test-project '(:ours (:host "ours")))))
    (should (equal (agent-workspace-remote-test-machines--names project) '("ours")))
    (agent-workspace-remote-test-list project '(:ours (:host "ours") :new (:host "new")))
    (should (equal (agent-workspace-remote-test-machines--names project) '("ours" "new")))
    (agent-workspace-remote-test-list project '(:mine (:host "mine")) t)
    (should (equal (agent-workspace-remote-test-machines--names project) '("mine")))
    ;; No machine, said so: none.
    (agent-workspace-remote-test-list
     project "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"machines\": {}}}}" t)
    (should (equal (agent-workspace-remote--machines project) '(nil)))
    ;; Settings that say nothing of machines: the project's again.
    (agent-workspace-remote-test-list project "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {}}}" t)
    (should (equal (agent-workspace-remote-test-machines--names project) '("ours" "new")))))

(ert-deftest agent-workspace-remote-machines/a-wrong-entry ()
  "An entry that's wrong is said, by its name, and left out; the others stay."
  (pcase-dolist (`(,why . ,entry)
                 '(("it has no host" . "{\"labels\": [\"heavy\"]}")
                   ("it has no host" . "{}")
                   ("it isn't an object" . "\"buildbox\"")
                   ("it isn't an object" . "[\"buildbox\"]")
                   ("it isn't an object" . "null")
                   ("it has an unknown key, \"port\"" . "{\"host\": \"b\", \"port\": 22}")
                   ("its host isn't a name ssh knows" . "{\"host\": \"-oProxyCommand=x\"}")
                   ("its host isn't a name ssh knows" . "{\"host\": \"b:/x\"}")
                   ("its host isn't a name ssh knows" . "{\"host\": \"b\\nc\"}")
                   ("its host isn't a name ssh knows" . "{\"host\": \"\"}")
                   ("its host isn't a name ssh knows" . "{\"host\": null}")
                   ("its labels aren't a list" . "{\"host\": \"b\", \"labels\": \"heavy\"}")
                   ("its labels aren't a list" . "{\"host\": \"b\", \"labels\": {\"heavy\": true}}")
                   ("its labels aren't a list" . "{\"host\": \"b\", \"labels\": null}")
                   ("a label of it" . "{\"host\": \"b\", \"labels\": [\"heavy\", 1]}")
                   ("a label of it" . "{\"host\": \"b\", \"labels\": [\"a b\"]}")
                   ("its max_jobs isn't" . "{\"host\": \"b\", \"max_jobs\": 0}")
                   ("its max_jobs isn't" . "{\"host\": \"b\", \"max_jobs\": false}")
                   ("its max_jobs isn't" . "{\"host\": \"b\", \"max_jobs\": 1.5}")
                   ("its max_agents isn't a whole number above 0" . "{\"host\": \"b\", \"max_agents\": 0}")
                   ("its max_agents isn't a whole number above 0" . "{\"host\": \"b\", \"max_agents\": \"2\"}")
                   ("its timeout_minutes isn't" . "{\"host\": \"b\", \"timeout_minutes\": \"30\"}")))
    (pcase-let ((`(,machines . ,problems)
                 (agent-workspace-remote--machines
                  (agent-workspace-remote-test-project
                   (format "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"machines\": {\"bad\": %s, \"good\": {\"host\": \"g\"}}}}}"
                           entry)))))
      (should (equal (cons entry '("good"))
                     (cons entry (mapcar (lambda (machine) (plist-get machine :name)) machines))))
      (should (= (length problems) 1))
      (should (string-match-p (concat "the remote machine \"bad\" isn't used: " why) (car problems))))))

(ert-deftest agent-workspace-remote-machines/a-wrong-name-or-list ()
  "A name of other characters, one listed twice, a list that isn't one."
  (pcase-dolist (`(,why ,names ,list)
                 '(("its name has more than" ("b") "{\"a b\": {\"host\": \"a\"}, \"b\": {\"host\": \"b\"}}")
                   ("its name has more than" nil "{\"\": {\"host\": \"a\"}}")
                   ("the remote machines aren't an object" nil "[\"buildbox\"]")
                   ("the remote machines aren't an object" nil "null")))
    (let ((read (agent-workspace-remote--machines
                 (agent-workspace-remote-test-project
                  (format "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"machines\": %s}}}" list)))))
      (should (equal (mapcar (lambda (machine) (plist-get machine :name)) (car read)) names))
      (should (string-match-p why (cadr read)))))
  (pcase-let ((`(,machines . ,problems)
               (agent-workspace-remote--machines-read '(:a (:host "one") :a (:host "two")))))
    (should (equal (mapcar (lambda (machine) (plist-get machine :host)) machines) '("one")))
    (should (string-match-p "listed twice" (car problems)))))

(ert-deftest agent-workspace-remote-machines/a-file-that-isnt-json ()
  "With no list read, what's wrong in the file is said."
  (let ((read (agent-workspace-remote--machines (agent-workspace-remote-test-project "{\"version\": 2,"))))
    (should-not (car read))
    (should (string-match-p "crew\\.json" (cadr read)))))

(ert-deftest agent-workspace-remote-machines/what-the-jobs-need ()
  "`needs', yours in place of the project's; a wrong one is an error."
  (let ((project (agent-workspace-remote-test-project '(:b (:host "b")))))
    (cl-flet ((needs (json &optional mine)
                (agent-workspace-remote-test-list
                 project (format "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"needs\": %s}}}" json) mine)
                (agent-workspace-remote--needs project)))
      (should-not (agent-workspace-remote--needs project))
      (should-not (needs "[]"))
      (should (equal (needs "[\"emacs\", \"g++\", \"python3.12\"]") '("emacs" "g++" "python3.12")))
      (should (equal (needs "[\"make\"]" t) '("make")))
      (dolist (wrong '("\"make\"" "null" "{}" "{\"make\": true}" "[1]" "[\"\"]" "[\"a b\"]" "[\"-v\"]" "[\"a;b\"]"
                       "[\"/bin/sh\"]" "[\"a\\nb\"]"))
        (should (string-match-p "needs aren't a list" (cadr (should-error (needs wrong t) :type 'user-error))))))))

(ert-deftest agent-workspace-remote-machines/what-to-send ()
  "`send', yours in place of the project's; a wrong one is an error."
  (let ((project (agent-workspace-remote-test-project '(:b (:host "b")))))
    (cl-flet ((send (json &optional mine)
                (agent-workspace-remote-test-list
                 project (format "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"send\": %s}}}" json) mine)
                (agent-workspace-remote--send project)))
      (should-not (agent-workspace-remote--send project))
      (should-not (send "[]"))
      (should (equal (send "[\".deps\", \"a b/c\"]") '(".deps" "a b/c")))
      (should (equal (send "[\"x\"]" t) '("x")))
      (dolist (wrong '("\".deps\"" "null" "{}" "[1]" "[\"\"]" "[\"a\\nb\"]" "[\"a\\nb\\n\"]"))
        (should (string-match-p "send isn't a list" (cadr (should-error (send wrong t) :type 'user-error))))))))

(ert-deftest agent-workspace-remote-machines/in-words ()
  "An entry in words, all of it."
  (should (equal (agent-workspace-remote--machine-text
                  '(:name "b" :host "h" :labels ("linux" "heavy") :max-jobs 1 :max-agents 2 :timeout-minutes 30))
                 "host h, labels linux and heavy, max_jobs 1, max_agents 2, timeout_minutes 30"))
  (should (equal (agent-workspace-remote--machine-text '(:name "b" :host "h")) "host h, no label")))

(provide 'agent-workspace-remote-machines-tests)
;;; agent-workspace-remote-machines-tests.el ends here
