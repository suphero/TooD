# TooD

A small, fast task app for iPhone, Android and Mac, written in [Blood](https://github.com/anomalyco/blood). It comes with its own sync server, also written in Blood, that runs as a Cloudflare Worker.

The app draws its own screen on the GPU. Both phones share the same Blood code for the tasks, the pages and the sync rules; only a thin layer of Objective-C or Java connects it to the system.

<p>
  <img src="docs/today.png" width="240" alt="Today: the tasks due today with their times and labels">
  <img src="docs/upcoming.png" width="240" alt="Upcoming: a week strip above the days and their tasks">
  <img src="docs/task.png" width="240" alt="A task's page with its time being changed">
</p>

## What it does

- **Quick add.** Type `Buy bulbs tomorrow 5pm p2 #Home @garden` and the date, time, priority, project and label are picked out. `every monday`, `every 1st` or `every 3 months on the 15th` repeats a task.
- **Today, Upcoming, Projects and Search.** Upcoming goes on as far as you scroll, with a week strip and a month to jump ahead.
- **Tasks** with notes, steps, labels, four priorities, projects and sections. Completing or deleting one can be undone.
- **Reminders** at the task's time, 10 minutes before or an hour before. They work without a network.
- **Dragging**: hold a task in Today or Upcoming and drag it to another day, or to a day in the calendar above. Tasks with a time stay in the order of time; the others can be put in any order.
- **A number on the icon** (iPhone and Mac, if notifications are allowed): the tasks due today and the late ones. It is right after midnight too, with the app closed.
- **Works offline.** Every change is saved on the phone at once and synced later. Pull a list down to sync now.
- **Light and dark**, five accent colors, and Apple's Liquid Glass for the menu on iOS 26 and later.

## Run it

You need a Mac with Apple silicon and Blood 0.0.23. Blood is pre-alpha, so other versions may not build this.

```sh
blood test                    # the tests of the app, the shared code and the server
./ios/run.sh                  # iPhone simulator; needs Xcode
./ios/run.sh --device         # an iPhone on a cable; needs a development certificate and profile
./mac/run.sh --install       # this Mac, in Applications; without --install, from the build folder
./android/run.sh              # a running emulator or a connected phone; needs the Android SDK and NDK
```

iPhone needs iOS 17.4 or later. The Mac needs macOS 15 or later and Apple silicon. Android needs version 9 or later, 64-bit ARM and Vulkan 1.1.

The app id is `com.tood`. To ship your own build, change it in `ios/`, `android/` and `mac/`.

## Sync server

The server is optional; without it, the tasks stay on the phone. To run your own in your Cloudflare account:

```sh
brew install lld              # Blood needs its wasm-ld
wrangler login
./cloud/deploy.sh             # builds, tests on this Mac, then publishes
./cloud/pair.sh               # copies the line that connects a phone
```

In the app, open Settings, tap **Connect a server** and paste the line.

To sign in on other devices without the token, tap **Set a username and password** on a connected phone. The other device then needs the server's address, the username and the password. Each device gets its own key, and gives it back when you disconnect. A new password signs the other devices out. The server keeps only hashes of the password and the keys, and makes everyone wait after five wrong tries in a row.

`deploy.sh` makes an access token on its first run. The token and the server's address are kept in `~/Library/Application Support/TooD`, outside this repository. Anyone with the token can read and change the whole list, so keep it private. A server holds one person's list.

### API

Send the token, or the key from `/v1/login`, as `Authorization: Bearer …`. Bodies are JSON.

| Call | What it does |
|---|---|
| `GET /v1/tasks`, `POST /v1/tasks` | List or add tasks |
| `POST /v1/quick` | Add a task from a typed line, `{"text": "…", "today": 20812}` |
| `PUT /v1/tasks/{id}`, `DELETE /v1/tasks/{id}` | Change or delete a task |
| `POST /v1/tasks/{id}/complete` | Complete a task |
| `GET /v1/projects`, `POST /v1/projects`, `DELETE /v1/projects/{id}` | Projects |
| `GET /v1/sections`, `POST /v1/projects/{id}/sections`, `DELETE /v1/sections/{id}` | Sections |
| `POST /v1/login` | Sign in with `{"name": "…", "password": "…"}`; gives `{"token": "…"}`. Needs no token |
| `POST /v1/password`, `DELETE /v1/password` | Set the username and password, or turn them off |
| `POST /v1/logout` | Give a device's key back |
| `POST /v1/sync` | What the app uses: sends changes and gets news |

Days are counted from 1 January 1970, so 20812 is 25 December 2026.

## Where things are

| Path | What is in it |
|---|---|
| `core/` | Tasks, dates, quick add and merging; no screen and no network |
| `*.blood` | The app: pages, calendar, settings, reminders, sync rules |
| `ios/`, `android/`, `mac/` | What connects the app to each device, and the build scripts |
| `api/` | The HTTP API, without a database |
| `cloud/` | The Worker around the API; tasks are in a Durable Object's SQLite |

## Limits

- On iPhone, TooD also syncs when you leave it, and now and then while it is closed, when iOS allows it. On Android it syncs only while it is open.
- On the Mac: ⌘N adds a task, ⌘1 to ⌘4 change the page, ⌘, opens Settings and ⌘R syncs. Closing the window leaves TooD running and syncing once a minute; its Dock icon brings the window back, and ⌘Q quits.
- There are no shared lists, comments or attachments.
- Blood labels its cryptography as unaudited. Here, HTTPS and the token check are done by the phones and Cloudflare, not by Blood.
