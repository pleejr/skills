# Find floating pins, and see what they resolve to

## Registry sources with a version range

Provider and tool constraints are not module pins, so `versions.tf` is left out.

```bash
git -C "${d:?path to a clone}" grep -n -A3 -E 'source *= *"([^"/]+/)?[^"/:]+/[^"/]+/[^"/]+(//[^"]*)?"' origin/main -- '*.tf' '*.tofu' ':!*versions.tf' | grep -E 'version *= *"[^"]*[~<>!]'
```

## Address sources that name no version

A commit-hash ref also appears here, and is an exact pin.

```bash
git -C "${d:?path to a clone}" grep -n -E 'source *= *"((git|s3|https?)[:@]|github\.com/)' origin/main -- '*.tf' '*.tofu' | grep -vE 'v?[0-9]+\.[0-9]+\.[0-9]+'
```

## What these miss

Both results are a minimum. They miss:

- a registry source with no `version` line, which floats across major versions
- a `version` line above its `source`
- other hosts and address schemes
- a floating source with something like a version number elsewhere on its line, in a path or a comment

The first command still lists provider constraints kept outside `versions.tf`.

In CI, the same thing is an action or workflow used at `@main`, or a tool that installs `latest`.

## What a range resolves to

For a registry source, fetch it and look. One `module` block per constraint shape answers for every consumer.

```bash
p=$(mktemp -d) && cd "$p" && cat > main.tf <<'TF'
module "probe" {
  source  = "<registry-host>/<org>/<module>/<provider>"
  version = ">= 4.8.1, < 5.0.0"     # the constraint under test, copied exactly
}
TF
tofu get                             # or: terraform get
grep -r '<the attribute that changed>' .terraform/modules/probe/
```

`get` only downloads modules, with no providers and no backend, so it works even when required variables are missing. Read the downloaded files themselves, because `modules.json` is not written when the command reports an error.
