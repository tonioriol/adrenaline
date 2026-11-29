---
name: menu-screenshot
description: Open Adrenaline's menu-bar menu, click its rows and screenshot it from an agent shell, without taking over the owner's screen for long. Use to check what the menu shows (mode rows, setting checkboxes, holds) after a change or for a report.
---

# Screenshot Adrenaline's menu

The open NSMenu is invisible to AX and to CGWindowList, so open it and click rows by
coordinates read off a screenshot. Each open → capture → Esc takes about 3 s; never leave
the menu open between commands.

1. Build the event helper once (it only posts CGEvents):
   `swiftc -O .agents/skills/menu-screenshot/click.swift -o .scratch/menu-shot/click`
   Usage: `click move X Y`, `click left X Y`, `click right X Y`, `click esc`.
2. Find the status item:
   `osascript -e 'tell application "System Events" to tell process "Adrenaline" to get {position, size} of menu bar item 1 of menu bar 1'`
   A y of -59 means the menu bar is auto-hidden (a full-screen app is in front): run
   `click move <x+12> 1`, `sleep 1.5`, and read the position again; it becomes y=3.
3. Open, capture, close, in one command so the menu is never left open:
   `click right <x+12> 14; sleep 1; screencapture -x -R<x-250>,0,560,560 shot.png; click esc`
   Use a right click: a plain left click on the item cycles the mode instead of opening the
   menu. The menu hangs below the item, rows about 24 pt apart. Put screenshots you keep in `memory/<topic>/artifacts/`.
4. Look at it: `read_file` returns no pixels for a PNG; open it in `html_preview` as
   `<img src="/abs/path/shot.png" style="width:560px">`.
5. To click a row, add the capture origin to the row's position in the image (points; on a Retina
   capture the PNG is twice the `-R` size, so halve its pixel coordinates — check with `sips -g pixelWidth`). Mode rows and checkboxes keep the
   menu open, so chain `click right …; sleep 1; click left <row>; sleep 0.5; screencapture …; click esc`.

Changing a checkbox changes the owner's real settings: note the value before, and put it
back afterwards the same way. Read stored values with
`defaults read com.tonioriol.adrenaline | grep -E 'Adrenaline\.(auto|on)\.'`.
