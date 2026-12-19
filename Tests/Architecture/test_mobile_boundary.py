"""Reject server distributions accidentally added to the Apple client."""
import unittest
from pathlib import Path
from zipfile import ZipFile
ROOT = Path(__file__).resolve().parents[2]

class ClientBoundary(unittest.TestCase):
    def test_client_only(self):
        for name in ('Backend', 'INSTALL_UNIFIED_BACKEND'):
            self.assertFalse((ROOT/name).exists(), name)
        for path in (ROOT/'.github/workflows').glob('*.y*ml'):
            self.assertNotIn(path.stem, ('deploy-iumrah-backend','airline-price-monitors'))
            self.assertNotIn('wrangler deploy', path.read_text())
        for path in ROOT.glob('*.zip'):
            with ZipFile(path) as archive:
                self.assertFalse(any('Backend' in Path(name).parts for name in archive.namelist()), path.name)
