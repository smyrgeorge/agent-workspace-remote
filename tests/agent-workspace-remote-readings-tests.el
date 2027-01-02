;;; agent-workspace-remote-readings-tests.el --- Tests for Agent workspace remote: what each machine is doing  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-readings.el: a machine's words read, its last 10
;; minutes kept, a process for each machine while the pane is shown and none
;; after; one that stops lost, then back; one not trusted never connected to;
;; one silent holding up nobody.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-readings)

;; ====== HELPERS ======

(defvar agent-workspace-remote-test-readings--shown nil
  "Non-nil: the pane is shown.")

(defmacro agent-workspace-remote-test-readings--with (path project &rest body)
  "Run BODY, the pane of PROJECT shown, `ssh' found in PATH (nil: as it is).
A reading every half second.  Nothing is read any more after it."
  (declare (indent 2))
  `(let ((agent-workspace-remote--readings (make-hash-table :test #'equal))
         (agent-workspace-remote-test-readings--shown t)
         (process-environment (agent-workspace-remote-test-environment ,path)))
     (cl-letf (((symbol-function 'agent-workspace-pane-shown-p)
                (lambda (&rest _) agent-workspace-remote-test-readings--shown))
               ((symbol-function 'agent-workspace-pane-changed) #'ignore)
               ((symbol-value 'agent-workspace-remote--every) 0.5))
       (unwind-protect (progn (agent-workspace-remote--readings-start ,project) ,@body)
         (agent-workspace-remote--readings-stop ,project)
         (agent-workspace-remote-test-wait #'agent-workspace-remote-test-readings--none "A process is left")))))

(defun agent-workspace-remote-test-readings--processes ()
  "The processes that read the machines, those that live."
  (seq-filter (lambda (process) (and (process-live-p process)
                                     (string-prefix-p "agent-workspace-remote " (process-name process))))
              (process-list)))

(defun agent-workspace-remote-test-readings--none ()
  "Non-nil once no process reads a machine."
  (null (agent-workspace-remote-test-readings--processes)))

(defun agent-workspace-remote-test-readings--row (project name)
  "PROJECT's row of the machine NAME, or this computer's, NAME nil."
  (let ((rows (plist-get (gethash project agent-workspace-remote--readings) :rows)))
    (if name (seq-find (lambda (row) (equal (plist-get row :name) name)) rows) (car rows))))

(defun agent-workspace-remote-test-readings--wait (project name key what)
  "Wait until the row NAME of PROJECT has a non-nil KEY; fail with WHAT."
  (agent-workspace-remote-test-wait
   (lambda () (plist-get (agent-workspace-remote-test-readings--row project name) key)) what))

;; ====== WHAT A MACHINE SAYS ======

(ert-deftest agent-workspace-remote-readings/words ()
  "Each figure read, one that isn't as it should be left out."
  (let ((reading (list :system nil)))
    (pcase-dolist (`(,key . ,text) '(("system" . "Linux") ("cores" . "32") ("cpu" . "91") ("load" . "29.4")
                                     ("memory" . "48 64") ("disk" . "94 6")
                                     ("job" . "runs\t252\tab12\tmake test (from 2026-12-29 08:00)\tlaptop\t/x/y\tken")
                                     ("job" . "waits\t?\tcd34\tmake\tlaptop\t/x/z\t")
                                     ("agent" . "starts\t3\tef56\tsam (from 2026-12-29 08:00)\tlaptop\t/x/app\tsam")
                                     ;; Not ours.
                                     ("job" . "runs\t1\t../x\tmake\tlaptop\t/x/z\t") ("job" . "runs")
                                     ("memory" . "1 2 3") ("load" . "high") ("other" . "1")))
      (setq reading (agent-workspace-remote--reading-line reading key text 1000)))
    (should (equal (list (plist-get reading :system) (plist-get reading :cores) (plist-get reading :cpu)
                         (plist-get reading :load) (plist-get reading :memory) (plist-get reading :disk))
                   '("Linux" 32 91 29.4 (48 64) (94 6))))
    (should (= 75 (agent-workspace-remote--memory-percent reading)))
    (should (equal (plist-get reading :agents)
                   '((:id "ef56" :state starts :since 997 :command "sam" :computer "laptop" :folder "/x/app" :agent "sam"))))
    (should (= 94 (agent-workspace-remote--disk-percent reading)))
    (should (equal (plist-get reading :jobs)
                   '((:id "ab12" :state runs :since 748 :command "make test" :computer "laptop" :folder "/x/y" :agent "ken")
                     (:id "cd34" :state waits :since nil :command "make" :computer "laptop" :folder "/x/z" :agent nil))))))

(ert-deftest agent-workspace-remote-readings/history ()
  "The last 10 minutes are kept, and shared out in slots, nil for none."
  (let ((row (agent-workspace-remote--row "buildbox")))
    (dotimes (i 200)
      (agent-workspace-remote--seen row (list :cpu (if (< i 144) 10 50) :memory '(1 4)) (* 5.0 i)))
    (let ((history (plist-get row :history)))
      (should (= 120 (length history)))
      (should (equal (agent-workspace-remote--history-slots history 'memory 995 10) (make-list 10 25.0)))
      ;; Those before 720 at 10%.
      (should (equal (agent-workspace-remote--history-slots history 'cpu 995 10)
                     '(10.0 10.0 10.0 10.0 10.0 50.0 50.0 50.0 50.0 50.0)))
      ;; 5 minutes later, half of them is empty.
      (should (equal (seq-drop (agent-workspace-remote--history-slots history 'cpu 1295 10) 5) (make-list 5 nil))))))

(ert-deftest agent-workspace-remote-readings/a-shared-machine ()
  "Another user's job has its account; the admin's limits, and why none is known."
  (let ((reading (list :system nil)))
    (pcase-dolist (`(,key . ,text) '(("limits" . "2 0") ("limits" . "two")
                                     ("job" . "runs\t5\tab12\tmaria (from 2026-12-29 08:00)\t\t\t\tmaria")
                                     ("agent" . "starts\t5\tcd34\tmaria (from 2026-12-29 08:00)\t\t\t\tmaria")
                                     ;; Not ours.
                                     ("job" . "runs\t5\tef56\tmaria\t\t\t\t") ("job" . "runs\t5\t../x\tmaria\t\t\t\tmaria")
                                     ("unlisted" . "the folder can't be used")))
      (setq reading (agent-workspace-remote--reading-line reading key text 1000)))
    (should (equal (plist-get reading :limits) '(2 0)))
    (should (equal (plist-get reading :unlisted) "the folder can't be used"))
    (cl-loop for (key id state) in '((:jobs "ab12" runs) (:agents "cd34" starts))
             for list = (plist-get reading key)
             do (should (= 1 (length list)))
             do (should (equal (list "maria" id state 995 nil)
                               (mapcar (lambda (key) (plist-get (car list) key)) '(:account :id :state :since :agent)))))))

;; ====== THIS COMPUTER ======

(ert-deftest agent-workspace-remote-readings/this-computer ()
  "This computer is read while the pane is shown; once closed nothing is."
  (let ((project (agent-workspace-remote-test-project nil)))
    (agent-workspace-remote-test-readings--with nil project
      (agent-workspace-remote-test-wait
       (lambda () (cdr (plist-get (agent-workspace-remote-test-readings--row project nil) :history)))
       "This computer isn't read again")
      (let* ((row (agent-workspace-remote-test-readings--row project nil))
             (reading (plist-get row :reading)))
        (should-not (plist-get row :lost))
        (should (<= 0 (plist-get reading :cpu) 100))
        (should (< 0 (agent-workspace-remote--memory-percent reading) 101)))
      (should (= 1 (length (agent-workspace-remote-test-readings--processes))))
      ;; The pane closed without a word: the next tick ends it.
      (setq agent-workspace-remote-test-readings--shown nil)
      (agent-workspace-remote-test-wait #'agent-workspace-remote-test-readings--none "A process is left")
      (should-not (plist-get (gethash project agent-workspace-remote--readings) :timer)))))

;; ====== THE MACHINES ======

(ert-deftest agent-workspace-remote-readings/stopped-and-back ()
  "A machine that stops is lost, its last figures kept; it comes back."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project)))
      (agent-workspace-remote-test-readings--with (agent-workspace-remote-test-machine-path machine) project
        (agent-workspace-remote-test-readings--wait project "buildbox" :seen "The machine isn't read")
        (should (equal "Linux" (plist-get (plist-get (agent-workspace-remote-test-readings--row project "buildbox")
                                                     :reading)
                                          :system)))
        ;; Its stop is heard of once it's up again: it's tried 5 seconds later.
        (agent-workspace-remote-test-machine-restart machine)
        (agent-workspace-remote-test-readings--wait project "buildbox" :lost "The machine isn't lost")
        (let ((row (agent-workspace-remote-test-readings--row project "buildbox")))
          (should (plist-get row :seen))
          (should (plist-get row :history)))
        (should-not (plist-get (agent-workspace-remote-test-readings--row project nil) :lost))
        (agent-workspace-remote-test-wait
         (lambda () (not (plist-get (agent-workspace-remote-test-readings--row project "buildbox") :lost)))
         "The machine doesn't come back")))))

(ert-deftest agent-workspace-remote-readings/not-trusted ()
  "A machine you don't trust is listed, with no connection to it nor process.
Trusted, it's read."
  (let* ((ssh (agent-workspace-remote-test-machine-ssh))
         (project (agent-workspace-remote-test-project '(:buildbox (:host "host-a")))))
    (agent-workspace-remote-test-readings--with (plist-get ssh :path) project
      (agent-workspace-remote-test-readings--wait project nil :seen "This computer isn't read")
      (let ((row (agent-workspace-remote-test-readings--row project "buildbox")))
        (should row)
        (should-not (or (plist-get row :trusted) (plist-get row :process) (plist-get row :lost))))
      (should (= 0 (file-attribute-size (file-attributes (plist-get ssh :log)))))
      (agent-workspace-remote-test-trust project "buildbox")
      (agent-workspace-remote--readings-now project)
      (agent-workspace-remote-test-readings--wait project "buildbox" :lost "It isn't connected to")
      (should (string-match-p "can't be reached" (plist-get (agent-workspace-remote-test-readings--row project "buildbox")
                                                            :why)))
      (should (< 0 (file-attribute-size (file-attributes (plist-get ssh :log))))))))

(ert-deftest agent-workspace-remote-readings/silent ()
  "A machine that doesn't answer is lost, holding up neither Emacs nor another."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project)))
      (agent-workspace-remote-test-readings--with (agent-workspace-remote-test-machine-path machine) project
        (cl-letf (((symbol-value 'agent-workspace-remote--late) 3))
          (agent-workspace-remote-test-readings--wait project "buildbox" :seen "The machine isn't read")
          (agent-workspace-remote-test-jobs--network machine "down")
          (let ((own (plist-get (agent-workspace-remote-test-readings--row project nil) :seen))
                (longest 0))
            (agent-workspace-remote-test-wait
             (lambda ()
               (let ((start (float-time)))
                 (accept-process-output nil 0.01)
                 (setq longest (max longest (- (float-time) start))))
               (plist-get (agent-workspace-remote-test-readings--row project "buildbox") :lost))
             "The machine isn't lost")
            (should (< own (plist-get (agent-workspace-remote-test-readings--row project nil) :seen)))
            (should (< longest 1)))
          ;; Its processes are ended though it's silent.
          (agent-workspace-remote--readings-stop project)
          (agent-workspace-remote-test-wait #'agent-workspace-remote-test-readings--none "A process is left"))))))

(provide 'agent-workspace-remote-readings-tests)

;;; agent-workspace-remote-readings-tests.el ends here
