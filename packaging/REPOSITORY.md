# The FlightSurf APT and DNF repositories

Feeders install with `apt install flightsurf-feeder` (Debian, Raspberry Pi OS;
amd64, arm64 and one armhf build for all 32-bit ARM, made on Raspberry Pi OS)
or `dnf install flightsurf-feeder` (Fedora) from signed repositories. One key
signs the APT metadata, the RPMs and the DNF metadata. For testing it is served by GitHub Pages (metadata and packages)
with the packages also attached to GitHub Releases; it moves to the own domain
later.

| What | Where |
|---|---|
| Repository | `https://flightsurf.github.io/flightsurf-feeder/apt` (`REPOSITORY_URL` in [pins.env](pins.env)), one suite per Debian / Raspberry Pi OS release (`DEBIAN_SUITES`, `RASPIOS_SUITES`) |
| Public key | `<repository>/flightsurf-archive-keyring.asc`, fingerprint in `<repository>/KEY-FINGERPRINT.txt` |
| Feeder configuration | package `flightsurf-repository` (one per suite, version `REPOSITORY_VERSION~debNN`): `/etc/apt/sources.list.d/flightsurf.sources` (naming that suite) and `/usr/share/keyrings/flightsurf-archive-keyring.gpg` (used for this repository only, via `Signed-By`) |
| DNF repository | `https://flightsurf.github.io/flightsurf-feeder/rpm/fedora/<release>/<arch>` (`RPM_REPOSITORY_URL`, `FEDORA_RELEASES`) |
| DNF configuration | RPM `flightsurf-repository` (one per release, `.fcNN`): `/etc/yum.repos.d/flightsurf.repo` (`gpgcheck=1`, `repo_gpgcheck=1`, `skip_if_unavailable=False`) and `/etc/pki/rpm-gpg/RPM-GPG-KEY-flightsurf` |

Nothing here is set up yet: the user creates the key, the secrets and Pages.

Layout on `gh-pages`:

```
apt/
  pool/main/<package>/<package>_<version>~debNN_<arch>.deb   all suites, one pool
  dists/<suite>/InRelease, Release, Release.gpg              signed per suite
  dists/<suite>/main/binary-{amd64,arm64,armhf}/Packages(.gz)  that suite's packages only
  flightsurf-archive-keyring.gpg, .asc, KEY-FINGERPRINT.txt
rpm/
  fedora/<release>/{x86_64,aarch64}/*.fc<release>.*.rpm, repodata/repomd.xml(.asc)
  RPM-GPG-KEY-flightsurf
```

A package belongs to the suite of its version suffix (`~deb13`: trixie,
`~deb12`: bookworm; [suites.sh](suites.sh)); `publish-apt.sh` refuses
packages without one. RPMs go to the release of their dist tag.

## 1. Create the signing key (offline, once)

On a trusted machine, not on a receiver or CI:

```bash
gpg --quick-gen-key "FlightSurf package signing <devs@flightsurf.io>" rsa4096 sign 3y
gpg --list-secret-keys --with-colons | awk -F: '/^fpr/ { print $10; exit }'   # the fingerprint
gpg --armor --export-secret-keys FINGERPRINT > flightsurf-signing-key.asc       # for the CI secret
gpg --armor --export FINGERPRINT > flightsurf-archive-keyring.asc                # public
gpg --output revoke.asc --gen-revoke FINGERPRINT                                 # keep offline
```

Keep the secret key, its passphrase and the revocation certificate offline
(for example two encrypted USB sticks). Delete `flightsurf-signing-key.asc`
once it is stored as a secret.

## 2. Configure GitHub

In the repository settings:

1. **Environments → New environment** `release`, with **Required reviewers**
   (the publish job waits for approval) and deployment limited to tags `v*`.
2. In that environment:
   - secret `APT_SIGNING_KEY`: the content of `flightsurf-signing-key.asc`;
   - secret `APT_SIGNING_PASSPHRASE`: its passphrase (leave out if none);
   - variable `APT_SIGNING_FINGERPRINT`: the full 40-character fingerprint.
     The workflow refuses a key with another fingerprint.
3. **Pages → Build and deployment → Deploy from a branch**, branch `gh-pages`,
   folder `/` (the first release creates the branch).

Pull requests and branch pushes run [packages.yml](../.github/workflows/packages.yml)
only (build and tests, throwaway key); only a tag runs
[release.yml](../.github/workflows/release.yml), which can read the secrets.

## 3. Release

```bash
git tag v0.1.0 && git push origin v0.1.0
```

`release.yml` builds and tests all suites, releases and architectures, waits
for approval, builds the `flightsurf-repository` packages (one per suite and
Fedora release) with the public key, adds the packages to
the repositories on `gh-pages` (earlier versions stay), signs `Release`
(`InRelease` and `Release.gpg`), every RPM and each `repomd.xml`
(`repomd.xml.asc`), and creates a **draft** GitHub release with the packages,
the source archives of the pinned forks and the public key. Review
and publish the draft. Raise `FEEDER_VERSION` (and the fork versions when their
commits change) before tagging: a published file is never replaced. A fork
package whose version is already published is kept as it is, so a change to its
packaging needs a new version too.

## 4. Publish the fingerprint

Publish the fingerprint where users can check it independently of the
repository, for example on flightsurf.io and in the README. Users compare it
before trusting the key (README, "Install with apt").

## Key rotation

A `Signed-By` keyring may hold several keys, so rotation needs no manual step
on the feeders:

1. Create the new key (step 1) well before the old one expires.
2. Release `flightsurf-repository` with **both** public keys (concatenate the
   two exported keys into the key given to `packaging/repository/build.sh`)
   and a higher `REPOSITORY_VERSION`; keep signing with the old key.
3. After most feeders have updated (for example a few months), switch the
   secret and the fingerprint variable to the new key.
4. Later release `flightsurf-repository` with the new key only.

If the key is compromised: publish the revocation certificate, release a
`flightsurf-repository` signed with a new key, and tell feeders to install it
manually (their old key no longer protects them).

## Moving to the own domain

Set `REPOSITORY_URL` in `pins.env` to the new address, raise
`REPOSITORY_VERSION`, release, and serve the same files at both addresses until
feeders have the new `flightsurf-repository`. Then the GitHub Pages copy can be
retired. The sources file is a conffile: feeders who edited it are asked by apt.

For DNF, a new key is added the same way: release `flightsurf-repository`
with both keys in `RPM-GPG-KEY-flightsurf` (`build-repository.sh` takes them
from the key file given to it).

## Local test

```bash
bash packaging/build.sh arm64 && bash tests/packages/repo.sh arm64
FS_SUITE=bookworm bash packaging/build.sh arm64 && FS_SUITE=bookworm bash tests/packages/repo.sh arm64
bash packaging/build.sh armhf && bash tests/packages/repo.sh armhf && bash tests/packages/repo.sh armhf-debian
bash packaging/rpm/build.sh aarch64 && bash tests/packages/rpm.sh aarch64
FS_FEDORA_RELEASE=44 bash packaging/rpm/build.sh aarch64 && FS_FEDORA_RELEASE=44 bash tests/packages/rpm.sh aarch64
```

Both use throwaway keys made for the test (never the real one). APT: installs
by name, rejects a repository signed with another key, an unsigned one and
package lists changed after signing, offers only the suite's own packages
from the shared pool, and upgrades. DNF: installs by name with
package and metadata checks, upgrades, and rejects metadata signed with
another key, unsigned metadata and a package signed with another key.
