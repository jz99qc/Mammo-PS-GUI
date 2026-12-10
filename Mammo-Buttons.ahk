#Requires AutoHotkey v2.0
#SingleInstance Force
; @@MAMMO-AUTOUPDATE@@  <- marker line. The updater refuses any downloaded script without it.
#Include UIA-v2.ahk                ; UIA-v2.ahk must be in the same folder as this script
#Include OCR.ahk                   ; OCR.ahk must be in the same folder as this script (used by Reset)

AppVersion := "0.2.2"              ; shown at the bottom right of the window. On every release, bump this
                                   ; AND Mammo-Buttons-version.txt in the repository to the same number.

; ============================================================
;  UPDATES FROM GITHUB
; ============================================================
; Checked once at startup (and with the "Check for updates" button). Reads the copies
; published to GitHub Pages (github.io) by .github/workflows/pages.yml. The hospital
; network blocks raw.githubusercontent.com. Never use api.github.com (rate-limited for
; the shared hospital IP).
;
; USEFUL ADDRESSES (copy from here to test in a browser on a work PC)
;   Update site - what the script reads (version files show a number; .ahk files may download):
;     https://jz99qc.github.io/Mammo-PS-GUI/main/Mammo-Buttons-version.txt
;     https://jz99qc.github.io/Mammo-PS-GUI/dev/Mammo-Buttons-version.txt
;     https://jz99qc.github.io/Mammo-PS-GUI/main/Mammo-Buttons.ahk
;     https://jz99qc.github.io/Mammo-PS-GUI/dev/Mammo-Buttons.ahk
;   Manual download, if the updater can't be used (ZIP of the whole project):
;     https://github.com/jz99qc/Mammo-PS-GUI   (green Code button > Download ZIP)
;     https://codeload.github.com/jz99qc/Mammo-PS-GUI/zip/refs/heads/main
;     https://codeload.github.com/jz99qc/Mammo-PS-GUI/zip/refs/heads/dev
;   Blocked on the hospital network as of 2026-12-10 (to re-test now and then):
;     https://raw.githubusercontent.com/jz99qc/Mammo-PS-GUI/main/Mammo-Buttons-version.txt
GitHubUser     := "jz99qc"
GitHubRepo     := "Mammo-PS-GUI"
GitHubScript   := "Mammo-Buttons.ahk"   ; this script's file name in the repository
; Branch to update from: "main" (production) unless a settings file next to the script
; says otherwise, e.g. Mammo-Buttons.ini containing:
;   [Update]
;   Branch=dev
SettingsFile   := A_ScriptDir "\Mammo-Buttons.ini"
UpdateBranch   := IniRead(SettingsFile, "Update", "Branch", "main")
PagesBaseUrl   := "https://" GitHubUser ".github.io/" GitHubRepo "/"   ; + "<branch>/<file>"
UpdateBaseUrl  := PagesBaseUrl UpdateBranch "/"
RemoteVersion  := ""               ; newer version found on GitHub ("" = none)
HttpErrorShort := ""               ; why the last download failed: short code for the status line
HttpErrorFull  := ""               ; ... and the full Windows message (shown on a manual check)

PSMatch := "ahk_exe Nuance.PowerScribe360.exe"

StepDelay := 200                   ; starting ms pause after each field is filled, so PowerScribe
                                   ; finishes before the next field starts (changeable in the window)
DelayStep := 100, DelayMin := 100, DelayMax := 2000   ; -/+ buttons change it by 100 ms, 100-2000

#!Esc::ExitApp                     ; Win+Alt+Esc to quit

; ============================================================
;  FIELD NAMES AND CHOICES (exactly as UIA shows them)
; ============================================================
DensityField := "Breast Density"
Densities := [
    ; [button label, pick list choice]
    ["Fatty",     "fatty"],
    ["Scattered", "scattered"],
    ["Hetero",    "hetero"],
    ["Extreme",   "extreme"]
]

RiskField := "TC"
RiskLevels := [
    ; [column label, pick list choice]
    ["Average", "average"],
    ["High",    "elevated"],
    ["No calc", "no calculation"]
]

AssessmentField := "Breast Assessment"

; NOTE: Findings is not edited by any button (all rows use Findings: "").
; The PowerScribe template's Findings section has since changed, so this field
; name is out of date. To edit Findings again, first update this to match the
; current template (check the field name with UIA Viewer).
FindingsField := "There are no suspicious masses, calcifications, or areas of architectural distortion."

RecField := "Breast Laterality Recommendation"
RecChoice := "Screening Mamm Bilat 1 Year"

ComparisonField := "Comparison"   ; PowerScribe comparison field (non-strict pick list;
                                  ; the script pastes text over it, never picks a choice)

; ============================================================
;  EPIC (for the date of the most recent prior mammogram)
; ============================================================
EpicMatch      := "Hyperspace ahk_class Chrome_WidgetWin_1"
EpicExamClass  := "sectionTitle"   ; exam names have this in their ClassName
EpicDatePrefix := "Ended on "      ; date text looks like "Ended on 10/22/2025"
EpicExamWord   := "MAM"            ; exam name must contain this (any capitalization)

; ============================================================
;  RESET TEMPLATE (Insert > AutoText > AutoText > "RG Screening Mammo [P]")
; ============================================================
; The template list is not visible to UIA, so it is read from the screen with OCR.
; A line counts only if "RG Screening Mammo" is followed by nothing but a bracketed
; P or S. OCR often misreads the brackets (as I, l, |, 1, ( etc.), so those are allowed.
TemplateRegex := "i)^\s*RG\s*Screening\s*Mammo\s*[\[\(\{|Il1!]?\s*([PS])\s*[\]\)\}|Il1!]?\s*$"
TemplateLetter := "P"              ; the [P] template; backup = upper of two matches ([P] sorts before [S])

; ============================================================
;  ROWS (one row of 12 buttons per exam type)
; ============================================================
;   Label      = row title in the GUI
;   Assessment = Breast Assessment choice
;   Rec        = Breast Laterality Recommendation choice ("" = leave at default)
;   Findings   = text to paste over the findings field ("" = leave the default text)
;   Primary    = true for the most-used row (larger buttons, green label, divider below)
Rows := [
    {Label: "NEGATIVE",                   Assessment: "1", Rec: RecChoice, Primary: true, Findings: ""},
    {Label: "Benign - BIR 2",             Assessment: "2", Rec: RecChoice, Findings: ""},
    {Label: "Needs more imaging - BIR 0", Assessment: "0", Rec: "",        Findings: ""}
]

; ============================================================
;  GUI: for each row, one column per risk level, 4 density buttons in each
; ============================================================
; +E0x08000000 = clicking a button does not take focus away from PowerScribe
; (No +ToolWindow, so the window has a minimize button and a taskbar button to restore it)
; +Resize -MaximizeBox: the height can be changed by dragging the top/bottom edge (the
; width is held fixed, see OnGetMinMaxInfo). +0x200000 (WS_VSCROLL) = vertical scroll bar,
; shown only when the window is shorter than its contents.
MammoGui := Gui("+AlwaysOnTop +MinimizeBox +Resize -MaximizeBox +0x200000 +E0x08000000", "Mammo Helper")   ; short title: fits the narrow window
MammoGui.OnEvent("Close", (*) => ExitApp())

; Invisible zero-size button, added first, so Windows gives keyboard focus to
; it instead of a real button (a focused real button ignores clicks here).
MammoGui.Add("Button", "x0 y0 w0 h0")

ButtonActions := Map()              ; button handle -> what that button does

; Look of the most-used row vs. the other rows
PrimaryStyle := {LabelFont: "bold s12 c006400", HeaderFont: "bold s9", BtnFont: "norm s10", BtnH: 34}
OtherStyle   := {LabelFont: "bold s12 c000000", HeaderFont: "bold s8 c808080", BtnFont: "norm s8", BtnH: 22}

HighlightColor := "81C784"          ; medium green box behind Negative / Average risk

ColW := 75                         ; width of one risk column
RowW := ColW * 3 + 20
rowTop := 10
for row in Rows {
    isPrimary := row.HasOwnProp("Primary") && row.Primary
    st := isPrimary ? PrimaryStyle : OtherStyle

    if isPrimary {
        ; thick dark bar above the main row
        AddLine(rowTop, 10, "404040")
        rowTop += 16
    }

    ; thin line, row label, thin line
    AddLine(rowTop, 1, "000000")
    MammoGui.SetFont(st.LabelFont)
    label := MammoGui.Add("Text", "x10 y" (rowTop + 4) " w" RowW, row.Label)
    label.GetPos(, &ly, , &lh)
    AddLine(ly + lh + 2, 1, "000000")
    ly += 4                        ; push the column headers below the line

    for i, risk in RiskLevels {
        x := 10 + (i - 1) * (ColW + 10)
        MammoGui.SetFont("norm cDefault")
        MammoGui.SetFont(st.HeaderFont)
        hdrBg := (isPrimary && i = 1) ? " Background" HighlightColor : ""   ; match the colored box
        hdr := MammoGui.Add("Text", "x" x " y" (ly + lh + 2) " w" ColW " Center" hdrBg, risk[1])
        MammoGui.SetFont("norm cDefault")
        MammoGui.SetFont(st.BtnFont)
        for density in Densities {
            ; -Tabstop: real buttons never take keyboard focus
            btn := MammoGui.Add("Button", "x" x " y+4 w" ColW " h" st.BtnH " -Tabstop", density[1])
            ButtonActions[btn.Hwnd] := FillExam.Bind(row, density[2], risk[2])
        }

        ; Main row, first column: colored box behind the header and its 4 buttons
        if isPrimary && (i = 1) {
            hdr.GetPos(, &hy)
            btn.GetPos(, &by, , &bh)
            AddPanel(x - 5, hy - 2, ColW + 10, (by + bh + 5) - (hy - 2), HighlightColor)
        }
    }
    btn.GetPos(, &by, , &bh)
    rowTop := by + bh + 12

    if isPrimary {
        ; thick dark bar below the main row
        AddLine(rowTop + 4, 10, "404040")
        rowTop += 30
    }
}

; Draws a colored box that sits BEHIND the buttons it overlaps
AddPanel(x, y, w, h, color) {
    global MammoGui
    ; +0x4000000 (WS_CLIPSIBLINGS) keeps the box from painting over the buttons
    panel := MammoGui.Add("Text", "x" x " y" y " w" w " h" h " Background" color " +0x4000000")
    ; move it to the back so the buttons draw on top (1 = HWND_BOTTOM, 0x13 = no move/size/activate)
    DllCall("SetWindowPos", "Ptr", panel.Hwnd, "Ptr", 1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
}

; Draws a solid horizontal line across the window (y position, thickness, color)
AddLine(y, thickness, color) {
    global MammoGui, RowW
    MammoGui.Add("Text", "x10 y" y " w" RowW " h" thickness " Background" color)
}
MammoGui.SetFont("norm cDefault")

; On/off toggle for filling the comparison date from Epic (starts on, not remembered)
EpicToggle := MammoGui.Add("Checkbox", "x10 y" rowTop " -Tabstop Checked", "Fill comparison date from Epic")
ButtonActions[EpicToggle.Hwnd] := (*) => (EpicToggle.Value := !EpicToggle.Value)

; On/off toggle: if a field can't be found, click "Fields" in the sidebar and retry (starts on)
FieldsToggle := MammoGui.Add("Checkbox", "x10 y+6 -Tabstop Checked", "Auto-recover from fields error")
ButtonActions[FieldsToggle.Hwnd] := (*) => (FieldsToggle.Value := !FieldsToggle.Value)

; Field delay: shown value with - / + buttons (the window never takes keyboard focus,
; so a typed box wouldn't work). Not remembered between restarts.
DelayText := MammoGui.Add("Text", "x10 y+8 w170", "Delay between fields: " StepDelay " ms")
DelayDown := MammoGui.Add("Button", "x+5 yp-4 w28 -Tabstop", "-")
DelayUp   := MammoGui.Add("Button", "x+4 yp w28 -Tabstop", "+")
ButtonActions[DelayDown.Hwnd] := (*) => ChangeDelay(-DelayStep)
ButtonActions[DelayUp.Hwnd]   := (*) => ChangeDelay(DelayStep)

HalfW := (RowW - 10) // 2           ; width of a half-width button (two per line)

; Reset button: replaces the whole report with the template (asks first)
ResetBtn := MammoGui.Add("Button", "x10 y+10 w" HalfW " -Tabstop", "Reset report")
ButtonActions[ResetBtn.Hwnd] := ResetReport

; Help button: shows a short summary of how the script works
HelpBtn := MammoGui.Add("Button", "x+10 yp w" HalfW " -Tabstop", "Help")
ButtonActions[HelpBtn.Hwnd] := ShowHelp

; Check for updates button (manual check), on its own line
CheckBtn := MammoGui.Add("Button", "x10 y+6 w" RowW " -Tabstop", "Check for updates")
; Ctrl+click (testers): switch to test versions (dev) instead, see SwitchToDev
ButtonActions[CheckBtn.Hwnd] := (*) => (GetKeyState("Ctrl") && UpdateBranch = "main") ? SwitchToDev() : CheckForUpdate(true)

; Update status line (one short line), version number, and Update button (bottom right, small)
MammoGui.SetFont("s8 c606060")
UpdateStatus := MammoGui.Add("Text", "x10 y+10 w" RowW " Right", "Checking for updates...")
VersionText := MammoGui.Add("Text", "x10 y+2 w" RowW " Right", "v" AppVersion)   ; version, small, below the status
                                   ; (after each check: + " - dev/main/old", see ShowCodeSource)
MammoGui.SetFont("norm cDefault")
UpdateBtn := MammoGui.Add("Button", "x" (10 + RowW - HalfW) " y+4 w" HalfW " -Tabstop Hidden", "Update script")
ButtonActions[UpdateBtn.Hwnd] := InstallUpdate

; "Return to main" button (bottom left): only for testers following another branch
; (e.g. Branch=dev in the ini). Switches back to the released version, even if older.
ReturnBtn := MammoGui.Add("Button", "x10 yp w" HalfW " -Tabstop" (UpdateBranch = "main" ? " Hidden" : ""), "Return to main")
ButtonActions[ReturnBtn.Hwnd] := ReturnToMain

; Size the window explicitly so the hidden Update button still has room when it appears.
; The width includes room for the scroll bar, so nothing is covered when it appears.
UpdateBtn.GetPos(, &uy, , &uh)
; Scrolling state (see RESIZING AND SCROLLING below), in screen pixels. Must be set
; before the window is shown.
ScrollY := 0                       ; how far the contents are scrolled down
ContentH := 0                      ; full height of the contents (client area)
FixedOuterW := 0                   ; window width, held fixed while resizing
MaxOuterH := 0, MinOuterH := 0     ; tallest / shortest the window may be dragged
DpiScale   := A_ScreenDPI / 96      ; GUI units -> screen pixels
ScrollBarW := SysGet(2)             ; SM_CXVSCROLL, in pixels
MammoGui.Show("NoActivate w" (RowW + 20 + Round(ScrollBarW / DpiScale)) " h" (uy + uh + 10))
SetupScrolling(Round((uy + uh + 10) * DpiScale), Round((RowW + 20) * DpiScale))
SetTimer(() => CheckForUpdate(false), -500)   ; check once, right after the window appears

; ============================================================
;  RESIZING AND SCROLLING (height only)
; ============================================================
; AutoHotkey windows don't scroll on their own, so this moves the controls up/down
; with ScrollWindow and keeps the scroll bar in step. All values are screen pixels.

; contentPx = full height of the contents; clientPx = width the contents need
; (left margin + columns + right margin), not counting the scroll bar.
SetupScrolling(contentPx, clientPx) {
    global MammoGui, ContentH, FixedOuterW, MaxOuterH, MinOuterH, DpiScale, ScrollBarW
    ContentH := contentPx
    UpdateScrollBar()                        ; settles whether the bar is showing

    ; Measure the real window: Windows may have shown the scroll bar while the window
    ; was being created, which throws off the width set by Show.
    WinGetPos(, , &ow, &oh, MammoGui.Hwnd)
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", MammoGui.Hwnd, "Ptr", rc)
    barShown := WinGetStyle(MammoGui.Hwnd) & 0x200000          ; WS_VSCROLL = bar visible
    frameW := ow - NumGet(rc, 8, "Int") - (barShown ? ScrollBarW : 0)   ; borders only
    frameH := oh - NumGet(rc, 12, "Int")     ; title bar + borders
    FixedOuterW := frameW + clientPx + ScrollBarW   ; contents + room for the bar
    MaxOuterH := frameH + ContentH           ; can't be made taller than the contents
    MinOuterH := frameH + Round(100 * DpiScale)

    OnMessage(0x0024, OnGetMinMaxInfo)       ; WM_GETMINMAXINFO: limits while dragging an edge
    OnMessage(0x0115, OnVScroll)             ; WM_VSCROLL: scroll bar clicks and drags
    OnMessage(0x020A, OnMouseWheel)          ; WM_MOUSEWHEEL
    MammoGui.OnEvent("Size", OnGuiSize)
    WinMove(, , FixedOuterW, , MammoGui.Hwnd)   ; apply the exact width
    UpdateScrollBar()
}

; Keeps the width fixed and the height between MinOuterH and MaxOuterH
OnGetMinMaxInfo(wParam, lParam, msg, hwnd) {
    global MammoGui, FixedOuterW, MaxOuterH, MinOuterH
    if (hwnd != MammoGui.Hwnd || !FixedOuterW)
        return
    NumPut("Int", FixedOuterW, "Int", MinOuterH, lParam, 24)   ; ptMinTrackSize
    NumPut("Int", FixedOuterW, "Int", MaxOuterH, lParam, 32)   ; ptMaxTrackSize
    return 0
}

OnGuiSize(guiObj, minMax, w, h) {
    if (minMax != -1)              ; ignore minimizing
        UpdateScrollBar()
}

; Sets the scroll bar to match the current window height. Windows hides the bar
; by itself when everything fits.
UpdateScrollBar() {
    global MammoGui, ScrollY, ContentH
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", MammoGui.Hwnd, "Ptr", rc)
    clientH := NumGet(rc, 12, "Int")
    maxY := Max(0, ContentH - clientH)
    if (ScrollY > maxY)            ; window got taller: bring hidden contents back into view
        ScrollTo(maxY)
    si := Buffer(28, 0)            ; SCROLLINFO
    NumPut("UInt", 28, "UInt", 0x7, "Int", 0, "Int", ContentH - 1, "UInt", clientH, "Int", ScrollY, si)   ; SIF_RANGE|SIF_PAGE|SIF_POS
    DllCall("SetScrollInfo", "Ptr", MammoGui.Hwnd, "Int", 1, "Ptr", si, "Int", true)        ; 1 = SB_VERT
}

; Scrolls the contents so that position y is at the top of the window
ScrollTo(y) {
    global MammoGui, ScrollY, ContentH
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", MammoGui.Hwnd, "Ptr", rc)
    y := Max(0, Min(y, ContentH - NumGet(rc, 12, "Int")))
    if (y = ScrollY)
        return
    DllCall("ScrollWindow", "Ptr", MammoGui.Hwnd, "Int", 0, "Int", ScrollY - y, "Ptr", 0, "Ptr", 0)
    ScrollY := y
    DllCall("SetScrollPos", "Ptr", MammoGui.Hwnd, "Int", 1, "Int", y, "Int", true)
}

OnVScroll(wParam, lParam, msg, hwnd) {
    global MammoGui, ScrollY
    if (hwnd != MammoGui.Hwnd || lParam != 0)   ; only the window's own scroll bar
        return
    rc := Buffer(16, 0)
    DllCall("GetClientRect", "Ptr", MammoGui.Hwnd, "Ptr", rc)
    page := NumGet(rc, 12, "Int")
    line := Round(20 * A_ScreenDPI / 96)
    switch wParam & 0xFFFF {
        case 0: ScrollTo(ScrollY - line)           ; SB_LINEUP (arrow)
        case 1: ScrollTo(ScrollY + line)           ; SB_LINEDOWN
        case 2: ScrollTo(ScrollY - page)           ; SB_PAGEUP (click above the thumb)
        case 3: ScrollTo(ScrollY + page)           ; SB_PAGEDOWN
        case 4, 5:                                 ; SB_THUMBPOSITION / SB_THUMBTRACK (dragging)
            si := Buffer(28, 0)
            NumPut("UInt", 28, "UInt", 0x10, si)   ; SIF_TRACKPOS
            DllCall("GetScrollInfo", "Ptr", MammoGui.Hwnd, "Int", 1, "Ptr", si)
            ScrollTo(NumGet(si, 24, "Int"))
        case 6: ScrollTo(0)                        ; SB_TOP
        case 7: ScrollTo(999999)                   ; SB_BOTTOM
    }
    return 0
}

; Mouse wheel over the window or any of its buttons
OnMouseWheel(wParam, lParam, msg, hwnd) {
    global MammoGui, ScrollY
    if (DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != MammoGui.Hwnd)   ; 2 = GA_ROOT
        return
    delta := (wParam >> 16) & 0xFFFF
    if (delta > 0x7FFF)
        delta -= 0x10000
    ScrollTo(ScrollY - Round(delta / 120 * 60 * A_ScreenDPI / 96))   ; 60 px per notch
    return 0
}

; ============================================================
;  BUTTON CLICK HANDLING
; ============================================================
; Clicks are caught directly instead of relying on Windows' normal button
; behavior, which was unreliable in a window that never takes focus.
; Mouse down is swallowed (button never takes focus); mouse up runs the action.
Busy := false
SuppressErrors := false            ; true during a button's first try (see FillExam)
OnMessage(0x0201, OnButtonDown)    ; WM_LBUTTONDOWN
OnMessage(0x0203, OnButtonDown)    ; WM_LBUTTONDBLCLK
OnMessage(0x0202, OnButtonUp)      ; WM_LBUTTONUP

OnButtonDown(wParam, lParam, msg, hwnd) {
    global ButtonActions
    if ButtonActions.Has(hwnd)
        return 0
}

OnButtonUp(wParam, lParam, msg, hwnd) {
    global ButtonActions
    if !ButtonActions.Has(hwnd)
        return
    SetTimer(RunButton.Bind(hwnd), -1)   ; run outside the message handler
    return 0
}

RunButton(hwnd) {
    global ButtonActions, Busy
    if Busy {
        ToolTip("Still working - click ignored")
        SetTimer(() => ToolTip(), -1500)
        return
    }
    Busy := true
    ToolTip("Working...")
    try ButtonActions[hwnd]()
    finally {
        Busy := false
        ToolTip()
    }
}

ShowError(text) {
    global SuppressErrors
    if SuppressErrors              ; first try of a button: no message, the button retries instead
        return
    MsgBox(text, "Screening Mammo", 0x40000)   ; 0x40000 = always on top
}

; ============================================================
;  FILL THE REPORT FOR ONE BUTTON
; ============================================================
; Order: all pick lists first (density, risk, assessment, recommendation),
; then the free text fields: findings, then comparison (from Epic) last.
FillExam(row, densityChoice, riskChoice, *) {
    global SuppressErrors
    ; First try: errors are not shown. If any step fails, quietly start over once.
    SuppressErrors := true
    ok := false
    try ok := FillExamOnce(row, densityChoice, riskChoice)
    catch
        ok := false                ; any unexpected error on the first try also triggers the retry
    finally SuppressErrors := false
    if ok
        return
    ShowNote("Retrying...")
    FillExamOnce(row, densityChoice, riskChoice)   ; second try: errors are shown
}

; One full pass through the report. Returns true if every step worked.
FillExamOnce(row, densityChoice, riskChoice) {
    global DensityField, RiskField, FindingsField, AssessmentField, RecField, EpicToggle
    if !FillPickList(DensityField, densityChoice)
        return false
    if !FillPickList(RiskField, riskChoice)
        return false
    if !FillPickList(AssessmentField, row.Assessment)
        return false
    if (row.Rec != "") && !FillPickList(RecField, row.Rec)
        return false
    if (row.Findings != "") && !FillTextField(FindingsField, row.Findings)
        return false
    if EpicToggle.Value && !FillComparison()
        return false
    return true
}

; ============================================================
;  COMPARISON FIELD FROM EPIC
; ============================================================
; Reads Epic for the most recent exam with "MAM" in its name and pastes
; "Prior exam(s) most recently dated MM/DD/YYYY." into the comparison field.
; If nothing is found, the field is left unchanged and a note is shown.
FillComparison() {
    global ComparisonField
    lastDate := GetLastMammoDate()
    if (lastDate = "")
        return true                ; no prior MAM exam: field left alone (not a failure)
    return FillTextField(ComparisonField, "Prior exam(s) most recently dated " lastDate ".")
}

; Returns the most recent "MAM" exam date from Epic as MM/DD/YYYY, or "" if none.
GetLastMammoDate() {
    global EpicMatch, EpicExamClass, EpicDatePrefix, EpicExamWord

    epicHwnd := WinExist(EpicMatch)
    if !epicHwnd {
        ShowNote("Epic not found - comparison not filled.")
        return ""
    }

    ; Collect exam names and dates (with their on-screen positions)
    exams := [], dates := []
    try {
        for el in UIA.ElementFromHandle(epicHwnd).FindElements({Type: "Text"}) {
            name := el.Name
            if (SubStr(name, 1, StrLen(EpicDatePrefix)) = EpicDatePrefix)
                dates.Push({Text: name, Loc: el.Location})
            else if InStr(el.ClassName, EpicExamClass)
                exams.Push({Text: name, Loc: el.Location})
        }
    } catch {
        ShowNote("Could not read Epic - comparison not filled.")
        return ""
    }

    ; Pair each date with the exam name on the same line, just to its left,
    ; and keep the most recent one whose exam name contains "MAM".
    bestKey := "", bestDate := ""
    for d in dates {
        exam := 0
        for e in exams {
            sameLine := Abs(e.Loc.y - d.Loc.y) <= 10
            if sameLine && (e.Loc.x < d.Loc.x) && (!exam || e.Loc.x > exam.Loc.x)
                exam := e          ; closest exam name to the left of the date
        }
        if !exam || !InStr(exam.Text, EpicExamWord)    ; InStr ignores capitalization
            continue
        if !RegExMatch(d.Text, "(\d{1,2})/(\d{1,2})/(\d{4})", &m)
            continue
        key := m[3] Format("{:02}", m[1]) Format("{:02}", m[2])   ; YYYYMMDD for comparing
        if (bestKey = "" || key > bestKey)
            bestKey := key, bestDate := m[0]
    }

    if (bestDate = "")
        ShowNote("No prior MAM exam found in Epic - comparison not filled.")
    return bestDate
}

; Short note near the mouse that disappears on its own (doesn't block anything)
ShowNote(text) {
    ToolTip(text, , , 2)
    SetTimer(() => ToolTip(, , , 2), -4000)
}

; ============================================================
;  FILL A PICK LIST FIELD
; ============================================================
; 1. Invoke the field name -> PowerScribe moves to the field and shows its choices
; 2. Wait for the choice to appear, then invoke it
; Returns true on success, false on failure.
FillPickList(fieldName, choiceName) {
    global PSMatch, StepDelay

    hwnd := WinExist(PSMatch)
    if !hwnd {
        ShowError("PowerScribe window not found.")
        return false
    }

    try {
        psEl := UIA.ElementFromHandle(hwnd)
        GetField(hwnd, psEl, fieldName).InvokePattern.Invoke()
    } catch {
        ShowError('Could not find field "' fieldName '".`n`nCheck that "Fields" is selected in the PowerScribe sidebar.')
        return false
    }

    try {
        choiceEl := psEl.WaitElement({Type: "ListItem", Name: choiceName}, 2000)
        if !choiceEl
            throw Error()
        choiceEl.InvokePattern.Invoke()
    } catch {
        ShowError('Could not find choice "' choiceName '" for "' fieldName '".')
        return false
    }
    Sleep(StepDelay)               ; let PowerScribe finish before the next field
    return true
}

; ============================================================
;  FILL A FREE TEXT FIELD
; ============================================================
; 1. Bring PowerScribe forward (needed for pasting)
; 2. Invoke the field name -> PowerScribe moves to the field and highlights its text
; 3. Put keyboard focus in the report text
; 4. Wait until the field's text is highlighted
; 5. Paste the new text over it, then restore the clipboard
; Returns true on success, false on failure.
FillTextField(fieldName, newText) {
    global PSMatch

    hwnd := WinExist(PSMatch)
    if !hwnd {
        ShowError("PowerScribe window not found.")
        return false
    }

    WinActivate(hwnd)
    if !WinWaitActive(hwnd, , 2) {
        ShowError("Could not bring PowerScribe to the front.")
        return false
    }

    try {
        psEl := UIA.ElementFromHandle(hwnd)
        rtb := psEl.FindElement({AutomationId: "rtbReport"})
    } catch {
        ShowError("Could not find the report text.")
        return false
    }
    prevSel := GetSelectedText(rtb)    ; what is highlighted before we move

    try {
        GetField(hwnd, psEl, fieldName).InvokePattern.Invoke()
    } catch {
        ShowError('Could not find field "' fieldName '".`n`nCheck that "Fields" is selected in the PowerScribe sidebar.')
        return false
    }
    Sleep(300)                     ; let PowerScribe move to the field

    ; Invoking the field leaves keyboard focus in the sidebar, so put focus
    ; back in the report text before pasting.
    try {
        rtb.SetFocus()
    } catch {
        ShowError("Could not put focus in the report text.")
        return false
    }

    ; Don't paste until the highlighted text has changed to the new field's text
    ; (up to 2 s). Otherwise the paste could land in the previous field.
    highlighted := false
    Loop 20 {
        curSel := GetSelectedText(rtb)
        if (Trim(curSel) != "") && (curSel != prevSel) {
            highlighted := true
            break
        }
        Sleep(100)
    }
    if !highlighted {
        ShowError('The "' fieldName '" text was not highlighted, so nothing was pasted.')
        return false
    }
    Sleep(100)

    savedClip := ClipboardAll()
    A_Clipboard := ""
    A_Clipboard := newText
    if !ClipWait(1) {
        A_Clipboard := savedClip
        ShowError("Could not copy text to the clipboard.")
        return false
    }
    Send("^v")
    Sleep(300)                     ; let the paste finish before restoring the clipboard
    A_Clipboard := savedClip
    return true
}

; Returns the currently highlighted text in the report ("" if none or unreadable).
GetSelectedText(rtb) {
    try {
        sel := rtb.TextPattern.GetSelection()
        if (sel.Length > 0)
            return sel[1].GetText()
    }
    return ""
}

; ============================================================
;  RESET REPORT TO TEMPLATE
; ============================================================
; 1. Ask for confirmation
; 2. Clear the pick list fields (Density, TC, Assessment, Recommendation)
; 3. Select all report text
; 4. Open Insert > AutoText > AutoText (Alt+I, Shift+U, Shift+U)
; 5. Read the open menus with OCR, find "RG Screening Mammo [P]", click it
; If the template can't be found, the menus are closed and nothing changes.
ResetReport(*) {
    global PSMatch, DensityField, RiskField, AssessmentField, RecField

    if MsgBox("Reset the report to the RG Screening Mammo [P] template?`n`nThis replaces everything in the report.",
              "Screening Mammo Helper", "YesNo Icon! Default2 262144") != "Yes"   ; 262144 = always on top
        return

    hwnd := WinExist(PSMatch)
    if !hwnd {
        ShowError("PowerScribe window not found.")
        return
    }
    pid := WinGetPID(hwnd)

    WinActivate(hwnd)
    if !WinWaitActive(hwnd, , 2) {
        ShowError("Could not bring PowerScribe to the front.")
        return
    }

    try {
        psEl := UIA.ElementFromHandle(hwnd)
        rtb := psEl.FindElement({AutomationId: "rtbReport"})
    } catch {
        ShowError("Could not find the report text.")
        return
    }

    ; Clear the pick lists first. PowerScribe remembers pick list choices when the
    ; template is inserted again, but a cleared (Delete) field stays cleared.
    for fieldName in [DensityField, RiskField, AssessmentField, RecField]
        ClearField(hwnd, psEl, rtb, fieldName)

    ; Select all report text
    try {
        rtb.SetFocus()
    } catch {
        ShowError("Could not put focus in the report text.")
        return
    }
    Sleep(100)
    Send("^a")
    Sleep(200)

    ; Open Insert > AutoText > AutoText
    Send("!i")
    Sleep(300)
    Send("+u")
    Sleep(300)
    Send("+u")
    Sleep(600)

    pick := FindTemplateOnScreen(hwnd, pid)
    if !pick {
        Send("{Esc 3}")            ; close the menus
        ShowError("Could not find the RG Screening Mammo [P] template in the list, so it was not inserted.`n`nThe pick list fields may already have been cleared.")
        return
    }

    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    Click(pick.X, pick.Y)          ; click the template name
    MouseMove(mx, my, 0)           ; put the mouse back
}

; OCRs PowerScribe's open pop-up menus and returns the screen position {X, Y}
; of the template to click, or 0 if it can't be chosen.
FindTemplateOnScreen(mainHwnd, pid) {
    global TemplateRegex, TemplateLetter

    found := []
    for w in WinGetList("ahk_pid " pid) {
        if (w = mainHwnd)
            continue               ; skip the main window (contains the report)
        WinGetPos(&px, &py, &pw, &ph, w)
        try res := OCR.FromRect(px, py, pw, ph, {scale: 2})   ; screen coordinates
        catch
            continue
        for line in res.Lines {
            if RegExMatch(line.Text, TemplateRegex, &m) {
                wd := line.Words[1]
                found.Push({Letter: StrUpper(m[1]), X: wd.x + wd.w // 2, Y: wd.y + wd.h // 2})
            }
        }
    }

    ; The one read as "P"; backup = the upper of exactly two matches
    letterMatches := []
    for c in found
        if (c.Letter = TemplateLetter)
            letterMatches.Push(c)
    if (letterMatches.Length = 1)
        return letterMatches[1]
    if (found.Length = 2)
        return (found[1].Y < found[2].Y) ? found[1] : found[2]
    return 0
}

; ============================================================
;  HELP
; ============================================================
HelpText := "
(
SCREENING MAMMO HELPER

BUTTONS
- Each button fills: Breast Density, TC (risk), Breast Assessment, and Recommendation.
- Row = exam result:
    NEGATIVE: Assessment 1, Screening Mamm Bilat 1 Year
    Benign - BIR 2: Assessment 2, Screening Mamm Bilat 1 Year
    Needs more imaging - BIR 0: Assessment 0, Recommendation left at default
- Column = risk (Average / High / No calc = no risk calculation).
- Button = breast density (Fatty / Scattered / Hetero / Extreme).
- Findings are never changed. Fill them in yourself.

WINDOW
- Drag the top or bottom edge to make the window shorter or taller. A scroll bar appears when not everything fits, and the mouse wheel scrolls.

FILL COMPARISON DATE FROM EPIC (checkbox)
- When checked, the script finds the most recent prior exam in Epic with `"MAM`" in its name and writes `"Prior exam(s) most recently dated MM/DD/YYYY.`" in Comparison.
- If none is found, Comparison is left alone.
- Epic must be open to the patient. Uncheck it if it causes problems.
- The `"Relevant Priors`" section in Epic must be wide enough that each exam name and its date are on the same line. If it's too narrow, the date wraps to a new line and won't be found. Use the screen in landscape orientation (preferred), or widen the `"Relevant Priors`" section yourself.

AUTO-RECOVER FROM FIELDS ERROR (checkbox)
- When checked, if a field can't be found (usually because `"Fields`" in the PowerScribe sidebar got de-selected), the script clicks `"Fields`" and tries again.
- PowerScribe must be visible on screen for this to work.
- Don't place the Helper window over PowerScribe's left sidebar, and don't make the PowerScribe window very narrow, or the `"Fields`" button may not be found.

DELAY BETWEEN FIELDS (- / + buttons)
- How long the script pauses after filling each field, so PowerScribe can finish before the next field starts.
- Default is 200 ms. Each click of - or + changes it by 100 ms (range 100 to 2000 ms).
- Raise it if fields get filled incorrectly or skipped. Lower it if everything works and you want it faster.
- It resets to 200 ms when the script restarts.

UPDATES
- When the script starts, it checks GitHub once for a newer version. The result is shown in small text at the bottom right, with the date and time of the check.
- `"Check for updates`" checks again at any time. If a check fails, the status line shows a short error code; clicking `"Check for updates`" also shows the full error message.
- If updates can't be checked, the hospital network may be blocking the update site. Open https://jz99qc.github.io/Mammo-PS-GUI/main/Mammo-Buttons-version.txt in your browser: it should show only a version number. If a warning page appears, accept it, then click `"Check for updates`" again.
- If a newer version is available, an `"Update script`" button appears. It asks first, keeps a backup of the current script (.bak), installs the new version, and restarts the script.

TESTING NEW VERSIONS (testers only)
- Released versions come from `"main`". Test versions come from `"dev`". The status line starts with `"[dev]`" while you are on test versions.
- To switch to test versions:
    1. Hold Ctrl and click `"Check for updates`". It asks first.
    2. The script saves the setting and restarts by itself.
    3. Click `"Update script`" when it appears (only if there is a newer test version).
  (This saves the setting in Mammo-Buttons.ini; see SETTINGS FILE below.)
- To go back to the released version:
    1. Click `"Return to main`" at the bottom left. It asks first.
    2. The script installs the released version (even if it is older), changes the ini back to Branch=main, keeps a backup (.bak), and restarts by itself.

SETTINGS FILE (Mammo-Buttons.ini, testers only)
- It only decides where the script looks for updates: released versions (`"main`") or test versions (`"dev`"). It does not change the version you are running. Only `"Update script`" and `"Return to main`" do that.
- It sits in the same folder as the script and contains:
    [Update]
    Branch=dev
- No file, or Branch=main: released versions. Branch=dev: test versions, and the status line starts with `"[dev]`".
- Two different things are shown at the bottom right:
    The status line's `"[dev]`" = where the script looks for updates (this file).
    The version line (e.g. `"v0.2.2 - dev`") = what you are running: `"dev`" = a test version newer than the released one, `"main`" = the released version, `"old`" = older than the released version. It appears after each update check.
- You normally don't need to edit it:
    Ctrl+click `"Check for updates`" sets Branch=dev and restarts the script.
    `"Return to main`" sets Branch=main.
- If you do edit it by hand (in Notepad, save as `"All files`" so it doesn't become Mammo-Buttons.ini.txt), close the script and start it again. The file is only read when the script starts.
- Changing it by hand to Branch=main does NOT bring back the released version when your test version is newer, because the updater never installs an older version. Use `"Return to main`" instead.

RESET REPORT
- Clears Breast Density, TC, Breast Assessment, and Recommendation, then replaces the whole report with the RG Screening Mammo [P] template (asks first).
- Don't move the mouse or type while it runs.
- The AutoText template list must be fully visible on screen. Don't let the Helper window cover it.

TIPS
- The `"Fields`" button in PowerScribe's left sidebar must be selected. It sometimes gets de-selected on its own. With `"Auto-recover from fields error`" checked, the script turns it back on. Otherwise, select `"Fields`" yourself and click the helper button again.
- If a field can't be found or a step fails, the script automatically waits up to 2 seconds, then starts the whole button over once (you'll see `"Retrying...`"). An error is shown only if the second try also fails.
- If you still get an error, click the helper button again. If that doesn't work, reset the report and try again.
- Always review the report before signing. The script never signs.
- Wait for `"Working...`" to disappear before clicking again.
- If fields get filled incorrectly or skipped, raise `"Delay between fields`" with the + button (100 ms steps). It resets to 200 ms when the script restarts.
- Win+Alt+Esc closes the script.
)"

ShowHelp(*) {
    global HelpText, MammoGui
    HelpGui := Gui("+AlwaysOnTop +Owner" MammoGui.Hwnd, "Screening Mammo Helper - Help")
    HelpGui.SetFont("s10")
    HelpGui.Add("Edit", "w560 h420 ReadOnly -WantReturn", HelpText)
    closeBtn := HelpGui.Add("Button", "w80 Default", "Close")
    closeBtn.OnEvent("Click", (*) => HelpGui.Destroy())
    HelpGui.OnEvent("Close", (*) => HelpGui.Destroy())
    HelpGui.OnEvent("Escape", (*) => HelpGui.Destroy())
    HelpGui.Show()
    closeBtn.Focus()               ; so the help text isn't shown all highlighted
}

; ============================================================
;  FIELD LOOKUP WITH "FIELDS" AUTO-RECOVERY
; ============================================================
; Returns the field-name list item, waiting up to 2 s for it. If it still isn't found
; and auto-recovery is on, clicks "Fields" in the sidebar and waits up to 2 s more.
; Throws if not found.
GetField(hwnd, psEl, fieldName) {
    global FieldsToggle
    ; PowerScribe briefly refreshes its field list after each choice, so wait up to 2 s
    try {
        el := psEl.WaitElement({Type: "ListItem", Name: fieldName}, 2000)
        if el
            return el
    }
    if !FieldsToggle.Value || !RecoverFields(hwnd)
        throw Error("Field not found")
    el := psEl.WaitElement({Type: "ListItem", Name: fieldName}, 2000)
    if !el
        throw Error("Field not found")
    return el
}

; Finds the "Fields (16)" sidebar button in the left part of the PowerScribe window
; with OCR and clicks it. Returns true if it clicked.
; When Fields is ON, "Fields (16)" shows twice (button + field list header), so the
; script only clicks when exactly ONE is found - it never turns Fields off by mistake.
RecoverFields(hwnd) {
    WinActivate(hwnd)
    if !WinWaitActive(hwnd, , 2)
        return false
    Sleep(200)

    WinGetPos(&wx, &wy, &ww, &wh, hwnd)
    try res := OCR.FromRect(wx, wy, ww // 3, wh, {scale: 2})   ; left third of the window
    catch
        return false

    targets := []
    for line in res.Lines {
        ; "Fields" optionally followed by a count, e.g. "Fields (16)"
        if !RegExMatch(line.Text, "i)^\W*Fields\s*(\(\s*\d*\s*\)?)?\s*$")
            continue
        for wd in line.Words
            if InStr(wd.Text, "Fields") {
                targets.Push(wd)
                break
            }
    }
    if (targets.Length != 1)
        return false

    wd := targets[1]
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    Click(wd.x + wd.w // 2, wd.y + wd.h // 2)
    MouseMove(mx, my, 0)
    ShowNote('"Fields" was off - turned it back on.')
    Sleep(500)
    return true
}

; Moves to a pick list field and presses Delete to clear it (used by Reset).
; If the field's text never gets highlighted (e.g. it is already blank), it is skipped.
ClearField(hwnd, psEl, rtb, fieldName) {
    global StepDelay
    prevSel := GetSelectedText(rtb)
    try GetField(hwnd, psEl, fieldName).InvokePattern.Invoke()
    catch
        return
    Sleep(300)
    try rtb.SetFocus()
    catch
        return
    Loop 10 {
        curSel := GetSelectedText(rtb)
        if (Trim(curSel) != "") && (curSel != prevSel) {
            Send("{Delete}")
            Sleep(StepDelay)
            return
        }
        Sleep(100)
    }
}

; Changes the delay between fields (from the - / + buttons)
ChangeDelay(delta) {
    global StepDelay, DelayMin, DelayMax, DelayText
    StepDelay := Max(DelayMin, Min(DelayMax, StepDelay + delta))
    DelayText.Value := "Delay between fields: " StepDelay " ms"
}

; ============================================================
;  UPDATES
; ============================================================
; Reads Mammo-Buttons-version.txt from GitHub and compares it with AppVersion. Shows the result
; in the status line and shows/hides the "Update script" button.
CheckForUpdate(manual) {
    global AppVersion, UpdateBaseUrl, UpdateBranch, UpdateStatus, UpdateBtn, RemoteVersion
    global HttpErrorShort, HttpErrorFull, PagesBaseUrl

    UpdateStatus.Value := "Checking for updates..."
    stamp := " " Chr(0xB7) " " FormatTime(, "M/d h:mm tt")   ; middle dot + e.g. "12/9 10:30 PM" (short, to fit one line)
    branchTag := (UpdateBranch = "main") ? "" : "[" UpdateBranch "] "

    remoteVer := Trim(HttpGet(UpdateBaseUrl "Mammo-Buttons-version.txt?nocache=" A_TickCount), " `t`r`n")
    if !RegExMatch(remoteVer, "^\d+(\.\d+)*$") {
        if (HttpErrorShort = "")   ; download worked but the content isn't a version number
            HttpErrorShort := "bad version file", HttpErrorFull := "The version file didn't contain a version number."
        RemoteVersion := ""
        UpdateBtn.Visible := false
        UpdateStatus.Value := branchTag "Error checking (" HttpErrorShort ")"
        if manual
            MsgBox("Couldn't check for updates.`n`n" HttpErrorFull, "Screening Mammo Helper", 262144)
        return
    }

    if (CompareVersions(remoteVer, AppVersion) > 0) {
        RemoteVersion := remoteVer
        UpdateStatus.Value := branchTag remoteVer " available" stamp
        UpdateBtn.Visible := true
    } else {
        RemoteVersion := ""
        UpdateBtn.Visible := false
        UpdateStatus.Value := branchTag "Up to date" stamp
    }

    ; Where the running code came from: compare with the released (main) version
    if (UpdateBranch = "main")
        ShowCodeSource(remoteVer)
    else
        ShowCodeSource(Trim(HttpGet(PagesBaseUrl "main/Mammo-Buttons-version.txt?nocache=" A_TickCount), " `t`r`n"))
}

; Adds to the version text where the running code came from, judged against the
; released version (dev is always the same as or ahead of main):
;   newer than main -> "dev" (test code)   same as main -> "main"   older -> "old"
; If main's version couldn't be read, shows just the version number.
ShowCodeSource(mainVer) {
    global AppVersion, VersionText
    if !RegExMatch(mainVer, "^\d+(\.\d+)*$") {
        VersionText.Value := "v" AppVersion
        return
    }
    c := CompareVersions(AppVersion, mainVer)
    VersionText.Value := "v" AppVersion " " Chr(0xB7) " " (c > 0 ? "dev" : c = 0 ? "main" : "old")
}

; "Update script" button: asks, then installs the newer version from the current branch.
InstallUpdate(*) {
    global AppVersion, UpdateBaseUrl, RemoteVersion

    if (RemoteVersion = "")
        return
    if MsgBox("Update the script from version " AppVersion " to " RemoteVersion "?`n`nThe script will restart.",
              "Screening Mammo Helper", "YesNo Icon? 262144") != "Yes"   ; 262144 = always on top
        return
    InstallScript(UpdateBaseUrl, RemoteVersion)
}

; Ctrl+click on "Check for updates" (only while on main): asks, writes Branch=dev to the
; ini (creating it if needed) and restarts, so the next check offers the test version.
SwitchToDev() {
    global SettingsFile
    if MsgBox("Switch to test versions (dev)?`n`nTest versions may be unfinished. You can switch back anytime with `"Return to main`".`n`nThe script will restart.",
              "Screening Mammo Helper", "YesNo Icon? Default2 262144") != "Yes"   ; 262144 = always on top
        return
    try IniWrite("dev", SettingsFile, "Update", "Branch")
    catch as e {
        MsgBox("Couldn't save the setting: " e.Message "`n`nNothing was changed.", "Screening Mammo Helper", 262144)
        return
    }
    ShowNote("Switched to test versions - restarting...")
    Sleep(1500)
    Reload()
}

; "Return to main" button: asks, then installs the released version from main (even if
; it is older than this one) and sets Branch=main in the ini so it stays there.
ReturnToMain(*) {
    global AppVersion, PagesBaseUrl, UpdateBranch, HttpErrorFull

    mainUrl := PagesBaseUrl "main/"
    mainVer := Trim(HttpGet(mainUrl "Mammo-Buttons-version.txt?nocache=" A_TickCount), " `t`r`n")
    if !RegExMatch(mainVer, "^\d+(\.\d+)*$") {
        MsgBox("Couldn't read the released version from GitHub, so nothing was changed.`n`n" HttpErrorFull,
               "Screening Mammo Helper", 262144)
        return
    }
    if MsgBox("Switch from test version " AppVersion " (" UpdateBranch ") back to the released version " mainVer "?`n`nThe script will restart.",
              "Screening Mammo Helper", "YesNo Icon? 262144") != "Yes"
        return
    InstallScript(mainUrl, mainVer, "main")
}

; Downloads the script for version `version` from baseUrl, checks it, keeps a backup
; (.bak), swaps it in and restarts. If newBranch is given, the ini's Branch is set to it
; first (and put back if the swap fails).
InstallScript(baseUrl, version, newBranch := "") {
    global GitHubScript, SettingsFile, UpdateBranch

    newCode := HttpGet(baseUrl GitHubScript "?nocache=" A_TickCount)

    ; Safety checks: must be a real copy of this script carrying the advertised version.
    ; Blocks saving an error page, an empty file, or a release where Mammo-Buttons-version.txt was
    ; bumped but AppVersion wasn't.
    verPattern := 'm)^\s*AppVersion\s*:=\s*"' StrReplace(version, ".", "\.") '"'
    if !InStr(newCode, "@@MAMMO-AUTOUPDATE@@") || !RegExMatch(newCode, verPattern) {
        MsgBox("Version " version " is posted, but the downloaded script failed its safety check, so nothing was changed.",
               "Screening Mammo Helper", 262144)
        return
    }

    tmp := A_ScriptFullPath ".new"
    bak := A_ScriptFullPath ".bak"
    branchChanged := false
    try {
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(newCode, tmp, "UTF-8")
        if (newBranch != "") {
            IniWrite(newBranch, SettingsFile, "Update", "Branch")
            branchChanged := true
        }
        FileCopy(A_ScriptFullPath, bak, true)     ; keep the last working copy
        FileMove(tmp, A_ScriptFullPath, true)     ; swap in the new version
    } catch as e {
        if branchChanged
            try IniWrite(UpdateBranch, SettingsFile, "Update", "Branch")   ; undo the branch change
        MsgBox("Installing version " version " failed: " e.Message "`n`nThe current version was kept.",
               "Screening Mammo Helper", 262144)
        return
    }

    ShowNote("Installed version " version " - restarting...")
    Sleep(1500)
    Reload()
}

; Downloads a text file. Returns "" on any failure, and records why in
; HttpErrorShort (e.g. "HTTP 404" or "0x80072EE7") and HttpErrorFull.
HttpGet(url) {
    global HttpErrorShort, HttpErrorFull
    HttpErrorShort := "", HttpErrorFull := ""
    try {
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.Open("GET", url, false)
        req.SetRequestHeader("Cache-Control", "no-cache")
        req.SetTimeouts(5000, 5000, 10000, 10000)
        req.Send()
        if (req.Status = 200)
            return req.ResponseText
        HttpErrorShort := "HTTP " req.Status
        HttpErrorFull  := "GitHub answered: HTTP " req.Status " " req.StatusText "`n`n" url
        return ""
    } catch as e {
        HttpErrorShort := RegExMatch(e.Message, "0x[0-9A-Fa-f]{8}", &m) ? m[0] : "error"
        HttpErrorFull  := "Windows error: " Trim(e.Message, " `t`r`n") "`n`n" url
        return ""
    }
}

; Compares version strings like "0.2.0": 1 if a > b, -1 if a < b, 0 if equal.
CompareVersions(a, b) {
    pa := StrSplit(a, "."), pb := StrSplit(b, ".")
    Loop Max(pa.Length, pb.Length) {
        x := (A_Index <= pa.Length) ? Integer(pa[A_Index]) : 0
        y := (A_Index <= pb.Length) ? Integer(pb[A_Index]) : 0
        if (x != y)
            return (x > y) ? 1 : -1
    }
    return 0
}
