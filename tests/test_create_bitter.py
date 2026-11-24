"""Tests for scripts/create_bitter.py (.d External_Magnets lines)."""

import copy
import json
import math
import sys
from pathlib import Path

import pytest

_SCRIPTS_DIR = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(_SCRIPTS_DIR))

from create_bitter import (  # noqa: E402
    build_bitter_from_config,
    external_magnets_lines,
    main,
)

_N5 = _SCRIPTS_DIR / "Bitter_stacking" / "bitters" / "M9M10-ext-n5.json"
_RHO_CU = 1.7241379310345e-08


def _cfg() -> dict:
    return json.loads(_N5.read_text(encoding="utf-8"))


def _parse(lines: list[str]) -> list[list[float]]:
    return [[float(v) for v in line.split()] for line in lines]


def test_one_line_per_segment_contiguous():
    bitter = build_bitter_from_config(_cfg())
    rows = _parse(external_magnets_lines(bitter, current=31000.0, rho=_RHO_CU))
    h = bitter.modelaxi.h * 1e-3
    assert len(rows) == 3
    assert all(r[0] == 1 for r in rows)
    assert rows[0][3] == pytest.approx(-h)
    assert rows[-1][4] == pytest.approx(h)
    for prev, nxt in zip(rows, rows[1:]):
        assert prev[4] == pytest.approx(nxt[3])
    assert [r[7] for r in rows] == [7, 62, 7]
    assert all(r[1:3] == [0.343, 0.5] for r in rows)
    assert all(r[6] == pytest.approx(_RHO_CU) for r in rows)


def test_current_density_gives_back_current():
    bitter = build_bitter_from_config(_cfg())
    rows = _parse(external_magnets_lines(bitter, current=31000.0, rho=_RHO_CU))
    for _t, r1, r2, z1, z2, j, _rho, n in rows:
        assert j * (z2 - z1) * r1 * math.log(r2 / r1) / n == pytest.approx(31000.0, rel=1e-6)
    assert rows[1][5] == pytest.approx(3.693361e7, rel=1e-6)


def test_single_segment():
    cfg = _cfg()
    cfg["segments"] = [copy.deepcopy(cfg["segments"][1])]
    cfg.pop("dead_discs", None)
    bitter = build_bitter_from_config(cfg)
    rows = _parse(external_magnets_lines(bitter, current=1.0, rho=_RHO_CU))
    assert len(rows) == 1
    assert rows[0][3] == pytest.approx(-rows[0][4])


def test_cli_writes_d_file(tmp_path):
    assert main([str(_N5), "--d", "--current", "31000", "--output-dir", str(tmp_path)]) == 0
    text = (tmp_path / "M9M10-ext-n5.d").read_text(encoding="utf-8")
    lines = text.splitlines()
    assert lines[0].startswith("#Type")
    assert len([line for line in lines if not line.startswith("#")]) == 3
