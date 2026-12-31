<img src="docs/images/logo.png" width="128" alt="">

# WiFi Map

Walk your home with an iPhone and get a 3D map of its Wi-Fi: signal on each band, lag, dropouts,
speed, interference from neighbors, and where devices switch between bands or access points.

![The example house, with signal on all three bands](docs/images/example.png)

*This is the built-in example house. Run `make demo` to try it in a browser without a phone.*

## What you can measure

| | iPhone + Mac | iPhone alone |
|---|---|---|
| Lag, dropouts, speed | Yes | Yes |
| Signal on the band you are connected to | 4 readings a second | Through a shortcut you add once (experimental) |
| Signal on the other bands | At each stop | No |
| Neighbors' networks and channel advice | Yes | No |
| Roaming between bands and access points | Yes | With the shortcut |

Use both if you can. iOS does not let apps read signal strength or list nearby networks, on any
iPhone. Having 6 GHz (iPhone 15 Pro and later Pro models, and the iPhone 16 and 17) does not change that.

## What you need

- An iPhone Pro or Pro Max with LiDAR (12 Pro or later) on iOS 17 or later
- A Mac on macOS 14 or later with [Xcode](https://apps.apple.com/app/xcode/id497799835). You need it to install the phone app, even if you then use the phone alone
- [Homebrew](https://brew.sh), then `brew install xcodegen`
- An Apple Account. A free one works

## Install

1. Open Xcode, then Settings, Accounts. Add your Apple Account, click Manage Certificates, then **+**, Apple Development.
2. Download this repository and open a terminal in its folder.
3. Plug in the iPhone, unlock it, and tap **Trust**.
4. On the iPhone, turn on Settings, Privacy & Security, Developer Mode. It restarts.
5. Run `make phone`. If the app will not open, trust yourself under Settings, General, VPN & Device Management.
6. Run `make mac` for the Mac app. Allow location access when asked: macOS hides Wi-Fi names without it.

With a free account the phone app stops opening after 7 days. Run `make phone` again; your house
and walks are kept as long as you keep the `Local.xcconfig` file, which holds the app's ID.

## Map your home

1. Plug the iPhone into the Mac and open WiFi Map on both. Skip the Mac to use the phone alone.
2. Tap **Start a new house scan**, then **Rooms and Wi-Fi together**. Carry the phone in one hand and the open laptop in the other.
3. Scan one room, tap **Finish this room**, and stand still for the Wi-Fi scan (about 14 seconds with a Mac).
4. Tap **Scan another spot** a few times in larger rooms. More spots give a sharper map.
   Orange floor on the small map was missed, and the phone names the nearest such place.
5. Go to the next room and repeat. Do every floor in one go and take the stairs slowly.
6. Tap **All done**. The map is on the Mac and on the phone.

If the floors came out turned against each other, the map lines them up by their walls. **View options** has a switch for it.

A new house scan never replaces an older one. **My scans** lists them all: open, rename or delete one there.

To measure the same house again, tap **Add Wi-Fi readings** and choose the room you are in. Scans made before
the phone saved a view of every room are only recognised in a few places, mostly where the scan ended.

### One band at a time

A device uses one band at a time and apps cannot choose it. For full detail on each band:

1. On your access point, give each band its own Wi-Fi name.
2. Join one of those names on the device that is measuring.
3. Choose that band under **Band to walk**, then walk. The app warns you if the device is on
   another band. On an iPhone alone it cannot always tell 5 from 6 GHz, because they share some channel
   numbers, so there it trusts your choice.
4. Repeat for the others, then choose **All walks together** above the map.

### Roaming

Diamonds mark each place the device switched band; larger orange ones mark a move to another access
point. **Roaming** in the sidebar lists the signal before and after, and any lost pings.

### Signal strength on the phone alone

Open **Set up signal strength** in the app and tap **Add the shortcut**, then **Start it**. From then on
the app starts it before each walk: Shortcuts shows for a moment, then the app comes back. The shortcut reads
the signal and hands it to the app. iOS does not let an app add a shortcut by itself, so that tap is yours.
`make phone` makes and signs the shortcut, which needs a Mac signed in to iCloud. Without that, the app shows
how to make it by hand. This is new, and how often it can read varies.

### USB Wi-Fi adapter (optional)

A USB Wi-Fi adapter on the Mac listens the whole time you walk, so you also get:

- Every network it hears, every few seconds, without stopping
- How much of the time each channel is in use, when the access point says so
- Where the devices in your house are: open the sidebar with the button at the top right and choose **Devices**. The iPhone and the
  Mac you walk with are left out, because they are just as loud wherever you go. You can correct that for each device

Only devices on your own networks are recorded, going by the network name. If a neighbor uses the very same name, theirs count too.

macOS has no drivers for these adapters, so the app runs yours in a small Linux machine.
OrbStack shares your Mac's files with that machine. The scanner itself runs with them hidden, and does not start if it cannot hide them.

1. Install [OrbStack](https://orbstack.dev) with `brew install orbstack` and open it once. It is free for personal use.
2. Plug in the adapter. WiFi Map notices it. Click **Set up**.
3. Wait for "is listening", then walk as usual.

| Adapter | Bands | |
|---|---|---|
| Netgear A6210 | 2.4 and 5 GHz | Tested |
| Netgear A8000, and most others with the MT7921AU chip | 2.4, 5 and 6 GHz | Should work, not tested yet |

If you also use Docker Desktop, OrbStack makes itself the default for `docker`. To undo that, run
`orbctl config set docker.set_context false` and `docker context use desktop-linux`.

## Privacy

Everything stays on your devices. The two apps talk over the cable only, so your floor plan is never
reachable from the Wi-Fi network. The one outside connection is the speed test, which downloads from
Apple's test server and can be turned off. Setting up a USB adapter downloads Linux and its drivers once. The phone's lag test pings your own router.

A USB adapter picks up which devices talk to which access point, never what they say. Only devices on the
networks you named are kept. Everyone else's are dropped before they reach the app.

## For developers

`make test` runs the tests. `tools/fake-phone.py` stands in for the iPhone to test the Mac app.
The reasons behind the design are in [the design notes](docs/superpowers/specs/2026-12-29-wifi-heatmap-design.md).

- macOS repeats old scan results for about 10 seconds after a real scan. The app refuses those,
  which is why stops need spacing.
- `Local.xcconfig` holds your signing team and app ID. It is created for you and ignored by git.
- To bump the release version, change `MARKETING_VERSION` in `project.yml`. The build number and commit fill
  themselves in. Both show at the bottom of the phone's first screen and under **More** on the Mac.
- The 3D view uses [three.js](Viewer/vendor/LICENSE) (MIT), r188. This version comes without minified files, so each copy in
  `Viewer/vendor` was made from the official one with
  `npx esbuild@0.25.0 FILE --minify --legal-comments=inline --outfile=Viewer/vendor/FILE`.

## License

[MIT](LICENSE). The viewer includes [three.js](https://threejs.org), also MIT.
