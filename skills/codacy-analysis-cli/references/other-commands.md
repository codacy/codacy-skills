# Other commands

Commands beyond `init`, `analyze` and `update-config`, as of Analysis CLI 0.36.0. Run `codacy-analysis <command> --help` for the authoritative option list.

## upload

Uploads a report to Codacy and attaches its issues to a commit. It takes a report from `analyze` (`--output-format sarif` or `json`), or a **third-party SARIF** from a tool Codacy knows (SpotBugs, Ruff, Hadolint, Opengrep, …).

```bash
codacy-analysis analyze --output-format sarif --output results.sarif
codacy-analysis upload results.sarif --repository-token <token>                # commit defaults to git HEAD
codacy-analysis upload results.sarif --repository gh my-org my-repo --commit <sha>   # account token
codacy-analysis upload spotbugs.sarif -t <token>
codacy-analysis upload eslint.sarif --tool ESLint9 -t <token>
```

| Option | Description |
|--------|-------------|
| `-c, --commit <sha>` | Commit the results attach to. Defaults to `HEAD` |
| `-t, --repository-token <token>` | Repository token, or `CODACY_PROJECT_TOKEN`. The upload is scoped by commit only |
| `-r, --repository <provider> <org> <repo>` | Target for an account token (`login` / `CODACY_API_TOKEN`). Falls back to the repository stored by `init --remote` |
| `--tool <name>` | Codacy tool behind a third-party SARIF |

Third-party SARIF:
- The SARIF driver name is matched to a Codacy tool, and each rule ID to a pattern (best effort). Unmatched rules are skipped and listed on stderr. If nothing matches, the upload fails instead of closing the commit with no results.
- `ESLint` and `PMD` are ambiguous between majors and need `--tool` (`ESLint9`, `PMD7`). A raw Checkov, Hadolint or Bandit SARIF also needs `--tool`, because its rule IDs lack the Codacy prefix.
- A raw Trivy SARIF is always refused. Run Trivy through the CLI instead: `analyze --tool Trivy --output-format sarif`, then upload that.

`CODACY_RESULTS_API_BASE_URL` targets a self-hosted Codacy.

## container-scan

Scans a container image (local or in a registry) for known vulnerabilities with Trivy, which is installed on first use. Output formats are the same as `analyze`.

```bash
codacy-analysis container-scan nginx:1.25
codacy-analysis container-scan ghcr.io/my-org/app:v1.2.0 --output-format sarif --output image.sarif
codacy-analysis container-scan my-app:latest --severity MEDIUM,HIGH,CRITICAL --pkg-types os,library --no-ignore-unfixed
```

| Option | Description |
|--------|-------------|
| `-f, --output-format` | `text` (default), `json` or `sarif` |
| `-o, --output <file>` | Write the report to a file |
| `--severity <list>` | `UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL`. Default `HIGH,CRITICAL` |
| `--pkg-types <list>` | `os` and/or `library`. Default `os` |
| `--no-ignore-unfixed` | Also report vulnerabilities with no released fix (skipped by default) |

Exit codes: `0` no vulnerabilities, `1` vulnerabilities found, `2` error (invalid image reference, failed install, image not found).

## upload-sbom

Generates an SBOM for a container image with Trivy and uploads it to the organization's image SBOMs on Codacy, for vulnerability tracking. Only an **account** token works.

```bash
codacy-analysis upload-sbom my-org/app:v1.2.0 -p gh -o my-org --repository my-repo --environment production
```

| Option | Description |
|--------|-------------|
| `-p, --provider` / `-o, --organization` | Required |
| `-a, --api-token <token>` | Defaults to `CODACY_API_TOKEN`, then `login` |
| `-r, --repository <repo>` | Codacy repository to associate the image with |
| `-t, --tag <tag>` | Defaults to the reference's tag, else `latest`. A digest reference uses the digest |
| `-e, --environment <env>` | Where the image runs, e.g. `production` |
| `--format` | `cyclonedx` (default) or `spdx-json` |

Exit codes: `0` uploaded, `2` any failure (the API's status and message are printed). The uploaded images are listed by the Cloud CLI's `codacy images`.

## complexity

Measures complexity with Lizard and reports values, not issues: no thresholds, nothing gated.

```bash
codacy-analysis complexity
codacy-analysis complexity "src/**/*.ts" --output-format json --output complexity.json
codacy-analysis complexity --diff develop        # only changed files (or --staged, --pr), each measured whole
```

- Files are selected like `analyze` (path, quoted glob, `--files`, git scopes), honoring `exclude` and `.codacy.yaml` (`--no-exclude` ignores them). Test files are included, as in Cloud. Lizard doesn't need to be enabled in the config. `--install-dependencies` installs it.
- Per function: `name`, `startLine`, `endLine`, `cyclomatic`, `cognitive`, `nestingDepth`, `nloc`, `parameters`, `tokens`.
- Per file and in `totals`: `functionCount`, `nloc`, `sumComplexity`, `avgComplexity`, `maxComplexity`, the same for cognitive complexity, and `maxNestingDepth`. A file's `sumComplexity` is the complexity Codacy Cloud shows for it, give or take a unit on large files. Cloud uses detekt for Kotlin, so Kotlin values differ.
- `text` shows the totals and the 20 most complex files and functions. `json` lists them all.

Exit codes: `0` measured, `2` error (Lizard missing, failed run, bad input).

## validate-configuration

Checks `.codacy.yaml` (then `.codacy.yml`) against the documented format.

```bash
codacy-analysis validate-configuration
codacy-analysis validate-configuration path/to/repo --output-format json
```

- **Errors** are settings Codacy would ignore: not YAML or not a mapping, a path list or `languages.<name>.extensions` that isn't a list of strings, `engines`/`languages` entries that aren't mappings, a non-string `base_sub_dir`, a non-boolean `enabled`.
- **Warnings** are names nothing matches: unknown top-level keys, engines that match none of the CLI's tools, unknown languages. Cloud runs tools the CLI doesn't, so these don't fail the check.

Exit codes: `0` valid (warnings may be printed), `2` errors found or no configuration file.

## install

Installs tools into the Codacy-managed directory without analyzing, e.g. while building a container image.

```bash
codacy-analysis install --tool ESLint9 --tool Biome
codacy-analysis install --all
```

Exits `1` if any tool could not be installed.

## config

The `config` command performs set operations on two config files, combining their tools and patterns. Use it to reconcile experimental configs with a baseline:

```bash
# Merge — union of tools/patterns from source into dest
codacy-analysis config --merge --source .codacy/extra.json

# Intersect — keep only tools/patterns present in BOTH files
codacy-analysis config --intersect --source a.json --dest b.json

# Diff — keep tools/patterns in dest that are NOT in source (dest − source)
codacy-analysis config --diff --source baseline.json --dest .codacy/codacy.config.json
```

- Exactly **one** of `--merge`, `--intersect`, `--diff` is required.
- `--source <path>` is **read-only** (default `.codacy/codacy.config.json`); `--dest <path>` is **overwritten** with the result (default `.codacy/codacy.config.json`).
- At least one of `--source` / `--dest` must be provided — they cannot both fall back to the same default file.

**`--dest` is overwritten in place.** Point it at a throwaway file (or back up the original first) if you need to preserve the destination config.

