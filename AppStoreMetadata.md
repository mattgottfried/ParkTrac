# ThrillTrack — App Store Metadata

## App Name
ThrillTrack

## Subtitle (30 chars max)
Disney & Universal Wait Times

## Description (4000 chars max — paste this into App Store Connect)

Skip the guesswork and get back to the fun.

ThrillTrack gives you live ride wait times, smart planning tools, and personal tracking for Walt Disney World and Universal Orlando — all in one app built for real park fans.

**Live Wait Times**
See every attraction's current wait time on an interactive map with color-coded pins. Green means go — red means come back later. Filter by park, search by name, or flip to the Shows tab to catch live entertainment schedules. The map auto-zooms to whichever park you're standing in.

**Smart Day Planner**
Build your day in minutes. The Smart Planner picks the optimal ride order based on predicted wait times and locks your show times in place. Add Lightning Lane return windows with a 10-minute notification before they close. Drag and reorder your plan on the fly.

**Personal Stats & History**
Log every ride with "Rode It!" Track which parks you visit most, your all-time ride count, and your top attractions. The Wait Accuracy tracker compares the posted wait time to how long you actually waited — so you'll know which rides always lie.

**Bucket List**
Work through every restaurant and hotel at both resorts. Rate each one, track your visits, and watch your progress grow. Every party member gets their own rating, so you'll always remember who loved it (and who didn't).

**Annual Pass Tools**
Set your pass tier, see your upcoming block-out dates on a crowd calendar, and track exactly how much your pass has saved you in gate tickets, dining discounts, and merch savings.

**Crowd Calendar**
See predicted crowd levels for any date up to a year out. Tap a day to get arrival advice tailored to how busy it'll be.

**More**
- Character meet locations and typical times
- Height checker for every ride
- Spending tracker by category (food, merch, Lightning Lane)
- Park hours for every park, every day
- AP perks & discount tracker

ThrillTrack is built for families and park enthusiasts who want to spend less time waiting and more time doing.

## Keywords (100 chars max — comma separated, no spaces after commas)
disney world,universal orlando,wait times,theme park,ride times,disney,universal,park map,crowd

## Support URL
(Needs an http:// URL — easiest options:)
- GitHub repo: https://github.com/YOUR_USERNAME/thrilltrack (make a public repo and use the URL)
- Or create a free page at https://thrilltrack.carrd.co with a contact form
- Or use a GitHub Gist for support info: https://gist.github.com/YOUR_USERNAME/...

## Privacy Policy URL
(Same options — paste the Gist URL from the template below. Gist URLs start with https://)

---

## Privacy Policy Template (paste into a GitHub Gist at gist.github.com)

**ThrillTrack Privacy Policy**
Last updated: January 2027

ThrillTrack ("the App") is a personal utility app for tracking theme park wait times and visits. It has no accounts, no ads, no analytics and no tracking.

**What stays with you**
Ride logs, ratings, photos, spending, plans, reservations, passes, guests and your saved parking spot are stored on your device. If you use iCloud, they also sync through your own iCloud account, where we can't see them. The photo of your parking row sign, recorded wait times and step counts stay on the device.

**Location**
Your location is used on your device to center the map, estimate walking times and save where you parked. It is not sent to us, except for what is described under Help Map This Lot if you turn that on.

**Instant Alerts (off until you turn it on)**
To notify you while the App is closed, our alert server stores:
- a random ID for your installation and your device's push notification address
- your time zone
- what you asked to be alerted about: the rides, parks, times, wait limits, event nights and Epic Universe days
- for wait alerts, whether you use DAS, AAP or RAP (disability access passes), because the alert tells you how to use it
- for Epic Universe days, the names you gave the people going, because the alert says who it is for

It is used only to send your alerts. Turning Instant Alerts off deletes it. It is also deleted after 30 days without the App contacting the server, once none of your alerts are still running.

**Help Map This Lot (off until you turn it on)**
When you save a parking spot with its row, the App sends its precise location, lot, section and row. No name, ID, note or photo is sent with it, and we can't tell who sent it. We keep it for 90 days. Other users receive only the average position of a row, and only once at least three saves have been received for it. Because we can't tell which saves are yours, we can't delete them individually; they are gone after 90 days.

**Other services the App contacts**
These receive what is needed to answer a request, and your IP address as any website does. They are not sent your name, your location or your IDs.
- Our own server (hosted by Deno Deploy): wait times, wait history, and bus times for the hotel you choose in Settings
- themeparks.wiki: wait times, shows and park hours
- parkypass.com (Parky): Epic Universe availability for the dates you're watching
- open-meteo.com: weather at the resort
- Apple: maps, iCloud and push notifications, under Apple's privacy policy

**Changes**
We will update this page before the App starts collecting anything else.

**Contact**
mattgottfried@outlook.com

---

## App Store Connect — Privacy Nutrition Labels

The same answers as `ParkTrac/PrivacyInfo.xcprivacy`; change both together. For every type: Used for tracking: No. Purpose: App Functionality only.

| Data type (App Store Connect) | Linked to identity | Why |
|---|---|---|
| Location → Precise Location | No | Help Map This Lot, opt-in; sent without any ID |
| Identifiers → Device ID | Yes | Instant Alerts, opt-in: push address and random installation ID |
| User Content → Other User Content | Yes | Instant Alerts: what you asked to be alerted about |
| Sensitive Info | Yes | Instant Alerts: whether you use DAS, AAP or RAP (a disability access pass) |
| Contact Info → Name | Yes | Instant Alerts: names on an Epic Universe watch |

"Linked" is Yes for Instant Alerts because everything is stored together under one device's push address, even though there is no account.

Not collected, so don't tick: Usage Data, Diagnostics, Advertising Data, Purchases, Photos, Health & Fitness (steps are read on the device and never sent).

### To do by hand (not possible from this repository)
1. App Store Connect → App Privacy: replace the published answers with the table above. Remove Usage Data, and Third-Party Advertising as a purpose. Earlier versions of this file listed them for AdMob, which the App no longer contains.
2. Publish the privacy policy above at the Privacy Policy URL **before** releasing this version. The May 2026 text says location is never stored or shared and doesn't mention the alert server or parking rows.
3. App Store Connect → In-App Purchases: if "Remove Ads" (`com.mattgottfried.parktrac.removeads`) was ever created, remove it from sale. The App has no purchases.
4. If the age rating or review notes mention ads, take that out.

---

## Age Rating Questionnaire Answers
- Made for Kids: No
- Cartoon/Fantasy Violence: None
- Realistic Violence: None
- Sexual Content: None
- Nudity: None
- Horror/Fear: None
- Mature/Suggestive Themes: None
- Gambling: None
- Medical/Treatment Info: None
- Alcohol/Tobacco/Drugs: None
→ Result: 4+

---

## Categories
Primary: Travel
Secondary: Utilities

---

## Pricing
Free, no ads and no in-app purchases

---

## Screenshots Needed (take from Xcode Simulator)
In Xcode: open the iPhone 17 Pro Max simulator, run the app, then
use the simulator's File → Save Screen (Cmd+S) for each screen.

Recommended 5 screens:
1. Wait Times map with ride pins visible (expand the bottom panel)
2. Ride detail sheet (tap any ride — shows wait time, predictions, Rode It button)
3. Smart Planner result (My Day tab → wand icon → pick some rides → Build My Schedule)
4. Stats view (Stats tab — shows restaurant progress, crowd calendar)
5. Bucket List (restaurants with ratings)

Size required: 1320 × 2868 px (iPhone 17 Pro Max gives this automatically)

---

## Upload Steps
1. Open Xcode → Window → Organizer
2. Select the ThrillTrack archive → Distribute App
3. Choose App Store Connect → Upload
4. Let Xcode sign and upload the build
5. In App Store Connect, go to your app → + next to Build
6. Select the uploaded build
7. Fill in all metadata above
8. Submit for Review
