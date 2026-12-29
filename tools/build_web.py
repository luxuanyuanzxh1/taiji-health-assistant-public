#!/usr/bin/env python3
"""Build the private web application with locally served runtime resources."""
from pathlib import Path
import subprocess

app = Path(__file__).resolve().parents[1] / 'apps/taiji_app'
subprocess.run(['npm', 'run', 'build'], cwd=app, check=True)
subprocess.run(['flutter', 'build', 'web', '--release', '--no-web-resources-cdn'], cwd=app, check=True)
