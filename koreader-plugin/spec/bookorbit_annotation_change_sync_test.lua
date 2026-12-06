-- Sync on annotation change: a highlight, note or bookmark changed in the open
-- book schedules one exchange for that book through the open-annotation
-- scheduler and the sync coordinator. Changes the plugin applies from the
-- server do not schedule another, and an edit never wakes Wi-Fi.

package.path = "koreader-plugin/bookorbit.koplugin/?.lua;" .. package.path

local timers = {}
local network = { connected = true, rerun_requests = 0 }
for _, name in ipairs({ "device", "dispatcher", "ui/widget/infomessage",
    "ui/widget/notification", "pluginshare", "ui/trapper", "logger",
    "libs/libkoreader-lfs", "ffi/sha2", "ffi/util", "bookorbit_api", "bookorbit_catalog",
    "bookorbit_lifecycle_outbox", "bookorbit_state", "bookorbit_stats_reader", "bookorbit_menu_pin" }) do
    package.loaded[name] = {}
end
package.loaded["logger"] = { dbg = function() end, err = function() end, warn = function() end, info = function() end }
package.loaded["ui/uimanager"] = {
    scheduleIn = function(_, delay, callback) table.insert(timers, { delay = delay, callback = callback }) end,
    unschedule = function() end,
    nextTick = function() end,
}
package.loaded["ui/network/manager"] = {
    isConnected = function() return network.connected end,
    willRerunWhenConnected = function()
        network.rerun_requests = network.rerun_requests + 1
        return true
    end,
}
package.loaded["gettext"] = function(text) return text end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, value) return value end }
for _, name in ipairs({ "bookorbit_main_menu", "bookorbit_progress_sync", "bookorbit_updater", "bookorbit_activity" }) do
    package.loaded[name] = { install = function() end }
end
package.loaded["bookorbit_sync_job_runner"] = { prepare = function(job) return job end }
package.loaded["bookorbit_book_sync"] = { isRunning = function() return false end }
package.loaded["bookorbit_sweep"] = { isRunning = function() return false end }
package.loaded["bookorbit_bookmarks"] = { enabled = function() return false end }
package.loaded["bookorbit_sidecar"] = {
    sidecarState = function() return "known" end,
    isMarked = function() return true end,
    markLive = function() end,
}
package.loaded["bookorbit_highlight_summary"] = {
    add = function(summary) return summary end,
    hasRemoteChanges = function() return false end,
    hasRemoteBookmarkChanges = function() return false end,
}

local matched_books = {}
package.loaded["bookorbit_state_manager"] = {
    getBook = function(digest) return matched_books[digest] end,
    session = function()
        return {
            getBook = function(_, digest) return matched_books[digest] end,
            flush = function() end,
        }
    end,
}

local exchanges = {}
local on_exchange
package.loaded["bookorbit_annotations"] = {
    exchangeOpenBook = function(opts)
        table.insert(exchanges, opts.digest)
        if on_exchange then on_exchange(opts) end
        return { uploaded = 1, applied = 0, deleted = 0, failed = 0, had_errors = false }
    end,
}
G_reader_settings = { flush = function() end }

local Plugin = dofile("koreader-plugin/bookorbit.koplugin/main.lua")
local BookOrbitRemoteApply = require("bookorbit_remote_apply")

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

local function runTimers()
    while #timers > 0 do
        table.remove(timers, 1).callback()
    end
end

local function enabledSettings()
    return {
        server_url = "https://books.example",
        username = "reader",
        userkey = "key",
        auto_sync = true,
        annotation_sync = true,
        annotation_sync_on_change = true,
    }
end

local function newPlugin(settings)
    timers = {}
    exchanges = {}
    on_exchange = nil
    network.connected = true
    network.rerun_requests = 0
    matched_books = { ["digest-a"] = { fileId = 1 } }
    local plugin = setmetatable({
        settings = settings or enabledSettings(),
        in_reader = true,
        digest = "digest-a",
        ui = { document = { file = "/books/a.epub" }, annotation = { annotations = {} }, doc_settings = {} },
    }, { __index = Plugin })
    plugin.getDocumentDigest = function(self) return self.ui.document and self.digest or nil end
    plugin.newClient = function() return {} end
    plugin.recordHighlightSync = function() end
    return plugin
end

-- Off by default, and off unless everything it builds on is on.
assertEqual(Plugin.default_settings.annotation_sync_on_change, false, "the setting defaults to off")
local defaults = enabledSettings()
defaults.annotation_sync_on_change = nil
local plugin = newPlugin(defaults)
assertEqual(plugin:onAnnotationsModified(), nil, "the handler never consumes the event")
assertEqual(#timers, 0, "a setting never saved leaves edits to the close sync")

for _, key in ipairs({ "auto_sync", "annotation_sync" }) do
    local settings = enabledSettings()
    settings[key] = false
    plugin = newPlugin(settings)
    plugin:onAnnotationsModified()
    assertEqual(#timers, 0, key .. " off turns the change sync off")
end

local signed_out = enabledSettings()
signed_out.userkey = nil
plugin = newPlugin(signed_out)
plugin:onAnnotationsModified()
assertEqual(#timers, 0, "a signed-out plugin schedules nothing")

plugin = newPlugin()
plugin.in_reader = false
plugin:onAnnotationsModified()
assertEqual(#timers, 0, "the file manager instance ignores the event")

plugin = newPlugin()
matched_books = {}
plugin:onAnnotationsModified()
assertEqual(#timers, 0, "an unmatched book is left to the open and close syncs")

plugin = newPlugin()
matched_books["digest-a"].positionIncompatible = true
plugin:onAnnotationsModified()
assertEqual(#timers, 0, "a position-incompatible copy exchanges nothing")

-- A burst of changes is one exchange of the open book.
plugin = newPlugin()
for _ = 1, 5 do plugin:onAnnotationsModified() end
assertEqual(timers[#timers].delay, 5, "a change waits for the burst to settle")
runTimers()
assertEqual(#exchanges, 1, "five changes make one exchange")
assertEqual(exchanges[1], "digest-a", "the exchange is for the open book")
assertEqual(plugin.annotation_change_pending, nil, "a started exchange clears the pending edit")

-- Changes applied from the server are not sent back.
plugin = newPlugin()
BookOrbitRemoteApply.run(plugin.ui, function() plugin:onAnnotationsModified() end)
assertEqual(#timers, 0, "a server change applied to the book schedules nothing")
on_exchange = function()
    BookOrbitRemoteApply.run(plugin.ui, function() plugin:onAnnotationsModified() end)
end
plugin:onAnnotationsModified()
runTimers()
assertEqual(#exchanges, 1, "the exchange's own apply does not start another")

-- An edit made while an exchange waits on the server is the reader's own.
plugin = newPlugin()
on_exchange = function()
    on_exchange = nil
    plugin:onAnnotationsModified()
end
plugin:onAnnotationsModified()
runTimers()
assertEqual(#exchanges, 2, "an edit during an exchange gets an exchange of its own")

-- A change made while another sync runs waits for it in the coordinator.
plugin = newPlugin()
local finish_other
plugin:submitSyncJob{ family = "sweep", async = true, run = function(done) finish_other = done end }
plugin:onAnnotationsModified()
runTimers()
assertEqual(#exchanges, 0, "the exchange does not run beside another sync")
finish_other()
assertEqual(#exchanges, 1, "it runs once the other sync finishes")

-- Offline: nothing wakes Wi-Fi, and the connection brings the edit.
plugin = newPlugin()
network.connected = false
plugin:onAnnotationsModified()
runTimers()
assertEqual(#exchanges, 0, "an offline edit is not exchanged")
assertEqual(network.rerun_requests, 0, "an offline edit never asks for Wi-Fi")
assertEqual(plugin.annotation_change_pending, true, "the edit stays pending")
network.connected = true
plugin.requestLifecycleOutboxDrain = function() end
plugin.requestProgressPull = function() end
plugin.requestUpdateCheck = function() end
plugin:_onNetworkConnected()
runTimers()
assertEqual(#exchanges, 1, "the connection sends the pending edit")

local skip_offline = enabledSettings()
skip_offline.skip_sync_when_offline = true
plugin = newPlugin(skip_offline)
network.connected = false
plugin:onAnnotationsModified()
runTimers()
assertEqual(plugin.annotation_change_pending, true, "a run skipped offline keeps the edit pending")

-- Sleep carries the change itself.
plugin = newPlugin()
package.loaded["bookorbit_book_sync"].capture = function() return { digest = "digest-a" } end
plugin.enqueueLifecycleSnapshot = function() return {} end
plugin.requestLifecycleOutboxDrain = function() end
plugin:onAnnotationsModified()
plugin:_onSuspend()
runTimers()
assertEqual(#exchanges, 0, "a change sync waiting at sleep is dropped for the sleep snapshot")
assertEqual(plugin.annotation_change_pending, nil, "the sleep snapshot carries the edit")

-- The timer never syncs a book that is no longer open.
plugin = newPlugin()
plugin:onAnnotationsModified()
plugin.ui.document = nil
runTimers()
assertEqual(#exchanges, 0, "a closed book is left to its close sync")

plugin = newPlugin()
plugin:onAnnotationsModified()
plugin.digest = "digest-b"
runTimers()
assertEqual(#exchanges, 0, "another book opened meanwhile is not exchanged for this one")

print("bookorbit_annotation_change_sync_test: ok")
