-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: folders buffer — navigate IMAP folders
local M = {}

local backend = require('email-nvim.backend')

local ns = vim.api.nvim_create_namespace('email-nvim-folders')

-- Only one folders buffer at a time
local _bufnr = nil
local _folders = {}
local _loading = false
local _header_lines = 2

-- ============================================================================
-- Rendering
-- ============================================================================

local function render(bufnr)
    if _loading then
        vim.bo[bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '  Loading folders...' })
        vim.bo[bufnr].modifiable = false
        return
    end

    local lines = {}
    table.insert(lines, '  Folders')
    table.insert(lines, string.rep('─', 40))

    if #_folders == 0 then
        table.insert(lines, '  (no folders)')
    else
        for _, folder in ipairs(_folders) do
            table.insert(lines, '  ' .. folder)
        end
    end

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].modified = false

    -- Highlights
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailHeader', 0, 0, -1)
    vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailSeparator', 1, 0, -1)

    pcall(vim.api.nvim_buf_set_name, bufnr, 'email: folders')

    -- Cursor on first folder
    if #_folders > 0 then
        pcall(vim.api.nvim_win_set_cursor, 0, { _header_lines + 1, 0 })
    end
end

-- ============================================================================
-- Open
-- ============================================================================

function M.open()
    -- Reuse existing folder buffer
    if _bufnr and vim.api.nvim_buf_is_valid(_bufnr) then
        vim.api.nvim_set_current_buf(_bufnr)
        M.fetch()
        return
    end

    local bufnr = vim.api.nvim_create_buf(true, true)
    _bufnr = bufnr

    vim.bo[bufnr].bufhidden  = 'hide'
    vim.bo[bufnr].buflisted  = true
    vim.bo[bufnr].swapfile   = false
    vim.bo[bufnr].buftype    = 'nofile'
    vim.bo[bufnr].filetype   = 'email-folders'
    vim.bo[bufnr].modifiable = false

    vim.api.nvim_create_autocmd('BufWipeout', {
        buffer = bufnr,
        once   = true,
        callback = function()
            _bufnr = nil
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

    nmap('<CR>', function()
        local lnum = vim.api.nvim_win_get_cursor(0)[1]
        local idx = lnum - _header_lines
        if idx >= 1 and idx <= #_folders then
            local folder = _folders[idx]
            local inbox = require('email-nvim.inbox')
            inbox.open(folder)
        end
    end, 'Open folder')

    nmap('gr', function()
        M.fetch()
    end, 'Refresh')

    vim.api.nvim_set_current_buf(bufnr)
    M.fetch()
end

-- ============================================================================
-- Fetch
-- ============================================================================

function M.fetch()
    if not _bufnr or not vim.api.nvim_buf_is_valid(_bufnr) then return end

    _loading = true
    render(_bufnr)

    backend.list_folders(function(folders, err)
        _loading = false
        if err then
            vim.notify('email-nvim: ' .. err, vim.log.levels.ERROR)
            _folders = {}
        else
            _folders = folders or {}
        end
        if _bufnr and vim.api.nvim_buf_is_valid(_bufnr) then
            render(_bufnr)
        end
    end)
end

return M
