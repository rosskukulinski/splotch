# Getting Splotch onto your iPads

Splotch isn't on the App Store. It's built for families who would rather spend $0
and an hour of setup than pay a coloring-app subscription. There are three ways to
install it. Over-the-air (OTA) installs with [`scottwater/ota`](https://github.com/scottwater/ota)
are the recommended one once you have more than one iPad or don't want to plug
devices into a Mac.

| | Cost | Each build runs for | Needs the iPad plugged in? |
|---|---|---|---|
| **Xcode, free Apple ID** | $0 | 7 days | Yes, every reinstall |
| **Xcode, paid developer account** | $99/yr | ~1 year | Yes, every reinstall |
| **OTA with `ota` (recommended)** | $99/yr + a domain on Cloudflare (R2 free tier is plenty) | ~1 year | No: tap *Install* in Safari |

The build lifetime comes from the development provisioning profile embedded in the
app. Splotch reads that date and shows it under **Grown-up Settings → Works
until**. It also puts a reminder banner on the home screen three weeks before the
build stops launching. Re-publishing before then keeps everything working. Kids'
pictures are stored on the iPad and survive updates.

## What you need

- An [Apple Developer Program](https://developer.apple.com/programs/) membership
  for the OTA route. Development signing is what lets `ota` skip TestFlight and App
  Review.
- A Mac with **full Xcode** (16 or newer, for Swift 6), signed in to that Apple account
  (Xcode → Settings → Accounts). The Command Line Tools alone can't archive iOS apps.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- For OTA: a [Cloudflare](https://dash.cloudflare.com/) account with R2 enabled, a
  domain managed in Cloudflare DNS, and Node 22.12+.

## 1. Configure the project

```sh
git clone https://github.com/<you>/splotch && cd splotch
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Edit `Config/Local.xcconfig` (it's gitignored):

```
DEVELOPMENT_TEAM = ABCDE12345      // developer.apple.com → Membership details
BUNDLE_ID_PREFIX = com.yourname    // the app becomes com.yourname.splotch
SPLOTCH_OTA_HOST = ota.example.com // optional; powers "Get the latest version"
```

Then generate the Xcode project:

```sh
make project      # xcodegen generate → Splotch.xcodeproj
```

## 2. Register the iPads

Development-signed apps only run on devices listed in your developer account.

1. Find each iPad's UDID. Connect it to the Mac, select it in Finder, and click the
   line under its name until the UDID appears (right-click to copy). Or use Xcode →
   Window → Devices and Simulators.
2. Add it at [developer.apple.com → Devices](https://developer.apple.com/account/resources/devices/list).
   Xcode also registers a connected device on its own the first time you run a
   build on it.

Add a new iPad later by registering it and then publishing again. The new
build's profile includes it.

## 3. Option A: install straight from Xcode

Open `Splotch.xcodeproj`, choose your iPad as the run destination, and press
**Run**. This also works with a free Apple ID, but that build expires after
7 days. On the iPad, enable **Settings → Privacy & Security → Developer Mode**
when prompted, then restart.

## 3. Option B: over the air with `ota`

### One-time server setup (about 15 minutes)

Follow the [ota README](https://github.com/scottwater/ota#1-deploy-the-ota-server-one-time-setup).
In short:

```sh
git clone https://github.com/scottwater/ota && cd ota
npm install
npx wrangler r2 bucket create ota-app-builds
cp wrangler.example.jsonc wrangler.jsonc   # set routes[0].pattern to your host
npm run deploy
npx wrangler secret put OTA_PUBLISH_TOKEN    # openssl rand -hex 32
npx wrangler secret put OTA_PASSWORD         # recommended: hides the app list
npx wrangler secret put OTA_SIGNING_SECRET   # recommended: independent link-signing key
npm run build && npm link                    # installs the `ota` CLI
ota login                                    # server URL, token, team ID
```

The Worker serves one install page per app (`https://ota.example.com/splotch`)
and signs every manifest and `.ipa` link for an hour. Only devices registered in
step 2 can run the result.

### Publish a build

From the Splotch folder:

```sh
make publish                      # = xcodegen generate && ota publish
ota publish --notes "New dinosaur pages"
```

`ota.json` in this repo already names the project, scheme (`Splotch`) and
configuration (`Release`). `ota` reads your team ID from `Config/Local.xcconfig`.
Each build gets a timestamp build number, so iPadOS always treats it as an update.

### Install on each iPad

1. Open `https://ota.example.com/splotch` in **Safari** and tap **Install**.
2. The first time, opening Splotch shows *Developer Mode Required*. Go to
   **Settings → Privacy & Security → Developer Mode**, turn it on, restart, and
   confirm.
3. Later updates: publish again, then tap **Install** on the same page. A
   grown-up can also use **Grown-up Settings → Get the latest version**.

## Keeping it running

- **About once a year** your developer membership, signing certificate and
  provisioning profile all renew. Publish a fresh build afterwards. The in-app
  expiry date tells you when.
- **Install link expired?** Links last an hour. Reload the page in Safari.
- **"Unable to install"** usually means the iPad's UDID isn't registered, or was
  added after the build was made. Register it and publish again.

## Privacy

Splotch makes no network requests. It has no analytics, accounts or ads. The
only time anything leaves the iPad is when a grown-up passes the parent gate and
uses the share sheet. The OTA server only hosts the app itself and never sees
any artwork.
