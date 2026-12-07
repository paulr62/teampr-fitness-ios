# Team PR Fitness (native iOS)

Stage 1: test build. Two screens:

- **Health**: checks that this sideloaded build can read Apple Health (weight, body fat, steps, active energy, resting HR, HRV, sleep, workouts). Read-only.
- **Scale**: records everything the "BodyFat Scale1" scale sends over Bluetooth, so its protocol can be decoded.

## Build it (free, GitHub Actions)

1. Create a new GitHub repository, for example `teampr-fitness-ios`. Public gets free Mac build minutes. Nothing personal is in this code: no data and no keys.
2. Upload everything in this folder, including the hidden `.github` folder. Drag the folder contents onto the repo's *Add file → Upload files* page.
3. Open the **Actions** tab. The **Build iOS app** workflow runs on every push. You can also start it from there with *Run workflow*.
4. When it goes green, download the **TeamPRFitness-ipa** artifact. It's a zip; inside is `TeamPRFitness.ipa`.

If the build fails, download the **build-log** artifact and send it to Claude.

## Install it (free Apple ID)

Use **AltStore** with AltServer on your Windows PC, or **Sideloadly**. Install `TeamPRFitness.ipa` with your Apple ID. On the iPhone:

- Turn on *Settings → Privacy & Security → Developer Mode*.
- Trust your Apple ID under *Settings → General → VPN & Device Management*.

With a free Apple ID the app must be refreshed every 7 days. AltStore does this automatically over Wi-Fi while AltServer is running on the PC.

## Test it

1. **Health tab:** tap *Run HealthKit check* and allow every category. Screenshot the result.
2. **Scale tab (at home):**
   1. Fully close the INSMART app.
   2. Step on the scale barefoot and wait for the reading to lock.
   3. Add a note with exactly what the scale's display shows.
   4. Do it once without connecting. Then tap **Connect** on "BodyFat Scale1" and weigh again, adding a note again.
   5. Tap **Share log** and send the text to Claude.
