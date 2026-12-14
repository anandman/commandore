#!/usr/bin/env python3
"""Check the signed app and extension capabilities for a direct install."""
from pathlib import Path
import plistlib
import subprocess
import sys


def validate_capabilities(app_info, app_ent, widget_info, widget_ent, service_info, service_ent):
    identifier = app_info.get('CFBundleIdentifier')
    group = app_info.get('CommandoreAppGroupIdentifier')
    if (not isinstance(identifier, str) or not identifier or '$(' in identifier or
            widget_info.get('CFBundleIdentifier') != identifier + '.agents' or
            service_info.get('CFBundleIdentifier') != identifier + '.notification-service' or
            not isinstance(group, str) or not group.startswith('group.') or '$(' in group or
            widget_info.get('CommandoreAppGroupIdentifier') != group or
            service_info.get('CommandoreAppGroupIdentifier') != group):
        raise ValueError('Configure matching identifiers and App Groups for the app, widget and notification service.')
    service_extension = service_info.get('NSExtension', {})
    principal = service_extension.get('NSExtensionPrincipalClass')
    if (service_extension.get('NSExtensionPointIdentifier') != 'com.apple.usernotifications.service' or
            not principal or '$(' in principal):
        raise ValueError('The embedded notification service extension is missing its service configuration.')

    teams, prefixes = set(), set()
    bundles = [(app_info, app_ent), (widget_info, widget_ent), (service_info, service_ent)]
    for info, ent in bundles:
        bundle_id = info['CFBundleIdentifier']
        team = ent.get('com.apple.developer.team-identifier')
        application = ent.get('application-identifier', '')
        if not team or not application.endswith('.' + bundle_id):
            raise ValueError('The app, widget and notification service need explicit iOS/iPadOS development provisioning profiles.')
        teams.add(team)
        prefixes.add(application[:-len(bundle_id)])
    if len(teams) != 1 or len(prefixes) != 1:
        raise ValueError('The app, widget and notification service must use the same signing team and App ID prefix.')

    shared = prefixes.pop() + identifier + '.shared'
    for info, ent in bundles:
        if shared not in ent.get('keychain-access-groups', []) or info.get('CommandoreKeychainAccessGroup') != shared:
            raise ValueError('The signed app, widget and notification service need matching Keychain Sharing capabilities.')
        if group not in ent.get('com.apple.security.application-groups', []):
            raise ValueError('The signed app, widget and notification service need matching App Groups capabilities.')

    push_environment = app_info.get('CommandoreAPNSEnvironment', 'disabled')
    expected_push = None if push_environment == 'disabled' else push_environment
    if (push_environment not in ('disabled', 'development', 'production') or
            widget_info.get('CommandoreAPNSEnvironment', 'disabled') != push_environment or
            app_ent.get('aps-environment') != expected_push or widget_ent.get('aps-environment') != expected_push or
            'aps-environment' in service_ent):
        raise ValueError('The app and widget Push Notifications capabilities must match their configured APNs environment.')


def validate(app):
    app = Path(app)
    bundles = [app, app / 'PlugIns/CommandoreAgentWidget.appex', app / 'PlugIns/CommandoreNotificationService.appex']
    capabilities = []
    for bundle in bundles:
        capabilities.append(plistlib.loads((bundle / 'Info.plist').read_bytes()))
        signed = subprocess.check_output(['/usr/bin/codesign', '-d', '--entitlements', '-', '--xml', str(bundle)], stderr=subprocess.DEVNULL)
        capabilities.append(plistlib.loads(signed))
    validate_capabilities(*capabilities)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: validate_ios.py Commandore.app')
    try:
        validate(sys.argv[1])
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit('Companion signing validation failed: ' + str(error))
