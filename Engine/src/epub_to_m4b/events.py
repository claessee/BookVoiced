from __future__ import annotations

import json
import sys
from dataclasses import dataclass
from typing import Any


@dataclass
class Reporter:
    json_mode: bool = False

    def emit(self, event: str, **values: Any) -> None:
        if self.json_mode:
            print(json.dumps({"event": event, **values}, ensure_ascii=False), flush=True)
        else:
            message = values.get("message")
            if message:
                print(message, file=sys.stderr, flush=True)

    def error(self, message: str) -> None:
        if self.json_mode:
            self.emit("error", message=message)
        else:
            print(f"Error: {message}", file=sys.stderr, flush=True)

