# Checks that run in a Claude Code cloud session

Issue: wcjordan/gcp-setup#53. Research: `docs/research/gcp-setup-set_up_checks_that_run_in_a_claude_code_cloud_session-53/cloud-session-checks.md`

## Overview

Add a `make test` that checks Terraform formatting and validates the configuration in a scratch copy,
with no credentials. Write down the setup it needs in a cloud session.

Decisions:

- **`make test` installs its own pinned Terraform** if that version isn't already on `PATH`. It then works
  in cloud sessions, on the Jenkins worker that implements this epic, and on a laptop. The environment's
  setup script runs the same install in advance so that it's cached.
- **Providers come from `registry.terraform.io`**, which the owner allows in the environment, as the issue
  asks. Without that, `make test` must fail in a cloud session, not skip validation.
- **Formatting is fixed first.** `terraform fmt -check` fails on `main` today in four files.
- **No credentials, no plan.** The real plan still runs in Terraform Cloud.

Three things need the owner and can't be done by a worker: see "Owner steps" at the end.

## Stage 1: Install pinned Terraform and check formatting

### Description
Add `scripts/install-terraform.sh`, a `Makefile`, and the formatting fixes.

`scripts/install-terraform.sh`:
- Sets the version in one place: `1.17.3`.
- If `terraform` on `PATH` is that version, prints its path and exits. Otherwise uses
  `${XDG_CACHE_HOME:-$HOME/.cache}/gcp-setup/terraform-<version>/terraform`, downloading it if missing.
- Downloads the zip and `SHA256SUMS` from `https://releases.hashicorp.com/terraform/<version>/` and
  checks the zip's SHA-256 before extracting. Extracts to a temporary directory and moves the binary into
  place, so an interrupted download never leaves a broken install.
- Supports Linux and macOS on amd64 and arm64. Needs no root. Uses `python3` to extract when `unzip` is
  missing, as on the Jenkins worker. Handles macOS having `shasum` and not `sha256sum`.
- Prints only the binary's path to stdout; messages go to stderr.

`Makefile`:
- `make fmt` runs `terraform fmt -recursive terraform`.
- `make fmt-check` runs `terraform fmt -check -diff -recursive terraform`.
- `make test` runs `fmt-check` in this stage.
- A failed install must fail the target.

Run `make fmt` and commit the result. Don't hand-edit any `.tf` file. Expect changes only in
`config_connector.tf`, `gcp_other.tf`, `gke_cluster.tf` and `jenkins.tf`.

### Acceptance Criteria
- `make test` passes on a machine without Terraform, as a non-root user, and without `unzip`
- A second run downloads nothing
- `make test` exits non-zero if a `.tf` file is misformatted, and if the checksum doesn't match
- The `.tf` changes are only what `terraform fmt` produces, and heredoc bodies are unchanged

## Stage 2: Validate the configuration in a scratch copy

### Description
Add `scripts/validate-terraform.sh` and a `make validate` target, and make `make test` run `fmt-check`
and then `validate`.

The script:
- Creates a directory with `mktemp -d` and removes it on exit, including on failure.
- Copies `terraform/*.tf` and `terraform/charts` into it, as `CLAUDE.md` describes. Not the whole
  directory: a local `.terraform/`, state file or `terraform.tfvars` must not be copied.
- From inside the copy, runs `terraform init -backend=false -input=false` and then `terraform validate`,
  using the binary from `scripts/install-terraform.sh`, with `CHECKPOINT_DISABLE=1`.
- If `init` fails, keeps Terraform's output, adds a line saying that `registry.terraform.io` must be
  reachable and where the setup is documented, and exits non-zero.

The deprecation warning for `remove_default_node_pool` is expected. Leave it alone; fixing it changes the cluster.

If `init` can't reach the registry where this stage is implemented, don't skip or weaken the check.
Stop and ask for input.

### Acceptance Criteria
- `make test` runs both checks and passes with no Google Cloud, Terraform Cloud or cluster credentials
- A misspelled argument in a `.tf` file makes `make test` fail (try it, then revert)
- `git status --porcelain --ignored` shows nothing new after `make test`, whether it passes or fails
- An unreachable registry makes `make test` fail with the added message

## Stage 3: Document the setup

### Description
Add `docs/cloud-session-tests.md` covering:
- What `make test` checks, and what it doesn't: provider settings that depend on computed values,
  anything in a real plan, the Jenkins pipeline and Groovy code, `Dockerfile.helm`, and the contents of Helm values.
- Tools: what is pre-installed and what `make test` installs.
- Network hosts, from the research notes. Only `registry.terraform.io` needs adding to the defaults.
- A setup script for the environment that installs the same Terraform version to `/usr/local/bin`,
  with a checksum check. It must be self-contained. Say to update it when the pinned version changes, and that
  an old version is harmless because `make test` then installs the right one.
- No credentials belong in the environment.
- Time: measure `make test` with and without Terraform cached, and say where it was measured.
  Mark cloud session times as still to be measured, if so.
- The owner steps below, including the check in a second, new session.

Update `CLAUDE.md`:
- "Validate locally": use `make test` in place of the manual scratch-copy commands. Keep the
  paragraph on provider-config checks.
- "Where versions are pinned": add a row for the Terraform CLI in `scripts/install-terraform.sh`.
- "Workflow" and the introduction: changes go through a pull request to `main`. Terraform Cloud reports
  its plan on the PR, to be reviewed before merging. Revert a bad bump through a PR too.

Link the new doc from `README.md`.

### Acceptance Criteria
- The doc lists tools, network hosts, setup script, time and limits
- The documented setup script has been run on Linux and installs the pinned version
- `CLAUDE.md` no longer says to push straight to `main`
- `make test` passes

## Owner steps

Not stages: a worker can't change cloud environments, and shouldn't change repository rules.

1. **Cloud environment, before the check in step 2.** In the environment this repo's worker will use, allow
   `registry.terraform.io` while keeping the default hosts, and add the setup script from
   `docs/cloud-session-tests.md`. Add no credentials.
2. **Second session, before merging the epic PR**, because the issue closes after the merge. Start a new cloud
   session in that environment with only `gcp-setup` selected. Ask it to check out the feature branch, run
   `make test` with no other setup, and comment on #53 with the result, the time, and anything that can't run.
3. **Protect `main`.** Edit the existing ruleset `main` (id 16501987) and turn on "Require a pull request before
   merging" with 0 required approvals, because you can't approve your own PRs. Direct pushes to `main` stop
   working for everyone: the ruleset has no bypass list. If you decide against it, say why on #53.

On the epic PR, check that the Terraform Cloud plan shows no changes caused by the formatting.
