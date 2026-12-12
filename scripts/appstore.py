#!/usr/bin/env python3
"""App Store Connect steps for Hamsterometer, through the App Store Connect API.

    scripts/appstore.py profiles            download (creating if needed) the Mac App Store profiles
    scripts/appstore.py metadata            push AppStore/metadata.json to the editable version
    scripts/appstore.py screenshots DIR     replace the Mac screenshots with DIR/*.png (sorted by name)
    scripts/appstore.py upload PKG          upload an installer package (altool)
    scripts/appstore.py attach BUILD        wait for build BUILD to finish processing, then select it
    scripts/appstore.py submit              submit the editable version for review
    scripts/appstore.py status              show the version, its build and review state
    scripts/appstore.py request METHOD PATH [JSON]

The API key comes from ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH, or from a
file of those three lines named by ASC_ENV. Neither the key nor a token is
ever printed. Needs PyJWT with its cryptography extra.
"""
import base64
import hashlib
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

import jwt

ROOT = Path(__file__).resolve().parent.parent
BUNDLE_ID = 'com.nathanabrewer.hamsterometer'
WIDGET_ID = BUNDLE_ID + '.widget'
PLATFORM = 'MAC_OS'
API = 'https://api.appstoreconnect.apple.com'


def credentials():
    values = {k: os.environ.get(k, '') for k in ('ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_KEY_PATH')}
    env_file = os.environ.get('ASC_ENV')
    if env_file and not all(values.values()):
        for line in Path(os.path.expanduser(env_file)).read_text().splitlines():
            key, _, value = line.strip().partition('=')
            if key in values and not values[key]:
                values[key] = value.strip().strip('"\'')
    missing = [k for k, v in values.items() if not v]
    if missing:
        sys.exit(f'appstore: set {", ".join(missing)} (or ASC_ENV)')
    values['ASC_KEY_PATH'] = os.path.expanduser(values['ASC_KEY_PATH'])
    return values


_token = None


def token():
    global _token
    if _token and _token[1] > time.time() + 60:
        return _token[0]
    creds = credentials()
    now = int(time.time())
    value = jwt.encode({'iss': creds['ASC_ISSUER_ID'], 'iat': now, 'exp': now + 1100, 'aud': 'appstoreconnect-v1'},
                       Path(creds['ASC_KEY_PATH']).read_text(), algorithm='ES256',
                       headers={'kid': creds['ASC_KEY_ID'], 'typ': 'JWT'})
    _token = (value, now + 1100)
    return value


def call(method, path, body=None):
    url = path if path.startswith('http') else API + path
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method, headers={
        'Authorization': 'Bearer ' + token(), 'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(request) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        sys.exit(f'appstore: {method} {path} failed with {error.code}: {error.read().decode()[:2000]}')


def get_all(path):
    items, url = [], path
    while url:
        page = call('GET', url)
        items += page.get('data', [])
        url = page.get('links', {}).get('next')
    return items


def app():
    apps = call('GET', f'/v1/apps?filter[bundleId]={BUNDLE_ID}')['data']
    if not apps:
        sys.exit(f'appstore: no App Store Connect app for {BUNDLE_ID} yet')
    return apps[0]


def editable_version(app_id):
    versions = call('GET', f'/v1/apps/{app_id}/appStoreVersions?filter[platform]={PLATFORM}&limit=10')['data']
    done = {'READY_FOR_SALE', 'REPLACED_WITH_NEW_VERSION', 'REMOVED_FROM_SALE', 'DEVELOPER_REMOVED_FROM_SALE'}
    for version in versions:
        if version['attributes']['appStoreState'] not in done:
            return version
    sys.exit('appstore: no editable Mac version; create the next one in App Store Connect first')


def metadata():
    return json.loads((ROOT / 'AppStore/metadata.json').read_text())


def one(items, what):
    if not items:
        sys.exit(f'appstore: no {what}')
    return items[0]


def cmd_profiles():
    certificates = [c for c in get_all('/v1/certificates?filter[certificateType]=DISTRIBUTION')
                    if c['attributes']['expirationDate'] > time.strftime('%Y-%m-%d')]
    if not certificates:
        sys.exit('appstore: no valid Apple Distribution certificate on the team')
    certificate = max(certificates, key=lambda c: c['attributes']['expirationDate'])
    out = ROOT / 'build/signing'
    out.mkdir(parents=True, exist_ok=True)
    for identifier, short, name in ((BUNDLE_ID, 'app', 'Hamsterometer'), (WIDGET_ID, 'widget', 'Hamsterometer Widget')):
        bundle = call('GET', f'/v1/bundleIds?filter[identifier]={identifier}')['data']
        bundle = [b for b in bundle if b['attributes']['identifier'] == identifier]
        if bundle:
            bundle = bundle[0]
        else:
            bundle = call('POST', '/v1/bundleIds', {'data': {'type': 'bundleIds', 'attributes': {
                'identifier': identifier, 'name': name, 'platform': 'MAC_OS'}}})['data']
        profiles = [p for p in get_all(f'/v1/bundleIds/{bundle["id"]}/profiles')
                    if p['attributes']['profileType'] == 'MAC_APP_STORE' and p['attributes']['profileState'] == 'ACTIVE']
        if profiles:
            profile = max(profiles, key=lambda p: p['attributes']['expirationDate'])
        else:
            profile = call('POST', '/v1/profiles', {'data': {
                'type': 'profiles', 'attributes': {'name': f'{name} Mac App Store', 'profileType': 'MAC_APP_STORE'},
                'relationships': {'bundleId': {'data': {'type': 'bundleIds', 'id': bundle['id']}},
                                  'certificates': {'data': [{'type': 'certificates', 'id': certificate['id']}]}}}})['data']
        (out / f'{short}.provisionprofile').write_bytes(base64.b64decode(profile['attributes']['profileContent']))
        print(f'{short}: {profile["attributes"]["name"]}, expires {profile["attributes"]["expirationDate"][:10]}')


def cmd_metadata():
    meta = metadata()
    the_app = app()
    info = one([i for i in call('GET', f'/v1/apps/{the_app["id"]}/appInfos')['data']
                if i['attributes'].get('appStoreState') != 'READY_FOR_SALE'], 'editable app info')
    info_loc = one(call('GET', f'/v1/appInfos/{info["id"]}/appInfoLocalizations?filter[locale]=en-US')['data'],
                   'en-US app info localization')
    call('PATCH', f'/v1/appInfoLocalizations/{info_loc["id"]}', {'data': {
        'type': 'appInfoLocalizations', 'id': info_loc['id'], 'attributes': {
            'name': meta['name'], 'subtitle': meta['subtitle'], 'privacyPolicyUrl': meta['privacyPolicyUrl']}}})
    call('PATCH', f'/v1/appInfos/{info["id"]}', {'data': {'type': 'appInfos', 'id': info['id'], 'relationships': {
        'primaryCategory': {'data': {'type': 'appCategories', 'id': meta['primaryCategory']}},
        'secondaryCategory': {'data': {'type': 'appCategories', 'id': meta['secondaryCategory']}}}}})
    version = editable_version(the_app['id'])
    call('PATCH', f'/v1/appStoreVersions/{version["id"]}', {'data': {
        'type': 'appStoreVersions', 'id': version['id'], 'attributes': {'releaseType': meta['releaseType']}}})
    loc = one(call('GET', f'/v1/appStoreVersions/{version["id"]}/appStoreVersionLocalizations?filter[locale]=en-US')['data'],
              'en-US version localization')
    attributes = {'description': meta['description'], 'keywords': meta['keywords'],
                  'promotionalText': meta['promotionalText'], 'supportUrl': meta['supportUrl'],
                  'marketingUrl': meta['marketingUrl']}
    if meta.get('whatsNew') and version['attributes']['versionString'] != meta.get('firstVersion'):
        attributes['whatsNew'] = meta['whatsNew']
    call('PATCH', f'/v1/appStoreVersionLocalizations/{loc["id"]}', {'data': {
        'type': 'appStoreVersionLocalizations', 'id': loc['id'], 'attributes': attributes}})
    review = call('GET', f'/v1/appStoreVersions/{version["id"]}/appStoreReviewDetail').get('data')
    if review:
        call('PATCH', f'/v1/appStoreReviewDetails/{review["id"]}', {'data': {
            'type': 'appStoreReviewDetails', 'id': review['id'], 'attributes': {'notes': meta['reviewNotes']}}})
    else:
        print('Review contact details are not set yet; add them in App Store Connect or through the API.')
    print(f'Metadata pushed to version {version["attributes"]["versionString"]}')


def cmd_screenshots(folder):
    files = sorted(Path(folder).glob('*.png'))
    if not files:
        sys.exit(f'appstore: no PNGs in {folder}')
    version = editable_version(app()['id'])
    loc = one(call('GET', f'/v1/appStoreVersions/{version["id"]}/appStoreVersionLocalizations?filter[locale]=en-US')['data'],
              'en-US version localization')
    sets = call('GET', f'/v1/appStoreVersionLocalizations/{loc["id"]}/appScreenshotSets')['data']
    desktop = [s for s in sets if s['attributes']['screenshotDisplayType'] == 'APP_DESKTOP']
    if desktop:
        screenshot_set = desktop[0]
        for old in get_all(f'/v1/appScreenshotSets/{screenshot_set["id"]}/appScreenshots'):
            call('DELETE', f'/v1/appScreenshots/{old["id"]}')
    else:
        screenshot_set = call('POST', '/v1/appScreenshotSets', {'data': {
            'type': 'appScreenshotSets', 'attributes': {'screenshotDisplayType': 'APP_DESKTOP'},
            'relationships': {'appStoreVersionLocalization': {'data': {
                'type': 'appStoreVersionLocalizations', 'id': loc['id']}}}}})['data']
    for path in files:
        data = path.read_bytes()
        shot = call('POST', '/v1/appScreenshots', {'data': {
            'type': 'appScreenshots', 'attributes': {'fileName': path.name, 'fileSize': len(data)},
            'relationships': {'appScreenshotSet': {'data': {'type': 'appScreenshotSets', 'id': screenshot_set['id']}}}}})['data']
        for op in shot['attributes']['uploadOperations']:
            chunk = data[op['offset']:op['offset'] + op['length']]
            headers = {h['name']: h['value'] for h in op.get('requestHeaders', [])}
            with urllib.request.urlopen(urllib.request.Request(op['url'], data=chunk, method=op['method'], headers=headers)):
                pass
        call('PATCH', f'/v1/appScreenshots/{shot["id"]}', {'data': {
            'type': 'appScreenshots', 'id': shot['id'],
            'attributes': {'uploaded': True, 'sourceFileChecksum': hashlib.md5(data).hexdigest()}}})
        print(f'Uploaded {path.name}')


def cmd_upload(pkg):
    creds = credentials()
    the_app = app()
    # The version numbers come from the app the package was made from.
    plist = ROOT / 'build/AppStore/stage/Hamsterometer.app/Contents/Info.plist'
    read = lambda key: subprocess.run(['/usr/libexec/PlistBuddy', '-c', f'Print :{key}', str(plist)],
                                      capture_output=True, text=True, check=True).stdout.strip()
    env = dict(os.environ, API_PRIVATE_KEYS_DIR=str(Path(creds['ASC_KEY_PATH']).parent))
    subprocess.run(['xcrun', 'altool', '--upload-package', pkg, '--type', 'macos',
                    '--apple-id', the_app['id'], '--bundle-id', BUNDLE_ID,
                    '--bundle-version', read('CFBundleVersion'),
                    '--bundle-short-version-string', read('CFBundleShortVersionString'),
                    '--apiKey', creds['ASC_KEY_ID'], '--apiIssuer', creds['ASC_ISSUER_ID']],
                   env=env, check=True)


def cmd_attach(build_number):
    the_app = app()
    version = editable_version(the_app['id'])
    deadline = time.time() + 3600
    while True:
        builds = call('GET', f'/v1/builds?filter[app]={the_app["id"]}&filter[version]={build_number}'
                             f'&filter[preReleaseVersion.platform]={PLATFORM}')['data']
        state = builds[0]['attributes']['processingState'] if builds else 'NOT_SEEN_YET'
        if state == 'VALID':
            break
        if state in ('FAILED', 'INVALID'):
            sys.exit(f'appstore: build {build_number} is {state}')
        if time.time() > deadline:
            sys.exit(f'appstore: build {build_number} still {state} after an hour')
        print(f'Build {build_number}: {state}; checking again in 30 s', flush=True)
        time.sleep(30)
    call('PATCH', f'/v1/appStoreVersions/{version["id"]}/relationships/build',
         {'data': {'type': 'builds', 'id': builds[0]['id']}})
    print(f'Build {build_number} selected for version {version["attributes"]["versionString"]}')


def cmd_submit():
    the_app = app()
    version = editable_version(the_app['id'])
    open_states = {'READY_FOR_REVIEW', 'UNRESOLVED_ISSUES'}
    submissions = [s for s in call('GET', f'/v1/reviewSubmissions?filter[app]={the_app["id"]}'
                                          f'&filter[platform]={PLATFORM}')['data']
                   if s['attributes']['state'] in open_states]
    submission = submissions[0] if submissions else call('POST', '/v1/reviewSubmissions', {'data': {
        'type': 'reviewSubmissions', 'attributes': {'platform': PLATFORM},
        'relationships': {'app': {'data': {'type': 'apps', 'id': the_app['id']}}}}})['data']
    items = call('GET', f'/v1/reviewSubmissions/{submission["id"]}/items')['data']
    if not items:
        call('POST', '/v1/reviewSubmissionItems', {'data': {'type': 'reviewSubmissionItems', 'relationships': {
            'reviewSubmission': {'data': {'type': 'reviewSubmissions', 'id': submission['id']}},
            'appStoreVersion': {'data': {'type': 'appStoreVersions', 'id': version['id']}}}}})
    call('PATCH', f'/v1/reviewSubmissions/{submission["id"]}', {'data': {
        'type': 'reviewSubmissions', 'id': submission['id'], 'attributes': {'submitted': True}}})
    print(f'Version {version["attributes"]["versionString"]} submitted for review')


def cmd_status():
    the_app = app()
    for version in call('GET', f'/v1/apps/{the_app["id"]}/appStoreVersions?filter[platform]={PLATFORM}&limit=5')['data']:
        build = call('GET', f'/v1/appStoreVersions/{version["id"]}/build').get('data')
        build_text = f'build {build["attributes"]["version"]} ({build["attributes"]["processingState"]})' if build else 'no build'
        print(f'{version["attributes"]["versionString"]}: {version["attributes"]["appStoreState"]}, {build_text}')


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    command, args = argv[1], argv[2:]
    if command == 'request':
        print(json.dumps(call(args[0], args[1], json.loads(args[2]) if len(args) > 2 else None), indent=2))
        return
    commands = {'profiles': cmd_profiles, 'metadata': cmd_metadata, 'screenshots': cmd_screenshots,
                'upload': cmd_upload, 'attach': cmd_attach, 'submit': cmd_submit, 'status': cmd_status}
    if command not in commands:
        sys.exit(__doc__)
    commands[command](*args)


if __name__ == '__main__':
    main(sys.argv)
