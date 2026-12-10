# Screening Mammo Helper

An AutoHotkey v2 script that fills in PowerScribe 360 screening mammogram reports with one click.

It sets breast density, risk (TC), breast assessment and recommendation. It can add the date of the most recent prior mammogram from Epic, and reset the report to the screening mammogram template.

> **Disclaimer**
>
> This script is provided as-is, with no warranty of any kind, and you use it at your own risk. It is not a medical device and is not approved or supported by Nuance, Epic, or any hospital IT department.
>
> It automates clicks and typing in PowerScribe and reads information from Epic. PowerScribe updates, template changes, screen layout, or timing can cause it to fill a field incorrectly or not at all. **Always review the entire report before signing.** The script never signs reports. The radiologist remains fully responsible for the content of every report.

---

## What it does

The window has a grid of buttons:

- **Rows = exam result**
  - **NEGATIVE:** Breast Assessment 1, recommendation "Screening Mamm Bilat 1 Year"
  - **Benign - BIR 2:** Breast Assessment 2, recommendation "Screening Mamm Bilat 1 Year"
  - **Needs more imaging - BIR 0:** Breast Assessment 0, recommendation left at default
- **Columns = risk (TC):** Average risk, High risk, No risk calculation
- **Buttons = breast density:** Fatty, Scattered, Hetero, Extreme

One click fills Breast Density, TC, Breast Assessment and Recommendation. Findings are never changed.

Below the grid:

- **Fill comparison date from Epic** (checkbox): writes "Prior exam(s) most recently dated MM/DD/YYYY." in the Comparison field, using the most recent prior exam in Epic whose name contains "MAM".
- **Auto-recover from fields error** (checkbox): if PowerScribe's "Fields" sidebar button gets de-selected, the script turns it back on and tries again.
- **Delay between fields** (– / +): pause between fields. Raise it if fields are skipped or filled incorrectly.
- **Reset report:** clears the pick lists and replaces the report with the "RG Screening Mammo [P]" template (asks first).
- **Help:** full instructions.
- **Check for updates / Update script:** see Updates below.

The **Help** button in the script has more detail and troubleshooting tips.

---

## Requirements

- Windows, with **AutoHotkey v2** (the portable version works, so no installation is needed)
- **PowerScribe 360**, using our group's screening mammogram template. The script relies on the exact field and choice names in that template.
- **Epic Hyperspace** open to the patient, for the comparison date (optional)
- In PowerScribe, the **Fields** button in the left sidebar must be selected

---

## Installation

1. Download these three files and put them **together in one folder**. On this GitHub page, use the green **Code** button → **Download ZIP**, or download each file individually.
   - `Mammo-Buttons.ahk`: the script
   - `UIA-v2.ahk`: required library
   - `OCR.ahk`: required library
2. Run `Mammo-Buttons.ahk` with AutoHotkey v2, the same way you run your other scripts.
3. The "Screening Mammo Helper" window appears and stays on top. **Win+Alt+Esc** closes it, as does the window's X.

The folder must be one you can write to, because updates replace the script file in place.

---

## Updates

- **When it checks:** when the script starts, it checks this GitHub repository once for a newer version. Use **Check for updates** to check again.
- **Status:** the result is shown in small text at the bottom right of the window, with the date and time.
- **Installing:** if a newer version is available, an **Update script** button appears. It asks first, keeps a backup of your current script (`Mammo-Buttons.ahk.bak`), installs the new version, and restarts.
- **Nothing is installed automatically.**

**For testers only:** to get development versions instead of the released ones, hold **Ctrl** and click **Check for updates**. After you confirm, the script saves the setting and restarts. The status line then starts with "[dev]"; click **Update script** when it appears.

The setting is stored in `Mammo-Buttons.ini`, next to the script:

```
[Update]
Branch=dev
```

You can also create or edit this file by hand (in Notepad, choose "All files" as the type, so it isn't saved as `Mammo-Buttons.ini.txt`). Restart the script afterwards: the setting is only read when the script starts.

To go back to released versions, click **Return to main** at the bottom left of the window. It asks first, installs the released version (even if it is older), sets `Branch=main` in the settings file, and restarts.

---

## Third-party libraries

This script uses two libraries by Descolada, both under the MIT License. Their license texts are included in this repository in the `third-party-licenses` folder.

- **UIA-v2:** https://github.com/Descolada/UIA-v2
- **OCR:** https://github.com/Descolada/OCR
