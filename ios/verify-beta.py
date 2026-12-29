import plistlib, zipfile, sys

with zipfile.ZipFile(sys.argv[1]) as ipa:
    root = 'Payload/Relay.app/'
    assert root+'Assets.car' in ipa.namelist()
    for path in [root, root+'PlugIns/RelayActivity.appex/'] + ([root+'Extensions/RelayRemote.appex/'] if 'Full' in sys.argv[1] else []):
        info = plistlib.loads(ipa.read(path+'Info.plist'))
        ats = info['NSAppTransportSecurity']
        assert not ats.get('NSAllowsArbitraryLoads')
        rules = ats['NSExceptionDomains']
        assert set(rules) == {'10.0.0.0/8','172.16.0.0/12','192.168.0.0/16','100.64.0.0/10'}
        assert all(r['NSExceptionAllowsInsecureHTTPLoads'] is True for r in rules.values())
        if path == root:
            assert 'bluetooth-central' in info['UIBackgroundModes']
            assert info['NSBluetoothAlwaysUsageDescription']
            assert info['NSSupportsLiveActivities']
            assert info['CFBundleIcons']['CFBundlePrimaryIcon']['CFBundleIconName'] == 'AppIcon'
        print(path, 'verified', info['CFBundleShortVersionString'])
