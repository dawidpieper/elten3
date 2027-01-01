# Read Elten with a braille display in JAWS

Start JAWS and select **JAWS** under **Settings → Voice → Voice** in Elten.
Select **Enable braille output** in the same category and save the settings.
With JAWS selected, this shows the current control's text on screen in a
read-only Windows edit control inside the Elten window. This includes private
messages. Password contents are excluded. There is no extra Tab stop and
JAWS can use its standard reading commands.

Open a multiline post. JAWS has access to the entire field, including text
beyond the first display width, even with speech off. JAWS handles the
focus announcement, Say Line and Say All in this view.

- Use the JAWS pan left/right and prior/next line commands. Panning alone
  requests no speech from Elten. Whether the PC cursor
  follows the braille cursor depends on your JAWS settings.
- To test without a display, the default English JAWS 2025 layout uses
  **JAWS key + Space, B, B** to toggle Braille Viewer. Press **JAWS key +
  Space, B**, then Left or Right to pan, or Up or Down to change lines.
- Route the PC cursor to a cell to move the Elten caret. Try typing or
  selecting text with **Shift+Arrow** in an editable field. Elten still
  handles editing, Tab and Escape.
- Focused text stays available until the control changes. An alert can
  temporarily replace it. Moving the caret or waiting for the alert to
  expire restores the field.

The view exposes plain text. Native JAWS reading does not run Elten's
speech callbacks such as the forum signature sound. To return to Elten's
automatic reading on entry, turn off **Enable braille output**.
