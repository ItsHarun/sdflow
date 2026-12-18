## 0.8.0

- Subflows (SPEC §3.7). `validate` resolves each `invoke.flow` among the flow files of
  the same run and reports `unknown_flow` and `flow_cycle` at each file's own path; with
  `--app`, a subflow's names are checked in its own file. Scenarios take `flows`, as
  definitions or file paths, and `expect.child` checks the subflow's snapshot; the trace
  shows a subflow's states as `addr:pick`. `graph` labels a state with the flow it runs.
- A step with nothing to do is reported as `check` in failures, as in the trace.
- Requires `sdflow` 0.8.0.

## 0.7.0

- First release. The `sdflow` command (SPEC §13): `validate` checks flows, and with
  `--app` the guards, actions, services and views one app version provides; `simulate`
  runs scenarios in the conformance fixture format on a virtual clock; `graph` draws a
  flow as Mermaid or Graphviz. Native executables are attached to the GitHub release.
