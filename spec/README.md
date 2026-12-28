# The shared specification

Every SDK runs these files in its tests, and so does Monoid's server for the parts that concern it. A change of
behaviour starts here.

| File | Holds |
| --- | --- |
| `names.json` | Names, values and app details: what is sent (`null`: refused), and for screens the path the server stores |
| `backoff.json` | The wait after a number of failures, for a random number between 0 and 1 |
| `scenarios.json` | What an app does, and what the SDK must send in response |

## Scenarios

Time starts on Wednesday 2026-12-23, 00:00 UTC, and moves only with `wait`. After every `do` step, the player asks the
SDK whether a batch is due. A batch that no `expect` step mentions is a failure.

| Step | Meaning |
| --- | --- |
| `foreground`, `background` | The app comes to the screen, or leaves it |
| `screen`, `event` | The call with that name; `times` repeats it |
| `consent`, `enabled` | `setConsent` and `setEnabled` with `value` |
| `wait` | `s` seconds pass |
| `answer` | The server answers the last batch. `status: null` is no answer at all |
| `restart` | The process dies and the app starts again, with what the options keep on disk; `version` is the app's new version |

| Expectation | Meaning |
| --- | --- |
| `send` | One batch is sent now, with these `events`, or this `count` of them |
| `nothing` | No batch is sent |
| `wake` | Without another call, the SDK looks again in `in_s` seconds; `null` is never |

`session` and `batch` are labels: the same label is always the same random ID, and another label another one.
`ago_s` is how long before sending the event happened. A field that is not listed must not be sent. Retries use the
random number 0.5, which adds no spread.

## Rules without a scenario

- Session and batch IDs hold at least 122 random bits from a secure generator.
- Times come from the phone's clock, read once at the start, plus a clock that never jumps. JavaScript's and Dart's may stand
  still while the phone sleeps, so their SDKs add what it missed when the app comes back, and never go backwards.
- Requests use HTTPS, keep no cookies or cache (on Android, an app that sets a global `CookieHandler` decides for all of
  its requests), follow no redirect, and carry no `User-Agent` or `Accept-Language` that
  describes the phone. A web view does not let its SDK replace the `User-Agent`, and React Native always follows a redirect.
- By default nothing is written to disk. Files of an option that is switched off are deleted at the next start.
