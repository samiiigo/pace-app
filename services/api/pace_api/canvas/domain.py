"""Dependency-free Canvas identifiers and safe provider errors."""
from __future__ import annotations

from typing import Any


class CanvasError(Exception):
    def __init__(self, message: str, status: int = 502, code: str = "CANVAS_UNAVAILABLE",
                 retry_after: int | None = None):
        super().__init__(message)
        self.status = status
        self.code = code
        self.retry_after = retry_after


def parse_id(value: Any) -> str:
    # Canvas IDs can be larger than JavaScript's safe integer range.
    if isinstance(value, bool) or not isinstance(value, (int, str)):
        raise CanvasError("Canvas returned an invalid item identifier.")
    result = str(value)
    if not result.isascii() or not result.isdigit() or result.startswith("0") or len(result) > 20:
        raise CanvasError("Canvas returned an invalid item identifier.")
    return result


