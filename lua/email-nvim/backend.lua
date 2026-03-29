-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: backend — shells out to email.c CLI
local M = {}

local _cfg = nil

function M.set_config(cfg)
    _cfg = cfg
end

-- Build the base command with optional --config
local function base_cmd()
    local parts = { _cfg.email_cmd }
    if _cfg.config_file then
        table.insert(parts, '--config')
        table.insert(parts, _cfg.config_file)
    end
    return parts
end

-- Run a command synchronously, return stdout string or nil + error
local function run_sync(args, stdin_data)
    local cmd = table.concat(args, ' ')
    if stdin_data then
        local tmp = vim.fn.tempname()
        local f = io.open(tmp, 'w')
        if f then
            f:write(stdin_data)
            f:close()
            cmd = cmd .. ' < ' .. vim.fn.shellescape(tmp)
        end
    end
    local output = vim.fn.system(cmd)
    local code = vim.v.shell_error
    if stdin_data then
        pcall(os.remove, vim.fn.tempname())
    end
    if code ~= 0 then
        return nil, vim.trim(output)
    end
    return output, nil
end

-- Run a command asynchronously, call on_done(ok, output) when complete
local function run_async(args, stdin_data, on_done)
    local stdout_chunks = {}
    local stderr_chunks = {}

    local opts = {
        stdout_buffered = true,
        stderr_buffered = true,
        on_stdout = function(_, data)
            if data then
                for _, line in ipairs(data) do
                    if line ~= '' then
                        table.insert(stdout_chunks, line)
                    end
                end
            end
        end,
        on_stderr = function(_, data)
            if data then
                for _, line in ipairs(data) do
                    if line ~= '' then
                        table.insert(stderr_chunks, line)
                    end
                end
            end
        end,
        on_exit = function(_, code)
            vim.schedule(function()
                local out = table.concat(stdout_chunks, '\n')
                if code ~= 0 then
                    local err = table.concat(stderr_chunks, '\n')
                    on_done(false, err ~= '' and err or out)
                else
                    on_done(true, out)
                end
            end)
        end,
    }

    if stdin_data then
        opts.stdin = 'pipe'
    end

    local job_id = vim.fn.jobstart(args, opts)
    if job_id <= 0 then
        vim.schedule(function()
            on_done(false, 'Failed to start command')
        end)
        return
    end

    if stdin_data then
        vim.fn.chansend(job_id, stdin_data)
        vim.fn.chanclose(job_id, 'stdin')
    end
end

-- Parse JSON output from email.c
local function parse_json(raw)
    if not raw or raw == '' then return nil end
    local ok, result = pcall(vim.fn.json_decode, raw)
    if ok then return result end
    return nil
end

-- ============================================================================
-- Public API
-- ============================================================================

-- Fetch messages from a folder. Returns list of {uid, date, from, subject, body?}
function M.read_messages(folder, opts, callback)
    opts = opts or {}
    local args = base_cmd()
    table.insert(args, 'read')
    table.insert(args, '--json')
    table.insert(args, '-f')
    table.insert(args, folder or _cfg.default_folder)
    table.insert(args, '-n')
    table.insert(args, tostring(opts.limit or _cfg.inbox_limit))

    if opts.unread then
        table.insert(args, '-u')
    end
    if opts.uid then
        table.insert(args, '--uid')
        table.insert(args, tostring(opts.uid))
        table.insert(args, '--full')
    end
    if opts.full then
        table.insert(args, '--full')
    end
    if opts.mark_read then
        table.insert(args, '--mark-read')
    end

    run_async(args, nil, function(ok, output)
        if not ok then
            callback(nil, output)
            return
        end
        local messages = parse_json(output)
        callback(messages or {}, nil)
    end)
end

-- Fetch a single message by UID with full body
function M.read_message(folder, uid, callback)
    M.read_messages(folder, {
        uid = uid,
        full = true,
        mark_read = _cfg.auto_mark_read,
    }, function(messages, err)
        if err then
            callback(nil, err)
            return
        end
        if messages and #messages > 0 then
            callback(messages[1], nil)
        else
            callback(nil, 'Message not found')
        end
    end)
end

-- Send an email. opts = {to={}, cc={}, bcc={}, subject, body, html, attach={}, reply_to, in_reply_to}
function M.send_email(opts, callback)
    local args = base_cmd()
    table.insert(args, 'send')

    if opts.to then
        for _, addr in ipairs(opts.to) do
            table.insert(args, '-t')
            table.insert(args, addr)
        end
    end
    if opts.cc then
        for _, addr in ipairs(opts.cc) do
            table.insert(args, '-c')
            table.insert(args, addr)
        end
    end
    if opts.bcc then
        for _, addr in ipairs(opts.bcc) do
            table.insert(args, '-b')
            table.insert(args, addr)
        end
    end
    if opts.subject then
        table.insert(args, '-s')
        table.insert(args, opts.subject)
    end
    if opts.html then
        table.insert(args, '--html')
    end
    if opts.attach then
        for _, file in ipairs(opts.attach) do
            table.insert(args, '-a')
            table.insert(args, file)
        end
    end
    if opts.reply_to then
        table.insert(args, '--reply-to')
        table.insert(args, opts.reply_to)
    end
    if opts.in_reply_to then
        table.insert(args, '--in-reply-to')
        table.insert(args, opts.in_reply_to)
    end

    table.insert(args, '--body')
    table.insert(args, opts.body or '')

    run_async(args, nil, function(ok, output)
        callback(ok, vim.trim(output))
    end)
end

-- Delete messages by UID list
function M.delete_messages(folder, uids, callback)
    if #uids == 0 then
        callback(true, 'Nothing to delete')
        return
    end

    local args = base_cmd()
    table.insert(args, 'rm')
    table.insert(args, '-f')
    table.insert(args, folder)
    for _, uid in ipairs(uids) do
        table.insert(args, tostring(uid))
    end

    run_async(args, nil, function(ok, output)
        callback(ok, vim.trim(output))
    end)
end

-- Move messages to another folder
function M.move_messages(src_folder, dest_folder, uids, callback)
    if #uids == 0 then
        callback(true, 'Nothing to move')
        return
    end

    local args = base_cmd()
    table.insert(args, 'move')
    table.insert(args, '-f')
    table.insert(args, src_folder)
    table.insert(args, '-d')
    table.insert(args, dest_folder)
    for _, uid in ipairs(uids) do
        table.insert(args, tostring(uid))
    end

    run_async(args, nil, function(ok, output)
        callback(ok, vim.trim(output))
    end)
end

-- List folders
function M.list_folders(callback)
    local args = base_cmd()
    table.insert(args, 'folders')

    run_async(args, nil, function(ok, output)
        if not ok then
            callback(nil, output)
            return
        end
        local folders = {}
        for line in output:gmatch('[^\n]+') do
            local trimmed = vim.trim(line)
            if trimmed ~= '' then
                table.insert(folders, trimmed)
            end
        end
        callback(folders, nil)
    end)
end

-- Get folder counts
function M.folder_count(folder, callback)
    local args = base_cmd()
    table.insert(args, 'count')
    table.insert(args, '--json')
    table.insert(args, '-f')
    table.insert(args, folder)

    run_async(args, nil, function(ok, output)
        if not ok then
            callback(nil, output)
            return
        end
        local data = parse_json(output)
        callback(data, nil)
    end)
end

-- Search messages
function M.search(folder, query, callback)
    local args = base_cmd()
    table.insert(args, 'search')
    table.insert(args, '--json')
    table.insert(args, '-f')
    table.insert(args, folder)

    if query.from then
        table.insert(args, '--from')
        table.insert(args, query.from)
    end
    if query.subject then
        table.insert(args, '--subject')
        table.insert(args, query.subject)
    end
    if query.since then
        table.insert(args, '--since')
        table.insert(args, query.since)
    end
    if query.before then
        table.insert(args, '--before')
        table.insert(args, query.before)
    end
    if query.body then
        table.insert(args, '--body')
        table.insert(args, query.body)
    end
    if query.unread then
        table.insert(args, '-u')
    end
    if query.limit then
        table.insert(args, '-n')
        table.insert(args, tostring(query.limit))
    end

    run_async(args, nil, function(ok, output)
        if not ok then
            callback(nil, output)
            return
        end
        local messages = parse_json(output)
        callback(messages or {}, nil)
    end)
end

-- Flag messages
function M.flag_messages(folder, uids, action, flag_name, callback)
    local args = base_cmd()
    table.insert(args, 'flag')
    table.insert(args, '-f')
    table.insert(args, folder)
    table.insert(args, '--' .. action)
    table.insert(args, flag_name)
    for _, uid in ipairs(uids) do
        table.insert(args, tostring(uid))
    end

    run_async(args, nil, function(ok, output)
        callback(ok, vim.trim(output))
    end)
end

return M
