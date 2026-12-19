"""Run the actual Swift models, XML and in-memory ZIP reader on macOS."""
from pathlib import Path
import shutil, subprocess, tempfile, zipfile
root = Path(__file__).resolve().parents[1]
def read(path): return (root/path).read_text()
if not shutil.which("swiftc"):
    raise SystemExit("Requires swiftc with Foundation and Compression")
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    for name, method in [('stored',zipfile.ZIP_STORED),('deflate',zipfile.ZIP_DEFLATED),('unsafe',zipfile.ZIP_STORED)]:
        with zipfile.ZipFile(tmp/name, 'w', compression=method) as archive:
            archive.writestr('../outside.csv' if name == 'unsafe' else 'list.csv', 'hello')
    damaged = bytearray((tmp/'stored').read_bytes())
    damaged[damaged.index(b'hello')] ^= 1
    (tmp/'corrupt').write_bytes(damaged)
    parts = ['import Foundation', 'enum GroupDocumentReader { enum Failure: Error { case limit, invalid } }']
    for model in ['DepartureParty','BusinessCapacityPlan','BusinessTourPlanning','GroupDocumentBatch','GroupOperationsDraft']:
        parts.append(read('Sources/Models/'+model+'.swift').split('private struct BusinessPlanningFile')[0]
                     .replace('import Combine','').replace('import CryptoKit',''))
    parts += [read('Sources/Views/GroupArchive.swift'),read('Tests/GroupOperationsTests.swift')]
    parts.append('''
for path in ["stored","deflate","unsafe","corrupt"] {
    var budget = 200
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let decoded = try? GroupArchive.entries(bytes, workbook: false, remaining: &budget)
    if path == "unsafe" || path == "corrupt" {
        precondition(decoded == nil)
    } else {
        precondition(decoded?.first?.data == Data("hello".utf8) && budget == 195)
    }
}
print("Archive checks passed")
''')
    (tmp/'main.swift').write_text('\n'.join(parts))
    subprocess.run(['swiftc','main.swift','-o','check'],cwd=tmp,check=True)
    subprocess.run([str(tmp/'check')],cwd=tmp,check=True)
