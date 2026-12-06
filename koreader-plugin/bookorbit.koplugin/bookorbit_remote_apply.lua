--[[--
Marks server changes being applied to the open book.

They reach it through ReaderAnnotation and ReaderBookmark, which report them
with the same AnnotationsModified event as the reader's own edits. The mark on
the ReaderUI tells the two apart, and is only up while changes are applied,
never across a request, so an edit made while a sync waits on the network is
still the reader's own.
]]

local BookOrbitRemoteApply = {}

local MARK = "_bookorbit_remote_apply"

local function finish(ui, previous, ok, ...)
    ui[MARK] = previous
    if not ok then error((...), 0) end
    return ...
end

function BookOrbitRemoteApply.run(ui, fn, ...)
    local previous = ui[MARK]
    ui[MARK] = true
    return finish(ui, previous, pcall(fn, ...))
end

function BookOrbitRemoteApply.active(ui)
    return type(ui) == "table" and ui[MARK] == true
end

return BookOrbitRemoteApply
