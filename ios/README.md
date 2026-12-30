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
  - **Flight**: type the number, the airports (a code or a city) and the times. The app knows about 1,900 airports and their time zones, so this works with no connection; others come from Apple Maps. It works out the arrival date and the airline, and offers the flight back.
  - **Paste a confirmation**: copy the email, tap **Paste**, and the form fills in. It's read on the phone by plain rules, not AI, so check it against the email. Emails vary, and it leaves blank what it can't tell.
  - To change a flight, open it and tap **Edit flight…**. Its card moves with it.
- **Adding plans**:
  - On a server, search for a real place; suggestions come from Google, through the server.
  - The site owner can also paste a confirmation and let the server's AI fill in the form.
- **Live** (server trips): other people's edits arrive as they happen (server-sent events). Undo and redo cover your own edits.
- **Offline**: trips on the phone need nothing. Server trips are saved on the phone too; edits made offline are queued and sent when you're back.

For server trips, people and roles, trip settings, share links, the PDF and the admin pages stay in the web app.

## Flights you've taken

The **Flights** tab keeps every flight you've been on, and shows them on a globe.

- **The globe**: spin it with a finger, or leave it and it turns by itself. Routes you fly more are thicker and brighter, and flights still to come are dashed. Tap an airport or a route for its page. The globe button switches between the globe, a globe with names and a flat map, and **▶** plays your flights in order. While they play, drag the timeline to any moment, step a flight at a time, change the speed, or pick which years to play.
- **Flights**: under the trip each was on, with a search that takes places, airlines, planes, seats and dates, and things like `longest this year` or `via Oslo`.
  The square button beside the search lists them without the trips. Hold a flight to edit, share or delete it.
- **Trips** make themselves: a trip runs from leaving home until you're back, and home is worked out from where you spend the days between flights, so it can change over the years. Flights from one Hermes trip stay together, and take its name. The list shows each with the flag of the country it was to, or two flags when there was more than one. A trip's page has its airports with the nights at each, its flights and its pictures. Hold a trip, or tap **…** on its page, to rename it, delete it with its flights, join it with the trip before or after, or start a new trip partway.
- **Airports**: every airport you've been to, by trip, or by how often, how recently or name. An airport's page keeps your **pictures** of it. They go by the day they were taken, so they show on the right trip too. They stay on the phone, made smaller and without the place they were taken, and aren't in what Settings exports.
- **Passport**: distance, time in the air, flights by year and weekday, longest and shortest, a stamp for each country, and your top airports, routes, airlines, planes and seats. Turn it over for the back. The menu at the top shows one year at a time. Each card can be shared as a picture.

There's no live tracking, and no alerts about delays or cancellations.

### Where the flights come from

Tap **+**. Except for one you type in yourself, you see what was found, and tick what to add, before anything goes in the log.

- **My calendar**: finds flights in the calendars on the phone. It only reads. Once it's allowed to, Hermes looks again whenever you open it, or when the calendar changes while it's open: new flights are added, and one that's still ahead is moved or taken out when its event is. Each time there's Undo, and what you've changed by hand stays. **Add by themselves**, under **+**, turns this off.
- **My email**: looks for what airlines and booking sites have sent. Emails are opened read-only and read on the phone, and only the flights are kept. Gmail can use **Sign in with Google**, which lets Hermes read mail and nothing else, once you've [set it up](#sign-in-with-google). iCloud, Yahoo, AOL, Fastmail and other IMAP mailboxes (and Gmail without that setup) use an app password. Either way the key is in the Keychain. Outlook doesn't let apps in this way, so for that save the emails as files.
- **A file, or text you've copied**: exports from Flighty, TripIt, myFlightradar24 and other apps (CSV or JSON), calendar files (`.ics`), saved emails (`.eml`, `.mbox`), or a booking's text. There are also instructions to paste into your own Claude, which can write the file for you.
- **Type one in**: where from, where to and the day is enough.
- **Your trips**: flights booked in a trip appear by themselves, and count once they've left.
- **Flights my phone notices**, under **Add by themselves**: when the phone goes from one airport to another, the flight is added, even if Hermes isn't open. It's off until you turn it on, and needs your location set to **Always**, with Precise Location on. A card at the top of the list says what was added, to keep, edit or remove. See [Noticing flights](#noticing-flights).

Emails and events are read by plain rules, not AI. Anything the app isn't sure of is listed apart, under **Check these**.

The log stays on the phone, in one file. **Settings → Flight log** exports it as a spreadsheet, or whole, to bring back later or to another phone.

Distances are great circles between the airports. If a flight has no times, its length is worked out from the distance. The airport list (`AirportTable.swift`) was made by hand and checked against Apple Maps.

### Noticing flights

iOS tells Hermes when the phone has moved a fair way, going by cell towers and Wi-Fi, and starts it in the background for that if need be. There's no GPS running, and nothing to see. Hermes looks for one airport, then another at least 80 km away, sooner than you could have got there by road or rail. Drives, fast trains and dropping someone off don't count, and nor does an airport the plane passes over on the way down.

- It knows the airports and the day, not the airline, the flight number or the times. If the flight is in your log already it isn't added again, and if a calendar, an email or a trip has it later, that fills it in.
- If the phone wasn't seen at one of the airports (it was off until you got into town, say), it takes the nearest big one, and the card asks you to check.
- It can miss some: a flight under 80 km, or a stop where the phone stayed off.
- It keeps the last place and the last airport or two, in one file on the phone that isn't backed up. There's no history of where you've been, and nothing is sent anywhere. Turning it off deletes the file.

The rules are in `FlightWatch.swift`, tested with made-up journeys. In the simulator, iOS ignores a jump that's faster than a plane, so give it time between two airports: `xcrun simctl location booted start --speed=30 37.894,-121.250 37.894,-121.225` moves about at one.

### Sign in with Google

Gmail only lets in apps Google knows, so the app needs a client ID. Yours is free, and only your own Google account can use it.

1. Signed in to the Google account whose Gmail you want to look through, open <https://console.cloud.google.com/auth/overview/personal>.
   This is Google's Personal mode: no review, and no signing in again every week.
2. Create the project it offers, choose **iOS** as the application type, and enter your bundle identifier (`PRODUCT_BUNDLE_IDENTIFIER` in `Signing.local.xcconfig`).
3. Turn on the Gmail API for that project: <https://console.cloud.google.com/apis/enableflow;apiid=gmail.googleapis.com>.
4. Put the client ID in `Signing.local.xcconfig` and build again:

   ```
   GOOGLE_CLIENT_ID = 1234567890-abcdefg.apps.googleusercontent.com
   ```

**My email** then shows **Sign in with Google**. The app asks for `gmail.readonly` and nothing more (`HermesSync/GoogleMail.swift`).
Google lets an app open about 100 emails a minute, so the first look through a big mailbox takes several minutes.
**Remove this account** also takes the permission back at Google.

### Airline logos

`Assets.xcassets/Airlines` has one per airline code, from [Soaring Symbols](https://github.com/soaring-symbols/soaring-symbols) 0.6.5,
with its version for dark backgrounds where the colors wouldn't show. Five of those are edited here, because it has none that works:
ANA, Vueling and Royal Brunei have their dark letters made white, Gol its gray ring made lighter, and Swiss its cross filled in white.
They're trademarks of the airlines, used here only to show which airline a flight was with, and nobody has licensed them to this project:
its own license doesn't cover them, and an airline that asks for its logo to be taken out should have it taken out.
Without a logo, an airline shows its two letters on its color, so deleting any of them (or the whole folder) is safe.

### Flags

`Assets.xcassets/Flags` has one per country code, drawn from [flag-icons](https://github.com/lipis/flag-icons) 7.10.0
(MIT, [`Licenses/flag-icons.txt`](Licenses/flag-icons.txt)). They're pictures, 192 by 144, rather than its SVGs, because
Apple's SVG drawing gets some of them wrong: the US flag has no stars. WebKit drew these.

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
    App/                     app state, Keychain, noticing flights (AirportWatch)
    SignIn/                  server address, Cloudflare Access sign-in
    Trips/                   trips list, new trip, settings
    Sharing/                 paste or import a trip, send a copy, share live, edit on a computer, trip and people
    Resources/               the sample trip, and TripFileGuide.md (the instructions for Claude)
    Flights/                 the Flights tab: globe, lists, pages, passport, trips, airport pictures, finding flights, pictures to share
    Trip/                    the trip: layouts, calendar, list, today, plan, composer, travel, files
    Design/                  category colors and symbols, formatting, posture
  Packages/
    HermesCore/              model types and planning logic, ported from design/src (time, zones, hours,
                             money, settings, model, dayzones, journey, trips), with the web app's tests;
                             the trip file reader and writer (TripFile), the itinerary as text (TripText),
                             flights (Flights, Airports), reading confirmations (Confirmation),
                             the flight log (FlightLog, FlightTrips, FlightStats, FlightSearch) and what it's filled from
                             (FlightEvents, FlightMail, FlightFiles, FlightWatch)
    HermesSync/              API client, event stream, TripStore (edit, undo, offline queue, live updates),
                             trips on the phone (LocalTrips), server trips saved on the phone (TripCache),
                             moving a trip to a server (Publish), editing on a computer (Link, Web),
                             the flight log's file (FlightBook), airport pictures (AirportPictures), reading a mailbox (MailReader, GoogleMail)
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
