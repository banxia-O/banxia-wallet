"""验证归澜本机 CLI 金额整数分换算与格式化逻辑。"""

from __future__ import annotations

import importlib.util
from pathlib import Path

import pytest


def _load_cli_module():
    cli_path = (
        Path(__file__).resolve().parents[2] / "agent" / "banxia_ledger_cli.py"
    )
    spec = importlib.util.spec_from_file_location("banxia_ledger_cli", cli_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_yuan_to_cents_and_format():
    cli = _load_cli_module()
    assert cli._yuan_to_cents("30") == 3000
    assert cli._yuan_to_cents("12.5") == 1250
    assert cli._yuan_to_cents("0.01") == 1
    assert cli._format_yuan(3000) == "¥30.00"
    assert cli._format_yuan(-35000) == "-¥350.00"

    with pytest.raises(SystemExit):
        cli._yuan_to_cents("0")
    with pytest.raises(SystemExit):
        cli._yuan_to_cents("-15")
    with pytest.raises(SystemExit):
        cli._yuan_to_cents("12.345")
