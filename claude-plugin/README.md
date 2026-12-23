# Capybara for Claude

Ask Claude to build a small app for the Capybara notch on your Mac: a timer, a counter, a set of controls, or a companion
for a Claude Artifact. Claude writes the page and installs it, and it shows up in the Capybara launcher.

## What you need

- A Mac with Capybara installed.
- One of these ways for Claude to reach that Mac:
  - Claude Code running on the Mac itself. The plugin installs apps with `python3`.
  - Claude Desktop with the Capybara extension (Capybara → Settings → Integrations → Claude Desktop). Use it for chats and
    for tasks that run in a sandbox, which cannot write to your Mac on their own.

## Use it

Ask in plain words, for example "make a Capybara app that counts my glasses of water", or run `/capybara:create-app`.

Apps are saved under `~/Library/Application Support/Capybara/ClaudeApps/`.
