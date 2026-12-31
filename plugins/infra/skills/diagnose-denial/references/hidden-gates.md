# Gates that hide

Each entry is a reason a gate went unchecked, with how to check it. All of them have caused a real wrong diagnosis.

## Any system

**The grant exists and names nobody.** A roster typed from a guessed email format holds `jsmith@` for someone whose identity is `john.smith@`. A missing grant fails loudly, because the person complains. A grant to nobody fails silently, and it also inflates the roster, so "who can reach production" reads as seven people when it is five. Copy identifiers from the identity provider. Treat the inventory of enrolled devices, not the ACL, as evidence of who really has the path.

**A comment claims confirmation.** One file marked three identities as unverified, and another comment in the same file called one of them "(SSO confirmed)". The claim was false, and it probably helped the bad entry survive an audit that had already found it. When a file contradicts itself about access, trust neither statement and check the source.

**The test traffic used another grant.** A connector fleet was recorded as live and validated for weeks. Every tester also belonged to a group with a broader route, and that route carried the traffic; the connector's own grant had never carried any. When something is reported as validated, ask which grant the traffic used. If the tester holds a broader one, the narrow one is untested.

## Tailscale

**Tagging a node drops its grants.** A node's identity is its owner or its tags, never both. Advertising a tag registers it again as a tagged device, and every grant it held through a group or `autogroup:member` is gone. Nothing fails at apply time, and the node stays up. Treat tagging as an access change: list what the node reached as a user, and grant each to the tag in the same change.

**`autogroup:internet` excludes private (RFC 1918) addresses.** Where split-horizon DNS returns private addresses, an app-connector grant to this group authorizes nothing the clients can use. The routes show `enabled`, the client installs none, and every connection times out. Check that the group contains the addresses the resolver returns.

**A shared subnet router cannot limit one person.** Grants add up, and the destination sees the router's address instead of the user's, so a security group cannot tell people apart. Either the service does its own authentication, or the host gets its own tailnet identity.

## macOS

**Remote Login's list is read before the key.** With access set to "only these users", `com.apple.access_ssh` refuses an account without reading its key. Read the group with `dscl . -read /Groups/com.apple.access_ssh`, and look at both `GroupMembership` and `NestedGroups`. They are separate lines, and a search for only one can report an empty group that is not empty.
