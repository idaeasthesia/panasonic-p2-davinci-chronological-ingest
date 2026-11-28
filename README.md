# Panasonic AG-HPX173 (P2) → DaVinci Resolve Ingest Tool

Zero-install Windows 10/11 utility that syncs P2 `.MXF` capture dates and restores camera `HPX####` clip names in DaVinci Resolve (no Python required).

**[Download the latest .zip release here](https://github.com/idaeasthesia/panasonic-p2-davinci-chronological-ingest/releases/latest)** — extract both files into the same folder and double-click `Sync_P2_for_DaVinci.bat`.

**[Full Printable SOP & Premiere Pro Guide (Google Doc)](https://docs.google.com/document/d/1LUi1mCmVf0tU_9PrBjT0hI3eTU8p7A64mLmUfkZgIpE/edit?usp=sharing)** — includes in-camera `TYPE 2` setup, DaVinci Resolve CSV settings, and Premiere Pro Media Browser steps.

> [!IMPORTANT]
> Your camera must have the setup prerequisites outlined in the Google Doc above configured before recording, or the script will not work as expected.

## Camera Compatibility

* **Verified & Tested:** Panasonic **AG-HPX173** (HPX170/171 series) on Series E P2 cards (`1280x720 25p`, 4-ch LPCM).
* **Expected Compatible (Standard OP-Atom P2):** Any Panasonic P2 camcorder recording standard OP-Atom media into `CONTENTS\CLIP\*.XML` and `CONTENTS\VIDEO\*.MXF` (including **AG-HVX200 / HVX200A**, **AG-HPX250**, **AG-HPX300 / 370**, and **AG-HPX500 / 500MC**). Menu paths for `REC META DATA` vary by body.

### Known Caveats

* **AG-HVX200 / Older P2 Models:** Older bodies without an in-camera auto-incrementing `USER CLIP NAME: TYPE 2` counter still sort chronologically by XML `CreationDate`; the `Shot` column automatically falls back to `Clip_0001`, `Clip_0002`, etc.
* **Newer microP2 / `AVCLIP` Modes (Not Supported):** Cameras recording OP1b / AVC-LongG into `CONTENTS\AVCLIP\` instead of `CONTENTS\VIDEO\` (e.g., AJ-PX270/380, AG-CX10 in P2 mode) are skipped by this tool.
* **4GB FAT32 Spanned Clips:** Long continuous takes split across 4GB `.MXF` segments are sorted and timestamped chronologically per segment.

## Setup Rules

* **Keep files together:** Extract `Sync_P2_for_DaVinci.bat` and `p2_davinci_ingest_sync.ps1` into the **same folder**.
* **Keep P2 cards intact:** Each card must stay in its own folder with `CONTENTS` + `LASTCLIP.TXT`. Never merge two `CONTENTS` folders or pull loose `.MXF` files from `CONTENTS\VIDEO\`.
* **Windows SmartScreen:** On first run, click **More info → Run anyway** (or right-click both files → **Properties → Unblock**).

## DaVinci Resolve Workflow

1. **Run Sync Script:** Double-click `Sync_P2_for_DaVinci.bat` and select your card folder (or a parent folder with multiple cards), or drag-and-drop card folders onto the `.bat` file. Wait for `[SUCCESS]`, then press any key. *(Generates `davinci_metadata_import.csv` in each card folder.)*
2. **Import Media:** Drag each card folder from **Media Storage** into your **Media Pool**.
3. **Import Metadata CSV:** Open the bin → **`File` → `Import Metadata To` → `Media Pool...`** → select `davinci_metadata_import.csv`:
   * **Check:** `Match using filename`, `Ignore file extensions when matching`, `Import additional metadata fields as custom metadata`
   * **UNCHECK:** `Match using clip start and end Timecode` *(Critical)*, `Match using Reel Name`, `New name using source file path`
   * **Merge Option:** `Only update metadata items with entries in the source file` → click **`Ok`**
4. **Sort Chronologically:** Set Media Pool **Sort** to **`Shot` (Ascending)** *(recommended—survives cloud/zip transfers)* or **`Date Modified` (Ascending)**.
5. **Show `HPX####` Names:** Select all clips (**`Ctrl + A`**) → right-click → **`Clip Attributes`** → **`Name`** tab → type **`%{Shot}`** in `Clip Name` → click **`OK`**. *(Revert anytime with `%{File Name}`.)*

## Optional: Right-Click "Send To" Shortcut

Right-click `Sync_P2_for_DaVinci.bat` → **Create shortcut**. Press **`Win + R`**, run **`shell:sendto`**, and move the **shortcut** (not the `.bat` itself) into that folder. You can then right-click any card folder → **Send to → Sync_P2_for_DaVinci**.

## Adobe Premiere Pro Users

Skip the script and CSV—open **`Window` → `Media Browser`** *(not `File` → `Import`)*, navigate to each card folder, select all clips → right-click → **`Import`**, and sort by **`Name`** or **`Media Created`**.

## Quick Troubleshooting

* **Clips renamed to `hot`:** Missing curly braces—use **`%{Shot}`**, not `%Shot`.
* **CSV imported nothing:** Make sure **`Match using clip start and end Timecode`** is **unchecked**.
* **Folder picker hidden:** Check your Windows taskbar; it can open behind Explorer.
* **Empty Metadata panel:** Resolve hides varying fields when multiple clips are selected—click one clip and switch Metadata view to **`Shot & Scene`**.

*Built with AI assistance (Google Antigravity) and tested on live Panasonic AG-HPX173 (Series E P2) footage in DaVinci Resolve Studio 21. Licensed under MIT.*
