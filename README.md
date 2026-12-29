# Calico

Calico is a personal Android finance app for India. The independent Flutter project uses the package ID `com.mhzk.calico` and the Pocket Pop art direction. The ledger starts empty. Cash, bank and wallet accounts are user-defined. Amounts are stored in integer paise.

## Implementation plan

1. **Local account and first entry**. Create a profile and six-digit PIN, name the first account and set its opening balance. Persist each change before showing it. Offer Strict and Lite lock modes and biometric unlock where supported.
2. **Daily tracking**. Record, edit and delete transactions. Add categories and accounts. Share or paste a payment alert for review. Post due monthly repeats on unlock or at midnight. Clamp short months to their last day.
3. **Reports and companion**. Compare monthly income and expenses, drill into a category and filter by account. Calico uses saved entries to answer questions about balances, categories, recent dates and logging streaks. Example questions include “Food spending last month?” and “What did I earn today?”
4. **Backup and device review**. Save a password-protected copy using Android’s document picker, including a connected cloud provider. Restore during setup with the backup password and a new PIN. Test on an isolated emulator and install the development build alongside Finance Playground.
5. **Next iteration**. Review the initial build with the owner. Evaluate opt-in background payment capture with duplicate detection, automatic cloud backup, additional companion poses and richer conversations. Before public distribution, plan release signing, recovery and migrations, independent security review, and broader device and accessibility testing.

## Christmas Equation and action poses

The 3.6-second opening plays once on a cold start, after the app determines whether to show setup or unlock. Tap anywhere to skip. The gold plus becomes a star above an evergreen. The tree and Calico settle into the current screen’s banner. After authentication, **Accounts → Replay opening** returns to Home and plays the sequence into the balance card. Locking ends playback. Reduced motion skips the intro and all reactions.

| User action | Calico’s response |
| --- | --- |
| Unlock or tap the cat | Wave with a raised paw |
| Save income or add an account | Hop with both paws raised and gold sparks |
| Log an expense | Nod twice |
| Edit an entry or add a category | Wink and lift one paw |
| Confirm deletion | Bow briefly |
| Change the report month, category or account filter | Tilt the head and scan the figures |
| Ask about the ledger | Turn toward the answer and gesture |
| Unsuccessful access attempt | Lower the ears and tilt the head |

### Implementation plan

1. Measure the visible banner for the camera destination. Use the same evergreen and seated cat in the last frame and on the page.
2. Keep Calico inside the banner, a section header or the chat card. Trigger finite animations from local events. There are no scheduled visits or walking overlays.
3. Wait for the ledger commit result before reacting to a change. A cancelled or failed save keeps the regular form feedback.
4. Check launch, skip, account setup, re-lock during replay, reduced motion, chat and ledger actions using fictional data.

## Using the app

- **Home** shows the current total across all accounts, monthly totals, and recent entries. Open the **Payment inbox** from the top bar even when it is empty. Tap Calico to wave or the speech icon to ask about the ledger.
- **Activity** can search merchant names and notes. Use the filter button to narrow history by date range, account, category, or amount. Tap a transaction to edit or delete it. Enabling a monthly repeat starts it next month. Manage the source in **Accounts → Monthly repeats**.
- **Reports** shows net cash flow and category shares. Tap the displayed month to jump to a different month and year. Opening balances count toward the account balance only.
- **Accounts** contains account creation, transfers, custom categories, appearance, lock mode, biometrics, encrypted backup, backup verification, payment text import, and intro replay. A transfer moves money between two accounts in one entry and leaves income and expense totals unchanged.
- **Strict** is the default and locks after one minute away. **Lite** keeps Calico unlocked across backgrounding until the app session ends or you use **Lock Calico**. Both modes require authentication on a fresh launch and support the manual lock.
- Turn on **Detect UPI payments from SMS** to draft new UPI payment alerts received by Android. Grant the SMS permission, then open **Payment inbox** to check the proposed amount, date, category and account before saving. Calico keeps only draft details and deduplication identifiers on the device. You can also share or paste a payment message manually.
- Enable **Payment notifications** in Accounts to receive a single notification for pending payment drafts. Tap **Review** to open the latest draft after unlocking. The notification stays active while drafts are pending, with reminders around 10 a.m. and 6 p.m. local time. Android may delay reminders to save battery. Save or ignore the final draft to clear it. Android 14 and later can let you swipe it away on an unlocked device. Calico restores it when you reopen the app if drafts are pending. The notification keeps amounts and merchants private.
- Open **Accounts → Payment app capture** to try the Android notification pilot. Choose Google Pay, Paytm, or PhonePe and grant Android notification access. Calico processes new supported English payment alerts locally and queues drafts for review. Matching UPI references merge SMS and app alerts. Close matches without a shared reference stay separate and display a possible-duplicate warning.
- Add **Add expense** or **Calico quick actions** from the Android home screen’s widget picker. Quick actions also offers **Add income** and **Review payments**. Tap Calico to make it wave. Calico holds a receipt while drafts are pending, and the review button shows the count. Turn on **Accounts → Show spending on widget** to display the current month’s expenses on the home screen, including while Calico is locked.
- Calico automatically offers biometric unlock when you open a locked session with biometrics enabled. You can cancel and unlock with your PIN or choose Use biometrics to retry. Biometric unlock requires an enrolled strong biometric and a per-use Android Keystore operation. After upgrading from the earlier biometric implementation or adding a new biometric, use the Calico PIN and re-enable biometric unlock in **Accounts**.
- Five incorrect PINs start a 30-second cooldown. Further incorrect guesses after each cooldown increase it up to 15 minutes. A restart preserves the deadline. If Android reboots while a cooldown is still recorded, Calico reapplies that delay on the next PIN attempt.
- Keep your backup password separately. A forgotten PIN requires enabled biometrics for access or a previously exported backup for a fresh installation. Each export captures a point in time. Export and verification results appear when you return from Android’s document picker, including on the lock screen if the session expired.

## Development

Use Flutter with the Android SDK. The minimum Android version is 8.0 (API 26). Biometric unlock is available on supported devices from API 28. Run `flutter pub get`, `flutter analyze`, `flutter test`, then `flutter run -d <device-id>`.

The local device bridge uses Android Keystore, AES-GCM, and a private atomic file. Portable backups use a separate password-derived key in the versioned `CAL2` format (PBKDF2-HMAC-SHA256 with 600,000 rounds and header-authenticated AES-GCM) while remaining readable for legacy `CAL1` exports. **Accounts → Verify a backup** checks a backup file without modifying the local ledger. The first build stores one encrypted ledger snapshot and rewrites it for each change. Benchmark larger ledgers before expanding automatic imports. Financial answers are calculated offline from the local ledger. The app has no subscription, remote account service or transaction feed.

## Google Play distribution

The pilot is intended for local installation. Before submitting a Play build, ensure the privacy policy is accessible in the app and the store listing, and complete the Data safety form for the distribution build. The app processes selected payment alerts in the background after opt-in. It keeps draft details on the device and does not upload raw notification or SMS text. User-initiated encrypted exports go to the destination the user chooses. [Google Play User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311)

The manifest requests `RECEIVE_SMS` for automatic SMS drafts. Google Play lists SMS-based money management as an exception subject to review and approval. Declare the permission if seeking that exception. If the Play build does not qualify, remove the permission and automatic SMS intake from that build. Manual share and paste remain available for importing payment text. [Google Play SMS permissions policy](https://support.google.com/googleplay/android-developer/answer/10208820)
