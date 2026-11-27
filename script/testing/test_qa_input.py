from pathlib import Path
import unittest

import qa_input


class WindowLocalInputTests(unittest.TestCase):
    def test_reviewed_verification_entry_points(self):
        qa_input.check_sources(Path(__file__).resolve().parents[2])

    def test_rejects_system_input_and_authorization_paths(self):
        for text in ['event.post(tap: .cghidEventTap)', 'e.postToPid(pid)', 'CGEventPost',
                     'CGRequestPostEventAccess()', 'CGWarpMouseCursorPosition(p)',
                     'AXIsProcessTrustedWithOptions(options)', 'AXUIElementCreateSystemWide()',
                     'IOHIDRequestAccess', 'NSEvent.addGlobalMonitorForEvents(matching: .keyDown)']:
            with self.subTest(text=text), self.assertRaises(RuntimeError):
                qa_input.check(text, 'test')

    def test_accepts_window_local_delivery_and_inspection(self):
        qa_input.check('window.sendEvent(key); view.scrollWheel(with: wheel); '
                       'button.accessibilityPerformPress(); SCShareableContent.currentProcess', 'test')
