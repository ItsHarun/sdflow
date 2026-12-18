# sdflow_cli example

A sign-in flow, the manifest of an app that can run it, and two scenarios.

```
flows/sign_in.json             the flow your server serves
app.json                       what one app version registers
scenarios/signs_in.json        a valid code signs the user in
scenarios/code_expires.json    a code expires after five minutes
```

Run these from this folder after `dart pub global activate sdflow_cli`.

## Check the flow against the app

```
$ sdflow validate flows --app app.json
0 errors, 0 warnings in 1 file
```

If the flow named a view the app doesn't have, or a service it doesn't register,
`validate` would fail with the same code the app reports at run time:

```
flows/sign_in.json: error unknown_service at /states/sending/invoke/src: "sendSms" is not a registered service
```

## Run the scenarios

```
$ sdflow simulate scenarios
✓ a code expires after five minutes  (scenarios/code_expires.json)
    start               → phone
    SUBMIT {phone}      → sending → code  context: phone = "5550100"
    advance 299999ms    · code
    advance 1ms         → expired
    RESEND              → sending → code
✓ a valid code signs the user in  (scenarios/signs_in.json)
    start               → phone
    SUBMIT {phone}      · phone  form rejected: phone pattern
    SUBMIT {phone}      → sending → code  context: phone = "5550100"
    VERIFY {code}       → verifying → signedIn  done
2 scenarios, 0 failures
```

The clock is virtual, so the five-minute wait takes no time.

## Draw it

```
$ sdflow graph flows/sign_in.json
```

```mermaid
stateDiagram-v2
  [*] --> phone
  phone
  sending
  code
  verifying
  expired
  signedIn
  signedIn --> [*]
  phone --> sending: SUBMIT
  sending --> code: done
  sending --> phone: error
  code --> verifying: VERIFY
  code --> expired: after 5min
  verifying --> signedIn: done
  verifying --> code: error
  expired --> sending: RESEND
```

## Write the manifest from the app

In the app's tests, from the same registry and views the app uses:

```dart
test('app manifest', () {
  File('sdflow_app.json').writeAsStringSync(jsonEncode({
    'guards': registry.guards.keys.toList(),
    'actions': registry.actions.keys.toList(),
    'services': registry.services.keys.toList(),
    'views': views.keys.toList(),
  }));
});
```
