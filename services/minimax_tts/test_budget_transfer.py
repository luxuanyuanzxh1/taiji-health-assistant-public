import tempfile
from pathlib import Path
import unittest
from relay import Budget, RelayError

class BudgetTransferTests(unittest.TestCase):
    def test_cloud_allocation_disables_old_and_restarted_local_objects(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/'budget.json';old=Budget(path);old.reserve(200)
            cached=Budget(path);cap=old.transfer_to_cloud('https://budget-1.example.invalid')
            self.assertLessEqual(cap+200*350000,980000000)
            for client in [cached,Budget(path)]:
                with self.assertRaisesRegex(RelayError,'迁移'):
                    client.reserve(1)
            self.assertEqual(Budget(path).transfer_to_cloud('https://budget-1.example.invalid'),cap)
    def test_retry_cannot_allocate_the_same_budget_to_another_cloud_worker(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/'budget.json';b=Budget(path);b.reserve(2600)
            cap=b.transfer_to_cloud('https://budget-2.example.invalid')
            self.assertEqual(cap,70000000)
            with self.assertRaisesRegex(RelayError,'另一个'):
                Budget(path).transfer_to_cloud('https://budget-3.example.invalid')
            with self.assertRaises(RelayError): Budget(path).reserve(200)
