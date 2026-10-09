"""Exercise actual native CLI output and exit codes, including bad input files."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from cli_runner import build_cli, run_cli


class BatchCliTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = build_cli()

    def test_success_keeps_ids_values_and_logs(self):
        code, report = run_cli(self.binary, {'rules': [
            {'id': 'adult', 'rule': {'>=': [{'var': 'age'}, 18]}},
            {'id': 'log', 'rule': {'log': {'var': 'name'}}}],
            'data': {'age': 22, 'name': 'Ada'}})
        self.assertEqual(code, 0)
        self.assertEqual([row['id'] for row in report['results']], ['adult', 'log'])
        self.assertIs(report['results'][0]['value'], True)
        self.assertEqual(report['results'][1]['logs'], ['Ada'])
        self.assertEqual(report['steps_charged'], sum(row['steps_used'] for row in report['results']))

    def test_rule_failure_exits_one_and_keeps_later_results(self):
        code, report = run_cli(self.binary, {'rules': [
            {'id': 'bad', 'rule': {'unknown': []}}, {'id': 'later', 'rule': 7}],
            'data': {}, 'options': {'max_steps_per_rule': 20, 'max_total_steps': 100}})
        self.assertEqual(code, 1)
        self.assertEqual(report['results'][0]['error']['kind'], 'InvalidRule')
        self.assertIsNone(report['results'][0]['steps_used'])
        self.assertEqual(report['results'][0]['budget_charged'], 20)
        self.assertEqual(report['results'][1]['value'], 7)

    def test_exhaustion_keeps_unexecuted_rule(self):
        code, report = run_cli(self.binary, {'rules': [
            {'id': 'bad', 'rule': {'unknown': []}}, {'id': 'later', 'rule': 7}],
            'data': {}, 'options': {'max_steps_per_rule': 1, 'max_total_steps': 1}})
        self.assertEqual(code, 1)
        self.assertEqual(report['results'][1]['error']['kind'], 'BatchLimitExceeded')
        self.assertEqual(report['results'][1]['budget_charged'], 0)

    def test_empty_batch(self):
        code, report = run_cli(self.binary, {'rules': [], 'data': {}})
        self.assertEqual(code, 0)
        self.assertEqual(report, {'results': [], 'steps_charged': 0, 'successful': 0, 'failed': 0})

    def test_request_rejection_paths(self):
        valid = {'rules': [{'id': 'a', 'rule': 1}], 'data': {}}
        attempts = [
            ({'rules': [{'id': 'a', 'rule': 1}, {'id': 'a', 'rule': 2}], 'data': {}}, '/rules/1/id'),
            ({'rules': [{'id': 1, 'rule': 1}], 'data': {}}, '/rules/0/id'),
            ({'rules': [{'id': 'a'}], 'data': {}}, '/rules/0/rule'),
            ({'rules': {}, 'data': {}}, '/rules'),
            ({'rules': []}, '/data'),
            ({**valid, 'options': {'max_steps_per_rule': 1.5}}, '/options/max_steps_per_rule'),
            ({**valid, 'options': {'surprise': 1}}, '/options/surprise'),
            ({**valid, 'options': []}, '/options'),
            ({**valid, 'data': [[0]], 'options': {'max_depth': 1}}, '/data/0/0'),
        ]
        for document, path in attempts:
            with self.subTest(path=path):
                code, report = run_cli(self.binary, document)
                self.assertEqual(code, 2)
                self.assertEqual(report['error']['kind'], 'InvalidRequest')
                self.assertEqual(report['error']['path'], path)
                self.assertNotIn('results', report)

    def test_usage_and_missing_file(self):
        for arguments in ([], ['/no-such-jsonlogic-file/request.json']):
            code, report = run_cli(self.binary, arguments=arguments)
            self.assertEqual(code, 2)
            self.assertEqual(report['error']['kind'], 'InvalidRequest')

    def test_bad_json_utf8_and_text_limit(self):
        for raw, message in ((b'{', 'invalid request JSON'),
                             (b'\xff', 'not valid UTF-8'),
                             (b' ' * 2097153, '2097152-byte')):
            with self.subTest(message=message):
                code, report = run_cli(self.binary, raw=raw)
                self.assertEqual(code, 2)
                self.assertIn(message, report['error']['message'])


if __name__ == '__main__':
    unittest.main()
