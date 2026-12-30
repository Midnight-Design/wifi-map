"""python3 -m unittest discover tools/test"""
import importlib.util, pathlib, struct, unittest
spec = importlib.util.spec_from_file_location("scanner", pathlib.Path(__file__).resolve().parents[2] / "Mac/Scanner/scanner.py")
s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)

REPORT = """BSS 02:11:22:33:44:55(on wlan0)
\tlast seen: 178.123s [boottime]
\tfreq: 5745.0
\tsignal: -52.00 dBm
\tlast seen: 340 ms ago
\tSSID: Caf\\xc3\\xa9
\tHT operation:
\t\t * primary channel: 149
\t\t * secondary channel offset: above
\tVHT operation:
\t\t * channel width: 1 (80 MHz)
\t\t * center freq segment 1: 155
\t\t * center freq segment 2: 0
\tBSS Load:
\t\t * station count: 8
\t\t * channel utilisation: 51/255
\t\t * available admission capacity: 0 [*32us]
BSS 02:11:22:33:44:54(on wlan0)
\tfreq: 2412
\tsignal: -71.00 dBm
\tlast seen: 20 ms ago
\tSSID: 
"""
mac = lambda t: bytes(int(b, 16) for b in t.split(":"))
AP, TV, OTHER = "02:11:22:33:44:55", "3c:00:00:00:00:01", "ff:ff:ff:ff:ff:ff"
def frame(kind, sub, flags, one, two, three=None): return bytes([sub << 4 | kind << 2, flags, 0, 0]) + mac(one) + mac(two) + (mac(three) if three else b"")

class Tests(unittest.TestCase):
    def test_report(self):
        a, b = s.networks(REPORT)
        self.assertEqual((a["ssid"], a["band"], a["ch"], a["width"], a["busy"], a["joined"], a["rssi"], a["age"]), ("Café", "5", 149, 80, 20, 8, -52, .34))
        self.assertEqual((b["band"], b["ch"], b["width"]), ("2.4", 1, 20)); self.assertNotIn("ssid", b); self.assertNotIn("busy", b)
    def test_width(self):
        self.assertEqual(s.width("channel width: 1 (80 MHz)\n center freq segment 1: 42\n center freq segment 2: 50"), 160)
        self.assertEqual(s.width("secondary channel offset: above\n channel width: 3 (80+80 MHz)"), 80)
        self.assertEqual(s.width("Supported Channel Width: 160 MHz\n * channel width: 1 (80 MHz)"), 80)   # able to, but does not
    def test_channels(self):
        self.assertEqual([s.channel(f) for f in (2437, 5180, 5885, 5955, 6135, 5000)], [("2.4", 6), ("5", 36), ("5", 177), ("6", 1), ("6", 37), (None, 0)])
    def test_usable(self):
        phy = "\t* 2412.0 MHz [1] (30.0 dBm)\n\t* 2484.0 MHz [14] (disabled)\n\t* 5260 MHz [52] (24.0 dBm) (radar detection)\n\t* 5955.0 MHz [1] (12.0 dBm)\n\t* 5975.0 MHz [5] (12.0 dBm)\n"
        self.assertEqual(s.usable(phy), [2412, 5260, 5975])
    def test_sender(self):
        self.assertEqual(s.sender(frame(2, 8, 1, AP, TV, OTHER)), (TV, AP))          # to the access point
        self.assertIsNone(s.sender(frame(2, 8, 2, TV, AP, OTHER)))                   # from it
        self.assertIsNone(s.sender(frame(0, 8, 0, OTHER, AP, AP)))                   # its beacon
        self.assertIsNone(s.sender(frame(0, 4, 0, OTHER, TV, OTHER)))                # looking for any network
        self.assertIsNone(s.sender(frame(0, 4, 0, AP, TV, AP)))                      # asking about ours without joining it
        self.assertEqual(s.sender(frame(1, 11, 0, AP, "3d:00:00:00:00:01")), (TV, AP))
        self.assertIsNone(s.sender(b"\x08\x01"))
    def test_radiotap(self):
        body = frame(2, 8, 1, AP, TV, OTHER)
        def tap(flags=0): return struct.pack("<BBHIQBBHHb", 0, 0, 8 + 8 + 1 + 1 + 4 + 1, 0b101111, 1, flags, 2, 5745, 0, -61)
        self.assertEqual(s.heard(tap() + body), (5745, -61, body)); self.assertIsNone(s.heard(tap(0x40) + body)); self.assertIsNone(s.heard(tap()[:12]))
    def test_two_bitmaps(self):
        head = struct.pack("<BBHII", 0, 0, 12 + 4 + 1, 1 << 31 | 0b101000, 0) + struct.pack("<HHb", 2437, 0, -70)
        self.assertEqual(s.heard(head + b"x")[:2], (2437, -70))
if __name__ == "__main__": unittest.main()
