"""Tests for app_version.py, the same cases as Mochi's. Run: python3 test_app_version.py
(from any folder; it needs nothing installed)."""

import datetime
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import app_version  # noqa: E402

NOV = datetime.date(2026, 11, 12)
DEC = datetime.date(2026, 12, 3)
JAN = datetime.date(2027, 1, 8)


def choose(app_store=(), testflight=(), today=NOV):
    return app_version.choose(list(app_store), list(testflight), today)


class AppVersionTest(unittest.TestCase):
    def test_after_a_submission_the_next_build_is_the_next_version(self):
        self.assertEqual("1.11.2", choose([("1.11.1", "WAITING_FOR_REVIEW")], ["1.0", "1.11.1"]))

    def test_builds_keep_going_on_a_train_that_has_not_been_submitted(self):
        self.assertEqual("1.11.2", choose([("1.11.1", "READY_FOR_SALE")], ["1.11.1", "1.11.2"]))

    def test_a_train_that_has_not_been_submitted_keeps_its_number_into_a_new_month(self):
        self.assertEqual("1.11.2", choose([("1.11.1", "READY_FOR_SALE")], ["1.11.2"], DEC))

    def test_the_first_submission_in_a_new_month_moves_to_its_first_version(self):
        self.assertEqual("1.12.1", choose([("1.11.2", "IN_REVIEW")], ["1.11.2"], DEC))

    def test_january_starts_the_next_year(self):
        self.assertEqual("2.1.1", choose([("1.12.3", "READY_FOR_SALE")], ["1.12.3"], JAN))

    def test_every_state_apple_holds_counts_as_submitted(self):
        for state in [
            "WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
            "PROCESSING_FOR_DISTRIBUTION", "READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "ACCEPTED",
            "REPLACED_WITH_NEW_VERSION", "WAITING_FOR_EXPORT_COMPLIANCE",
        ]:
            self.assertEqual("1.11.2", choose([("1.11.1", state)], ["1.11.1"]), state)

    # Rejected, pulled from review, or a draft made in App Store Connect: the version about to be
    # submitted takes the builds.
    def test_an_open_app_store_version_takes_the_builds(self):
        for state in [
            "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "REJECTED",
            "METADATA_REJECTED", "INVALID_BINARY",
        ]:
            self.assertEqual("1.11.1", choose([("1.11.1", state)], ["1.11.1"]), state)

    def test_a_rejected_version_wins_over_a_newer_train_so_it_can_be_resubmitted(self):
        app_store = [("1.11.1", "REJECTED"), ("1.0", "REPLACED_WITH_NEW_VERSION")]
        self.assertEqual("1.11.1", choose(app_store, ["1.11.1", "1.11.2"]))

    def test_a_draft_typed_in_app_store_connect_is_followed(self):
        app_store = [("1.11.4", "PREPARE_FOR_SUBMISSION"), ("1.11.2", "READY_FOR_SALE")]
        self.assertEqual("1.11.4", choose(app_store, ["1.11.2"]))

    def test_versions_compare_as_numbers_not_text(self):
        app_store = [("1.11.10", "READY_FOR_SALE"), ("1.11.9", "READY_FOR_SALE")]
        self.assertEqual("1.11.11", choose(app_store, ["1.11.10"]))

    def test_an_app_with_only_testflight_builds_stays_on_its_train(self):
        self.assertEqual("1.11.1", choose(testflight=["1.0", "1.11.1"]))

    def test_an_app_with_nothing_yet_starts_this_month(self):
        self.assertEqual("1.11.1", choose())

    def test_the_old_two_part_launch_version_orders_below_the_new_scheme(self):
        self.assertEqual("1.11.1", choose([("1.0", "READY_FOR_SALE")], ["1.0", "1.11.1"]))
        self.assertEqual("1.11.1", choose([("1.0", "READY_FOR_SALE")], ["1.0"]))

    # Where Runway and Barricade stood on Nov 30, 2026: 1.0 and 1.1 waiting for review.
    def test_an_old_version_in_review_moves_the_next_build_to_this_month(self):
        self.assertEqual("1.11.1", choose([("1.0", "WAITING_FOR_REVIEW")], ["1.0", "0.1"]))
        self.assertEqual("1.11.1", choose([("1.1", "WAITING_FOR_REVIEW")], ["1.1", "1.0"]))

    def test_unreadable_versions_are_ignored(self):
        app_store = [("1.11.1", "IN_REVIEW"), ("beta", "PREPARE_FOR_SUBMISSION")]
        self.assertEqual("1.11.2", choose(app_store, ["1.11.1", "", "1.2.3.4", "1..2"]))

    def test_a_version_dated_ahead_of_the_clock_still_moves_forward(self):
        self.assertEqual("1.12.2", choose([("1.12.1", "IN_REVIEW")], today=NOV))

    def test_parse(self):
        self.assertEqual([1, 11, 2], app_version.parse("1.11.2"))
        self.assertEqual([1, 0, 0], app_version.parse("1.0"))
        self.assertIsNone(app_version.parse("1.x"))
        self.assertIsNone(app_version.parse(None))


if __name__ == "__main__":
    unittest.main()
