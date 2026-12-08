"""Verify a signed App Store export before upload.

python3 Scripts/verify_export.py BUILD [ARCHIVE] [EXPORT_DIR]

Defaults: Build/Tsundoku-BUILD.xcarchive and Build/Tsundoku-BUILD-local (the
folder holding the exported .ipa). The expected marketing version is read
from project.yml. Checks signature, entitlements, versions, dSYMs, icons and
that no private files were packaged.
"""
import json, plistlib, re, subprocess, sys, zipfile
from pathlib import Path
build = sys.argv[1]
base = Path.cwd()
archive = Path(sys.argv[2]) if len(sys.argv) > 2 else base/f'Build/Tsundoku-{build}.xcarchive'
export_dir = Path(sys.argv[3]) if len(sys.argv) > 3 else base/f'Build/Tsundoku-{build}-local'
version = re.search(r'MARKETING_VERSION:\s*"([^"]+)"', (base/'project.yml').read_text()).group(1)
ipa = next(export_dir.glob('*.ipa'))
unpacked = export_dir/'verify-unpacked'
with zipfile.ZipFile(ipa) as package:
    assert package.testzip() is None
    assert not any(any(x in n.lower() for x in ['_creds.txt','personal.xcconfig','.git/','agents.md','.p8','.p12']) for n in package.namelist())
    package.extractall(unpacked)
app = next((unpacked/'Payload').glob('*.app'))
widget = next((app/'PlugIns').glob('*.appex'))
results=[]
for bundle in [app, widget]:
    info=plistlib.load((bundle/'Info.plist').open('rb'))
    assert info['CFBundleVersion']==build
    assert info['CFBundleShortVersionString']==version
    assert info['MinimumOSVersion']=='26.0'
    subprocess.run(['codesign','--verify','--deep','--strict',str(bundle)],check=True,capture_output=True)
    details=subprocess.run(['codesign','-dvv',str(bundle)],check=True,capture_output=True,text=True).stderr
    assert 'Authority=Apple Distribution:' in details
    ent=plistlib.loads(subprocess.run(['codesign','-d','--entitlements',':-',str(bundle)],check=True,capture_output=True).stdout)
    assert ent.get('get-task-allow',False) is False
    assert 'group.com.kramji12.KomgaReader' in ent['com.apple.security.application-groups']
    assert ent['com.apple.developer.team-identifier']=='Y6MB8N45Y8'
    if bundle==app:
        assert info['CFBundleIdentifier']=='com.kramji12.KomgaReader'
        executable=(bundle/info['CFBundleExecutable']).read_bytes()
        assert b'UITestFixture' not in executable and b'description-fixture' not in executable
        assert 'com.kramji12.KomgaReader.tracker-resolution.*' in info['BGTaskSchedulerPermittedIdentifiers']
        assert 'processing' in info['UIBackgroundModes']
        assert ent['aps-environment']=='production'
        assert ent['com.apple.developer.icloud-container-environment']=='Production'
        assert 'iCloud.com.kramji12.KomgaReader' in ent['com.apple.developer.icloud-container-identifiers']
        assert 'CloudKit' in ent['com.apple.developer.icloud-services']
        assert ent['beta-reports-active'] is True
        assert info['ITSAppUsesNonExemptEncryption'] is False
    def uuids(path):
        out=subprocess.run(['xcrun','dwarfdump','--uuid',str(path)],check=True,capture_output=True,text=True).stdout
        return set(re.findall(r'UUID: ([A-Fa-f0-9-]+)',out))
    assert uuids(bundle/info['CFBundleExecutable']) and uuids(bundle/info['CFBundleExecutable'])==uuids(archive/'dSYMs'/f'{bundle.name}.dSYM')
    results.append({'bundle':info['CFBundleIdentifier'],'version':version,'build':build,'signature':'Apple Distribution verified','entitlements':'verified','dSYM':'matches'})
icons=list(app.glob('AppIcon*.png'))
assert icons and all(p.read_bytes().startswith(b'\x89PNG\r\n\x1a\n') for p in icons)
print(json.dumps({'ipaIntegrity':'passed','privateFiles':'none','rasterIcons':len(icons),'bundles':results},indent=2))
