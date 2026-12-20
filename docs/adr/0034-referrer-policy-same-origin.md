# 0034: The gateway's referrer policy is same-origin, so a browser's forms pass the origin check

**Status:** accepted
**Date:** 2026-12-20

## Context

ADR 0017 set `Referrer-Policy: no-referrer` on every gateway page, so proposal addresses and sign-in
codes do not reach Forgejo, and refused any form whose `Origin` header is not the gateway's own. Under
`no-referrer`, the Fetch standard has a browser send `Origin: null` with a form posted from the page,
even to the page's own origin. So every form a real browser posted was refused, "This form did not
come from this page.": a chat question, a confirmation, signing out.

The tests did not see it. Both scripted browsers, the Go one in `images/gateway/main_test.go` and the
Python one in `test/lib/browser.sh`, set `Origin` to the gateway's address on every form, whatever the
page's policy, which no browser does. It was found by signing in with Chrome and asking a question.

## Decision

- **The gateway sends `Referrer-Policy: same-origin`.** A browser sends no referrer to another site,
  Forgejo included, so proposal addresses and sign-in codes still do not leave the gateway, and sends
  the gateway's origin with the gateway's own forms.
- **`Origin: null` is still refused.** Accepting it would accept a form from any opaque origin, such as
  a sandboxed frame or a `data:` page. The session's CSRF token is still required as well.
- **Both scripted browsers send the `Origin` a browser would,** from the `Referrer-Policy` of the
  gateway's last page, a 200 answer, not a redirect: `null` under `no-referrer`, the gateway's origin
  otherwise. Both send `Sec-Fetch-Site: same-origin` with a form to the gateway, as Chrome does, and
  `cross-site` with one from another origin.
- **A form with `Origin: null` is checked refused,** by the Go tests and, against the deployed
  gateway, by `make test-gateway`.

## Alternatives

- **Accepting `Origin: null` when `Sec-Fetch-Site` is `same-origin`.** A browser that sends neither
  header would then rest on the CSRF token alone more often, and the origin check would mean less.
- **Dropping the origin check.** The CSRF token alone guards a form, but the origin check is the
  second guard ADR 0017 chose, at no cost once the policy is right.
- **Setting `referrerpolicy` on each link instead of a header.** Every new link would need it, and one
  forgotten would send a proposal address to Forgejo.

## Consequences

- A real browser can ask, confirm and sign out.
- Referrers within the gateway are now sent. The gateway does not read them.
- The VM runs the old gateway until the next `make rebuild`, and the eval baselines need saving again
  afterwards, as ADR 0033 says.
- Under the old header, `make test-db` now fails as Chrome did: the chat turn and the confirmation get
  403. So do `make test-gateway`, `make test-adversarial`, `make test-poisoned`, `make demo` and the
  generation gate, on a VM still running the old gateway: their genuine forms now get 403 until a
  `make rebuild` deploys this one.

### What this does not prove

- **That every browser behaves this way.** Headless Chrome was checked, below. Firefox and Safari were
  not, though the Fetch standard they follow says the same.
- **That the scripted browsers match a browser in every other header.** Only `Origin` is modelled from
  the policy, and `Sec-Fetch-Site` from where the form comes from. Neither is a browser.

## Measurements

On 2026-12-20, headless Chrome (`google-chrome --headless=new`) submitted a form to its own page on a
local test server. Under `Referrer-Policy: no-referrer` it sent `Origin: null` and
`Sec-Fetch-Site: same-origin`. Under `same-origin` it sent `Origin: http://127.0.0.1:18777`, the page's
origin. With the old header, `make test-db` failed `TestChatTurn`, `TestConfirmationPage` and
`TestSourceTextFollowsTheViewersRole` with 403, and `TestPageHeaders`. With the new one, all passed.
With Go 1.27.5, the gateway image with this change builds to
`sha256:16b1def4c68a427cc9b8e11cf46751b9d27d232d471099b14afb6a1dd83444d7`, twice to the same digest,
which the pins name in place of ADR 0033's gateway digest.

On the same day, `make rebuild` of `0e18ec4` deployed this gateway (R8 in the evidence index). Its
`make test-gateway` passed, with the new check that the deployed gateway refuses a form with
`Origin: null`, 403, and with every genuine form, now sent with the page's origin, accepted. Then, in
Chrome, through the tunnel, a technician, an engineer and a user in no team signed in and asked
questions, and the technician proposed and confirmed a ticket, which was filed; before this change,
the first question was refused. The audit chain was unbroken afterwards, 51 rows.
