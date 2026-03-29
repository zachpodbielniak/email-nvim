-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: configuration defaults and merge
local M = {}

M.defaults = {
    email_cmd      = 'email.c',           -- path/name of the email CLI
    config_file    = nil,                  -- override email.yaml path (nil = use default)
    from           = nil,                  -- from address (required for compose)
    signature      = nil,                  -- signature string (inserted below -- separator)
    default_folder = 'INBOX',             -- folder to open by default
    date_format    = '%b %d',             -- date display in inbox
    inbox_limit    = 50,                  -- max messages to fetch
    auto_mark_read = false,               -- mark emails read when opened
    confirm_delete = true,                -- confirm before deleting on :w
    confirm_send   = true,                -- confirm before sending on :w

    -- MIME content converters: keyed by content-type pattern, value is a shell
    -- command string.  The raw body is piped to stdin; stdout replaces the body.
    -- Use %{charset} as a placeholder for the message's charset (defaults to utf-8).
    converters = {
        ['text/html'] = 'w3m -dump -o display_link_number=1 -T text/html -I %{charset} -O utf-8',
    },
}

function M.merge(user_opts)
    return vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), user_opts or {})
end

return M
