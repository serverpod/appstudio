# Releasing from GitHub Actions

Two workflows do in CI what `make release` and `make promote` do on a release
Mac, with the same scripts and the same gates.

| Workflow | Runs | Does | Reaches users |
|---|---|---|---|
| `release.yml` | after CI passes on a push to `main`, or by hand | builds, signs and notarizes macOS, once for Apple silicon and once for Intel; builds Windows and signs it with Azure Artifact Signing; builds the Linux AppImage; uploads them all, preview only | no |
| `promote.yml` | by hand only, after a reviewer approves | adds the uploaded builds to the appcasts | yes |

## When something is uploaded

**On every push to `main` that names a build that is not in the bucket yet.**
`tool/release_plan.sh` checks it for each platform:

- macOS on Apple silicon: `pubspec.yaml`'s `version: X.Y.Z+N`, object
  `releases/macos/X.Y.Z/bN/AppStudio-X.Y.Z-arm64.zip`.
- macOS on Intel: the same `X.Y.Z+N`, object
  `releases/macos/X.Y.Z/bN/AppStudio-X.Y.Z-x86_64.zip`, checked against the
  Intel appcast and `downloads/macos-x86_64.json` (see *macOS on Intel*
  below).
- Windows: the same `X.Y.Z` plus `windows/release.json`'s `build`, object
  `releases/windows/X.Y.Z/bN/AppStudio-X.Y.Z-x64-setup.exe`.
- Linux: the same `X.Y.Z+N` as macOS (Linux has no counter of its own,
  `specs/linux_appimage.md` B4), object
  `releases/linux/X.Y.Z/bN/AppStudio-X.Y.Z-x86_64.AppImage`, checked against
  the Linux appcast and `downloads/linux.json`.

If the object's `.sha256` sidecar is already in the bucket, that platform is
skipped. This is the case for most pushes, and the run takes seconds. If it is
missing and the build number beats everything published (the appcast *and*
`downloads/<os>.json`, which also lists uploads not yet promoted), the build is
uploaded. If it is missing but the number is already used, the run fails and
names the fix. Repeating a build number cannot be undone, so the run never
guesses one.

This is the recommended answer to "upload when the version changes, or what?":

- **The version bump is the release decision.** `make set_version` picks the
  build number from the live bucket. Committing its result is what asks for a
  release, so there is no tag to keep in step with `pubspec.yaml`.
- **Uploading on every push could not work anyway.** Signing and notarizing
  make every build's bytes different, and published objects are immutable.
- **Only commits that passed CI are released.** The workflow is chained to CI
  (`workflow_run`). "Passed" means the `macos-latest`, `windows-latest`
  and `windows installer` jobs succeeded; Linux also needs `ubuntu-24.04`
  and `linux build`, and only Linux waits on them. Release checks those jobs by name, so a job
  added to CI later that is allowed to fail cannot block a release.

So a release is:

```bash
make set_version V=1.2.3          # both build counters (Linux shares pubspec's), from the live bucket
git commit -am "chore: Release 1.2.3." && git push
```

`make set_version` writes `pubspec.yaml` (macOS counter) and
`windows/release.json` (Windows counter). Each new number clears that
platform's appcast and download manifest, so neither can repeat. Linux
carries pubspec's number, so the pubspec number clears the Linux appcast and
`downloads/linux.json` as well: a Linux upload can get ahead of macOS when
the macOS job fails after it, and a number handed out again would make
Release skip Linux for the new commit. The Intel macOS build carries
pubspec's number in the same way, so the Intel appcast and
`downloads/macos-x86_64.json` are cleared too.

Watch **Actions → Release**. Its summary shows the direct download URL of each
upload. Install those builds on a clean Apple silicon Mac, a clean Intel Mac,
a clean PC and a clean Ubuntu 24.04 or newer. When they check out, run **Actions → Promote → Run
workflow** on `main`, type `1.2.3`, and approve the `production` deployment.

**Windows is skipped until `windows/release.json` has `appcastUrl` and
`eddsaPublicKey`, and Linux until `linux/release.json` has them.** That is
today's state. A build without them never checks for updates, so anyone who
installed it would stay on it. Steps 4 and 5 below set them.

**Testing the signing setup without a release:** run **Actions → Release →
Run workflow** with *test_macos_build* ticked. It builds, signs and notarizes
macOS for both architectures, then keeps the zips as run artifacts
(`macos-test-build-arm64` and `macos-test-build-x86_64`) for 7 days. It
uploads nothing and needs no Google Cloud access. *test_windows_build* does the same for Windows:
it builds, signs and verifies the installer, and keeps it as
`windows-test-build`. Download it on a clean PC and check that Windows names the
publisher: in SmartScreen's prompt, if one shows, and under the file's
Properties → Digital Signatures.

## What promote does

The plan job reads what `main` names, checks that you typed the same version,
and lists what each platform would promote. Each platform needs its build
uploaded and newer than its appcast; a platform already promoted is skipped.
The plan job ends before anyone is asked to approve if a platform you asked
for cannot be promoted.

Platforms is `all` by default, or one of `macos`, `macos-arm64`,
`macos-x86_64`, `windows`, `linux`. `macos` is both macOS architectures. Pick
one of the two when the other is not uploaded or not ready, since a platform
that was asked for and cannot be promoted stops the run. The
`macos`, `windows` and `linux` jobs then wait for a `production` reviewer.
Once approved, they run:

- `tool/publish_appcast.sh` with `SPARKLE_ED_KEY_FILE` set, once per macOS
  architecture, each into its own feed. It checks the key's
  public half against `SPARKLE_PUBLIC_ED_KEY` in `Sparkle.xcconfig` (derived
  by `tool/lib/eddsa_public_key.py`, since there is no Keychain to ask), then
  signs with `generate_appcast --ed-key-file`. Both run on the one Apple
  silicon runner, with the one Sparkle key.
- `tool/windows/promote_release.ps1`. It checks the key against
  `eddsaPublicKey` in `windows/release.json` (`winsparkle-tool public-key`), and
  checks the new signature against that same public key (`winsparkle-tool
  verify`).
- `tool/linux/promote_release.sh --key=…`. It downloads the AppImage from the
  bucket origin and checks it against its `.sha256` sidecar, checks the key
  against `eddsaPublicKey` in `linux/release.json`, and refuses to publish a
  feed at any other URL than the `appcastUrl` there (on the production
  bucket). `tool/linux/appcast.sh` then signs it, verifies the signature
  against the shipped key, and inserts the item, newest first; the script
  checks the result names this build, the CDN URL and the object's length,
  and carries every earlier item over unchanged.

Each key is written to the runner's temp directory, outside the checkout, and
deleted when its step ends.

Then a `tag` job tags the release **`v<version>`** (`tool/tag_release.sh`),
with the macOS and Windows build numbers in the tag's message, and the Linux
one once `linux/release.json` has a feed. It tags the
commit that set the version, the oldest one whose `pubspec.yaml` adds
`version: X.Y.Z+N`. That's the commit Release built. The head of `main` may
have moved on while the preview was being tested. A tag is never moved: if
`v<version>` already marks another commit (a `V=build` rebuild of a tagged
version), the job leaves it and says so. It runs whenever no appcast job
failed, so re-running Promote adds a tag that is missing.

**One case needs a hand:** when `.github/workflows/` changed between the
version bump and the promote. GitHub refuses a workflow's own token any ref at
a commit whose workflow files differ from every branch tip, by push and by API
alike, because it counts as changing workflows. The job then warns and puts the
exact `git tag … && git push` command in the run summary, and the run stays
green, since the release is live. Making it automatic would take a personal
access token or GitHub App with workflow-write rights, which is a standing
credential that can rewrite workflows. That isn't worth it for a rare case.

## macOS on Intel

The Intel build is a second macOS build, not a slice of the first. CEF ships
per architecture and its podspec builds for the host alone, so each
architecture is built on a runner of its own kind: `arm64` on `macos-latest`,
`x86_64` on `macos-15-intel`. The plan job writes the matrix the `macos` job
runs from, and leaves out an architecture that has nothing to do.

Everything that differs between the two is in `tool/lib/macos_arch.sh`:

| | Apple silicon | Intel |
|---|---|---|
| Zip | `AppStudio-X.Y.Z-arm64.zip` | `AppStudio-X.Y.Z-x86_64.zip`, same folder |
| Appcast | `appcast/macos/appcast.xml` | `appcast/macos-x86_64/appcast.xml` |
| Pointer | `downloads/macos.json` | `downloads/macos-x86_64.json` |

They share the version, the build number and the Sparkle key, so the Intel
build needs **no new secret**. It needs **no Google Cloud change** either. The
bucket roles in step 6 are scoped by prefix (`releases/`, `appcast/`,
`downloads/`), and the Intel paths sit under those.

The feeds are separate because Sparkle can require Apple silicon of an item
but cannot require Intel. An Intel item in the arm64 feed would be offered to
every Apple silicon install. Each build has its own feed compiled in, and
`tool/publish_dist.sh` checks that before it uploads: the zip's executable
must be built for the architecture it is named for, and the feed in its
`Info.plist` must be that architecture's.

Three things to know before the first Intel release:

- **Land it together with a version bump** (`make set_version V=…`). Nothing
  Intel is in the bucket yet, so the first Release run after this is on `main`
  uploads an Intel build of whatever pubspec names. Without a bump that is the
  version Apple silicon already shipped, built from later code.
- **The website needs a second link.** `downloads/macos-x86_64.json` has the
  shape of `downloads/macos.json`. Nothing reads it until the download page
  does.
- **`macos-15-intel` is the last Intel image GitHub hosts.** It is retired
  with macOS 15, in fall 2027. After that the Intel build needs a self-hosted
  Intel Mac or a cross-build from Apple silicon, which the podspec and
  `download_cef.sh` do not do today.

On a Mac, the scripts take that Mac's architecture. `make release` on an Intel
Mac releases the Intel build, and `make promote ARCH=arm64` promotes the other
one from there.

## One-time setup

The commands use these names; change them if you like, but keep them
consistent.

```bash
PROJECT=serverpod-appstudio              # the project holding the bucket and the CDN
BUCKET=serverpod-appstudio-toolchain
REPO=serverpod/appstudio
REPO_ID=1305101557                       # gh api repos/serverpod/appstudio --jq .id
PROJECT_NUMBER=$(gcloud projects describe $PROJECT --format='value(projectNumber)')
```

### 1. GitHub environments

Settings → Environments → New environment:

- **`release-upload`**
  - Deployment branches and tags: *Selected branches*, `main`.
  - No reviewers. It holds the Apple secrets, and its Google identity can only
    add previews.
- **`production`**
  - Deployment branches: *Selected branches*, `main`.
  - **Required reviewers**: you, and preferably a second person.
  - Leave *Prevent self-review* off while you are the only reviewer.
    Otherwise nobody can approve.
  - Untick *Allow administrators to bypass configured protection rules*.

Settings → Actions → General: leave *Workflow permissions* at **Read
repository contents**. The workflows ask for anything more themselves.

### 2. Apple: Developer ID certificate and a notary key

**Developer ID Application certificate, as a `.p12`.** Export it on the Mac
that signs releases today:

1. Open Keychain Access → login → My Certificates.
2. Expand **Developer ID Application: Serverpod AB (WK2NRY4GS4)** so its
   private key shows.
3. Select both, choose File → Export Items…, and save as `.p12` with a strong
   password.

Without the private key the file is useless. Then upload it:

```bash
base64 -i ~/Desktop/DeveloperID.p12 | gh secret set MACOS_DEVELOPER_ID_P12 --env release-upload --repo $REPO
gh secret set MACOS_DEVELOPER_ID_P12_PASSWORD --env release-upload --repo $REPO   # prompts
rm -P ~/Desktop/DeveloperID.p12
```

The job imports it into a throwaway keychain and fetches Apple's Developer ID
G2 intermediate. It deletes that keychain afterwards.

**App Store Connect API key for `notarytool`.** Give CI its own key, so it can
be revoked without touching the release Mac's `appstudio` profile:

1. Open App Store Connect → Users and Access → Integrations → App Store
   Connect API → Team Keys.
2. Choose **+**, name the key `GitHub Actions notarization`, and give it the
   **Developer** access role.
3. Download `AuthKey_XXXXXXXXXX.p8`. It can only be downloaded once.
4. Note the Key ID and the Issuer ID shown on that page.

```bash
gh secret set APPLE_NOTARY_API_KEY_P8 --env release-upload --repo $REPO < ~/Downloads/AuthKey_XXXXXXXXXX.p8
gh secret set APPLE_NOTARY_API_KEY_ID --env release-upload --repo $REPO --body XXXXXXXXXX
gh secret set APPLE_NOTARY_API_ISSUER_ID --env release-upload --repo $REPO --body xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

Keep the `.p8` in your password manager, or delete it; a lost one is simply
revoked and replaced. `tool/distribute_macos.sh` passes it to `notarytool` as
`--key/--key-id/--issuer` when `NOTARY_KEY_PATH` is set, and uses the keychain
profile otherwise, so `make build` on a Mac is unchanged.

Now run **Release** with *test_macos_build* ticked to prove this half before
going on.

### 3. The Sparkle key (macOS appcast)

It lives in the release Mac's login Keychain. Export it into a temporary
directory **outside the repo**, check it is the key the app ships, store it,
and delete the export:

```bash
cd ~/Projects/appstudio
d=$(mktemp -d); chmod 700 "$d"
.sparkle-tools/2.9.5/bin/generate_keys -x "$d/sparkle.key"
python3 tool/lib/eddsa_public_key.py "$d/sparkle.key"
grep SPARKLE_PUBLIC_ED_KEY macos/Runner/Configs/Sparkle.xcconfig   # must be the same string
gh secret set SPARKLE_ED25519_PRIVATE_KEY --env production --repo $REPO < "$d/sparkle.key"
rm -P "$d/sparkle.key"; rmdir "$d"
```

The release Mac's Keychain keeps its copy, so `make promote` still works. The
off-site backup AGENTS.md asks for (Secret Manager, somewhere without bucket
write access) is still needed: a GitHub secret cannot be read back, so it is
not a backup.

**The trade-off of promoting from CI:** the `production` environment now holds
both the signing key and, through its Google identity, write access to the
appcast. Before, nothing held both. The required reviewers, the `main`-only
branch rule and the identity bound to that one environment are what stand in
for that separation. Anyone with admin rights on the repository can change
those settings, so keep that group small.

### 4. The WinSparkle key (Windows appcast) and `windows/release.json`

There is no Windows key yet. Generate one with WinSparkle's own tool on the
Windows machine, after any build there has fetched it:

```powershell
build\windows\x64\winsparkle\WinSparkle-0.9.4\bin\winsparkle-tool.exe generate-key --file $env:TEMP\winsparkle.key
```

On a Mac instead, the same file can be made directly. WinSparkle reads a
base64 32-byte ed25519 seed, and promote checks the pair with
`winsparkle-tool` before it signs anything:

```bash
d=$(mktemp -d); chmod 700 "$d"
head -c 32 /dev/urandom | base64 > "$d/winsparkle.key"
python3 tool/lib/eddsa_public_key.py "$d/winsparkle.key"   # the public key
```

Then:

```bash
gh secret set WINSPARKLE_ED25519_PRIVATE_KEY --env production --repo $REPO < "$d/winsparkle.key"
# back it up next to the Sparkle key, but separately from it, then:
rm -P "$d/winsparkle.key"; rmdir "$d"
```

Set `windows/release.json`:

```json
{
  "build": 1,
  "appcastUrl": "https://asdl.serverpod.dev/appcast/windows/appcast.xml",
  "eddsaPublicKey": "<the public key printed above>"
}
```

Commit it. The next Release run uploads Windows build 1 as a preview. Builds
from before this commit have no feed and will never update themselves;
reinstall them by hand.

### 5. The Linux update key and `linux/release.json`

A key of its own: never the Sparkle or WinSparkle key. **If it is lost,
every installed Linux copy can never update again**: they all carry its
public half, and recovering means a new key, a build everyone downloads by
hand, and telling them.

The feed follows the layout of the other two,
`https://asdl.serverpod.dev/appcast/linux/appcast.xml`, with the releases at
`releases/linux/X.Y.Z/bN/AppStudio-X.Y.Z-x86_64.AppImage`. Builds compile
that URL in, and promote refuses to write the production feed anywhere else,
so settle it before the first build ships.

The key is Ed25519 in PEM, as `tool/linux/appcast.sh` reads it. It needs
OpenSSL 3: on a Mac that is Homebrew's (`brew install openssl@3`), since
macOS's own `openssl` is LibreSSL and does not know Ed25519.

```bash
OPENSSL=$(brew --prefix openssl@3)/bin/openssl   # on Linux: OPENSSL=openssl
d=$(mktemp -d); chmod 700 "$d"
$OPENSSL genpkey -algorithm ed25519 -out "$d/linux_update.pem"
$OPENSSL pkey -in "$d/linux_update.pem" -pubout -outform DER | tail -c 32 | base64   # the public key
gh secret set LINUX_ED25519_PRIVATE_KEY --env production --repo $REPO < "$d/linux_update.pem"
# back it up next to the Sparkle and WinSparkle keys, but separately from them, then:
rm -P "$d/linux_update.pem"; rmdir "$d"   # on Linux: shred -u, then rmdir
```

Set `linux/release.json`:

```json
{
  "appcastUrl": "https://asdl.serverpod.dev/appcast/linux/appcast.xml",
  "eddsaPublicKey": "<the public key printed above>"
}
```

**Commit it together with a version bump** (`make set_version V=…`). Linux
takes pubspec's version and build, and nothing of Linux is in the bucket
yet. So the first Release run after this commit uploads a Linux build of
whatever pubspec names. Without a bump, that build would carry the version
macOS already shipped, built from later code. Builds from before this commit
have no feed and never check for updates.

No Google Cloud change is needed: the bucket roles in step 6 are scoped by
prefix (`releases/`, `appcast/`, `downloads/`), which the Linux paths sit
under, and the CDN invalidator covers any path.

### 6. Google Cloud: Workload Identity Federation, no JSON keys

GitHub's OIDC token is exchanged for a short-lived token of one of two
service accounts. Each account is bound to exactly one GitHub environment of
this repository, so neither a pull request nor another branch can get either.

```bash
gcloud services enable iamcredentials.googleapis.com sts.googleapis.com --project=$PROJECT

gcloud iam workload-identity-pools create github --project=$PROJECT \
  --location=global --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc appstudio --project=$PROJECT \
  --location=global --workload-identity-pool=github \
  --display-name="serverpod/appstudio" \
  --issuer-uri=https://token.actions.githubusercontent.com \
  --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository,attribute.environment=assertion.environment" \
  --attribute-condition="assertion.repository_id=='$REPO_ID' && assertion.ref=='refs/heads/main'"

POOL=projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/github
UPLOAD_SA=appstudio-release-upload@$PROJECT.iam.gserviceaccount.com
PROMOTE_SA=appstudio-release-promote@$PROJECT.iam.gserviceaccount.com

gcloud iam service-accounts create appstudio-release-upload --project=$PROJECT \
  --display-name="App Studio release: upload previews (GitHub)"
gcloud iam service-accounts create appstudio-release-promote --project=$PROJECT \
  --display-name="App Studio release: promote to the appcast (GitHub)"

# The subject of a job that uses an environment is <prefix>:environment:<name>.
# This repository uses GitHub's immutable subjects, whose prefix carries the
# owner and repository IDs: repo:serverpod@48181558/appstudio@1305101557.
# Ask GitHub rather than writing repo:serverpod/appstudio — that form matches
# nothing here, and the exchange then fails with getAccessToken denied.
SUB=$(gh api repos/$REPO/actions/oidc/customization/sub --jq .sub_claim_prefix)
gcloud iam service-accounts add-iam-policy-binding $UPLOAD_SA --project=$PROJECT \
  --role=roles/iam.workloadIdentityUser \
  --member="principal://iam.googleapis.com/$POOL/subject/$SUB:environment:release-upload"
gcloud iam service-accounts add-iam-policy-binding $PROMOTE_SA --project=$PROJECT \
  --role=roles/iam.workloadIdentityUser \
  --member="principal://iam.googleapis.com/$POOL/subject/$SUB:environment:production"
```

The provider's condition matches on `repository_id` and the subject carries
the IDs, so a deleted and re-created `serverpod/appstudio` cannot inherit
either.

**Bucket roles, scoped by object prefix.** Conditions on bucket roles need
uniform bucket-level access. Check it first, and turn it on only if nothing
still relies on per-object ACLs:

```bash
gcloud storage buckets describe gs://$BUCKET --format='value(uniform_bucket_level_access)'
# gcloud storage buckets update gs://$BUCKET --uniform-bucket-level-access
```

```bash
prefix() { echo "resource.name.startsWith(\"projects/_/buckets/$BUCKET/objects/$1\")"; }

# Upload: may CREATE under releases/ (objectCreator cannot overwrite or delete,
# so IAM now enforces the immutability --if-generation-match=0 asks for),
# and rewrite the downloads/ pointers.
gcloud storage buckets add-iam-policy-binding gs://$BUCKET --member=serviceAccount:$UPLOAD_SA \
  --role=roles/storage.objectCreator \
  --condition="expression=$(prefix releases/),title=releases-create-only"
gcloud storage buckets add-iam-policy-binding gs://$BUCKET --member=serviceAccount:$UPLOAD_SA \
  --role=roles/storage.objectUser \
  --condition="expression=$(prefix downloads/),title=downloads-pointers"

# Promote: rewrite the appcasts and the downloads/ pointers. No access to releases/.
gcloud storage buckets add-iam-policy-binding gs://$BUCKET --member=serviceAccount:$PROMOTE_SA \
  --role=roles/storage.objectUser \
  --condition="expression=$(prefix appcast/),title=appcasts"
gcloud storage buckets add-iam-policy-binding gs://$BUCKET --member=serviceAccount:$PROMOTE_SA \
  --role=roles/storage.objectUser \
  --condition="expression=$(prefix downloads/),title=downloads-pointers"
```

Every read the scripts make goes through the public origin URL, so neither
account needs read rights on `releases/`. The workflows turn off gcloud's
parallel composite uploads, which would write temporary objects outside
`releases/` and then delete them.

**CDN invalidation** (`asdl-url-map`, `appcast.xml` and `downloads/*.json`):

```bash
gcloud iam roles create appStudioCdnInvalidator --project=$PROJECT \
  --title="App Studio CDN invalidator" \
  --permissions=compute.urlMaps.invalidateCache,compute.globalOperations.get
for sa in $UPLOAD_SA $PROMOTE_SA; do
  gcloud projects add-iam-policy-binding $PROJECT --member=serviceAccount:$sa \
    --role=projects/$PROJECT/roles/appStudioCdnInvalidator --condition=None
done
```

The scripts treat invalidation as best-effort. If it is missing, the log
shows a warning and the cache expires within its max-age.

### 7. GitHub variables

These are not secrets. They identify; they grant nothing on their own.

```bash
gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --repo $REPO \
  --body "projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/github/providers/appstudio"
gh variable set GCP_RELEASE_UPLOAD_SERVICE_ACCOUNT --repo $REPO --body $UPLOAD_SA
gh variable set GCP_RELEASE_PROMOTE_SERVICE_ACCOUNT --repo $REPO --body $PROMOTE_SA
```

### 8. Azure Artifact Signing (Windows Authenticode)

Done in the Azure portal: identity validation, the `Serverpod` signing
account in North Europe (`https://neu.codesigning.azure.net/`), the
`production` public-trust certificate profile, and an identity (an app
registration or a user-assigned managed identity) with the *Artifact Signing
Certificate Profile Signer* role on that profile. The workflow signs in with
OIDC, so there is **no client secret** and no certificate file. The
identity's federated credential must match the token the `windows` job of
`release.yml` gets. That job runs in the `release-upload` environment, so the
subject is:

```
repo:serverpod/appstudio:environment:release-upload
```

with issuer `https://token.actions.githubusercontent.com` and audience
`api://AzureADTokenExchange`. (If step 6 customised the repository's OIDC
subject claim, use the subject that customisation produces:
`gh api repos/serverpod/appstudio/actions/oidc/customization/sub`.)

Three IDs are kept as secrets, though they grant nothing without that token:

```bash
gh secret set AZURE_CLIENT_ID --repo $REPO        # the identity's client ID
gh secret set AZURE_TENANT_ID --repo $REPO
gh secret set AZURE_SUBSCRIPTION_ID --repo $REPO  # the signing account's
```

The account, profile and endpoint are not secret: they are the
`ARTIFACT_SIGNING_*` variables at the top of the `windows` job. Check the
setup with *test_windows_build* (above).

### Where each secret lives

| Secret | Environment | What it is |
|---|---|---|
| `MACOS_DEVELOPER_ID_P12` | `release-upload` | base64 of the Developer ID Application `.p12` |
| `MACOS_DEVELOPER_ID_P12_PASSWORD` | `release-upload` | its export password |
| `APPLE_NOTARY_API_KEY_P8` | `release-upload` | the `AuthKey_*.p8` contents |
| `APPLE_NOTARY_API_KEY_ID` | `release-upload` | its Key ID |
| `APPLE_NOTARY_API_ISSUER_ID` | `release-upload` | the team's Issuer ID |
| `AZURE_CLIENT_ID` | repository (or `release-upload`) | the identity that signs Windows builds (Artifact Signing) |
| `AZURE_TENANT_ID` | repository (or `release-upload`) | its tenant |
| `AZURE_SUBSCRIPTION_ID` | repository (or `release-upload`) | the subscription holding the signing account |
| `SPARKLE_ED25519_PRIVATE_KEY` | `production` | `generate_keys -x` output |
| `WINSPARKLE_ED25519_PRIVATE_KEY` | `production` | the WinSparkle key file |
| `LINUX_ED25519_PRIVATE_KEY` | `production` | the Linux update key, Ed25519 PEM (`openssl genpkey`) |

## If something fails

- **`iam.serviceAccounts.getAccessToken` denied, after the Google Cloud step
  succeeded.** GitHub's token was accepted, but its subject matches no
  `workloadIdentityUser` binding on the service account. Compare the bindings
  with `gh api repos/serverpod/appstudio/actions/oidc/customization/sub` (step
  6).
- **`storage.buckets.get` denied on upload.** This version of gcloud reads
  bucket metadata before a copy. Grant both accounts a role with only that
  permission on the bucket.
- **The plan says "is not uploaded, but builds up to N already are".** The
  commit's build number is taken. Run `make set_version V=…`, or raise
  Windows's `build`, and push.
- **The Intel macOS job waits for a runner and never starts.** GitHub has
  retired `macos-15-intel`, or renamed it. The label is in the plan job's
  *macOS builds* step in `release.yml`. See *macOS on Intel*.
- **macOS upload: "the archive is built for …, not … alone".** The runner
  built another architecture than the job planned, or the build came out
  universal. Nothing was uploaded.
- **macOS upload: "an x86_64 build must update from …".** The feed in the
  built `Info.plist` is not the Intel appcast. `SPARKLE_FEED_URL_X86_64` in
  `Sparkle.xcconfig` and `macos_appcast_path` in `tool/lib/macos_arch.sh`
  must name the same path. A URL that reads `https:` was cut off at its `//`,
  which an xcconfig treats as a comment.
- **macOS promote: "the live feed is not an x86_64 feed".** The script was
  about to put one architecture's zip into the other's appcast. Fix the
  path, never the check.
- **codesign: "unable to build chain" or "no identity found".** The `.p12` has
  no private key, or it is a different certificate type. The keychain step
  names the identity it expected.
- **Notarization `Invalid`.** The log of that submission is printed below the
  status, as with `make build`.
- **Windows, `azure/login`: "AADSTS70021: No matching federated identity
  record found".** The federated credential's subject is not the job's; see
  step 8. The error prints the subject GitHub sent.
- **Windows, signing: 403 Forbidden.** The identity lacks the
  *Artifact Signing Certificate Profile Signer* role on the `production`
  profile, or the endpoint is not the account's region.
- **Windows: "signed by …, not through Artifact Signing" or "not
  timestamped".** `verify_signatures.ps1` stopped the upload. A file that
  was signed by someone else before we signed it is left alone on purpose;
  if `appstudio.exe` or the installer is the one named, the signing step did
  not run on it.
- **Windows promote: "not signed" for the installer.** The uploaded build
  predates signing. Bump Windows's `build` and release a signed one; pass
  `-AllowUnsigned` to `promote_release.ps1` only by hand, and deliberately.
- **Promote: "the signing key does not match".** The secret is not the key the
  app ships. Do not change the shipped key to make it match: every installed
  copy has the old one.
- **Linux: "The bundle needs glibc X, not 2.38".** `build_appimage.sh` reads
  the highest `GLIBC_x.y` the bundle references and stops when it changes,
  because the "needs a newer Linux" message and the download page name
  distributions for that version. Check which version the bundle now needs
  and why (a new runner image, a new CEF). Then update `glibc_expected` and
  `glibc_examples` in `tool/linux/build_appimage.sh` and the download page
  text in `specs/linux_appimage.md` (part D). Do not lower the check. The
  job builds on `ubuntu-24.04`, the oldest Ubuntu the AppImage supports;
  keep it there.
- **Linux promote: "builds read their updates from …".** The `appcastUrl`
  in `linux/release.json` is not the feed this bucket's CDN serves. Fix the
  file, never the check: builds already out there read the URL they were
  built with.

## Testing the Linux half before it reaches users

1. **Locally, against a test feed.** On Linux, build twice with a test key's
   public half and a local feed, bumping the version in between (wait a few
   seconds after the bump if VS Code is open: its Dart extension runs `pub
   get` on pubspec changes and races the build):

   ```bash
   openssl genpkey -algorithm ed25519 -out /tmp/test.pem   # outside the repo
   export APPSTUDIO_EDDSA_PUBLIC_KEY=$(openssl pkey -in /tmp/test.pem -pubout -outform DER | tail -c 32 | base64 -w0)
   export APPSTUDIO_APPCAST_URL=http://127.0.0.1:8000/appcast.xml
   make appimage && cp dist/linux/*.AppImage /tmp/feed/old.AppImage
   # bump the version, then:
   make appimage && cp dist/linux/*.AppImage /tmp/feed/new.AppImage
   tool/linux/appcast.sh --key /tmp/test.pem --url http://127.0.0.1:8000/new.AppImage \
     --feed /tmp/feed/appcast.xml /tmp/feed/new.AppImage
   (cd /tmp/feed && python3 -m http.server 8000)
   ```

   Start `old.AppImage`: Help → Check for Updates must offer the new one,
   install it and restart into it. Keep the key, the feed and the test
   public key out of the repo (`.gitignore` covers `*.pem` and
   `/appcast*.xml` at the root), and put `pubspec.yaml` back.
2. **The scripts, dry.** `tool/linux/publish_release.sh --dry-run` runs
   every upload gate on the built AppImage. `tool/linux/promote_release.sh
   --key=… --dry-run` signs the uploaded build into a copy of the live feed
   and leaves it in a temporary folder it names, without uploading.
3. **A staging bucket.** Both scripts take `--bucket=NAME` (and
   `--impersonate-service-account=SA`), like the macOS ones; on a bucket
   other than production every URL is that bucket's origin and nothing is
   invalidated. The promoted feed must hold the item with the right URL,
   length, build and signature.
4. **The real thing.** Install the previous public build on a clean Ubuntu
   24.04 or newer, promote the new one, and check that the app offers and
   installs it.
