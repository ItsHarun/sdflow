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
        for flow in fixture.get("flows", []):
            definitions.append((f"{path.name} flows/{flow['id']}", flow))

# Shape errors the schema must catch (the engine reports the same codes).
must_fail = {
    "unknown operator": {"cat": ["a"]},
    "two operators in one object": {"==": [1, 1], "!=": [1, 2]},
    "var outside context/event/store": {"var": "user.age"},
    "var into a store with no name": {"var": "store"},
    "var into a store with a bad name": {"var": "store.my-cart.items"},
    "too many arguments": {">": [1, 2, 3]},
}

# Form fields the schema must reject (the engine reports these at load).
must_fail_fields = {
    "unknown keyword": {"type": "string", "format": "email"},
    "keyword for another type": {"type": "integer", "maxLength": 3},
    "pattern without maxLength": {"type": "string", "pattern": "^[0-9]+$"},
    "unknown type": {"type": "date"},
}

# State shapes the schema must reject (the engine reports these at load).
leaf = {"on": {"GO": "done"}}
must_fail_states = {
    "compound without initial": {"states": {"b": leaf}},
    "compound with invoke": {"initial": "b", "states": {"b": leaf}, "invoke": {"src": "load"}},
    "atomic with onDone": {"onDone": "done", "on": {"GO": "done"}},
    "type atomic with states": {"type": "atomic", "initial": "b", "states": {"b": leaf}},
    "final with states": {"type": "final", "initial": "b", "states": {"b": leaf}},
    "delay that is not milliseconds": {"after": {"1s": "done"}},
    "delay with a leading zero": {"after": {"01000": "done"}},
    "final with after": {"type": "final", "after": {"1000": "done"}},
    "invoke with src and flow": {"invoke": {"src": "load", "flow": "f"}},
    "invoke with neither": {"invoke": {"onDone": "done"}},
    "subflow with a form": {"invoke": {"flow": "f"}, "form": {"fields": {"x": {"type": "string"}}}},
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

for label, field in must_fail_fields.items():
    flow = {"sdflow": 1, "id": "t", "version": "1", "initial": "a",
            "states": {"a": {"form": {"fields": {"f": field}}, "on": {"SUBMIT": "a"}}}}
    if validator.is_valid(flow):
        failures += 1
        print(f"schema accepted an invalid field: {label}")

for label, state in must_fail_states.items():
    flow = {"sdflow": 1, "id": "t", "version": "1", "initial": "a",
            "states": {"a": state, "done": {"type": "final"}}}
    if validator.is_valid(flow):
        failures += 1
        print(f"schema accepted an invalid state: {label}")

print(f"{len(definitions)} definitions, {len(must_fail)} invalid guards and "
      f"{len(must_fail_fields)} invalid fields and "
      f"{len(must_fail_states)} invalid states checked, {failures} failures")
sys.exit(1 if failures else 0)
