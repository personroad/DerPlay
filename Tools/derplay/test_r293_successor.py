import unittest
class R293Tests(unittest.TestCase):
    def test_reversible_scope_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

