-- email-nvim: inbox buffer — message list with delete-by-removing-lines
local M = {}

local backend = require('email-nvim.backend')

local ns = vim.api.nvim_create_namespace('email-nvim-inbox')
local ns_uid = vim.api.nvim_create_namespace('email-nvim-uid')

-- bufnr -> state
local states = {}

local function get_state(bufnr)
    return states[bufnr]
end

-- ============================================================================
-- Rendering
-- ============================================================================

-- Format a single message line for the inbox
local function format_message_line(msg, col_widths)
    local flag = '  '
    if msg._unread then
        flag = '* '
    end

    local from = msg.from or '(unknown)'
    local subject = msg.subject or '(no subject)'
    local date = msg.date or ''

    -- Truncate date to something short
    -- email.c returns RFC 2822 dates; extract just "Mon, 28 Mar" portion
    local short_date = date:match('^%a+,%s+(%d+%s+%a+)') or date:sub(1, 12)

    from = from:sub(1, col_widths.from)
    subject = subject:sub(1, col_widths.subject)

    return string.format('%s%-' .. col_widths.from .. 's  %-' .. col_widths.subject .. 's  %s',
        flag, from, subject, short_date)
end

-- Render the inbox buffer with current messages
function M.render(bufnr)
    local state = get_state(bufnr)
    if not state then return end

    if state.loading then
        vim.bo[bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { '  Loading...' })
        vim.bo[bufnr].modifiable = false
        return
    end

    local messages = state.messages or {}
    local lines = {}
    local uid_map = {}  -- lnum (1-indexed) -> uid

    -- Header line
    local width = vim.api.nvim_win_get_width(0)
    local col_widths = {
        from = math.max(20, math.floor(width * 0.25)),
        subject = math.max(30, math.floor(width * 0.45)),
    }

    local header = string.format('  %-' .. col_widths.from .. 's  %-' .. col_widths.subject .. 's  %s',
        'From', 'Subject', 'Date')
    table.insert(lines, header)
    table.insert(lines, string.rep('─', math.min(width, #header + 10)))

    state._header_lines = 2
    state._uid_map = {}
    state._orig_uids = {}

    for i, msg in ipairs(messages) do
        local line = format_message_line(msg, col_widths)
        table.insert(lines, line)
        local lnum = state._header_lines + i
        state._uid_map[lnum] = msg.uid
        table.insert(state._orig_uids, msg.uid)
    end

    if #messages == 0 then
        table.insert(lines, '  (no messages)')
    end

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modified = false

    -- Place extmarks on each message line so UIDs follow line deletions
    vim.api.nvim_buf_clear_namespace(bufnr, ns_uid, 0, -1)
    for i, msg in ipairs(messages) do
        local row = state._header_lines + i - 1  -- 0-indexed
        vim.api.nvim_buf_set_extmark(bufnr, ns_uid, row, 0, {
            id = i,
            right_gravity = false,
        })
        -- Store extmark_id -> uid mapping
        state._uid_map[i] = msg.uid
    end

    -- Apply highlights
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailHeader', 0, 0, -1)
    vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailSeparator', 1, 0, -1)

    for i, msg in ipairs(messages) do
        local lnum = state._header_lines + i - 1  -- 0-indexed
        if msg._unread then
            vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailUnread', lnum, 0, -1)
        end
    end

    -- Buf name
    local label = state.folder or 'INBOX'
    pcall(vim.api.nvim_buf_set_name, bufnr, 'email: ' .. label)

    -- Place cursor on first message
    local first_msg_line = state._header_lines + 1
    if #messages > 0 then
        pcall(vim.api.nvim_win_set_cursor, 0, { first_msg_line, 0 })
    end
end

-- ============================================================================
-- Fetching
-- ============================================================================

function M.fetch(bufnr, opts)
    local state = get_state(bufnr)
    if not state then return end

    state.loading = true
    M.render(bufnr)

    local fetch_opts = {
        limit = opts and opts.limit,
        unread = opts and opts.unread,
    }

    backend.read_messages(state.folder, fetch_opts, function(messages, err)
        state.loading = false
        if err then
            vim.notify('email-nvim: ' .. err, vim.log.levels.ERROR)
            state.messages = {}
        else
            state.messages = messages or {}
            -- Sort by UID descending so newest messages are at the top
            table.sort(state.messages, function(a, b)
                return (a.uid or 0) > (b.uid or 0)
            end)
        end
        M.render(bufnr)
    end)
end

-- ============================================================================
-- Write handler — delete removed messages
-- ============================================================================

function M.handle_write(bufnr)
    local state = get_state(bufnr)
    if not state then return end

    -- Collect UIDs still present via extmarks (they follow their lines)
    local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, ns_uid, 0, -1, {})
    local current_uids = {}
    for _, mark in ipairs(extmarks) do
        local mark_id = mark[1]
        local uid = state._uid_map[mark_id]
        if uid then
            current_uids[uid] = true
        end
    end

    -- Find deleted UIDs: in original but not in current
    local deleted_uids = {}
    for _, uid in ipairs(state._orig_uids) do
        if not current_uids[uid] then
            table.insert(deleted_uids, uid)
        end
    end

    if #deleted_uids == 0 then
        vim.bo[bufnr].modified = false
        vim.notify('email-nvim: no changes', vim.log.levels.INFO)
        return
    end

    local function do_delete()
        vim.notify(string.format('email-nvim: deleting %d message(s)...', #deleted_uids), vim.log.levels.INFO)

        backend.delete_messages(state.folder, deleted_uids, function(ok, msg)
            if ok then
                -- Remove deleted messages from state
                local new_messages = {}
                local deleted_set = {}
                for _, uid in ipairs(deleted_uids) do
                    deleted_set[uid] = true
                end
                for _, m in ipairs(state.messages) do
                    if not deleted_set[m.uid] then
                        table.insert(new_messages, m)
                    end
                end
                state.messages = new_messages
                M.render(bufnr)
                vim.notify(string.format('email-nvim: deleted %d message(s)', #deleted_uids), vim.log.levels.INFO)
            else
                vim.notify('email-nvim: delete failed: ' .. (msg or ''), vim.log.levels.ERROR)
                M.render(bufnr)  -- restore
            end
        end)
    end

    local cfg = require('email-nvim.config')
    if cfg.defaults.confirm_delete then
        vim.schedule(function()
            local prompt = string.format('Delete %d email(s)? [y/N] ', #deleted_uids)
            vim.ui.input({ prompt = prompt }, function(input)
                if input and input:lower() == 'y' then
                    do_delete()
                else
                    M.render(bufnr)  -- restore buffer
                    vim.notify('email-nvim: delete cancelled', vim.log.levels.INFO)
                end
            end)
        end)
    else
        do_delete()
    end
end

-- ============================================================================
-- Actions
-- ============================================================================

-- Get the UID of the message under cursor
function M.uid_at_cursor(bufnr)
    local state = get_state(bufnr)
    if not state then return nil end

    local row = vim.api.nvim_win_get_cursor(0)[1] - 1  -- 0-indexed
    -- Find extmark on or nearest before this row
    local marks = vim.api.nvim_buf_get_extmarks(bufnr, ns_uid, { row, 0 }, { row, -1 }, {})
    if #marks > 0 then
        local mark_id = marks[1][1]
        return state._uid_map[mark_id]
    end
    return nil
end

-- Get the message object under cursor
function M.message_at_cursor(bufnr)
    local state = get_state(bufnr)
    if not state then return nil end

    local uid = M.uid_at_cursor(bufnr)
    if not uid then return nil end

    for _, msg in ipairs(state.messages or {}) do
        if msg.uid == uid then return msg end
    end
    return nil
end

-- Open the email under cursor
function M.action_open(bufnr)
    local uid = M.uid_at_cursor(bufnr)
    if not uid then return end

    local state = get_state(bufnr)
    local reader = require('email-nvim.reader')
    reader.open(state.folder, uid, bufnr)
end

-- Reply to message under cursor
function M.action_reply(bufnr)
    local msg = M.message_at_cursor(bufnr)
    if not msg then return end

    local compose = require('email-nvim.compose')
    compose.open({
        to = { msg.from },
        subject = 'Re: ' .. (msg.subject or ''),
        in_reply_to = msg.message_id,
    })
end

-- Forward message under cursor
function M.action_forward(bufnr)
    local state = get_state(bufnr)
    local uid = M.uid_at_cursor(bufnr)
    if not uid then return end

    -- Fetch full message to include body
    backend.read_message(state.folder, uid, function(msg, err)
        if err or not msg then
            vim.notify('email-nvim: could not fetch message', vim.log.levels.ERROR)
            return
        end

        local compose = require('email-nvim.compose')
        local fwd_body = '\n\n---------- Forwarded message ----------\n'
            .. 'From: ' .. (msg.from or '') .. '\n'
            .. 'Subject: ' .. (msg.subject or '') .. '\n'
            .. 'Date: ' .. (msg.date or '') .. '\n\n'
            .. (msg.body or '')

        compose.open({
            subject = 'Fwd: ' .. (msg.subject or ''),
            body = fwd_body,
        })
    end)
end

-- Move message(s) to a folder (prompts for dest)
function M.action_move(bufnr)
    local uid = M.uid_at_cursor(bufnr)
    if not uid then return end

    local state = get_state(bufnr)

    vim.ui.input({ prompt = 'Move to folder: ' }, function(dest)
        if not dest or dest == '' then return end
        backend.move_messages(state.folder, dest, { uid }, function(ok, msg)
            if ok then
                vim.notify('email-nvim: moved to ' .. dest, vim.log.levels.INFO)
                M.fetch(bufnr)
            else
                vim.notify('email-nvim: move failed: ' .. (msg or ''), vim.log.levels.ERROR)
            end
        end)
    end)
end

-- Toggle flag on message under cursor
function M.action_toggle_flag(bufnr, flag_name)
    local uid = M.uid_at_cursor(bufnr)
    if not uid then return end

    local state = get_state(bufnr)
    -- Toggle: try to add; user can call again to remove
    backend.flag_messages(state.folder, { uid }, 'add', flag_name, function(ok, msg)
        if ok then
            vim.notify('email-nvim: flagged ' .. flag_name, vim.log.levels.INFO)
        else
            vim.notify('email-nvim: flag failed: ' .. (msg or ''), vim.log.levels.ERROR)
        end
    end)
end

-- ============================================================================
-- Keymaps
-- ============================================================================

local function setup_keymaps(bufnr)
    local function nmap(keys, fn, desc)
        if type(keys) == 'string' then keys = { keys } end
        for _, k in ipairs(keys) do
            vim.keymap.set('n', k, fn, {
                buffer = bufnr, noremap = true, silent = true, desc = desc,
            })
        end
    end

    nmap('<CR>',          function() M.action_open(bufnr) end, 'Open email')
    nmap('<BS>',          function()
        local folders = require('email-nvim.folders')
        folders.open()
    end, 'Folder list')
    nmap('r',             function() M.action_reply(bufnr) end, 'Reply')
    nmap('f',             function() M.action_forward(bufnr) end, 'Forward')
    nmap('c',             function()
        require('email-nvim.compose').open()
    end, 'Compose new email')
    nmap('m',             function() M.action_move(bufnr) end, 'Move to folder')
    nmap('s',             function() M.action_toggle_flag(bufnr, 'flagged') end, 'Star/flag')
    nmap('gr',            function() M.fetch(bufnr) end, 'Refresh')
    nmap('/',             function()
        vim.ui.input({ prompt = 'Search: ' }, function(query)
            if not query or query == '' then return end
            local state = get_state(bufnr)
            backend.search(state.folder, { subject = query }, function(messages, err)
                if err then
                    vim.notify('email-nvim: search failed: ' .. err, vim.log.levels.ERROR)
                    return
                end
                state.messages = messages or {}
                M.render(bufnr)
                vim.notify(string.format('email-nvim: %d result(s)', #(messages or {})), vim.log.levels.INFO)
            end)
        end)
    end, 'Search emails')
end

-- ============================================================================
-- Open / Close
-- ============================================================================

function M.open(folder, opts)
    local cfg = require('email-nvim.config')
    folder = folder or cfg.defaults.default_folder

    -- Reuse existing inbox buffer for this folder if one exists
    for buf, st in pairs(states) do
        if st.folder == folder and vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_set_current_buf(buf)
            M.fetch(buf, opts)
            return
        end
    end

    local bufnr = vim.api.nvim_create_buf(true, true)
    states[bufnr] = {
        folder      = folder,
        messages    = {},
        loading     = false,
        _header_lines = 2,
        _uid_map    = {},
        _orig_uids  = {},
    }

    vim.bo[bufnr].bufhidden  = 'hide'
    vim.bo[bufnr].buflisted  = true
    vim.bo[bufnr].swapfile   = false
    vim.bo[bufnr].buftype    = 'acwrite'
    vim.bo[bufnr].filetype   = 'email-inbox'

    -- :w triggers delete processing
    vim.api.nvim_create_autocmd('BufWriteCmd', {
        buffer   = bufnr,
        callback = function()
            M.handle_write(bufnr)
        end,
    })

    vim.api.nvim_create_autocmd('BufWipeout', {
        buffer = bufnr,
        once   = true,
        callback = function()
            states[bufnr] = nil
        end,
    })

    setup_keymaps(bufnr)

    vim.api.nvim_set_current_buf(bufnr)
    M.fetch(bufnr, opts)
end

return M
