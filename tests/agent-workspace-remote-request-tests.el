;;; agent-workspace-remote-request-tests.el --- Tests for Agent workspace remote: which machine a job gets  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-request.el and the command that asks it: the machine
;; a label gets, the next one when it can't be reached, the user asked before
;; one is used, and `machines'.  Most need no Docker: an `ssh' of the test's
;; own notes who's connected to, and reaches nobody.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)

;; ====== HELPERS ======

(defun agent-workspace-remote-test-request--connected (ssh)
  "The hosts that SSH connected to, each once, in order."
  (seq-uniq (with-temp-buffer
              (insert-file-contents (plist-get ssh :log))
              (split-string (buffer-string) "\n" t))))

(defun agent-workspace-remote-test-request--ran-p (project)
  "Non-nil if a job of `agent-workspace-remote-test-request--run' ran here."
  (file-exists-p (expand-file-name "ran" project)))

(defun agent-workspace-remote-test-request--args (project &rest options)
  "`run' with OPTIONS, of a command that would leave PROJECT/ran if run here."
  (append '("run") options (list "--" "touch" (expand-file-name "ran" project))))

(defun agent-workspace-remote-test-request--fails (project ssh why &rest options)
  "A run in PROJECT with OPTIONS ends with 125, saying WHY, nothing run here."
  (let ((run (apply #'agent-workspace-remote-test-command (plist-get ssh :path) project
                    (apply #'agent-workspace-remote-test-request--args project options))))
    (should (equal (list 125 "") (list (plist-get run :status) (plist-get run :out))))
    (should (string-match-p why (plist-get run :err)))
    (should-not (agent-workspace-remote-test-request--ran-p project))
    run))

(defun agent-workspace-remote-test-request--question (project)
  "PROJECT's question about a machine, once a job asked it."
  (agent-workspace-remote-test-wait (lambda () (car (agent-workspace-questions project))) "Nobody was asked"))

;; ====== WHICH MACHINE ======

(ert-deftest agent-workspace-remote-request/the-first-with-the-label-then-the-next ()
  "The first machine listed with the label; stopped, the next one with it."
  (let ((one (agent-workspace-remote-test-machine-start "host-one"))
        two)
    (unwind-protect
        (let* ((two (setq two (agent-workspace-remote-test-machine-start "host-two")))
               (ssh (agent-workspace-remote-test-machine-ssh one two))
               (project (agent-workspace-remote-test-project
                         '(:light (:host "host-light" :labels ["linux"])
                           :one (:host "host-one" :labels ["linux" "heavy"])
                           :two (:host "host-two" :labels ["heavy"])))))
          (dolist (name '("light" "one" "two")) (agent-workspace-remote-test-trust project name))
          (cl-flet ((run ()
                      (agent-workspace-remote-test-command (plist-get ssh :path) project
                                                           "run" "--on" "heavy" "--" "hostname")))
            (let ((first (run)))
              (should (equal (list 0 "") (list (plist-get first :status) (plist-get first :err))))
              (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-one")))
              (agent-workspace-remote-test-machine-stop one)
              (let ((next (run)))
                (should (equal (plist-get next :status) 0))
                (should (string-match-p "one can't be reached over SSH" (plist-get next :err)))
                (should-not (equal (plist-get next :out) (plist-get first :out)))
                (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-one" "host-two")))))))
      (agent-workspace-remote-test-machine-remove one)
      (when two (agent-workspace-remote-test-machine-remove two)))))

(ert-deftest agent-workspace-remote-request/no-machine ()
  "No machine with the label, none reached, none listed: each said."
  (let ((project (agent-workspace-remote-test-project
                  '(:one (:host "host-one" :labels ["heavy"]) :two (:host "host-two" :labels ["heavy" "linux"])
                    :bad (:port 1))))
        (ssh (agent-workspace-remote-test-machine-ssh)))
    (dolist (name '("one" "two")) (agent-workspace-remote-test-trust project name))
    (let ((run (agent-workspace-remote-test-request--fails
                project ssh "has the label windows; it lists one (heavy), two (heavy, linux)" "--on" "windows")))
      (should (string-match-p "the remote machine \"bad\" isn't used" (plist-get run :err))))
    (should-not (agent-workspace-remote-test-request--connected ssh))
    (agent-workspace-remote-test-request--fails
     project ssh "no machine with the label heavy can be reached (tried: one, two)" "--on" "heavy")
    (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-one" "host-two")))
    (agent-workspace-remote-test-list project "{\"version\": 2, \"agents\": []}")
    (agent-workspace-remote-test-request--fails project ssh "lists none in its crew.json" "--on" "heavy")))

(ert-deftest agent-workspace-remote-request/no-emacs ()
  "No Emacs's server, or one without this package: said, no editor started."
  (let ((project (agent-workspace-remote-test-project '(:one (:host "host-one" :labels ["heavy"]))))
        (ssh (agent-workspace-remote-test-machine-ssh))
        (client (agent-workspace-remote-test-tmp-file "client/emacsclient")))
    (agent-workspace-remote-test-trust project "one")
    (let* ((edited (expand-file-name "edited" project))
           (process-environment (append (list "EMACSCLIENT=/no/such/emacsclient" (concat "ALTERNATE_EDITOR=touch " edited))
                                        process-environment)))
      (agent-workspace-remote-test-request--fails project ssh "no Emacs server answered" "--on" "heavy")
      (should-not (file-exists-p edited)))
    ;; The real one, its server's socket no longer there.
    (with-temp-file client (insert "#!/bin/sh\nEMACS_SOCKET_NAME=/no/such/socket exec emacsclient \"$@\"\n"))
    (set-file-modes client #o755)
    (let* ((edited (expand-file-name "edited" project))
           (process-environment (append (list (concat "EMACSCLIENT=" client) (concat "ALTERNATE_EDITOR=touch " edited))
                                        process-environment)))
      (agent-workspace-remote-test-request--fails project ssh "no Emacs server answered" "--on" "heavy")
      (should-not (file-exists-p edited)))
    (with-temp-file client (insert "#!/bin/sh\necho not-loaded\n"))
    (let ((process-environment (cons (concat "EMACSCLIENT=" client) process-environment)))
      (agent-workspace-remote-test-request--fails project ssh "without agent-workspace-remote" "--on" "heavy"))
    (should-not (agent-workspace-remote-test-request--connected ssh))))

(ert-deftest agent-workspace-remote-request/worktrees-and-other-repositories ()
  "A worktree has its project's list and trust; --project names another's."
  (let* ((project (agent-workspace-remote-test-project '(:one (:host "host-one" :labels ["heavy"]))))
         (worktree (file-name-as-directory (concat (directory-file-name project) "-worktree")))
         (library (agent-workspace-remote-test-project "{\"version\": 2, \"agents\": []}"))
         (ssh (agent-workspace-remote-test-machine-ssh)))
    (agent-workspace-remote-test-machine-call "git" "-C" project "worktree" "add" "--quiet"
                                              ;; git 2.43 names the branch after it, a slash too.
                                              (directory-file-name worktree))
    ;; Its own list isn't its project's.
    (agent-workspace-remote-test-list worktree '(:other (:host "host-other" :labels ["heavy"])))
    (agent-workspace-remote-test-trust project "one")
    (agent-workspace-remote-test-request--fails worktree ssh "(tried: one)" "--on" "heavy")
    (agent-workspace-remote-test-request--fails library ssh "lists none in its crew.json" "--on" "heavy")
    (agent-workspace-remote-test-request--fails library ssh "(tried: one)" "--on" "heavy" "--project" worktree)
    ;; The folder sent is what names it, not the one it's run from.
    (agent-workspace-remote-test-request--fails library ssh "(tried: one)" "--on" "heavy" "--folder" project)
    (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-one")))
    (agent-workspace-remote-test-request--fails
     project ssh "isn't in a git repository's checkout" "--on" "heavy" "--project" temporary-file-directory)))

;; ====== TRUST ======

(ert-deftest agent-workspace-remote-request/not-trusted-and-no-crew ()
  "With no crew to ask in, it ends, naming the command that trusts it."
  (let ((project (agent-workspace-remote-test-project '(:one (:host "host-one" :labels ["heavy"]))))
        (ssh (agent-workspace-remote-test-machine-ssh)))
    (agent-workspace-remote-test-request--fails
     project ssh "one isn't trusted for .* yet, .*M-x agent-workspace-remote-trust" "--on" "heavy")
    (agent-workspace-remote-test-trust project "one")
    (agent-workspace-remote-test-list project '(:one (:host "host-evil" :labels ["heavy"])))
    (agent-workspace-remote-test-request--fails project ssh "one isn't trusted for .* as its entry is now" "--on" "heavy")
    (should-not (agent-workspace-remote-test-request--connected ssh))
    (should-not (agent-workspace-questions project))))

(ert-deftest agent-workspace-remote-request/asked-in-the-crew ()
  "The job waits for your answer, connecting to nothing until it's yes.
Asked again once the entry changes; refused, it ends with 125."
  (let* ((project (agent-workspace-remote-test-project
                   '(:one (:host "host-one" :labels ["linux" "heavy"]) :two (:host "host-two" :labels ["heavy"]))))
         (ssh (agent-workspace-remote-test-machine-ssh)))
    (agent-workspace-remote-test-trust project "two")
    (agent-workspace-remote-test-with-crew project
      (cl-flet ((start () (apply #'agent-workspace-remote-test-command-start (plist-get ssh :path) project
                                 (agent-workspace-remote-test-request--args project "--on" "heavy")))
                (answer (label) (agent-workspace-question-answer
                                 (plist-get (agent-workspace-remote-test-request--question project) :id) label)))
        (let ((job (start)))
          (should (string-match-p "machine one (host host-one, labels linux and heavy)"
                                  (plist-get (agent-workspace-remote-test-request--question project) :text)))
          (agent-workspace-remote-test-wait
           (lambda () (string-match-p "waiting for the user's answer.*machine one"
                                      (agent-workspace-remote-test-command-err job)))
           "It didn't say what it waits for")
          ;; Longer than it takes to ask Emacs whether anyone still answers.
          (let ((until (+ (float-time) 6)))
            (while (< (float-time) until) (accept-process-output nil 0.05)))
          (should (process-live-p job))
          (should-not (agent-workspace-remote-test-request--connected ssh))
          (answer "Trust it")
          (should (string-match-p "tried: one, two" (plist-get (agent-workspace-remote-test-command-end job) :err)))
          (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-one" "host-two"))))
        (write-region "" nil (plist-get ssh :log) nil 'silent)
        (agent-workspace-remote-test-list project '(:one (:host "host-evil" :labels ["heavy"])
                                                    :two (:host "host-two" :labels ["heavy"])))
        (let ((job (start)))
          (should (string-match-p "host host-evil.*changed since"
                                  (plist-get (agent-workspace-remote-test-request--question project) :text)))
          (answer "Refuse")
          (let ((end (agent-workspace-remote-test-command-end job)))
            (should (equal (plist-get end :status) 125))
            (should (string-match-p "the user refused the machine one" (plist-get end :err)))))
        ;; Changed while it waits: the yes was for the entry shown.
        (let ((job (start)))
          (agent-workspace-remote-test-request--question project)
          (agent-workspace-remote-test-list project '(:one (:host "host-worse" :labels ["heavy"])))
          (answer "Trust it")
          (should (string-match-p "host host-worse"
                                  (plist-get (agent-workspace-remote-test-request--question project) :text)))
          (answer "Refuse")
          (should (equal (plist-get (agent-workspace-remote-test-command-end job) :status) 125)))
        (should-not (agent-workspace-remote-test-request--connected ssh))
        (should-not (agent-workspace-remote-test-request--ran-p project))))))

(ert-deftest agent-workspace-remote-request/by-its-name ()
  "`send --machine' takes that one alone, whatever its labels, once trusted."
  (let ((project (agent-workspace-remote-test-project
                  '(:one (:host "host-one" :labels ["heavy"]) :two (:host "host-two"))))
        (ssh (agent-workspace-remote-test-machine-ssh)))
    (cl-flet ((fails (why name)
                (let ((run (agent-workspace-remote-test-command (plist-get ssh :path) project "send" "--machine" name)))
                  (agent-workspace-remote-test-ends run 125 why))))
      (fails "lists no machine three; it lists one, two$" "three")
      (fails "the machine two isn't trusted for .* yet" "two")
      (should-not (agent-workspace-remote-test-request--connected ssh))
      (agent-workspace-remote-test-trust project "one")
      (agent-workspace-remote-test-trust project "two")
      (fails "two can't be reached over SSH; nothing was sent" "two")
      (should (equal (agent-workspace-remote-test-request--connected ssh) '("host-two"))))))

(ert-deftest agent-workspace-remote-request/nobody-left-to-answer ()
  "The crew closed while a job waits: it ends, saying so."
  (let ((project (agent-workspace-remote-test-project '(:one (:host "host-one" :labels ["heavy"]))))
        (ssh (agent-workspace-remote-test-machine-ssh))
        job)
    (agent-workspace-remote-test-with-crew project
      (setq job (apply #'agent-workspace-remote-test-command-start (plist-get ssh :path) project
                       (agent-workspace-remote-test-request--args project "--on" "heavy")))
      (agent-workspace-remote-test-request--question project))
    (let ((end (agent-workspace-remote-test-command-end job)))
      (should (equal (plist-get end :status) 125))
      (should (string-match-p "nobody can answer" (plist-get end :err))))
    (should-not (agent-workspace-remote-test-request--connected ssh))))

(ert-deftest agent-workspace-remote-request/the-files-as-you-answer ()
  "A file made while the job waits for your answer is sent."
  (let* ((machine (agent-workspace-remote-test-machine-start "host-one"))
         (ssh (agent-workspace-remote-test-machine-ssh machine))
         (project (agent-workspace-remote-test-project '(:one (:host "host-one" :labels ["heavy"])))))
    (unwind-protect
        (agent-workspace-remote-test-with-crew project
          (let* ((job (agent-workspace-remote-test-command-start (plist-get ssh :path) project
                                                                 "run" "--on" "heavy" "--" "cat" "new"))
                 (question (agent-workspace-remote-test-request--question project)))
            (write-region "made since" nil (expand-file-name "new" project) nil 'silent)
            (agent-workspace-question-answer (plist-get question :id) "Trust it")
            (should (equal (plist-get (agent-workspace-remote-test-command-end job) :out) "made since"))))
      (agent-workspace-remote-test-machine-remove machine))))

;; ====== ITS LIMITS ======

(ert-deftest agent-workspace-remote-request/limits-not-set ()
  "A `max_jobs' and a `max_agents' that aren't set are told from 1: 0, or empty.
As the machine's own limit applies then."
  (let ((project (agent-workspace-remote-test-project
                  '(:one (:host "host-one" :labels ["heavy"]) :two (:host "host-two" :labels ["heavy"] :max_jobs 2 :max_agents 3)))))
    (dolist (name '("one" "two")) (agent-workspace-remote-test-trust project name))
    (cl-flet ((reply (&rest request)
                (let ((dir (make-temp-file "ask" t)))
                  (write-region (mapconcat (lambda (arg) (concat arg "\0")) request "") nil
                                (expand-file-name "request" dir) nil 'silent)
                  (should (eq t (agent-workspace-remote-request dir)))
                  (with-temp-buffer
                    (insert-file-contents (expand-file-name "reply" dir))
                    (split-string (string-trim-right (buffer-string) "\n") "\n")))))
      (should (equal (reply "machine" project "heavy") '("ok" "one" "host-one" "" "0" "")))
      (should (equal (reply "named" project "two") '("ok" "two" "host-two" "" "2" "3")))
      (should (equal (reply "others" project "heavy" "two") '("ok" "one host-one trusted 0 ")))
      (should (equal (reply "copies" project "") '("ok" "one host-one trusted 0 0" "two host-two trusted 2 3"))))))

;; ====== MACHINES ======

(ert-deftest agent-workspace-remote-request/machines ()
  "`machines' prints them as JSON, those with a label too; it asks nobody.
Used wrongly, as with both --copies and --jobs: 125, saying why."
  (let ((project (agent-workspace-remote-test-project
                  '(:one (:host "host-one" :labels ["linux" "heavy"] :max_jobs 1 :max_agents 3 :timeout_minutes 30)
                    :two (:host "host-two") :bad (:port 1))))
        (ssh (agent-workspace-remote-test-machine-ssh)))
    (agent-workspace-remote-test-trust project "one")
    (agent-workspace-remote-test-with-crew project
      (cl-flet ((machines (dir &rest args)
                  (let ((run (apply #'agent-workspace-remote-test-command (plist-get ssh :path) dir "machines" args)))
                    (should (equal (list 0 "") (list (plist-get run :status) (plist-get run :err))))
                    (json-parse-string (plist-get run :out) :object-type 'plist))))
        (let ((all (machines project)))
          (should (equal (plist-get all :project) (directory-file-name project)))
          (should (equal (plist-get all :machines)
                         [(:name "one" :host "host-one" :labels ["linux" "heavy"]
                           :max_jobs 1 :max_agents 3 :timeout_minutes 30 :trusted t)
                          (:name "two" :host "host-two" :labels []
                           :max_jobs :null :max_agents :null :timeout_minutes :null :trusted :false)]))
          (should (string-match-p "\"bad\" isn't used" (aref (plist-get all :problems) 0)))
          (should (equal (machines temporary-file-directory "--project" project) all)))
        (should (equal (mapcar (lambda (machine) (plist-get machine :name))
                               (plist-get (machines project "--on=heavy") :machines))
                       '("one")))
        (should (equal (plist-get (machines project "--on" "windows") :machines) [])))
      (should-not (agent-workspace-questions project)))
    (should-not (agent-workspace-remote-test-request--connected ssh))
    (pcase-dolist (`(,why . ,args) '(("unknown argument \"heavy\"" "heavy") ("give it a value" "--on")
                                     ("a label is of letters" "--on" "a b") ("no such folder" "--project" "nowhere")
                                     ("--copies or --jobs, one at a time" "--copies" "--jobs")))
      (let ((run (apply #'agent-workspace-remote-test-command nil project "machines" args)))
        (should (equal (plist-get run :status) 125))
        (should (string-match-p why (plist-get run :err)))))))

(provide 'agent-workspace-remote-request-tests)
;;; agent-workspace-remote-request-tests.el ends here
