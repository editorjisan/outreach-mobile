# Editor Jisan Outreach — Android app (24/7 sender)

A native Flutter app with an Apple/Cupertino UI that stays in sync with the Mac portal through Supabase.
When the Mac is off, the phone sends the scheduled emails and checks for replies.

## What it does
- **Today**: sync dot (green/orange/red), who is sending right now (Mac or phone), today's limits, what's next.
- **Compose**: write a new email, pick the country, choose the sender, review one random version of every follow-up (🔀 to shuffle), then schedule.
- **Schedule**: everything waiting, with your time and their time. Failed sends can be retried.
- **People**: who replied (push notification), where everyone is in the sequence, stop a sequence.
- **Settings**: paste the setup code from the Mac, Worker mode (Auto / Mac only / Phone only), sender accounts, battery "no limits", test mode.

## Same rules as the Mac (ported from `src/services/*.js`)
- Same thread: step 0 sets the first Message-ID. Every follow-up uses `Re: <subject>`, plus `In-Reply-To` and `References` and the same signature and inline images.
- Sends only between 9:00 and 11:30 AM in the recipient's timezone, skips weekends and country holidays, and otherwise moves the email to the next good slot.
- Follows the daily limits (new emails, follow-ups, total; counted across BOTH devices) and waits a random 3–7 minutes between sends.
- Checks IMAP every 10 minutes and again right before any follow-up. A reply stops the remaining follow-ups (`cancelled_reply`) and sends a notification.
- After each send, the later follow-ups are planned again from the real send date.
- **No duplicates:** the phone calls `claim_step()` in Supabase before every send. Only one device can win a claim.

## Background engine
- `flutter_background_service` runs as a foreground service with `foregroundServiceType="dataSync"` and starts again after a reboot (BootReceiver).
- Each light cycle runs every 75 seconds (heartbeat and queue). IMAP runs every 10 minutes, and only while the phone is the sender.
- `targetSdk` is 34 on purpose. Android 15 limits dataSync services to 6 hours a day for apps that target 35 or higher.
- Settings → "Battery: no limits" asks Android to ignore battery optimization for the app.

## Build
```bash
./scripts/build_android_apk.sh   # from the project root → ~/Desktop/editor-jisan-outreach-v3.0.0.apk
```
Signing key: `android/app/outreach-release.jks` with `android/key.properties`. Keep both files: later versions must be signed with the same key to install over the old app.
