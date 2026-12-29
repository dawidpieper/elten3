; Elten 3, GPL-3.0-or-later
; Let Elten handle reading commands in its custom text fields.
; Elsewhere the standard JAWS scripts keep their normal behaviour.
include "HJConst.jsh"

const
    wmEltenReading = 0x8053

int function EltenRead(int direction)
    var handle win
    let win = GetFocus()
    if GetWindowClass(win) == "ELTENMAINWND" then
        return SendMessage(win, wmEltenReading, direction, 0)
    endIf
    return false
endFunction

script SayAll(optional int ignoreSayAllSynth)
    if !EltenRead(0x28) then
        PerformScript SayAll(ignoreSayAllSynth)
    endIf
endScript

script SayLine()
    if !EltenRead(0x26) then
        PerformScript SayLine()
    endIf
endScript
