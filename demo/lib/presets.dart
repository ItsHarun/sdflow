/// A starting flow for the editor.
typedef Preset = ({String name, String json});

/// The flows the playground opens with. Each one shows a different feature.
const presets = <Preset>[
  (name: 'Age gate', json: _ageGate),
  (name: 'Sign in with a code', json: _signIn),
  (name: 'Feedback', json: _feedback),
];

const _ageGate = r'''{
  "sdflow": 1,
  "id": "age-gate",
  "version": "1",
  "initial": "age",
  "states": {
    "age": {
      "meta": {
        "view": "form",
        "title": "How old are you?",
        "body": "Under 18 adds a guardian step. That rule lives in this JSON, not in the app.",
        "fields": [{ "name": "age", "label": "Age", "type": "number" }]
      },
      "on": {
        "SUBMIT": {
          "guard": { "!": { "missing": ["event.data.age"] } },
          "target": "check",
          "actions": [
            { "type": "assign", "params": { "path": "/age", "from": "/event/data/age" } }
          ]
        }
      }
    },
    "check": {
      "always": [
        { "target": "guardian", "guard": { "<": [{ "var": "context.age" }, 18] } },
        { "target": "welcome" }
      ]
    },
    "guardian": {
      "meta": {
        "view": "form",
        "title": "Your guardian's email",
        "body": "We'll ask them to confirm.",
        "fields": [{ "name": "email", "label": "Guardian's email", "type": "email" }]
      },
      "on": {
        "SUBMIT": {
          "guard": { "in": ["@", { "var": "event.data.email" }] },
          "target": "welcome",
          "actions": [
            { "type": "assign", "params": { "path": "/guardian", "from": "/event/data/email" } }
          ]
        }
      }
    },
    "welcome": {
      "meta": {
        "view": "message",
        "title": "You're in",
        "body": "Now change 18 to 21 in the editor and try again.",
        "action": { "label": "Finish", "event": "DONE" }
      },
      "on": { "DONE": "done" }
    },
    "done": { "type": "final", "output": "/context" }
  }
}
''';

const _signIn = r'''{
  "sdflow": 1,
  "id": "sign-in",
  "version": "1",
  "initial": "phone",
  "context": { "attempts": 0 },
  "states": {
    "phone": {
      "meta": {
        "view": "form",
        "title": "Sign in",
        "body": "Any number works, except one containing 000: that one fails, to show onError.",
        "fields": [{ "name": "phone", "label": "Phone number", "type": "phone" }],
        "submit": { "label": "Send code" }
      },
      "on": {
        "SUBMIT": {
          "guard": { "!": { "missing": ["event.data.phone"] } },
          "target": "route",
          "actions": [
            { "type": "assign", "params": { "path": "/phone", "from": "/event/data/phone" } }
          ]
        }
      }
    },
    "route": {
      "always": [
        { "target": "failing", "guard": { "in": ["000", { "var": "context.phone" }] } },
        { "target": "sending" }
      ]
    },
    "sending": {
      "meta": { "view": "loading", "title": "Sending a code", "history": false },
      "invoke": { "src": "wait", "input": { "ms": { "value": 1200 } }, "onDone": "code" }
    },
    "failing": {
      "meta": { "view": "loading", "title": "Sending a code", "history": false },
      "invoke": {
        "src": "fail",
        "input": { "code": { "value": "sms_unavailable" } },
        "onError": "phone"
      }
    },
    "code": {
      "meta": {
        "view": "form",
        "title": "Enter the code",
        "body": "It's 123456. Three wrong codes lock sign-in.",
        "fields": [{ "name": "code", "label": "6-digit code" }],
        "submit": { "label": "Verify" }
      },
      "on": {
        "SUBMIT": [
          { "target": "signedIn", "guard": { "==": [{ "var": "event.data.code" }, "123456"] } },
          { "target": "locked", "guard": { ">=": [{ "var": "context.attempts" }, 2] } },
          { "actions": [{ "type": "increment", "params": { "path": "/attempts" } }] }
        ]
      }
    },
    "locked": {
      "type": "final",
      "meta": { "view": "message", "title": "Too many tries", "body": "Sign-in is locked." }
    },
    "signedIn": {
      "type": "final",
      "meta": { "view": "message", "title": "Signed in", "body": "The flow's output is in the inspector." },
      "output": "/context"
    }
  }
}
''';

const _feedback = r'''{
  "sdflow": 1,
  "id": "feedback",
  "version": "1",
  "initial": "rate",
  "states": {
    "rate": {
      "meta": {
        "view": "choice",
        "title": "How was your order?",
        "options": [
          { "label": "1 · Poor", "event": "RATE", "data": { "stars": 1 } },
          { "label": "2", "event": "RATE", "data": { "stars": 2 } },
          { "label": "3 · Okay", "event": "RATE", "data": { "stars": 3 } },
          { "label": "4", "event": "RATE", "data": { "stars": 4 } },
          { "label": "5 · Great", "event": "RATE", "data": { "stars": 5 } }
        ]
      },
      "on": {
        "RATE": [
          {
            "target": "why",
            "guard": { "<": [{ "var": "event.data.stars" }, 3] },
            "actions": [
              { "type": "assign", "params": { "path": "/stars", "from": "/event/data/stars" } }
            ]
          },
          {
            "target": "thanks",
            "actions": [
              { "type": "assign", "params": { "path": "/stars", "from": "/event/data/stars" } }
            ]
          }
        ]
      }
    },
    "why": {
      "meta": {
        "view": "form",
        "title": "What went wrong?",
        "fields": [{ "name": "reason", "label": "Tell us more" }],
        "submit": { "label": "Send" }
      },
      "on": {
        "SUBMIT": {
          "target": "thanks",
          "actions": [
            { "type": "assign", "params": { "path": "/reason", "from": "/event/data/reason" } },
            { "type": "track", "params": { "name": "low_rating" } }
          ]
        }
      }
    },
    "thanks": {
      "type": "final",
      "meta": { "view": "message", "title": "Thanks for the feedback" },
      "output": "/context"
    }
  }
}
''';
