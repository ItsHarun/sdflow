"""Checks flow.schema.json against the conformance fixtures and examples.

Every runtime fixture's definition must be valid. Run from the repo root:
    pip install 'jsonschema>=4.18' && python3 tool/check_schema.py
"""
import json
import pathlib
import sys

from jsonschema import Draft202012Validator

root = pathlib.Path(__file__).resolve().parent.parent
schema = json.loads((root / "flow.schema.json").read_text())
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)

definitions = []
for path in sorted((root / "conformance").glob("*.json")):
    fixture = json.loads(path.read_text())
    if "steps" in fixture:
        definitions.append((path.name, fixture["definition"]))

# Shape errors the schema must catch (the engine reports the same codes).
must_fail = {
    "unknown operator": {"cat": ["a"]},
    "two operators in one object": {"==": [1, 1], "!=": [1, 2]},
    "var outside context/event": {"var": "user.age"},
    "too many arguments": {">": [1, 2, 3]},
}

failures = 0
for name, definition in definitions:
    for error in validator.iter_errors(definition):
        failures += 1
        print(f"{name}: {error.json_path}: {error.message}")

for label, guard in must_fail.items():
    flow = {"sdflow": 1, "id": "t", "version": "1", "initial": "a",
            "states": {"a": {"on": {"GO": {"target": "a", "guard": guard}}}}}
    if validator.is_valid(flow):
        failures += 1
        print(f"schema accepted an invalid guard: {label}")

print(f"{len(definitions)} definitions and {len(must_fail)} invalid guards checked, "
      f"{failures} failures")
sys.exit(1 if failures else 0)
