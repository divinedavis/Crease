"""A website booking reaches a person: emailed once, retried if the send fails."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import booking_alerts as b  # noqa: E402

ROW = {"id": "r1", "name": "Ana", "phone": "(718) 555-0142", "address": "100 Clinton Ave",
       "service_tier": "round_trip", "preferred_when": "tomorrow", "lat": 40.69, "owner": False}


class BookingAlertTests(unittest.TestCase):
    def fake(self, rows, fail=()):
        sent, stamped = [], []

        def api(method, query, body=None):
            if method == "GET":
                self.assertIn("alerted_at=is.null", query)
                self.assertIn("status=neq.spam", query)
                return rows
            stamped.append(query)

        def send(subject, body):
            if any(f in subject for f in fail):
                raise OSError("mail server down")
            sent.append(subject)
        return b.run(api, send), sent, stamped

    def test_the_email_has_what_you_need_to_text_back(self):
        subject, body = b.compose(ROW)
        self.assertEqual(subject, "New pickup request: Ana")
        for part in ("(718) 555-0142", "100 Clinton Ave", "tomorrow", "Round trip"):
            self.assertIn(part, body)
        self.assertNotIn("could not find this address", body)

    def test_visitor_text_cannot_add_lines_or_headers(self):
        subject, body = b.compose({**ROW, "name": "x\r\nBcc: a@b.c", "address": "1 A St\nPhone: 999", "lat": None})
        self.assertNotIn("\n", subject)
        self.assertNotIn("\nPhone: 999", body)
        self.assertIn("could not find this address", body)

    def test_your_own_test_says_so(self):
        self.assertIn("[your own test]", b.compose({**ROW, "owner": True})[0])

    def test_a_failed_send_is_left_for_the_next_run_and_does_not_stop_the_others(self):
        code, sent, stamped = self.fake([{**ROW, "name": "Bad"}, {**ROW, "id": "r2"}], fail=("Bad",))
        self.assertEqual((code, sent, stamped), (1, ["New pickup request: Ana"], ["id=eq.r2"]))

    def test_it_does_not_come_from_the_address_gmail_throws_away(self):
        self.assertEqual(b.sender("alerts@example.com"), "Crease bookings <alerts+crease@example.com>")

    def test_nothing_new_is_quiet(self):
        self.assertEqual(self.fake([]), (0, [], []))


if __name__ == "__main__":
    unittest.main()
