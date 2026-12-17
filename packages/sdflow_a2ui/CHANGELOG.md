## 0.6.0

- First release. `a2uiView(catalogs: ...)` draws steps with `meta.view: "a2ui"` from the
  A2UI 1.0 JSON in `meta.a2ui` (SPEC §12): actions become flow events with their resolved
  context as data, and the flow's context, form errors and `canGoBack` are kept in each
  screen's data model under `/sdflow`. Built on `a2ui_flutter` 0.7.
