# email-nvim

A Neovim email client that feels like editing text. Read, compose, reply, forward, search, and delete emails — all with vim motions and `:w`.

Built on [email.c](https://github.com/zachpodbielniak/email.c) for IMAP/SMTP via libetpan.

## Features

- **Inbox as a buffer** — navigate messages with `j`/`k`, open with `<CR>`, go back with `<BS>`
- **Delete by removing lines** — delete lines from the inbox, `:w` to delete those emails
- **Compose with headers** — `To:`, `Cc:`, `Bcc:`, `Subject:` parsed from the buffer, `:w` to send
- **CSV and semicolon addresses** — `To: alice@x.com, bob@y.com; carol@z.com` just works
- **Reply quoting** — `r` quotes the message with `>` prefixes, `R` for reply-all
- **Forward** — `f` inserts forwarded message header block
- **Folder navigation** — `<BS>` from inbox opens folder list, `<CR>` to enter a folder
- **Search** — `/` in inbox or `:EmailSearch query`
- **Configurable signature** — auto-inserted below `-- ` separator
- **Async operations** — all email.c calls are non-blocking via `vim.fn.jobstart()`

## Requirements

- Neovim 0.10+
- `email.c` CLI tool (compiled and in `$PATH`)

## Installation

### lazy.nvim

```lua
{
    'zachpodbielniak/email-nvim',
    config = function()
        require('email-nvim').setup({
            -- email_cmd      = 'email.c',    -- path/name of the email.c binary
            -- config_file    = nil,          -- override email.yaml path (nil = use default)
            -- from           = nil,          -- your From address (required for compose, reply-all filtering)
            -- signature      = nil,          -- signature text (appended below -- separator in compose)
            -- default_folder = 'INBOX',      -- folder opened by :Email with no argument
            -- date_format    = '%b %d',      -- strftime format for dates in the inbox list
            -- inbox_limit    = 50,           -- max messages fetched per folder
            -- auto_mark_read = false,        -- mark emails as \Seen when opened in the reader
            -- confirm_delete = true,         -- prompt before processing deletes on inbox :w
            -- confirm_send   = true,         -- prompt with recipient list before sending on compose :w
            -- converters     = {             -- MIME content-type → shell command (body piped to stdin)
            --     ['text/html'] = 'w3m -dump -o display_link_number=1 -T text/html -I %{charset} -O utf-8',
            -- },
        })
    end,
}
```

### Content Converters

The `converters` table maps MIME content-type patterns to shell commands. When the reader opens an email whose `Content-Type` matches a pattern, the raw body is piped through the command and the output replaces the body in the buffer.

`%{charset}` in the command string is replaced with the message's charset (defaults to `utf-8`).

**Default:** `text/html` is converted via `w3m -dump` so HTML emails render as readable plain text with numbered links.

To add your own or override:

```lua
require('email-nvim').setup({
    converters = {
        ['text/html']       = 'w3m -dump -o display_link_number=1 -T text/html -I %{charset} -O utf-8',
        ['text/rtf']        = 'unrtf --text',
        ['application/pdf'] = 'pdftotext -layout - -',
    },
})
```

## Usage

### Commands

| Command | Description |
|---------|-------------|
| `:Email [folder]` | Open inbox (default: INBOX) |
| `:EmailCompose` | Compose a new email |
| `:EmailFolders` | List IMAP folders |
| `:EmailSearch [query]` | Search emails by subject |
| `:EmailHelp` | Show keybind and config reference |

### Inbox Keymaps

| Key | Action |
|-----|--------|
| `<CR>` | Open email under cursor |
| `<BS>` | Open folder list |
| `r` | Reply to email under cursor |
| `f` | Forward email under cursor |
| `c` | Compose new email |
| `m` | Move email to another folder |
| `s` | Star/flag email |
| `gr` | Refresh inbox |
| `/` | Search emails |

**Deleting emails:** Remove lines from the inbox buffer (with `dd`, visual select + `d`, etc.), then `:w` to delete those emails from the server.

### Reader Keymaps

| Key | Action |
|-----|--------|
| `<BS>` | Back to inbox |
| `r` | Reply |
| `R` | Reply all |
| `f` | Forward |
| `c` | Compose new email |

### Compose

The compose buffer has a natural header section:

```
To: alice@example.com, bob@example.com
Cc: carol@example.com
Bcc:
Subject: Meeting notes
────────────────────────────────────────────────────────────────────────

Body text here...

--
Your signature
```

Edit headers and body with normal vim motions. `:w` to send.

Addresses can be separated by commas or semicolons. Continuation lines (indented) are supported.

### Folder List Keymaps

| Key | Action |
|-----|--------|
| `<CR>` | Open folder |
| `gr` | Refresh folder list |

## Highlights

email-nvim defines these highlight groups (linked to built-in groups by default):

| Group | Default Link |
|-------|-------------|
| `EmailHeader` | `Title` |
| `EmailSeparator` | `Comment` |
| `EmailUnread` | `DiagnosticInfo` |

## License

AGPLv3 — see [LICENSE](LICENSE)
