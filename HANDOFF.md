## Done
- Hidden browser (browser.mjs, mcp__browser__*): one headless Chrome for all chats, a tab per chat, over DevTools with Node's built-in WebSocket (no Playwright: installing it was blocked). Profile in <data>/browser. Tested standalone (search, read, elements, screenshot), not yet in a real chat.
- Background windows (screen.mjs/ps1): window_screenshot (PrintWindow), window_click/type/key/scroll (PostMessage), park_window/unpark_window (off to the right of all screens, no focus). Tested on Notepad: picture + typing work; the click-then-type step looked flaky.
- Self-update (`--auto-update`, passed by start.ps1): Hydra restarts itself ~30 s after its code changes, once no chat is working, has a background job, or is asking; runs `node --check` first. Tested on a spare port. The live copy (started 2026-11-30 15:00) has it.
- Background jobs show: status line under the chat shows dots + "Running in the background: <what>" + timer; sidebar says the same. Confirmed live (mystic-vale-sim). Tracks background_tasks_changed + task_started/updated/notification (probes/bg-probe.mjs shows the events).
- Quick chats can start a project: mcp__hydra__start_project (name, shelf, brief) makes the folder (or reuses an existing one), starts its chat with the brief, and puts an "Open it" button in the quick chat. Untested in a real chat yet.
- Keep going: project chats call mcp__hydra__keep_going when work isn't done and nothing needs the owner; Hydra sends "carry on" after the reply (also after the long-chat note, in the fresh chat, and across account switches). Cap HYDRA_KEEP_GOING_MAX (30) carry-ons per user message. Not yet tried in a real chat.
- Sidebar: workers have an X (close) and a blue dot once reported; reported workers whose branch is merged close themselves after the lead's turn. Last 3 quick chats show with an X (hides + stops; state.quickHidden; a new message unhides).
- Renamed to Hydra (page, app name, shortcuts, setup, env vars HYDRA_*). Public at github.com/Jacobalicious/Hydra (one squashed commit, no personal info).
- Shareable: name + projects folder come from config.json in the data folder (me.mjs, never hardcode a name); setup.ps1 + README set up a new PC.
- token-diet is built in (plugins/token-diet), loaded in every chat.
- Data folder is ~/.hydra, falling back to an existing ~/.multiclaude (where the owner's logins and chats live).
- Workers: a project chat can start up to 3 parallel workers (own git worktree + branch). Reports go back to the lead, which merges and closes them.
- Mic button in the composer (browser speech-to-text, Chrome/Edge/Safari; needs https or 127.0.0.1). Not tested on a phone yet.
- Every chat gets REPLY_STYLE (short, bullets); project chats start workers on their own when a job splits.

- Bare web addresses in replies (amazon.com/dp/…) are clickable (linkBare in index.html). Not yet seen on the phone.
- Low-disk alert: notify() once when the projects/data drive drops below 20 GB free (checkDisk, every 10 min).
- Any chat (not workers) can hand work to another project: mcp__hydra__send_to_project (project path or folder name, message) sends it there as a message and adds an "Open it" button. Untested in a real chat yet.
- Project ⋯ menu "Wipe notes history" (wipeNotesHistory): keeps CLAUDE.md/HANDOFF.md/NOTES.md as they are, cuts their old versions out of git (filter-branch, gc) and force-pushes branches that track a remote; bundle backup in <data>/backups (backupsHook blocks every chat tool call that mentions that folder); starts a fresh chat. Tested on a scratch repo + fake remote; not yet on a real project.
- Run button on code blocks shows output live while it runs (runout events over SSE) and has a Stop button (/api/run-stop). Tested on a spare port; not yet seen in the real page.
- Double messages after a phone reconnect fixed (index.html: appendItem skips items already shown; events arriving while a chat reloads are added after it). Not yet seen on the phone.
## In progress
- Committed but not live yet: when a background job finishes, Claude starts a turn by itself; consume() now marks the run busy on its first assistant/stream message so the page shows "Claude is working" (before, silk-song-server looked idle while working). Goes live on the next self-update (waits until no chat has a background job) or a manual Stop/Start Hydra. Then check it on a real chat.

## Next
- Try both in a real chat: "look up X" (should use mcp__browser__go) and "open Notepad in the background and type hi".
- Once the self-start fix is live: confirm a self-started turn shows as working, and that self-update actually fires on the live copy (server.log says "restarting to pick it up").
- Watch a real chat use keep_going.
- setup.ps1 has never run on a fresh PC: a friend is the first real test; fix whatever they hit.
- No real chat has run with the built-in token-diet yet: check its status line shows in a chat.
- Optional: parked messages (`waits`) live only in memory; persist them if a restart dropping them bites.

## Must know
- Installing npm packages (e.g. @playwright/mcp) was blocked by the auto-mode check; the hidden browser deliberately needs no package.
- Testing window_* tools: never park/kill the owner's real windows (Notepad is one tabbed process holding their files); unpark anything you park. An unsaved test tab "hydratest.txt" may still be open in their Notepad.
- When a background job finishes, the CLI starts a turn by itself (no message from Hydra); consume() marks the run busy on its first assistant/stream message so the page shows it.
- Self-update waits while any chat has a background job, so a long training run delays it.
- Restarting Hydra from inside a chat: Stop Hydra kills the tree incl. the chat; launch the restart via `Invoke-CimMethod Win32_Process Create` (escapes the tree) with a delay. A detached powershell spawned from node dies at once (no console), so self-update relaunches node directly.
- Testing the live API with curl needs header `sec-fetch-site: same-origin` (else 403).
- Phone alerts (Android): they arrive via the Hydra home-screen app; its "General" alert setting must have "Pop on screen" on or they land silently. adb is at C:/Projects/phone/tools/platform-tools.
- Full old history is local only, on branch private-history (has personal info): never push it.
- The repo is public: no personal names, paths, emails or keys in tracked files. Prompts use NAME from me.mjs.
- token-diet in plugins/ is a copy; changes in the separate token-diet project don't flow in unless copied.
- The status-dot files in ~/.claude/status-dot keep the "multiclaude-" prefix on purpose (an outside tray tool reads them).
- The local folder is still named MultiClaude; only the app and repo were renamed.
- Outside auto mode, the lead's git merge still asks the user first; workers copy the lead's mode (plan becomes acceptEdits).
- Worker folders: Windows keeps them busy briefly after close, so removal retries after 5 s and leftovers are swept at startup.
- earliestReset() only counts accounts that are still out, so never use "has it passed" as a gate.
