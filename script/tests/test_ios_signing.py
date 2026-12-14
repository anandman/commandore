import importlib.util
from pathlib import Path
import unittest

SPEC = importlib.util.spec_from_file_location('validate_ios', Path(__file__).resolve().parents[1] / 'validate_ios.py')
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class IOSSigningTests(unittest.TestCase):
    def setUp(self):
        self.identifier = 'org.example.dashboard'
        self.group = 'group.org.example.dashboard.shared'
        self.team = 'ABCDE12345'
        self.shared = self.team + '.' + self.identifier + '.shared'
        self.app_info, self.app_ent = self.signed_bundle('')
        self.widget_info, self.widget_ent = self.signed_bundle('.agents')
        self.service_info, self.service_ent = self.signed_bundle('.notification-service')
        for info, ent in [(self.app_info, self.app_ent), (self.widget_info, self.widget_ent), (self.service_info, self.service_ent)]:
            info['CommandoreAppGroupIdentifier'] = self.group
            ent['com.apple.security.application-groups'] = [self.group]
        self.service_info['NSExtension'] = {
            'NSExtensionPointIdentifier': 'com.apple.usernotifications.service',
            'NSExtensionPrincipalClass': 'CommandoreNotificationService.NotificationService',
        }

    def signed_bundle(self, suffix):
        identifier = self.identifier + suffix
        info = {'CFBundleIdentifier': identifier, 'CommandoreKeychainAccessGroup': self.shared}
        ent = {
            'application-identifier': self.team + '.' + identifier,
            'com.apple.developer.team-identifier': self.team,
            'keychain-access-groups': [self.shared],
        }
        return info, ent

    def validate(self):
        MODULE.validate_capabilities(
            self.app_info, self.app_ent, self.widget_info, self.widget_ent,
            self.service_info, self.service_ent,
        )

    def test_accepts_developer_owned_identifiers(self):
        self.validate()

    def test_rejects_different_app_groups(self):
        self.widget_info['CommandoreAppGroupIdentifier'] = 'group.org.example.other'
        with self.assertRaises(ValueError):
            self.validate()

    def test_rejects_missing_group_entitlement(self):
        self.widget_ent['com.apple.security.application-groups'] = []
        with self.assertRaises(ValueError):
            self.validate()

    def test_rejects_different_signing_teams(self):
        self.widget_ent['com.apple.developer.team-identifier'] = 'OTHER12345'
        with self.assertRaises(ValueError):
            self.validate()

    def test_rejects_private_keychain_instead_of_shared_group(self):
        self.widget_ent['keychain-access-groups'] = [self.team + '.' + self.identifier + '.agents']
        with self.assertRaises(ValueError):
            self.validate()

    def test_rejects_unresolved_identifiers(self):
        self.app_info['CommandoreAppGroupIdentifier'] = '$(COMMANDORE_APP_GROUP_ID)'
        with self.assertRaises(ValueError):
            self.validate()

    def test_requires_development_push_entitlement_on_opt_in(self):
        self.app_info['CommandoreAPNSEnvironment'] = 'development'
        self.widget_info['CommandoreAPNSEnvironment'] = 'development'
        with self.assertRaisesRegex(ValueError, 'Push Notifications'):
            self.validate()
        self.app_ent['aps-environment'] = 'production'
        with self.assertRaisesRegex(ValueError, 'Push Notifications'):
            self.validate()
        self.app_ent['aps-environment'] = 'development'
        with self.assertRaisesRegex(ValueError, 'Push Notifications'):
            self.validate()
        self.widget_ent['aps-environment'] = 'production'
        with self.assertRaisesRegex(ValueError, 'Push Notifications'):
            self.validate()
        self.widget_ent['aps-environment'] = 'development'
        self.validate()

    def test_rejects_a_service_without_the_pairing_keychain_group(self):
        self.service_ent['keychain-access-groups'] = [self.service_ent['application-identifier']]
        with self.assertRaisesRegex(ValueError, 'Keychain Sharing'):
            self.validate()

    def test_rejects_mismatched_service_signing_team_and_prefix(self):
        for field, value in [
            ('com.apple.developer.team-identifier', 'OTHER12345'),
            ('application-identifier', 'OTHER12345.' + self.service_info['CFBundleIdentifier']),
        ]:
            with self.subTest(field=field):
                original = self.service_ent[field]
                self.service_ent[field] = value
                with self.assertRaisesRegex(ValueError, 'same signing team and App ID prefix'):
                    self.validate()
                self.service_ent[field] = original

    def test_rejects_a_service_signed_for_push(self):
        self.service_ent['aps-environment'] = 'development'
        with self.assertRaisesRegex(ValueError, 'Push Notifications'):
            self.validate()

    def test_rejects_a_service_without_the_shared_app_group(self):
        self.service_ent['com.apple.security.application-groups'] = []
        with self.assertRaisesRegex(ValueError, 'App Groups'):
            self.validate()

    def test_rejects_a_service_with_mismatched_app_group_configuration(self):
        self.service_info['CommandoreAppGroupIdentifier'] = 'group.org.example.other'
        with self.assertRaisesRegex(ValueError, 'App Groups'):
            self.validate()
