# Vision

Planning a trip with friends normally sprawls across a group chat, a Google Doc, a spreadsheet and 40 confirmation emails. Hermes puts it all on **one board you drag around together**: ideas, the day-by-day plan and the bookings that anchor it.

The design bar is **clean and ordered**. Every block sits on a grid, motion is smooth, and nothing feels like a messy whiteboard.

## The board (core interaction)

- **Columns = days, vertical axis = time of day.** Laid out like a week calendar, scrolling horizontally for long trips.
- **Blocks** are plans (activity, food, transit, note).
  - Drag a block to move it, drag its edge to resize it. Blocks snap to 15 minutes.
  - Multi-select and drag a group.
  - Keyboard: arrows nudge, `[`/`]` shift a day.
- **Unplanned** (top of the left panel): plans that don't have a day yet, ranked by votes.
  - Drag an idea onto a day to schedule it, or drag a block back to unschedule it.
  - Unplanned plans could later be grouped by city, neighbourhood or tag.
- **Layout animation:** when something moves, its neighbours slide out of the way instead of jumping.
- **Zoom levels:**
  - Trip: every day as a compact strip.
  - Day: the hour grid.
  - List: a mobile-friendly linear itinerary.

## Bookings anchor the board

- **First-class booking types:** flight, hotel, train, car, activity ticket, restaurant reservation.
- **Flights and timed tickets** become **locked** blocks that can't be dragged.
- **Hotels** become a **shaded band** behind their nights, with check-in and check-out marks.
- **Time zones:** each day knows its time zone, and a flight visibly crosses from one to the next.
- **Booking card** fields: confirmation number, who's on it, cost, cancellation deadline, and the attached PDF or email.

## Smart gaps

- **Travel time:** between consecutive blocks it inserts the travel time (walk, transit or drive).
- **Warnings:**
  - The gap turns red if the next block is unreachable in time.
  - Opening hours are flagged ("closed Mondays").
  - Overlapping blocks are flagged.

## Map

- **Split view:** the board and a map side by side.
- **Linked hover:** hovering a block pulses its pin, and hovering a pin highlights its block.
- **Daily route:** each day's route is drawn in that day's colour.
- **Drag a pin** from the map onto a day to schedule it.

## Multiplayer

- **Presence:** avatars and live cursors, plus notes like "Sam is moving Louvre".
- **Undo and history:** every change is an op in a log, which gives unlimited undo and a slider to replay the trip's history.
- **Voting:** thumbs on ideas, plus quick polls ("dinner: A or B").

## Insane tier

- **Email-in:** forward a confirmation to `<trip>@trips.example.com`. The AI parses it and a booking card appears, with the PDF attached.
- **AI co-planner:** ask "fill Thursday afternoon near the hotel, with a rain backup". The answer arrives as **ghost blocks** that you accept by dragging them in.
- **Expenses:** split costs and tie them to bookings. Shows who owes whom.
- **Trip mode:**
  - An offline PWA with "Now / Next / leave by 14:20" and weather per day.
  - An ICS calendar feed per trip.
  - A PDF export of the itinerary.
- **Packing list** that knows the weather and the activities.
- **Recap:** after the trip, pull matching photos from Immich into a day-by-day recap.

## Tiers

| Tier | Scope |
|---|---|
| **MVP** | Board (drag, resize, shelf), bookings (manual entry), email sign-in (Cloudflare Access), admin, live sync |
| **v1** | Map, travel-time gaps, warnings, history/undo, voting, list view and mobile |
| **Insane** | Email-in, AI co-planner, expenses, trip mode PWA, ICS/PDF, Immich recap |
