## 0.9.0

- Requires `sdflow_flutter` 0.9.0. Each store the step's flow names is in the screen's
  data model under `/sdflow/stores/<name>`, so a `Text` can show the cart's count.

## 0.8.0

- Requires `sdflow_flutter` 0.8.0: a subflow's steps can be A2UI screens too. Each
  surface is keyed by the step's id (`address/pick`), and `/sdflow` holds the subflow's
  own state and context.

## 0.6.0

- First release. `a2uiView(catalogs: ...)` draws steps with `meta.view: "a2ui"` from the
  A2UI 1.0 JSON in `meta.a2ui` (SPEC §12): actions become flow events with their resolved
  context as data, and the flow's context, form errors and `canGoBack` are kept in each
  screen's data model under `/sdflow`. Built on `a2ui_flutter` 0.7.
