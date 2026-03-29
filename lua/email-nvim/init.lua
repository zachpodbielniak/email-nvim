-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: public API and setup
local M = {}

local config_mod = require('email-nvim.config')
local backend    = require('email-nvim.backend')
local inbox      = require('email-nvim.inbox')
local compose    = require('email-nvim.compose')
local folders    = require('email-nvim.folders')

M.config = config_mod.defaults

local HELP = [[
email-nvim — vim-native email client

Commands
  :Email [folder]    Open inbox (default: INBOX)
  :EmailCompose      Compose a new email
  :EmailFolders      List IMAP folders
  :EmailSearch [q]   Search emails by subject (prompts if no arg)
  :EmailHelp         Show this help

Inbox
  <CR>   Open email under cursor
  <BS>   Open folder list
  r      Reply to email under cursor
  f      Forward email under cursor
  c      Compose new email
  m      Move email to another folder
  s      Star / flag email
  gr     Refresh inbox
  /      Search emails

  Delete emails: remove lines (dd, V+d, etc.) then :w

Reader
  <BS>   Back to inbox
  r      Reply
  R      Reply all
  f      Forward
  c      Compose new email

Compose
  Edit To/Cc/Bcc/Subject headers directly, then body below ─── separator
  Addresses: comma or semicolon separated
  :w     Send
  :q!    Discard

Folders
  <CR>   Open folder
  gr     Refresh

Highlights (override in your colorscheme)
  EmailHeader      Header labels                 (default: Title)
  EmailSeparator   ─── separator line            (default: Comment)
  EmailUnread      Unread message indicator      (default: DiagnosticInfo)

Config options (pass to setup())
  email_cmd      = 'email.c'     Path/name of the email.c binary
  config_file    = nil           Override email.yaml path (nil = default)
  from           = nil           Your From address (required for compose)
  signature      = nil           Signature text (appended below -- separator)
  default_folder = 'INBOX'       Folder to open with :Email
  date_format    = '%b %d'       Date display format in inbox (strftime)
  inbox_limit    = 50            Max messages to fetch per folder
  auto_mark_read = false         Mark emails read when opened in reader
  confirm_delete = true          Confirm before deleting emails on :w
  confirm_send   = true          Confirm recipient(s) before sending on :w
  converters     = { ... }      MIME type → shell command for body conversion
                                Body piped to stdin, stdout replaces body.
                                %{charset} expands to the message charset.
                                Default: text/html → w3m -dump
]]

-- Define highlight groups (link to built-in groups so they adapt to colorschemes)
local function setup_highlights()
    vim.api.nvim_set_hl(0, 'EmailHeader',    { default = true, bold = true, link = 'Title' })
    vim.api.nvim_set_hl(0, 'EmailSeparator', { default = true, link = 'Comment' })
    vim.api.nvim_set_hl(0, 'EmailUnread',    { default = true, bold = true, link = 'DiagnosticInfo' })
end

function M.setup(user_opts)
    M.config = config_mod.merge(user_opts)

    -- Push config to backend
    backend.set_config(M.config)

    setup_highlights()

    -- Re-apply highlights when colorscheme changes
    vim.api.nvim_create_autocmd('ColorScheme', {
        group    = vim.api.nvim_create_augroup('EmailNvimHL', { clear = true }),
        callback = setup_highlights,
    })
end

-- Open inbox (default folder or specified)
function M.open(folder)
    folder = folder or M.config.default_folder
    inbox.open(folder)
end

-- Open compose buffer
function M.compose(opts)
    compose.open(opts)
end

-- Open folder list
function M.folders()
    folders.open()
end

-- Help screen
function M.help()
    local bufnr = vim.api.nvim_create_buf(true, true)
    vim.bo[bufnr].filetype   = 'help'
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(HELP, '\n'))
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].bufhidden  = 'wipe'
    pcall(vim.api.nvim_buf_set_name, bufnr, 'email-nvim: help')
    vim.keymap.set('n', 'q',     ':bwipeout<CR>', { buffer = bufnr, silent = true })
    vim.keymap.set('n', '<Esc>', ':bwipeout<CR>', { buffer = bufnr, silent = true })
    vim.cmd('split')
    vim.api.nvim_set_current_buf(bufnr)
end

-- Search (opens inbox with results)
function M.search(query)
    if not query or query == '' then
        vim.ui.input({ prompt = 'Search: ' }, function(input)
            if input and input ~= '' then
                M.search(input)
            end
        end)
        return
    end

    local folder = M.config.default_folder
    backend.search(folder, { subject = query }, function(messages, err)
        if err then
            vim.notify('email-nvim: search failed: ' .. err, vim.log.levels.ERROR)
            return
        end
        vim.notify(string.format('email-nvim: %d result(s)', #(messages or {})), vim.log.levels.INFO)
        -- Open inbox and inject results
        inbox.open(folder, { _search_results = messages })
    end)
end

return M
