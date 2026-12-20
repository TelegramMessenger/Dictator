# Using Dictator

Chat commands, the command line, agents working together, and Loom widgets.

## Search Settings

Type one or more words in the Settings sidebar. Each word can match the setting name, its section or a keyword. Nonbreaking spaces and tabs separate words just like ordinary spaces.

## Model accounts

You can open another account while a connection check is running. When the check succeeds, the
newly connected account becomes active, but the other form stays open with your edits intact.

## Connect Calendar

Choose **Plugins → Calendar → Connect → Allow** to give Dictator full calendar access. You can connect before starting the VM. The Calendar row shows the number of visible calendars and their accounts, including iCloud, Exchange, CalDAV and Google accounts that sync with Calendar on this Mac.

To see Google calendars here, add your Google account in **System Settings → Internet Accounts** and enable Calendars for that account. If Dictator shows denied, restricted or write-only access, choose **Open Privacy Settings** and check **Privacy & Security → Calendars → Dictator**. A managed Mac may require an administrator to change this setting.

Ask “Which calendars can you see?”, “What’s on my work calendar today?” or “When am I free across Work and Home tomorrow?” Dictator asks before it creates, changes or deletes an event. For a repeating event it changes just the selected occurrence unless you ask for this and future events. **Disconnect** in the Calendar row stops the agent from using this connection.

Calendar and Reminders reject impossible dates before asking for confirmation. Use hours from 00 to 23.
For midnight UTC after April 30, use `2027-05-01T00:00:00Z` instead of `2027-04-30T24:00:00Z`.

Existing automations that call `today_events` use the Mac Calendar connection and keep their Mac script approval rule.

Builds with a configured Google OAuth client also show **Google Calendar**. Choose **Connect** there to sign in directly with Google. When both connections are active, the agent uses the Mac calendars by default. Choose **Use Google Calendar** in the Google Calendar row to switch.

## Numbers in dictation

When both the transcript and its corrected version contain decimal digits, clean-up keeps the original
text if the digit groups change or move out of order. This can also skip formatting such as changing
1000 to 1,000. It does not check numbers written out as words.

## Import a dictation vocabulary

In Dictation settings, choose **Import from Handy**, review the selected words and click **Add Checked**.
If a vocabulary edit makes the selection conflict or exceed the line limit, the preview stays open and updates the checkboxes.
Review the remaining selection and click **Add Checked** again. No words from that import are saved until the selection fits.

If Dictator cannot save a vocabulary edit, the last saved words stay active. Leave Dictation settings open and click **Retry** once the file is writable.
If an import fails to save, the preview keeps your selection. Click **Add Checked** again to retry.

## Chat commands

Everything the Agent Harness window does can also be done from the assistant chat in Telegram, without the AI model.
Telegram sends messages starting with `/` to `POST /v1/command`, and `/commands` lists them. The commands cover:
- status, the model, the VM and `/restart`;
- plugins and `.md` plugin files;
- MCP servers on the Mac;
- tasks, automations and custom agents (`/ask`);
- memory (`/memory`, `/remember`, `/recall`, `/forget`, `/memory review`, `/memory clear confirm`);
- Telegram permissions, Full Access (`/permissions full on|off`) and blocked chats;
- approvals for the agent's commands in its VM (`/approvals ask|auto`);
- Mac scripts, secrets (`/secrets add NAME` asks for the value on the Mac), the daily limit and the journal;
- any harness tool, through `/tool <service>/<tool> {json}`.

A change that loosens security (a looser rule, Full Access, auto-approval,
unblocking a chat, a higher limit, a new MCP server, turning internet on) still has to be approved on the Mac. Secret values are typed on the Mac, never in chat.

Local memory search and deduplication normalize ASCII text directly. Text with non-ASCII characters uses Unicode
letter and number matching. When you use `/remember` to expand a saved fact, the existing phrase must match
whole words after normalization. For example, “Review project 10” no longer replaces “Review project 1”.

If the 400 saved items leave no eligible entry to replace, Dictator reports that memory is full.
You can still update an existing item or use `/forget <id>` to make room before retrying.

If you replace a goal while a chat reply is streaming, the old turn cannot spend the new goal’s budget, retry it or cancel it.
Background check-ins count toward the goal’s `--turns` limit. Once the last turn is used, Dictator can still
wait for work already running and evaluate the result when it finishes within the time budget.
Resetting an assistant conversation clears both its current goal and its last finished goal from the local goal store.
Removing a custom agent from the agent list also clears its active and paused goals in every chat,
whether you remove it in the app or ask the assistant to remove it. The last finished goal remains available for status checks.

For a repeating prompt, put the interval before or after the text. Both `/loop every 5m <prompt>` and `/loop <prompt> every 5 minutes` keep line breaks, tabs and spacing inside the prompt.
If Dictator cannot save a new loop, it does not start. If saving a stop fails, the loop stops immediately and Dictator retries the write on the next scheduler check. Restarting before the write succeeds can bring the loop back. `/loop stop` warns you in chat. `POST /v1/loops/stop` returns HTTP 500 with the locally stopped IDs and an error.

For a self-paced `/loop`, the delay starts when `loop_next` accepts it. A rejected request leaves any previous decision in place. If no time was chosen, the fallback or retry delay starts when the run finishes.
Fixed loops skip intervals that pass during a run. A one-minute loop that finishes its first check after 150 seconds runs next at 180 seconds.

The scheduler checks for work at startup and waits 15 seconds after each check. Restarting it replaces the previous timer so checks stay on a single schedule.

If recurring automations miss runs while paused or while the app is closed, they run once when they resume and keep their original schedule. Whole-day intervals follow the local calendar.
When no first run is given, that calendar rule also applies to the first run. If the clocks skip the scheduled
hour, only that occurrence moves forward. An explicit delay in minutes still measures elapsed time.

Chat watches check for changes after reading the chat and when the agent returns. If the watch is paused, removed, postponed or now uses a different chat or instructions, Dictator discards the old result without sending a report or advancing the watch's read position.

An automation that is waiting to start uses its current settings. Pausing, removing, or moving it to a later time takes effect before the next run starts. A run that has already started can still finish.

If Dictator cannot save an edit, pause, resume or removal, it reports an error and keeps the previous settings. A job that failed to pause or cancel can still run. Retry the change after restoring write access.

## Command line

[`dictator` helper](setup.md#set-up-dictator-with-an-ai-agent) is the setup tool for end users and their AI agents. `agent-harness` is the developer tool;
it isn't shipped in the app.

| Command | Effect |
|---|---|
| `agent-harness run [--fresh]` | run without the app (Ctrl-C stops). Mac scripts that ask are declined, since there's no UI |
| `agent-harness status` | provisioning, key, config, socket path |
| `agent-harness ask <chat> <text>` | talk to the agent through the same socket the client uses |
| `agent-harness reset` | wipe the agent disk and chat sessions |
| `agent-harness memory list` / `memory forget <id>` | the shared memory about the user, as on the Memory page |
| `agent-harness provision [--force]` | build or rebuild the image; the old snapshot is kept until the new one succeeds |
| `agent-harness secret set llm` | read the model key from stdin into the Keychain |
| `agent-harness config show` / `config set <key> <value>` | settings |
| `agent-harness permissions` | Telegram policy: `full-access on\|off`, `set <action> allow\|confirm\|deny`, `block @chat`, `disable` |
| `agent-harness secret env` | Secrets for the agent: `list`, `set NAME` (value from stdin), `remove NAME` |
| `agent-harness mac` | Mac scripts: `set <script> allow\|confirm\|deny`, `disable` |
| `agent-harness eval [--suite default\|quick\|team\|work\|cases] [--case id] [--json]` | live checks against the running agent in throwaway evaluation chats (read-only Telegram, temporary agents); `cases` replays everyday jobs and honesty checks from `EvalSuites` in [`Evals.swift`](../Sources/HarnessCore/Evals.swift) |

Settings: `model` (default `anthropic/claude-sonnet-5.5`), `allowedModels`, `dailyRequestLimit` (default 0, no limit), `maxTokens`,
`toolsets` (Hermes tools for the API server; default `terminal, file, skills, todo, cronjob`, which run inside
the VM; Hermes' own `memory` is always left out because the shared memory service replaces it), `llmBaseURL` (any OpenAI-compatible endpoint), `cpus`, `memoryMB`, `diskGB`, `hermesChannel`, `embeddingModel`,
`autoSpeed` and `fastModel` (quick messages and agents set to fast), `effort`, and for the ChatGPT plan
`serviceTier priority` (faster steps that use the plan's limits faster; it turns itself off if the plan refuses it)
and `verbosity`. `backend` picks where the agent runs: `local` (the default, inside the VM on this Mac) or `remote`
(the agent's gateway lives on another machine reached over SSH — set `remoteAgentPort`, the gateway's API port on
that machine, default 8642). In remote mode nothing is provisioned and no VM is started; VM-only features (voice transcription,
plugins, Deep Memory, the Computer page, agent updates) are off until the backend is switched back to `local`.
In remote mode the SSH transport carries both channels in one outbound connection from the Mac, driven by the
system `ssh`; set `sshMode` to choose how the tunnel reaches the remote host:

| Key | Effect |
|---|---|
| `sshMode` | `profile` (the default) reuses a named profile from your SSH config; `manual` carries an explicit target |
| `sshProfile` | Mode A: the alias passed straight to `ssh` (any alias not in the discovered list works too; `ssh -G` resolves it) |
| `sshConfigFile` | Mode A: an alternative SSH config file instead of `~/.ssh/config` (`default` clears it); the profile list follows its `Include`s recursively and never lists wildcard patterns |
| `sshHost` | Mode B: hostname or IP address |
| `sshUser` | Mode B: SSH username |
| `sshPort` | Mode B: SSH port (default 22) |
| `sshIdentityFile` | Mode B: identity file path (`default` clears it) |
| `sshJump` | Mode B: optional jump host, passed to `ssh -J` verbatim |

The alias or the manual fields are handed to `ssh` as an argument array — never a shell string — so native
OpenSSH semantics (ProxyJump, ProxyCommand, Match, the agent, the Keychain, known_hosts) apply unchanged, and
host key verification is never disabled. The tunnel runs in batch mode, so Dictator never accepts a host key on the
user's behalf: connect to the host once with `ssh` in Terminal (the setup below does) to check and save its key, and
a changed or unknown key is refused. The tunnel never forwards the SSH agent or X11 and never runs a `LocalCommand`,
so the remote agent can't use the Mac's SSH keys.
Authentication stays entirely inside OpenSSH, so keys and passphrases are never copied into the config. Remote mode
always runs through this tunnel. On the Mac both ends are owner-only Unix sockets in Dictator's folder
(`remote-agent-<launch>.sock`, `remote-proxy-<launch>.sock`, new names on every launch), so no TCP port is opened on the Mac. The reverse forward asks the remote
sshd to bind `127.0.0.1:<remoteProxyPort>` (8080 by default); sshd honours that only when its `GatewayPorts` is `no` (the default) or
`clientspecified`, so keep it that way on the remote host.

### What remote mode gives up

Remote mode is weaker than the local VM. Read this before you turn it on.

- The remote agent reaches only `POST /llm/v1/chat/completions` and `GET /llm/v1/models` on the Mac's proxy, without a
  query string; every other method and path is refused, so it can't spend the provider key on embeddings or call
  provider admin endpoints. No Dictator tools reach it: not Telegram actions, memory,
  tasks, widgets, Mac scripts or the rest.
- None of the Dictator guards apply on the remote host: the injection guard, the guardian, the egress relay, the
  internet switch, Lockdown and approvals. Hermes' own terminal and web tools run with the remote user's rights.
- Dictator still sends the chat history, the memory card and the memory context to the remote host. The daily memory
  review stays off in remote mode, so the remote agent never rewrites the Mac's memory.
- Use a single-user host that you trust. Any local user on that host can connect to the forwarded port.
- The remote agent key and the proxy token are kept in the Mac Keychain, and they are also stored on the remote host
  in the `dictator` Hermes profile. `remote-credentials` prints them.
- If the tunnel drops in the middle of a turn, Dictator replays the turn, so remote side effects can run twice.

The gateway's port on the remote host is `remoteAgentPort` (8642 by default), and the proxy port the tunnel binds there
is `remoteProxyPort` (8080 by default); change it if 8080 is taken. Set up the remote profile with
`agent-harness remote-credentials --script | ssh <host> 'sh -s'`, so the tokens don't land in the remote shell history.
When Hermes runs in a container, pipe it into the container instead: `ssh <host> 'docker exec -i -u <user> <container> sh -s'`.
`remote-credentials --rotate` makes new tokens; quit Dictator first (it refuses while Dictator runs, because the running
proxy would keep accepting the old token), then run the setup again and start the agent. Stored tokens that aren't
64 hex digits, or Keychain items another app created, are never used: Dictator makes its own.
Until the remote profile has the new agent key, the agent stays at Connecting: readiness is checked on the gateway's
authenticated `/v1/models`, not on its open `/health`.
The tunnel always runs its own SSH connection (`ControlMaster=no`, `ControlPath=none`, `ForkAfterAuthentication=no`),
whatever the profile says, so Quit closes its forwards even when the profile uses connection sharing.
The setup writes both tokens into the profile's `.env` (mode 600) with the shell's own `printf`, so no command line on
the host carries them; `config.yaml` only holds the `${DICTATOR_PROXY_TOKEN}` reference. The setup always sets `approvals.mode manual`,
`approvals.unattended_mode deny` and `approvals.timeout 15` on the remote profile, whatever `autoApprove` says for the
VM. Dictator doesn't answer approval cards, so a dangerous command is refused instead of waiting. The setup restarts the
gateway with `gateway restart --interrupt --detach`, which returns even without a system service; older Hermes without
`--detach` falls back to a background `gateway run --replace`.
Remote chat sessions live in `sessions-remote-<gateway>.json`, one file per SSH host or profile and `remoteAgentPort`,
apart from the VM's. Switching the gateway starts fresh sessions and switching back resumes the old ones. Reset in remote
mode clears every gateway's sessions and queues their Hermes deletions in that gateway's own file; each queue is sent
only when its own gateway next answers. While Dictator runs it owns these files, so `agent-harness reset` asks you to
quit it or reset in the app. The setup also pins `api_key` on the `harness-fast` and `harness-deep` routes to the proxy
token, so a rotation reaches routes that had their own key; Hermes stores those in `config.yaml`, so the setup makes it
readable only by the remote user. Remote turns don't feed tool lessons or shortcuts, which
come from VM runs, and a memory review runs only against the local VM.

While the agent is running, Settings and status show today's request count from the running limit counter.
When the agent is stopped, they read the last saved count.

## Agents working together

If a custom agent cannot be saved, its previous settings stay in effect. A failed write to the agent list
also stops removal before groups, schedules or hooks are changed. Restore access to the file and retry.

Renaming a custom agent keeps its current work folder in the VM. If a new agent's name would give it the
same folder as an existing agent, it gets a separate folder. Existing files are never moved by a rename.

In a group, each @mention picks the longest matching member name. If the group has both `Release` and
`Release manager`, mentioning `@Release manager` twice still calls only that member. Mention `@Release`
separately to ask both. When the client distinguishes your words from quoted context, only your
words select recipients. The agents answering your message still see the quote.

Custom agents are named specialists with their own memory. Any agent can ask another (`ask_agent`), ask several in
parallel (`ask_agents`), or hand one a whole job in the background (`delegate_to_agent`); the delegating agent gets a
turn with the result. An asked agent treats a teammate's request as work within its role, so a "director" agent can
split a request you gave it between specialists. A teammate is never you, though: no agent can approve a send, a
payment, a booking or a risky command on your behalf. These actions still require your approval. Questions that start in a hook or an
automation are marked as such all the way down the chain, and agents asked that way only answer and research.

When editing or removing an agent or group by name, or choosing group members, a full name takes precedence.
A partial name must match just one entry. If several names match, use the full name or the ID from
`list_agents` or `list_groups`.

Missions keep long jobs with other people (hotel quotes, bookings, staff tasks) on record with
contacts, offers and follow-ups that wake the agent, and every message to a contact waits for the user's approval
unless they allow otherwise. Use a distinct name of up to 80 characters for each contact. Use the same name
to update an offer or cancel a follow-up. Longer names are rejected before saving the contact.
Once a mission reaches 40 contacts, existing contacts can still be updated. An
addition rejected at the limit leaves the saved mission and its update time alone. See [Agent teams](../CONTRIBUTING.md#agent-teams) and [Missions](../CONTRIBUTING.md#missions) for
how these features fit together and how to extend them.
If Dictator cannot save a mission or a contact change, the command returns an error. Existing reminders
keep their previous schedule, so retry a failed cancellation once the file can be written again.

If you reschedule a mission deadline or follow-up while a check runs, a failure of that check only counts
if at least one of its original reminders is still due. Cancelling or completing the mission stops retries.

The shared memory is searched by meaning as well as words. Saved facts and past conversations from every chat are
embedded with the provider's embeddings endpoint and kept on the Mac in `memory-vectors.json`. `embeddingModel`
picks the model: the default is `nvidia/nemotron-3.5-embed-8b:free` on OpenRouter (it works without credits),
`text-embedding-3-small` on OpenAI and `nomic-embed-text` on Ollama, and `off` turns it off. Each message gets the
facts and the conversations from other chats that closely match it. Recall falls back to words when the endpoint
fails or is slow. `/recall <question>` searches from chat.
Clearing shared memory also discards pending and already cached recall context on the Mac.
It resets the local vector cache, including on disk. Earlier lookups and background indexing cannot put those vectors
back after a reset or a change of embedding model.
If a memory review is still running when you clear memory, its remaining changes are discarded.

If Dictator cannot write `memory.json` when you add, edit or remove a fact or clear memory, it reports the
error and keeps the previous facts and conversations. Restore write access and retry the same action.
Forget Everything stops before clearing the usage log or Deep Memory if the local memory write fails.

If you delete a fact or change its text while `/recall` ranks matches, it skips that fact for this search.

Deep Memory is a default plugin that runs [Hindsight](https://github.com/vectorize-io/hindsight) (MIT), an
open-source agent memory engine, inside the VM: PostgreSQL with pgvector, multilingual ONNX embeddings
(`multilingual-e5-small`) and a FlashRank reranker, all local. The VM never downloads the models itself: Dictator takes
the pinned files (`MemoryModels`, checked against their built-in SHA-256) from the folder Telegram fills from the
updates channel (`<Telegram group container>/AgentHarness/assets/memory-models/<fingerprint>/`, holding
`dictator-memory-models-<fingerprint>.tar` and its signed `.json`; the fingerprint is the first 16 hex digits of the
SHA-256 of the sorted `path<TAB>bytes<TAB>sha256` lines joined by line feeds). When the archive isn't there and
Telegram is connected, Dictator sends it `assets.fetch` with the name, fingerprint and build; Telegram joins its own
download if one is running, otherwise finds `dictator-memory-models-<fingerprint>.json` in the updates channel, checks
its Ed25519 signature (Telegram's update key) before reading it, downloads the `.tar`, checks its size and SHA-256 and
stores the pair, unopened, in that folder, reporting `POST /v1/assets/progress`, which the Deep Memory row shows.
Dictator unpacks only the listed members into its own cache and checks every file against the SHA-256 built into it.
If Telegram is away, fails or makes no progress for a minute, Dictator downloads the files from huggingface.co with
resume and a 30-second stall limit, and the install copies
them in through the proxy (`/harness/models/`) and runs Hindsight with `HF_HUB_OFFLINE=1`. If neither source works,
the install stops at once with the reason, Home offers Try Again, and the next start tries again.
`scripts/pack-memory-models.py --build <n> --out <folder>` packs the same files and a manifest for the channel;
Telegram's `buildbox/dictator-assets-publish.py` signs the manifest and posts both before the appcast, which must stay
the newest post because released Telegram builds without the asset fetcher read only the newest post.
The packages install with uv (`UV_HTTP_TIMEOUT=30`, three tries, a retry after 90 seconds without progress) and report
their size as they arrive. Extraction calls go through the proxy on the fast lane
(`harness-fast`). Conversations are sent in batches (4 turns, or after 10 minutes), saved facts mirror one document
each, and with "Learn from how I use Telegram" on, a daily digest of which chats and features were opened (names and
times, never message text) is added too.
Turning off Deep Memory during a sync lets the current request finish and stops further batches.
When you turn it back on, the next sync picks up pending items. Turning off usage learning also
stops any remaining daily digests in the current sync.

Hindsight turns these records into dated facts, entities and observations. Every
message gets up to 6 matching ones within 1.5 seconds, `recall` returns them as `learned`, and `reflect_memory`
reasons across all of them. The Mac stays the source of truth (`deep-memory.json` tracks what was sent): if the VM disk
is reset, the bank is rebuilt from `memory.json`. The Memory page turns it off and on, shows what it learned and
answers questions about it.

After three failed lookups, Deep Memory pauses automatic recall for up to ten minutes. The next eligible
query checks for recovery in the background. Queries shorter than 12 characters after cleanup skip the
lookup and leave the check available for the next message.

Forget Everything clears the displayed facts and answers immediately. The page waits for Deep Memory to finish
clearing before fetching facts or answering another question.

The local app-usage log counts openings of the same chat or feature less than two minutes apart only once,
even when Telegram retries a batch. Openings exactly two minutes apart count separately.
It keeps 30 days of chat and feature openings. On load it orders saved events by time so that
a recent entry cannot hide an expired one. Opening the log, reading its count or building a digest removes expired
entries even when Telegram has sent no new activity.
Telegram can send openings in batches. After Forget Everything or turning learning off and back on, the log
ignores older openings even if the batch arrives after a restart. Telegram reports whole seconds, so recording
resumes at the next full second after the clear or restart of learning.
Turning usage learning off stops collection immediately. If saving fails, the previous log and preference can
return after a restart. Dictator reports the error so you can retry. Turning learning on requires a successful save.

Files live in `~/Library/Application Support/AgentHarness` (`AGENT_HARNESS_HOME` overrides it for the tools and the
client):

- `vm/base.raw`: the clean snapshot (an APFS clone);
- `vm/disk.raw`: the agent's disk with its memory;
- `vm/console.log`: the guest console;
- `sessions.json`: maps chats to Hermes sessions;
- `telegram-permissions.json` and `mac-permissions.json`: the policies.

In Computer → Virtual Machine, automatic disk growth keeps your pending CPU and memory edits.
Apply uses the updated disk size. Revert restores the latest saved settings.

The app starts provisioning in the background when it opens without a VM, so it runs while the user connects
Telegram and chooses a model. Removing the VM turns that off until the user sets one up again.

1. Downloads `debian-13-genericcloud-arm64.tar.xz` (`-amd64` on an Intel Mac) and checks it against Debian's `SHA512SUMS`.
2. Builds a cloud-init `NoCloud` seed ISO with `hdiutil` (`GuestScripts.userData`).
3. Boots over EFI with NAT networking (up to 6 CPUs and 6 GB, `HarnessResources.setup`), while the provision script:
   - installs the packages the agent's installer needs (`GuestScripts.firstPackages`: `socat`, `git`, `libatomic1`
     for Node, ...), then starts Hermes (`--non-interactive --skip-browser --skip-computer-use`) and opencode at once,
     while `build-essential` (`laterPackages`) installs alongside; the snapshot still waits for every package;
   - copies the uv that Hermes' installer verified to `/usr/local/bin/uv` before the agent ever ran, so root's plugin
     installs use it instead of bootstrapping uv with pip;
   - runs Hermes and opencode once while the network is up, so their dependencies are cached;
   - applies the agent's settings once with the boot-time `/harness/bootstrap.sh`, so the first start re-runs only the
     settings that changed since (the model, the per-boot key) instead of every `hermes config set`;
   - then powers off.

   When the VM has internet (the default), the default plugins (Toolbox, Deep Memory) are not part of this step: the
   agent starts first, and `HarnessPlugins.backgroundLauncher` installs them in a `systemd-run` unit on the agent's
   own disk once the agent answers. Home shows them as still installing. They are recorded with `diskOnly`. On every boot, Dictator
   compares the disk's `/var/lib/harness/defaults/<id>` with the plugin's signature and installs what is missing,
   and a reset to the clean snapshot installs them in the background again. Without internet they install during
   setup and before the first start, as before (`HarnessPlugins.setupScript`, served as `/harness/maintenance.sh`;
   each plugin's `aptFirst` step runs before the jobs fork).

   apt is forced to IPv4 with timeouts, skips source and translation indexes, waits for the dpkg lock, and dpkg skips
   fsync until the end. If the guest reports nothing for 10 minutes, the harness restarts provisioning (3 attempts).
   `SetupProgress` turns the guest's `provision:` and `plugin <id>:` lines into the steps the Overview shows.
4. The disk is saved as `base.raw`. Later runs attach a NAT device only when `internet` is on; the boot-time
   maintenance hook then turns on DHCP.

On every boot `hermes-gateway.service` fetches `/harness/bootstrap.sh` from the proxy. It sets the model, the proxy
endpoint, the placeholder key, the per-boot API key, the toolsets and the two MCP servers (`telegram` and `mac`, both
`harness_mcp.py`, which loads its tool list from the proxy). Config changes don't need a new image.

## Attachment names

When two attachments have the same name, the guest keeps both files even if they arrive together.
Use the returned path to open the saved copy. Its name may be shortened to fit the folder’s byte limit
and include a suffix such as `-1` before the extension.

## Blender renders

For Blender renders on the Mac, Dictator checks the 40 MiB attachment limit before loading the finished image.
For larger images, reduce the render size or choose JPEG output.
If Blender exits with an error before confirming completion, Dictator keeps the log and removes the
partial image only when a single file matches the expected output name and format.

## Loom widgets

The agent writes simple widgets as one `.loom` file and games or multi-file tools as `addon_new` bubble projects. Dictator and Telegram use the same sandboxed widget compiler, game profile and Loom renderer.

| Tool (`mcp__widgets__…`) | What it does |
|---|---|
| `widget_docs` | One English query: a symbol, a topic (long topics come in parts, `animation 2`), `search <words>` for the best sections of every widget doc, a section id from a search, `guide`, `examples`, a library or a named example (`example calculator`; `example beacon` for 3D, `example platformer` or `example arcade` for 2D). |
| `check_widget` | Compiles at `.untrusted` trust in XPC. The profile admits bounded 2D and 3D games, inline art and the widget libraries. Compiler errors carry line and column. |
| `preview_widget` | Renders the widget with LoomUI (light or dark, any width, optional taps and state) and saves a PNG to `~/previews` in the VM, with the element tree, final state, emitted events and notes about events Telegram would ignore. |
| `send_widget` | Sends a saved widget by name or a tested bubble project by ID (`assistant.<name>`). Resending a project updates its message. Install opens Telegram's install sheet. For saved widgets, `LoomWidget.verify` validates the state, compiles the source once and renders the light and dark themes independently at the requested size. Compiler warnings and rendering errors block delivery. The model receives each failure and answers in text after five consecutive failures. Telegram receives `{loom, loomVersion, width, height, name, state}` and recompiles the source. The [payload](../Sources/LoomWidgetKit/LoomWidget.swift) carries source, never compiled `.loomb` files. See the [widget guide](../Sources/LoomWidgetKit/Resources/loom-widgets.md) for examples. |
| `show_table`, `show_review` | Built-in Loom cards (`TableCard.loom`, `ReviewCard.loom`) filled through `state`; a review's picture is sent as a photo before the card. |

The agent writes `~/widgets/<name>/widget.loom` directly and sends it by name. The guest attaches the source.
The guest stops bundling project files once the compressed backup exceeds 4 MiB. The widget source still sends.
A resend uses the same saved file. Standalone checks and previews are available for diagnostics and interaction tests.
The short guide is `~/.harness/WIDGETS.md`. Examples live in `Sources/LoomWidgetKit/Resources/Examples`.
Dictator lists the packaged examples once per process and reads an example's source when requested.
Games get the keyboard and gestures while focused, mouse look with `.onLook` and the pointer lock, and leave with Esc
(see [docs/building-ui.md](building-ui.md#games-and-input)).
`LoomWidgetTests` compiles every example through the widget XPC endpoint and renders it in both themes,
checks that invalid code fails with a located error, that host libraries and bytecode are refused, and that the payload
matches the app's format.
