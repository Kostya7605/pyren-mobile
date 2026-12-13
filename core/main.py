"""Entry point used by the mobile app (serious_python runs main.py)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pyren_server  # noqa: E402

pyren_server.main()
