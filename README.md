# FocusBoard

One window that answers three questions at a glance: what is today for, what are
my top three, and when am I doing them. It reads Google Tasks and the calendars
on your Mac.

![FocusBoard with sample data](docs/focusboard.png)

- **One focus per day.** Every workday takes the colour of the deliverable it is for.
- **Live Google Tasks.** Click a task for its notes and links. Mark it done or move its date without leaving the window.
- **Your schedule**, today or any other day, from the calendars you choose, work and personal.
- **Made for any window size.** A bigger window shows more and uses larger text.
- **Asks before it can change anything.** FocusBoard signs in to read your tasks. It asks Google for more only when you first change one, and it writes nothing to your calendar.

macOS 14 or later. Building needs Xcode 16 or later. Every name and task in this
repository is made up.

## Contents

1. [Install](#install)
2. [User guide](#user-guide)
3. [Plan your focus days](#plan-your-focus-days)
4. [Let an assistant plan for you](#let-an-assistant-plan-for-you)
5. [Privacy and security](#privacy-and-security)
6. [How it works](#how-it-works)
7. [Development](#development)
8. [Troubleshooting](#troubleshooting)

## Install

### 1. Build the app

```bash
git clone https://github.com/abhiyadav-code/FocusBoard.git
```

```bash
cd FocusBoard && xcodebuild -scheme FocusBoard -derivedDataPath .build/xcode build
```

```bash
mkdir -p ~/Applications && ditto .build/xcode/Build/Products/Debug/FocusBoard.app ~/Applications/FocusBoard.app
```

This signs the app ad-hoc, which needs no Apple account. macOS then treats each
rebuild as a new app and asks for calendar access again. To avoid that, create a
local certificate once and build with it:

```bash
Tools/make-signing-cert.sh
```

```bash
xcodebuild -scheme FocusBoard -derivedDataPath .build/xcode CODE_SIGN_IDENTITY="FocusBoard Local Signing" build
```

### 2. Create a Google client

FocusBoard signs in with your own Google Cloud client, so no third party sits
between you and your tasks.

1. In the [Google Cloud console](https://console.cloud.google.com/), create a project.
2. Enable the **Google Tasks API**.
3. Set up the OAuth consent screen and add your Google account as a test user.
4. Under **Credentials**, create an **OAuth client ID** of type **Desktop app**, and download the JSON.
5. Import it. The app stores it in your keychain:

```bash
~/Applications/FocusBoard.app/Contents/MacOS/FocusBoard --import-google-client < ~/Downloads/client_secret.json
```

Delete the downloaded file afterwards. While the consent screen is in testing
mode, Google ends the sign-in after seven days. Publish the consent screen to
keep it.

### 3. Open it

```bash
open ~/Applications/FocusBoard.app
```

Allow calendar access when macOS asks, then click **Connect Google Tasks** at the
bottom of the window.

## User guide

### Read the window

| Where | What it shows |
|---|---|
| Top left | Today's date, how much is overdue, and what is due next. Click the line to list the overdue tasks. |
| Top right | The focus of the day. |
| Top 3 today | The three tasks to do first. |
| Schedule | One day's events, with a red line at the current time. All-day events sit above it. |
| Calendar | Five weeks, starting with this one. |
| Bar under the calendar | The next milestone, how many days are left, and how many tasks are open. |
| Bottom left | When Google Tasks last synced. |

In the calendar:

- A coloured day belongs to one deliverable. The band names it.
- A flag marks a milestone.
- A dot takes the colour of its project. A hollow dot is overdue.
- **+3 more** opens the full list for that day.
- Weeks with a lot due are taller than quiet ones.

### Work with a task

Click a task to see its card. The bar under the calendar opens the card of the
milestone's task.

<img src="docs/task-card.png" width="420" alt="A task's card with its notes, a link, and buttons to move it or mark it done">

- **Links** in the task's notes become buttons. Paste a document's address into the notes and it is one click away.
- **Move to** changes the due date.
- **Mark as done** completes the task in Google Tasks. The circle beside any task does the same.
- **Open in Google Tasks** is there for everything else.

A message at the bottom of the window offers **Undo** for about eight seconds.

The first time you change a task, FocusBoard asks you to approve it. Click
**Allow** and finish in your browser. Google has no permission for "complete
only", so this one also covers editing and deleting. FocusBoard has no code for
either: it only changes a task's status and due date.

### See another day

The arrows beside **Schedule** move one day back or forward (⌘← and ⌘→). Clicking
a day's number in the calendar goes straight to it. **Today** (⌘T) brings you back.

Click an event to open Calendar.

### Choose your calendars

Open **FocusBoard > Settings** (⌘,). It lists every calendar on your Mac by
account. Tick the ones to show and untick the ones to hide.

![The Settings window](docs/settings.png)

FocusBoard starts with work calendars only. An Exchange account counts as work;
every other account counts as personal. The two follow different rules:

| | Work | Personal |
|---|---|---|
| All-day events | Hidden, because they are usually other people's leave | Shown |
| Events marked free | Hidden | Shown |
| Declined and cancelled events | Hidden | Hidden |
| Colour | Grey | The calendar's own colour |

An event that sits on both a work and a personal calendar appears once.

To see an account that is missing, add it in **System Settings > Internet
Accounts** and turn on Calendars.

### Resize

Drag the window to any size from 520 × 480 up. Past the default size, half of the
extra room goes to larger, better spaced text and half to content. Small cells fall
back to dots, and a tall narrow window moves the schedule under the calendar.

<img src="docs/narrow.png" width="320" alt="FocusBoard in a tall narrow window">

### Refresh

FocusBoard syncs every five minutes, and again when you return to it. Press ⌘R to
sync now. Calendar changes appear straight away.

### Organise Google Tasks

- A task with subtasks is a **project**. Its subtasks are the work.
- A task without subtasks belongs to a project named after its list.
- An emoji at the start of a project's title is left out of its label, and so is anything after an em dash.
- A task needs a due date to appear in the calendar.

## Plan your focus days

Google Tasks holds what is due. It has no field for "this week is for the
launch", so that lives in a plan file. Without a plan you still get tasks,
priorities and schedule, but the days have no focus.

```json
{
  "schemaVersion": 1,
  "workstreams": [
    { "id": "website", "label": "Website relaunch", "color": "#2F6FEB",
      "sourceParentId": "PROJECT_TASK_ID", "order": 1 }
  ],
  "items": [
    { "id": "gt:TASK_ID", "title": "Draft the pricing page concept",
      "workstreamId": "website", "kind": "milestone" }
  ],
  "spans": [
    { "id": "span:pricing", "label": "Pricing page concept", "workstreamId": "website",
      "start": "2026-12-28", "end": "2026-12-31",
      "milestoneItemId": "gt:TASK_ID", "stepItemIds": ["gt:STEP_ID"],
      "confidence": "confirmed" }
  ],
  "blackouts": [
    { "start": "2026-12-24", "end": "2027-01-01", "label": "Holidays" }
  ]
}
```

| Field | Meaning |
|---|---|
| `workstreams` | A project's colour and order. `sourceParentId` is the project's Google task id. |
| `items` | Marks a task as a `milestone` or `readout`, which gives it a flag. |
| `spans` | A deliverable: when work on it starts and ends, its milestone, and the steps towards it. |
| `blackouts` | Dates when reviewers are away. The header mentions them. |

Task ids are in the app's cache once you have signed in:
`~/Library/Containers/dev.focusboard.app/Data/Library/Application Support/FocusBoard/google-tasks.json`.
Put `gt:` in front of an id everywhere except in `sourceParentId`.

Import the plan. It shows at the next refresh:

```bash
~/Applications/FocusBoard.app/Contents/MacOS/FocusBoard --import-plan < plan.json
```

[sample-board.json](FocusBoardKit/Fixtures/sample-board.json) is a complete example.

### How the focus is chosen

A day belongs to the deliverable with the nearest milestone still ahead, among
those whose span covers the day and that still have open work. Three things
follow:

- Consecutive days cluster, so a week reads as one thing.
- Finished work gives up its days.
- Weekends have no focus.

### How the top three are chosen

1. Tasks in the focus project due in the next three days.
2. Overdue tasks in that project, most recent first.
3. Later tasks in that project.
4. Anything else, soonest first.

## Let an assistant plan for you

An AI assistant with access to Google Tasks and your calendar is well placed to
keep the plan up to date. [assistant/SKILL.md](assistant/SKILL.md) is a
ready-made skill for Claude, or a set of instructions for another assistant. Set
your name, calendars and working hours in it first.

### What to ask

| Say | The assistant |
|---|---|
| "Plan my week" | Sets a focus for the next five workdays and blocks time for the nearest milestones. |
| "Thursday's shot, replan" | Marks Thursday's blocks as missed and moves the work to the next day with the same focus. |
| "Protect Friday afternoon" | Blocks it as personal time and plans around it. |
| "Make the launch the focus until the 14th" | Pins that focus until the date passes. |
| "What's slipping?" | Lists late work, worst first, with a proposed rescue. It waits for your choice. |

### The principles it follows

- **One focus per day.** Your pick overrides its own.
- **Milestones are ranges.** Each has a start, an end and steps with their own dates.
- **An estimate stays an estimate.** A guessed end date is `proposed` until you confirm it.
- **You do not work nonstop.** Blocks run 60 to 120 minutes with 15 minutes between them, and a day holds at most five hours of deep work.
- **Leave slack.** Fill at most 70% of a day, and finish one working day early.
- **Personal life comes first.** Family events, holidays, evenings and weekends stay free.
- **Missed work is information.** After three slips, it tells you instead of moving the task again.

### Planned blocks

A calendar event with `[FocusBoard]` in its notes counts as a planned block.
FocusBoard marks it with ✦ to set it apart from a meeting.

## Privacy and security

- **Your data stays on your Mac.** The app talks to Google and to nothing else. It has no analytics.
- **Read-only until you change a task.** The first sign-in uses the scope `tasks.readonly`. Marking a task done or moving it asks for `tasks`, once. The app only ever sends a status or a due date.
- **Sign-in follows Google's desktop flow** with PKCE and a state check. A listener on `127.0.0.1` receives the reply once, then closes.
- **Secrets live in the login keychain:** the Google client and the refresh token. Access tokens stay in memory.
- **The cache and the plan are readable by your user account only**, inside the app's sandbox container.
- **Only web links are opened.** Anything in a task's notes that is not `http` or `https` stays plain text.

To remove everything, delete the app, the `~/Library/Containers/dev.focusboard.app`
folder and the **FocusBoard Google Tasks** keychain items. Then remove FocusBoard
from your [Google account's connections](https://myaccount.google.com/connections).

## How it works

```
Google Tasks ──┐
plan.json ─────┼─► LiveBoard.compose ─► Board ─► FocusPresentation ─► AppBoardView
EventKit ──────┘
```

| Folder | Contents |
|---|---|
| `FocusBoardKit` | The model, the merge rules, the focus rule and all layout arithmetic. No network and no EventKit. |
| `FocusBoardViews` | SwiftUI views. |
| `FocusBoardApp` | Google sign-in, the Tasks client, EventKit, and the refresh loop. |
| `Tests` | Unit tests for the kit. |
| `Tools` | The project generator, the signing script and the render harness. |

Four decisions explain most of the code:

- **Google Tasks and the plan each own different fields.** Google Tasks decides whether a task exists, its title, its date and its status. The plan decides structure. A task you tick off on your phone therefore stays done.
- **A due date is not a timestamp.** Google sends due dates as midnight UTC, which is the day before in the Americas. `CalendarDate` reads the first ten characters and ignores the rest.
- **Layout is arithmetic.** `WindowLayout`, `WeekHeights` and `DayCellLayout` are plain functions, so the tests sweep every size a drag passes through.
- **Planning does not trust a stale calendar.** `BlockScheduler` reads the calendar again before it writes a block and refuses a slot that has since been taken. The app does not write blocks yet; `--propose` prints what it would pick.

## Development

```bash
swift test
```

Draw the window at every size with sample data, without installing it:

```bash
swift run render-harness Renders
```

To judge a design with your own data, set `FOCUSBOARD_TASKS` and `FOCUSBOARD_PLAN`
to a task snapshot and a plan. `Renders` is ignored by Git, so those pictures stay
out of the repository.

`FocusBoard.xcodeproj` is generated. Adding a Swift file needs no change. After a
change to the targets, edit `Tools/generate-xcodeproj.py` and run it.

The app answers a few command-line requests:

| Request | Result |
|---|---|
| `--import-google-client` | Stores the Google client from standard input in the keychain. |
| `--import-plan` | Stores the plan from standard input. |
| `--import-tasks` | Stores a task snapshot from standard input. |
| `--calendars` | Lists the calendars EventKit sees. |
| `--propose` | Prints the next focus block the planner would pick. |
| `--self-portrait` | Saves a picture of the live window. |

Start the last three with `open -a FocusBoard --args --calendars`, because calendar
access belongs to the app and not to your terminal. The answers are in
`diagnostics.txt` and `window.png` in the app's container.

## Troubleshooting

| You see | Do this |
|---|---|
| "Google Tasks isn't set up on this Mac" | Import a Google client. See [step 2](#2-create-a-google-client). |
| A keychain prompt after a rebuild | Enter your Mac password and choose **Always Allow**. macOS asks again because the app changed. |
| "FocusBoard can't see your calendar yet" | Click **Allow Calendar Access**, or turn it on in **System Settings > Privacy & Security > Calendars**. |
| Google asks you to sign in every week | Publish the OAuth consent screen. Testing mode ends sign-ins after seven days. |
| "FocusBoard needs your OK in Google" | Click **Allow** and approve it in your browser. The change you made then goes through. |
| No focus colours | Import a plan, and check that a span covers today and has open tasks. |
| A meeting is missing | Check whether it is all-day or marked free on a work calendar. FocusBoard hides those. |
