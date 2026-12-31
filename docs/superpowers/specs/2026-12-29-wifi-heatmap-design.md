# 3D Wi-Fi heat map: design

Status: built. Used for a full scan of a two-floor house with a Mac and an iPhone Pro.

## Why

See real Wi-Fi coverage through a two-floor house in a way that looks good,
then use it to decide where to add access points (APs).

## Decisions

| Decision | Reason |
|---|---|
| One pass by default: scan rooms and record Wi-Fi together, phone in one hand, laptop in the other | One trip instead of two. The laptop sits up to an arm's length from the phone, which is finer than the map can show anyway. Later walks reuse the house. |
| Phone and laptop carried together | iOS gives apps no signal strength and no list of nearby networks, on any model; the Mac cannot track position. |
| The phone can also record alone (`Shared/Walk.swift` runs on both) | Lag, dropouts and speed need no Mac. The device is chosen when a walk starts and never changes partway, or one walk would be split across two clocks. |
| Signal on the phone alone comes through a shortcut the user adds | Get Network Details in Shortcuts is the only route open to an app without Apple's private approval. The app never asks for the Wi-Fi entitlement, so a free Apple Account can sign it. |
| The user names the band they are walking | Apps cannot choose a band, and iOS reports channel numbers that 5 and 6 GHz share. A wrong guess would put readings on the wrong map, so unclear ones are not recorded. |
| Roaming is worked out from the readings, not stored | Old walks get it too, and lag around each switch stays visible. |
| Only the device that recorded a walk adds to it | Walks are copied both ways. If both could add, one side would have to lose readings. |
| Deleting a walk affects one device | The other copy is the backup. A list of deleted walks stops it from coming back at the next connection. |
| Each room keeps the saved view (`ARWorldMap`) that showed it best, and the user says which room they are in | ARKit forgets old places as a scan grows. A 50 minute, 13 room scan ended with 2,430 points of its last room and 67 of its first, so the phone could not be placed in the kitchen. ARKit compares the camera with one view at a time, so trying all of them blindly would take minutes. |
| The Mac shows the scan that is open on the phone | A walk only fits the house the phone is placed in. |
| The map lines floors up when drawing, and the saved scan keeps the phone's coordinates | The phone drifts on the stairs: the same house came out turned by 0.8 and by 3.6 degrees on two days. The saved camera views and every later walk use the phone's coordinates, so correcting the scan itself would break both. Checked against the other scan of that house, the error fell from 26 to 8 cm on average. Turning around the last stop before the stairs did better than the stairs themselves (12 cm, with a guessed move). |
| Custom iPhone app, not an imported plan | The scan and the walk share coordinates, so nothing is aligned by hand. |
| The phone's AR session refuses origin moves (`Phone/SteadySession.swift`) | RoomPlan moves the origin to the phone at the start of every room, which stacked each room on the first (measured on iOS 27). |
| The phone is only mounted for later walks, never for a room scan | Scanning means sweeping the camera up, down and into corners. |
| USB cable link | No dead spots, no Wi-Fi traffic of its own, and the floor plan stays private. |
| Live readings while walking, all-band scans only at stops | A real scan takes about 11 s and macOS allows another about 10 s after it ends (measured). |
| Printed markers are optional | They fix drift, and place a later walk when the phone no longer recognises the house. |
| The phone points out missed places by distance to a reading, on the same side of a wall | Distance to the nearest reading is what the error depends on most, and a reading next door says little. |
| No AP planner yet | One AP in one place cannot separate distance, wall and floor loss, so advice would be a guess. Moving the AP to candidate spots and walking each is the reliable way. |
| No before/after slider yet | Walks can already be switched in the viewer. |
| No T265, Flipper Zero or Windows VM | The iPhone covers position; the Flipper board sees only 2.4 GHz. |
| A USB adapter runs in a Linux machine in OrbStack | macOS has no driver for one. Docker Desktop's Linux has Wi-Fi switched off (checked in 4.67), and Apple's own USB passthrough needs macOS 27 and an entitlement a free account may not get. |
| That machine is not isolated, and the scanner hides the Mac's files from itself | OrbStack gives USB devices only to machines that are not isolated. Hiding the shared folders keeps mistakes in the scanner away from them. It is not a wall: the scanner runs as root. |
| The adapter only adds, and the Mac's readings stay the reference | Two receivers disagree by several dB. The adapter is matched to the Mac band by band within each walk, and a band that cannot be matched is not used for our own signal. |
| The phone and Mac the user carries are recognized by loudness, not by address | iOS tells no app its own Wi-Fi address, and macOS 27 gives apps 02:00:00:00:00:00 for the Mac's own and an empty table for others. A terminal still sees both, so this looks possible until the app itself tries. |
| Only devices on the user's own networks are recorded | Finding a neighbor's phone is not what this is for. The scanner drops them before anything is stored. A network is the user's by its name, so a neighbor using the very same name cannot be told apart. |
| A location is shown with its likely error, or not at all | Neighbors are only heard from one side, which often leaves many places equally likely. |

Interference is worked out from channel overlap and neighbor strength, so a loud idle network looks
worse than it is. With a USB adapter, Channels also shows how busy access points say their channel is.

Unmeasured areas are always hatched, never filled in with a guess.

Between readings, signal follows a fit of one access point, distance and walls, corrected by the readings nearby. Hiding
readings of a real two-floor walk and predicting them (6 GHz and 5 GHz together), the error fell from about 4.6 to 3.8 dB
two metres from a reading and from 6.6 to 4.9 dB at three. Each map runs a quicker version of that test on itself, and where the fit does
not win, as with some layouts of several access points, it is not used. Only one real house has been tried.

## Not yet proven

Being recognised in every room from the saved views: built from what one scan lost, not yet tried on a real phone.

Where devices are, in a real house: an A6210 does hear them, but so far only the example data has checked the places.
The A8000 and 6 GHz through an adapter have not been tried.

The signal shortcut on a real walk: how many readings a second it gives, and whether
iOS keeps it running for a whole house.

## Later

Read signal from the access point itself. It knows how well it hears every device, so a
phone alone would get signal without the shortcut. It needs a login to the access point and
differs by brand; SSH is the first thing to try.
