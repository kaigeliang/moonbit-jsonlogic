"""Build and invoke the public native batch CLI for integration checks."""
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def build_cli():
    subprocess.run(['moon', 'build', 'src/cli', '--release', '--target', 'native',
                    '--target-dir', 'output/cli-check'], cwd=ROOT, check=True, timeout=120)
    binary = ROOT / 'output/cli-check/native/release/build/kaigeliang/jsonlogic/cli/cli.exe'
    if not binary.is_file():
        raise RuntimeError(f'CLI build did not produce {binary}')
    return binary


def run_cli(binary, document=None, *, raw=None, arguments=None):
    with tempfile.TemporaryDirectory(prefix='jsonlogic-cli-') as directory:
        if arguments is None:
            request = Path(directory) / 'request.json'
            request.write_bytes(raw if raw is not None else
                                json.dumps(document, ensure_ascii=True).encode('utf-8'))
            arguments = [str(request)]
        result = subprocess.run([str(binary), *arguments], capture_output=True,
                                text=True, timeout=30)
        return result.returncode, json.loads(result.stdout)
