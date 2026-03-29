-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (C) 2026 Zach Podbielniak

-- email-nvim: plugin commands
if vim.g.loaded_email_nvim then
    return
end
vim.g.loaded_email_nvim = true

vim.api.nvim_create_user_command('Email', function(cmd)
    local folder = cmd.args ~= '' and cmd.args or nil
    require('email-nvim').open(folder)
end, {
    nargs = '?',
    desc  = 'Open email inbox',
})

vim.api.nvim_create_user_command('EmailCompose', function()
    require('email-nvim').compose()
end, {
    desc = 'Compose a new email',
})

vim.api.nvim_create_user_command('EmailFolders', function()
    require('email-nvim').folders()
end, {
    desc = 'List email folders',
})

vim.api.nvim_create_user_command('EmailSearch', function(cmd)
    require('email-nvim').search(cmd.args)
end, {
    nargs = '?',
    desc  = 'Search emails',
})

vim.api.nvim_create_user_command('EmailHelp', function()
    require('email-nvim').help()
end, {
    desc = 'Show email-nvim keybind and config reference',
})
