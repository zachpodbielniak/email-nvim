-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: reader buffer — display a single email message
local M = {}

local backend = require('email-nvim.backend')

local ns = vim.api.nvim_create_namespace('email-nvim-reader')

-- bufnr -> state
local states = {}

local function get_state(bufnr)
    return states[bufnr]
end

-- ============================================================================
-- Rendering
-- ============================================================================

local function render(bufnr)
    local state = get_state(bufnr)
    if not state then return end

    if state.loading then
        vim.bo[bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '  Loading...' })
        vim.bo[bufnr].modifiable = false
        return
    end

    local msg = state.message
    if not msg then
        vim.bo[bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '  (message not found)' })
        vim.bo[bufnr].modifiable = false
        return
    end

    local lines = {}

    -- Headers
    table.insert(lines, 'From:    ' .. (msg.from or '(unknown)'))
    table.insert(lines, 'To:      ' .. (msg.to or ''))
    if msg.cc and msg.cc ~= '' then
        table.insert(lines, 'Cc:      ' .. msg.cc)
    end
    table.insert(lines, 'Subject: ' .. (msg.subject or '(no subject)'))
    table.insert(lines, 'Date:    ' .. (msg.date or ''))

    -- Attachments
    if msg.attachments and #msg.attachments > 0 then
        local att_names = {}
        for _, a in ipairs(msg.attachments) do
            table.insert(att_names, a.filename or a.name or '(unnamed)')
        end
        table.insert(lines, 'Attach:  ' .. table.concat(att_names, ', '))
    end

    -- Separator
    local width = vim.api.nvim_win_get_width(0)
    table.insert(lines, string.rep('─', math.min(width, 80)))

    state._body_start = #lines + 1

    -- Body — run through converter if mime type matches
    local body = msg.body or ''
    local content_type = msg.content_type or ''
    local charset = msg.charset or 'utf-8'

    -- Content sniffing fallback: detect HTML when email.c doesn't report content_type
    if content_type == '' then
        local trimmed = body:match('^%s*(.-)$')
        if trimmed and (
            trimmed:match('^<!DOCTYPE') or
            trimmed:match('^<html') or
            trimmed:match('^<HTML') or
            trimmed:match('^<head') or
            trimmed:match('^<HEAD') or
            trimmed:match('^<%?xml')
        ) then
            content_type = 'text/html'
        end
    end

    local cfg = require('email-nvim.config')
    local converters = cfg.defaults.converters or {}

    for pattern, cmd_tpl in pairs(converters) do
        if content_type:match(pattern) then
            local cmd = cmd_tpl:gsub('%%{charset}', charset)
            local result = vim.fn.system(cmd, body)
            if vim.v.shell_error == 0 and result ~= '' then
                body = result
            end
            break
        end
    end

    for line in (body .. '\n'):gmatch('([^\n]*)\n') do
        table.insert(lines, line)
    end

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].modified = false

    -- Highlights
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    for i = 0, state._body_start - 2 do
        if lines[i + 1] and lines[i + 1]:match('^─') then
            vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailSeparator', i, 0, -1)
        else
            vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailHeader', i, 0, -1)
        end
    end

    -- Buffer name
    local subject = msg.subject or 'email'
    pcall(vim.api.nvim_buf_set_name, bufnr, 'email: ' .. subject:sub(1, 40))

    -- Cursor on body start
    pcall(vim.api.nvim_win_set_cursor, 0, { state._body_start, 0 })
end

-- ============================================================================
-- Open
-- ============================================================================

function M.open(folder, uid, inbox_bufnr)
    local bufnr = vim.api.nvim_create_buf(true, true)
    states[bufnr] = {
        folder       = folder,
        uid          = uid,
        inbox_bufnr  = inbox_bufnr,
        message      = nil,
        loading      = true,
        _body_start  = 1,
    }

    vim.bo[bufnr].bufhidden  = 'wipe'
    vim.bo[bufnr].buflisted  = true
    vim.bo[bufnr].swapfile   = false
    vim.bo[bufnr].buftype    = 'nofile'
    vim.bo[bufnr].filetype   = 'email-reader'
    vim.bo[bufnr].modifiable = false

    vim.api.nvim_create_autocmd('BufWipeout', {
        buffer = bufnr,
        once   = true,
        callback = function()
            states[bufnr] = nil
        end,
    })

    -- Keymaps
    local function nmap(keys, fn, desc)
        if type(keys) == 'string' then keys = { keys } end
        for _, k in ipairs(keys) do
            vim.keymap.set('n', k, fn, {
                buffer = bufnr, noremap = true, silent = true, desc = desc,
            })
        end
    end

    nmap('<BS>', function()
        if inbox_bufnr and vim.api.nvim_buf_is_valid(inbox_bufnr) then
            vim.api.nvim_set_current_buf(inbox_bufnr)
        end
    end, 'Back to inbox')

    nmap('r', function()
        local state = get_state(bufnr)
        if not state or not state.message then return end
        local compose = require('email-nvim.compose')
        compose.open({
            to = { state.message.from },
            subject = 'Re: ' .. (state.message.subject or ''),
            in_reply_to = state.message.message_id,
            quote_body = state.message.body,
        })
    end, 'Reply')

    nmap('R', function()
        local state = get_state(bufnr)
        if not state or not state.message then return end
        local msg = state.message

        -- Reply-all: to = from + to (minus self), cc = cc
        local cfg = require('email-nvim.config')
        local all_to = {}
        if msg.from then table.insert(all_to, msg.from) end
        -- Add original To: recipients minus self
        if msg.to then
            for addr in msg.to:gmatch('[^,;]+') do
                addr = vim.trim(addr)
                if addr ~= '' and (not cfg.defaults.from or addr ~= cfg.defaults.from) then
                    table.insert(all_to, addr)
                end
            end
        end

        local compose = require('email-nvim.compose')
        compose.open({
            to = all_to,
            cc_str = msg.cc,
            subject = 'Re: ' .. (msg.subject or ''),
            in_reply_to = msg.message_id,
            quote_body = msg.body,
        })
    end, 'Reply all')

    nmap('f', function()
        local state = get_state(bufnr)
        if not state or not state.message then return end
        local msg = state.message

        local fwd_body = '\n\n---------- Forwarded message ----------\n'
            .. 'From: ' .. (msg.from or '') .. '\n'
            .. 'Subject: ' .. (msg.subject or '') .. '\n'
            .. 'Date: ' .. (msg.date or '') .. '\n\n'
            .. (msg.body or '')

        local compose = require('email-nvim.compose')
        compose.open({
            subject = 'Fwd: ' .. (msg.subject or ''),
            body = fwd_body,
        })
    end, 'Forward')

    nmap('c', function()
        require('email-nvim.compose').open()
    end, 'Compose new email')

    vim.api.nvim_set_current_buf(bufnr)
    render(bufnr)

    -- Fetch the full message
    backend.read_message(folder, uid, function(msg, err)
        local state = get_state(bufnr)
        if not state then return end
        state.loading = false
        if err then
            vim.notify('email-nvim: ' .. err, vim.log.levels.ERROR)
        else
            state.message = msg
        end
        render(bufnr)
    end)
end

return M
