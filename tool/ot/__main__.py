import signal
import sys

signal.signal(signal.SIGINT, signal.SIG_DFL)  # no traceback while starting
from .cli import main

sys.exit(main())
