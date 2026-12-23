---
name: codacy-cloud-cli
description: Uses the Codacy Cloud CLI to query repositories, issues, security findings, pull requests, tools, and patterns on Codacy Cloud. Use whenever the user mentions Codacy, asks about code quality metrics, wants to check issues or findings in a repo, inspect a pull request analysis, browse security vulnerabilities, enable or disable tools, search patterns, view, create or edit coding standards, ignore files or folders with ignore rules, browse a repository's files, manage container image SBOMs, trigger a reanalysis, or interact with any remote Codacy data — even if they don't say "Codacy CLI" explicitly.
license: MIT
metadata:
  author: Codacy
  version: 1.10.0
---

# Codacy Cloud CLI

> **Glossary:** See [glossary.md](../../references/glossary.md) for shared definitions of Codacy concepts (issues, findings, severity, coverage, tools, patterns, etc.).

The Codacy Cloud CLI (`codacy`) is the command-line interface for Codacy Cloud. Use it whenever the user wants to interact with remote Codacy data. This is a different tool from the Codacy Analysis CLI (`codacy-analysis`), which runs static analysis locally.

## Setup

```bash
# Install (needs Node.js ^22.23.4, ^24.22.1 or >=26.12.1)
npm install -g @codacy/codacy-cloud-cli

# Authenticate — 3 options:
# 1. Set the `CODACY_API_TOKEN` environment variable
export CODACY_API_TOKEN=<token>
# 2. Use the `codacy login` command (interactive login)
codacy login
# 3. Use the `codacy login` command (with token input)
codacy login --token <token>
# Obtain tokens: Codacy > My Account > Access Management > Account API Tokens (https://app.codacy.com/account/access-management)

# Verify
codacy info
```

**Repository (project) token:** scoped to one repository, the right choice for CI. Pass it with `--repository-token <token>` or `CODACY_PROJECT_TOKEN` (Codacy > Repository > Settings > Integrations > Project API token). It works only for `tools`, `tool`, `patterns`, `pattern`, `ignore-rules`, `ignore-rule`, `issues` (including `--overview`), `repository` (without the pull request section) and `repository --reanalyze`; the other commands say they need an account token. Precedence: `--repository-token`, then `CODACY_PROJECT_TOKEN`, then `CODACY_API_TOKEN`, then stored credentials, so unset `CODACY_PROJECT_TOKEN` to use an account token. `codacy login` stores account tokens only.

**Proxy:** the CLI honors `HTTPS_PROXY`/`HTTP_PROXY`, `NO_PROXY` and `SSL_CERT_FILE`/`NODE_EXTRA_CA_CERTS` (a PEM CA bundle for an SSL-inspection proxy).

**Shared session:** The Cloud CLI and the Analysis CLI (`codacy-analysis`) share the same credentials at `~/.codacy/credentials`. Logging in or out with either CLI applies to both — there is no need to authenticate separately.

## Getting help

The CLI is the authoritative source of truth. Always use `--help` to discover available commands, options, and current behavior:

```bash
codacy --help
codacy <command> --help
# e.g. codacy issues --help
```

Use `--output json` on any command for machine-readable output.

## Provider values

See the [Provider section in the glossary](../../references/glossary.md#provider) for the full table of CLI values (`gh`, `gl`, `bb`).

## Auto-detection of repository parameters

The CLI auto-detects the `provider`, `organization`, and `repository` from the git remote origin URL when run inside a repository. This means most commands work without specifying these parameters explicitly:

```bash
# Auto-detected (run inside the repo)
codacy issues
codacy repository
codacy pull-request 42

# Equivalent explicit form
codacy issues gh my-org my-repo
codacy repository gh my-org my-repo
codacy pull-request gh my-org my-repo 42
```

Auto-detection supports GitHub, GitLab, and Bitbucket remote URLs. If the remote cannot be parsed (e.g., non-standard hosting), pass the parameters explicitly. All examples in this document use the explicit form for clarity, but the short form is preferred when running inside a repo.

## How Codacy data works

- **Data reflects the HEAD commit** — issue lists, coverage, and security findings always show the state of the latest analyzed commit on the branch or pull request. There is no per-file or per-line historical view.
- **Configuration changes are not instant** — enabling/disabling tools or patterns, changing parameters, and ignoring issues only take effect after the next analysis. That means either triggering a reanalysis via `--reanalyze` or waiting for the next commit to be pushed.
- **Organization standards are enforced and cannot be overridden at repository level** — if a pattern is enforced by a Coding Standard at the organization level, its enabled/disabled state and parameters cannot be changed per-repository. To change it, update the coding standard itself (see [Coding standards](#coding-standards-cli--1190)), which affects every repository linked to it.

### Reanalysis

Use `--reanalyze-and-wait` (`-w`) on the `repository` or `pull-request` commands to trigger reanalysis and block until it completes. The CLI captures a baseline, triggers reanalysis, polls every 10 seconds (up to 20 minutes), and reports issue deltas by pattern, severity, and category with timing information. Supports `--output json` for machine-readable delta reports.

```bash
# Trigger reanalysis and wait for results (preferred)
codacy repository gh my-org my-repo --reanalyze-and-wait
codacy repository gh my-org my-repo -w -o json    # JSON delta report

# Fire-and-forget reanalysis (no waiting)
codacy repository gh my-org my-repo --reanalyze
```

When using `--reanalyze` without `--and-wait`, check progress manually by re-running the command without `--reanalyze`:
- **Table output:** look at the "Analysis" field — `"Reanalysis in progress..."` means it is still running; `"Finished X ago"` means it is done
- **JSON output:** compare the `startedAnalysis` and `endedAnalysis` timestamps — complete when `startedAnalysis` > trigger time AND `endedAnalysis` > `startedAnalysis`

## Command reference

### Account & repositories

```bash
# Authenticated user and organizations
codacy info

# List repositories in an organization
codacy repositories <provider> <org>
codacy repositories gh my-org --search my-repo

# Repository dashboard (metrics, PRs, issues overview)
codacy repository gh my-org my-repo
codacy repository gh my-org my-repo --add       # add to Codacy
codacy repository gh my-org my-repo --remove    # remove from Codacy
codacy repository gh my-org my-repo --follow    # follow repository
codacy repository gh my-org my-repo --unfollow  # unfollow repository
codacy repository gh my-org my-repo --reanalyze            # trigger reanalysis (fire-and-forget)
codacy repository gh my-org my-repo --reanalyze-and-wait   # trigger and wait for completion with delta report
codacy repository gh my-org my-repo --link-standard <id>   # link a coding standard
codacy repository gh my-org my-repo --unlink-standard <id> # unlink a coding standard
```

### Issues (code quality)

```bash
# List issues with optional filters
codacy issues gh my-org my-repo
codacy issues gh my-org my-repo --branch main --severities Critical,High
codacy issues gh my-org my-repo --categories Security
codacy issues gh my-org my-repo --tools eslint,semgrep        # filter by detecting tool
codacy issues gh my-org my-repo --limit 500                    # fetch up to N results (default 100, max 1000)

# Overview: totals grouped by category/severity/language
codacy issues gh my-org my-repo --overview                     # short flag: -O
codacy issues gh my-org my-repo -O -o json                     # JSON — includes per-pattern issue counts and false positive counts
```

The `--overview` output includes:
- **False positive counts** per pattern — labeled as "Not a False Positive" / "Potential False Positive"
- **Suggested actions to reduce noise** — identifies patterns accounting for 10%+ of all issues or 3x the average per-pattern count, and generates ready-to-run `codacy pattern` disable commands for each. If a pattern is enforced by a coding standard or uses a config file, the suggestion adapts accordingly (e.g., suggests editing the coding standard or the config file instead)

```bash
# Full details for a single issue
codacy issue gh my-org my-repo <issueId>

# Ignore / unignore an issue
codacy issue gh my-org my-repo <issueId> --ignore
codacy issue gh my-org my-repo <issueId> --ignore --ignore-reason FalsePositive --ignore-comment "Not applicable here"
codacy issue gh my-org my-repo <issueId> --unignore

# Bulk-ignore all issues matching filters (asks for confirmation; -y skips it)
codacy issues gh my-org my-repo --severities Minor --categories CodeStyle --ignore

# Issues already ignored, and potential false positives
codacy issues gh my-org my-repo --ignored
codacy issues gh my-org my-repo --false-positives
```

Filters: `--branch`, `--patterns`, `--severities` (Critical,High,Medium,Minor), `--categories`, `--languages`, `--tools`, `--tags`, `--authors`

Ignore reasons: `AcceptedUse` (default) | `FalsePositive` | `NotExploitable` | `TestCode` | `ExternalCode`

**Affected functions:** for SCA issues linked to an advisory (CVE or GHSA) with known affected functions, `issues`/`issue` show them alongside the regular output — a compact `Vulnerable functions: fn1, fn2 (+N more)` line on list/card views, and a full `Vulnerable Functions (<advisoryId>)` block with published date on `codacy issue` detail views. Always included in `--output json` when present. Use this to tell a user exactly which functions a vulnerability affects, so they (or their coding agent) can check whether their code actually calls them before deciding to upgrade the dependency or ignore the finding as `NotExploitable`.

### Security findings

```bash
# List findings
codacy findings gh my-org my-repo
codacy findings gh my-org                       # org-wide
codacy findings gh my-org my-repo --severities Critical,High
codacy findings gh my-org my-repo --statuses Overdue,DueSoon
codacy findings gh my-org my-repo --limit 500   # fetch up to N results (default 100, max 1000)
codacy findings gh my-org --scan-types ContainerSCA            # container image findings only
codacy findings gh my-org --image nginx --image-tag 1.25.3     # one image (and tag)

# Full details for a single finding (includes CVE data and, for SCA findings, affected functions)
codacy finding gh my-org my-repo <findingId>

# Ignore / unignore a finding
codacy finding gh my-org my-repo <findingId> --ignore
codacy finding gh my-org my-repo <findingId> --ignore --ignore-reason FalsePositive --ignore-comment "Verified safe"
codacy finding gh my-org my-repo <findingId> --unignore
```

Filters: `--search`, `--severities` (Critical,High,Medium,Low), `--statuses` (Overdue,OnTrack,DueSoon,ClosedOnTime,ClosedLate,Ignored), `--categories`, `--scan-types` (including `ContainerSCA`), `--image`, `--image-tag`, `--dast-targets`

Ignore reasons: `AcceptedUse` (default) | `FalsePositive` | `NotExploitable` | `TestCode` | `ExternalCode`

Same affected-functions behavior as `issues`/`issue` above applies to `findings`/`finding` (compact line on the list, full block on the detail view).

### Pull requests

```bash
# List pull requests
codacy pull-requests gh my-org my-repo                      # short: codacy prs
codacy pull-requests gh my-org my-repo --state closed --base main --search "fix flaky"

# PR summary (status, issues, coverage, changed files)
codacy pull-request gh my-org my-repo <prNumber>

# Annotated git diff with coverage and inline issues
codacy pull-request gh my-org my-repo <prNumber> --diff

# Full details for a specific issue within the PR
codacy pull-request gh my-org my-repo <prNumber> --issue <issueId>

# Ignore a specific issue in the PR
codacy pull-request gh my-org my-repo <prNumber> --ignore-issue <issueId>
codacy pull-request gh my-org my-repo <prNumber> --ignore-issue <issueId> --ignore-reason FalsePositive
codacy pull-request gh my-org my-repo <prNumber> --unignore-issue <issueId>

# Ignore all potential false positive issues in the PR at once
codacy pull-request gh my-org my-repo <prNumber> --ignore-all-false-positives

# Trigger reanalysis of PR HEAD commit
codacy pull-request gh my-org my-repo <prNumber> --reanalyze
codacy pull-request gh my-org my-repo <prNumber> --reanalyze-and-wait   # trigger and wait for completion
```

### Tools & patterns

```bash
# List all tools (enabled/disabled)
codacy tools gh my-org my-repo

# Enable or disable a tool
codacy tool gh my-org my-repo eslint --enable
codacy tool gh my-org my-repo eslint --disable
codacy tool gh my-org my-repo eslint --configuration-file true

# List patterns for a tool
codacy patterns gh my-org my-repo eslint
codacy patterns gh my-org my-repo eslint --enabled --categories Security
codacy patterns gh my-org my-repo pylint --search W0123
codacy patterns gh my-org my-repo eslint --matches-stack       # only patterns matching the repository's detected stack (false: only those that don't)

# Full details for a specific pattern (description, parameters, severity, category)
codacy pattern gh my-org my-repo eslint no-unused-vars

# Enable, disable, or configure a pattern
codacy pattern gh my-org my-repo eslint no-unused-vars --enable
codacy pattern gh my-org my-repo eslint no-unused-vars --disable
codacy pattern gh my-org my-repo eslint max-len --parameter max=120

# Enable or disable all patterns matching specific filters
codacy patterns gh my-org my-repo eslint --categories Security --severities Critical,High --enable-all
codacy patterns gh my-org my-repo pylint --categories CodeStyle --severities Minor --disable-all
```

**Configuration file and coding standard awareness:**
- When a tool uses a local configuration file (`--configuration-file true`), `codacy patterns` skips fetching managed patterns (they don't apply)
- When a tool or pattern is enforced by a coding standard, `--enable`/`--disable` will refuse the operation with a message indicating which standard enforces it. Edit the coding standard instead (`codacy standard`, see [Coding standards](#coding-standards-cli--1190)), which affects every repository linked to it, or unlink the standard from the repository first (`codacy repository ... --unlink-standard <id>`)

Pattern search tip: Codacy pattern IDs combine tool prefix and original ID. Use `--search` with the original ID to find them:
```bash
codacy patterns gh my-org my-repo semgrep --search HttpGetHTTPRequest
codacy patterns gh my-org my-repo pylint --search W0123
```

### Coding standards (CLI ≥ 1.19.0)

A coding standard sets the languages, tools and patterns for every repository linked to it (see [Coding Standard](../../references/glossary.md#coding-standard)). `<standard>` is a name or an ID. These commands need an account token.

```bash
# List them, or show one: languages, repositories and enabled tools (short: stds, std)
codacy standards gh my-org
codacy standards gh my-org --drafts                              # unpublished versions. They list repositories, but have no effect on them
codacy standard gh my-org "Backend"
codacy standard gh my-org "Backend" --tool bandit                # patterns that are on for one tool

# Edit tools, patterns, name and languages
codacy standard gh my-org "Backend" --disable-tools pylint --enable-patterns Bandit_B101 --dry-run
codacy standard gh my-org "Backend" --enable-patterns Lizard_nloc-medium --parameter threshold=80 --dry-run
codacy standard gh my-org "Backend" --rename "Services" --languages Python,Go --dry-run

# Link repositories, and set as default for repositories added from now on
codacy standard gh my-org "Backend" --link-repos api,billing --unlink-repos web --set-default --dry-run

# Create from Codacy's defaults, from a repository's settings, or as a copy
codacy standard gh my-org --create "Python baseline" --languages Python --link-repos api --dry-run
codacy standard gh my-org --create "Services" --from-repository api --dry-run
codacy standard gh my-org --create "Backend strict" --from-standard "Backend" --dry-run

# Delete a coding standard and the drafts made from it, or only one draft by its ID
codacy standard gh my-org "Backend" --delete --dry-run
codacy standard gh my-org <draftId> --delete --dry-run
```

**Before creating, changing or deleting a coding standard:** one change can affect many repositories.
1. Run the command with `--dry-run` and show the user the result. An edit also says how many repositories it applies to.
2. Run it again with `-y` instead of `--dry-run` only after the user agrees to that result. If they already told you to go ahead without asking, still do the dry run first, and stop if it shows something they didn't mention.
3. Never use `--delete` unless the user asked to delete that coding standard. It can't be undone. To remove drafts, delete each draft by its ID, never the live coding standard. Codacy only matches drafts by name, so show the user what each one has first.

**What to expect:**
- **An edit gives the coding standard a new ID** and deletes its open drafts, also other people's. Afterwards use the name, or `newId` from `-o json`. Linking and the default setting keep the ID.
- **Any edit unlinks the repositories that have none of the coding standard's languages**, even if the languages don't change. The dry run lists them. Linking such a repository gives no warning, so compare the languages first.
- Edits can't be in the same command as `--link-repos`, `--unlink-repos`, `--set-default` or `--unset-default`. Run two commands.
- `--create` also takes `--link-repos` and `--set-default`. Make other changes afterwards, as an edit.
- `--languages` replaces the whole list. Adding a language turns on its default tools, and removing one can remove tools. The dry run lists both.
- `--parameter` needs exactly one pattern in `--enable-patterns`, and turns that pattern on if it was off. To only change a limit, first check with `--tool` that the pattern is on.
- A pattern can only change if its tool is on, so add `--enable-tools` if it's off.
- Tool names with spaces work in quotes (`"PHP Mess Detector"`) or, from CLI 1.19.1, with hyphens (`php-mess-detector`). On 1.19.0, use quotes.
- `--from-repository` refuses a repository that follows a coding standard. If it follows one, copy that with `--from-standard`. If it follows several, no single copy has the same settings, so ask the user which one to copy, or link the other repositories to the same ones.
- A repository can follow several coding standards, so a pattern that you turn off in one can still be on through another, with its own limit. `codacy pattern gh my-org my-repo <tool> <patternId>` shows the values a repository uses and which coding standard sets them. After an unlink, the repository uses its own settings for the tools that no other coding standard covers.
- To find pattern IDs, use `--tool` above, or `codacy patterns gh my-org my-repo <tool> --search <text>` on any repository.

### Files and folders

```bash
# Files and folders with grade, issues, complexity, duplication and coverage
codacy ls gh my-org my-repo --path src/website
codacy ls --sort issues --direction desc                 # worst first, in the current directory
codacy directories --path src --plus-children            # folders only, one more level down (short: dirs)

# One file: grade, metrics, issues, clones, and its source with coverage
codacy file gh my-org my-repo src/index.ts
codacy file src/index.ts --lines 40-120
codacy file src/index.ts --no-source --branch develop
```

### Ignore rules (CLI ≥ 1.18.0)

An ignore rule keeps a file, folder or glob out of the analysis, for every tool or only some (see [Ignore rule](../../references/glossary.md#ignore-rule)). Codacy's own default ignores (`node_modules`, `dist`, `*.min.js`, …) are listed with source `default` when they match files, and can't be deleted.

```bash
# List rules with tools, source, matched files, reason and who added them (short: igrs)
codacy ignore-rules gh my-org my-repo
codacy ignore-rules gh my-org my-repo --sources user,autoconfig --search docs/
codacy ignore-rules gh my-org my-repo --tools eslint -o json     # rules for every tool match too

# Add rules: for every tool, or only the --tools given
codacy ignore-rules gh my-org my-repo --add "docs/**" --add generated/schema.ts
codacy ignore-rules gh my-org my-repo --add "**/*.snap" --tools eslint,pmd --reason "Snapshots"
codacy ignore-rules gh my-org my-repo --add "docs/**" --dry-run

# Delete the stored rules that match the filters (asks for confirmation; -y skips it)
codacy ignore-rules gh my-org my-repo --sources autoconfig --delete --dry-run
codacy ignore-rules gh my-org my-repo --sources autoconfig --delete -y
codacy ignore-rules gh my-org my-repo --search vendor/ --tools pmd --delete   # remove pmd from those rules, deleting rules left with no tool

# One rule, by the ID column of ignore-rules (short: igr)
codacy ignore-rule gh my-org my-repo 4521
codacy ignore-rule gh my-org my-repo 4521 --tools eslint,pmd
codacy ignore-rule gh my-org my-repo 4521 --all-tools --reason "Generated code"
codacy ignore-rule gh my-org my-repo 4521 --delete -y
```

- `--sources`: `user`, `autoconfig` (added by auto-configuration) and `default`. `--source user|autoconfig` with `--add` sets who the new rules are recorded as added by (default `user`).
- `--type file|glob` with `--add`: a literal path with a `/` is a `file` rule by default, anything else a `glob`.
- `--tools` takes tool names or UUIDs. Like other configuration changes, rules apply from the next analysis.
- To turn a config file's `exclude` paths into rules in one go, use `tools --import` (below).

### Container images

```bash
# Images with SBOMs uploaded to an organization, with tag counts and usage against the limit (short: imgs)
codacy images gh my-org

# One image: its tags, one tag, upload an SBOM (SPDX or CycloneDX), or delete tags (short: img)
codacy image gh my-org my-service
codacy image gh my-org my-service --tag 1.2.3
codacy image gh my-org my-service --tag 1.2.3 --upload ./sbom.json --environment production --repository my-repo
codacy image gh my-org my-service --delete --keep-latest 10 --dry-run   # keep the 10 newest tags
```

Container findings for these images are in `codacy findings --scan-types ContainerSCA`.

### Importing configuration

```bash
# Import tool and pattern configuration from a local config file
codacy tools gh my-org my-repo --import                          # imports from .codacy/codacy.config.json (default path)
codacy tools gh my-org my-repo --import ./custom-config.json     # imports from a custom path
codacy tools gh my-org my-repo --import -y                       # skip confirmation prompt
codacy tools gh my-org my-repo --import --force -y               # unlink coding standard first, then import
codacy tools gh my-org my-repo --import --dry-run                # show what would change, change nothing
codacy tools gh my-org my-repo --import .codacy/auto.config.json --source autoconfig -y   # record ignore rules as added by auto-configuration
codacy tools gh my-org my-repo --import --dry-run --ignore-rules-report report.json   # also write the ignore-rule result as JSON
```

The `--import` flag reads a local `.codacy/codacy.config.json` (or a specified path) and applies the tool and pattern configuration to the Codacy Cloud repository. Use `-y` (`--skip-approval`) to skip the interactive confirmation. Use `--force` to unlink the repository from its Coding Standard before importing — this is required when org-level standards block pattern changes.

**Import behavior:**
- Preserves cloud-only tools during import — only tools supported locally are modified; cloud-only tools (e.g., SonarSharp, Codacy ScalaMeta Pro) keep their existing enabled/disabled state
- Handles config-file mode correctly — when a tool uses a local configuration file, the import skips resetting its managed patterns (they don't apply)
- Surfaces structured API error details on import failures, including which tools/patterns conflicted and why
- Adds the config's `exclude` paths (global and per tool) as Codacy ignore rules (CLI ≥ 1.17.0). `--source user|autoconfig` sets who the rules are recorded as added by (default `user`); `autoconfig` gives the reason "Auto-configuration". It never deletes a rule. A repository with a `.codacy.yaml` gets no rule. The command exits 0 even when rules fail. Under each count line it prints one indented line per rule, with its tools (`every tool` or the tool names):
  - `N ignore rules added` (`would be added` with `--dry-run`): the new rules.
  - `N already on Codacy.`: a stored rule for the same path already covers these tools. Each line ends with `added by user`, `added by auto-configuration`, `added by autoconfig (other)`, or `added by unknown`.
  - `N already ignored by Codacy's defaults.`: no rule needed.
  - `N other ignore rules from auto-configuration:` (only with `--source autoconfig`): stored auto-configuration rules for paths not in this config. The import keeps them.
  - `N exclude patterns weren't imported:` (`won't be imported` with `--dry-run`): a table with Pattern, Tools, and Reason. A Reason that starts with "This path already has a rule for" means the path has a stored rule for other tools, so no rule was made for these tools: add them to that rule on Codacy.
- With `-y`, the dry-run lines print first, then the same parts for the real import
- `--ignore-rules-report <file>` (CLI ≥ 1.17.0) also writes the ignore-rule result as JSON (`dryRun`, `configurationFile`, `wouldAdd`, `pathChanges`, `conflicts`, `fixable`), in a dry run and a real run, also when the import has errors. Read this file instead of the text lines
- `--dry-run` shows the tool, pattern, and ignore-rule changes and changes nothing. `--dry-run`, `--source`, and `--ignore-rules-report` only work with `--import`

**Note:** The `.codacy/codacy.config.json` file is for local analysis only. Committing it to the repository does NOT affect Codacy Cloud. The `--import` command is the only way to sync local config to Cloud.

## Common workflows

**Check critical security issues in a repo:**
```bash
codacy findings gh my-org my-repo --severities Critical,High
```

**Review what a PR introduced:**
```bash
codacy pull-request gh my-org my-repo 42
codacy pull-request gh my-org my-repo 42 --diff
```

**Understand a specific issue:**
```bash
codacy issue gh my-org my-repo <issueId>   # includes pattern docs and code context
```

**Trigger reanalysis and wait for results:**
```bash
codacy repository gh my-org my-repo --reanalyze-and-wait
codacy repository gh my-org my-repo -w -o json    # JSON delta report with issue changes by pattern/severity/category
```

**Keep a generated or vendored folder out of the analysis:**
```bash
codacy ignore-rules gh my-org my-repo --add "src/generated/**" --dry-run   # check, then run without --dry-run
codacy repository gh my-org my-repo --reanalyze-and-wait
```

**Identify and reduce noise:**
```bash
codacy issues gh my-org my-repo --overview        # see false positive counts and suggested actions to reduce noise
```

**Check whether a vulnerable dependency is actually reachable:**
```bash
codacy issue gh my-org my-repo <issueId>          # or: codacy finding gh my-org my-repo <findingId>
```
If the output includes a `Vulnerable Functions` block, search the repo for calls to those functions (including re-exports and wrapper functions). If none are found, ignore the issue/finding with `--ignore-reason NotExploitable`; otherwise recommend upgrading the dependency.

**Audit vulnerable dependencies across one or multiple repos at once:**
```bash
# one repo
codacy findings gh my-org my-repo --scan-types SCA --output json

# multiple repos
for repo in my-repo-one my-repo-two; do
  codacy findings gh my-org "$repo" --scan-types SCA --output json
done | jq -s '{findings: (map(.findings) | add)}'
```
Keep only findings where `advisoryInformation.vulnerableFunctions` is a non-empty array — it's sometimes present but empty, which means no reachability check is possible. For each, `dependencyChains` tells you Direct (a single package) vs. Transitive (2+ packages — the first package in the chain is the one to upgrade); when `dependencyChains` is missing entirely, Codacy hasn't resolved the import path, so treat it as unknown rather than assuming Direct — plenty of transitive packages (verified against real `package.json`/lockfile data) show up with no chain at all. For each repository above, search your local checkout for calls to the listed functions, then report back per repository — used/not used, chain status, recommendation — and wait for confirmation before ignoring anything with `--ignore-reason NotExploitable` or applying an upgrade.
