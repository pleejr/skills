---
name: diagnose-denial
description: This skill should be used when access is refused and nobody yet knows which layer refused it — permission denied, a 403, a grant that was added and changed nothing, a path that works for one person and not another, or a login that succeeds and then times out — and when the question is who can really reach a system. Lists every gate between the person and the thing (identity, group or tag, network rule, service allowlist, host config, resource policy, in-service credential), tests them in order against a working control, and reports which gate refused and which were never checked. Triggers: "why can't they connect", "permission denied but the key is right", "I granted access and it still doesn't work", "403 after I added them to the group", "it works for me but not for them", "it authenticates and then times out", "who can actually reach this database", "access denied troubleshooting", "they say they still can't get in". Distinct from `audit-the-instrument` (doubts a measurement; here the refusal is real) and from `scope-a-grant-from-observed-use` (designs a grant). NOT for whether a packet arrives at all, a service that is down, or GitHub failing with 5xx errors — use `watch-github-status` for that.
version: 2.0.0
summary: Find which layer refused access — list every gate from identity to in-service credential, test them in order against a working control, and report the gate that refused along with the gates nobody checked.
---

# Find the gate that refused

A request passes several gates, and the first one to refuse ends it. The error describes the symptom and not the gate. `Permission denied (publickey)` can mean a wrong key, an unknown user, or an account the service excluded before reading any key. A 403 can come from the edge, the service, or a resource policy.

People therefore check the gate they know, find it correct, and look elsewhere, while the refusal sits one layer up. **List every gate first, then test them.** Skipping the list produces a confident wrong answer that someone acts on.

## 1. List the gates

Before running a command, write out every gate between the person and the thing, in the order the system evaluates them. The written list is what makes an unchecked gate visible.

| # | Gate | Examples |
|---|---|---|
| 1 | Identity exists, spelled correctly | the identity provider's user; the VPN or tailnet user list |
| 2 | Group or tag membership | an identity provider group; an ACL group such as `group:<env>-db-access` |
| 3 | Network rule | a Tailscale grant (`src`, `dst`, ports); a security group; a subnet route |
| 4 | Service allowlist | macOS `com.apple.access_ssh`; `AllowUsers` and `AllowGroups`; an application's own list |
| 5 | Host or daemon config | `sshd_config` drop-ins, `PasswordAuthentication`, `pf` anchors, the bind address |
| 6 | Resource policy | an IAM permission set, a bucket policy, a KMS key policy, a grant's `via` destination |
| 7 | In-service credential | a database user and password; an application account |

- **One request is often several grants.** "Read and write on the `<env>` database" needs a control-plane permission, a network path, and a SQL credential. The credential lives in no repository, so no pull request can finish the job, and it is the part people miss.
- **Systems that do not check each other drift apart.** An identity provider group and a network ACL group can disagree with no error, so an audit of one passes while the other is wrong.

## 2. Test them, cheapest first

- **Get one success before believing a failure.** Try a second person, a second port on the same host, or the same person against another host. A check that has never succeeded cannot tell "refused" from "my check is broken".
- **Look for a protocol reply, not an open port.** A TCP connection proves only that something is listening, and a proxy will complete it for a dead backend.
- **Raise the log level before reading the logs.** macOS `sshd` records no authentication events at its default level, so an empty log there proves nothing.
- **Compare key fingerprints, not comments.** An `authorized_keys` comment is free text. Use `ssh-keygen -l -f <file>`.
- **Doubt an empty result.** Anchor the search pattern, confirm it is the right index, and run `audit-the-instrument` before reading "nothing found" as "not there".

## 3. Look for gates that hide

Go through this list whenever every visible gate looks correct. Read `references/hidden-gates.md` for the detail behind an item that fits, and always for Tailscale or macOS.

- **The grant names nobody.** An identifier typed from a guessed email format matches no real person.
- **A comment says "confirmed".** That is not evidence. Check the identity provider.
- **The test used a different grant.** A tester who also holds a broader grant has not tested the narrow one. Ask which grant carried the traffic.
- **An identity change dropped grants.** Tagging a Tailscale node removes everything it reached as a user.
- **A named group of addresses is narrower than it sounds.** `autogroup:internet` excludes private addresses.
- **The tier cannot tell people apart.** Behind a shared subnet router, the destination sees only the router.
- **An allowlist is read before the credential.** On macOS, Remote Login can refuse an account before looking at its key.
- **A role was taken for a permission.** Being accountable for a system does not mean holding the permission this task needs. Name the permission, then check who is known to hold it.

## 4. Report the whole list

- **Name the gate that refused, and the evidence.**
- **Name every gate not checked.** A report with only the cause reads as if the rest passed.
- **Keep observed apart from assumed.** Assumptions turn into facts when they are repeated.
- **Say what is still missing.** "Access granted" must not read as "they can connect" while a credential still has to be handed over.
- **Say when a grant was applied but not confirmed live.** An apply is not a verification; `verify-the-change-is-in-effect` covers that read.

## When this is the wrong skill

- **Nothing answers at all:** check routing, the VPN or connector, and the firewall first.
- **The service is down:** confirm it is running before listing gates. A refused connection with nothing listening is not a denial.
- **A new grant is being designed:** use `scope-a-grant-from-observed-use`.
