---
id: PR-7
title: Migrate to verifyToken
status: open
author: sam
source: feature/GENBEYA-17-verify
target: main
reviewers: [alex, frank]
labels: [auth]
---

Migrate to `verifyToken()`. Implements [[GENBEYA-17]].

- [ ] Update the changelog

## Review

### Use the new verifier consistently

**Alex — 2026-10-23 12:40+02:00:** Several callers need it;
avoid a sync wrapper.

#### [[src/auth/login.ts#L42-L48@aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa]]

```diff
- const user = validateToken(token);
+ const user = await verifyToken(token);
```

**Alex — 2026-10-23 12:41+02:00:** This caller can await directly.

**Sam — 2026-10-24 09:20+02:00:** Done.

- [x] Replace the deprecated call

#### [[src/auth/session.ts#L81-L89@aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|the session]]

**Alex — 2026-10-23 12:44+02:00:** Keep expired and invalid tokens apart.

- [ ] Preserve expired-versus-invalid handling

### Naming

**Outcome:** Keep `verifyToken`.

**Frank – 2026-10-24 10:00:00Z — approved `bbbbbbb`:** Fine by me.

## Discussion

**Sam — 2026-10-23 09:10+02:00 — requested review:** Ready.

**Alex — 2026-10-23 12:45+02:00 — requested changes at `aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa`:** See the verifier topic.

**Frank - 2026-10-24T11:00+0200 — approved bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb:** Looks good.
Second line of the same reply.

**Alex — 2026-10-25 08:00+02:00 — withdrew approval:** Not yet.
