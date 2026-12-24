# GHCR packages

The workflows of this repository push to these packages of the BRF-Tech organization with their
own `GITHUB_TOKEN`. A package that already exists accepts a push from a workflow only when it grants
this repository write access. These packages were published before this repository existed, so
each one needs the following once, in its settings:

**Package settings → Manage Actions access → Add repository → `BRF-Tech/runr-runtimes`, role
Write.**

The settings page of a package is
`https://github.com/orgs/BRF-Tech/packages/container/<package, "/" written as %2F>/settings`, for
example <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-python/settings>.

A package that a workflow of this repository creates is linked to this repository (the workflow's
`GITHUB_TOKEN`; the images built here also name it in `org.opencontainers.image.source`). It gets
its access and its visibility from the repository, so it is public from the first push, like this
repository: nothing to set. Check once that it pulls without credentials; if its settings ever
show it private, set it to public there.

## Images (publish, patch and heavy-images workflows)

| Package | Image | Workflow |
|---------|-------|----------|
| `runr/exec-python` | `ghcr.io/brf-tech/runr/exec-python` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-nodejs` | `ghcr.io/brf-tech/runr/exec-nodejs` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-go` | `ghcr.io/brf-tech/runr/exec-go` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-php` | `ghcr.io/brf-tech/runr/exec-php` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-java` | `ghcr.io/brf-tech/runr/exec-java` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-dotnet` | `ghcr.io/brf-tech/runr/exec-dotnet` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-ruby` | `ghcr.io/brf-tech/runr/exec-ruby` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-bun` | `ghcr.io/brf-tech/runr/exec-bun` | publish, patch, the language bot's archive (Admin role: see below) |
| `runr/exec-blood` | `ghcr.io/brf-tech/runr/exec-blood` | publish |
| `runr/exec-pytorch` | `ghcr.io/brf-tech/runr/exec-pytorch` | publish (CPU), heavy (`-gpu`) |
| `runr/exec-tensorflow` | `ghcr.io/brf-tech/runr/exec-tensorflow` | publish (CPU), heavy (`-gpu`) |
| `runr/exec-wasm-rust` | `ghcr.io/brf-tech/runr/exec-wasm-rust` | publish |
| `runr/exec-wasm-go` | `ghcr.io/brf-tech/runr/exec-wasm-go` | publish |
| `runr/exec-wasm-js` | `ghcr.io/brf-tech/runr/exec-wasm-js` | publish |
| `runr/exec-wasm-python` | `ghcr.io/brf-tech/runr/exec-wasm-python` | publish |
| `runr/exec-wasm-exec` | `ghcr.io/brf-tech/runr/exec-wasm-exec` | publish |
| `runr/wrapper` | `ghcr.io/brf-tech/runr/wrapper` | publish |
| `runr/hf-serve` | `ghcr.io/brf-tech/runr/hf-serve` | publish (CPU), heavy (`-cuda`) |

The language bot (`lang-test.yml`) pushes the images it tests under `ghcr.io/brf-tech/runr/candidates/`:
`exec-<runtime>:<full version>` for a language or an ML framework (packages
`runr/candidates/exec-python`, `-nodejs`, `-go`, `-php`, `-java`, `-dotnet`, `-ruby`, `-bun`,
`-pytorch`, `-tensorflow`), `exec-java:<full version>-<tool>-<release>` for a tool of the Java
image (Maven, its dependency plugin), and `exec-wasm-<lang>:<version>-<tool>-<release>` for a
WebAssembly toolchain (`runr/candidates/exec-wasm-exec`, `-wasm-go`, `-wasm-js`, `-wasm-python`,
`-wasm-rust`). The workflow creates each package on its first test, public like this repository. RunR's e2e pulls them from there; RunR never discovers
versions in that namespace.
Its tags are test artifacts: they may be deleted at any time.

An end-of-life `exec-*` version is archived, never deleted: the language bot's land job (and by
hand `ci.sh eol --archive`) tags its image `eol-<major.minor>` and removes its floating tag through
the GitHub Packages API (the tag moves onto an empty image, whose package version is deleted). It
needs a token that may delete package versions: the workflow's `GITHUB_TOKEN` with the Admin role
below, or `GHCR_TOKEN` by hand.

### Patch tags: the Admin role on the language runtimes

The language runtimes are published as patches: every build that changed gets an immutable tag
`<full version>-r<n>` (README.md, "Patches and the patch feed"). The feed jobs of the publish,
patch and platform-release workflows delete the patch tags beyond the newest five of each version,
and the language bot removes the floating tag of a version it archives, through the GitHub
Packages API with the workflow's `GITHUB_TOKEN`. A workflow token may delete
versions of a package only when the repository has the **Admin** role on it, so these eight
packages need, once, instead of Write (the last four are created by the publish workflow, linked
to this repository: check their Manage Actions access after the first publish):

**Package settings → Manage Actions access → `BRF-Tech/runr-runtimes` → role Admin.**

| Package | Settings |
|---------|----------|
| `runr/exec-python` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-python/settings> |
| `runr/exec-nodejs` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-nodejs/settings> |
| `runr/exec-go` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-go/settings> |
| `runr/exec-php` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-php/settings> |
| `runr/exec-java` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-java/settings> |
| `runr/exec-dotnet` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-dotnet/settings> |
| `runr/exec-ruby` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-ruby/settings> |
| `runr/exec-bun` | <https://github.com/orgs/BRF-Tech/packages/container/runr%2Fexec-bun/settings> |

Without it the deletions fail (HTTP 403), the feed job fails after it published the feed, and the
old patch tags stay until the next feed update deletes them.

## The patch feed (publish, patch and platform-release workflows)

| Package | Tags | Workflow |
|---------|------|----------|
| `runr/runtime-patches` | `feed` (the signed feed RunR instances read), `feed-candidate` (the last pushed), `sha256-<digest>.sig` (cosign signatures) | the feed jobs of publish and patch; platform-release |

The first feed update creates the package; the `org.opencontainers.image.source` annotation of the
feed links it to this repository, and it is public like the repository, so every RunR instance
can read the feed without credentials. If its settings ever show it private, **set its visibility
to public** there (<https://github.com/orgs/BRF-Tech/packages/container/runr%2Fruntime-patches/settings>).

### The patch feed's signing key

The feed is signed with a cosign key pair (ECDSA P-256) that the owner generated once, on
2026-10-22:

| | |
|-|-|
| Public key | [`keys/patch-feed.pub`](keys/patch-feed.pub) |
| SHA-256 of the key (DER) | `24d79a49162ffec0b866ab7274a451a566f7e27fdb6804bffb6d9859d4b1c0df` (`openssl pkey -pubin -in keys/patch-feed.pub -outform DER \| sha256sum`) |
| Private key, password | the Actions secrets `RUNR_PATCH_FEED_COSIGN_KEY` and `RUNR_PATCH_FEED_COSIGN_PASSWORD`; a copy in the owner's password manager |

A `keys/patch-feed.pub` that is no public key makes every feed job fail (`… is not a public key`);
the images are still published, and the first feed update after the key exists lists their
patches.

How the pair was made, and how a new one is made:

1. On a trusted machine with [cosign](https://docs.sigstore.dev/cosign/system_config/installation/)
   2.x, in an empty directory:

   ```bash
   cosign generate-key-pair
   ```

   It asks for a password twice (use a long random one) and writes `cosign.key` (the private key,
   encrypted with the password) and `cosign.pub` (the public key).
2. Replace `keys/patch-feed.pub` with the public key and commit it to `main` (through a pull
   request):

   ```bash
   cp cosign.pub /path/to/runr-runtimes/keys/patch-feed.pub
   ```

3. Store the private key and its password as Actions secrets of this repository (Settings →
   Secrets and variables → Actions), or with the GitHub CLI:

   ```bash
   gh secret set RUNR_PATCH_FEED_COSIGN_KEY -R BRF-Tech/runr-runtimes < cosign.key
   gh secret set RUNR_PATCH_FEED_COSIGN_PASSWORD -R BRF-Tech/runr-runtimes   # prompts for the password
   ```

4. Keep `cosign.key` and its password in the password manager, then delete the local copy.
5. Give RunR the public key (the instances verify the feed and the runtime catalog with it).

Every feed update checks the pair: it verifies the current feed's signature with
`keys/patch-feed.pub` before it builds on it, and the new feed's signature before it moves `feed`.
A secret that is not the pair of the committed key stops the update; `feed` keeps naming the
previous signed feed.

To rotate the key: generate a new pair, commit the new public key and replace both secrets
together, then run one feed update from a shell that names the old public key, so the current feed
(signed with the old key) is accepted once:

```bash
PATCH_FEED_PREVIOUS_KEY=old-patch-feed.pub PATCH_FEED_SIGNING_KEY=cosign.key \
  RUNR_PATCH_FEED_COSIGN_PASSWORD=… GHCR_TOKEN=… ./ci.sh feed update --push
```

## The runtime catalog (publish workflow)

| Package | Tags | Workflow |
|---------|------|----------|
| `runr/runtime-catalog` | `stable` (the signed catalog RunR installations read), `<YYYYMMDDHHMM>-<12 hex of the commit>` (every published catalog, never moved), `stable-candidate` (the last pushed), `sha256-<digest>.sig` (cosign signatures) | the catalog job of publish |

The first catalog publish creates the package. Like `runr/runtime-patches`, it is linked to this
repository (the workflow's `GITHUB_TOKEN` and the catalog's `org.opencontainers.image.source`
annotation), so it should be public from the first push. Every RunR installation must read it
without credentials, so check once after the first publish:

```bash
oras manifest fetch ghcr.io/brf-tech/runr/runtime-catalog:stable    # with no docker/oras login
```

If that is refused, or the package settings show it private, **set its visibility to public**
there, once (<https://github.com/orgs/BRF-Tech/packages/container/runr%2Fruntime-catalog/settings>).
Until then the catalog job still publishes (it reads with `GITHUB_TOKEN`), but installations
cannot read the catalog.

The catalog is signed with the patch feed's key pair (below): the same `keys/patch-feed.pub` and
the same secrets `RUNR_PATCH_FEED_COSIGN_KEY` and `RUNR_PATCH_FEED_COSIGN_PASSWORD`. The reasons are
in README.md ("The runtime catalog"). A key rotation of the patch feed rotates the catalog's key
too: the first catalog publish after it needs the old public key once, as the feed update does:

```bash
CATALOG_PREVIOUS_KEY=old-patch-feed.pub CATALOG_SIGNING_KEY=cosign.key \
  RUNR_PATCH_FEED_COSIGN_PASSWORD=… GHCR_USERNAME=… GHCR_TOKEN=… ./ci.sh catalog publish --push
```

A dedicated catalog key later: generate a pair as below, commit its public key (for example
`keys/runtime-catalog.pub`), store the private key and its password as two new secrets, pass them
to the catalog job as `CATALOG_SIGNING_KEY=env://<secret>`, `CATALOG_COSIGN_PASSWORD` and
`CATALOG_KEY=keys/runtime-catalog.pub`, and give RunR the new public key
(`RUNR_RUNTIME_CATALOG_PUBLIC_KEY`).

## The reqs mirror (mirror workflow, and mirror-bases of the publish and patch workflows)

Every image of `REQS_IMAGES` in `lib/mirror.sh`, and the base images of the language runtimes
(`python`, `node`, `golang`, `php`, `eclipse-temurin`, `dotnet-sdk` and `dotnet-runtime-deps`,
`ruby`, `bun`):

| Package | Package | Package |
|---------|---------|---------|
| `runr/reqs/alpine` | `runr/reqs/eclipse-mosquitto` | `runr/reqs/opentelemetry-collector-contrib` |
| `runr/reqs/bash` | `runr/reqs/eclipse-temurin` | `runr/reqs/pdns-auth` |
| `runr/reqs/binfmt` | `runr/reqs/external-secrets` | `runr/reqs/php` |
| `runr/reqs/bun` | `runr/reqs/frankenphp` | `runr/reqs/postgres` |
| `runr/reqs/busybox` | `runr/reqs/garage` | `runr/reqs/python` |
| `runr/reqs/caddy` | `runr/reqs/golang` | `runr/reqs/pytorch` |
| `runr/reqs/cert-manager-acmesolver` | `runr/reqs/greenmail` | `runr/reqs/rabbitmq` |
| `runr/reqs/cert-manager-cainjector` | `runr/reqs/helm` | `runr/reqs/rclone` |
| `runr/reqs/cert-manager-controller` | `runr/reqs/k6` | `runr/reqs/redis` |
| `runr/reqs/cert-manager-webhook` | `runr/reqs/kafka` | `runr/reqs/ruby` |
| `runr/reqs/composer` | `runr/reqs/kindest-node` | `runr/reqs/rust` |
| `runr/reqs/curl` | `runr/reqs/mailpit` | `runr/reqs/tempo` |
| `runr/reqs/debian` | `runr/reqs/nats` | `runr/reqs/tinygo` |
| `runr/reqs/docker` | `runr/reqs/nginx` | `runr/reqs/traefik` |
| `runr/reqs/dotnet-runtime-deps` | `runr/reqs/node` | |
| `runr/reqs/dotnet-sdk` | `runr/reqs/openbao` | |

When you add an image to `REQS_IMAGES` whose package does not exist yet, the mirror workflow
creates the package, linked to this repository and public like it (the source image's own
`org.opencontainers.image.source` does not change that). Check that the new tag pulls without
credentials.

## Not published here

RunR's own images stay in BRF-Tech/runr and are versioned with the API: `runr/api`, `runr/ui`,
`runr/agent`, `runr/queue-consumer`, `runr/supply-chain`, `runr/image-upload`,
`runr/containerd-shim-spin` and `runr/nginx-test`. Do not give this repository access to them.
