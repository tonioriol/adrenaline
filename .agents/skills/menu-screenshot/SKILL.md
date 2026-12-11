---
name: menu-screenshot
description: Open Adrenaline's menu-bar menu, click its rows and screenshot it from an agent shell, without taking over the owner's screen for long. Use for checking what the menu shows (mode rows, setting checkboxes, holds) after a change or for a report.
---

# Screenshot Adrenaline's menu

This opens the menu on the owner's screen: run it only when he asked for a menu screenshot
or check, never to test this skill unprompted.

The open NSMenu is invisible to AX and to CGWindowList, so open it and click rows by
coordinates read off a screenshot. Each open → capture → Esc takes about 3 s; never leave
the menu open between commands.

Run from the repo root. Replace `<output-dir>` with the literal path to your
`memory/<topic>/.scratch/<AGENT-NAME>/` directory: Decode refuses `$VAR/click` as a command
name, and a `cd` in a chain may not apply.

1. Build the [event helper](scripts/click.swift) once (it only posts CGEvents):
   `mkdir -p <output-dir> && swiftc -O .agents/skills/menu-screenshot/scripts/click.swift -o <output-dir>/click`
   Usage: `click move X Y`, `click left X Y`, `click right X Y`, `click esc`.
2. Find the status item (the pill-shaped icon; `adrenaline status` gives the mode without the menu):
   `osascript -e 'tell application "System Events" to tell process "Adrenaline" to get {position, size} of menu bar item 1 of menu bar 1'`
   A y of -59 means the menu bar is auto-hidden (a full-screen app is in front); step 3 reveals it.
3. Reveal, open, capture, close, in one command so the menu is never left open (X = item x + 12):
   `<output-dir>/click move X 1; sleep 2; <output-dir>/click move X 12; sleep 0.5; <output-dir>/click right X 12; sleep 1.5; screencapture -x -R<X-260>,0,560,560 <output-dir>/shot.png; <output-dir>/click esc`
   A shorter reveal (1.5 s, no second move) sometimes shows the bar but misses the click.
   If the capture shows no menu, re-read the position (the owner may have just switched to a
   full-screen app) and run it once more.
   Use a right click: a plain left click on the item cycles the mode instead of opening the
   menu. The menu hangs below the item, rows about 24 pt apart. Record what the screenshot shows in the note.
4. Look at it: `read_file` returns no pixels for a PNG; open it in `html_preview` as
   `<img src="/abs/path/shot.png" style="width:560px">`.
5. To click a row, add the capture origin to the row's position in the image (points; if
   `sips -g pixelWidth` shows the PNG wider than the `-R` width, it is a Retina capture: divide
   by that ratio). Mode rows and checkboxes are custom views: they never draw a hover
   highlight (only About and Quit do), and clicking them keeps the menu open, so append
   `click left <row>; sleep 0.5; screencapture …` before the final `click esc` of step 3.

Changing a checkbox changes the owner's real settings: note the value before, and put it
back afterwards the same way. Read stored values with
`defaults read com.tonioriol.adrenaline | grep -E 'Adrenaline\.(auto|on)\.'`.
