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
- **Send a copy** shares a trip as a file. It's a copy: later edits don't follow it. Confirmation codes stay out unless you include them.
- **Share live** moves a trip to your Hermes server:
  - You become its admin.
  - You can invite the others by email.
  - Files on plans are uploaded.

  People without an email are left off for now, since people join server trips by invitation.
- **Add the sample trip** adds the sixteen-day Japan trip to play with.

Trips are saved in Application Support after every edit, with files attached to plans kept beside them (`HermesSync/LocalTrips.swift`).
Settings (the gear) hold your name, the theme, the clock and the optional server.

The trip file format is the server's import and export format (`hermes import trip.json` takes the same file).

## What it does

- **Trips list** shows trips that are on now, coming up and past, with the route and a day strip. Trips on this phone and trips on your server are listed together.
- **Calendar**:
  - Drag a plan with a long press, including from one day to another.
  - Resize the open plan from its handle.
  - Double-tap empty time to add a plan there.
  - Pinch to zoom.
  - Drag ideas from the Unplanned list onto the calendar.
  - It shows travel time between plans, connections that are too tight, overlaps, and the hotel for each night.
- **Plans**: edit the title, category, day, time, length, place (with a map and opening hours), booking, notes, link, cost, votes and files (photos and documents, opened with Quick Look).
- **Bookings** keep their confirmation codes private. The server only sends a code to the people on that booking.
- **Getting there**: set the travel between two plans by hand, or (on a server with AI) ask the trip's AI.
- **Adding plans**:
  - On a server, search for a real place; suggestions come from Google, through the server.
  - The site owner can also paste a confirmation and let the server's AI fill in the form.
- **Live** (server trips): other people's edits arrive as they happen (server-sent events). Undo and redo cover your own edits.
- **Offline**: trips on the phone need nothing. Server trips are cached; edits made offline are queued and sent when you're back.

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
    Sharing/                 paste or import a trip, send a copy, share live, trip and people
    Resources/               the sample trip, and TripFileGuide.md (the instructions for Claude)
    Trip/                    the trip: layouts, calendar, list, today, plan, composer, travel, files
    Design/                  category colors and symbols, formatting, posture
  Packages/
    HermesCore/              model types and planning logic, ported from design/src (time, zones, hours,
                             money, settings, model, dayzones, journey, trips), with the web app's tests;
                             the trip file reader and writer (TripFile)
    HermesSync/              API client, event stream, TripStore (edit, undo, offline queue, live updates),
                             trips on the phone (LocalTrips), moving a trip to a server (Publish)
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

## Before shipping

- Set the development team and a real bundle identifier. The project uses the placeholder `app.hermes.trips`.
- Add an app icon to `Hermes/Assets.xcassets/AppIcon.appiconset`.
