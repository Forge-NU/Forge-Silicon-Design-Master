;; Forge menu for Virtuoso (IC25.1): Edit this cell, Done editing, Share my
;; work, Get latest, Share library, Export netlist, Open Design Hub.
;;
;; Loaded by the workspace's .forge/forge.il (written by "forge setup"),
;; which the workspace .cdsinit loads. That file sets, before loading this one:
;;   ForgeMenuRepo       the project checkout
;;   ForgeMenuWorkspace  the workspace (Virtuoso's run folder)
;;   ForgeMenuForge      forge/bin/forge of the Forge tools in use
;;
;; The menu never runs Git or tools itself. Each item runs
;;   bash <ForgeMenuForge> --repo <ForgeMenuRepo> COMMAND ...
;; with ipcBeginProcess (Virtuoso stays responsive), collects stdout and
;; stderr, and shows the result in a dialog. Exit status 3 means a guard
;; refused (docs/dev/interfaces.md). The menu adds what only Virtuoso knows:
;; which cell is in the window, unsaved edits, and edit/read mode.
;;
;; Environment, for tests and admins:
;;   FORGE_MENU_CMD=CMD              run CMD instead of "bash <ForgeMenuForge>"
;;   FORGE_MENU_ASSUME_DEFAULTS=1    never prompt; take the default answers
;;
;; Every name starts with ForgeMenu. Reloading this file redefines the
;; functions but installs the menus only once per session. This is plain
;; SKILL (dynamic scope), so callbacks get their data from the job, never
;; from closures.

unless(boundp('ForgeMenuRepo) ForgeMenuRepo = nil)
unless(boundp('ForgeMenuWorkspace) ForgeMenuWorkspace = nil)
unless(boundp('ForgeMenuForge) ForgeMenuForge = nil)
unless(boundp('ForgeMenuInstalled) ForgeMenuInstalled = nil)
unless(boundp('ForgeMenuJobs) ForgeMenuJobs = makeTable('ForgeMenuJobs nil))
ForgeMenuBusy = nil   ; child id of the running command (one at a time)
ForgeMenuLast = nil   ; the last finished job: ->title ->args ->status ->out ->err ->message
unless(boundp('ForgeMenuDBoxCount) ForgeMenuDBoxCount = 0)
ForgeMenuAssumeDefaults = and(member(getShellEnvVar("FORGE_MENU_ASSUME_DEFAULTS") '("1" "t" "yes")) t)

;; ---------------------------------------------------------------- helpers

procedure(ForgeMenuShQuote(s)
  ;; One shell word: 'text', with each ' written as '\''.
  let((out)
    out = "'"
    foreach(ch parseString(s "")
      out = strcat(out if(ch == "'" "'\\''" ch)))
    strcat(out "'")))

procedure(ForgeMenuCommand(args)
  ;; The shell command line for: forge --repo <checkout> ARGS...
  let((prefix)
    prefix = getShellEnvVar("FORGE_MENU_CMD")
    unless(prefix && prefix != ""
      prefix = strcat("bash " ForgeMenuShQuote(ForgeMenuForge)))
    strcat(buildString(cons(prefix mapcar('ForgeMenuShQuote
                                         append(list("--repo" ForgeMenuRepo) args)))
                       " ")
           " </dev/null")))

procedure(ForgeMenuTrim(s)
  ;; Drop leading and trailing blank lines and spaces.
  let((lines)
    lines = parseString(s "\n")
    lines = setof(l lines rexMatchp("[^ \t]" l))
    buildString(lines "\n")))

procedure(ForgeMenuTail(s n)
  ;; The last N lines of S.
  let((lines len)
    lines = parseString(ForgeMenuTrim(s) "\n")
    len = length(lines)
    when(len > n lines = nthcdr(len - n lines))
    buildString(lines "\n")))

procedure(ForgeMenuGraphic()
  fboundp('hiGraphicMode) && hiGraphicMode() && hiGetCIWindow() && t)

procedure(ForgeMenuShow(title text kind)
  ;; Show TEXT in a dialog (KIND: info, warning, error) and in the CIW.
  printf("Forge: %s\n%s\n" title text)
  when(ForgeMenuGraphic()
    ForgeMenuDBoxCount = ForgeMenuDBoxCount + 1
    errset(hiDisplayAppDBox(
      ?name concat("ForgeMenuDBox" ForgeMenuDBoxCount)
      ?dboxBanner strcat("Forge: " title)
      ?dboxText text
      ?dialogType case(kind (error hicErrorDialog) (warning hicWarningDialog)
                            (t hicInformationDialog))
      ?dialogStyle 'modeless
      ?buttonLayout 'Close) t))
  t)

procedure(ForgeMenuAskText(title prompt default)
  ;; Ask for one line of text; nil when cancelled.
  let((form ok value)
    if(ForgeMenuAssumeDefaults || !ForgeMenuGraphic() then default
    else
      form = hiCreateAppForm(
        ?name 'ForgeMenuAskTextForm
        ?formTitle strcat("Forge: " title)
        ?fields list(hiCreateStringField(?name 'answer ?prompt prompt ?value default))
        ?buttonLayout 'OKCancel)
      ok = hiDisplayForm(form)
      value = form->answer->value
      when(ok && value && rexMatchp("[^ \t]" value) value))))

procedure(ForgeMenuAskChoice(title prompt choices)
  ;; Pick one of CHOICES (strings); nil when cancelled.
  let((form ok)
    if(ForgeMenuAssumeDefaults || !ForgeMenuGraphic() then car(choices)
    else
      form = hiCreateAppForm(
        ?name 'ForgeMenuAskChoiceForm
        ?formTitle strcat("Forge: " title)
        ?fields list(hiCreateCyclicField(?name 'answer ?prompt prompt
                                         ?choices choices ?value car(choices)))
        ?buttonLayout 'OKCancel)
      ok = hiDisplayForm(form)
      when(ok form->answer->value))))

;; ------------------------------------------------------ cells and windows

procedure(ForgeMenuLibPath(lib)
  let((dd) dd = ddGetObj(lib) dd && simplifyFilename(dd~>readPath)))

procedure(ForgeMenuIsShared(lib)
  ;; t when LIB is one of the project's shared libraries (analog/libs).
  let((path root)
    path = ForgeMenuLibPath(lib)
    root = strcat(simplifyFilename(ForgeMenuRepo) "/analog/libs/")
    path && strncmp(strcat(path "/") root strlen(root)) == 0))

procedure(ForgeMenuIsMine(lib)
  ;; t when LIB is a private library in the workspace (not shared yet).
  let((path root)
    path = ForgeMenuLibPath(lib)
    root = ForgeMenuWorkspace && strcat(simplifyFilename(ForgeMenuWorkspace) "/")
    path && root && strncmp(path root strlen(root)) == 0 && !ForgeMenuIsShared(lib)))

procedure(ForgeMenuWindowCV(w)
  ;; The cellview edited in design window W (the descended cell when
  ;; editing in place), or nil.
  when(w && w != hiGetCIWindow()
    car(errset(deGetEditCellView(w))) || car(errset(deGetCellView(w)))))

procedure(ForgeMenuCurrentCV(w)
  ForgeMenuWindowCV(w || hiGetCurrentWindow()))

procedure(ForgeMenuCellCVs(lib cell)
  setof(cv dbGetOpenCellViews() cv~>libName == lib && cv~>cellName == cell))

procedure(ForgeMenuUnsaved(cvs)
  setof(cv cvs cv~>modifiedButNotSaved))

procedure(ForgeMenuNames(cvs)
  buildString(mapcar(lambda((cv) sprintf(nil "  %s/%s/%s" cv~>libName cv~>cellName cv~>viewName))
                     cvs) "\n"))

procedure(ForgeMenuInMode(cv mode)
  cv~>mode == mode || (mode == "a" && cv~>mode == "w"))

procedure(ForgeMenuSetMode(cv mode)
  ;; Switch CV to MODE ("a" edit, "r" read): through the windows showing
  ;; it, else by reopening. Returns t when CV ends up in MODE. Nothing is
  ;; done when it already is (geChangeEditMode would ask a modal question).
  let((shown)
    unless(ForgeMenuInMode(cv mode)
      foreach(w hiGetWindowList()
        when(ForgeMenuWindowCV(w) == cv || car(errset(deGetCellView(w))) == cv
          shown = t
          errset(geChangeEditMode(mode w))))
      unless(shown errset(dbReopen(cv mode))))
    ForgeMenuInMode(cv mode)))

procedure(ForgeMenuSetModes(cvs mode)
  ;; Switch each of CVS to MODE; returns those that switched.
  setof(cv cvs ForgeMenuSetMode(cv mode)))

;; ------------------------------------------------------- running commands

procedure(ForgeMenuRun(title args @key onDone data (quiet nil) (exclusive t))
  ;; Run forge ARGS... in the background. ONDONE (the name of a function of
  ;; the job; job->data is DATA) runs when it exits, before the result is
  ;; shown; it may set job->note. QUIET: no dialog on
  ;; success. EXCLUSIVE: refuse while another exclusive command runs.
  ;; Returns the child id, or nil if nothing was started.
  let((child)
    cond(
      (!ForgeMenuRepo || !ForgeMenuForge && !getShellEnvVar("FORGE_MENU_CMD")
        ForgeMenuShow(title "This Virtuoso was not started from a Forge workspace, so the\nForge menu does not know your project. Start Virtuoso from the\nDesign Hub or with: forge launch virtuoso" 'error)
        nil)
      (exclusive && ForgeMenuBusy
        ForgeMenuShow(title sprintf(nil "Forge is still busy with: %s\nWait for its message, then try again."
                                    ForgeMenuJobs[ForgeMenuBusy]->title) 'warning)
        nil)
      (t
        printf("Forge: %s ...\n" title)
        child = ipcBeginProcess(ForgeMenuCommand(args) "" 'ForgeMenuOnOut 'ForgeMenuOnErr 'ForgeMenuOnExit)
        if(child then
          ForgeMenuJobs[child] = list(nil 'title title 'args args 'out "" 'err "" 'status nil
                                      'onDone onDone 'data data 'quiet quiet
                                      'exclusive exclusive 'note nil)
          when(exclusive ForgeMenuBusy = child)
        else
          ForgeMenuShow(title "Could not start the forge command." 'error))
        child))))

procedure(ForgeMenuOnOut(child data)
  let((job) job = ForgeMenuJobs[child] when(job job->out = strcat(job->out data))))

procedure(ForgeMenuOnErr(child data)
  let((job) job = ForgeMenuJobs[child] when(job job->err = strcat(job->err data))))

procedure(ForgeMenuOnExit(child status)
  let((job)
    job = ForgeMenuJobs[child]
    remove(child ForgeMenuJobs)
    when(ForgeMenuBusy == child ForgeMenuBusy = nil)
    when(job
      job->status = status
      when(job->onDone errset(funcall(job->onDone job) t))
      job->message = ForgeMenuMessage(job)
      ForgeMenuLast = job
      unless(job->quiet && status == 0
        ForgeMenuShow(job->title job->message
                      cond((status == 0 'info) (status == 3 'warning) (t 'error)))))))

procedure(ForgeMenuMessage(job)
  ;; What the dialog says. forge writes messages for people on stderr.
  let((err out text)
    err = ForgeMenuTail(job->err 30)
    out = ForgeMenuTail(job->out 15)
    text = cond(
      ((job->status == 0)
        strcat("Done.\n" if(out != "" strcat("\n" out) "") if(err != "" strcat("\n" err) "")))
      ((job->status == 3)
        strcat("Forge refused this, to protect your team's work:\n\n"
               if(err != "" err out)))
      (t
        sprintf(nil "It did not work (forge exit status %L).\n\n%s" job->status
                if(err != "" err if(out != "" out "(no message)")))))
    if(job->note strcat(text "\n\n" job->note) text)))

;; ----------------------------------------------------------------- items

procedure(ForgeMenuNeedCell(title w)
  ;; The current window's cellview, or nil after telling the user why not.
  let((cv)
    cv = ForgeMenuCurrentCV(w)
    unless(cv
      ForgeMenuShow(title "Open the cell in a schematic or layout window first, then use\nthe Forge menu of that window." 'warning))
    cv))

procedure(ForgeMenuNeedShared(title cv)
  ;; t when CV's library is shared; otherwise explain.
  if(ForgeMenuIsShared(cv~>libName) then t
  else
    ForgeMenuShow(title sprintf(nil "%s is your private library (not in the project yet), so its\ncells need no claim: edit them freely. To give it to the team:\nForge > Share library."
                                cv~>libName) 'info)
    nil))

procedure(ForgeMenuEditCell(@optional w)
  ;; Claim the cell (forge cell edit), then reopen it for editing.
  let((title cv)
    title = "Edit this cell"
    cv = ForgeMenuNeedCell(title w)
    when(cv && ForgeMenuNeedShared(title cv)
      ForgeMenuRun(title list("cell" "edit" strcat(cv~>libName "/" cv~>cellName))
        ?onDone 'ForgeMenuAfterEdit ?data list(cv~>libName cv~>cellName)))))

procedure(ForgeMenuAfterEdit(job)
  let((lib cell)
    lib = car(job->data) cell = cadr(job->data)
    when(job->status == 0
      job->note = if(ForgeMenuSetModes(ForgeMenuCellCVs(lib cell) "a")
                     sprintf(nil "%s/%s is open for editing." lib cell)
                     "Reopen it for editing with File > Make Editable."))))

procedure(ForgeMenuDoneEditing(@optional w)
  ;; Share the cell's saved changes and release the claim (forge cell done
  ;; --share). Virtuoso's edit lock is released first; if forge does not
  ;; succeed, the cell goes back to edit mode.
  let((title cv lib cell cvs unsaved msg switched)
    title = "Done editing"
    cv = ForgeMenuNeedCell(title w)
    when(cv && ForgeMenuNeedShared(title cv)
      lib = cv~>libName cell = cv~>cellName
      cvs = ForgeMenuCellCVs(lib cell)
      unsaved = ForgeMenuUnsaved(cvs)
      cond(
        (unsaved
          ForgeMenuShow(title sprintf(nil "Save your changes first (File > Save):\n%s" ForgeMenuNames(unsaved)) 'warning) nil)
        ((msg = ForgeMenuAskText(title "Describe your change" sprintf(nil "Update %s/%s" lib cell)))
          switched = ForgeMenuSetModes(setof(c cvs c~>mode != "r") "r")
          ForgeMenuRun(title list("cell" "done" strcat(lib "/" cell) "--share" "-m" msg)
            ?onDone 'ForgeMenuAfterDone ?data list(lib cell switched)))))))

procedure(ForgeMenuAfterDone(job)
  if(job->status == 0 then
    job->note = sprintf(nil "%s/%s is released; it is read-only for you now."
                        car(job->data) cadr(job->data))
  else
    ForgeMenuSetModes(caddr(job->data) "a")))

procedure(ForgeMenuCheckoutCVs()
  setof(cv dbGetOpenCellViews() ForgeMenuIsShared(cv~>libName)))

procedure(ForgeMenuRestoreEdit(job)
  ;; Back to edit mode for the cellviews switched to read mode before the command.
  ForgeMenuSetModes(job->data "a"))

procedure(ForgeMenuShareWork(@optional w)
  ;; Commit and push all saved changes (forge sync share).
  let((title cvs unsaved msg switched cur)
    title = "Share my work"
    cvs = ForgeMenuCheckoutCVs()
    unsaved = ForgeMenuUnsaved(cvs)
    cur = ForgeMenuCurrentCV(w)
    cond(
      (unsaved
        ForgeMenuShow(title sprintf(nil "Save these first (File > Save), then share:\n%s" ForgeMenuNames(unsaved)) 'warning) nil)
      ((msg = ForgeMenuAskText(title "Describe your change"
                               if(cur && ForgeMenuIsShared(cur~>libName)
                                  sprintf(nil "Update %s/%s" cur~>libName cur~>cellName)
                                  "Update designs")))
        ;; Release Virtuoso's edit locks while forge shares, then restore.
        switched = ForgeMenuSetModes(setof(c cvs c~>mode != "r") "r")
        ForgeMenuRun(title list("sync" "share" "-m" msg)
          ?onDone 'ForgeMenuRestoreEdit ?data switched)))))

procedure(ForgeMenuGetLatest(@optional w)
  ;; Bring in the team's changes (forge sync pull) and refresh open cells.
  let((title cvs unsaved)
    title = "Get latest"
    cvs = ForgeMenuCheckoutCVs()
    unsaved = ForgeMenuUnsaved(cvs)
    if(unsaved then
      ForgeMenuShow(title sprintf(nil "Save these first (File > Save), then get the latest:\n%s" ForgeMenuNames(unsaved)) 'warning) nil
    else
      ForgeMenuRun(title list("sync" "pull")
        ?onDone 'ForgeMenuAfterPull
        ?data ForgeMenuSetModes(setof(c cvs c~>mode != "r") "r")))))

procedure(ForgeMenuAfterPull(job)
  ;; Exit 3: a cell open here would be rewritten (forge's message says which).
  ;; Exit 1 with a conflict: choosing mine/theirs happens in the Hub.
  when(job->status == 1 && rexMatchp("[Cc]onflict" strcat(job->err job->out))
    job->note = "To choose which version to keep (mine or theirs), use\nForge > Open Design Hub, Sync tab.")
  when(job->status == 0
    ddUpdateLibList()
    foreach(cv ForgeMenuCheckoutCVs()
      when(cv~>mode == "r" errset(dbRefreshCellView(cv)))))
  ForgeMenuRestoreEdit(job))

procedure(ForgeMenuShareLib(@optional w)
  ;; Move a private workspace library into the project (forge analog share-lib).
  let((title cur libs lib open)
    title = "Share library"
    cur = ForgeMenuCurrentCV(w)
    libs = sort(mapcar(lambda((l) l~>name)
                       setof(l ddGetLibList() ForgeMenuIsMine(l~>name)))
                'alphalessp)
    lib = cond(
      ((cur && ForgeMenuIsShared(cur~>libName))
        ForgeMenuShow(title sprintf(nil "%s is already shared with the project." cur~>libName) 'info)
        nil)
      ((cur && member(cur~>libName libs)) cur~>libName)
      ((null libs)
        ForgeMenuShow(title "You have no private libraries in this workspace.\nCreate one in Library Manager (File > New > Library) first." 'info)
        nil)
      (t ForgeMenuAskChoice(title "Library to share" libs)))
    when(lib
      open = setof(cv dbGetOpenCellViews() cv~>libName == lib)
      if(open then
        ForgeMenuShow(title sprintf(nil "Close these cells of %s first (it is about to move):\n%s"
                                    lib ForgeMenuNames(open)) 'warning) nil
      else
        ForgeMenuRun(title list("analog" "share-lib" ForgeMenuLibPath(lib))
          ?onDone 'ForgeMenuAfterShareLib)))))

procedure(ForgeMenuAfterShareLib(job)
  ;; Re-read cds.lib whatever happened: forge may have moved the library
  ;; before it failed, and a stale list loses it.
  ddUpdateLibList()
  when(job->status == 0
    job->note = "Next: Forge > Share my work, so your team gets it."))

procedure(ForgeMenuExportNetlist(@optional w)
  ;; Write analog/netlists/LIB/CELL.scs (forge analog export-netlist).
  let((title cv)
    title = "Export netlist"
    cv = ForgeMenuNeedCell(title w)
    when(cv && ForgeMenuNeedShared(title cv)
      if(cv~>modifiedButNotSaved then
        ForgeMenuShow(title "Save the cell first (File > Save); the netlist is made from the saved copy." 'warning) nil
      else
        ForgeMenuRun(title list("analog" "export-netlist" cv~>libName cv~>cellName "schematic"))))))

procedure(ForgeMenuOpenHub(@optional w)
  ;; Start the Design Hub; only a failure shows a message.
  ForgeMenuRun("Open Design Hub" list("gui") ?quiet t ?exclusive nil))

;; ------------------------------------------------------------------ menus

;; Each item function returns the child id of the forge command it started, or nil.
ForgeMenuItems = list(
  list("Edit this cell"   "ForgeMenuEditCell()")
  list("Done editing"     "ForgeMenuDoneEditing()")
  list("Share my work"    "ForgeMenuShareWork()")
  list("Get latest"       "ForgeMenuGetLatest()")
  list("Share library"    "ForgeMenuShareLib()")
  list("Export netlist"   "ForgeMenuExportNetlist()")
  list("Open Design Hub"   "ForgeMenuOpenHub()"))

procedure(ForgeMenuBuild(prefix)
  ;; A new "Forge" pulldown menu; PREFIX keeps the handles unique per window type.
  let((n items)
    n = 0
    items = foreach(mapcar spec ForgeMenuItems
      n = n + 1
      hiCreateMenuItem(?name concat(prefix "Item" n) ?itemText car(spec) ?callback cadr(spec)))
    hiCreatePulldownMenu(concat(prefix "Menu") "Forge" items)))

procedure(ForgeMenuWindowTrigger(args)
  ;; deRegUserTriggers menu trigger: the menus to add to a new design window.
  list(ForgeMenuBuild('ForgeMenuWin)))

procedure(ForgeMenuInstall()
  ;; Add the menu to the CIW and to schematic, symbol and layout windows.
  ;; IC25.1 keeps every registered user trigger, so others' menus stay.
  unless(ForgeMenuInstalled
    ForgeMenuInstalled = t
    foreach(viewType '("schematic" "schematicSymbol" "maskLayout")
      deRegUserTriggers(viewType nil 'ForgeMenuWindowTrigger))
    when(hiGetCIWindow()
      ;; Virtuoso builds the CIW banner after .cdsinit, which would drop a
      ;; menu inserted now; ciwMenuInit builds it first (only once).
      when(fboundp('ciwMenuInit) errset(ciwMenuInit() t))
      ;; A large position puts it last, before Help.
      errset(hiInsertBannerMenu(hiGetCIWindow() ForgeMenuBuild('ForgeMenuCiw) 100) t)))
  t)

ForgeMenuInstall()
