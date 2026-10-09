#!/usr/bin/env python3
"""Replay every actual Form.io renderer rule/context through the native CLI."""
from collections import Counter
from decimal import Decimal
import hashlib
import json

from cli_runner import ROOT, build_cli, run_cli
from check_compat import difference


def normalized(value):
    return json.loads(json.dumps(value), parse_int=Decimal, parse_float=Decimal)


def main():
    source = ROOT / 'output/sdk/formio-observations.json'
    payload = json.loads(source.read_text())
    observations = payload['observations']
    if not observations or {row['backend'] for row in observations} != {'js', 'wasm-gc'}:
        raise RuntimeError('both SDK backends must have actual renderer observations')
    groups = {}
    for index, row in enumerate(observations):
        if row['source'] != 'actual-formio-renderer-jsdom' or row['result']['ok'] is not True:
            raise RuntimeError('expected a successful actual renderer observation')
        key = json.dumps(row['data'], sort_keys=True)
        groups.setdefault(key, []).append((index, row))
    binary = build_cli()
    for key, rows in groups.items():
        code, report = run_cli(binary, {
            'rules': [{'id': str(index), 'rule': row['rule']} for index, row in rows],
            'data': json.loads(key),
        })
        if code != 0 or report['failed'] != 0 or len(report['results']) != len(rows):
            raise RuntimeError(f'native replay failed: {report}')
        for actual, (index, row) in zip(report['results'], rows):
            if actual['id'] != str(index) or actual['ok'] is not True:
                raise RuntimeError('native replay changed IDs/order or failed a rule')
            path = difference(normalized(row['result']['value']), normalized(actual['value']))
            if path is not None:
                raise RuntimeError(f'native differs at observation {index}{path}')
    # Use the same strict comparator to prove that a changed value is rejected.
    negative_control = difference(normalized(observations[0]['result']['value']),
                                  {'deliberate_mismatch': True}) is not None
    if not negative_control:
        raise RuntimeError('negative comparison control did not reject a mismatch')
    report = {
        'passed': True, 'observations': len(observations), 'contexts': len(groups),
        'backends': dict(Counter(row['backend'] for row in observations)),
        'observations_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
        'native_binary_sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'negative_control': negative_control,
    }
    (ROOT / 'output/sdk/formio-native-report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f"native: {len(observations)} actual renderer calls across {len(groups)} contexts match both SDK backends")


if __name__ == '__main__':
    main()
