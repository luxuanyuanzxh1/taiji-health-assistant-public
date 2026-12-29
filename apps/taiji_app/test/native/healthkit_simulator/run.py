#!/usr/bin/env python3
"""Build the independent HealthKit QA app on the dedicated synthetic simulator."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--simulator', required=True)
parser.add_argument('--work-dir', type=Path, required=True)
parser.add_argument('--collect', action='store_true')
args = parser.parse_args()
app_root = Path(__file__).resolve().parents[3]
work = args.work_dir.resolve()
work.mkdir(parents=True, exist_ok=True)
bundle = 'com.taiji.health-native-qa'
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', 'available', '--json']))
device = next(d for group in devices['devices'].values() for d in group if d['udid'] == args.simulator)
if device['name'] != 'Taiji Daily Features QA' or device['state'] != 'Booted':
    raise SystemExit('Use the booted, dedicated Taiji Daily Features QA simulator only.')
if args.collect:
    data_container = Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', args.simulator, bundle, 'data'], text=True).strip())
    report = json.loads((data_container / 'Documents/result.json').read_text())
    marker = json.loads((work / 'run-marker.json').read_text())
    if report.get('started_at', 0) < marker['launched_after']:
        raise SystemExit('No result from the current run yet.')
    (work / 'result.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    print(f"HealthKit simulator: passed={report['passed']}, assertions={len(report['checks'])}")
    raise SystemExit(0 if report['passed'] else 1)

qa_app = work / 'TaijiHealthQA.app'
qa_app.mkdir(exist_ok=True)
info = {
    'CFBundleIdentifier': bundle, 'CFBundleName': '太极合成健康验收',
    'CFBundleExecutable': 'HealthQA', 'CFBundleVersion': '1',
    'CFBundleShortVersionString': '1.0', 'CFBundlePackageType': 'APPL',
    'LSRequiresIPhoneOS': True, 'MinimumOSVersion': '17.0', 'UIDeviceFamily': [1],
    'UILaunchScreen': {}, 'UIApplicationSceneManifest': {'UIApplicationSupportsMultipleScenes': False},
    'NSHealthShareUsageDescription': '仅在专用模拟器读取本工具生成的合成步数来验证原生同步。',
    'NSHealthUpdateUsageDescription': '仅在专用模拟器生成并移除本工具的合成步数，不用于真实设备。',
}
(qa_app / 'Info.plist').write_bytes(plistlib.dumps(info))
entitlements = work / 'simulator-entitlements.plist'
entitlements.write_bytes(plistlib.dumps({
    'com.apple.developer.healthkit': True,
    'application-identifier': 'TAIJIQA.' + bundle,
}))
sources = [Path(__file__).with_name('QAApp.swift')]
sources += [app_root / 'ios/Runner' / f for f in ['HealthKitService.swift', 'HealthReadFailure.swift', 'LocalStore.swift']]
(work / 'source-manifest.json').write_text(json.dumps({str(p.relative_to(app_root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}, indent=2) + '\n')
sdk = subprocess.check_output(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path'], text=True).strip()
env = os.environ.copy()
env.pop('SDKROOT', None)
# Xcode embeds simulated iOS entitlements in __TEXT; macOS code-signature entitlements are different.
compile_cmd = ['xcrun', '--sdk', 'iphonesimulator', 'swiftc', '-sdk', sdk,
               '-target', 'arm64-apple-ios17.0-simulator', '-parse-as-library',
               *map(str, sources), '-Xlinker', '-sectcreate', '-Xlinker', '__TEXT',
               '-Xlinker', '__entitlements', '-Xlinker', str(entitlements),
               '-o', str(qa_app / 'HealthQA')]
with (work / 'build.log').open('w') as log:
    subprocess.run(compile_cmd, stdout=log, stderr=subprocess.STDOUT, env=env, check=True)
with (work / 'sign.log').open('w') as log:
    subprocess.run(['codesign', '--force', '--sign', '-', str(qa_app)], stdout=log, stderr=subprocess.STDOUT, check=True)
# Only this QA helper is stopped/replaced; the production Runner and phone are untouched.
subprocess.run(['xcrun', 'simctl', 'terminate', args.simulator, bundle], capture_output=True)
subprocess.run(['xcrun', 'simctl', 'install', args.simulator, str(qa_app)], check=True)
(work / 'run-marker.json').write_text(json.dumps({'launched_after': time.time()}))
subprocess.run(['xcrun', 'simctl', 'launch', args.simulator, bundle], check=True, capture_output=True)
print('QA helper launched. Complete its synthetic-only Health authorization in the dedicated simulator if shown, then run again with --collect.')
