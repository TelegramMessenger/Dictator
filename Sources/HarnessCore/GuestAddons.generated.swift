import Foundation

enum GuestAddons {
    static let fileName = "ADDONS.md"

    static let guide = ##"""
# Building interface add-ons in Telegram

Generated from the Telegram source by `swift run --package-path packages/AssistantStudio assistant-guide guide`. The running app returns the same text, always current for the installed version, through mcp__telegram__addon_capabilities (topics: overview, points, permissions, telegram, images, libraries, views, design, language, tests, examples, screens, limits); prefer it when they differ.

## Tools (mcp__telegram__*)

- `addon_capabilities` (runs freely): Guide to what you can build in Telegram for the user: panels, side panels, message and chat menu buttons, header buttons, chat-list badges, widgets, settings pages, commands, links, foreground confirmed writes and background automations. Without arguments returns the overview and the build loop. topic: points, permissions, telegram (every read and confirmed write with parameters), images (where avatars, photos and gift stickers come from), libraries, views, design (Telegram's components, colors, spacing and motion; read before building any view), language (full reference), tests, examples, screens, limits. query searches one index of every add-on reference (Telegram reads and confirmed writes, places, starters, tools, permissions, libraries, the Loom language, views, modifiers and the design guide). Write the query in English, translating the user's request yourself, e.g. "unread mentions", "a widget with my Stars balance" or "put it on the right": matches have the exact signature, permission, result shape and a usage line, records lists the fields of the returned records, and docs lists the best documentation sections (id, title, excerpt, size; the best one in full when it fits). id returns one section by its id, at most 8 KB; part pages through a longer section or topic. A topic longer than 12 KB returns its contents and part 1. Read it before building and whenever unsure a feature exists.
- `addon_list` (runs freely): Lists what the assistant made for the user (with versions, enabled state and permissions), the drafts being built, other installed add-ons (names only).
- `addon_new` (runs freely): Creates a draft from a starter that already compiles and passes its test, and returns its files. kind: panel, side_panel, menu_action, header_button, chat_badge, widget, settings_page, page, modal_window, automation, watcher, command, chart or confirmed_action (see addon_capabilities overview). name is what the user will see (Russian or non-ASCII names generate clean IDs automatically). Nothing changes in Telegram until addon_apply.
- `addon_read` (runs freely): Returns the files of a draft (plugin.json, documents/*.loom, tests/*), or of the latest applied version of something the assistant made when there is no draft. Read before changing anything.
- `addon_write` (runs freely): Writes files into a draft (creating it when new). files maps paths to full text; null deletes a file. Paths: plugin.json, documents/<name>.loom, l10n/<lang>.json, tests/<document>.test.loom, tests/<document>.mock.json. Only the draft changes; check, test, preview, then apply.
- `addon_check` (runs freely): Validates plugin.json and compiles every document in Telegram's sandboxed compiler with the add-on rules (allowed views, permissions for every data call, budgets). Returns errors with file, line and column and a hint.
- `addon_test` (runs freely): Runs tests/*.test.loom against each document with scripted data, then opens every entry once with a built-in sample account and runs background entries, reporting failures, budget and latency problems. addon_apply refuses drafts that changed since their last passing test.
- `addon_preview` (runs freely): Renders one entry of a draft with the sample account (never the user's data) to a PNG and returns the image, visible texts, the element tree with frames, state, emitted events and timings. actions run in order first: {"tap": "id or text"}, {"type": ["id", "text"]}, {"set": {"slot": value}}, {"scroll": dy}, {"handle": "name", "args": []}. Check the night theme too.
- `addon_inspect` (runs freely): Shows what an installed add-on is doing now: version, enabled state and any notice (why it was stopped), granted permissions, each open view's element tree, state, emitted events and timings, and the recent access journal. Live content requires the assistant's read-messages permission to be set to Allow. Use it when a view is empty or wrong, or to find a bug the user reports.
- `addon_apply` (the user confirms in Telegram): Installs or updates the tested draft in Telegram. Telegram always shows the user an install sheet with each permission and its reason; nothing changes unless they accept, and permissions start unchecked. Applies live: open panels reload, menus, badges and widgets update at once. The version goes up by itself and every applied version is kept for undo.
- `addon_rollback` (the user confirms in Telegram): Undoes the last applied change (or returns to version), reinstalling the earlier files as a new version through the same install sheet. Undoing the first version removes the add-on. Removed add-ons come back with their last version.
- `addon_history` (runs freely): Every applied version of something the assistant made, with dates, summaries and permissions.
- `addon_set_enabled` (the user confirms in Telegram): Turns an installed add-on off (its views close, background work stops, data stays) or back on. The user confirms in Telegram.
- `addon_remove` (the user confirms in Telegram): Removes an add-on the assistant made, with its stored data; the user confirms in Telegram. Its history stays, so addon_rollback can bring the last version back.
- `addon_request_permission` (the user confirms in Telegram): Asks the user in Telegram to allow a permission the installed add-on declares (for example messages.read after they declined it at install). Returns whether they allowed it. You can never grant permissions yourself.
- `addon_edit_installed` (the user confirms in Telegram): Makes a local copy of an installed plugin from any publisher as a Loom Developer project and opens it, so the user can fix a bug or change it with you. The copy runs instead of the original under the same id, is marked Modified, and keeps exactly the permissions the user gave the original; a permission it adds waits for the user's review in Telegram. Settings → Plugins → Restore Original brings the original back, and a publisher update never replaces the user's edits. Returns the project's id and folder: change its files with addon_read and addon_write while it is open in Loom Developer. For a plugin that already is a Loom Developer project it opens that project.

## Loom Developer projects

The user may be working in Loom Developer, Telegram's add-on workspace (Settings → Developer → Loom Developer in Debug builds). Then the chat is attached to that window and every request carries a `[The user is working in Loom Developer …]` block with the project folder, its plugin id, the open file, the files, the run state, the access level (`full`: every declared permission granted without the consent sheet; `user`: an ordinary add-on with the consent sheet), the permissions switched off for testing, and the current errors. Requests are about that project unless they clearly are not:
- Use the plugin id from the block as the `id` of `addon_read`, `addon_write`, `addon_check`, `addon_test` and `addon_preview`. They read and write the project's own folder, not a draft. Don't start a new add-on with `addon_new` unless the user asks.
- The workspace reloads a running project after every write, so a change is live in the app at once. `addon_apply` on the project runs it from Loom Developer (installs it as a development plugin and opens its panel, page or overlay); it never makes a second copy.
- After each change, read the errors in the next request's block (or run `addon_check`) and fix them before you answer.
- A project at the `app` access level is local only: it runs at app trust with sensitive functions (sign-in, passcode, sessions, payments and the like) refused, so it may call Telegram's app library functions, but it can't be exported or shared. `addon_check` and `addon_test` still compile at user access, where app-only functions are unknown; for those, rely on the errors in the request's block. Never suggest publishing or sharing an `app` project; to share it, move it to `full` or `user` and remove the app-only calls.
- The user tests the result in the app: say what to open and what to look at.

# What the assistant can build in Telegram

Plain-language requests (in any language) become small add-ons that run inside Telegram: panels, side panels docked on the right, buttons on messages, chat menu items, chat header buttons, chat-list badges, widgets, settings pages, effects drawn over screens (snow, confetti, glow), slash commands, links and background automations. Each add-on is a source-only package (plugin.json plus Loom documents) that Telegram compiles in a sandboxed compiler, runs with only the permissions the user grants, and lists under Settings → Loom Plugins as "Made by Dictator".

Never use the words Loom, .loom, plugin, manifest, plugin.json, document or extension point, or their translations in the user's language, with the user unless they ask how it works. Say "panel", "button", "widget", "automation", "page", in the user's language.

## Loop for every request
1. Understand from half a word: call addon_capabilities with query set to the user's request translated into English to find extension points, telegram.* reads/writes, permissions, lifecycle actions or limitations. Ask one short clarifying question in the user's language ONLY when the request is genuinely ambiguous (e.g. "make it nicer", "add a button", "set up reminders" with no target) and change nothing until they answer. Otherwise pick sensible defaults and say in one line what you chose.
2. Start or follow up: addon_new with the closest kind gives a working package with a test (Russian/non-ASCII names generate clean IDs automatically). For follow-ups that tweak, restyle ("darker"), move ("put it on the right" → sidePanel), inspect ("why is it empty?"), switch off, remove or undo something you made before, start with addon_list and addon_read / addon_inspect / addon_history.
3. Build: read addon_capabilities topic design first, then addon_write documents/main.loom, plugin.json, optional l10n/<lang>.json and tests/main.test.loom (+ tests/main.mock.json for data). Build views from Telegram's components (Screen, Card, Header, Footer, Row, SwitchRow, LinkRow, PeerRow, EmptyState…) so the add-on looks and animates like Telegram from the first version.
4. Self-test: addon_check until it compiles and passes validation, addon_test until every test and the smoke run pass, addon_preview to inspect PNG, texts and tree (check theme: "night" too).
5. Apply: addon_apply with a one-line summary in the user's language. Telegram shows the install sheet. After installation, use the returned places to tell the user where to find each item in their language. They can also choose Show in Settings on the installation notice.
6. Report in one or two plain lines what appeared and where to find it. If the user declined, say so and stop.
7. Undo & lifecycle: addon_rollback (one step back, or to a version from addon_history, or restore a removed add-on); addon_set_enabled to switch off/on; addon_remove to delete (history stays); addon_request_permission only if the user asks to reconsider a declined grant.

## Kinds (addon_new kind)
- panel: A floating panel opened from the chat menu, listing Telegram data (starts with chats that have unread messages).
- side_panel: A panel docked beside the open chat (chat menu), showing that chat's latest messages.
- menu_action: An item in a message's context menu that opens a small panel working on that message (translate, explain, save…).
- header_button: A button in the chat header that opens a panel about the open chat (counts its recent incoming and outgoing messages).
- chat_badge: A short label on chat-list rows (title up to 24 characters) with a chat-menu action that opens a panel for that chat.
- widget: A card in the widget carousel showing one number or a short list (starts with the number of chats with unread messages).
- bubble: A live card or game inside the assistant's chat message, sent with send_widget name assistant.<name>; split into several documents for games and complex tools (starts with a tap counter whose header lives in documents/hud.loom).
- settings_page: A page in Settings where the user sets a value that other parts of the add-on read (kept in private storage).
- page: A full page in the main window with Back, opened from the chat menu. Telegram draws an orange Plugin badge above it.
- modal_window: A floating panel with a button that opens one plugin window over Telegram (plugin.openModal on a click).
- overlay: Effects drawn over a Telegram screen without changing it; clicks pass through (starts with snow falling over the music player, target screen:audio.profileplayer, drawn with Particles).
- automation: Runs in the background on a schedule (every 60 s to 24 h) and shows a notice when something needs attention; no view.
- watcher: Runs in the background for each incoming message and shows a notice when it matches (a word, a person); no view.
- command: A /command typed in a chat that opens a panel with what was typed after it (the trigger is the command name).
- chart: A floating panel with a bar chart (starts with who wrote the most among the chat's last 50 messages).
- confirmed_action: A side panel with a foreground confirmed Telegram action (saves a reply draft and supports confirmed undo).

## Rules
- Add-ons read Telegram data through telegram.* functions with declared and granted read permissions. A foreground add-on can propose supported writes with await telegram.write.* and the matching grant. Put the proposal behind a button the user can choose. Telegram's app-owned sheet shows the target and content and requires the user's approval for every write, including undo. Install consent, plugin.confirm, and the user's chat request do not approve individual writes. Never click, simulate, or approve a sheet for the user.
- Ask only for permissions the add-on really uses; every call to telegram.*, store.*, network.* or plugin.notify needs its permission declared or addon_check refuses it.
- A background entry and an overlay in the same add-on work together: the handler calls plugin.overlay(name, payload) and the overlay handles on overlay(name, payload), for example to replay a .keyframes animation when a message arrives.
- Background kinds (timer, newMessage, messageDelete, reaction, call) must implement on invoke(input) and finish within 3 s. They cannot open panels, use network.get, request permissions or call telegram.write.*; addon_check rejects background writes.
- A message entry (bubble starter) is a source-only package shown live in the assistant chat: keep simple things in one document and split games and complex tools into documents/*.loom modules imported with import name from "./file.loom". Its documents use only the game profile and no permissions. Send it with send_widget name assistant.<name>, never by pasting source.
- Decorative or seasonal effects over an existing screen (snow, confetti, sparks, glow) are an overlay add-on (kind overlay) drawn with Particles, the built-in shaders and animations. Never rewrite the screen for them and never draw emoji or text glyphs in a loop as particles.
- A short effect inside an add-on page, panel or tab right after a click, key or command (cards falling with real physics, a burst of confetti on done) uses Physics { … } with .body and p2d.burst, or Particles(…, duration:), as a one-shot run of at most 2 s; see Views an add-on may use.
- Keep views reasonable: at most 1024 nodes per document, 4096 live elements, List in a ScrollView for long collections, slice() long data. The chart starter uses Rectangle bars. PieChart and Chart are also supported.
- The id is assistant.<name>; author is set to Dictator; the version is managed by addon_apply.
- When something isn't available (built-in screen layout changes, wallets/TON/payments, secret chats, phone numbers, background auto-sending), say so plainly and offer the closest real alternative (a compact custom panel, Stars balance widget, foreground quick-reply button with confirmation).

# Where an add-on can appear

| point | where | context fields | typical request |
|---|---|---|---|
| floatingPanel | A floating window the user can pin, resize, snap or dock beside a chat. Opened from the chat menu or with plugin.openPanel(entry). | peerId when opened from a chat | "a panel that shows…", "a window with…", dashboards |
| sidePanel | A panel docked at the right/trailing edge beside the selected chat, opened from the chat menu. | peerId | "next to the chat show…", "put it on the right", "can it be on the right?", per-chat tools |
| messageMenu | An item in a message's context menu; opens its document for that message. | peerId, messageId | "a button on messages that translates/summarizes/explains/saves/reacts…" |
| chatMenu | An item in the chat or chat-list context menu. | peerId | "in the chat menu add…" |
| chatHeader | Up to two buttons in a chat's header. | peerId | "a button at the top of the chat" |
| chatInputAccessory | A compact strip (max 44 pt, <= 64 live elements) directly above the chat composer. | peerId, inputPrefix | "quick reply chips above the input bar" |
| chatListBadge | A short label (24 characters max title) on chat-list rows, with an action in the chat menu. | peerId when opened | "mark chats that…", "tag work chats" |
| widget | A card in the app's widget carousel (size: compact or medium). | peerId if the host supplies one, widgetSize | "a widget with…" |
| message | A live card or game inside the assistant's chat message, shown with send_widget name assistant.<name> and updated by sending again. Runs in the sandboxed game profile without permissions: format, text, time, motion, p2d and g3d only, procedural art, paused off screen. The message has an Install button that opens the install sheet. | none | "play a game here", "make a calculator in the chat", "show it right in the chat" |
| page | A full page that replaces the chat area in the main window, with Back, under an app-drawn orange Plugin badge; for full-screen content such as games. Opened from the chat menu or with plugin.openPage(entry, payload) on a click in a panel, side panel or widget. Needs ui.page. | peerId when opened from a chat, payload | "open it as a full page", "a screen with…" |
| modal | One plugin window centred over Telegram under an app-drawn orange Plugin badge. Opened from the chat menu or with plugin.openModal(entry) on a click. Needs ui.modal. | peerId when opened from a chat, payload | "a popup with…", "show it in a window" |
| overlay | Effects drawn over a Telegram area without changing it: snow, confetti, glow, something running across the screen. Set "target": window (the whole main window), leftColumn (the chat list side), rightColumn (whatever is open on the right), chatList, chat, profile or screen:<screen id> (screen:audio.profileplayer is the music player). Transparent; clicks pass through except on small painted views with .onTap or .onDrag; installs and updates show at once, never ask to reopen a screen. A click can open a message with plugin.openChat(peerId, messageId); plugin.remember(key, value) and plugin.recall(key, fallback) keep a dragged position. To react to events, a background entry of the same add-on (newMessage, reaction, call) calls plugin.overlay(name, payload) and the overlay handles on overlay(name, payload); animate with .keyframes(x: [...], y: [...], duration:, restart: counter). Needs ui.overlay. | target, screen, peerId (chat, profile), payload (screen data, needs messages.read), on overlay(name, payload) signals | "snow in the music player", "confetti over the chat", seasonal effects, "something runs across the window when a message arrives" |
| settings | A page under the add-on in Settings → Loom Plugins. | none | "a settings page where I can set…" |
| command | /trigger arguments typed in a regular chat with a person or group. | name, arguments, peerId | "when I type /todo…" |
| link | tg://plugin?id=<id>&route=<trigger>&payload=… links, after the user confirms. | route, payload | links that open a tool |
| timer | Runs in the background on a schedule, every 60–86,400 seconds while the account is open; no view. | none; must implement on invoke(input) | "every hour check…", "remind me…", automations |
| newMessage | Runs in the background for incoming notification messages (needs messages.read). | peerId, messageId, event | "when someone writes… notify me" |
| messageDelete | Runs in the background for deletions with a known chat (needs messages.read). | peerId, event | message deletions |
| reaction | Runs in the background for reaction notifications (needs messages.read). | peerId, messageId, event | message reactions |
| call | Runs in the background for incoming calls (needs calls.read). | event | incoming calls |
| tab | A foreground tab place declared in plugin.json extensions. | peerId when opened from a chat |  |
| chatListMenu | A foreground chatListMenu place declared in plugin.json extensions. Needs ui.page. | peerId when opened from a chat |  |
| emptyChat | A foreground emptyChat place declared in plugin.json extensions. Needs ui.page. | peerId when opened from a chat |  |

Declare each place in plugin.json "extensions": {"point", "id", "document", "title"}; command and link need a lowercase ASCII "trigger", timer needs "interval" (seconds), overlay needs "target" ("window", "leftColumn", "rightColumn", "chatList", "chat", "profile" or "screen:<screen id>"). In the document declare `state context = [:]` and read context.peerId, context.messageId and so on; the host also calls `on invoke(input)` with the same record. Peer ids look like peer:2:42 and message ids like message:2:42:0:7; pass them back to telegram.* unchanged.
Overlays are transparent: only what the document draws shows, clicks, scrolling, keys and VoiceOver go to the view below, and Telegram pauses them while the window is hidden and hides them with Reduce Motion. Interactive parts: an element with .onTap, .onDrag, .onHover, .onLongPress, .onDoubleTap, .onPress or a Button takes the mouse inside its own frame; everything else passes through to Telegram. It takes clicks only while it is visibly painted (a background, image or text at opacity 0.5 or more, parents included), at most 360 × 360 pt, while all interactive parts together cover at most 25% of the target, and while it isn't moving (keep the clickable view still and animate a child inside it). An overlay never takes keyboard focus. A click can open a message with await plugin.openChat(peerId, messageId) (needs messages.read; an overlay may call it only while handling a click or key). Keep a dragged position with .onDrag, plugin.remember(key, value) and state pos = … from plugin.recall(key, fallback) (up to 8 keys of 512 bytes, kept across launches, no prompt); .geometry($size) on the root gives the overlay size to keep it inside. Overlay targets (the entry's "target"):
- window: the whole main window: both columns and the title area.
- leftColumn: the left column: the chat list with the folders sidebar, or whatever shows there instead (archive, contacts, calls, the settings list); it stays while that content changes.
- rightColumn: the right column: whatever is open there (a chat, a profile, a settings page or the empty placeholder); it stays while the user navigates and follows the column through resizes.
- chatList: the chat list itself.
- chat: the open chat; context.peerId is that chat.
- profile: the open profile; context.peerId is that peer.
- screen:<screen id>: one Telegram screen or modal by id, for example screen:audio.profileplayer (the music player).
The fixture sandbox also supports messageEdit, readState, typing, chatListChange and storyPosted background points. The app supplies selected-peer typing, read counters and stories through foreground telegram.events.* sources, along with visible chat-list changes.

# Permissions (plugin.json "permissions": [{"id", "required", "reason"}])

| id | allows |
|---|---|
| bots.read | Read bots data through telegram.* functions marked with it. |
| calls.read | Read calls data through telegram.* functions marked with it. |
| chats.read | Read chats data through telegram.* functions marked with it. |
| contacts.read | Read contacts data through telegram.* functions marked with it. |
| feed.read | Read feed data through telegram.* functions marked with it. |
| gifts.read | Read gifts data through telegram.* functions marked with it. |
| localization.read | Read localization data through telegram.* functions marked with it. |
| messages.read | Read messages data through telegram.* functions marked with it. |
| profile.read | Read profile data through telegram.* functions marked with it. |
| reactions.read | Read reactions data through telegram.* functions marked with it. |
| stars.read | Read stars data through telegram.* functions marked with it. |
| stats.read | Read stats data through telegram.* functions marked with it. |
| stickers.read | Read stickers data through telegram.* functions marked with it. |
| stories.read | Read stories data through telegram.* functions marked with it. |
| themes.read | Read themes data through telegram.* functions marked with it. |
| chats.mute | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| chats.mute.scheduled | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| chats.write | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| contacts.write | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| drafts.write | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| messages.markRead | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| messages.write | Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal. |
| store | Private key-value storage for this add-on (import store) that persists between sessions: notes, settings, counters. |
| network:<host> | HTTPS GET to this exact lowercase DNS host. |
| assets.3d | Render bundled USDZ or OBJ models in foreground Scene3D views. Declare a publisher reason and provide verified asset or package hashes. |
| notifications | plugin.notify(text) shows a short notice attributed to the add-on (at most every 30 s). |
| ui.overlay | Draw overlay entries over their target screen or window. Clicks pass through to the screen below. |

Each entry needs a required Boolean and a non-empty reason. Use required: true for permissions the plugin needs to function. These start on and the user must keep them on to install. Optional permissions start off. Give each network:<host> and links:<destination> its own reason. Localize reasons with Permission.<id> in l10n/<locale>.json. A declined optional permission leaves the add-on running without it, so design an empty state ("Allow access to see your chats") with a button that calls `await plugin.request("chats.read")` from a foreground action. If the user asks to reconsider a declined grant, addon_request_permission opens a request in Telegram. Nobody but the user grants permissions.
The host passes context.peerId for the visible peer in the current invocation only after the user grants chats.read or messages.read. messages.read is required for context.messageId and for newMessage, messageDelete and reaction handlers. A context ID supplies an argument, and each read still requires its own grant. Hidden and Secret Chats are excluded.

# Telegram data (import telegram)

Use as a live source: `state chats = nil from telegram.chats.list(folder: "root", count: 30)`. Results re-arrive when data changes. Arguments in [] can be omitted; ? accepts nil. Records: peer {avatars, id, kind, title, username}; chat row {cursor, id, isForum, isMuted, isPinned, isUnread, lastMessageTimestamp, peer, peerId, title, unreadCount, unreadMentionCount, unreadPollVoteCount, unreadReactionCount}; message {author, editedAt, entities, forwards, groupingKey, hasSummary, hasTranslation, id, isEdited, isIncoming, isPinned, isRead, media, peerId, reactions, replyCount, replyToAuthorId, replyToMessageId, text, threadId, timestamp, views, webPage}; media {id, image, kind, mimeType, representations, resourceId}; chat list {items, hasEarlier, hasLater, isLoading}; messages.search {messages, totalCount, isComplete}; folder {id, title, emoticon} (use telegram.chats.folderChats to read chats in a custom folder). Counts are 1–200, folder is "root" or "archive".

## Images

| Image(handle) | shows | take it from | needs one of |
|---|---|---|---|
| `Image(<peer id>)` | the avatar of that user, bot, group or channel | any PeerID field: Peer.id, Chat.peerId, Chat.peer.id, Message.peerId, Message.replyToAuthorId, Message.author.id | chats.read, messages.read, profile.read, contacts.read |
| `Image(photo:<message id>)` | the photo attached to that message | Media.image of a message photo, or "photo:" + Message.id | messages.read |
| `Image(sticker:gift:<gift id>)` | the sticker of a Star Gift | Gift.media.image | gifts.read |
| `Image("name.png")` | assets/name.png bundled in the package | png, jpg, jpeg, up to 2048 KB and 2048 px | none |

Telegram images arrive at most 256 px and all images in a view decode to at most 4 MP. Size them with .frame(width:, height:) and round avatars with .cornerRadius. A handle the add-on may not see, or one without its permission, draws nothing. There is no image yet for video, file and document thumbnails, custom emoji, stickers other than gift stickers, story media and wallpapers; show their kind, title or mimeType as text.

## bots.read

- `telegram.bots.attachMenu()` — One result. [AttachMenuBot]. Permission bots.read.
- `telegram.bots.canSendMessages(botId: peerId)` — One result. Bool. Permission bots.read.
- `telegram.bots.commands(id: peerId)` — Live updates. PeerCommands. Permission bots.read.
- `telegram.bots.recentApps()` — Live updates. [EnginePeer.Id]. Permission bots.read.
- `telegram.bots.recentInline()` — Live updates. [(EnginePeer, Double)]. Permission bots.read.
- `telegram.bots.recommended(peerId: peerId)` — Live updates. RecommendedBots?. Permission bots.read.
- `telegram.bots.recommendedAppIds()` — Live updates. [EnginePeer.Id]?. Permission bots.read.
- `telegram.bots.usernameAvailability(username: string)` — One result. BotUsernameAvailability. Permission bots.read.

## calls.read

- `telegram.calls.cachedDisplayPeers(peerId: peerId)` — One result. [FoundPeer]. Permission calls.read.
- `telegram.calls.current(peerId: peerId)` — Live updates. EngineGroupCallDescription?. Permission calls.read.
- `telegram.calls.history([scope: callScope], [count: count], [cursor: messageCursor?])` — Live updates. CallHistoryPage. Permission calls.read.
- `telegram.calls.serverTime()` — One result. Int64. Permission calls.read.
- `telegram.events.onCall([scope: callEventScope])` — Live updates. CallEvent. Permission calls.read.

## chats.read

- `telegram.chats.administeredPublicChannels()` — One result. [TelegramAdminedPublicChannel]. Permission chats.read.
- `telegram.chats.boostStatus(peerId: peerId)` — One result. ChannelBoostStatus?. Permission chats.read.
- `telegram.chats.boostsAndPremium(peerId: peerId)` — Live updates. ChatBoostAndPremiumStatus. Permission chats.read.
- `telegram.chats.canCreatePublicChannel([location: bool])` — One result. Bool. Permission chats.read.
- `telegram.chats.communities()` — Live updates. [EnginePeer]. Permission chats.read.
- `telegram.chats.communitiesState()` — Live updates. CommunitiesState. Permission chats.read.
- `telegram.chats.discussionGroups()` — One result. [EnginePeer]. Permission chats.read.
- `telegram.chats.filtered([filter: chatFilter], [folderId: int32?], [count: count], [cursor: chatCursor?])` — Live updates. ChatListPage. Permission chats.read. The chat list filtered to unread, muted, groups, channels, bots, contacts or a folder.
- `telegram.chats.folderChats(folderId: int32, [count: count], [cursor: chatCursor?])` — Live updates. ChatListPage. Permission chats.read.
- `telegram.chats.folderStatus()` — Live updates. (filters: [ChatListFilter], synchronized: Bool). Permission chats.read.
- `telegram.chats.folderUpdates(folderId: int32)` — Live updates. ChatFolderUpdates?. Permission chats.read.
- `telegram.chats.folders()` — Live updates. [ChatListFilter]. Permission chats.read.
- `telegram.chats.foldersSynced()` — Live updates. Bool. Permission chats.read.
- `telegram.chats.inactiveChannels()` — One result. [InactiveChannel]. Permission chats.read.
- `telegram.chats.isInCollapsedCommunity(peerId: peerId)` — Live updates. Bool. Permission chats.read.
- `telegram.chats.leaveFolderSuggestions(folderId: int32)` — One result. [EnginePeer.Id]. Permission chats.read.
- `telegram.chats.list([folder: chatFolder], [count: count], [cursor: chatCursor?])` — Live updates. ChatListPage. Permission chats.read. The main or archived chat list with unread counts, by pages.
- `telegram.chats.localChannelIds(count: count)` — Live updates. [EnginePeer.Id]. Permission chats.read.
- `telegram.chats.members(peerId: peerId, [filter: memberFilter], [query: string?], [offset: offset], [count: count], [cursor: cursor?])` — One result. MembersPage. Permission chats.read.
- `telegram.chats.nextOwner(peerId: peerId)` — One result. EnginePeer?. Permission chats.read.
- `telegram.chats.onlineCount(peerId: peerId)` — One result. Int32. Permission chats.read.
- `telegram.chats.peerUnread(peerId: peerId)` — Live updates. PeerUnread. Permission chats.read. Unread count of one chat, with its marked-unread and mute state.
- `telegram.chats.peers([folder: chatFolder], [count: count])` — Live updates. ([EnginePeer], Bool). Permission chats.read.
- `telegram.chats.pinnedIds([folder: chatFolder])` — Live updates. [PeerId]. Permission chats.read.
- `telegram.chats.pinnedTopics(id: peerId)` — Live updates. [Int64]. Permission chats.read.
- `telegram.chats.recentPeers()` — Live updates. RecentPeers. Permission chats.read.
- `telegram.chats.recentSearches()` — Live updates. [RecentlySearchedPeer]. Permission chats.read.
- `telegram.chats.recommendedChannelIds(peerId: peerId?)` — Live updates. [EnginePeer.Id]?. Permission chats.read.
- `telegram.chats.recommendedChannels([peerId: peerId?])` — Live updates. RecommendedChannels?. Permission chats.read.
- `telegram.chats.requiresPremium(id: peerId)` — Live updates. Bool. Permission chats.read.
- `telegram.chats.searchForumTopics(peerId: peerId, query: string?, [iconEmojiId: int64?])` — One result. [EngineChatList.Item]. Permission chats.read.
- `telegram.chats.searchLocalPeers(query: string)` — One result. [EngineRenderedPeer]. Permission chats.read.
- `telegram.chats.searchMembers(peerId: peerId, query: string)` — Progressive results. [EnginePeer]. Permission chats.read.
- `telegram.chats.sendAsPeers(peerId: peerId)` — One result. [SendAsPeer]. Permission chats.read.
- `telegram.chats.suggestions(peerId: peerId)` — Live updates. [PeerSpecificServerProvidedSuggestion]. Permission chats.read.
- `telegram.chats.threads(peerId: peerId, [isMonoforum: bool])` — Live updates. ([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool). Permission chats.read.
- `telegram.chats.unreadPeerIds([folder: chatFolder])` — Live updates. [EnginePeer.Id]. Permission chats.read. Ids of the chats with unread messages in a folder.
- `telegram.chats.unreadSummary()` — Live updates. UnreadSummary. Permission chats.read. Unread count of messages and chats across the account, with and without muted chats.
- `telegram.chats.usernameAssignment([peerId: peerId?])` — One result. ChannelAddressNameAssignmentAvailability. Permission chats.read.
- `telegram.chats.watchFolders()` — Live updates. [ChatListFilter]. Permission chats.read.
- `telegram.events.onChatListChange([folder: chatFolder?])` — Live updates. ChatListChangeEvent. Permission chats.read.
- `telegram.events.onReadState([peerId: peerId?])` — Live updates. ReadStateEvent. Permission chats.read.
- `telegram.events.onTyping([peerId: peerId?])` — Live updates. TypingEvent. Permission chats.read.
- `telegram.search.chats(query: string, [scope: searchScope])` — One result. [EngineRenderedPeer]. Permission chats.read. Finds chats by name.

## contacts.read

- `telegram.contacts.closeFriends()` — Live updates. [EnginePeer]. Permission contacts.read.
- `telegram.contacts.list()` — Live updates. EngineContactList. Permission contacts.read.
- `telegram.contacts.page([count: count], [cursor: cursor?], [withPresence: bool])` — Live updates. ContactPage. Permission contacts.read.
- `telegram.contacts.search(query: string)` — One result. ([EnginePeer], [EnginePeer.Id: EnginePeer.Presence]). Permission contacts.read.
- `telegram.contacts.topIds()` — Live updates. [EnginePeer.Id]. Permission contacts.read.
- `telegram.contacts.withPresence()` — Live updates. [ContactWithPresence]. Permission contacts.read.

## feed.read

- `telegram.feed.interests()` — One result. EngineInterestCategories?. Permission feed.read.
- `telegram.feed.search(query: string, limit: count)` — One result. [EngineFeedEntry]?. Permission feed.read.

## gifts.read

- `telegram.gifts.cachedCollectible(slug: string)` — One result. StarGift.UniqueGift?. Permission gifts.read.
- `telegram.gifts.catalog()` — Live updates. [StarGift]?. Permission gifts.read.
- `telegram.gifts.collectible(slug: string)` — One result. StarGift.UniqueGift. Permission gifts.read.
- `telegram.gifts.peer(peerId: peerId, [filter: giftFilter], [sort: giftSort], [count: count])` — Live updates. ProfileGiftsPage. Permission gifts.read.
- `telegram.gifts.peerCount(peerId: peerId)` — Live updates. Int?. Permission gifts.read.
- `telegram.gifts.upgradeAttributes(giftId: int64)` — One result. [StarGift.UniqueGift.Attribute]?. Permission gifts.read.

## localization.read

- `telegram.localization.countries([langCode: string?], [forceUpdate: bool])` — One result. [Country]. Permission localization.read.
- `telegram.localization.deepLinkInfo(path: string)` — One result. DeepLinkInfo?. Permission localization.read.
- `telegram.localization.preview(identifier: string)` — One result. LocalizationInfo. Permission localization.read.
- `telegram.localization.suggestion(languageCode: string, extractKeys: strings)` — One result. SuggestedLocalizationInfo. Permission localization.read.

## messages.read

- `telegram.analytics.messageStats(peerId: peerId, [from: int32?], [to: int32?], [maxMessages: analyticsMaxMessages], [topWordsLimit: topWordsLimit])` — One result. MessageAnalytics. Permission messages.read.
- `telegram.chats.lastMessages(peerId: peerId, [count: count])` — Live updates. [Message]. Permission messages.read. The latest messages of one chat, updated as they arrive or change.
- `telegram.events.onDelete([peerId: peerId?])` — Live updates. DeleteEvent. Permission messages.read.
- `telegram.events.onEdit([peerId: peerId?])` — Live updates. EditEvent. Permission messages.read.
- `telegram.events.onNewMessage([filter: eventFilter], [peerId: peerId?], [incomingOnly: bool], [hasMedia: bool?], [query: string?], [minLength: integer?])` — Live updates. NewMessageEvent. Permission messages.read.
- `telegram.events.onReaction([peerId: peerId?], [messageId: messageId?])` — Live updates. ReactionEvent. Permission messages.read.
- `telegram.messages.activeLiveLocations()` — Live updates. [EngineMessage]. Permission messages.read.
- `telegram.messages.around(peerId: peerId, messageId: messageId, [count: count])` — Live updates. MessageWindowPage. Permission messages.read.
- `telegram.messages.author(id: messageId)` — One result. EnginePeer?. Permission messages.read.
- `telegram.messages.byLink(link: messageLink)` — One result. ResolvedMessage?. Permission messages.read.
- `telegram.messages.context(peerId: peerId, messageId: messageId, [before: contextWindow], [after: contextWindow])` — Live updates. MessageContextWindow. Permission messages.read.
- `telegram.messages.download(messageId: messageId)` — One result. EngineMessage?. Permission messages.read.
- `telegram.messages.failedGroup(id: messageId)` — One result. [EngineMessage]. Permission messages.read.
- `telegram.messages.findAtTime(peerId: peerId, threadId: int64?, timestamp: int32)` — One result. MessageId?. Permission messages.read.
- `telegram.messages.forDay(peerId: peerId, date: dayDate, [tzOffset: tzOffset], [count: count], [cursor: messageCursor?])` — Live updates. MessageDayPage. Permission messages.read.
- `telegram.messages.get(id: messageId)` — One result. EngineMessage?. Permission messages.read.
- `telegram.messages.group(messageId: messageId)` — Live updates. [EngineMessage]. Permission messages.read.
- `telegram.messages.hasSavedPeers()` — Live updates. Bool. Permission messages.read.
- `telegram.messages.history(peerId: peerId, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read. The message history of one chat, from the newest back, by pages.
- `telegram.messages.inRange(peerId: peerId, from: int32, to: int32, [count: count], [cursor: messageCursor?])` — Live updates. MessageRangePage. Permission messages.read.
- `telegram.messages.link(peerId: peerId, messageId: messageId, [isThread: bool])` — One result. String?. Permission messages.read.
- `telegram.messages.linkPreviews(peerId: peerId, [messageId: messageId?], [count: count], [cursor: messageCursor?])` — Live updates. LinkPreviewPage. Permission messages.read.
- `telegram.messages.load(messageIds: nonemptyMessageIds)` — Progressive results. GetMessagesResult. Permission messages.read.
- `telegram.messages.locallyDeleted(ids: messageIds)` — One local result. [EngineMessage.Id]. Permission messages.read.
- `telegram.messages.lookupCorrelationId(correlationId: int64)` — One local result. EngineMessage.Id?. Permission messages.read.
- `telegram.messages.media(peerId: peerId, [filter: mediaFilter], [count: count], [cursor: messageCursor?])` — Live updates. MediaMessagePage. Permission messages.read.
- `telegram.messages.mediaCounts(peerId: peerId)` — Live updates. MediaCounts. Permission messages.read.
- `telegram.messages.peerLiveLocations(peerId: peerId)` — Live updates. (EnginePeer?, [EngineMessage]). Permission messages.read.
- `telegram.messages.pinned(peerId: peerId, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read. Pinned messages of one chat, by pages.
- `telegram.messages.quickReplies([onlyRemote: bool])` — Live updates. ShortcutMessageList. Permission messages.read.
- `telegram.messages.reactors(messageId: messageId, [reaction: reactionKey?], [count: count], [cursor: cursor?])` — One result. MessageReactorsPage. Permission messages.read.
- `telegram.messages.readReceipts(messageId: messageId)` — One result. ReadReceipts. Permission messages.read.
- `telegram.messages.readStats(id: messageId)` — One result. MessageReadStats?. Permission messages.read.
- `telegram.messages.recent([count: count])` — Live updates. [Message]. Permission messages.read.
- `telegram.messages.recentHashtags()` — Live updates. [String]. Permission messages.read.
- `telegram.messages.remotelyDeleted(ids: messageIds)` — One local result. [EngineMessage.Id]. Permission messages.read.
- `telegram.messages.resolveLink(slug: string)` — One result. TelegramResolvedMessageLink?. Permission messages.read.
- `telegram.messages.savedPeerHead()` — Live updates. EnginePeer.Id?. Permission messages.read.
- `telegram.messages.savedPeersCount()` — Live updates. Int?. Permission messages.read.
- `telegram.messages.search(peerId: peerId?, query: string, [limit: count])` — One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read.
- `telegram.messages.searchCount(peerId: peerId?, query: string)` — One result. Int?. Permission messages.read.
- `telegram.messages.searchHashtag(hashtag: string, [limit: count])` — One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read.
- `telegram.messages.styleExample(slug: string, num: int32)` — One result. TelegramAIComposeToneExample?. Permission messages.read.
- `telegram.messages.summarize(messageId: messageId, [toLang: string?])` — One result. MessageSummaryResult. Permission messages.read.
- `telegram.messages.summary(messageId: messageId)` — Live updates. MessageSummary?. Permission messages.read.
- `telegram.messages.thread(peerId: peerId, threadId: int64, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read.
- `telegram.messages.threadInfo(peerId: peerId, threadId: int64)` — Live updates. MessageHistoryThreadData?. Permission messages.read.
- `telegram.messages.threadTree(peerId: peerId, rootMessageId: messageId, [maxDepth: threadDepth], [maxNodes: count])` — Live updates. ThreadTree. Permission messages.read.
- `telegram.messages.top(peerId: peerId)` — Live updates. EngineMessage?. Permission messages.read.
- `telegram.messages.transcriptionLanguages([peerId: peerId?])` — One result. [String]. Permission messages.read.
- `telegram.messages.translate(messageId: messageId, toLang: string, [tone: translationTone])` — One result. MessageTranslation. Permission messages.read.
- `telegram.messages.translationAvailability([peerId: peerId?])` — Live updates. TranslationAvailability. Permission messages.read.
- `telegram.messages.unread([count: count], [cursor: messageCursor?], [folder: chatFolder?], [folderId: int32?], [includeMuted: bool])` — Live updates. MessagePage. Permission messages.read. Unread incoming messages of all chats, newest first, by pages.
- `telegram.messages.unseenCounters(peerId: peerId)` — Live updates. UnseenCounters. Permission messages.read. Counts of the unseen mentions, reactions and poll votes in one chat.
- `telegram.messages.unseenMentions(peerId: peerId, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read. Unread mentions of you in one chat, newest first, by pages.
- `telegram.messages.unseenReactions(peerId: peerId, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read. Messages of one chat with reactions you have not seen, by pages.
- `telegram.messages.unseenReplies(peerId: peerId, [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read.
- `telegram.messages.watch(id: messageId)` — Live updates. EngineMessage?. Permission messages.read.
- `telegram.messages.window(peerId: peerId, [anchorId: messageId?], [count: count], [cursor: messageCursor?], [direction: windowDirection])` — Live updates. PaginationWindowPage. Permission messages.read.
- `telegram.savedMessages.messages([tag: reactionKey?], [count: count], [cursor: messageCursor?])` — Live updates. MessagePage. Permission messages.read.
- `telegram.savedMessages.tagCounts()` — Live updates. [SavedTagCount]. Permission messages.read.
- `telegram.savedMessages.tags()` — Live updates. ([SavedMessageTags.Tag], [Int64: TelegramMediaFile]). Permission messages.read.
- `telegram.search.count(query: string, [filter: searchFilter], [peerId: peerId?], [fromPeerId: peerId?], [minDate: int32?], [maxDate: int32?], [scope: searchScope], [folderId: int32?])` — One result. Int?. Permission messages.read.
- `telegram.search.hashtag(hashtag: string, [peerId: peerId?], [count: count], [cursor: cursor?])` — One result. SearchMessagesPage. Permission messages.read.
- `telegram.search.messages(query: string, [filter: searchFilter], [peerId: peerId?], [count: count], [cursor: cursor?], [fromPeerId: peerId?], [minDate: int32?], [maxDate: int32?], [scope: searchScope], [folderId: int32?])` — One result. SearchMessagesPage. Permission messages.read. Searches messages in one chat or everywhere by text, media, sender and date.
- `telegram.search.ranked(query: string, [peerIds: peerIds?], [filter: searchFilter], [minDate: int32?], [maxDate: int32?], [count: count], [cursor: cursor?])` — One result. RankedSearchPage. Permission messages.read.

## profile.read

- `telegram.profile.collectibleUsername(username: string)` — One result. CollectibleUsernameInfo?. Permission profile.read.
- `telegram.profile.commonChats(peerId: peerId, [count: count])` — Live updates. CommonChatsPage. Permission profile.read.
- `telegram.profile.dismissedSuggestions()` — Live updates. [String]. Permission profile.read.
- `telegram.profile.findChannel(channelId: int64)` — One result. EnginePeer?. Permission profile.read.
- `telegram.profile.info(peerId: peerId)` — Live updates. PeerInfo?. Permission profile.read.
- `telegram.profile.notificationSounds()` — Live updates. NotificationSoundList?. Permission profile.read.
- `telegram.profile.peer(id: peerId)` — Live updates. EnginePeer?. Permission profile.read.
- `telegram.profile.photos(peerId: peerId)` — One result. [TelegramPeerPhoto]. Permission profile.read.
- `telegram.profile.presence(peerId: peerId)` — Live updates. Presence?. Permission profile.read.
- `telegram.profile.resolveUsername(name: string, [ageLimit: int32])` — Progressive results. ResolvePeerResult. Permission profile.read.
- `telegram.profile.savedMusicIds()` — Live updates. Set<Int64>?. Permission profile.read.
- `telegram.profile.searchRemotePeers(query: string)` — One result. ([FoundPeer], [FoundPeer]). Permission profile.read.
- `telegram.profile.self()` — Live updates. EnginePeer?. Permission profile.read.
- `telegram.profile.similarity(peerId: peerId, [count: count])` — One result. PeerSimilarity. Permission profile.read.
- `telegram.profile.supportId()` — One result. PeerId?. Permission profile.read.
- `telegram.profile.timeZones()` — Live updates. TimeZoneList?. Permission profile.read.
- `telegram.profile.usernameAvailability(name: string)` — One result. AddressNameAvailability. Permission profile.read.
- `telegram.profile.usernames(peerId: peerId)` — Live updates. PeerUsernames. Permission profile.read.
- `telegram.profile.validateUsername(name: string)` — Progressive results. AddressNameValidationStatus. Permission profile.read.

## reactions.read

- `telegram.reactions.available()` — Live updates. AvailableReactions?. Permission reactions.read.
- `telegram.reactions.messageEffects()` — Live updates. AvailableMessageEffects?. Permission reactions.read.
- `telegram.reactions.sendAsChannels(useLocalCache: bool)` — One result. [EnginePeer]. Permission reactions.read.

## stars.read

- `telegram.stars.balance()` — Live updates. StarsBalance. Permission stars.read.
- `telegram.stars.transactions([direction: starsDirection], [cursor: cursor?], [count: starsCount])` — One result. StarsTransactionsPage. Permission stars.read.

## stats.read

- `telegram.stats.canView(peerId: peerId)` — Live updates. StatsEligibility. Permission stats.read.
- `telegram.stats.channel(peerId: peerId)` — Live updates. ChannelStats?. Permission stats.read.
- `telegram.stats.group(peerId: peerId)` — Live updates. GroupStats?. Permission stats.read.
- `telegram.stats.message(messageId: messageId)` — Live updates. MessageStats?. Permission stats.read.

## stickers.read

- `telegram.search.gifs(query: string, [cursor: cursor?])` — One result. GifSearchPage. Permission stickers.read.
- `telegram.stickers.archivedPacks([namespace: stickerNamespace])` — One result. [ArchivedStickerPackItem]. Permission stickers.read.
- `telegram.stickers.cachedPack(reference: packName, forceRemote: bool)` — Progressive results. CachedStickerPackResult. Permission stickers.read.
- `telegram.stickers.emojiCategories([kind: emojiCategoryKind])` — Live updates. EmojiSearchCategories?. Permission stickers.read.
- `telegram.stickers.featuredPacks()` — Live updates. [FeaturedStickerPack]. Permission stickers.read.
- `telegram.stickers.greeting()` — One result. FoundStickerItem?. Permission stickers.read.
- `telegram.stickers.inlineFiles(fileIds: int64s)` — One result. [Int64: TelegramMediaFile]. Permission stickers.read.
- `telegram.stickers.installedItems(namespace: packNamespace)` — Live updates. [EngineRawItemCollectionItem]. Permission stickers.read.
- `telegram.stickers.isGifSaved(id: mediaId)` — Live updates. Bool. Permission stickers.read.
- `telegram.stickers.isSaved(id: mediaId)` — Live updates. Bool. Permission stickers.read.
- `telegram.stickers.loadPack(reference: packName, forceActualized: bool, [ignoreCache: bool])` — Progressive results. LoadedStickerPack. Permission stickers.read.
- `telegram.stickers.localInlineFiles(fileIds: int64s)` — One result. [Int64: TelegramMediaFile]. Permission stickers.read.
- `telegram.stickers.myPacks()` — One result. [(StickerPackCollectionInfo, StickerPackItem?)]. Permission stickers.read.
- `telegram.stickers.packs([namespace: packNamespace])` — Live updates. [EngineRawItemCollectionInfoEntry]. Permission stickers.read.
- `telegram.stickers.peerEmojiPack(peerId: peerId)` — Live updates. PeerSpecificStickerPackData. Permission stickers.read.
- `telegram.stickers.peerPack(peerId: peerId)` — Live updates. PeerSpecificStickerPackData. Permission stickers.read.
- `telegram.stickers.recent()` — Live updates. [Media]. Permission stickers.read.
- `telegram.stickers.saved()` — Live updates. [Media]. Permission stickers.read.
- `telegram.stickers.savedGifs()` — Live updates. [Media]. Permission stickers.read.
- `telegram.stickers.search(query: string?, emoticon: strings, [inputLanguageCode: string], [scope: stickerScope])` — Progressive results. (items: [FoundStickerItem], isFinalResult: Bool). Permission stickers.read.
- `telegram.stickers.searchEmoji(query: string?, emoticon: strings, [inputLanguageCode: string])` — Progressive results. (items: [TelegramMediaFile], isFinalResult: Bool). Permission stickers.read.
- `telegram.stickers.searchEmojiKeywords(inputLanguageCode: string, query: string, completeMatch: bool)` — One result. [EmojiKeywordItem]. Permission stickers.read.
- `telegram.stickers.searchEmojiPacks(query: string)` — Live updates. FoundStickerSets. Permission stickers.read.
- `telegram.stickers.searchPacks(query: string)` — Live updates. FoundStickerSets. Permission stickers.read.
- `telegram.stickers.searchRemoteEmojiPacks(query: string)` — One result. FoundStickerSets. Permission stickers.read.
- `telegram.stickers.searchRemotePacks(query: string)` — One result. FoundStickerSets. Permission stickers.read.
- `telegram.stickers.suggestPackName(title: string)` — One result. String?. Permission stickers.read.
- `telegram.stickers.validatePackName(shortName: string)` — Progressive results. AddressNameValidationStatus. Permission stickers.read.

## stories.read

- `telegram.events.onStoryPosted([peerId: peerId?])` — Live updates. StoryPostedEvent. Permission stories.read.
- `telegram.stories.allUploadProgress()` — Live updates. [EnginePeer.Id: Float]. Permission stories.read.
- `telegram.stories.get(peerId: peerId, id: int32)` — One result. EngineStoryItem?. Permission stories.read.
- `telegram.stories.link(peerId: peerId, id: int32)` — One result. String?. Permission stories.read.
- `telegram.stories.peerActive(peerId: peerId)` — Live updates. PeerActiveStories. Permission stories.read.
- `telegram.stories.peerArchive(peerId: peerId)` — Live updates. PeerStoryListPage. Permission stories.read.
- `telegram.stories.peerPinned(peerId: peerId)` — Live updates. PeerStoryListPage. Permission stories.read.
- `telegram.stories.peerReady(id: peerId, minId: int32)` — Live updates. Bool. Permission stories.read.
- `telegram.stories.peerStats(peerId: peerId)` — Live updates. PeerStoryStats?. Permission stories.read.
- `telegram.stories.pendingId(peerId: peerId, stableId: int32)` — One local result. Int32?. Permission stories.read.
- `telegram.stories.pendingUploads()` — Live updates. [Int32: Float]. Permission stories.read.
- `telegram.stories.sendAsChannels()` — One result. [EnginePeer]. Permission stories.read.
- `telegram.stories.sendAsPeers(peerId: peerId)` — One result. [SendAsPeer]. Permission stories.read.
- `telegram.stories.subscriptions(isHidden: bool, [tempKeepNewlyArchived: bool])` — Live updates. EngineStorySubscriptions. Permission stories.read.
- `telegram.stories.uploadEvents()` — Live updates. (Int32, Int32). Permission stories.read.
- `telegram.stories.uploadProgress(stableId: int32)` — Live updates. Float. Permission stories.read.

## themes.read

- `telegram.themes.chatThemes([forceUpdate: bool], [onlyCached: bool])` — Progressive results. [TelegramTheme]. Permission themes.read.
- `telegram.themes.list([forceUpdate: bool])` — Progressive results. [TelegramTheme]. Permission themes.read.
- `telegram.themes.wallpapers([forceUpdate: bool])` — Progressive results. [TelegramWallpaper]. Permission themes.read.

## Confirmed writes

Use await from a user-triggered foreground action with the matching granted permission. Every proposal requires the user's approval in Telegram's app-owned write sheet. The app currently declines forwarding because it cannot verify the exact preview.

- `telegram.write.sendText` — Send Message (messages.write).
- `telegram.write.reply` — Send Reply (messages.write).
- `telegram.write.forward` — Forward Messages (messages.write).
- `telegram.write.react` — React to Message (messages.write).
- `telegram.write.markRead` — Mark Chat as Read (messages.markRead or messages.write).
- `telegram.write.saveDraft` — Save Draft (drafts.write or messages.write).
- `telegram.write.pin` — Pin Message (messages.write).
- `telegram.write.unpin` — Unpin Message (messages.write).
- `telegram.write.addToFolder` — Add Chat to Folder (chats.write).
- `telegram.write.mute` — Mute Chat (chats.mute or chats.mute.scheduled or chats.write).
- `telegram.write.unmute` — Unmute Chat (chats.mute or chats.mute.scheduled or chats.write).
- `telegram.write.scheduleMessage` — Schedule Message (messages.write).
- `telegram.write.createPoll` — Create Poll (messages.write).
- `telegram.write.undo` — Undo Previous Action (grant used for the original write).
- `telegram.write.editMessage` — Edit Message (messages.write).
- `telegram.write.deleteMessages` — Delete Messages (messages.write).
- `telegram.write.closePoll` — Stop Poll (messages.write).
- `telegram.write.unpinAllMessages` — Unpin All Messages (messages.write).
- `telegram.write.markTopicRead` — Mark Topic as Read (messages.markRead or messages.write).
- `telegram.write.archiveChat` — Archive Chat (chats.write).
- `telegram.write.unarchiveChat` — Unarchive Chat (chats.write).
- `telegram.write.pinChat` — Pin Chat (chats.write).
- `telegram.write.unpinChat` — Unpin Chat (chats.write).
- `telegram.write.markChatUnread` — Mark Chat as Unread (chats.write).
- `telegram.write.removeFromFolder` — Remove Chat from Folder (chats.write).
- `telegram.write.setChatTitle` — Rename Chat (chats.write).
- `telegram.write.setChatDescription` — Change Chat Description (chats.write).
- `telegram.write.createTopic` — Create Topic (chats.write).
- `telegram.write.closeTopic` — Close Topic (chats.write).
- `telegram.write.reopenTopic` — Reopen Topic (chats.write).
- `telegram.write.addContact` — Add Contact (contacts.write).

Payments, wallets, phone numbers and secret chats are unavailable to add-ons.


# Loom libraries (generated from the host's libraries)

Use a library with `import <name>` at the top of the file, then call `name.function(…)`: pure functions in expressions, actions in action blocks.

Access: `public` works in every document, including untrusted ones such as third-party widgets; `user` needs a user or app document; `app` only screens the host ships at app trust. A document whose trust is lower than a function's access does not compile, does not load, and the call does nothing at run time. `sensitive` after the access marks a function that signs in or out, changes sign-in protection, ends sessions, deletes the account, reveals secrets or moves money: a user's change to a screen can't call it, even when the screen runs at app trust.

## audio

Game sound (LoomAudio): one-shot effects, loops, music with crossfades, volumes and 2D/3D positional sound, public. Names are sounds of the plugin package's assets/ ("jump.wav" or "jump"), sounds the host registered, or built-in ones ("builtin:coin"). Keys name loops started with audio.start; ids are elements' .id(...) values. They do nothing when the host doesn't link LoomAudio.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `audio.play(name, volume?, pan?, pitch?)` | action | public | Plays a sound once: volume 0…1 (default 1), pan -1 (left)…1 (right), pitch 0.25…4 (playback rate, default 1). A sound already playing as many times as its voice limit stops its oldest copy. |
| `audio.playAt(name, position, volume?, pitch?)` | action | public | Plays a sound once at a point: [x, y] in points of the view for 2D (panned and attenuated from the listener), [x, y, z] in world units in a Scene3D. |
| `audio.playOn(id, name, volume?, pitch?)` | action | public | Plays a sound once at the element or 3D node with that id, following it while it plays. |
| `audio.start(key, name, volume?, pitch?, id?)` | action | public | Starts a looping sound under key (replacing a loop with the same key); with id it follows that element or 3D node. |
| `audio.stop(key, fade?)` | action | public | Stops the loop with that key, or every voice of the sound with that name, fading out over fade seconds (default 0.05). |
| `audio.set(key, volume, pitch?)` | action | public | Changes the volume and pitch of the loop with that key. |
| `audio.music(name, fade?, volume?, loop?)` | action | public | Plays music, crossfading from the current track over fade seconds (default 1). Loops unless loop is false. The same track keeps playing. |
| `audio.stopMusic(fade?)` | action | public | Fades the music out over fade seconds (default 1). |
| `audio.volume(bus, value)` | action | public | Sets the volume 0…1 of the "master", "music" or "effects" bus of this view. |
| `audio.pause()` | action | public | Pauses every sound and the music of this view where they are. |
| `audio.resume()` | action | public | Resumes what audio.pause() paused. |
| `audio.stopAll()` | action | public | Stops every sound of this view (not the music). |
| `audio.preload(names)` | action | public | Decodes and prepares sounds now so their first play starts without delay. |
| `audio.duration(name)` | value | public | In an action: the sound's length in seconds, or nil when it isn't available. |
| `audio.playing(key)` | value | public | In an action: whether the loop with that key, or any voice of the sound with that name, is playing. |
| `audio.voices()` | value | public | In an action: the number of voices this view is playing. |

## bot

Calls to the plugin's own Telegram Serverless bot.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `bot.call(name, input?)` | async | user | Call endpoint name of the bot declared in the manifest with an input record; Telegram signs the request for the current user and the result is the endpoint's result. A failure is {type, message, parameters} with type ENDPOINT_ERROR, UNAUTHORIZED, NETWORK, DENIED, LIMIT or INVALID. Foreground entries only, 4 calls at a time and 20 per 10 seconds, input up to 64 KiB, response up to 512 KiB, 15 seconds. |

## format

Formatting numbers, sizes, durations and the names of languages, regions and scripts. Pure and available to every document.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `format.bytes(count)` | value | public | A byte count as B, KB, MB, GB or TB with one decimal: format.bytes(1536) is "1.5 KB". |
| `format.duration(seconds)` | value | public | Seconds as m:ss or h:mm:ss: format.duration(65) is "1:05". |
| `format.number(value)` | value | public | An integer grouped the way the current locale writes it: format.number(1234567) is "1,234,567" in English. |
| `format.percent(fraction, digits?)` | value | public | A 0…1 fraction as a percentage: format.percent(0.256) is "26%", format.percent(0.256, 1) is "25.6%". |
| `format.dateTime(seconds)` | value | public | A timestamp (seconds since 1970) as a relative medium date and a short time in the system locale and time zone, as legacy DateFormatter rows show it: "Today at 3:00 PM", "Mar 5, 2027 at 9:30 AM" in English. nil for a missing timestamp. |
| `format.time(seconds)` | value | public | A timestamp (seconds since 1970) as a short time in the system locale and time zone: "3:00 PM" in English. nil for a missing timestamp. |
| `format.currency(amount, currency, trimZeros?)` | value | public | An amount in the currency's minor units (cents for USD) written with the currency's symbol, separators and number of digits: format.currency(1999, "USD") is "$19.99", format.currency(123456, "EUR") is "1 234,56 €", format.currency(1500, "JPY") is "¥1,500". trimZeros true drops trailing zero decimals and a separator left without digits, as an approximate figure reads: format.currency(1200, "USD", true) is "$12", format.currency(1230, "USD", true) is "$12.3". Unknown currencies are written as USD. |
| `format.languageName(code, locale?)` | value | public | The name of a language code in a locale's language, as the system writes it: format.languageName("de", "en") is "German", format.languageName("de", "fr") is "allemand". locale is a language or locale identifier, the system locale when omitted. nil when the system has no name for the code. |
| `format.regionName(code, locale?)` | value | public | The name of a region code (two letters or three digits, as written in a locale identifier) in a locale's language: format.regionName("US", "en") is "United States". locale is the system locale when omitted. nil when the system has no name for the code. |
| `format.scriptName(code, locale?)` | value | public | The name of a four-letter script code (title case, as written in a locale identifier) in a locale's language: format.scriptName("Cyrl", "en") is "Cyrillic". locale is the system locale when omitted. nil when the system has no name for the code. |
| `format.double(value)` | value | public | A number as Swift's String(describing: Double) writes it: the shortest text that reads back to the same double, "3.0" for a whole number, "0.30000000000000004" for 0.1 * 3, an exponent such as "1e+16" from 1e16 and "5e-05" below 1e-4. For matching legacy text built with "\(value)". nil for a non-finite value. |

## g3d

Read-only Scene3D queries for plugins.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `g3d.path(grid, from, to, radius?)` | value | public | In an action: a walking route over the NavGrid with that .id from [x, z] to [x, z] for an agent of radius world units (default 0, at most 4 cells), as smoothed [x, z] waypoints starting at from. It keeps radius away from blocked: shapes; when the target is blocked or cut off it ends at the nearest point it can reach. nil when nothing near from is free or the scene's path budget is spent. |
| `g3d.reachable(grid, from, to, radius?)` | value | public | In an action: whether an agent of radius can walk on the NavGrid from [x, z] to a free [x, z]; nil when the grid is missing or the scene's path budget is spent. |
| `g3d.nearestFree(grid, point, radius?)` | value | public | In an action: the point [x, z] itself when an agent of radius fits there on the NavGrid, otherwise the centre of the nearest cell where it fits, or nil. |
| `g3d.time()` | value | public | In an action: the scene clock in seconds, rounded to 0.1 ms. It advances only while the scene runs, so it stops while the scene is paused, over its frame budget or hidden; it is not wall time. |

## haptic

Force Touch trackpad feedback (NSHapticFeedbackManager), public, no grant. A tap is felt only while a finger rests on a Force Touch trackpad; elsewhere (a mouse, a Mac without one) it does nothing. Nothing plays while the view is hidden, occluded or minimised or the app is in the background. Untrusted and user documents (add-ons) feel it only as the result of a user action: within 2 s of a click, key or command the view handled, at most 4 calls per action and 8 taps a second; app documents have no action rule and 30 taps a second.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `haptic.tap(kind?, timing?)` | action | public | Plays one tap: kind "generic" (the default), "alignment" (a snap into place) or "levelChange" (a step to a new level, the strongest). timing "now" (the default) or "drawCompleted", which waits for the window's next display pass so the tap lands with the frame that shows the change. |
| `haptic.pattern(steps)` | action | public | Plays a short rhythm: each string is a tap of that kind, each number a pause in milliseconds before the next tap (taps are at least 20 ms apart). At most 8 taps within 1 s for untrusted and user documents (16 within 2 s for app documents); later steps are dropped. A new pattern replaces the one still playing, and a tap is skipped when the view is hidden by then. |

## motion

The system's motion preferences (a source) and analytic spring curves for sampling keyframes (pure). Public.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `motion.springRemaining(t, omega, damping)` | value | public | The part of the way a spring released at rest still has to go after t seconds: 1 at t = 0, settling to 0. omega is the natural frequency (radians per second, sqrt(stiffness / mass)) and damping the damping ratio (below 1 it overshoots, 1 is critical). A value at time t is to + (from - to) * motion.springRemaining(t, omega, damping). |
| `motion.springImpulse(t, omega, damping)` | value | public | The displacement of an underdamped spring (damping below 1) struck at rest, scaled so its first peak is 1: 0 at t = 0, rising to 1 and ringing back to 0. A bounce of depth d is 1 - d * motion.springImpulse(t, omega, damping). 0 when damping is 1 or more. |
| `motion.springSettle(distance, tolerance, omega, damping, rate?, limit?)` | value | public | Seconds until a spring over distance stays within tolerance of its target: scanning back from limit (default 2 s) in steps of 1 / rate (default 120), the first sample whose remaining distance exceeds tolerance, plus one step, at most limit. 0 when it never exceeds tolerance. |
| `motion.springSamples(from, to, omega, damping, count, duration)` | value | public | count values of a spring from from to to at evenly spaced times 0 … duration, the last exactly to (count 2…512): keyframes for a spring sampled on a fixed clock, .keyframes(x: motion.springSamples(0, 300, 21, 0.84, n, d), duration: d). |
| `motion.ease(t, curve)` | value | public | The part of the way a timing curve has gone at t (0…1, clamped): a named curve (linear, easeIn, easeOut, easeInOut, default) or cubicBezier(x1, y1, x2, y2), as Core Animation plays it. Samples an eased track on the same clock as a spring: from + (to - from) * motion.ease(t / d, "easeInOut"). |
| `motion.reduced()` | source | public | True while System Settings > Accessibility > Display > Reduce motion is on, updated when it changes: state reduce = false from motion.reduced(). Branch on it where legacy checks accessibilityDisplayShouldReduceMotion (a fade instead of a push or a spring). |

## network

HTTPS requests to approved domains.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `network.get(url)` | async | user | Read a bounded UTF-8 response from an approved domain listed in the plugin manifest. |

## p2d

Physics for views inside a Physics { } container (Loom2D). Actions, public. Element ids are the bodies' .id(...) values; velocities are in points per second. They do nothing when the host doesn't link Loom2D or no body has the id.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `p2d.push(id, dx, dy)` | action | public | Adds (dx, dy) points per second to the body's velocity and wakes it: p2d.push("card1", 0, -900). |
| `p2d.velocity(id, vx, vy)` | action | public | Sets the body's velocity in points per second. |
| `p2d.glide(id, x, y, seconds)` | action | public | Drive a kinematic body to a point on the visible physics clock, then send on arrive(id). A glide replaces any previous glide on the same body. |
| `p2d.spin(id, degreesPerSecond)` | action | public | Adds angular velocity to the body. |
| `p2d.place(id, x, y, angle?)` | action | public | Moves the body's centre to (x, y) in the container (and its angle in degrees), keeping its velocity. |
| `p2d.toss(id)` | action | public | Throws the body up with a random sideways velocity and spin (deterministic per world). |
| `p2d.shake(strength?)` | action | public | Kicks every dynamic body with a random impulse (strength in points per second, default 600). |
| `p2d.gravity(x, y)` | action | public | Sets the world's gravity in points per second squared and wakes every body. |
| `p2d.wake()` | action | public | Wakes every body. |
| `p2d.reset()` | action | public | Puts every body back at its laid-out frame with no velocity. |
| `p2d.burst(x, y, count?, power?, colors?, physics?)` | action | public | Throws confetti up from (x, y) in the container: count pieces (default 80) at up to power points per second (default 900), in up to 8 colors (theme tokens or hex; default a bright confetti palette). Drawn by one instanced Metal layer over the container, gone when they land and fade. With several Physics containers, physics is the .id of the one to burst in (default the first on screen). |
| `p2d.confetti(count?, physics?)` | action | public | Rains confetti from the top edge of the container (count pieces, default 150). With several Physics containers, physics is the .id of the one to rain in (default the first on screen). |
| `p2d.steer(id, x, y, speed, acceleration?)` | action | public | Walks a dynamic or kinematic body to (x, y) in the container on the physics clock: it accelerates at up to acceleration points per second squared (default 4 × speed) to at most speed points per second, slows down near the point, stops there and sends on arrive(id); it keeps colliding on the way. y nil steers only x (a side view with gravity). A new steer replaces the old one; speed 0 stops. A Sprite on the body plays its walk clip while it moves and idle when it stops, and faces the way it goes. The document does nothing per frame. |
| `p2d.motor(id, speed)` | action | public | Sets the motor speed of the body's revolute, wheel (degrees per second) or prismatic (points per second) joints: p2d.motor("lift", -80). |
| `p2d.position(id, everyMs?)` | source | public | The body's centre [x, y] in container points, read back into state at most every everyMs (default 100, 0 = every frame) and once more when the world settles: state ball = [0, 0] from p2d.position("ball"). Only a value that changed updates the slot. |
| `p2d.angle(id, everyMs?)` | source | public | The body's angle in degrees, read back like p2d.position: state tilt = 0 from p2d.angle("plank", 50). |
| `p2d.positions(everyMs?)` | source | public | Every body with an .id as a record id: [x, y, angle], read back like p2d.position (default every 250 ms): state where = [:] from p2d.positions(). |
| `p2d.regionQuery(x1, y1, x2, y2)` | value | public | Returns up to 64 named bodies overlapping the axis-aligned rectangle in container points. |
| `p2d.pointQuery(x, y)` | value | public | In an action: the id of the body under (x, y) in container points, or nil: let hit = p2d.pointQuery(x, y). |
| `p2d.raycast(x1, y1, x2, y2, layers?)` | value | public | In an action: the first body hit by the segment from (x1, y1) to (x2, y2) in container points as ["id": id, "x": x, "y": y, "nx": nx, "ny": ny], or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers. |
| `p2d.shapeCast(radius, x1, y1, x2, y2, layers?)` | value | public | In an action: sweeps a circle of radius points from (x1, y1) to (x2, y2) and returns the first rigid body it touches as ["id": id, "x": x, "y": y, "fraction": f] (the circle's centre at contact, f from 0 to 1 along the sweep), or nil. layers (a list of Physics(layers:) names or a category bitmask) limits the hits to bodies in those layers. |
| `p2d.force(id, fx, fy, x?, y?)` | action | public | Applies a force (kg·points/s²) for the next physics step at the body's centre or at the container point (x, y). Call it from on fixedTick. |
| `p2d.torque(id, torque)` | action | public | Applies a torque (kg·points²/s²) for the next physics step. |
| `p2d.boxCast(width, height, x1, y1, x2, y2, layers?, ignore?, oneWay?)` | value | public | In an action: sweeps an axis-aligned box width × height points with its centre from (x1, y1) to (x2, y2) and returns the first solid shape it touches as ["id":, "x":, "y": (the box centre at contact), "fraction": 0…1 along the sweep, "nx":, "ny": (the contact normal out of the obstacle), "vx":, "vy": (the obstacle's velocity, for moving platforms), "oneWay":], or nil. layers limits the obstacles, ignore skips one body (the mover itself), and oneWay: true also stops on one-way platforms when the box moves down onto them. The building block for kinematic character controllers written in Loom. |
| `p2d.keys()` | value | public | In an action: the names of the keys held down now, sorted ("left", "right", "up", "down", "space", letters), for polling input in on fixedTick. A click in the container focuses it for keys. |
| `p2d.body(id)` | value | public | In an action: the body's state at the last step as ["x": x, "y": y, "angle": degrees, "vx": vx, "vy": vy] (centre in container points, velocity in points per second), or nil: let hero = p2d.body("hero"). |
| `p2d.input(id, move, jump?, down?)` | action | public | Holds the input of a .body(.platformer) character until the next call: move -1…1, jump held (a press is buffered, a release cuts the jump short), down held (down with a jump drops through a one-way platform). It adds to the arrow keys when the character has keys: true. |
| `p2d.controller(id)` | value | public | In an action: a .body(.platformer) character as ["x", "y", "vx", "vy", "grounded", "state", "facing", "wall", "coyote"] (centre and velocity in container points; state is "idle", "run", "jump" or "fall"), or nil. |
| `p2d.play(id, clip, restart?)` | action | public | Switches a Sprite to a clip of its sprite sheet (restart: true replays it from the first frame). The Sprite's clip: argument takes over again when its value changes. |
| `p2d.cameraShake(amount?)` | action | public | Adds trauma 0…1 (default 0.5) to the Physics(camera:) shake; the offset grows with trauma squared and decays at the camera's shakeDecay per second. |
| `p2d.camera()` | value | public | In an action: the visible world rectangle of a Physics(camera:) container as ["x", "y", "w", "h"] in container points, or nil without a camera. |
| `p2d.time()` | value | public | In an action: the fixed-step game time in seconds (physics steps × step length, scaled by timeScale and stopped while paused). |
| `p2d.path(x1, y1, x2, y2, diagonal?)` | value | public | In an action: an A* path over the collision grid of the container's Tilemaps from (x1, y1) to (x2, y2) in container points, as a list of [x, y] tile centres (straightened where the line is clear), or nil when no path exists. diagonal (default true) allows corner-safe diagonal steps. |
| `p2d.tile(x, y, layer?)` | value | public | In an action: the tile id at a container point (the first colliding layer, or the named layer), 0 for empty. |
| `p2d.setTile(x, y, id, layer?)` | action | public | Changes the tile at a container point (0 clears it). The tile's chunk is redrawn and its colliders are merged again on the next step. |
| `p2d.objects(type?)` | value | public | In an action: the object layer entries of the container's Tilemaps (Tiled points and rectangles) as ["id", "name", "type", "x", "y", "w", "h", "props"] in container points, optionally only those of a type. |
| `p2d.jump(id, power?, spin?)` | action | public | Throws the body up with a random sideways velocity and spin; on a Text with .letters every letter jumps on its own spring and settles back into the static text: .onHover { if hovering { p2d.jump("msg") } }. power in points per second (default 520), spin in degrees per second (default 540). |

## plugin

App broker for the current plugin.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `plugin.request(permission)` | async | user | Ask the user for a declared permission. |
| `plugin.confirm(title, message, button?, destructive?)` | async | user | Ask the user to confirm an attributed plugin action. |
| `plugin.grants()` | source | user | Live list of permission grants currently allowed for this plugin. |
| `plugin.openPanel(entry, payload?)` | action | user | Open a declared floating or side panel, optionally passing a bounded payload. |
| `plugin.openPage(entry, payload?)` | action | user | Push a declared page into the main navigation in place of the chat area on a direct click or key activation, optionally passing a bounded payload. |
| `plugin.openModal(entry, payload?)` | action | user | Present a declared plugin window on a direct click or key activation. One plugin window can be open at a time. |
| `plugin.openChat(peerId, messageId?)` | async | user | Navigate the active Telegram window to a visible chat and optional message. |
| `plugin.openURL(url)` | async | user | Confirm opening a public HTTP or HTTPS URL or a Telegram link (tg:// or t.me). |
| `plugin.composeTo(peerId, focus?)` | action | user | On a direct click or key press in a page or tab, point Telegram's composer (a strip under the page, or the Composer the page places in its layout) at a visible chat, or hide it with "". Telegram draws the composer with the chat's avatar and title, sends only what the user types there and never shows the text to the plugin; focus true also gives the composer the keyboard, but only while a click or the user's Control+J is handled, never on Return or other keys. After each send the page's on composerSent(peerId) runs. |
| `plugin.setComposerText(text)` | action | user | Put a command into a placed Composer that has a commandPrefix (history recall, completion). Only text that starts with the prefix is accepted, never text starting with the prefix twice, and only while the field is empty or already holds a command; Return hands such text to on composerCommand(text), never to the chat. |
| `plugin.chromeInsets()` | source | user | Live insets an entry with "header": "plugin" keeps clear for Telegram's floating controls (Back or Close, panel buttons and the plugin badge): {top, leading, trailing, bottom, collapsed} in points from the view's top, leading and trailing edges (leading also clears the window's traffic lights). All zero under Telegram's own header. |
| `plugin.passKey()` | action | user | Inside on key or on fieldKey: leave this key press to the text field or the app instead of taking it. |
| `plugin.copyText(text)` | action | user | Copy up to 16 KiB of text on a direct foreground click or key activation. |
| `plugin.notify(text)` | action | user | Show a non-modal plugin notification. |
| `plugin.notify(text)` | async | user | Show a non-modal plugin notification and report whether it was delivered. |
| `plugin.scheduleNotification(id, at, title, body?)` | async | user | Propose a local reminder for confirmation (up to 32 per plugin). |
| `plugin.cancelNotification(id)` | action | user | Propose cancellation of a scheduled plugin notification. |
| `plugin.scheduledNotifications()` | source | user | Live list of host-scheduled local notifications for this plugin. |
| `plugin.currentChat()` | source | user | Live record of what the user has open in the main area: {peerId, screen} where screen is "chat" or "profile"; nil when nothing is open or the chat is hidden from add-ons. Needs chats.read or messages.read. |
| `plugin.authorizeMuteSchedule(peerIds, startMinute, endMinute)` | async | user | Save a quiet-hours policy for visible chats. Each mute or unmute needs its own confirmation. |
| `plugin.snapshot(viewId?, scale?)` | async | user | Render this plugin's own view (the whole view, or the element with .id(viewId)) with its Scene3D into an image that Telegram keeps for 5 minutes, and return an opaque handle for plugin.share. The plugin never gets the pixels. Native controls are left out, the long side is at most 2048 px, scale is 1 to 3 (the screen's by default), one a second, the 2 newest kept per plugin; nil when refused. |
| `plugin.share(content)` | async | user | Within 5 seconds of a click or key press in this view, open Telegram's share sheet with {image: a plugin.snapshot handle, text, url: an https link} prefilled and, with chats.read or messages.read, {peer: a peerId} selected when it is a visible chat that can take the message (an unusable peer is ignored). The user picks the chats, can edit the caption and sends it. True when the user sent it, false when cancelled or refused; the plugin never learns the chats. One sheet per user action, 10 seconds after a cancel before the next. |
| `plugin.pay(link)` | async | user | Within 5 seconds of a click or key press in this view, open Telegram's own Stars payment sheet for an invoice link that the manifest's bot created with createInvoiceLink in XTR (https://t.me/$slug, t.me/invoice/slug or tg://invoice?slug=). Telegram checks that the invoice belongs to that bot, is in Stars and isn't a subscription; the user sees the price and the bot and confirms or cancels in the sheet. Returns "paid", "cancelled" or "failed" (also for a refused call); the plugin never sees the balance or account details. The bot's successful_payment update is the only proof of payment: grant goods on the bot's server, not on this result. One sheet per user action and one at a time, 10 seconds after a cancel before the next. |
| `plugin.setBadge(peerId, label)` | action | user | Propose setting or clearing a short chatListBadge label. |
| `plugin.remember(key, value)` | action | user | Keep a small value for this plugin without asking the user, such as where the user dragged something: up to 8 keys of at most 512 bytes each, kept across launches; nil forgets the key. |
| `plugin.recall(key, fallback?)` | source | user | Live value kept with plugin.remember(key, value), or fallback until one is kept. |
| `plugin.overlay(name, payload?)` | action | user | Send a signal to this plugin's open overlays, which receive it in on overlay(name, payload); works from background handlers such as newMessage. At most 4 a second, payload up to 4 KiB. |

## socket

WebSockets (wss) to hosts the manifest declares as socket:<host>.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `socket.connect(name, url, format?)` | source | user | Keep a WebSocket named name open to a wss:// URL on a declared socket:<host> while this view is open, and reconnect after a drop with backoff (1, 2, 4 … 60 s). Live record {state: idle, connecting, open or closed; reason; code; attempt; retryIn; messages: the newest 32 (256 KiB); last; received}. Each message is {seq, at, kind: text, json, binary or invalid, text, value or base64}. format "json" parses text frames in Telegram's sandboxed parser (64 KiB, depth 24). An empty url keeps it disconnected. At most 2 sockets per plugin, 64 KiB and 60 messages a second incoming; foreground views only; no cookies, redirects or other ports than 443. |
| `socket.send(name, value)` | action | user | Send a string as a text frame, or any other value as JSON text, on the open socket name: up to 16 KiB, 30 messages and 128 KiB a second; anything else is dropped. |
| `socket.send(name, value)` | async | user | Send a string as a text frame, or any other value as JSON text, on the open socket name; true once the frame is handed to the network, false when it was refused (not open, over 16 KiB, over 30 messages or 128 KiB a second). |
| `socket.close(name)` | action | user | Close the socket name for good (code 1000); change its connect arguments to open it again. |

## store

The document's own key-value storage in the account database (docs/loom/engine/storage.md). The host gives each screen, widget or document one namespace; a document passes only keys and can't reach another namespace. Values are null, bools, numbers, strings, lists and records. Reads come from memory; writes are saved off the main thread. Without a namespace from the host every function returns nil and does nothing. A refused write runs `on storeError(reason, key)` with reason quota, keys, key, value, rate or account.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `store.get(key)` | value | public | The stored value of key, or nil. Not reactive: an expression using it is not re-evaluated when the key changes; follow a key with store.watch. |
| `store.keys(prefix?)` | value | public | The stored keys that start with prefix (every key without one), sorted. |
| `store.usage()` | value | public | ["bytes": Int, "keys": Int, "maxBytes": Int, "maxKeys": Int]: how much of the namespace's quota is used. |
| `store.set(key, value)` | action | public | Stores value under key (1-256 bytes of text). store.get and store.watch see it at once; it is saved shortly after. |
| `store.remove(key)` | action | public | Removes the stored value for key from the document's namespace. |
| `store.clear()` | action | public | Removes every key of the namespace. |
| `store.flush()` | async | public | Flushes pending writes for this namespace to disk and resolves to true once durable. Fails with "unavailable" if the namespace was revoked. |
| `store.watch(key, default?)` | source | public | Follows key: state count = 0 from store.watch("count", 0). Emits the stored value, or default while the key is missing (nothing at all without a default), and again after every change from any document of the namespace. A value already in memory arrives before the first render. |

## telegram

TelegramEngine reads, live event streams, power queries, and app-confirmed writes.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `telegram.analytics.messageStats(peerId, from?, to?, maxMessages?, topWordsLimit?)` | source | user | One result. MessageAnalytics. Permission messages.read. |
| `telegram.bots.attachMenu()` | source | user | One result. [AttachMenuBot]. Permission bots.read. |
| `telegram.bots.canSendMessages(botId)` | source | user | One result. Bool. Permission bots.read. |
| `telegram.bots.commands(id)` | source | user | Live updates. PeerCommands. Permission bots.read. |
| `telegram.bots.recentApps()` | source | user | Live updates. [EnginePeer.Id]. Permission bots.read. |
| `telegram.bots.recentInline()` | source | user | Live updates. [(EnginePeer, Double)]. Permission bots.read. |
| `telegram.bots.recommended(peerId)` | source | user | Live updates. RecommendedBots?. Permission bots.read. |
| `telegram.bots.recommendedAppIds()` | source | user | Live updates. [EnginePeer.Id]?. Permission bots.read. |
| `telegram.bots.usernameAvailability(username)` | source | user | One result. BotUsernameAvailability. Permission bots.read. |
| `telegram.calls.cachedDisplayPeers(peerId)` | source | user | One result. [FoundPeer]. Permission calls.read. |
| `telegram.calls.current(peerId)` | source | user | Live updates. EngineGroupCallDescription?. Permission calls.read. |
| `telegram.calls.history(scope?, count?, cursor?)` | source | user | Live updates. CallHistoryPage. Permission calls.read. |
| `telegram.calls.serverTime()` | source | user | One result. Int64. Permission calls.read. |
| `telegram.chats.administeredPublicChannels()` | source | user | One result. [TelegramAdminedPublicChannel]. Permission chats.read. |
| `telegram.chats.boostStatus(peerId)` | source | user | One result. ChannelBoostStatus?. Permission chats.read. |
| `telegram.chats.boostsAndPremium(peerId)` | source | user | Live updates. ChatBoostAndPremiumStatus. Permission chats.read. |
| `telegram.chats.canCreatePublicChannel(location?)` | source | user | One result. Bool. Permission chats.read. |
| `telegram.chats.communities()` | source | user | Live updates. [EnginePeer]. Permission chats.read. |
| `telegram.chats.communitiesState()` | source | user | Live updates. CommunitiesState. Permission chats.read. |
| `telegram.chats.discussionGroups()` | source | user | One result. [EnginePeer]. Permission chats.read. |
| `telegram.chats.filtered(filter?, folderId?, count?, cursor?)` | source | user | Live updates. ChatListPage. Permission chats.read. The chat list filtered to unread, muted, groups, channels, bots, contacts or a folder. |
| `telegram.chats.folderChats(folderId, count?, cursor?)` | source | user | Live updates. ChatListPage. Permission chats.read. |
| `telegram.chats.folderStatus()` | source | user | Live updates. (filters: [ChatListFilter], synchronized: Bool). Permission chats.read. |
| `telegram.chats.folderUpdates(folderId)` | source | user | Live updates. ChatFolderUpdates?. Permission chats.read. |
| `telegram.chats.folders()` | source | user | Live updates. [ChatListFilter]. Permission chats.read. |
| `telegram.chats.foldersSynced()` | source | user | Live updates. Bool. Permission chats.read. |
| `telegram.chats.inactiveChannels()` | source | user | One result. [InactiveChannel]. Permission chats.read. |
| `telegram.chats.isInCollapsedCommunity(peerId)` | source | user | Live updates. Bool. Permission chats.read. |
| `telegram.chats.lastMessages(peerId, count?)` | source | user | Live updates. [Message]. Permission messages.read. The latest messages of one chat, updated as they arrive or change. |
| `telegram.chats.leaveFolderSuggestions(folderId)` | source | user | One result. [EnginePeer.Id]. Permission chats.read. |
| `telegram.chats.list(folder?, count?, cursor?)` | source | user | Live updates. ChatListPage. Permission chats.read. The main or archived chat list with unread counts, by pages. |
| `telegram.chats.localChannelIds(count)` | source | user | Live updates. [EnginePeer.Id]. Permission chats.read. |
| `telegram.chats.members(peerId, filter?, query?, offset?, count?, cursor?)` | source | user | One result. MembersPage. Permission chats.read. |
| `telegram.chats.nextOwner(peerId)` | source | user | One result. EnginePeer?. Permission chats.read. |
| `telegram.chats.onlineCount(peerId)` | source | user | One result. Int32. Permission chats.read. |
| `telegram.chats.peerUnread(peerId)` | source | user | Live updates. PeerUnread. Permission chats.read. Unread count of one chat, with its marked-unread and mute state. |
| `telegram.chats.peers(folder?, count?)` | source | user | Live updates. ([EnginePeer], Bool). Permission chats.read. |
| `telegram.chats.pinnedIds(folder?)` | source | user | Live updates. [PeerId]. Permission chats.read. |
| `telegram.chats.pinnedTopics(id)` | source | user | Live updates. [Int64]. Permission chats.read. |
| `telegram.chats.recentPeers()` | source | user | Live updates. RecentPeers. Permission chats.read. |
| `telegram.chats.recentSearches()` | source | user | Live updates. [RecentlySearchedPeer]. Permission chats.read. |
| `telegram.chats.recommendedChannelIds(peerId)` | source | user | Live updates. [EnginePeer.Id]?. Permission chats.read. |
| `telegram.chats.recommendedChannels(peerId?)` | source | user | Live updates. RecommendedChannels?. Permission chats.read. |
| `telegram.chats.requiresPremium(id)` | source | user | Live updates. Bool. Permission chats.read. |
| `telegram.chats.searchForumTopics(peerId, query, iconEmojiId?)` | source | user | One result. [EngineChatList.Item]. Permission chats.read. |
| `telegram.chats.searchLocalPeers(query)` | source | user | One result. [EngineRenderedPeer]. Permission chats.read. |
| `telegram.chats.searchMembers(peerId, query)` | source | user | Progressive results. [EnginePeer]. Permission chats.read. |
| `telegram.chats.sendAsPeers(peerId)` | source | user | One result. [SendAsPeer]. Permission chats.read. |
| `telegram.chats.suggestions(peerId)` | source | user | Live updates. [PeerSpecificServerProvidedSuggestion]. Permission chats.read. |
| `telegram.chats.threads(peerId, isMonoforum?)` | source | user | Live updates. ([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool). Permission chats.read. |
| `telegram.chats.unreadPeerIds(folder?)` | source | user | Live updates. [EnginePeer.Id]. Permission chats.read. Ids of the chats with unread messages in a folder. |
| `telegram.chats.unreadSummary()` | source | user | Live updates. UnreadSummary. Permission chats.read. Unread count of messages and chats across the account, with and without muted chats. |
| `telegram.chats.usernameAssignment(peerId?)` | source | user | One result. ChannelAddressNameAssignmentAvailability. Permission chats.read. |
| `telegram.chats.watchFolders()` | source | user | Live updates. [ChatListFilter]. Permission chats.read. |
| `telegram.contacts.closeFriends()` | source | user | Live updates. [EnginePeer]. Permission contacts.read. |
| `telegram.contacts.list()` | source | user | Live updates. EngineContactList. Permission contacts.read. |
| `telegram.contacts.page(count?, cursor?, withPresence?)` | source | user | Live updates. ContactPage. Permission contacts.read. |
| `telegram.contacts.search(query)` | source | user | One result. ([EnginePeer], [EnginePeer.Id: EnginePeer.Presence]). Permission contacts.read. |
| `telegram.contacts.topIds()` | source | user | Live updates. [EnginePeer.Id]. Permission contacts.read. |
| `telegram.contacts.withPresence()` | source | user | Live updates. [ContactWithPresence]. Permission contacts.read. |
| `telegram.events.onCall(scope?)` | source | user | Live updates. CallEvent. Permission calls.read. |
| `telegram.events.onChatListChange(folder?)` | source | user | Live updates. ChatListChangeEvent. Permission chats.read. |
| `telegram.events.onDelete(peerId?)` | source | user | Live updates. DeleteEvent. Permission messages.read. |
| `telegram.events.onEdit(peerId?)` | source | user | Live updates. EditEvent. Permission messages.read. |
| `telegram.events.onNewMessage(filter?, peerId?, incomingOnly?, hasMedia?, query?, minLength?)` | source | user | Live updates. NewMessageEvent. Permission messages.read. |
| `telegram.events.onReaction(peerId?, messageId?)` | source | user | Live updates. ReactionEvent. Permission messages.read. |
| `telegram.events.onReadState(peerId?)` | source | user | Live updates. ReadStateEvent. Permission chats.read. |
| `telegram.events.onStoryPosted(peerId?)` | source | user | Live updates. StoryPostedEvent. Permission stories.read. |
| `telegram.events.onTyping(peerId?)` | source | user | Live updates. TypingEvent. Permission chats.read. |
| `telegram.feed.interests()` | source | user | One result. EngineInterestCategories?. Permission feed.read. |
| `telegram.feed.search(query, limit)` | source | user | One result. [EngineFeedEntry]?. Permission feed.read. |
| `telegram.gifts.cachedCollectible(slug)` | source | user | One result. StarGift.UniqueGift?. Permission gifts.read. |
| `telegram.gifts.catalog()` | source | user | Live updates. [StarGift]?. Permission gifts.read. |
| `telegram.gifts.collectible(slug)` | source | user | One result. StarGift.UniqueGift. Permission gifts.read. |
| `telegram.gifts.peer(peerId, filter?, sort?, count?)` | source | user | Live updates. ProfileGiftsPage. Permission gifts.read. |
| `telegram.gifts.peerCount(peerId)` | source | user | Live updates. Int?. Permission gifts.read. |
| `telegram.gifts.upgradeAttributes(giftId)` | source | user | One result. [StarGift.UniqueGift.Attribute]?. Permission gifts.read. |
| `telegram.localization.countries(langCode?, forceUpdate?)` | source | user | One result. [Country]. Permission localization.read. |
| `telegram.localization.deepLinkInfo(path)` | source | user | One result. DeepLinkInfo?. Permission localization.read. |
| `telegram.localization.preview(identifier)` | source | user | One result. LocalizationInfo. Permission localization.read. |
| `telegram.localization.suggestion(languageCode, extractKeys)` | source | user | One result. SuggestedLocalizationInfo. Permission localization.read. |
| `telegram.messages.activeLiveLocations()` | source | user | Live updates. [EngineMessage]. Permission messages.read. |
| `telegram.messages.around(peerId, messageId, count?)` | source | user | Live updates. MessageWindowPage. Permission messages.read. |
| `telegram.messages.author(id)` | source | user | One result. EnginePeer?. Permission messages.read. |
| `telegram.messages.byLink(link)` | source | user | One result. ResolvedMessage?. Permission messages.read. |
| `telegram.messages.context(peerId, messageId, before?, after?)` | source | user | Live updates. MessageContextWindow. Permission messages.read. |
| `telegram.messages.download(messageId)` | source | user | One result. EngineMessage?. Permission messages.read. |
| `telegram.messages.failedGroup(id)` | source | user | One result. [EngineMessage]. Permission messages.read. |
| `telegram.messages.findAtTime(peerId, threadId, timestamp)` | source | user | One result. MessageId?. Permission messages.read. |
| `telegram.messages.forDay(peerId, date, tzOffset?, count?, cursor?)` | source | user | Live updates. MessageDayPage. Permission messages.read. |
| `telegram.messages.get(id)` | source | user | One result. EngineMessage?. Permission messages.read. |
| `telegram.messages.group(messageId)` | source | user | Live updates. [EngineMessage]. Permission messages.read. |
| `telegram.messages.hasSavedPeers()` | source | user | Live updates. Bool. Permission messages.read. |
| `telegram.messages.history(peerId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. The message history of one chat, from the newest back, by pages. |
| `telegram.messages.inRange(peerId, from, to, count?, cursor?)` | source | user | Live updates. MessageRangePage. Permission messages.read. |
| `telegram.messages.link(peerId, messageId, isThread?)` | source | user | One result. String?. Permission messages.read. |
| `telegram.messages.linkPreviews(peerId, messageId?, count?, cursor?)` | source | user | Live updates. LinkPreviewPage. Permission messages.read. |
| `telegram.messages.load(messageIds)` | source | user | Progressive results. GetMessagesResult. Permission messages.read. |
| `telegram.messages.locallyDeleted(ids)` | source | user | One local result. [EngineMessage.Id]. Permission messages.read. |
| `telegram.messages.lookupCorrelationId(correlationId)` | source | user | One local result. EngineMessage.Id?. Permission messages.read. |
| `telegram.messages.media(peerId, filter?, count?, cursor?)` | source | user | Live updates. MediaMessagePage. Permission messages.read. |
| `telegram.messages.mediaCounts(peerId)` | source | user | Live updates. MediaCounts. Permission messages.read. |
| `telegram.messages.peerLiveLocations(peerId)` | source | user | Live updates. (EnginePeer?, [EngineMessage]). Permission messages.read. |
| `telegram.messages.pinned(peerId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. Pinned messages of one chat, by pages. |
| `telegram.messages.quickReplies(onlyRemote?)` | source | user | Live updates. ShortcutMessageList. Permission messages.read. |
| `telegram.messages.reactors(messageId, reaction?, count?, cursor?)` | source | user | One result. MessageReactorsPage. Permission messages.read. |
| `telegram.messages.readReceipts(messageId)` | source | user | One result. ReadReceipts. Permission messages.read. |
| `telegram.messages.readStats(id)` | source | user | One result. MessageReadStats?. Permission messages.read. |
| `telegram.messages.recent(count?)` | source | user | Live updates. [Message]. Permission messages.read. |
| `telegram.messages.recentHashtags()` | source | user | Live updates. [String]. Permission messages.read. |
| `telegram.messages.remotelyDeleted(ids)` | source | user | One local result. [EngineMessage.Id]. Permission messages.read. |
| `telegram.messages.resolveLink(slug)` | source | user | One result. TelegramResolvedMessageLink?. Permission messages.read. |
| `telegram.messages.savedPeerHead()` | source | user | Live updates. EnginePeer.Id?. Permission messages.read. |
| `telegram.messages.savedPeersCount()` | source | user | Live updates. Int?. Permission messages.read. |
| `telegram.messages.search(peerId, query, limit?)` | source | user | One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read. |
| `telegram.messages.searchCount(peerId, query)` | source | user | One result. Int?. Permission messages.read. |
| `telegram.messages.searchHashtag(hashtag, limit?)` | source | user | One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read. |
| `telegram.messages.styleExample(slug, num)` | source | user | One result. TelegramAIComposeToneExample?. Permission messages.read. |
| `telegram.messages.summarize(messageId, toLang?)` | source | user | One result. MessageSummaryResult. Permission messages.read. |
| `telegram.messages.summary(messageId)` | source | user | Live updates. MessageSummary?. Permission messages.read. |
| `telegram.messages.thread(peerId, threadId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. |
| `telegram.messages.threadInfo(peerId, threadId)` | source | user | Live updates. MessageHistoryThreadData?. Permission messages.read. |
| `telegram.messages.threadTree(peerId, rootMessageId, maxDepth?, maxNodes?)` | source | user | Live updates. ThreadTree. Permission messages.read. |
| `telegram.messages.top(peerId)` | source | user | Live updates. EngineMessage?. Permission messages.read. |
| `telegram.messages.transcriptionLanguages(peerId?)` | source | user | One result. [String]. Permission messages.read. |
| `telegram.messages.translate(messageId, toLang, tone?)` | source | user | One result. MessageTranslation. Permission messages.read. |
| `telegram.messages.translationAvailability(peerId?)` | source | user | Live updates. TranslationAvailability. Permission messages.read. |
| `telegram.messages.unread(count?, cursor?, folder?, folderId?, includeMuted?)` | source | user | Live updates. MessagePage. Permission messages.read. Unread incoming messages of all chats, newest first, by pages. |
| `telegram.messages.unseenCounters(peerId)` | source | user | Live updates. UnseenCounters. Permission messages.read. Counts of the unseen mentions, reactions and poll votes in one chat. |
| `telegram.messages.unseenMentions(peerId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. Unread mentions of you in one chat, newest first, by pages. |
| `telegram.messages.unseenReactions(peerId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. Messages of one chat with reactions you have not seen, by pages. |
| `telegram.messages.unseenReplies(peerId, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. |
| `telegram.messages.watch(id)` | source | user | Live updates. EngineMessage?. Permission messages.read. |
| `telegram.messages.window(peerId, anchorId?, count?, cursor?, direction?)` | source | user | Live updates. PaginationWindowPage. Permission messages.read. |
| `telegram.profile.collectibleUsername(username)` | source | user | One result. CollectibleUsernameInfo?. Permission profile.read. |
| `telegram.profile.commonChats(peerId, count?)` | source | user | Live updates. CommonChatsPage. Permission profile.read. |
| `telegram.profile.dismissedSuggestions()` | source | user | Live updates. [String]. Permission profile.read. |
| `telegram.profile.findChannel(channelId)` | source | user | One result. EnginePeer?. Permission profile.read. |
| `telegram.profile.info(peerId)` | source | user | Live updates. PeerInfo?. Permission profile.read. |
| `telegram.profile.notificationSounds()` | source | user | Live updates. NotificationSoundList?. Permission profile.read. |
| `telegram.profile.peer(id)` | source | user | Live updates. EnginePeer?. Permission profile.read. |
| `telegram.profile.photos(peerId)` | source | user | One result. [TelegramPeerPhoto]. Permission profile.read. |
| `telegram.profile.presence(peerId)` | source | user | Live updates. Presence?. Permission profile.read. |
| `telegram.profile.resolveUsername(name, ageLimit?)` | source | user | Progressive results. ResolvePeerResult. Permission profile.read. |
| `telegram.profile.savedMusicIds()` | source | user | Live updates. Set<Int64>?. Permission profile.read. |
| `telegram.profile.searchRemotePeers(query)` | source | user | One result. ([FoundPeer], [FoundPeer]). Permission profile.read. |
| `telegram.profile.self()` | source | user | Live updates. EnginePeer?. Permission profile.read. |
| `telegram.profile.similarity(peerId, count?)` | source | user | One result. PeerSimilarity. Permission profile.read. |
| `telegram.profile.supportId()` | source | user | One result. PeerId?. Permission profile.read. |
| `telegram.profile.timeZones()` | source | user | Live updates. TimeZoneList?. Permission profile.read. |
| `telegram.profile.usernameAvailability(name)` | source | user | One result. AddressNameAvailability. Permission profile.read. |
| `telegram.profile.usernames(peerId)` | source | user | Live updates. PeerUsernames. Permission profile.read. |
| `telegram.profile.validateUsername(name)` | source | user | Progressive results. AddressNameValidationStatus. Permission profile.read. |
| `telegram.reactions.available()` | source | user | Live updates. AvailableReactions?. Permission reactions.read. |
| `telegram.reactions.messageEffects()` | source | user | Live updates. AvailableMessageEffects?. Permission reactions.read. |
| `telegram.reactions.sendAsChannels(useLocalCache)` | source | user | One result. [EnginePeer]. Permission reactions.read. |
| `telegram.savedMessages.messages(tag?, count?, cursor?)` | source | user | Live updates. MessagePage. Permission messages.read. |
| `telegram.savedMessages.tagCounts()` | source | user | Live updates. [SavedTagCount]. Permission messages.read. |
| `telegram.savedMessages.tags()` | source | user | Live updates. ([SavedMessageTags.Tag], [Int64: TelegramMediaFile]). Permission messages.read. |
| `telegram.search.chats(query, scope?)` | source | user | One result. [EngineRenderedPeer]. Permission chats.read. Finds chats by name. |
| `telegram.search.count(query, filter?, peerId?, fromPeerId?, minDate?, maxDate?, scope?, folderId?)` | source | user | One result. Int?. Permission messages.read. |
| `telegram.search.gifs(query, cursor?)` | source | user | One result. GifSearchPage. Permission stickers.read. |
| `telegram.search.hashtag(hashtag, peerId?, count?, cursor?)` | source | user | One result. SearchMessagesPage. Permission messages.read. |
| `telegram.search.messages(query, filter?, peerId?, count?, cursor?, fromPeerId?, minDate?, maxDate?, scope?, folderId?)` | source | user | One result. SearchMessagesPage. Permission messages.read. Searches messages in one chat or everywhere by text, media, sender and date. |
| `telegram.search.ranked(query, peerIds?, filter?, minDate?, maxDate?, count?, cursor?)` | source | user | One result. RankedSearchPage. Permission messages.read. |
| `telegram.stars.balance()` | source | user | Live updates. StarsBalance. Permission stars.read. |
| `telegram.stars.transactions(direction?, cursor?, count?)` | source | user | One result. StarsTransactionsPage. Permission stars.read. |
| `telegram.stats.canView(peerId)` | source | user | Live updates. StatsEligibility. Permission stats.read. |
| `telegram.stats.channel(peerId)` | source | user | Live updates. ChannelStats?. Permission stats.read. |
| `telegram.stats.group(peerId)` | source | user | Live updates. GroupStats?. Permission stats.read. |
| `telegram.stats.message(messageId)` | source | user | Live updates. MessageStats?. Permission stats.read. |
| `telegram.stickers.archivedPacks(namespace?)` | source | user | One result. [ArchivedStickerPackItem]. Permission stickers.read. |
| `telegram.stickers.cachedPack(reference, forceRemote)` | source | user | Progressive results. CachedStickerPackResult. Permission stickers.read. |
| `telegram.stickers.emojiCategories(kind?)` | source | user | Live updates. EmojiSearchCategories?. Permission stickers.read. |
| `telegram.stickers.featuredPacks()` | source | user | Live updates. [FeaturedStickerPack]. Permission stickers.read. |
| `telegram.stickers.greeting()` | source | user | One result. FoundStickerItem?. Permission stickers.read. |
| `telegram.stickers.inlineFiles(fileIds)` | source | user | One result. [Int64: TelegramMediaFile]. Permission stickers.read. |
| `telegram.stickers.installedItems(namespace)` | source | user | Live updates. [EngineRawItemCollectionItem]. Permission stickers.read. |
| `telegram.stickers.isGifSaved(id)` | source | user | Live updates. Bool. Permission stickers.read. |
| `telegram.stickers.isSaved(id)` | source | user | Live updates. Bool. Permission stickers.read. |
| `telegram.stickers.loadPack(reference, forceActualized, ignoreCache?)` | source | user | Progressive results. LoadedStickerPack. Permission stickers.read. |
| `telegram.stickers.localInlineFiles(fileIds)` | source | user | One result. [Int64: TelegramMediaFile]. Permission stickers.read. |
| `telegram.stickers.myPacks()` | source | user | One result. [(StickerPackCollectionInfo, StickerPackItem?)]. Permission stickers.read. |
| `telegram.stickers.packs(namespace?)` | source | user | Live updates. [EngineRawItemCollectionInfoEntry]. Permission stickers.read. |
| `telegram.stickers.peerEmojiPack(peerId)` | source | user | Live updates. PeerSpecificStickerPackData. Permission stickers.read. |
| `telegram.stickers.peerPack(peerId)` | source | user | Live updates. PeerSpecificStickerPackData. Permission stickers.read. |
| `telegram.stickers.recent()` | source | user | Live updates. [Media]. Permission stickers.read. |
| `telegram.stickers.saved()` | source | user | Live updates. [Media]. Permission stickers.read. |
| `telegram.stickers.savedGifs()` | source | user | Live updates. [Media]. Permission stickers.read. |
| `telegram.stickers.search(query, emoticon, inputLanguageCode?, scope?)` | source | user | Progressive results. (items: [FoundStickerItem], isFinalResult: Bool). Permission stickers.read. |
| `telegram.stickers.searchEmoji(query, emoticon, inputLanguageCode?)` | source | user | Progressive results. (items: [TelegramMediaFile], isFinalResult: Bool). Permission stickers.read. |
| `telegram.stickers.searchEmojiKeywords(inputLanguageCode, query, completeMatch)` | source | user | One result. [EmojiKeywordItem]. Permission stickers.read. |
| `telegram.stickers.searchEmojiPacks(query)` | source | user | Live updates. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.searchPacks(query)` | source | user | Live updates. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.searchRemoteEmojiPacks(query)` | source | user | One result. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.searchRemotePacks(query)` | source | user | One result. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.suggestPackName(title)` | source | user | One result. String?. Permission stickers.read. |
| `telegram.stickers.validatePackName(shortName)` | source | user | Progressive results. AddressNameValidationStatus. Permission stickers.read. |
| `telegram.stories.allUploadProgress()` | source | user | Live updates. [EnginePeer.Id: Float]. Permission stories.read. |
| `telegram.stories.get(peerId, id)` | source | user | One result. EngineStoryItem?. Permission stories.read. |
| `telegram.stories.link(peerId, id)` | source | user | One result. String?. Permission stories.read. |
| `telegram.stories.peerActive(peerId)` | source | user | Live updates. PeerActiveStories. Permission stories.read. |
| `telegram.stories.peerArchive(peerId)` | source | user | Live updates. PeerStoryListPage. Permission stories.read. |
| `telegram.stories.peerPinned(peerId)` | source | user | Live updates. PeerStoryListPage. Permission stories.read. |
| `telegram.stories.peerReady(id, minId)` | source | user | Live updates. Bool. Permission stories.read. |
| `telegram.stories.peerStats(peerId)` | source | user | Live updates. PeerStoryStats?. Permission stories.read. |
| `telegram.stories.pendingId(peerId, stableId)` | source | user | One local result. Int32?. Permission stories.read. |
| `telegram.stories.pendingUploads()` | source | user | Live updates. [Int32: Float]. Permission stories.read. |
| `telegram.stories.sendAsChannels()` | source | user | One result. [EnginePeer]. Permission stories.read. |
| `telegram.stories.sendAsPeers(peerId)` | source | user | One result. [SendAsPeer]. Permission stories.read. |
| `telegram.stories.subscriptions(isHidden, tempKeepNewlyArchived?)` | source | user | Live updates. EngineStorySubscriptions. Permission stories.read. |
| `telegram.stories.uploadEvents()` | source | user | Live updates. (Int32, Int32). Permission stories.read. |
| `telegram.stories.uploadProgress(stableId)` | source | user | Live updates. Float. Permission stories.read. |
| `telegram.themes.chatThemes(forceUpdate?, onlyCached?)` | source | user | Progressive results. [TelegramTheme]. Permission themes.read. |
| `telegram.themes.list(forceUpdate?)` | source | user | Progressive results. [TelegramTheme]. Permission themes.read. |
| `telegram.themes.wallpapers(forceUpdate?)` | source | user | Progressive results. [TelegramWallpaper]. Permission themes.read. |
| `telegram.analytics.messageStats(peerId, from?, to?, maxMessages?, topWordsLimit?)` | async | user | One result. MessageAnalytics. Permission messages.read. |
| `telegram.bots.attachMenu()` | async | user | One result. [AttachMenuBot]. Permission bots.read. |
| `telegram.bots.canSendMessages(botId)` | async | user | One result. Bool. Permission bots.read. |
| `telegram.bots.usernameAvailability(username)` | async | user | One result. BotUsernameAvailability. Permission bots.read. |
| `telegram.calls.cachedDisplayPeers(peerId)` | async | user | One result. [FoundPeer]. Permission calls.read. |
| `telegram.calls.serverTime()` | async | user | One result. Int64. Permission calls.read. |
| `telegram.chats.administeredPublicChannels()` | async | user | One result. [TelegramAdminedPublicChannel]. Permission chats.read. |
| `telegram.chats.boostStatus(peerId)` | async | user | One result. ChannelBoostStatus?. Permission chats.read. |
| `telegram.chats.canCreatePublicChannel(location?)` | async | user | One result. Bool. Permission chats.read. |
| `telegram.chats.discussionGroups()` | async | user | One result. [EnginePeer]. Permission chats.read. |
| `telegram.chats.inactiveChannels()` | async | user | One result. [InactiveChannel]. Permission chats.read. |
| `telegram.chats.leaveFolderSuggestions(folderId)` | async | user | One result. [EnginePeer.Id]. Permission chats.read. |
| `telegram.chats.members(peerId, filter?, query?, offset?, count?, cursor?)` | async | user | One result. MembersPage. Permission chats.read. |
| `telegram.chats.nextOwner(peerId)` | async | user | One result. EnginePeer?. Permission chats.read. |
| `telegram.chats.onlineCount(peerId)` | async | user | One result. Int32. Permission chats.read. |
| `telegram.chats.searchForumTopics(peerId, query, iconEmojiId?)` | async | user | One result. [EngineChatList.Item]. Permission chats.read. |
| `telegram.chats.searchLocalPeers(query)` | async | user | One result. [EngineRenderedPeer]. Permission chats.read. |
| `telegram.chats.searchMembers(peerId, query)` | async | user | Progressive results. [EnginePeer]. Permission chats.read. |
| `telegram.chats.sendAsPeers(peerId)` | async | user | One result. [SendAsPeer]. Permission chats.read. |
| `telegram.chats.usernameAssignment(peerId?)` | async | user | One result. ChannelAddressNameAssignmentAvailability. Permission chats.read. |
| `telegram.contacts.search(query)` | async | user | One result. ([EnginePeer], [EnginePeer.Id: EnginePeer.Presence]). Permission contacts.read. |
| `telegram.feed.interests()` | async | user | One result. EngineInterestCategories?. Permission feed.read. |
| `telegram.feed.search(query, limit)` | async | user | One result. [EngineFeedEntry]?. Permission feed.read. |
| `telegram.gifts.cachedCollectible(slug)` | async | user | One result. StarGift.UniqueGift?. Permission gifts.read. |
| `telegram.gifts.collectible(slug)` | async | user | One result. StarGift.UniqueGift. Permission gifts.read. |
| `telegram.gifts.upgradeAttributes(giftId)` | async | user | One result. [StarGift.UniqueGift.Attribute]?. Permission gifts.read. |
| `telegram.localization.countries(langCode?, forceUpdate?)` | async | user | One result. [Country]. Permission localization.read. |
| `telegram.localization.deepLinkInfo(path)` | async | user | One result. DeepLinkInfo?. Permission localization.read. |
| `telegram.localization.preview(identifier)` | async | user | One result. LocalizationInfo. Permission localization.read. |
| `telegram.localization.suggestion(languageCode, extractKeys)` | async | user | One result. SuggestedLocalizationInfo. Permission localization.read. |
| `telegram.messages.author(id)` | async | user | One result. EnginePeer?. Permission messages.read. |
| `telegram.messages.byLink(link)` | async | user | One result. ResolvedMessage?. Permission messages.read. |
| `telegram.messages.download(messageId)` | async | user | One result. EngineMessage?. Permission messages.read. |
| `telegram.messages.failedGroup(id)` | async | user | One result. [EngineMessage]. Permission messages.read. |
| `telegram.messages.findAtTime(peerId, threadId, timestamp)` | async | user | One result. MessageId?. Permission messages.read. |
| `telegram.messages.get(id)` | async | user | One result. EngineMessage?. Permission messages.read. |
| `telegram.messages.link(peerId, messageId, isThread?)` | async | user | One result. String?. Permission messages.read. |
| `telegram.messages.load(messageIds)` | async | user | Progressive results. GetMessagesResult. Permission messages.read. |
| `telegram.messages.locallyDeleted(ids)` | async | user | One local result. [EngineMessage.Id]. Permission messages.read. |
| `telegram.messages.lookupCorrelationId(correlationId)` | async | user | One local result. EngineMessage.Id?. Permission messages.read. |
| `telegram.messages.reactors(messageId, reaction?, count?, cursor?)` | async | user | One result. MessageReactorsPage. Permission messages.read. |
| `telegram.messages.readReceipts(messageId)` | async | user | One result. ReadReceipts. Permission messages.read. |
| `telegram.messages.readStats(id)` | async | user | One result. MessageReadStats?. Permission messages.read. |
| `telegram.messages.remotelyDeleted(ids)` | async | user | One local result. [EngineMessage.Id]. Permission messages.read. |
| `telegram.messages.resolveLink(slug)` | async | user | One result. TelegramResolvedMessageLink?. Permission messages.read. |
| `telegram.messages.search(peerId, query, limit?)` | async | user | One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read. |
| `telegram.messages.searchCount(peerId, query)` | async | user | One result. Int?. Permission messages.read. |
| `telegram.messages.searchHashtag(hashtag, limit?)` | async | user | One result. (SearchMessagesResult, SearchMessagesState). Permission messages.read. |
| `telegram.messages.styleExample(slug, num)` | async | user | One result. TelegramAIComposeToneExample?. Permission messages.read. |
| `telegram.messages.summarize(messageId, toLang?)` | async | user | One result. MessageSummaryResult. Permission messages.read. |
| `telegram.messages.transcriptionLanguages(peerId?)` | async | user | One result. [String]. Permission messages.read. |
| `telegram.messages.translate(messageId, toLang, tone?)` | async | user | One result. MessageTranslation. Permission messages.read. |
| `telegram.profile.collectibleUsername(username)` | async | user | One result. CollectibleUsernameInfo?. Permission profile.read. |
| `telegram.profile.findChannel(channelId)` | async | user | One result. EnginePeer?. Permission profile.read. |
| `telegram.profile.photos(peerId)` | async | user | One result. [TelegramPeerPhoto]. Permission profile.read. |
| `telegram.profile.resolveUsername(name, ageLimit?)` | async | user | Progressive results. ResolvePeerResult. Permission profile.read. |
| `telegram.profile.searchRemotePeers(query)` | async | user | One result. ([FoundPeer], [FoundPeer]). Permission profile.read. |
| `telegram.profile.similarity(peerId, count?)` | async | user | One result. PeerSimilarity. Permission profile.read. |
| `telegram.profile.supportId()` | async | user | One result. PeerId?. Permission profile.read. |
| `telegram.profile.usernameAvailability(name)` | async | user | One result. AddressNameAvailability. Permission profile.read. |
| `telegram.profile.validateUsername(name)` | async | user | Progressive results. AddressNameValidationStatus. Permission profile.read. |
| `telegram.reactions.sendAsChannels(useLocalCache)` | async | user | One result. [EnginePeer]. Permission reactions.read. |
| `telegram.search.chats(query, scope?)` | async | user | One result. [EngineRenderedPeer]. Permission chats.read. Finds chats by name. |
| `telegram.search.count(query, filter?, peerId?, fromPeerId?, minDate?, maxDate?, scope?, folderId?)` | async | user | One result. Int?. Permission messages.read. |
| `telegram.search.gifs(query, cursor?)` | async | user | One result. GifSearchPage. Permission stickers.read. |
| `telegram.search.hashtag(hashtag, peerId?, count?, cursor?)` | async | user | One result. SearchMessagesPage. Permission messages.read. |
| `telegram.search.messages(query, filter?, peerId?, count?, cursor?, fromPeerId?, minDate?, maxDate?, scope?, folderId?)` | async | user | One result. SearchMessagesPage. Permission messages.read. Searches messages in one chat or everywhere by text, media, sender and date. |
| `telegram.search.ranked(query, peerIds?, filter?, minDate?, maxDate?, count?, cursor?)` | async | user | One result. RankedSearchPage. Permission messages.read. |
| `telegram.stars.transactions(direction?, cursor?, count?)` | async | user | One result. StarsTransactionsPage. Permission stars.read. |
| `telegram.stickers.archivedPacks(namespace?)` | async | user | One result. [ArchivedStickerPackItem]. Permission stickers.read. |
| `telegram.stickers.cachedPack(reference, forceRemote)` | async | user | Progressive results. CachedStickerPackResult. Permission stickers.read. |
| `telegram.stickers.greeting()` | async | user | One result. FoundStickerItem?. Permission stickers.read. |
| `telegram.stickers.inlineFiles(fileIds)` | async | user | One result. [Int64: TelegramMediaFile]. Permission stickers.read. |
| `telegram.stickers.loadPack(reference, forceActualized, ignoreCache?)` | async | user | Progressive results. LoadedStickerPack. Permission stickers.read. |
| `telegram.stickers.localInlineFiles(fileIds)` | async | user | One result. [Int64: TelegramMediaFile]. Permission stickers.read. |
| `telegram.stickers.myPacks()` | async | user | One result. [(StickerPackCollectionInfo, StickerPackItem?)]. Permission stickers.read. |
| `telegram.stickers.search(query, emoticon, inputLanguageCode?, scope?)` | async | user | Progressive results. (items: [FoundStickerItem], isFinalResult: Bool). Permission stickers.read. |
| `telegram.stickers.searchEmoji(query, emoticon, inputLanguageCode?)` | async | user | Progressive results. (items: [TelegramMediaFile], isFinalResult: Bool). Permission stickers.read. |
| `telegram.stickers.searchEmojiKeywords(inputLanguageCode, query, completeMatch)` | async | user | One result. [EmojiKeywordItem]. Permission stickers.read. |
| `telegram.stickers.searchRemoteEmojiPacks(query)` | async | user | One result. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.searchRemotePacks(query)` | async | user | One result. FoundStickerSets. Permission stickers.read. |
| `telegram.stickers.suggestPackName(title)` | async | user | One result. String?. Permission stickers.read. |
| `telegram.stickers.validatePackName(shortName)` | async | user | Progressive results. AddressNameValidationStatus. Permission stickers.read. |
| `telegram.stories.get(peerId, id)` | async | user | One result. EngineStoryItem?. Permission stories.read. |
| `telegram.stories.link(peerId, id)` | async | user | One result. String?. Permission stories.read. |
| `telegram.stories.pendingId(peerId, stableId)` | async | user | One local result. Int32?. Permission stories.read. |
| `telegram.stories.sendAsChannels()` | async | user | One result. [EnginePeer]. Permission stories.read. |
| `telegram.stories.sendAsPeers(peerId)` | async | user | One result. [SendAsPeer]. Permission stories.read. |
| `telegram.themes.chatThemes(forceUpdate?, onlyCached?)` | async | user | Progressive results. [TelegramTheme]. Permission themes.read. |
| `telegram.themes.list(forceUpdate?)` | async | user | Progressive results. [TelegramTheme]. Permission themes.read. |
| `telegram.themes.wallpapers(forceUpdate?)` | async | user | Progressive results. [TelegramWallpaper]. Permission themes.read. |
| `telegram.write.sendText(peerId, text, replyToMessageId?, threadId?, silent?)` | async | user | Async confirmed write. Send text message with exact preview. Permission messages.write. |
| `telegram.write.reply(peerId, replyToMessageId, text, threadId?, silent?)` | async | user | Async confirmed write. Reply to a message with exact preview. Permission messages.write. |
| `telegram.write.forward(fromPeerId, messageIds, toPeerId, hideAuthor?, silent?)` | async | user | Async confirmed write. Forward messages to another chat. Permission messages.write. |
| `telegram.write.react(messageId, reaction, remove?)` | async | user | Async confirmed write. Add or remove a reaction on a message. Permission messages.write. |
| `telegram.write.markRead(peerId, maxMessageId?)` | async | user | Async confirmed write. Mark messages as read in a chat. Permission messages.write. |
| `telegram.write.saveDraft(peerId, text, replyToMessageId?, threadId?)` | async | user | Async confirmed write. Save or clear a chat input draft. Permission messages.write. |
| `telegram.write.pin(peerId, messageId, silent?, bothSides?)` | async | user | Async confirmed write. Pin a message if admin. Permission messages.write. |
| `telegram.write.unpin(peerId, messageId)` | async | user | Async confirmed write. Unpin a message if admin. Permission messages.write. |
| `telegram.write.addToFolder(folderId, peerId)` | async | user | Async confirmed write. Add a chat to a folder. Permission chats.write. |
| `telegram.write.mute(peerId, durationSeconds?)` | async | user | Async confirmed write. Mute notifications for a chat. Permission chats.write. |
| `telegram.write.unmute(peerId)` | async | user | Async confirmed write. Unmute notifications for a chat. Permission chats.write. |
| `telegram.write.scheduleMessage(peerId, text, scheduleAt, replyToMessageId?, threadId?, silent?)` | async | user | Async confirmed write. Schedule a text message for future delivery. Permission messages.write. |
| `telegram.write.createPoll(peerId, question, options, anonymous?, multipleAnswers?, quizCorrectOption?, threadId?)` | async | user | Async confirmed write. Create a poll in a chat. Permission messages.write. |
| `telegram.write.undo(undoToken)` | async | user | Async confirmed write. Undo a previously confirmed undoable write. Permission matches original write. |
| `telegram.write.editMessage(messageId, text)` | async | user | Async confirmed write. Replace the text of one of your own messages; the sheet shows the current and the new text. Permission messages.write. |
| `telegram.write.deleteMessages(peerId, messageIds)` | async | user | Async confirmed write. Delete your own messages for everyone; the sheet lists the exact text of each message. Cannot be undone. Permission messages.write. |
| `telegram.write.closePoll(messageId)` | async | user | Async confirmed write. Stop one of your own polls so nobody can vote. Cannot be undone. Permission messages.write. |
| `telegram.write.unpinAllMessages(peerId, threadId?)` | async | user | Async confirmed write. Unpin every pinned message in a chat or topic you can pin in. Cannot be undone. Permission messages.write. |
| `telegram.write.markTopicRead(peerId, threadId)` | async | user | Async confirmed write. Mark every message in a forum topic as read. Permission messages.write. |
| `telegram.write.archiveChat(peerId)` | async | user | Async confirmed write. Move a chat to the archive. Permission chats.write. |
| `telegram.write.unarchiveChat(peerId)` | async | user | Async confirmed write. Move a chat from the archive back to the chat list. Permission chats.write. |
| `telegram.write.pinChat(peerId)` | async | user | Async confirmed write. Pin a chat to the top of the main chat list. Permission chats.write. |
| `telegram.write.unpinChat(peerId)` | async | user | Async confirmed write. Unpin a chat from the top of the main chat list. Permission chats.write. |
| `telegram.write.markChatUnread(peerId)` | async | user | Async confirmed write. Put the unread mark on a chat. Permission chats.write. |
| `telegram.write.removeFromFolder(folderId, peerId)` | async | user | Async confirmed write. Remove a chat from a chat folder. Permission chats.write. |
| `telegram.write.setChatTitle(peerId, title)` | async | user | Async confirmed write. Rename a group or channel where you can change info. Permission chats.write. |
| `telegram.write.setChatDescription(peerId, description)` | async | user | Async confirmed write. Replace the description of a group or channel where you can change info; an empty text clears it. Permission chats.write. |
| `telegram.write.createTopic(peerId, title)` | async | user | Async confirmed write. Create a topic in a forum where you can manage topics. Permission chats.write. |
| `telegram.write.closeTopic(peerId, threadId)` | async | user | Async confirmed write. Close a forum topic where you can manage topics. Permission chats.write. |
| `telegram.write.reopenTopic(peerId, threadId)` | async | user | Async confirmed write. Reopen a closed forum topic where you can manage topics. Permission chats.write. |
| `telegram.write.addContact(peerId, firstName, lastName?)` | async | user | Async confirmed write. Add a person to your contacts under the given name without sharing your phone number. Permission contacts.write. |

## text

Reading text typed by the user and measuring shaped text. Pure and available to every document.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `text.trimCharacters(text)` | value | public | text without surrounding whitespace and newlines, trimmed the way legacy String.trimmed did: line separators U+2028 become newlines, leading whitespace scalars are dropped one at a time, and a trailing character (grapheme) that contains a whitespace or newline scalar is dropped from that scalar on, so "x \u{301}" becomes "x" where trim keeps the combining mark. nil past 65,536 UTF-16 units. |
| `text.find(text, target)` | value | public | The UTF-16 offset of the first occurrence of target in text as Foundation's range(of:) finds it without options (canonically equivalent characters match and a composed character sequence such as \r\n is never split), or nil. The search text.replacing uses can match where this one does not, so legacy loops that test range(of:) before replacing need both. nil for an empty target or past 65,536 UTF-16 units. |
| `text.replacing(text, target, replacement)` | value | public | text with every occurrence of target replaced as Foundation's replacingOccurrences(of:with:) does without options: matches compare canonically equivalent characters (a precomposed é matches e followed by U+0301) and never split a composed character sequence, unlike replace, which matches the exact scalars. text is returned unchanged for an empty target; nil past 65,536 UTF-16 units of input or output. |
| `text.double(text)` | value | public | The finite number text spells as Swift's Double(String) reads it, or nil: no whitespace is trimmed (" 1" is nil), ".5", "5.", "1e3" and hexadecimal "0x1p3" parse, and "inf", "nan" or a value too large for a double are nil. For matching legacy input parsing exactly; parseDouble trims. |
| `text.digits(text)` | value | public | Only the digits 0-9 of text: text.digits("1,2a3") is "123". |
| `text.number(text)` | value | public | The integer written by text's digits, or nil when it has none: text.number("1,234") is 1234. |
| `text.withoutEmoji(text)` | value | public | text without the characters that are only emoji, as legacy rank and title fields filter typed text: text.withoutEmoji("Bot 🤖") is "Bot ". |
| `text.glyphCount(text)` | value | public | The number of glyphs CoreText draws for text as a plain attributed string (default font with system fallback), as CTLineGetGlyphCount: an emoji sequence the system font joins into one picture is 1, so text.glyphCount(emojiWithSkinTone(e, "🏻")) == 1 tells whether e takes a skin tone. nil past 4096 UTF-16 units. |
| `text.rightToLeft(text)` | value | public | Whether CoreText lays text out right to left: its first glyph run (default font, natural direction) is right to left, as legacy code read CTRunGetStatus of a shaped line's first run to mirror an inset. False for empty text, text over 4096 UTF-16 units and text starting with a left-to-right or neutral-only run: text.rightToLeft("عرض المزيد") is true, text.rightToLeft("Show more") false. |
| `text.drawingSize(text, font?)` | value | public | Unconstrained native drawing bounds [width, height] for a plain string including trailing spaces, with the same font record as text.measure. |
| `text.measure(text, font?, maxWidth?, lineLimit?)` | value | public | The size of text shaped by CoreText as [width, height, lineCount], equal to TextSystem.shapeAttributedText for the same string and font: lines wrap at maxWidth (default unlimited), the last of lineLimit lines is truncated with an ellipsis, width is the widest line rounded up and height is lines × (floor(ascent + descent) + 12 % spacing). font is a size or a record ["size": 13, "weight": "medium", "design": "rounded", "monospaced": false, "digits": false, "features": ["cv09"], "name": "PostScript name", "kern": 0.9] (system font unless name is set, default 13 regular; kern adds that many points after every character, like CoreText kerning). text may also be a list of spans [["text": "12", "weight": "semibold", "size": 15], ["text": ".5", "size": 12]] shaped as one paragraph, each span's size, weight, design, monospaced (mono), digits, features, name, kern or font record overriding font; line height then comes from the first span's font, as TextSystem.shapeAttributedText. Empty text is [0, 0, 0]. Works the same in the app, loom shot and test blocks. Font records also take style, the name of a host font style (as .font("style") draws it: the theme's native font for that style, its style.weight variant when weight is given, the theme size otherwise), measured with the font the renderer uses and measured again when the theme's fonts change; markdown ("medium", "bold" or "links"), which measures the text as .markdown(mode) draws it, links as their text and **bold** in that weight; and truncation ("middle" or "start") for the last of lineLimit lines. In a view, a list of spans measured with a font record that has "rendered": true and no name is laid out by the renderer exactly as Text(spans:) with the matching font modifiers draws it (inline custom emoji, italic, quotes, spoilers; line height from the base font). |
| `text.size(text, font?, maxWidth?, lineLimit?)` | value | public | text.measure without rounding the width: [width, height, lineCount] where width is the widest line's fractional typographic width, the width the native string size gives for the same string and font (kern included). For layouts that legacy code computed from the unrounded size, such as floor((size.width + 104) * 1.2). |
| `text.clusters(text, font?, maxWidth?, lineLimit?)` | value | public | Every grapheme cluster of text shaped like text.measure, in visual order per line, as ["text", "index", "length", "line", "x", "caret", "caretEnd", "width", "top", "baseline", "truncation", "font", "size", "glyphs", "glyphIndex", "lineAscent", "lineDescent"]: x and width are the cluster's pen position and advance, caret the line's caret offset before the cluster (CTLineGetOffsetForStringIndex, which leaves out the kerning between the cluster and the one before it, as legacy code that placed each character at its caret offset did), caretEnd the caret offset after it (on a truncated line the offset where the hidden text starts, before the ellipsis kerning; x + width for the ellipsis), top and baseline its line's offsets from the top, font and size the run's font (a fallback or emoji font where CoreText chose one), glyphs how many glyphs it drew and glyphIndex the visual index of its first glyph on the line. A ligature is one cluster with all its characters; the ellipsis of a truncated last line is a cluster with truncation true. For animating each character on its own track. |
| `text.frames(text, font?, maxWidth?, lineLimit?)` | value | public | Rounded width, baseline y and height of each line, including truncation on the last allowed line. Accepts strings or spans up to 16,384 UTF-16 units. |
| `text.containerSize(text, font?, maxWidth?)` | value | public | The used width and height in a native text container including line padding. A positive maxWidth constrains the width. Returns nil over 16,384 UTF-16 units. |
| `text.lines(text, font?, maxWidth?)` | value | public | The lines text wraps into at maxWidth, each as ["text", "index", "length", "width", "baseline", "ink"]: text with its trailing space, index and length in UTF-16, width the typographic width without trailing spaces, baseline how far below the top of a one-line Text of that font the baseline sits, and ink the image bounds of what the line draws as [x, y, width, height] (x from the pen origin, y down from the baseline; emoji included), nil for a blank line. For centring and stacking lines by what they draw. text may be a list of spans, as in text.measure. nil for text over 16,384 UTF-16 units. |
| `text.font(font?)` | value | public | The metrics of a font as NSFont reports them, in points and unrounded: ["ascender", "descender" (negative), "leading", "capHeight", "xHeight"]. font is the size or record text.measure takes. |
| `text.ink(text, font?, scale?)` | value | public | The bounds of the glyph outlines of one line of text as [x, y, width, height] in points, x from the pen origin and y down from the baseline (negative above it), as CTLineGetBoundsWithOptions with glyph path bounds. With scale, the device-pixel box a glyph mask of the text has at that backing scale: x from the middle of the advance, two pixels of margin on each side, snapped outwards. nil for text without ink, such as a space. |

## time

A clock for live documents (countdowns, typewriters, tickers) and async delays. Public: tick and now are main-queue timers that fire at most every 33 ms, frame follows the display, and sleep suspends an action; all stop when the screen closes. A source restarts when one of its arguments changes value. Motion belongs in animation and keyframes; use these only for content that changes with time.

| Function | Kind | Access | What it does |
|---|---|---|---|
| `time.tick(intervalMs, limit?, restart?, running?)` | source | public | Counts 0, 1, 2, … every intervalMs (at least 33): state t = 0 from time.tick(500). With limit > 0 it stops after reaching limit, so a finished sequence costs nothing: time.tick(28, 300). A new restart value starts again from 0 (time.tick(33, 125, run) with run += 1 in a Replay button); running false pauses it with no timer, true resumes from the current count. |
| `time.now(intervalMs?, running?)` | source | public | The current time in seconds since 1970, updated every intervalMs (default 1000, at least 33) on multiples of the interval, so a clock flips on the second: state now = 0 from time.now(1000). running false stops it. |
| `time.frame(maxFps?, restart?, running?, exact?)` | source | public | Milliseconds of visible time since it started, once per display frame: state ms = 0 from time.frame(). It runs only while the view is on screen (not hidden, occluded or minimised) and pauses otherwise; maxFps caps the rate (0 = the display's; untrusted documents at most 30). restart and running work as in tick. exact: true gives fractional milliseconds instead of whole ones, for motion computed in the document. Prefer keyframes and animation: they cost no main-thread time. |
| `time.sleep(ms)` | async | public | Suspends an action for ms milliseconds (clamped to 0…3600000) and resolves to true. Cancelled immediately when the screen closes or the await times out. |
| `time.cancelAwaits()` | action | public | Cancels all suspended actions in the current runtime. |
| `time.media()` | value | app | Monotonic time in seconds on the same clock as keyframes(since:). |
| `time.tzOffset(timestamp?)` | value | public | Local time zone offset from UTC in seconds at the given epoch timestamp (default now). |
| `time.dateParts(timestamp, utc?)` | value | public | Calendar components { year, month, day, hour, minute, second, weekday, tzOffset } in local time or UTC. |
| `time.dayStart(year, month, day)` | value | public | The Unix time at which a Gregorian calendar day starts in local time (the first valid instant when a time-zone change skips midnight), or nil for a day that does not exist, such as February 30. |



# Views an add-on may use

VStack, HStack, ZStack, Group, Spacer, Divider, Text, Image, Rectangle, Circle, Button, Toggle, TextField, SearchField, TokenField, TimePicker, ColorPicker, Slider, StepSlider, Segments, Progress, RadialProgress, InfiniteProgress, Spinner, ScrollView, Pager, List, LazyGrid, HList, Grid, Wrap, ViewThatFits, PieChart, Chart, ChartPreview, ChartLegend, VoiceBlob, FireTimer, Scene3D, Particles, plus `if`, `for item in list key item.id`, components you declare in the same file and Telegram's components (topic design): Screen, SettingsColumn, SettingsScreen, FillScreen, SectionGap, Header, Footer, Card, Row, RowIcon, RowTitle, RowTitleDesc, RowValue, RowNext, RowCheck, RowSwitch, RowSeparator, RowLoading, RowSpinner, RowTrailing, Switch, Checkbox, Radio, SwitchRow, LinkRow, SelectorRow, ActionRow, InputRow, SegmentText, SegmentRow, StepSliderRow, PeerRow, ButtonSpinner, ButtonLoading, TextButton, ImageButton, GlassButton, ModalWideButton, ModalWideButtonBody, LoadingRow, LoadingState, EmptyState, TextSeparator, InputError, ErrorLabel. Glass and materials: .glass(radius:, tint:, tintAlpha:, appearance:, interactive:), .glassGroup(spacing:) around several glass views, .backdrop(material:) with window, light, dark, ultraDark, hudWindow, titlebar, menu; at most 16 per document, not inside for loops or lists. Toggle, StepSlider and glass use the app's native controls. Physics and Particles in pages, panels and tabs are one-shot effects: start them from a click, key or command. A Physics { … } run lasts at most 2 s of visible time (300 bodies, 60 fps, 300 p2d.burst pieces), then the world freezes where it is; the next run needs another user action, and one during a run starts a fresh run. Physics(continuous: true) is a game world: in a page, tab or emptyChat pane that is on screen and focused it runs without the run cap (at most 64 dynamic or kinematic bodies and 256 static ones, 60 fps, 60 steps a second, 40 ms of main-thread time a second); it pauses while the page is hidden, another window or app is in front, after 60 s without a click, key or command, or when it runs over its time budget, and the next click, key or command resumes it; elsewhere it runs one-shot. Walk characters with p2d.steer(id, x, y, speed) and show them with Sprite over pixels art; on tick, on fixedTick, camera:, world:, timeScale: and tickHz: need a continuous container. Use at most 4 Physics containers per document, outside for loops; they share one cap of 320 bodies and 300 pieces, and p2d.burst(x, y, count, power, colors, physics) names the container by its .id. Remove a container with if when the effect ends. Particles(…) fire once for duration: at most 0.5 s with literal options (lifetime + lifetimeRange <= 2 s, birthRate × duration <= 300 summed over cells, up to 4 emitters outside for loops, image: one of the SF Symbols balloon.fill, bolt.fill, circle, circle.fill, cloud.fill, diamond.fill, drop, drop.fill, flame.fill, gift.fill, heart, heart.fill, leaf, leaf.fill, moon.fill, music.note, music.quarternote.3, seal.fill, snowflake, sparkle, sparkles, star, star.fill, suit.heart.fill, sun.max.fill or none for a soft dot); show the emitter with if to fire it again after a user action. Not allowed in add-ons: Media (it plays account photos and videos through the app's media players, which reaches host data); CodeField (it imitates Telegram's sign-in code entry, a phishing risk; use TextField); Svg (compiled vector paths are not bounded by the add-on budget; use SF Symbols or package images); .shader (shaders are only available in screen overlays, which use the built-in shaders under a GPU time budget); .rasterize (bitmaps of any size can exhaust memory); .replicate (replicated layers multiply past the view budget); .onDrop (it would receive files and text dragged from Telegram and other apps); markdown and rich text (links and mentions in rich text open app destinations without the link allowlist); .mask(content) (view masks are not reviewed for add-ons yet); no timers in background entries.

Screen overlays (point overlay) use VStack, HStack, ZStack, Group, Spacer, Text, Image, Rectangle, Circle, Button, Grid, Wrap, VoiceBlob, Scene3D, Particles, plus if and components. They are the only add-on views with continuous Particles, the built-in shaders (.shader("name", …, animated: true) or MetalView("name") with atlas, aurora, blob, glow, gradient, grayscale, identity, meshGradient, mosaic, noise, pixellate, quad, ripple, scatter, shimmer, tint, wave) and their GPU time budget; animations, keyframes and timers work as usual. Overlay particles: at most 4 emitters, outside for loops and lists, with literal options; birthRate <= 60, lifetime <= 12 s, lifetimeRange <= 4 s, size <= 48, up to 4 cells, and at most 500 particles alive at once (birthRate × (lifetime + lifetimeRange) summed over cells). image: is one of the SF Symbols balloon.fill, bolt.fill, circle, circle.fill, cloud.fill, diamond.fill, drop, drop.fill, flame.fill, gift.fill, heart, heart.fill, leaf, leaf.fill, moon.fill, music.note, music.quarternote.3, seal.fill, snowflake, sparkle, sparkles, star, star.fill, suit.heart.fill, sun.max.fill; no image draws a soft dot. At most 2 views with .shader (the built-in shaders) and 1 Scene3D. Not allowed in overlays: Media (it plays account photos and videos through the app's media players, which reaches host data); CodeField (it imitates Telegram's sign-in code entry, a phishing risk; use TextField); Svg (compiled vector paths are not bounded by the add-on budget; use SF Symbols or package images); Physics (screen overlays stay on screen for long; physics runs as one-shot effects in add-on pages, panels and tabs, and continuously only in message widgets, which pause off screen); Sprite and Tilemap (game art runs a continuous game clock; it is only available in message widgets and in continuous Physics in add-on pages); .rasterize (bitmaps of any size can exhaust memory); .replicate (replicated layers multiply past the view budget); .onDrop (it would receive files and text dragged from Telegram and other apps); markdown and rich text (links and mentions in rich text open app destinations without the link allowlist); .mask(content) (view masks are not reviewed for add-ons yet); sound (message widgets and screen overlays play no sound).

Common modifiers: .padding(n | h:v:), .frame(width:height:), .fillWidth(), .fillHeight(), .grow(n), .font(size:weight:), .color(token | "#RRGGBB"), .background(token | "#hex"), .cornerRadius(n), .lineLimit(n), .opacity(x), .disabled(bool), .id("name"), .onTap { … }. Theme tokens: background, surface, highlight, text, secondary, muted, accent, accentText. Use .id on everything a test taps or reads.

# Loom reference (generated from the running engine)

## Views

VStack, HStack, ZStack, Text, Image, Spacer, Divider, Button, Toggle, TextField, SearchField, TokenField, Slider, Progress, ScrollView, Pager, List, LazyGrid, Grid, Rect, Circle, Path, MetalView, Group, Wrap, Spinner, StepSlider, Media, Scene3D, Particles, Segments, ViewThatFits, RadialProgress, InfiniteProgress, VoiceBlob, PieChart, Chart, ChartPreview, ChartLegend, Svg, Span, Physics, Mesh, Light, Voxels, Terrain, Model, GlyphGrass, Particles3D, Emitter3D, Sprites3D, NavGrid, Panel3D, FireTimer, TimePicker, ColorPicker, CodeField, KeyEntry, GlassWave

## Properties (use as `.name(value)` or `name:`)

aboveNatives, accessibilityAction, accessibilityHelp, accessibilityLabel, accessibilityRole, accessibilitySelected, accessibilityUnclippedFrame, accessibilityValue, align, alignSelf, alignsOverflow, allow, alongPath, alphaMorphology, anchor, animated, animation, aspect, audio, axisX, backdrop, backface, background, badge, beginTime, belowNatives, bendsBottom, blend, blobs, blocksPaging, blur, body, borderColor, borderSides, borderWidth, busy, cancelIcon, caretColor, ceilShares, cellHeight, chartOptions, chartRange, chartType, chartVisible, checkmark, clip, clockwise, colorAnimation, columns, compact, contentInsets, contentMode, contentTransition, contentType, controlled, cornerRadius, corners, counter, counterCount, counterKerned, counterReversed, crossfade, cube, cursor, cutout, dash, disabled, disabledTint, dragThreshold, dropKinds, elastic, embedState, fillRule, firstLineIndent, fit, flightSource, flightTarget, flipsForRightToLeft, focusable, font, fontDesign, fontFeatures, fontSize, fontWeight, force, foreground, game, glassGroup, glassSize, glassWave, glyphRange, gradient, grayscale, greyTint, grow, hardEdges, height, hidden, hitShape, hitThrough, hold, holdsFirst, hoverColor, hoverImage, hoverTint, iconOffset, id, image, inset, joint, justify, kerning, keyframes, knob, layoutDirection, limit, lineCap, lineHeight, lineHeightPoints, lineJoin, lineLimit, lineWidth, linear, loadMore, loading, longPressDelay, margin, marginBottom, marginH, marginLeading, marginTop, marginTrailing, marginV, markdown, markers, mask, maskContent, matchedGeometry, maxHeight, maxValue, maxWidth, minCellWidth, minHeight, minValue, minWidth, monospaced, morphRadius, moveDisabled, node3d, offTint, offsetX, offsetY, onAccessibilityAction, onAccessibilityAdjust, onAccessibilityPress, onAppear, onChange, onDisappear, onDoubleTap, onDrag, onDrop, onDropHover, onFlight, onFocus, onHover, onLink, onLongPress, onLook, onMagnify, onMenu, onMove, onPage, onPress, onRemove, onReveal, onRotate, onScroll, onScrub, onSwipe, onTap, onTextAction, onZoom, onZoomOut, opacity, origin, overlapping, padding, paddingBottom, paddingH, paddingLeading, paddingTop, paddingTrailing, paddingV, pager, panel3d, particles, pathData, physics, pixelCenter, pixelSnap, placeholder, placeholderLines, playback, pointerTransform, position, prefix, pressColor, pressImage, pressOpacity, pressScale, pressTint, preventsCapture, priority, progress, rasterize, renderingMode, replicate, reveal, rich, ripple, roll, rotation, rotation3D, rowHeight, rowPin, rowSpacing, sampling, scale, scaleX, scaleY, scene3d, scrollIndicators, scrollerInsets, scrub, secretField, secretFormat, secretText, section, secure, selectable, series, shader, shadow, shadowStyle, smoothFonts, snapshotSource, sound, spacing, spans, speed, step, steps, sticky, strikeStyle, strikethrough, stripWheel, stroke, suffix, svg, swallowsScroll, symbol, takesFocus, tapOnPress, text, textAlign, timeOffset, tint, tooltip, transform, transition, truncation, twist, underline, value, vertical, width, windowPointerPress, yieldsToControls, zIndex

Aliases: action → onTap, alignment → align, color → foreground, corner → cornerRadius, design → fontDesign, direction → layoutDirection, features → fontFeatures, fill → background, frameHeight → height, frameWidth → width, help → tooltip, isOn → binding, label → accessibilityLabel, level → value, lineBreak → truncation, lines → lineLimit, matched → matchedGeometry, max → maxValue, min → minValue, radius → cornerRadius, selected → value, size → fontSize, titles → steps, weight → fontWeight

Shorthand modifiers: bold(), fillWidth(), fillHeight(), grow(), border(), shadow(), animation(), padding(h:v:top:bottom:leading:trailing:), margin(h:v:top:bottom:leading:trailing:), lineHeight(n)/lineHeight(points:), cornerRadius(topLeading:topTrailing:bottomLeading:bottomTrailing:), border(color, top:bottom:leading:trailing:), border(color, width, dash:), frame(width:height:min…:max…:), offset(x:y:), font(size:weight:)

## Functions

count, str, upper, lower, min, max, abs, round, floor, ceil, fixed, contains, join, l10n, plural, range, first, last, sum, sort, reverse, slice, filterEq, keys, trim, isEmpty, hex, compact, utf16, color, hsl, substring, padStart, padEnd, sin, cos, tan, atan2, pow, sqrt, random, unique, zip, chunk, split, replace, startsWith, endsWith, format, clamp, regexMatches, sha256, uuid, base64, base64Decode, formatNumber, formatCurrency, formatDate, relativeDate, formatFileSize, formatDuration, l10nPlural, jsonParse, jsonEncode, jsonDecode, dateParse, dateFormat, dateDayRange, mergeRecord, regexExtract, regexFindAll, parseInt, parseDouble, removeAt, indexOf, oklch, oklchToRGB, log, darker, lighter, mix, dateParts, shortTime, uses12HourClock, datePattern, formatPercent, currencyName, formatUnits, mixColors, bitAnd, bitOr, bitXor, shiftLeft, shiftRight, wrapMul, hash32, splitWhitespace, codepoints, fromCodepoints, emojiStripSkinTone, emojiWithSkinTone, emojiNormalize, formatCompactNumber, formatDatePattern, textRuns, capitalize, symbolAvailable, imageSize, percentEncode, placeDisc, luma (aliases: len, string, tr, sorted, reversed, where)

With a lambda (`x => e`, `(x, i) => e`): map, filter, sum, sortBy, any, all, count, first, findIndex, minBy, maxBy, reduce, groupBy, find

## Keywords

after, animate, async, await, catch, component, content, debounce, else, emit, enum, every, exclusive, false, for, from, func, id, if, import, in, key, let, meta, nil, pixels, requires, return, shader, slot, spritesheet, state, throttle, tilemap, title, true, try, type, var, voxels, withAnimation



# Telegram look for add-ons

Build add-on screens from Telegram's components so they look and animate like the app from the first version. The rules and tables come from the app's design guide, measured from the app's screens; the parts add-ons can't use are left out, and every snippet compiles and validates as an add-on (a test checks it). Read this before building any view.

## In add-ons

- **Components come with the add-on compiler.** Every add-on document and message widget can use the components below without importing anything; a component you declare with the same name replaces the built-in one. They are Telegram's own components, so spacing, fonts, colors, press feedback and motion match the app and follow the user's theme.
- **Taps reach your handlers.** A component reports a tap by emitting an event with its `id`, and the document's handler of the same name runs: declare `on open(id) { … }`, `on toggle(id) { … }`, `on select(id, value) { … }`. `Row`, `LinkRow`, `ActionRow` and `PeerRow` emit `open(id)`; `SwitchRow` and `PeerRow(switchable: true)` emit `toggle(id)`; `SelectorRow` emits `select(id)`, `SegmentRow` and `StepSliderRow` emit `select(id, value)`; `InputRow` emits `input(id, text)` as the user types and `submit(id)` on Return; `PeerRow` also emits `pick(id)` (select:), `remove(id)` (deleting:), `action(id, actionId)` (actions:), `button(id)` and `tag(id)`; rows emit `menu(id)` on a right click and `disabled(id)` when tapped while disabled. An event without a handler does nothing. For your own views use `Button { … }` or `.onTap { … }`.
- **Theme icons:** `check`, `icon.chatToggleSelected`, `icon.chatToggleUnselected`, `icon.deleteItem`, `icon.deleteItemDisabled`, `icon.emptySearch`, `icon.glassClose`, `icon.menuMore`, `icon.modalClose`, `icon.navigationBack`, `icon.peerCheck`, `icon.settingsAppearance`, `icon.settingsAskQuestion`, `icon.settingsFaq`, `icon.settingsLanguage`, `icon.settingsNotifications`, `icon.settingsPrivacy`, `icon.settingsProfile`, `icon.settingsProxy`, `icon.settingsQrCode`, `icon.settingsStickers`, `icon.settingsStorage`, `next`. Other names draw SF Symbols (`Image("star.fill")`), and package images come from `assets/` (`Image("logo.png")`). In message widgets theme icons don't draw; use SF Symbols there.
- **Avatars:** `PeerRow(id: chat.peerId, avatar: chat.peerId, title: …)` or `Image(peerId)` draws the avatar when the add-on has a read permission that covers the peer (topic images); otherwise the circle stays empty.
- `Header` and `Footer` show plain text in add-ons (no markdown links); `PeerRow` has no emoji-status marks.
- The host draws the chrome of panels, pages and windows (title, close, the Plugin badge): start the content with `Screen { SectionGap() … }` and don't draw a modal header, `meta` presentation, `navigate.*`, Lottie or `Media`. Open other places with `plugin.openPanel`, `plugin.openPage` or `plugin.openModal`.
- Strings: `l10n("Key")` reads the add-on's own `l10n/<lang>.json`.

## Rules

1. **Build from the prelude.** A page is `Screen { }` (scrolls, grouped `.background`). A section is `SectionGap()`, `Header(text:)`, `Card { rows }`, `Footer(text:)`. Don't draw your own card, row, header or button chrome when a component exists. A settings page or form of standard rows is a description: `SettingsPage(sections: [ … ])` or `FormPage` builds the same views (`loom docs prelude/page-kits`). So is an info or confirm sheet (`InfoSheet(blocks: [ … ])`, `loom docs prelude/info-sheets`) and a searchable list (`ListPage(items:query:)`, `loom docs prelude/list-pages`).
2. **Theme tokens only** for chrome: `.text`, `.secondary`, `.accent`, `.card`, `.background`, `.listGray`, `.separator`, `.red`. They follow the user's theme and dark mode. Hex only for content art.
3. **Type:** `.font(.row)` (14) for row titles, `.font(.body)` (13) for descriptions, `.font(.caption)` (11.5, `.listGray`) for section headers and footers. Explicit sizes stay between 11 and 15; titles are `weight: .medium`, never bold 19+. Heroes may go to 20 or 22.
4. **Geometry:** the page inset is 20 (`Card` adds it), rows pad 14 inside and are 40 high (peer rows 50 with a 36 avatar), sections are 20 apart, header and footer text starts at 34. Cards have radius 20; tiles 10 to 18 with `curve: "continuous"`; buttons are capsules (`.glass(radius: 999)`); chrome buttons are 36 pt circles.
5. **Rows:** `Row(id:) { RowIcon(name:); RowTitle(text:); Spacer(); RowValue(text:); RowNext() }`. `Row` highlights on press and emits `open(id)`; `SwitchRow` emits `toggle(id)`; `ActionRow` is an accent link row. Separate rows with `RowSeparator()`, `inset: 34` after a `RowIcon`, `46` between `PeerRow`s. A destructive action is `ActionRow(color: "red")` in its own card at the end.
6. **Empty, loading and error states** sit centered on the page background without a card: `EmptyState(text:, header:, icon:)` or an icon, a title at 15 medium, text at 13 `.secondary`. Give them a fixed or minimum height so switching states doesn't resize the view. Loading is `LoadingState()` or a `Spinner()`.
7. **Lists:** a short list in a card is `for x in slice(xs, 0, 50) key x.id { … }`; data that can be long is `ScrollView { List(spacing: 0) { for x in xs key x.id { … } } }.grow()`. Always key the loop.
8. **Every state change animates, quickly.** Feedback takes 0.2 to 0.35 s, ease out. A view: `.animation(duration: 0.2, curve: "easeOut")`. A view that appears or disappears: `.transition(.fade)`. List rows: `.transition("fade")` (a removed row `"|fade/0.1/easeOut"`) and the change inside `withAnimation(0.2)`. Never put `.animation` on a list row or banner: it lags behind the list while scrolling. Text that changes: `.contentTransition("textMorph")`; numbers: `Text(…).counter()`, never a scale bump. Buttons and chrome: `.pressScale(1.03)`; rows already have `pressColor(.highlight)`.
9. **Glass is for things that float over content:** close and back buttons, the bottom pill, badges and pills (dark baked glass: `appearance: "dark"`, `tintAlpha: 0.96`, `shadow: false`, `look: "baked"`), and controls over full-bleed media such as a map. Rows, cards and lists are never glass.
10. **Padding is inside** a view's background, glass and frame, whatever the order. Space outside is `.margin(…)`: `.margin(h: 20)` insets a custom card, list or pill from the page edge.
11. Every user-visible string is `l10n("Key")` (snippets use plain text for brevity). Everything a test or the user taps has an `.id`.
12. **Bars over scrolling content are blurred, never filled.** A custom header or a title bar that appears on scroll is a `variableBlur` backdrop, `BarFade` and a 14 pt medium title, with glass chrome buttons on top. The content scrolls under it. Don't use a solid `.card` fill with a divider. End a list that stops above a bottom panel with a short fade into the page instead of a line. See the snippet "Header over scrolling content".
13. **Back is a glass circle like close:** `ImageButton(image: "icon.navigationBack", width: 36, height: 36, scale: 1.03, hardImage: true).glass(radius: 18)`, 10 pt from the edge.
14. **Nothing tappable lies over a scroll view.** A transparent full-size tap area above a `ScrollView` takes its wheel and trackpad events, so the list stops scrolling. This includes a `Rect().onTap`, an overlay and a `Slideshow`'s prev/next halves. Keep tap areas outside the scroll's frame: for example, `Slideshow(tapTop:)` starts the halves below a list.
15. **Chrome buttons use the text colour.** Back, close, compose, options and Edit draw in `.text`, not the accent; the accent is for primary actions, links and selection. Tint a template icon with `ZStack { Image(name).opacity(0) }.background(.text).mask(image: name)`, never by masking a `Rect` that fills the button (it stretches the icon).
16. **Check light and dark:** `addon_preview` with theme `"night"` as well as the default day theme.

## Snippets

### Settings page in cards

```loom
state notify = true
state sound = "Note"
on toggle(id) { if id == "notify" { notify = !notify } }
on open(id) { sound = id == "sound" ? "Chime" : sound }
Screen {
    SectionGap()
    Header(text: "Notifications")
    Card {
        SwitchRow(title: "Show notifications", on: notify, id: "notify")
        RowSeparator()
        Row(id: "sound") { RowTitle(text: "Sound"); Spacer(); RowValue(text: sound).contentTransition("textMorph"); RowNext() }
    }
    Footer(text: "Applies to new messages.")
    SectionGap()
    Card {
        Row(id: "privacy") { RowIcon(name: "icon.settingsPrivacy"); RowTitle(text: "Privacy"); Spacer(); RowNext() }
        RowSeparator(inset: 34)
        Row(id: "data") { RowIcon(name: "icon.settingsStorage"); RowTitle(text: "Data and Storage"); Spacer(); RowNext() }
    }
    SectionGap()
    Card { ActionRow(title: "Reset", id: "reset", color: "red") }
}
```

### Row with avatar, title and trailing value

```loom
state people = [["id": "peer:1", "name": "Anna", "status": "online", "count": "3"], ["id": "peer:2", "name": "Mom", "status": "last seen recently", "count": ""]]
on open(id) { withAnimation(0.2) { people = filter(people, p => p.id != id) } }
Screen {
    SectionGap()
    Header(text: "Contacts")
    Card {
        for p, i in slice(people, 0, 50) key p.id {
            VStack(spacing: 0) {
                if i > 0 { RowSeparator(inset: 46) }
                PeerRow(id: p.id, avatar: p.id, title: p.name, status: p.status, statusColor: p.status == "online" ? "accent" : "secondary", value: p.count)
            }.transition("fade")
        }
    }
}
```

### Scrolling list with search, insert and remove

```loom
state query = ""
state items = [["id": 1, "title": "Design"], ["id": 2, "title": "Backend"]]
state next = 3
on open(id) { withAnimation(0.2) { items = filter(items, x => "\(x.id)" != id) } }
VStack(spacing: 0) {
    SearchField("Search", text: $query).margin(h: 20, v: 10)
    ScrollView {
        List(spacing: 0) {
            for it, i in filter(items, x => query == "" || contains(lower(x.title), lower(query))) key it.id {
                VStack(spacing: 0) {
                    if i > 0 { RowSeparator() }
                    Row(id: "\(it.id)") { RowTitle(text: it.title); Spacer(); RowNext() }
                }.transition("fade")
            }
        }.background(.card).cornerRadius(20).clip().margin(h: 20)
    }.grow()
    ModalWideButton(title: "Add", color: "accentText").glass(radius: 999, tint: .accent, interactive: true).margin(h: 20, top: 8, bottom: 20)
        .onTap { withAnimation(0.2) { items = [["id": next, "title": "Item \(next)"]] + items; next += 1 } }.id("add")
}.fillWidth().fillHeight().background(.background)
```

### Motion defaults

```loom
state open = false
state count = 0
VStack(spacing: 10, alignment: .leading) {
    Card {
        Row(id: "toggle") { RowTitle(text: "Details"); Spacer(); Image("next").rotation(open ? 90 : 0).animation(duration: 0.2, curve: "easeOut") }
            .onTap { withAnimation(0.2) { open = !open } }
        if open { Text("Shown with a fade.").font(.body).color(.secondary).padding(h: 14, v: 10).transition(.fade) }
    }.clip().animation(duration: 0.2, curve: "easeOut")
    Text("\(count)").font(size: 22, weight: .medium).contentTransition("textMorph").padding(h: 34)
    ImageButton(image: "icon.glassClose", width: 36, height: 36, scale: 1.03).glass(radius: 18).margin(leading: 20).onTap { count += 1 }.id("bump")
}.padding(v: 20).fillWidth().background(.background)
```

### Empty, loading and error states

```loom
state phase = "empty"
on open(id) { if id == "retry" { withAnimation(0.2) { phase = "loading" } } }
VStack(spacing: 0) {
    if phase == "loading" {
        LoadingState().transition(.fade)
    } else if phase == "empty" {
        EmptyState(text: "Nothing here yet. New items appear as they arrive.", header: "No items").transition(.fade)
    } else {
        Screen { SectionGap(); Card { ActionRow(title: "Try again", id: "retry") } }.transition(.fade)
    }
}.frame(minHeight: 260).fillWidth().fillHeight().background(.background).animation(duration: 0.2, curve: "easeOut")
```

### Chats from Telegram with avatars

```loom
import telegram
state chats = nil from telegram.chats.list(folder: "root", count: 30)
state picked = ""
on open(id) { picked = id }
Screen {
    SectionGap()
    Header(text: "Unread chats")
    if chats == nil {
        Card { LoadingRow() }
    } else {
        Card {
            for c, i in slice(filter(chats.items ?? [], c => c.unreadCount > 0), 0, 50) key c.id {
                VStack(spacing: 0) {
                    if i > 0 { RowSeparator(inset: 46) }
                    PeerRow(id: c.peerId, avatar: c.peerId, title: c.title ?? "Chat", status: "\(c.unreadCount) unread", value: picked == c.peerId ? "Opened" : "")
                }.transition("fade")
            }
        }
    }
    Footer(text: "Tap a chat to mark it.")
}
```

### Choice list with a check mark

```loom
state choice = "week"
on open(id) { withAnimation(0.2) { choice = id } }
Screen {
    SectionGap()
    Header(text: "Remind me")
    Card {
        for o, i in [["id": "day", "title": "Every day"], ["id": "week", "title": "Every week"], ["id": "never", "title": "Never"]] key o.id {
            VStack(spacing: 0) {
                if i > 0 { RowSeparator() }
                Row(id: o.id) { RowTitle(text: o.title); Spacer(); RowCheck(on: choice == o.id) }
            }
        }
    }
}
```

## Components

The components add-ons get, by how many app screens use them (parameters with defaults; `{ … }` takes content).

| Component | Screens using it |
|---|---|
| `Card(trailing = 1) { … }` | 175 |
| `SectionGap()` | 142 |
| `RowSeparator(inset = 0)` | 129 |
| `Row(id, height = listRowHeight, enabled = true) { … }` | 109 |
| `ImageButton(image, width = 0, height = 0, background = "", hover = "", …)` | 92 |
| `RowTitle(text, color = "text", enabled = true)` | 92 |
| `Footer(text, selectable = false, bold = true, tight = false)` | 59 |
| `TextButton(title, size = 13, weight = "regular", color = "accent", background = "", …)` | 59 |
| `Header(text, selectable = false, tight = false, table = false)` | 57 |
| `PeerRow(id, avatar, title, status = "", statusColor = "secondary", …)` | 50 |
| `FillScreen(bottom = 20) { … }` | 47 |
| `Screen() { … }` | 45 |
| `RowNext(gap = 6)` | 39 |
| `RowSpinner(size = 16, color = "grayIcon")` | 32 |
| `RowIcon(name)` | 29 |
| `Checkbox(selected, selectedImage = "icon.chatToggleSelected", unselectedImage = "icon.chatToggleUnselected", role = "checkBox")` | 26 |
| `ActionRow(title, id, color = "accent", enabled = true, pending = false)` | 24 |
| `InputRow(text, id, placeholder = "", limit = 0, secure = false, …)` | 22 |
| `LoadingRow(height = 42)` | 22 |
| `RowValue(text)` | 22 |
| `SwitchRow(title, on, id, enabled = true, controlled = false, …)` | 21 |

Also available: `SettingsColumn(bottom = 0)`, `SettingsScreen()`, `RowTitleDesc(title, desc, enabled = true, descColor = "text")`, `RowCheck(on) { RowAccessory(kind: "check", on: on)`, `RowSwitch(on, enabled = true, controlled = false, pending = false) { RowAccessory(kind: "switch", on: on, enabled: enabled, pending: pending) { if pending`, `RowLoading() { RowAccessory(kind: "loading")`, `RowTrailing(pending = false)`, `Switch(on, enabled = true)`, `Radio(selected, selectedImage = "icon.chatToggleSelected", unselectedImage = "icon.chatToggleUnselected")`, `LinkRow(title, id, value = "")`, `SelectorRow(title, value, id, arrow = true, enabled = true, pending = false)`, `SegmentText(title, subtitle)`, `SegmentRow(title, subtitle, titles, selected, id, enabled = true)`, `StepSliderRow(value, steps, id, markers = [])`, `ButtonSpinner(color = "accentText", size = 18)`, `ButtonLoading(loading, color = "accentText", size = 18)`, `GlassButton(image, size = 40, width = 0, height = 0, tint = nil, tintAlpha = nil, appearance = nil, interactive = true, enabled = true)`, `ModalWideButton(title, color = "accent", height = 40, enabled = true, background = "", highlight = "", action = "", loading = false, image = "", imageInset = 6, capsule = true, shadow = false, media = "")`, `ModalWideButtonBody(title, color = "accent", height = 40, enabled = true, background = "", highlight = "", action = "", loading = false, image = "", imageInset = 6, capsule = true, media = "")`, `LoadingState()`, `EmptyState(text = "", header = "", icon = "icon.emptySearch", loading = false, width = 0, variant = "standard")`, `TextSeparator(text, height = 40)`, `InputError(text)`, `ErrorLabel(text, shown = true)`, `Composer(style = "plain", font = "default", size = 13, color = "", placeholder = "", accent = "", height = 0, commandPrefix = "")`.

## Colors

| Token | Day | Night | Screens | Uses |
|---|---|---|---|---|
| `.text` | #000000 | #ffffff | 216 | 530 |
| `.secondary` | #999999 | #b1c3d5 | 196 | 485 |
| `.accent` | #2481cc | #2ea6ff | 123 | 266 |
| `.card` | #ffffff | #18222d | 108 | 177 |
| `.listGray` | #6d6d71 | #b1c3d5 | 61 | 101 |
| `.accentText` | #ffffff | #ffffff | 57 | 84 |
| `.white` | #ffffff | #ffffff | 55 | 130 |
| `.background` | #efeff3 | #101820 | 53 | 82 |
| `.separator` | #eaeaea | #213040 | 45 | 103 |
| `.surface` | #f4f4f4 | #213040 | 43 | 66 |
| `.red` | #ff3b30 | #ef5b5b | 31 | 57 |
| `.highlight` | #f8f8f8 | #161f29 | 25 | 37 |
| `.track` | #e4e4e4 | #213040 | 17 | 19 |
| `.black` | #000000 | #000000 | 11 | 14 |
| `.grayIcon` | #9e9e9e | #b1c3d5 | 9 | 12 |
| `.accentIcon` | — | — | 7 | 9 |
| `.green` | #63da6e | #49ad51 | 6 | 8 |

As `.background`: .card ×163, .accent ×101, .background ×69, .surface ×62, .separator ×35, .track ×18.
As `.color`: .text ×510, .secondary ×469, .accent ×131, .white ×114, .listGray ×101, .accentText ×83.

## Fonts

| Style | Size, weight | Uses |
|---|---|---|
| `.body` | 13 regular | 292 |
| `.row` | 14 regular | 84 |
| `.caption` | 11.5 regular | 56 |
| `.headline` | 13 medium | 8 |
| `.callout` | 12 regular | 7 |
| `.footnote` | 11 regular | 6 |
| `.title` | 15 medium | 6 |
| `.title2` | 14 medium | 2 |
| `.subheadline` | 12 regular | 1 |
| `.largeTitle` | 18 semibold | 0 |

Explicit `font(size:weight:)`: 13 regular ×284, 13 medium ×243, 12 regular ×155, 14 medium ×127, 11 regular ×120, 14 regular ×59, 15 medium ×55, 11 medium ×37.

## Spacing, radii and sizes

| Property | Most used values (×uses) |
|---|---|
| `.cornerRadius(n)` | 10 ×137, 20 ×77, 5 ×62, 15 ×50, 12 ×38, 18 ×36, 14 ×32, 16 ×31 |
| corner `curve:` | continuous ×310, drawn ×12, path ×4 |
| `.glass(radius:)` | 999 ×88, 20 ×68, 18 ×45, 15 ×11, 10 ×8 |
| `.glass(tint:)` | .accent ×35, .card ×8, .background ×2, .backdropTint ×1 |
| `.glass(appearance:)` | dark ×68, light ×19, chrome ×3 |
| `.padding(n)` | 10 ×17, 12 ×10, 8 ×9, 6 ×5, 14 ×3 |
| `.padding(h:)` | 10 ×122, 12 ×32, 8 ×31, 30 ×30, 5 ×29, 16 ×25, 6 ×25, 2 ×23 |
| `.padding(v:)` | 12 ×54, 10 ×32, 3 ×30, 2 ×28, 4 ×28, 5 ×22 |
| `.padding(top:)` | 10 ×91, 2 ×71, 12 ×61, 4 ×48, 20 ×40, 1 ×38 |
| `.padding(bottom:)` | 1 ×68, 2 ×50, 10 ×40, 5 ×38, 12 ×32, 20 ×32 |
| `.padding(leading:)` | 10 ×102, 14 ×77, 16 ×33, 20 ×33, 5 ×19, 8 ×17 |
| `.margin(h:)` | 10 ×8, 12 ×5, 1 ×2, 14 ×2, 2 ×1 |
| `.margin(top:)` | 10 ×60, 5 ×44, 2 ×35, 3 ×32, 8 ×32 |
| `.margin(leading:)` | 10 ×82, 5 ×36, 16 ×26, 14 ×25, 12 ×24 |
| `VStack(spacing:)` | 0 ×708, 2 ×53, 10 ×44, 3 ×32, 4 ×31, 1 ×29, 8 ×26, 6 ×24 |
| `HStack(spacing:)` | 0 ×652, 10 ×131, 6 ×69, 8 ×61, 4 ×59, 5 ×43, 12 ×26, 2 ×26 |
| `Row(height:)` | 40 ×155, 48 ×20, 41 ×9, 50 ×8, 0 ×3, 49 ×3 |
| `RowSeparator(inset:)` | 0 ×144, 46 ×25, 40 ×16, 50 ×14, 38 ×11, 34 ×8 |
| `PeerRow(height:, photo:)` | 50 ×24, 42 ×5, 46 ×4, 48 ×4; photo 36 ×32, 30 ×11, 32 ×10, 50 ×2 |
| `.frame(height:)` | 40 ×316, 30 ×296, 20 ×192, 50 ×184, 10 ×151, 36 ×134, 16 ×112, 24 ×108 |
| square `.frame(width: n, height: n)` | 30 ×138, 40 ×92, 20 ×83, 36 ×72, 24 ×69, 18 ×46, 80 ×46, 16 ×45 |

## Motion

| Motion | Most used (×uses) |
|---|---|
| `.animation(…)` | animation(duration: 0.2, curve: "easeOut") ×128, animation(duration: 0.2, curve: "easeInOut") ×35, animation(0.2) ×13, animation(duration: 0.25, curve: "easeOut") ×12, animation(duration: 0.2, curve: "linear") ×11, animation(duration: 0.4, curve: "easeInOut") ×8 |
| `withAnimation(s)` | 0.2 ×28, 0.25 ×5, 0.3 ×4, 0.06 ×2, 0.35 ×2, 0.15 ×1 |
| `.transition(…)` | "fade" ×66, "bounce" ×20, "none" ×18, "fade\|fade" ×9, "\|fade" ×5, "fade/0.2\|fade/0.2" ×4, "grow\|shrink" ×4, "none\|fade" ×4 |
| `.contentTransition(…)` | "textMorph" ×30, "fade" ×7 |
| `.pressScale(n)` | 1.03 ×259, 0.95 ×17, 0.96 ×5, 0.85 ×4 |
| `.pressOpacity(n)` | 1 ×322, 0.8 ×5, 0.6 ×3, 0.7 ×2 |
| `.pressColor(…)` | .highlight ×35, .accent ×3, .cardLighter ×3 |


# Tests (tests/<document>.test.loom, optional tests/<document>.mock.json)

```loom
test "shows mentions from work chats" {
    expect(element("title").text == "Mentions")
    expectCall("telegram.messages.search", args: [nil, "@you", 20])
    tap("refresh")
    expect(state("count") == 2)
}
```
Commands: tap("id"), type("id", "text"), set(slot: value), handle("name", args: [...]), scroll(dy, id: "list"), advance(ms), expect(condition), expectCall("library.fn", args: [...], count: n), expectEvent("name"). element("id") has exists, visible, disabled, text, frame. state("slot") reads a state slot.

The mock file scripts library results; telegram reads and confirmed writes have no live account in tests:
```json
{"state": {"context": {"point": "floatingPanel", "peerId": "peer:2:42"}},
 "libraries": {"telegram.messages.search": {"value": [{"id": "message:2:42:0:5", "peerId": "peer:2:42", "text": "@you review?", "timestamp": 1795212000, "isIncoming": true}]}},
 "scenarios": {"empty": {"libraries": {"telegram.messages.search": {"value": []}}}}}
```
A test can start with scenario("empty"). context is filled in for you when the mock file doesn't set it. addon_test also opens every entry point once with a built-in sample account (chats Design Team and Backend in a Work folder, Anna, Mom, Rust News; messages with @you mentions) and reports budget or latency failures.

# Limits
- Package: up to 32 documents, 32 extensions, 128 files, 128 KB per source; drafts hold 192 files and 16 MB.
- Document: 1024 view nodes, 4096 expressions, 512 actions, 32 sources, 256 state slots, 1024 KB compiled; 4096 live elements and 8 MB of state in memory at run time.
- Foreground: 5 updates over 132 ms in a row or one over 2000 ms stops the add-on (it is disabled with a notice). Background: 3 s per run, 50 ms per turn, one run at a time.
- Reads: 4 at a time per view, 4 MB per result; a larger result is skipped with a notice (the add-on keeps running), so page long lists with count and cursor: every paged read returns items and nextCursor (nil on the last page); keep `state cursor = nil` and `state rows = []`, append page.items to rows in `on change(name)`, and put `.loadMore(id: "rows", hasMore: page.nextCursor != nil, token: count(rows))` on the ScrollView with `on loadMore(id) { cursor = page.nextCursor }`. Unread messages come from telegram.messages.unread, not from filtering recent messages. Images: 256 px per Telegram image, 4 MP per view. Network: HTTPS GET, 128 KB, exact hosts only.
- Overlays: 4 per add-on, 2 per target, 256 live elements, 4 particle emitters and 500 live particles per document, 2 shaded views, 1 Scene3D.
- At most 32 add-ons installed and 32 drafts; addon_apply at most 20 times an hour.

## Notes for add-ons
- Files start with `import telegram`, `import store`, `import plugin`, `import network` as needed.
- `state x = default from source(...)` binds a live source; `on change(name)` runs when a source slot changes.
- Buttons call handlers with emit("name", args…); declare `on name(args) { … }`.
- `let res = await telegram.write.sendText(peerId, text)` proposes a foreground write inside `try { … } catch err { … }` (needs messages.write); `res.undoToken` can be passed to `await telegram.write.undo(token)` when present. Both proposals require user approval in Telegram.
- `let ok = await plugin.request("messages.read")` asks the user for a declared permission (foreground only).
- `store.set(key, value)`, `state saved = "" from store.watch(key, "")` keep data between sessions (needs store).
- `await network.get(url)` returns text from an allowed host (needs a network:<host> permission).
- `plugin.notify(text)` (needs notifications), `plugin.openPanel(entryId)` opens a declared panel.
- `plugin.remember(key, value)` keeps a small value without asking (up to 8 keys of 512 bytes, for example a dragged position) and `state pos = … from plugin.recall(key, fallback)` reads it live after a relaunch.
- `plugin.overlay(name, payload)` signals this add-on's open overlays, also from background handlers; the overlay declares `on overlay(name, payload) { … }`.
- Localize with l10n("Key") and l10n/en.json, l10n/<lang>.json when the user writes in another language.
- Games (input capture): the player clicks the game to focus it, then keys reach `on key(code, down)` and Esc gives control back (the game still gets `on key("escape")`). For mouse look put `.onLook { yaw = yaw + dx * 0.2 }` on the game view: that click also locks the pointer, `locked` says whether it is captured, and scrolls or pinches over a focused game go to its onScroll, onSwipe, onMagnify and onRotate instead of the chat. Telegram shows "Press Esc to exit" by itself; don't draw your own.

# Starters

## panel

A floating panel opened from the chat menu, listing Telegram data (starts with chats that have unread messages).

```loom
import telegram

state context = [:]
state chats = nil from telegram.chats.list(folder: "root", count: 30)
state rows = []

on change(name) {
    if name == "chats" { withAnimation(0.2) { rows = filter(chats.items ?? [], c => c.unreadCount > 0) } }
}

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    if count(rows) == 0 {
        EmptyState(text: "Nothing here right now").frame(height: 200).transition(.fade).id("empty")
    } else {
        Card {
            for row, i in slice(rows, 0, 50) key row.id {
                VStack(spacing: 0) {
                    if i > 0 { RowSeparator(inset: 46) }
                    PeerRow(id: "row:\(row.id)", avatar: row.peerId, title: row.title ?? "Chat", status: "\(row.unreadCount) unread", statusColor: "accent")
                }.transition("fade")
            }
        }.transition(.fade)
    }
}
```

## side_panel

A panel docked beside the open chat (chat menu), showing that chat's latest messages.

```loom
import telegram

state context = [:]
state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 20)

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        for item, i in slice(reverse(messages ?? []), 0, 50) key item.id {
            VStack(spacing: 0) {
                if i > 0 { RowSeparator() }
                Row(id: "message:\(item.id)", height: 56) { RowTitleDesc(title: item.author.title ?? "", desc: item.text) }
            }.transition("fade")
        }
    }
}
```

## menu_action

An item in a message's context menu that opens a small panel working on that message (translate, explain, save…).

```loom
import telegram

state context = [:]
state message = nil from telegram.messages.get(id: context.messageId)
state result = ""

on open(id) {
    if id == "run" { withAnimation(0.2) { result = upper(message.text ?? "") } }
}

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        Text(message.text ?? "Open this from a message").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("original")
        RowSeparator()
        ActionRow(title: "Run", id: "run")
    }
    if result != "" {
        VStack(spacing: 0, alignment: .leading) {
            SectionGap()
            Header(text: "Result")
            Card { Text(result).font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("result") }
        }.fillWidth().transition(.fade)
    }
}
```

## header_button

A button in the chat header that opens a panel about the open chat (counts its recent incoming and outgoing messages).

```loom
import telegram

state context = [:]
state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 40)

Screen {
    let incoming = count(filter(messages ?? [], "isIncoming"))
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        Row(id: "received") { RowTitle(text: "Received"); Spacer(); RowValue(text: "\(incoming)").contentTransition("numeric").id("incoming") }
        RowSeparator()
        Row(id: "sent") { RowTitle(text: "Sent"); Spacer(); RowValue(text: "\(count(messages ?? []) - incoming)").contentTransition("numeric").id("outgoing") }
    }
    Footer(text: "The last 40 messages of this chat.")
}
```

## chat_badge

A short label on chat-list rows (title up to 24 characters) with a chat-menu action that opens a panel for that chat.

```loom
import telegram

state context = [:]
state peer = nil from telegram.profile.peer(id: context.peerId)

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        Row(id: "peer", height: 50) {
            Image(context.peerId ?? "").frame(width: 36, height: 36).cornerRadius(18).padding(trailing: 10)
            RowTitle(text: peer.title ?? "Open this from a chat").id("chat")
        }
    }
}
```

## widget

A card in the widget carousel showing one number or a short list (starts with the number of chats with unread messages).

```loom
import telegram

state context = [:]
state unread = [] from telegram.chats.unreadPeerIds(folder: "root")

VStack(spacing: 6, alignment: .leading) {
    Text("Example").font(size: 13).color(.secondary).id("title")
    Text("\(count(unread ?? []))").font(size: 34, weight: .bold).id("value")
    Text("chats with unread messages").font(size: 12).color(.secondary)
}.padding(16).fillWidth().fillHeight().background(.surface)
```

## bubble

A live card or game inside the assistant's chat message, sent with send_widget name assistant.<name>; split into several documents for games and complex tools (starts with a tap counter whose header lives in documents/hud.loom).

```loom
import hud from "./hud.loom"

state taps = 0
state best = 0

VStack(spacing: 8, alignment: .leading) {
    hud.Header(title: "Example", score: taps)
    Button("Tap") { withAnimation { taps += 1; best = max(best, taps) } }.id("tap")
    hud.Footer(text: "Best \(best)")
}.padding(12).fillWidth()
```

## settings_page

A page in Settings where the user sets a value that other parts of the add-on read (kept in private storage).

```loom
import store

state context = [:]
state saved = "" from store.watch("value", "")
state draft = ""
state feedback = ""

on change(name) {
    if name == "saved" {
        draft = saved ?? ""
        if feedback == "Review in Telegram" { feedback = "Saved" }
    }
}
on open(id) {
    if id == "save" {
        if (saved ?? "") == draft {
            feedback = "Saved"
        } else {
            feedback = "Review in Telegram"
            store.set("value", draft)
        }
    }
}
on storeError(reason, key) { feedback = "Couldn't save: \(reason)" }

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card { InputRow(text: $draft, id: "field", placeholder: "Value", limit: 200) }
    if feedback != "" { Footer(text: feedback).contentTransition("textMorph").transition(.fade).id("feedback") }
    SectionGap()
    Card { ActionRow(title: "Save", id: "save") }
}
```

## page

A full page in the main window with Back, opened from the chat menu. Telegram draws an orange Plugin badge above it.

```loom
state context = [:]

SettingsScreen {
    SectionGap()
    Header(text: "Example").id("title")
    Card { Text("Opened from the chat menu").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("subtitle") }
    Footer(text: "Back returns to the chat.")
}
```

## modal_window

A floating panel with a button that opens one plugin window over Telegram (plugin.openModal on a click).

```loom
import plugin

state context = [:]

on open(id) {
    if id == "open" { plugin.openModal("window", "Hello from the panel") }
}

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        if context.point == "modal" {
            Text(context.payload ?? "").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("message")
        } else {
            ActionRow(title: "Open window", id: "open")
        }
    }
}
```

## overlay

Effects drawn over a Telegram screen without changing it; clicks pass through (starts with snow falling over the music player, target screen:audio.profileplayer, drawn with Particles).

```loom
state context = [:]

func snowing() = context.payload?.playing ?? true

ZStack {
    if snowing() {
        Particles(birthRate: 5, lifetime: 12, lifetimeRange: 2, velocity: 42, velocityRange: 16, direction: 90, emissionRange: 24,
                  spinRange: 90, scaleRange: 0.45, alphaRange: 0.35, yAcceleration: 3,
                  color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line")
            .fillWidth().fillHeight().id("flakes")
        Particles(birthRate: 14, lifetime: 12, velocity: 30, velocityRange: 12, direction: 90, emissionRange: 30,
                  scaleRange: 0.5, alphaRange: 0.4, color: "#ffffff", size: 4, y: 0, height: 0, shape: "line")
            .fillWidth().fillHeight().id("dust")
    }
}.fillWidth().fillHeight()
```

## automation

Runs in the background on a schedule (every 60 s to 24 h) and shows a notice when something needs attention; no view.

```loom
import telegram
import plugin

state context = [:]
state unread = nil from telegram.chats.unreadPeerIds(folder: "root")
state notified = false

on invoke(input) {}

on change(name) {
    if name == "unread" && count(unread ?? []) > 0 && !notified {
        notified = true
        plugin.notify("You have \(count(unread)) chats with unread messages")
    }
}

Text("")
```

## watcher

Runs in the background for each incoming message and shows a notice when it matches (a word, a person); no view.

```loom
import telegram
import plugin

state context = [:]
state message = nil from telegram.messages.get(id: context.messageId)

on invoke(input) {}

on change(name) {
    if name == "message" && contains(lower(message.text ?? ""), "invoice") {
        plugin.notify("Invoice: \(message.text)")
    }
}

Text("")
```

## command

A /command typed in a chat that opens a panel with what was typed after it (the trigger is the command name).

```loom
import store

state context = [:]
state last = "" from store.watch("last", "")

on invoke(input) {
    if (input.arguments ?? "") != "" { store.set("last", input.arguments) }
}

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card { Text(context.arguments ?? "").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("arguments") }
    Footer(text: "Type the command again to replace it.")
}
```

## chart

A floating panel with a bar chart (starts with who wrote the most among the chat's last 50 messages).

```loom
import telegram

state context = [:]
state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 50)

func bars() = sortBy(map(groupBy(messages ?? [], m => m.author.title ?? "Unknown"), g => ["id": g.key, "count": count(g.value)]), b => 0 - b.count)

Screen {
    let top = max(1, first(bars()).count ?? 1)
    SectionGap()
    Header(text: "Example").id("title")
    Card {
        VStack(spacing: 10, alignment: .leading) {
            for bar in slice(bars(), 0, 8) key bar.id {
                HStack(spacing: 8) {
                    Text(bar.id).font(.body).color(.text).lineLimit(1).frame(width: 90)
                    Rectangle().frame(width: 8 + 180 * bar.count / top, height: 14).background(.accent).cornerRadius(4, curve: "continuous").animation(duration: 0.2, curve: "easeOut")
                    Text("\(bar.count)").font(.body).color(.secondary)
                }.id("bar:\(bar.id)").transition("fade")
            }
        }.padding(h: 14, v: 12).fillWidth()
    }
    Footer(text: "Who wrote the last 50 messages.")
}
```

## confirmed_action

A side panel with a foreground confirmed Telegram action (saves a reply draft and supports confirmed undo).

```loom
import telegram

state context = [:]
state draftText = "Thanks! Looking into this now."
state status = ""
state undoToken = ""

on open(id) {
    if id == "propose" { emit("propose") } else if id == "undo" { emit("undoWrite") }
}
on propose() {
    try {
        let res = await telegram.write.saveDraft(context.peerId, draftText)
        status = res.status ?? ""
        undoToken = res.undoToken ?? ""
    } catch err {
        status = err.code ?? "error"
    }
}
on undoWrite() {
    try {
        let res = await telegram.write.undo(undoToken)
        status = res.status ?? ""
        if res.ok == true { undoToken = "" }
    } catch err {
        status = err.code ?? "error"
    }
}

Screen {
    SectionGap()
    Header(text: "Example").id("title")
    Card { InputRow(text: $draftText, id: "field", placeholder: "Draft", limit: 300) }
    if status != "" { Footer(text: status).transition(.fade).id("status") }
    SectionGap()
    Card {
        ActionRow(title: "Save draft…", id: "propose")
        if undoToken != "" {
            VStack(spacing: 0) { RowSeparator(); ActionRow(title: "Undo…", id: "undo") }.transition(.fade)
        }
    }
}
```

"""##
}
