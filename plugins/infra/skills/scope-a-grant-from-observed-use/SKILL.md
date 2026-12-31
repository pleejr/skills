---
name: scope-a-grant-from-observed-use
description: This skill should be used when designing or narrowing a permission grant — an IAM role or policy, an Identity Center permission set, a GitHub App's repositories and permissions, a service account, a deploy key — by working from what the principal is observed to DO, not from what it holds or what was requested. Produces a proposed grant, the evidence behind each permission, and a list of what the evidence could not show. Triggers: "scope this role", "what permissions does this actually need", "least privilege for this service", "narrow this policy", "right-size this access", "can we shave this down", "which repos does this app need", "design a permission set", "is PowerUser too much here", "tighten this grant", "what can we safely remove". Distinct from `diagnose-denial` (a request was REFUSED; that debugs an access path that exists, this designs one), from `handle-a-found-credential` (what an exposed credential reaches), and from `scrutinize` (critiques an artifact, never derives a grant). NOT for troubleshooting a live refusal, and NOT for approving a Terraform plan that applies a grant (`read-the-plan-before-the-apply`).
version: 2.0.0
summary: Design a least-privilege grant from what a principal is seen to do, not from what it holds or what was requested, and name what the evidence could not show.
---

# Scope a grant from observed use

Start from what the principal did, not from what it holds. Trimming `PowerUserAccess` to "PowerUser without the scary parts" keeps the shape of a grant nobody measured. Working from use gives a grant that can be named by its job, such as "operate production".

Removing what was never used is safe only where use would have shown. Every source has blind spots, and once the results are in, a blind spot looks exactly like disuse.

## 1. Name the blind spots first

Before reading any results, write down what this source cannot record. The list ships with the proposal.

- **Permissions that are checks and not calls.** Nobody ever calls `iam:PassRole`; it is checked when another service is handed a role. No events for it is normal, even for a principal that launches instances with roles all day.
- **Calls left out of the log.** CloudTrail records data events, such as reading an object or sending an email through SES, only on a trail set up for them, and never in its event history. Mail sent through the SES SMTP interface is not recorded at all.
- **Values that cannot be read back.** If a secret holds the address a build pulls from, report the resource as unknown. Do not guess it from the name.
- **Results that stop early.** A query limited to N events may cover two days in a busy region and the whole period in a quiet one, with nothing to say so. Check the oldest event returned.

## 2. Collect the use

| Principal | Evidence |
|---|---|
| Cloud role or user | the audit log for that principal, over a full work cycle, month-end jobs included |
| Build or CI identity | the code that reaches the resource: clone scripts, submodules, dependency files, signing config. Stronger than a log, because it states intent |
| Person | the audit log, and what they say they cannot do |

Record a finding for each permission, not a total. "This person's whole use of production was `ModifySecurityGroupRules`, five times" changes a design; "six people used production" does not.

## 3. Check the request against the evidence

- **It may name the wrong resource.** One request for an iOS build named the Android repository, while the script cloned the iOS one. Follow the evidence, and say so.
- **It may leave something out.** This is the worse case, because the grant looks complete and the job still fails.

## 4. Find what the grant can never cover

Some of what the principal reaches may sit in another organization, account, or identity system. An app installed in one organization cannot serve a dependency from another, whatever its permissions.

**Report these first.** They decide whether an old credential can be retired. Found late, they mean that a finished migration still depends on a key everyone thought was dead.

## 5. Read existing policies in full

- **A `Condition` can narrow `Resource: "*"`.** Reading only the actions and resources reports a wildcard that is not there.
- **An inline policy can undo a managed policy's exclusions.** `PowerUserAccess` excludes most of `iam:*`, so an inline `Allow iam:*` beside it makes the name meaningless.

## 6. Prefer a maintained policy

A hand-written list of actions fits one day's needs and goes stale. One read-only list without `logs:GetLogRecord` let people run a log query and not open a result. Use the provider's own policy where one fits, and write a list only where none does.

## 7. Check for names used in another system

**Before proposing a rename or a recreate, ask what derives an identity from the current name.** Renaming an Identity Center permission set recreates it, and the role behind it, under a new name. A database that names its users after that role then loses every grant made to the old one, and no plan mentions it.

## 8. Test the grant

Use the credential and see what it reaches: create the token and list the repositories, or assume the role and make the call. A settings page shows what was asked for, not what is in effect. **Test only with calls that change nothing,** or with ones the user has agreed to.

A policy simulator is weaker evidence. `simulate-principal-policy` with a specific resource returns `implicitDeny` for actions that do not support resource-level permissions, even when the policy allows them on `*`. These false denials hide the real gaps, so run it again against `*` and compare.

## 9. Report

- **The proposed grant,** with the observed use behind each permission.
- **What was removed,** and whether the reason is evidence of disuse or only a lack of evidence.
- **The blind spots** from section 1, by name.
- **What was tested, and how:** used, simulated, or not tested.
- **What lies outside the grant's reach,** and which existing credential must therefore stay.

State an unknown as unknown.
