-- email-nvim: compose buffer — write emails with vim motions
local M = {}

local backend = require('email-nvim.backend')

local ns = vim.api.nvim_create_namespace('email-nvim-compose')

-- bufnr -> state
local states = {}

local function get_state(bufnr)
    return states[bufnr]
end

-- ============================================================================
-- Header Parsing
-- ============================================================================

-- Parse addresses from a CSV/semicolon-separated string
local function parse_addresses(str)
    if not str or str == '' then return {} end
    local addrs = {}
    -- Split on comma or semicolon
    for addr in str:gmatch('[^,;]+') do
        addr = vim.trim(addr)
        if addr ~= '' then
            table.insert(addrs, addr)
        end
    end
    return addrs
end

-- Parse the header section from buffer lines.
-- Returns: { to={}, cc={}, bcc={}, subject="", separator_line=N }
-- Headers end at the first line matching "^─" or a blank line after headers.
local function parse_headers(lines)
    local headers = {
        to      = {},
        cc      = {},
        bcc     = {},
        subject = '',
    }

    local i = 1
    local current_key = nil

    while i <= #lines do
        local line = lines[i]

        -- Separator line marks end of headers
        if line:match('^─') then
            headers._separator_line = i
            break
        end

        -- Check for header line: "Key: value"
        local key, value = line:match('^(%a+):%s*(.*)')
        if key then
            key = key:lower()
            current_key = key
            if key == 'to' then
                headers.to = parse_addresses(value)
            elseif key == 'cc' then
                headers.cc = parse_addresses(value)
            elseif key == 'bcc' then
                headers.bcc = parse_addresses(value)
            elseif key == 'subject' then
                headers.subject = value
            end
        elseif current_key and line:match('^%s+') then
            -- Continuation line (indented) — append to current header
            local value = vim.trim(line)
            if current_key == 'to' then
                for _, a in ipairs(parse_addresses(value)) do
                    table.insert(headers.to, a)
                end
            elseif current_key == 'cc' then
                for _, a in ipairs(parse_addresses(value)) do
                    table.insert(headers.cc, a)
                end
            elseif current_key == 'bcc' then
                for _, a in ipairs(parse_addresses(value)) do
                    table.insert(headers.bcc, a)
                end
            elseif current_key == 'subject' then
                headers.subject = headers.subject .. ' ' .. value
            end
        else
            -- Non-header line before separator — treat as end of headers
            headers._separator_line = i
            break
        end

        i = i + 1
    end

    -- If we exhausted lines without a separator, body starts after last header
    if not headers._separator_line then
        headers._separator_line = i
    end

    return headers
end

-- ============================================================================
-- Template
-- ============================================================================

-- Build initial buffer lines for a compose buffer
local function build_template(opts)
    opts = opts or {}
    local cfg = require('email-nvim.config')
    local lines = {}

    -- To
    local to_str = ''
    if opts.to and #opts.to > 0 then
        to_str = table.concat(opts.to, ', ')
    end
    table.insert(lines, 'To: ' .. to_str)

    -- Cc
    local cc_str = opts.cc_str or ''
    if opts.cc and #opts.cc > 0 then
        cc_str = table.concat(opts.cc, ', ')
    end
    table.insert(lines, 'Cc: ' .. cc_str)

    -- Bcc
    local bcc_str = ''
    if opts.bcc and #opts.bcc > 0 then
        bcc_str = table.concat(opts.bcc, ', ')
    end
    table.insert(lines, 'Bcc: ' .. bcc_str)

    -- Subject
    table.insert(lines, 'Subject: ' .. (opts.subject or ''))

    -- Separator
    table.insert(lines, string.rep('─', 72))

    -- Body
    if opts.body then
        for line in (opts.body .. '\n'):gmatch('([^\n]*)\n') do
            table.insert(lines, line)
        end
    else
        table.insert(lines, '')
    end

    -- Quoted text (for replies)
    if opts.quote_body then
        table.insert(lines, '')
        for line in (opts.quote_body .. '\n'):gmatch('([^\n]*)\n') do
            table.insert(lines, '> ' .. line)
        end
    end

    -- Signature
    local sig = cfg.defaults.signature
    if sig and sig ~= '' then
        table.insert(lines, '')
        table.insert(lines, '-- ')
        for line in (sig .. '\n'):gmatch('([^\n]*)\n') do
            table.insert(lines, line)
        end
    end

    return lines
end

-- ============================================================================
-- Send
-- ============================================================================

local function handle_send(bufnr)
    local state = get_state(bufnr)
    if not state then return end

    local all_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local headers = parse_headers(all_lines)

    -- Validate
    if #headers.to == 0 then
        vim.notify('email-nvim: no recipients (To: is empty)', vim.log.levels.ERROR)
        return
    end
    if headers.subject == '' then
        vim.notify('email-nvim: no subject', vim.log.levels.WARN)
    end

    -- Extract body (everything after separator)
    local body_lines = {}
    local sep = headers._separator_line
    if sep then
        for i = sep + 1, #all_lines do
            table.insert(body_lines, all_lines[i])
        end
    end
    local body = table.concat(body_lines, '\n')

    local function do_send()
        vim.notify('email-nvim: sending...', vim.log.levels.INFO)

        local send_opts = {
            to      = headers.to,
            cc      = #headers.cc > 0 and headers.cc or nil,
            bcc     = #headers.bcc > 0 and headers.bcc or nil,
            subject = headers.subject,
            body    = body,
            in_reply_to = state.in_reply_to,
        }

        backend.send_email(send_opts, function(ok, msg)
            if ok then
                vim.notify('email-nvim: sent!', vim.log.levels.INFO)
                vim.bo[bufnr].modified = false
                -- Close compose buffer
                if vim.api.nvim_buf_is_valid(bufnr) then
                    vim.api.nvim_buf_delete(bufnr, { force = true })
                end
            else
                vim.notify('email-nvim: send failed: ' .. (msg or ''), vim.log.levels.ERROR)
            end
        end)
    end

    local cfg = require('email-nvim.config')
    if cfg.defaults.confirm_send then
        vim.schedule(function()
            local prompt = string.format('Send to %s? [y/N] ', table.concat(headers.to, ', '))
            vim.ui.input({ prompt = prompt }, function(input)
                if input and input:lower() == 'y' then
                    do_send()
                else
                    vim.notify('email-nvim: send cancelled', vim.log.levels.INFO)
                end
            end)
        end)
    else
        do_send()
    end
end

-- ============================================================================
-- Open
-- ============================================================================

function M.open(opts)
    opts = opts or {}

    local lines = build_template(opts)

    local bufnr = vim.api.nvim_create_buf(true, false)
    states[bufnr] = {
        in_reply_to = opts.in_reply_to,
    }

    vim.bo[bufnr].bufhidden  = 'hide'
    vim.bo[bufnr].buflisted  = true
    vim.bo[bufnr].swapfile   = false
    vim.bo[bufnr].buftype    = 'acwrite'
    vim.bo[bufnr].filetype   = 'email-compose'

    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modified = false

    pcall(vim.api.nvim_buf_set_name, bufnr, 'email: compose')

    -- Highlights
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    for i, line in ipairs(lines) do
        if line:match('^─') then
            vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailSeparator', i - 1, 0, -1)
        elseif line:match('^%a+:') then
            vim.api.nvim_buf_add_highlight(bufnr, ns, 'EmailHeader', i - 1, 0, -1)
        end
    end

    -- :w sends the email
    vim.api.nvim_create_autocmd('BufWriteCmd', {
        buffer   = bufnr,
        callback = function()
            handle_send(bufnr)
        end,
    })

    vim.api.nvim_create_autocmd('BufWipeout', {
        buffer = bufnr,
        once   = true,
        callback = function()
            states[bufnr] = nil
        end,
    })

    vim.api.nvim_set_current_buf(bufnr)

    -- Place cursor at end of To: line for immediate editing
    if #lines > 0 then
        local to_line = lines[1]
        pcall(vim.api.nvim_win_set_cursor, 0, { 1, #to_line })
    end
end

return M
