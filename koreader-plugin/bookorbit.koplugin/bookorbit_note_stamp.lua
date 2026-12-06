--[[--
Dates note edits in the open book.

KOReader stamps datetime_updated only when a note save flips an item between
highlight and note, so rewriting an existing note's text leaves no edit time
and the next sync can only date it by when it ran: an older offline rewrite
then beats a later edit made elsewhere. Every note save, from the highlight
dialog or the bookmark list, ends in ReaderHighlight:writePdfAnnotation
("content", item, ...), for EPUBs too (it returns early there), so the open
book's ReaderHighlight is wrapped to stamp the item at that moment.

The same rewrite sends no AnnotationsModified event, so on_note_saved is how
the plugin hears of it.
]]

local BookOrbitNoteStamp = {}

local INSTALLED = "_bookorbit_note_stamp"

local function afterWrite(on_note_saved, item, ...)
    if on_note_saved then
        local ok, err = pcall(on_note_saved, item)
        if not ok then require("logger").warn("BookOrbit: note save hook failed:", err) end
    end
    return ...
end

function BookOrbitNoteStamp.install(ui, on_note_saved)
    local highlight = ui and ui.highlight
    if type(highlight) ~= "table" or highlight[INSTALLED] then return false end
    local original = highlight.writePdfAnnotation
    if type(original) ~= "function" then return false end
    highlight.writePdfAnnotation = function(self, action, item, content)
        if action ~= "content" or type(item) ~= "table" then
            return original(self, action, item, content)
        end
        if item.drawer then
            item.datetime_updated = os.date("%Y-%m-%d %H:%M:%S")
        end
        return afterWrite(on_note_saved, item, original(self, action, item, content))
    end
    highlight[INSTALLED] = true
    return true
end

return BookOrbitNoteStamp
