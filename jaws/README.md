# Reading text with JAWS on Windows

Start JAWS, make sure sleep mode is off for Elten and select **JAWS** in
Elten under **Settings → Voice → Voice**.

## Elten speech and optional reading commands

For Elten speech sequences, **Ctrl** requests an explicit stop. **Shift**
leaves the current utterance to JAWS and discards the remaining fragments
in Elten. A pause after Shift cannot start the next sentence. Shift remains
available for keyboard shortcuts and selection.

Install the application script below if JAWS intercepts the reading keys.
The desktop layout uses these commands.

- **JAWS key + Down Arrow** (Say All) reads from the caret. After Ctrl,
  repeat the command to resume at the start of the current text fragment.
- **JAWS key + Up Arrow** (Say Line) reads the current line without moving
  the caret.

The script sends only the direction to Elten. JAWS handles the command
itself in password fields, outside text fields and when another voice is
selected. A pending reading command is discarded if focus moves to another
field before Elten processes it.

## Install the script

1. Identify the executable that owns the Elten window. The Windows x64 build
   uses `elten-x64.exe`. For a source build, use a dedicated executable name
   so the script does not affect other Ruby programs. See the JAWS
   [guide to application scripts](https://support.freedomscientific.com/content/documents/other/scriptmanual/03-1_jawsscriptsandscriptfiles.htm).
2. Copy `elten.jss` to a working folder. In PowerShell, from that folder,
   compile it using the compiler for your installed JAWS version. For JAWS
   2025, run

   ```powershell
   & "C:\Program Files\Freedom Scientific\JAWS\2025\scompile.exe" /d elten.jss
   ```

3. Use **Explore My Settings** for your JAWS version and language. For
   English JAWS 2025 this folder is usually
   `%APPDATA%\Freedom Scientific\JAWS\2025\Settings\enu`. Copy the compiled
   `elten.jsb` there under the executable's base name, e.g. `elten-x64.jsb`.
   Preserve existing application scripts. If you have custom scripts, merge
   the two commands into their source and recompile them.
4. If JAWS is in sleep mode for this application, turn sleep mode off for
   Elten in JAWS settings. Use **Alt+Tab** to leave Elten and return to it.
   Try Say Line, then Say All, Ctrl and Say All again in a multiline field.

To undo the installation, remove the compiled file you added or restore
your previous scripts and sleep mode setting. Switch away and back again.

## Tracking limits

For speech sequences sent over COM, Elten estimates fragment boundaries
from audio activity in the JAWS process and its fsSynth hosts. Long pauses
and other JAWS speech can affect timing.
If Elten loses the audio session, it queues the remaining text without
advancing the caret through untracked fragments. There are no word-level
position reports from COM.
