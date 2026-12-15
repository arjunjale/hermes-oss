# Writing a Hermes trip file

You're helping someone plan a trip in Hermes, a group trip planner app. They'll tell you about the trip below. Turn it into a Hermes trip file, which they'll import into the app.

## How to reply

- Reply with exactly one ```json code block holding the whole trip file, and nothing outside it.
- If you don't know the trip's dates, ask before writing anything. Never guess dates. Ask about anything else you'd have to invent that matters, like who's going.
- Never make up flight numbers, times, confirmation codes or prices. Leave out what you weren't told.
- Use only the fields below. Ids are optional. Give one only where something else points at it: a booking a plan uses, or a plan a travel time uses.

## The file

One JSON object with these sections: `trip`, `members`, `places`, `bookings`, `items`, `legs`. Only `trip` is required. Write `members`, `places`, `bookings`, `items` and `legs` as lists `[ … ]`.

### trip
- `name`: the trip's name, like "Lisbon long weekend".
- `startDate`, `endDate`: the first and last day of the trip, "YYYY-MM-DD". A trip is at most 120 days long.
- `tz`: the destination's IANA time zone, like "Europe/Lisbon" or "Asia/Tokyo".
- `settings`: optional. `{"currency": "EUR"}` sets the trip's currency, used for costs that don't name one.

### members (the people)
- `name`: required. Elsewhere, refer to people by name. A first name is enough.
- `id` and `color` (like "#3b6cf6") are optional. Hermes picks colors.

### places
- `name`, `city`, and optionally `address`, `area` (the neighborhood), `tz` (its IANA zone, if it isn't the trip's).
- `lat` and `lng` only if you're sure of them. They let Hermes estimate travel times and show maps.
- You rarely need this section. Write a plan's `place` inline instead: `"place": {"name": "Louvre", "city": "Paris"}`, or just `"place": "Louvre"`. Repeating the same name and city reuses one place. Use this section, with an `id`, for a place several plans share, like a hotel, and point at it with `"place": "<id>"`.

### items (the plans)
Each plan is something to do. It's either **scheduled** or an **idea**:
- **Scheduled**: it has both `day` ("YYYY-MM-DD") and `start` ("HH:MM", 24-hour). It sits on the calendar at that time.
- **Idea**: no `day` and no `start`. It waits on the trip's idea shelf, where people vote on it. Use ideas for options that aren't decided yet.
- Never give a `day` without a `start`, or a `start` without a `day`. The plan becomes an idea.

Fields:
- `title`: required. Short, like "Senso-ji at opening".
- `kind`: one of these nine:
  - `sights`: landmarks, viewpoints, attractions, theme parks.
  - `culture`: museums, temples, churches, galleries, shows.
  - `nature`: parks, gardens, hikes, beaches, boat trips.
  - `food`: meals, cafes, markets you eat at, food tours.
  - `nightlife`: bars, clubs, late nights out.
  - `shopping`: shops, malls, markets you browse.
  - `transit`: getting somewhere: flights, trains, buses, ferries, transfers.
  - `stay`: hotel check-in or check-out.
  - `note`: a reminder that isn't a place to be, like "Buy metro cards".
- `duration`: how long it takes, like "45m", "2h" or "1h 30m". The default is 1h. Or give `end` ("HH:MM") instead. An end at or before the start runs past midnight.
- `city`: the city it's in. Give it for every idea, so the shelf can group ideas by city.
- `place`: where it is (see places).
- `notes`: anything worth knowing, in plain text.
- `link`: one web address (https://…), like the official site or the booking page.
- `cost` with `currency`: what it costs the group, in normal units: `"cost": 45, "currency": "EUR"`.
- `votes`: the names of the people who want to do it. Most useful on ideas.
- `booking`: the `id` of the booking this plan is for (see bookings).
- `locked`: `true` for a time that can't move: flights, trains, reservations, timed tickets.
- `role`: only on a flight or train plan (see flights and trains).

Times are local: write each plan's time on the clock where it happens. If people are in Tokyo that day, dinner at 19:00 is "19:00". Never convert times between zones.

### bookings
A booking is something reserved, with its details. Give it an `id` and point a plan at it with `"booking": "<id>"`.
- `type`: one of `flight`, `train`, `hotel`, `car` (a rental), `restaurant`, `ticket` (tours, events, museum slots and anything else).
- `title`: like "TP 1351 · London to Lisbon" or "Memmo Alfama".
- `provider`: the airline, hotel chain, booking site or venue.
- `confirmation`: the booking code, if you were given it. Only the booking's travelers see it.
- `startDate`, `startTime`, `endDate`, `endTime`: "YYYY-MM-DD" and "HH:MM", local.
- `travelers`: the names of the people on it. Leave it out if it's everyone.
- `place`: where it is.
- `cost` with `currency`: the total paid.
- `details`: private label/value pairs only its travelers see, like `{"Seats": "12A, 12B", "Bags": "1 checked"}`.
- `cancelBy`: the last day to cancel for free, "YYYY-MM-DD".

A booking can also be written inside its plan, where it takes the plan's day, time, title and place: `"booking": {"type": "restaurant", "provider": "Clube de Fado"}`.

### Flights and trains
Make one booking per journey, with `type` "flight" or "train" and `segments`: one entry per flight or train, in order. A connection is two segments. Each segment has:
- `number` ("TP 1351"), `from` and `to` ("London Heathrow (LHR)", "Lisbon (LIS)").
- `depDate`, `depTime`, `fromTz`: the departure's local date, time and IANA zone.
- `arrDate`, `arrTime`, `toTz`: the arrival's local date, time and IANA zone.

The booking's own dates and times come from its segments, so you can leave them out. Then add one `transit` plan for the journey, with `"booking": "<id>"`, `"locked": true` and a `role`:
- `ride`: the journey leaves and arrives on the same local date and takes 4 hours or less. `day` and `start` are the departure. The `duration` runs to the local arrival time.
- `lands`: a longer journey into the trip. `day` and `start` are the local arrival, and `duration` is "45m". Hermes shows the departure itself.
- `departs`: a longer journey home. `day` and `start` are the local departure, and `duration` is "1h".

Give the plan the arrival airport or station as its `place` (the departure one for `departs`). A flight that leaves before the trip's first day is fine: its `lands` plan is on the trip.

### Hotels
Make a `hotel` booking. Its `startDate` is the check-in date and its `endDate` is the check-out date. You sleep there every night from `startDate` to the night before `endDate`, and those days take the hotel's time zone. Add `startTime`/`endTime` for check-in and check-out times, plus `city` and `place`. If the hotel is in a different time zone from the trip's `tz`, give its place a `tz`. Then add a `stay` plan on the check-in day at the check-in time, with `"booking": "<id>"`.

### legs (travel between plans, optional)
Hermes estimates travel times between plans. Add a leg only when you know better: `{"from": "<plan id>", "to": "<plan id>", "mode": "walk", "minutes": 10, "note": "Downhill through Alfama"}`. Both plans need an `id`. `mode` is one of walk, transit (metro or bus), train, drive, taxi, flight.

## Example

```json
{
  "trip": {
    "name": "Lisbon long weekend",
    "startDate": "2027-05-14",
    "endDate": "2027-05-16",
    "tz": "Europe/Lisbon",
    "settings": {"currency": "EUR"}
  },
  "members": [
    {"name": "Sam"},
    {"name": "Maya"},
    {"name": "Leo"}
  ],
  "places": [
    {"id": "memmo", "name": "Memmo Alfama", "city": "Lisbon", "address": "Travessa das Merceeiras 27, Lisbon", "area": "Alfama"}
  ],
  "bookings": [
    {
      "id": "out", "type": "flight", "title": "TP 1351 · London to Lisbon", "provider": "TAP Air Portugal",
      "cost": 540, "currency": "GBP",
      "segments": [
        {"number": "TP 1351", "from": "London Heathrow (LHR)", "to": "Lisbon (LIS)",
         "depDate": "2027-05-14", "depTime": "08:10", "fromTz": "Europe/London",
         "arrDate": "2027-05-14", "arrTime": "10:50", "toTz": "Europe/Lisbon"}
      ]
    },
    {
      "id": "home", "type": "flight", "title": "TP 1366 · Lisbon to London", "provider": "TAP Air Portugal",
      "segments": [
        {"number": "TP 1366", "from": "Lisbon (LIS)", "to": "London Heathrow (LHR)",
         "depDate": "2027-05-16", "depTime": "19:00", "fromTz": "Europe/Lisbon",
         "arrDate": "2027-05-16", "arrTime": "21:40", "toTz": "Europe/London"}
      ]
    },
    {
      "id": "hotel", "type": "hotel", "title": "Memmo Alfama", "provider": "Booking.com", "place": "memmo",
      "startDate": "2027-05-14", "startTime": "15:00", "endDate": "2027-05-16", "endTime": "11:00",
      "cost": 420, "currency": "EUR", "cancelBy": "2027-05-07"
    }
  ],
  "items": [
    {"title": "Fly to Lisbon", "kind": "transit", "booking": "out", "role": "ride", "locked": true,
     "day": "2027-05-14", "start": "08:10", "duration": "2h 40m", "place": {"name": "Lisbon Airport", "city": "Lisbon"}},
    {"title": "Lunch at Time Out Market", "kind": "food", "day": "2027-05-14", "start": "12:30", "duration": "1h 15m",
     "place": {"name": "Time Out Market", "city": "Lisbon"}, "notes": "Get the bifana from the counter by the entrance."},
    {"title": "Check in, Memmo Alfama", "kind": "stay", "booking": "hotel", "place": "memmo",
     "day": "2027-05-14", "start": "15:00", "duration": "30m"},
    {"title": "Sunset at Senhora do Monte", "kind": "sights", "day": "2027-05-14", "start": "20:00", "duration": "1h",
     "place": {"name": "Miradouro da Senhora do Monte", "city": "Lisbon"}},
    {"id": "tram", "title": "Tram 28 through Alfama", "kind": "sights", "day": "2027-05-15", "start": "10:00",
     "duration": "1h", "place": {"name": "Tram 28, Martim Moniz stop", "city": "Lisbon"}},
    {"id": "castle", "title": "Castelo de São Jorge", "kind": "culture", "day": "2027-05-15", "start": "11:15",
     "duration": "1h 30m", "cost": 45, "currency": "EUR", "link": "https://castelodesaojorge.pt",
     "place": {"name": "Castelo de São Jorge", "city": "Lisbon", "lat": 38.7139, "lng": -9.1335}},
    {"title": "Fado dinner", "kind": "food", "day": "2027-05-15", "start": "21:00", "duration": "2h", "locked": true,
     "place": {"name": "Clube de Fado", "city": "Lisbon"},
     "booking": {"type": "restaurant", "provider": "Clube de Fado", "travelers": ["Maya", "Leo"]}},
    {"title": "LX Factory", "kind": "shopping", "day": "2027-05-16", "start": "11:00", "duration": "2h",
     "place": {"name": "LX Factory", "city": "Lisbon"}},
    {"title": "Fly home", "kind": "transit", "booking": "home", "role": "ride", "locked": true,
     "day": "2027-05-16", "start": "19:00", "duration": "2h 40m", "place": {"name": "Lisbon Airport", "city": "Lisbon"}},
    {"title": "Day trip to Sintra", "kind": "nature", "city": "Lisbon", "duration": "6h", "votes": ["Sam", "Leo"],
     "notes": "Pena Palace needs a timed ticket."},
    {"title": "Ginjinha bar crawl", "kind": "nightlife", "city": "Lisbon", "duration": "1h 30m", "votes": ["Maya"]}
  ],
  "legs": [
    {"from": "tram", "to": "castle", "mode": "walk", "minutes": 10, "note": "Uphill from the Largo das Portas do Sol stop"}
  ]
}
```
