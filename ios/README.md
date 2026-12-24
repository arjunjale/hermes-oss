# Hermes for iPhone

A native SwiftUI app for Hermes, built for the iPhone Duo (the foldable iPhone) and also
running on any iPhone or iPad.

Trips live on the phone and work with no server and no connection. A Hermes server is
optional: connect one to share a trip live, so the people on it see every change. With a
server the app talks to the same API as the web app (`/api/...`), and needs no server changes
and no new server settings.

## The three postures

| Posture | Screen | What you get |
|---|---|---|
| Closed | Outer screen | **Today** (now, next, when to leave, the rest of the day), **Plan** (the itinerary list: ideas with votes, then each day) and **Day** (a one-day calendar). Plans open as sheets. |
| Open | Inner screen | The itinerary list beside a 1, 3 or 7-day calendar, with the open plan in an inspector. When a plan is open and there isn't room for all three, the list steps aside. |
| Half open | Inner screen, folded | One page each side of the fold: the calendar for the day, and the open plan (or the day's list). The calendar follows the plan you open. |

Open or half open, the arrows at the top of the calendar or the list make it full screen, and the same button brings the other one back. A plan opened from a full-screen view shows beside it until you close it.

The posture comes from SwiftUI's `onHingeChange` and the window's size (`Hermes/Design/Posture.swift`).
The same rules give an iPad, or any resized window, a sensible layout.

## Trips on the phone

- **New trip** asks for a name, dates, a time zone and your name. Add the people coming along from the trip's menu (**Trip and people**).
- **Paste a trip** or **Import a file** adds a trip from a trip file (JSON). Claude can write one:
  1. **Copy instructions for Claude** copies [`Hermes/Resources/TripFileGuide.md`](Hermes/Resources/TripFileGuide.md).
  2. Paste it into Claude and describe the trip.
  3. Paste Claude's whole answer back into Hermes.

  The import is forgiving: it fixes what it can and lists what it changed.
- **Open in Hermes**: a `.json` trip file from AirDrop, Messages, Mail or Files opens as a new trip.
- **Export** sends a trip out of the app, as a copy that later edits don't follow:
  - **Text** is the itinerary for a friend to read: a heading for each day, then what happens when. Copied text has bold headings where the other app shows them. Ideas, notes, costs and codes stay out (`HermesCore/Logic/TripText.swift`).
  - **JSON** is the whole trip as a trip file, for someone with Hermes or for Claude. Confirmation codes stay out unless you include them.
- **Share live** moves a trip to your Hermes server:
  - You become its admin.
  - You can invite the others by email.
  - Files on plans are uploaded.

  People without an email are left off for now, since people join server trips by invitation. The phone's own trip
  goes away only once the live one is saved on the phone in full; if anything didn't make it, both stay.
- **Edit on a computer** opens the trip in a computer's browser over Wi-Fi (see below).
- **Add the sample trip** adds the sixteen-day Japan trip to play with.

Trips are saved in Application Support after every edit, with files attached to plans kept beside them (`HermesSync/LocalTrips.swift`).
Settings (the gear) hold your name, the theme, the clock and the optional server.

The trip file format is the server's import and export format (`hermes import trip.json` takes the same file).

## Editing on a computer

**Edit on a computer**, in a phone trip's menu, gives a link to open on a computer on the same Wi-Fi. The computer
shows the web app's own editor, and edits go both ways as they happen. There's nothing to install, and it needs no
server and no internet.

- The phone is the server (`HermesSync/Link`). It serves the built web app and the part of the `/api` that the editor uses, for that one trip.
- The link holds a private code. You can also type the address and the code. **Make a new link** shuts out every computer that used the old one.
- Keep the app open: iOS stops it about half a minute after you leave it. While a computer is connected the screen stays on. Edits made on the computer meanwhile are sent when the app is back, as long as the tab stays open.
- The connection isn't encrypted, so use it on Wi-Fi you trust. It never listens on mobile data.
- Google place search, the AI features and public links need a real server, so they aren't there.

The web app's files are in `Packages/HermesSync/Sources/HermesSync/Web`. After a change in `design/`, rebuild them (needs Node and pnpm):

```bash
Scripts/build-web.sh
```

## Server trips, saved on the phone

Every trip you're on is saved on the phone in full, opened or not: plans, bookings, people, and files (which
download on Wi-Fi). They're brought up to date whenever the app opens or you pull to refresh (`HermesSync/TripCache.swift`).

- **The server can't be reached, or your sign-in ran out**: trips open and can be edited. Edits are queued and sent later.
- **A trip is gone from the server, or you were taken off it**: your copy becomes a trip on the phone.
- **Make a copy on this phone** (in a server trip's menu) makes a separate trip of your own, named "… copy".
- **Signing out or forgetting the server** asks whether to keep copies or remove them.

What you can't see on the server, such as other people's private booking codes, isn't in the copy either.

### One trip, two copies

The same trip can be on the phone and on the server: you kept a copy when you signed out, or added its file.
The list shows it once (`HermesSync/Copies.swift`, `Trips/VersionsSheet.swift`).

- **They match**: the phone's copy is put away, and its files stay with the server's trip.
- **They don't**: the app lists what's different and asks which one is up to date.
  - **The one on the server**: the phone's copy goes.
  - **The one on this phone**: the server's trip is changed to match, for everyone on it, as one edit you can undo.
    The phone's copy goes once the server has everything. If someone changes the trip while you're choosing, nothing
    is sent and you're asked again.
- **They're different trips** keeps both. The phone trip's long-press menu takes that back.

Two trips count as copies when they share plans, or have the same name around the same dates. What one copy merely
lacks isn't a difference and never takes anything off the server: exports leave out codes and files, and the server hides
other people's codes. What you may not change on the server stays as it is there, and the app says so before you choose.

## What it does

- **Trips list** shows trips that are on now, coming up and past, with the route and a day strip. Trips on this phone and trips on your server are listed together.
- **Calendar**:
  - Hold empty time to make a plan there, and drag to set how long it is. Or tap empty time to mark an hour, adjust it, then tap it.
  - Hold a plan and drag to move it to another time or day. The calendar scrolls at the top and bottom, and turns to the next day when you rest at the side.
  - Hold a plan and let go for its handles, which change its start and end, and to duplicate, unplan or delete it.
  - Booked plans stay put until you unlock them.
  - Swipe sideways for other days, pinch to zoom, and tap a date to see that day alone.
  - Tap a hotel above the days to edit it, or **+ Hotel** on a night that has none.
  - A flight is drawn on the day it leaves, and its card marks where it lands. Each end is in its own local time.
  - Drag ideas from the Unplanned list onto the calendar.
  - Moves, resizes and deletes offer Undo.
  - It shows travel time between plans, connections that are too tight, overlaps, and the hotel for each night.
- **Plans**: edit the title, category, day, time, length, place (with a map and opening hours), booking, notes, link, cost, votes and files (photos and documents, opened with Quick Look).
- **Bookings** keep their confirmation codes private. The server only sends a code to the people on that booking.
- **Getting there**: set the travel between two plans by hand, or (on a server with AI) ask the trip's AI.
- **Adding hotels and flights**: **+** offers **Plan**, **Hotel** and **Flight**, and the list has an **Add a hotel for 3 nights** row wherever nights have no hotel.
  - **Hotel**: type a name and pick it from Apple Maps, which fills in the address and city. The dates start on the nights that have no hotel. Maps gets what you type and roughly where the trip is that night, to rank what's nearby.
  - **Flight**: type the number, the airports (a code or a city) and the times. The app knows about 450 airports and their time zones, so this works with no connection; others come from Apple Maps. It works out the arrival date and the airline, and offers the flight back.
  - **Paste a confirmation**: copy the email, tap **Paste**, and the form fills in. It's read on the phone by plain rules, not AI, so check it against the email. Emails vary, and it leaves blank what it can't tell.
  - To change a flight, open it and tap **Edit flight…**. Its card moves with it.
- **Adding plans**:
  - On a server, search for a real place; suggestions come from Google, through the server.
  - The site owner can also paste a confirmation and let the server's AI fill in the form.
- **Live** (server trips): other people's edits arrive as they happen (server-sent events). Undo and redo cover your own edits.
- **Offline**: trips on the phone need nothing. Server trips are saved on the phone too; edits made offline are queued and sent when you're back.

For server trips, people and roles, trip settings, share links, the PDF and the admin pages stay in the web app.

## Signing in to a server (optional)

In **Settings → Connect a server**, enter the server's address, the one you'd open in a browser. If the server is behind Cloudflare Access, the app shows
Access's own sign-in page in a web view. You enter your email and the code Access sends you,
and the app keeps the resulting `CF_Authorization` token in the Keychain. When the token expires,
the app asks you to sign in again. The app never sees the code; Cloudflare checks it.

Writes send an `Origin` header equal to the server's own address, so they pass the server's
CSRF check without adding anything to `HERMES_ALLOW_ORIGINS`.

## Layout

```
ios/
  Hermes.xcodeproj           the app (iOS 27.1+, iPhone and iPad)
  Hermes/                    SwiftUI views
    App/                     app state, Keychain
    SignIn/                  server address, Cloudflare Access sign-in
    Trips/                   trips list, new trip, settings
    Sharing/                 paste or import a trip, send a copy, share live, edit on a computer, trip and people
    Resources/               the sample trip, and TripFileGuide.md (the instructions for Claude)
    Trip/                    the trip: layouts, calendar, list, today, plan, composer, travel, files
    Design/                  category colors and symbols, formatting, posture
  Packages/
    HermesCore/              model types and planning logic, ported from design/src (time, zones, hours,
                             money, settings, model, dayzones, journey, trips), with the web app's tests;
                             the trip file reader and writer (TripFile), the itinerary as text (TripText),
                             flights (Flights, Airports), reading confirmations (Confirmation)
    HermesSync/              API client, event stream, TripStore (edit, undo, offline queue, live updates),
                             trips on the phone (LocalTrips), server trips saved on the phone (TripCache),
                             moving a trip to a server (Publish), editing on a computer (Link, Web)
  Scripts/build-web.sh       builds the web app into HermesSync, for editing on a computer
```

The planning logic decides lanes, travel gaps, tight connections, time zones and where a flight lands on the calendar.
It is a one-for-one port of the TypeScript the web app uses. Its tests are the web app's tests, so the two
apps agree. When `design/src/*.ts` changes, port the change to `HermesCore/Sources/HermesCore/Logic`,
along with its tests.

## Building and testing

Open `Hermes.xcodeproj` in Xcode 27.2 or later and run the **Hermes** scheme on the iPhone Duo simulator. From the command line:

```bash
xcodebuild -project Hermes.xcodeproj -scheme Hermes -destination 'platform=iOS Simulator,name=iPhone Duo' build
```

The logic and sync tests run on the Mac:

```bash
cd Packages/HermesCore && swift test
```

```bash
cd Packages/HermesSync && swift test
```

`HermesSync` also has end-to-end tests:
- Two clients share a trip, and an edit on one reaches the other.
- A trip from the phone goes live, with its people, bookings, files and travel times.
- A trip nobody opened is saved on the phone with its files, and edits made offline reach the server.
- Two copies that went separate ways are settled with the phone's version, and Undo brings the server's back.
- Edits made while a slow send is under way all arrive.
- A flight, with its card and place, reaches other people whole, and so does changing or deleting it.

They run when `HERMES_TEST_SERVER` points at a local dev server with the demo trip imported:

```bash
cd Packages/HermesSync && HERMES_TEST_SERVER=http://localhost:8100 swift test
```

A local dev server for this needs Go 1.26:

```bash
cd ../server && go build -o hermes . && HERMES_ENV=dev HERMES_DEV_EMAIL=dev@example.com HERMES_OWNER_EMAILS=dev@example.com HERMES_PUBLIC_URL=http://localhost:8100 ./hermes import demo
```

Then run `./hermes` with the same environment, and enter `http://localhost:8100` in the app.
The app's `Hermes-Info.plist` allows plain HTTP only to local addresses.

## Running on your iPhone

Create `Signing.local.xcconfig` next to `Signing.xcconfig` (git ignores it) with your own team and
bundle identifier:

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = app.hermes.trips.ABCDE12345
```

Turn on Developer Mode on the iPhone, then choose it in Xcode and press Run. With a free Apple
account the app stops opening after 7 days; press Run again to renew it. Your trips stay.

## Before shipping

- Set the development team and a real bundle identifier in `Signing.xcconfig`. It has the placeholder `app.hermes.trips`.
