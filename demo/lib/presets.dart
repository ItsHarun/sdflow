/// A starting flow for the editor.
typedef Preset = ({String name, String json});

/// The flows the playground opens with. Each one shows a different feature.
const presets = <Preset>[
  (name: 'Age gate', json: _ageGate),
  (name: 'Sign in with a code', json: _signIn),
  (name: 'Feedback', json: _feedback),
  (name: 'Checkout in sections', json: _checkout),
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
        "body": "Under 18 adds a guardian step. That rule lives in this JSON, not in the app."
      },
      "form": {
        "fields": {
          "age": {
            "type": "integer",
            "title": "Age",
            "required": true,
            "minimum": 0,
            "maximum": 130,
            "bind": "/age",
            "messages": { "required": "Enter your age", "type": "Use a whole number" }
          }
        }
      },
      "on": {
        "SUBMIT": [
          { "target": "guardian", "guard": { "<": [{ "var": "context.age" }, 18] } },
          { "target": "welcome" }
        ]
      }
    },
    "guardian": {
      "meta": {
        "view": "form",
        "title": "Your guardian's email",
        "body": "We'll ask them to confirm."
      },
      "form": {
        "fields": {
          "email": {
            "type": "string",
            "title": "Guardian's email",
            "required": true,
            "pattern": "^[^@\\s]+@[^@\\s]+$",
            "maxLength": 254,
            "bind": "/guardian",
            "messages": { "pattern": "That doesn't look like an email" }
          }
        }
      },
      "on": { "SUBMIT": "welcome" }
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
        "submit": { "label": "Send code" }
      },
      "form": {
        "fields": {
          "phone": {
            "type": "string",
            "title": "Phone number",
            "required": true,
            "pattern": "^\\+?[0-9 ]{7,15}$",
            "maxLength": 16,
            "bind": "/phone",
            "messages": { "pattern": "Use 7 to 15 digits" }
          }
        }
      },
      "on": {
        "SUBMIT": [
          { "target": "failing", "guard": { "in": ["000", { "var": "context.phone" }] } },
          { "target": "sending" }
        ]
      }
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
        "submit": { "label": "Verify" },
        "countdown": { "60000": "The code expires in" }
      },
      "after": { "60000": "expired" },
      "form": {
        "fields": {
          "code": {
            "type": "string",
            "title": "6-digit code",
            "required": true,
            "pattern": "^[0-9]{6}$",
            "maxLength": 6,
            "messages": { "pattern": "The code has 6 digits" }
          }
        }
      },
      "on": {
        "SUBMIT": [
          { "target": "signedIn", "guard": { "==": [{ "var": "event.data.code" }, "123456"] } },
          { "target": "locked", "guard": { ">=": [{ "var": "context.attempts" }, 2] } },
          { "actions": [{ "type": "increment", "params": { "path": "/attempts" } }] }
        ]
      }
    },
    "expired": {
      "meta": {
        "view": "message",
        "title": "The code expired",
        "body": "A delayed transition moved the flow here after 60 seconds.",
        "back": false,
        "action": { "label": "Start again", "event": "RESTART" }
      },
      "on": { "RESTART": "phone" }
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
        "submit": { "label": "Send" }
      },
      "form": {
        "fields": {
          "reason": {
            "type": "string",
            "title": "Tell us more",
            "description": "Optional, up to 280 characters",
            "maxLength": 280,
            "bind": "/reason"
          },
          "contact": {
            "type": "boolean",
            "title": "You can contact me about this",
            "bind": "/contact"
          }
        }
      },
      "on": {
        "SUBMIT": {
          "target": "thanks",
          "actions": [{ "type": "track", "params": { "name": "low_rating" } }]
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

const _checkout = r'''{
  "sdflow": 1,
  "id": "checkout",
  "version": "1",
  "initial": "cart",
  "states": {
    "cart": {
      "meta": {
        "view": "message",
        "title": "Your cart",
        "body": "2 items · $18.50. Checkout has two sections, Delivery and Payment. Each section is a state with its own states.",
        "action": { "label": "Check out", "event": "NEXT" }
      },
      "on": { "NEXT": "delivery" }
    },
    "delivery": {
      "meta": { "title": "Delivery" },
      "initial": "address",
      "on": { "CANCEL": "cancelled" },
      "onDone": {
        "target": "payment",
        "actions": [{ "type": "assign", "params": { "path": "/slot", "from": "/event/output" } }]
      },
      "states": {
        "address": {
          "meta": { "view": "form", "title": "Where to?", "submit": { "label": "Continue" } },
          "form": {
            "fields": {
              "street": { "type": "string", "title": "Street", "required": true, "maxLength": 80, "bind": "/address/street" },
              "postcode": {
                "type": "string",
                "title": "Postcode",
                "required": true,
                "pattern": "^[0-9]{5}$",
                "maxLength": 5,
                "bind": "/address/postcode",
                "messages": { "pattern": "Use 5 digits" }
              }
            }
          },
          "on": { "SUBMIT": "slot" }
        },
        "slot": {
          "meta": {
            "view": "choice",
            "title": "When?",
            "body": "Cancel is handled by the Delivery section, not by this step.",
            "options": [
              { "label": "As soon as possible", "event": "PICK", "data": { "slot": "asap" } },
              { "label": "This evening", "event": "PICK", "data": { "slot": "evening" } },
              { "label": "Cancel the order", "event": "CANCEL" }
            ]
          },
          "on": { "PICK": "deliveryDone" }
        },
        "deliveryDone": { "type": "final", "output": "/event/data/slot" }
      }
    },
    "payment": {
      "meta": { "title": "Payment" },
      "initial": "card",
      "onDone": "placed",
      "states": {
        "card": {
          "meta": {
            "view": "form",
            "title": "Card details",
            "body": "Not a real payment: any 16 digits work.",
            "submit": { "label": "Pay $18.50" }
          },
          "form": {
            "fields": {
              "card": {
                "type": "string",
                "title": "Card number",
                "required": true,
                "pattern": "^[0-9]{16}$",
                "maxLength": 16,
                "messages": { "pattern": "Use 16 digits" }
              }
            }
          },
          "on": { "SUBMIT": "paying" }
        },
        "paying": {
          "meta": { "view": "loading", "title": "Paying", "history": false },
          "invoke": { "src": "wait", "input": { "ms": { "value": 1000 } }, "onDone": "paid" }
        },
        "paid": { "type": "final" }
      }
    },
    "cancelled": {
      "type": "final",
      "meta": { "view": "message", "title": "Order cancelled", "body": "CANCEL bubbled up from the step to the Delivery section." }
    },
    "placed": {
      "type": "final",
      "meta": { "view": "message", "title": "Order placed", "body": "The flow's output is in the inspector." },
      "output": "/context"
    }
  }
}''';
