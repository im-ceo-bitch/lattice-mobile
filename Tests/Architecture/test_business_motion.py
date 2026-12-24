"""Focused source and numeric mirror checks. Native behavior requires Xcode XCTest/device QA."""
from pathlib import Path
import hashlib
import json
import math
import re
import struct
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path): return (ROOT / path).read_text()

class BusinessMotion(unittest.TestCase):
    def test_wordmark_and_native_renderer(self):
        catalog = ROOT / 'Resources/Assets.xcassets/BusinessOrbitWordmark.imageset'
        info = json.loads((catalog / 'Contents.json').read_text())
        self.assertEqual(info['properties']['template-rendering-intent'], 'template')
        png = (catalog / info['images'][0]['filename']).read_bytes()
        self.assertEqual(struct.unpack('>II', png[16:24]), (1568, 425))
        self.assertEqual(png[25], 6)  # original RGBA alpha
        adapter = read('Sources/Core/BusinessOrbit.swift')
        renderer = read('Sources/Core/IumrahOrbitV5.swift')
        self.assertIn('Image("BusinessOrbitWordmark")', adapter)
        self.assertIn('logoWidthFraction: 0.56', adapter)
        self.assertIn('.renderingMode(.template)', renderer)
        for path in ['Sources/Core/IumrahOrbitV5.swift', 'Sources/Core/BusinessMotion/BusinessOrganic.swift']:
            code = read(path)
            for token in ['Canvas', 'TimelineView(.animation(', 'accessibilityReduceMotion', 'scenePhase',
                          'allowsHitTesting(false)', 'Image(systemName:']:
                self.assertIn(token, code, path)
            self.assertNotIn('minimumInterval: 1.0 / 60', code)

    def test_role_and_brand_scoping(self):
        for path in ['AgencyEntryView.swift', 'LoginView.swift', 'BusinessAppUnlockView.swift']:
            for line in read('Sources/Views/' + path).splitlines():
                if 'BusinessOrbit(diameter:' in line:
                    self.assertIn('paletteMode: .platform', line)
        adapter = read('Sources/Core/BusinessOrbit.swift')
        self.assertIn('agencyBrand', adapter)
        self.assertIn('.agency(hex: brand.hex, dark: dark)', adapter)
        brand = read('Sources/Views/AgencyBrandFields.swift')
        self.assertIn('BusinessOrbit(diameter: 152)', brand)
        self.assertIn('.agencyBrand(AgencyBrandPalette(accent))', brand)
        organizations = read('Sources/Views/PersonalOrganizationsView.swift')
        self.assertIn('else if companyCreationInFlight {', organizations)
        self.assertIn('job != nil && pending != nil', organizations)
        self.assertIn('BusinessOrganic(diameter: 176)', organizations)
        self.assertIn('let createdID = try await client.create(value)', organizations)
        self.assertIn('AgencyCreationJournal.resolve(value, uid: client.uid)', organizations)
        self.assertNotIn('Task.sleep', organizations.split('private var creationProgress')[1].split('private var pendingCreation')[0])
        splash = read('Sources/Views/BusinessLaunchMark.swift')
        self.assertIn('playback: .once, cycleDuration: 1.12', splash)
        self.assertIn('ForEach(4..<delays.count', splash)
        self.assertIn('Task.sleep(for: .seconds(1.28))', read('Sources/Views/RootView.swift'))

    def test_numeric_geometry_mirror_across_profiles(self):
        source = read('Sources/Core/BusinessMotion/BusinessOrganicGeometry.swift')
        points = [(int(i), float(x), float(y), float(r)) for i,x,y,r in re.findall(
            r'Dot\(id: (\d+), x: (-?[\d.]+), y: (-?[\d.]+), radius: ([\d.]+)\)', source)]
        self.assertEqual(len(points), 21)
        self.assertEqual(len({p[0] for p in points}), 21)
        for scale in [1.8, 2.1, 2.4]:
            for anchor_id in [12,13,7,11,17]:
                _, ax, ay, ar = next(p for p in points if p[0] == anchor_id)
                for i in range(106):  # include the optional 4.5% overshoot
                    e = i / 100
                    growth = ar * (scale - 1) * e
                    frame = []
                    for ident, x, y, r in points:
                        if ident == anchor_id:
                            frame.append((x,y,r+growth))
                            continue
                        dx, dy = x-ax, y-ay
                        distance = math.hypot(dx,dy)
                        attenuation = math.exp(-0.40 * max(0, distance/74 - 1))
                        move = growth*0.88*attenuation
                        frame.append((x+dx/distance*move,y+dy/distance*move,r*(1-0.20*e*attenuation)))
                    for k,(x,y,r) in enumerate(frame):
                        self.assertLess(max(abs(x),abs(y))+r, 220)
                        for X,Y,R in frame[k+1:]:
                            self.assertGreaterEqual(math.hypot(x-X,y-Y),r+R)

if __name__ == '__main__':
    unittest.main()
