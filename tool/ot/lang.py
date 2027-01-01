"""Messages come in pairs: t(Russian, English). The launcher passes the language in OT_LANG."""
import os

ENGLISH = os.environ.get("OT_LANG") != "ru"


def t(ru, en):
    return en if ENGLISH else ru
