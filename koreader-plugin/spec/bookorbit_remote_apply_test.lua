-- Server changes applied to the open book are marked on its ReaderUI while they
-- are applied, so the AnnotationsModified events they raise are not taken for
-- the reader's own edits.

package.path = "koreader-plugin/bookorbit.koplugin/?.lua;" .. package.path

local BookOrbitRemoteApply = require("bookorbit_remote_apply")

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

local ui = {}
assertEqual(BookOrbitRemoteApply.active(ui), false, "nothing is marked before an apply")
assertEqual(BookOrbitRemoteApply.active(nil), false, "a missing reader is never marked")

local seen, nested
local a, b, c = BookOrbitRemoteApply.run(ui, function(x, y)
    seen = BookOrbitRemoteApply.active(ui)
    BookOrbitRemoteApply.run(ui, function() end)
    nested = BookOrbitRemoteApply.active(ui)
    return x, y, nil
end, 1, 2)
assertEqual(seen, true, "the reader is marked while changes apply")
assertEqual(nested, true, "a nested apply keeps the outer mark")
assertEqual(a, 1, "the apply's results come back")
assertEqual(b, 2, "all of them")
assertEqual(c, nil, "including a trailing nil")
assertEqual(BookOrbitRemoteApply.active(ui), false, "the mark is cleared afterwards")

local ok, err = pcall(BookOrbitRemoteApply.run, ui, function() error("apply failed", 0) end)
assertEqual(ok, false, "an apply error still reaches the caller")
assertEqual(err, "apply failed", "unchanged")
assertEqual(BookOrbitRemoteApply.active(ui), false, "a failed apply never leaves local edits muted")

local other = {}
BookOrbitRemoteApply.run(ui, function()
    assertEqual(BookOrbitRemoteApply.active(other), false, "only the book being applied to is marked")
end)

print("bookorbit_remote_apply_test: ok")
