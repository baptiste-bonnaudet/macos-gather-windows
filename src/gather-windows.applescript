-- gather-windows.applescript
-- Source for the GatherWindows applet. Ansible compiles this into
-- /Applications/GatherWindows.app (via osacompile) and signs it with a
-- self-signed, System-keychain-trusted certificate, so the window-repatriation
-- logic runs under a STABLE app identity. That matters for macOS TCC: you grant
-- Accessibility to "GatherWindows" once per user and it sticks,
-- instead of fighting the per-invocation attribution of the shared
-- /usr/bin/osascript binary (which cannot be reliably granted when launched
-- from the Apple Shortcuts background runner -> the -25211 "osascript is not
-- allowed assistive access" error).
--
-- Repatriates windows stranded off-screen after an external display is
-- disconnected: walks every regular app window and, for any window that falls
-- (partly) outside the current main display, shrinks it to fit and nudges it
-- fully back on-screen. Appends a diagnostic summary to
-- ~/Library/Logs/gather-windows.log on every run.

use framework "AppKit"
use scripting additions

on run
	-- Insets so windows don't hide under the menu bar or sit flush to the edges.
	set menuBarInset to 38
	set edgePadding to 8

	-- Main-display frame, straight from AppKit. NSScreen's mainScreen always has
	-- its origin at {0,0} and reports ONLY the built-in screen's size, regardless
	-- of what else is attached. We deliberately do NOT use Finder's
	-- `bounds of window of desktop`: that returns the UNION of every connected
	-- display (e.g. 3432x1080 with a 4K external beside the laptop), so with a
	-- second monitor live the off-screen test below treats the whole external as
	-- on-screen and nothing gets repatriated. Report (don't swallow) a failure.
	try
		set mainFrame to (current application's NSScreen's mainScreen()'s frame())
		set screenW to (item 1 of (item 2 of mainFrame)) as integer
		set screenH to (item 2 of (item 2 of mainFrame)) as integer
	on error errMsg number errNum
		my logLine("FATAL nsscreen: " & errNum & " " & errMsg)
		return
	end try

	set usableLeft to edgePadding
	set usableTop to menuBarInset
	set usableRight to screenW - edgePadding
	set usableBottom to screenH - edgePadding
	set maxW to usableRight - usableLeft
	set maxH to usableBottom - usableTop

	set movedCount to 0
	set skippedCount to 0
	set errCount to 0
	set firstErr to ""

	tell application "System Events"
		-- Deprecated but still-useful signal: false => this process lacks
		-- Accessibility, so window position/size calls will all fail silently.
		set axEnabled to (UI elements enabled)
		set procList to (every application process whose background only is false)
		repeat with proc in procList
			try
				repeat with win in (windows of proc)
					try
						set {wx, wy} to position of win
						set {ww, wh} to size of win

						-- Only touch windows that are (partly) off the main display.
						set offScreen to (wx < 0) or (wy < usableTop) or ((wx + ww) > screenW) or ((wy + wh) > screenH)
						if offScreen then
							-- Shrink windows larger than the built-in screen so they fit.
							set newW to ww
							set newH to wh
							if newW > maxW then set newW to maxW
							if newH > maxH then set newH to maxH
							if {newW, newH} is not {ww, wh} then
								set size of win to {newW, newH}
								set {ww, wh} to size of win
							end if

							-- Clamp the top-left so the whole window lands on-screen.
							set newX to wx
							set newY to wy
							if newX < usableLeft then set newX to usableLeft
							if newY < usableTop then set newY to usableTop
							if (newX + ww) > usableRight then set newX to (usableRight - ww)
							if (newY + wh) > usableBottom then set newY to (usableBottom - wh)
							if newX < usableLeft then set newX to usableLeft
							if newY < usableTop then set newY to usableTop

							if {newX, newY} is not {wx, wy} then
								set position of win to {newX, newY}
								set movedCount to movedCount + 1
							else
								set skippedCount to skippedCount + 1
							end if
						else
							set skippedCount to skippedCount + 1
						end if
					on error errMsg number errNum
						set errCount to errCount + 1
						if firstErr is "" then set firstErr to (errNum as text) & " " & errMsg
					end try
				end repeat
			on error errMsg number errNum
				set errCount to errCount + 1
				if firstErr is "" then set firstErr to (errNum as text) & " " & errMsg
			end try
		end repeat
	end tell

	my logLine("axEnabled=" & axEnabled & " screen=" & screenW & "x" & screenH & ¬
		" moved=" & movedCount & " skipped=" & skippedCount & ¬
		" errors=" & errCount & " firstErr=[" & firstErr & "]")
end run

-- Append a timestamped line to ~/Library/Logs/gather-windows.log.
on logLine(msg)
	set logPath to (POSIX path of (path to home folder)) & "Library/Logs/gather-windows.log"
	set ts to do shell script "date '+%Y-%m-%d %H:%M:%S'"
	do shell script "printf '%s %s\\n' " & quoted form of ts & " " & quoted form of msg & " >> " & quoted form of logPath
end logLine
